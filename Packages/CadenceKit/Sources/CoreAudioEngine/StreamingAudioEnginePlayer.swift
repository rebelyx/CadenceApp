import AVFoundation
import CoreDomain
import Foundation
import os

/// Chunked-streaming playback engine: instead of one `AVAudioFile`, it pulls PCM chunks through
/// a `ChunkStreaming` (network + cache + retry, all hidden behind that one protocol) and hands
/// each one to `AVAudioPlayerNode.scheduleBuffer` in order. Same `AudioEnginePlaying` contract
/// as the whole-file `AVEngineAudioPlayer` — FeaturePlayer needed zero changes to switch engines.
@MainActor
public final class StreamingAudioEnginePlayer: AudioEnginePlaying {
    /// How many chunks ahead of what's currently scheduled to keep pre-fetched.
    private static let prefetchWindow = 2

    private let engine = AVAudioEngine()
    private let playerNode = AVAudioPlayerNode()
    private let streaming: any ChunkStreaming
    private let logger = Logger(subsystem: "com.cadence.Cadence", category: "StreamingAudioEnginePlayer")
    private var interruptionCoordinator: AudioSessionInterruptionCoordinator!

    private var songID: String?
    private var descriptor: StreamDescriptor?
    private var format: AVAudioFormat?
    private var isConnected = false
    private var seekBaseFrames: Int64 = 0
    private var highestScheduledIndex = -1
    private var scheduleGeneration = 0
    private var progressTimer: Timer?

    // Player State: 同一套广播机制，`AVEngineAudioPlayer` 里也有一份——概念详解见
    // `PlaybackState`（CoreDomain/`AudioEngine.swift`）。两个引擎各自维护自己的 `state`，
    // `PlayerViewModel`/`ReelsViewModel` 只认 `AudioEnginePlaying.statesStream` 这个协议要求，
    // 不知道背后到底是哪个具体引擎在广播。
    private let continuation: AsyncStream<PlaybackState>.Continuation
    public let statesStream: AsyncStream<PlaybackState>
    private var state = PlaybackState() {
        didSet { continuation.yield(state) }
    }

