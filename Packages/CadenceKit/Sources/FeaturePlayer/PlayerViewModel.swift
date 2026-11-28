import CoreDomain
import Foundation
import Observation

// MARK: - MVVM: ViewModel
//
// 这是"引擎播放机制"这一小块领域逻辑的 ViewModel——注意它完全不知道 `QueueStore`/`PlaybackQueue`
// 存在，只认识 `AudioEnginePlaying` 这一个 Model 层协议：它的职责边界就是"给一首歌、能播放它、
// 能报告播放状态"，"接下来该播哪首"是别人（`QueueStore` + `PlayerView` 的粘合代码）的责任。这种
// "一个 ViewModel 只对应一小块领域职责，而不是一整个屏幕的所有状态"的切法，是 MVVM 在稍微复杂
// 一点的屏幕里常见的做法——`PlayerView` 这一个 View 背后实际上有两个各管一段的状态源
// （这个 ViewModel + `QueueStore`），而不是一个无所不管的巨型 ViewModel。
@MainActor
@Observable
public final class PlayerViewModel {
    public private(set) var state = PlaybackState()

    private let engine: AudioEnginePlaying
    private var observationTask: Task<Void, Never>?
    private var hasReportedFinish = false
    /// The song whose playback this view model last started. See
    /// `crossfadeToCurrentQueueSong(_:)` for why it exists.
    private var startedSongID: String?

    /// Doesn't reference `QueueStore` directly — playback mechanics stay decoupled from
    /// queue policy; whoever wires this up (`AppComposer`) decides what "finished" means.
    public var onPlaybackFinished: (() -> Void)?

    public init(engine: AudioEnginePlaying) {
        self.engine = engine
        observationTask = Task { [weak self] in
            guard let self else { return }
            for await state in engine.statesStream {
                self.state = state
                self.reportFinishIfNeeded()
            }
        }
    }

    isolated deinit {
        observationTask?.cancel()
    }

    public func load(song: Song) async {
        hasReportedFinish = false
        try? await engine.load(url: song.streamURL)
    }

    public func play() {
        engine.play()
    }

    public func pause() {
        engine.pause()
    }

    public func togglePlayPause() {
        state.isPlaying ? engine.pause() : engine.play()
    }

    public func seek(to time: TimeInterval) {
        engine.seek(to: time)
    }

    /// "crossfade-lite": fades the *one* audio stream this engine can play out, then in —
    /// not a true overlapping dual-stream crossfade (that would need a second concurrent
    /// prefetch/schedule pipeline running alongside the first, roughly doubling the streaming
    /// engine's complexity). Honest about the gap.
    ///
    /// Checks `Task.isCancelled` between every step rather than just swallowing
    /// `CancellationError` via `try?` — this runs from a `.task(id:)` in the carousel, and if
    /// the user swipes to yet another song mid-fade, the stale in-flight fade must not go on
    /// to `load()`/`play()` a song that's no longer current.
    ///
    /// **副作用要幂等 / the effect must be idempotent**: 调用方是 `PlayerView` 的
    /// `.task(id: currentSong.id)`。SwiftUI 在 View 消失时取消 `.task`、重新出现时再跑一遍，切 Tab
    /// 回来就是这种情况。如果这里不判断，每次回到 Player 都会把当前歌从头重新加载播放（真实出过的
    /// bug）。所以由 View 生命周期驱动的副作用必须能安全地重复执行：同一首歌已经开始播了，就什么都
    /// 不做，只把可能停在半路的淡入音量补满。`startedSongID` 只在 `play()` 之后才记下，所以加载到
    /// 一半被取消的话，下次出现还会重新加载。
    public func crossfadeToCurrentQueueSong(_ song: Song, fadeDuration: TimeInterval = 0.3) async {
        guard song.id != startedSongID else {
            engine.setVolume(1)
            return
        }
        let steps = 8
        let stepDuration = fadeDuration / Double(steps)

        for step in stride(from: steps, through: 1, by: -1) {
            guard !Task.isCancelled else { return }
            engine.setVolume(Self.fadeVolume(from: 1, to: 0, progress: Double(steps - step) / Double(steps)))
            try? await Task.sleep(for: .seconds(stepDuration))
        }
        guard !Task.isCancelled else { return }
        engine.setVolume(0)

        await load(song: song)
        guard !Task.isCancelled else { return }
        play()
        startedSongID = song.id

        for step in 0...steps {
            guard !Task.isCancelled else { return }
            engine.setVolume(Self.fadeVolume(from: 0, to: 1, progress: Double(step) / Double(steps)))
            try? await Task.sleep(for: .seconds(stepDuration))
        }
        engine.setVolume(1)
    }

    nonisolated static func fadeVolume(from start: Float, to end: Float, progress: Double) -> Float {
        let clamped = min(max(progress, 0), 1)
        return start + (end - start) * Float(clamped)
    }

    /// The engines set `currentTime == duration` at the exact moment they detect the track
    /// ended naturally — a manual pause never does that, so this can't fire from a user tap.
    private func reportFinishIfNeeded() {
        guard !hasReportedFinish, !state.isPlaying, state.duration > 0, state.currentTime >= state.duration else {
            return
        }
        hasReportedFinish = true
        onPlaybackFinished?()
    }
}
