import AVFoundation
import CoreDomain
import Foundation

/// Whole-file playback engine: reads and schedules an entire `AVAudioFile` up front, as opposed
/// to `StreamingAudioEnginePlayer`'s chunk-by-chunk approach. AVAudioEngine/AVAudioPlayerNode/
/// AVAudioFile are cross-platform, keeping `swift build`/`swift test` working on the macOS host
/// too — only AVAudioSession (inside `AudioSessionInterruptionCoordinator`) is iOS-only.
@MainActor
public final class AVEngineAudioPlayer: AudioEnginePlaying, PlaybackRateControlling {
    private let engine = AVAudioEngine()
    private let playerNode = AVAudioPlayerNode()
    // Playback-rate changes need a real node in the graph — `AVAudioPlayerNode` itself has no
    // `rate` property. `AVAudioUnitTimePitch` resamples between `playerNode` and the mixer;
    // its default `rate` of 1.0 is a no-op until something (Reels' long-press) changes it.
    private let timePitch = AVAudioUnitTimePitch()
    private var audioFile: AVAudioFile?
    private var sampleRate: Double = 44_100
    private var seekOffsetFrames: AVAudioFramePosition = 0
    private var scheduleGeneration = 0
    private var progressTimer: Timer?
    private var interruptionCoordinator: AudioSessionInterruptionCoordinator!

    // Player State: 每次这个 `state` 被写（`didSet`），就通过 `continuation.yield` 广播一份新
    // 快照给 `statesStream` 的订阅者——概念详解见 `PlaybackState`（CoreDomain/`AudioEngine.swift`）。
    private let continuation: AsyncStream<PlaybackState>.Continuation
    public let statesStream: AsyncStream<PlaybackState>
    private var state = PlaybackState() {
        didSet { continuation.yield(state) }
    }

    public init() {
        var continuation: AsyncStream<PlaybackState>.Continuation!
        // Latest-value semantics, not an event log: a consumer that hasn't asked for the
        // next state yet should see where playback *is*, not replay every intermediate mutation.
        statesStream = AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation = $0 }
        self.continuation = continuation

        engine.attach(playerNode)
        engine.attach(timePitch)
        engine.connect(playerNode, to: timePitch, format: nil)
        engine.connect(timePitch, to: engine.mainMixerNode, format: nil)
        interruptionCoordinator = AudioSessionInterruptionCoordinator(
            isPlaying: { [weak self] in self?.state.isPlaying ?? false },
            pause: { [weak self] in self?.pause() },
            resume: { [weak self] in self?.play() }
        )
    }

    // `deinit` is nonisolated by default even on a @MainActor class — `isolated deinit`
    // opts back in so cleanup can touch actor-isolated state directly.
    isolated deinit {
        progressTimer?.invalidate()
    }

    public func load(url: URL) async throws {
        // A real gotcha: `AVAudioPlayerNode.scheduleSegment` *appends* to the node's schedule
        // queue — it does not replace whatever's already scheduled. Calling `load(url:)` a
        // second time on an already-playing engine (FeatureReels does this on every swipe to
        // the next song) would otherwise silently queue the new segment *behind* the old one —
        // audibly nothing changes until the first song finishes on its own. `stop()` is exactly
        // what `seek(to:)` already does before rescheduling, for the same reason.
        playerNode.stop()
        let file = try AVAudioFile(forReading: url)
        audioFile = file
        sampleRate = file.processingFormat.sampleRate
        seekOffsetFrames = 0
        // One assignment, not three: see `PlaybackState`'s note on publishing whole snapshots.
        state = PlaybackState(isPlaying: false, currentTime: 0, duration: Double(file.length) / sampleRate)
        scheduleFromCurrentOffset()
    }

    public func play() {
        guard audioFile != nil else { return }
        do {
            if !engine.isRunning { try engine.start() }
        } catch {
            return
        }
        playerNode.play()
        state.isPlaying = true
        startProgressTimer()
    }

    public func pause() {
        playerNode.pause()
        state.isPlaying = false
        progressTimer?.invalidate()
    }

    public func seek(to time: TimeInterval) {
        guard let file = audioFile else { return }
        let wasPlaying = state.isPlaying
        // stop() clears AVAudioPlayerNode's one and only schedule queue — arbitrary seeking
        // means we must reschedule a fresh segment from the target frame afterwards.
        playerNode.stop()
        let clamped = max(0, min(time, state.duration))
        seekOffsetFrames = max(0, min(Self.framePosition(forTime: clamped, sampleRate: sampleRate), file.length))
        state.currentTime = clamped
        scheduleFromCurrentOffset()
        if wasPlaying { play() }
    }

    public func setVolume(_ volume: Float) {
        playerNode.volume = volume
    }

    public func setPlaybackRate(_ rate: Float) {
        // `AVAudioUnitTimePitch.rate` is valid 1/32...32; callers (long-press-to-fast-forward)
        // only ever pass 1.0/2.0, but clamp anyway rather than let a future caller's typo crash
        // downstream in a way that's annoying to trace back to this line.
        timePitch.rate = min(max(rate, 1.0 / 32.0), 32.0)
    }

    nonisolated static func framePosition(forTime time: TimeInterval, sampleRate: Double) -> AVAudioFramePosition {
        AVAudioFramePosition(max(0, time) * sampleRate)
    }

    private func scheduleFromCurrentOffset() {
        guard let file = audioFile else { return }
        scheduleGeneration += 1
        let generation = scheduleGeneration
        let remainingFrames = AVAudioFrameCount(max(0, file.length - seekOffsetFrames))
        guard remainingFrames > 0 else { return }
        playerNode.scheduleSegment(
            file,
            startingFrame: seekOffsetFrames,
            frameCount: remainingFrames,
            at: nil
        ) { [weak self] in
            Task { @MainActor [weak self] in
                self?.handleSegmentFinished(generation: generation)
            }
        }
    }

    private func handleSegmentFinished(generation: Int) {
        // seek()/stop() bump scheduleGeneration; a completion from a segment that was cut
        // short by a seek must not be mistaken for the track finishing naturally.
        guard generation == scheduleGeneration else { return }
        state = PlaybackState(isPlaying: false, currentTime: state.duration, duration: state.duration)
        progressTimer?.invalidate()
    }

    private func startProgressTimer() {
        progressTimer?.invalidate()
        progressTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateProgress() }
        }
    }

    private func updateProgress() {
        // AVAudioPlayerNode has no currentTime — derive it from the node's render clock
        // plus however far into the file this schedule started.
        guard let nodeTime = playerNode.lastRenderTime,
              let playerTime = playerNode.playerTime(forNodeTime: nodeTime) else { return }
        let elapsedSinceSchedule = Double(playerTime.sampleTime) / playerTime.sampleRate
        state.currentTime = min(state.duration, Double(seekOffsetFrames) / sampleRate + elapsedSinceSchedule)
    }
}