    public init(streaming: any ChunkStreaming) {
        self.streaming = streaming
        var continuation: AsyncStream<PlaybackState>.Continuation!
        statesStream = AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation = $0 }
        self.continuation = continuation
        engine.attach(playerNode)
        interruptionCoordinator = AudioSessionInterruptionCoordinator(
            isPlaying: { [weak self] in self?.state.isPlaying ?? false },
            pause: { [weak self] in self?.pause() },
            resume: { [weak self] in self?.play() }
        )
    }

    isolated deinit {
        progressTimer?.invalidate()
    }

    public func load(url: URL) async throws {
        guard let songID = url.host else { throw URLError(.badURL) }
        let fetchedDescriptor = try await streaming.fetchDescriptor(songID: songID)
        guard let builtFormat = AVAudioFormat(
            commonFormat: .pcmFormatInt16,
            sampleRate: fetchedDescriptor.sampleRate,
            channels: AVAudioChannelCount(fetchedDescriptor.channelCount),
            interleaved: true
        ) else {
            throw URLError(.cannotDecodeContentData)
        }

        self.songID = songID
        self.descriptor = fetchedDescriptor
        self.format = builtFormat

        // The buffer format scheduleBuffer() will use has to match the connection format
        // exactly, and it's only known once the descriptor comes back — so the node gets
        // (re)connected here instead of once in init().
        if isConnected { engine.disconnectNodeOutput(playerNode) }
        engine.connect(playerNode, to: engine.mainMixerNode, format: builtFormat)
        isConnected = true

        seekBaseFrames = 0
        highestScheduledIndex = -1
        scheduleGeneration += 1
        // One assignment, not two: see `PlaybackState`'s note on publishing whole snapshots.
        state = PlaybackState(
            isPlaying: state.isPlaying,
            currentTime: 0,
            duration: Double(fetchedDescriptor.totalFrameCount) / fetchedDescriptor.sampleRate
        )
        await scheduleAhead(from: 0)
    }

    public func play() {
        guard descriptor != nil else { return }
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
        guard let descriptor else { return }
        let wasPlaying = state.isPlaying
        playerNode.stop()
        scheduleGeneration += 1
        let chunkDuration = Double(descriptor.framesPerChunk) / descriptor.sampleRate
        let clamped = max(0, min(time, state.duration))
        // Chunk-granular, not sample-accurate: seeking lands on the nearest chunk boundary.
        // Trading precision for reusing the same cache/prefetch machinery play() already uses.
        let targetChunk = min(descriptor.chunkCount - 1, max(0, Int(clamped / chunkDuration)))
        seekBaseFrames = Int64(targetChunk) * descriptor.framesPerChunk
        highestScheduledIndex = targetChunk - 1
        state.currentTime = Double(seekBaseFrames) / descriptor.sampleRate
        Task { await scheduleAhead(from: targetChunk) }
        if wasPlaying { play() }
    }

    public func setVolume(_ volume: Float) {
        playerNode.volume = volume
    }

    // MARK: - Chunk scheduling

    private func scheduleAhead(from startIndex: Int) async {
        guard let descriptor, let format, let songID else { return }
        let generation = scheduleGeneration
        let upperBound = min(descriptor.chunkCount - 1, startIndex + Self.prefetchWindow)
        guard startIndex <= upperBound else { return }
        let indices = Array(startIndex...upperBound).filter { $0 > highestScheduledIndex }
        guard !indices.isEmpty else { return }

        // Fetches run concurrently (weak-network latency shouldn't serialize them), but
        // AVAudioPlayerNode plays buffers in *schedule* order, not fetch-completion order —
        // so results are collected first and scheduled back in ascending chunk order.
        //
        // **TaskGroup 概念 / why `withTaskGroup`, not `async let`**: 两者都是"并发跑多个 async
        // 任务，然后一起等结果"，区别在于并发的任务数量是不是编译期就写死的。`async let` 得在
        // 代码里手写出每一个并发分支（`async let a = ...`、`async let b = ...`……），适合"永远
        // 就是固定几个"的场景；这里 `indices` 的长度是运行期算出来的（`prefetchWindow` 减去已经
        // 排过的、再夹到 `chunkCount` 边界内，快播完时可能只剩 0-1 个），没法在写代码的时候就
        // 摆出"变量 1、变量 2……"这么多个 `async let`。`withTaskGroup` 就是为这种"任务数量是个
        // 运行时值"而生的：`group.addTask` 想加几个就加几个，`for await` 里按*完成顺序*收结果——
        // 这也是为什么下面要先把结果收进 `fetched: [Int: Data]` 这个字典再按 index 顺序回放，
        // 而不是直接在收到的当下就调度：`for await` 拿到结果的顺序是"谁先下载完谁先出现"，不是
        // "谁排在 indices 数组前面谁先出现"。
        var fetched: [Int: Data] = [:]
        await withTaskGroup(of: (Int, Data?).self) { group in
            for index in indices {
                group.addTask { [streaming] in
                    (index, try? await streaming.fetchChunk(songID: songID, index: index))
                }
            }
            for await (index, data) in group {
                fetched[index] = data
            }
        }

        guard generation == scheduleGeneration else { return } // a seek invalidated this batch

        for index in indices {
            guard let data = fetched[index], !data.isEmpty,
                  let buffer = Self.makeBuffer(from: data, format: format) else {
                logger.error("chunk \(index) failed to load after retries")
                continue
            }
            highestScheduledIndex = max(highestScheduledIndex, index)
            // The default completion type is `.dataConsumed`, which fires as soon as the
            // engine has copied the buffer in — almost immediately, not once it's actually
            // been heard. `.dataRendered` is what "this chunk finished playing" means here.
            playerNode.scheduleBuffer(
                buffer,
                at: nil,
                options: [],
                completionCallbackType: .dataRendered
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.handleChunkFinished(index: index, generation: generation)
                }
            }
        }
    }

    // MARK: - 教学向对照：async let vs TaskGroup / Teaching aside: async let vs TaskGroup
    //
    // Never called — `scheduleAhead(from:)` above always needs a *variable* number of concurrent
    // fetches (0 up to `prefetchWindow`), which only `withTaskGroup` can express. This method is
    // the `async let` shape of the *same idea*, kept purely so the two can be compared by reading
    // this one file: it only works because the count here is hard-coded to exactly two.
    //
    // 这是"数量固定"版本的写法对照——假装 `prefetchWindow` 恒为 2，两个 `async let` 直接摆出来，
    // 像声明两个普通变量一样，最后一次性 `await` 它们，两个请求依然是并发发出去的（不是先等第一个
    // 再发第二个）。比起 `withTaskGroup` 版本，省掉了闭包和 `for await` 收集循环，写法上更直白；
    // 代价就是"两个"这个数字焊死在函数签名里——`prefetchWindow` 哪天从 2 改成 3，这里必须跟着手动
    // 加一个 `async let`，`withTaskGroup` 版本则完全不用碰。这正是两者的取舍：并发数量编译期已知
    // 就用 `async let`（更直白），编译期未知（运行时算出来的）就必须用 `withTaskGroup`。
    private func scheduleAheadWithAsyncLet(songID: String, first: Int, second: Int) async -> (Data?, Data?) {
        async let firstChunk = try? streaming.fetchChunk(songID: songID, index: first)
        async let secondChunk = try? streaming.fetchChunk(songID: songID, index: second)
        return await (firstChunk, secondChunk)
    }

    private func handleChunkFinished(index: Int, generation: Int) {
        guard generation == scheduleGeneration, let descriptor else { return }
        if index >= descriptor.chunkCount - 1 {
            state = PlaybackState(isPlaying: false, currentTime: state.duration, duration: state.duration)
            progressTimer?.invalidate()
            return
        }
        if highestScheduledIndex <= index {
            logger.warning("buffer underrun: chunk \(index + 1) was not ready when chunk \(index) finished")
        }
        Task { await scheduleAhead(from: index + 1) }
    }

    private func startProgressTimer() {
        progressTimer?.invalidate()
        progressTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateProgress() }
        }
    }

    private func updateProgress() {
        guard let descriptor,
              let nodeTime = playerNode.lastRenderTime,
              let playerTime = playerNode.playerTime(forNodeTime: nodeTime) else { return }
        let elapsed = Double(playerTime.sampleTime) / playerTime.sampleRate
        state.currentTime = min(state.duration, Double(seekBaseFrames) / descriptor.sampleRate + elapsed)
    }

    private static func makeBuffer(from data: Data, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let bytesPerFrame = Int(format.streamDescription.pointee.mBytesPerFrame)
        guard bytesPerFrame > 0 else { return nil }
        let frameCount = AVAudioFrameCount(data.count / bytesPerFrame)
        guard frameCount > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount) else {
            return nil
        }
        buffer.frameLength = frameCount
        guard let destination = buffer.audioBufferList.pointee.mBuffers.mData else { return nil }
        data.withUnsafeBytes { source in
            guard let base = source.baseAddress else { return }
            destination.copyMemory(from: base, byteCount: data.count)
        }
        return buffer
    }
}
