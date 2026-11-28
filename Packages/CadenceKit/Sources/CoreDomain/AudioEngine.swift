import Foundation

/// Seam between FeaturePlayer/FeatureReels and CoreAudioEngine — implemented by AVAudioEngine,
/// faked in ViewModel tests so no real audio session is needed.
///
/// Interruptions and route changes (headphones unplugged) are not part of this surface:
/// the concrete implementation reacts to them internally and reports the result as an
/// ordinary `isPlaying == false` state, the same as a manual pause.
@MainActor
public protocol AudioEnginePlaying: AnyObject {
    /// Async because the chunked-streaming engine has to fetch a `StreamDescriptor` (over the
    /// simulated network) before it knows anything's duration or format.
    func load(url: URL) async throws
    func play()
    func pause()
    func seek(to time: TimeInterval)
    /// 0...1. The only capability the crossfade-lite transition needs from the engine.
    func setVolume(_ volume: Float)
    var statesStream: AsyncStream<PlaybackState> { get }
}

/// Separate from `AudioEnginePlaying` on purpose: Reels' long-press-to-fast-forward is the only
/// caller of this right now, and folding it into `AudioEnginePlaying` would force every other
/// conformer (`StreamingAudioEnginePlayer` and every test fake for the main Player) to implement
/// a capability they don't need. `ReelsViewModel` depends on
/// `any AudioEnginePlaying & PlaybackRateControlling` instead.
@MainActor
public protocol PlaybackRateControlling: AnyObject {
    /// 1.0 = normal speed.
    func setPlaybackRate(_ rate: Float)
}

/// The value `AudioEnginePlaying.statesStream` yields — everything a ViewModel needs to render
/// transport UI (play/pause state, scrub position, duration), decoupled from whichever concrete
/// engine (whole-file `AVAudioEngine`, chunked streaming) produced it.
///
/// **Player State 概念 / What "player state" means here**: 播放器在任意时刻只有这三件事值得让
/// UI 知道——是否在播、播到哪、总时长多久；剩下一切（`AVAudioEngine` 内部的 node 图、调度到哪个
/// buffer 了）都是引擎的实现细节，`PlaybackState` 就是把"实现细节"和"UI 需要的最小状态快照"
/// 之间划的那条线。`statesStream: AsyncStream<PlaybackState>` 是这份状态被"广播"出去的方式：
/// 每次引擎内部状态变了（见 `didSet { continuation.yield(state) }`，两个具体引擎都这么写），就
/// 往这个流里塞一份新快照；`ViewModel` 端用 `for await state in engine.statesStream { ... }`
/// 消费——这正是 Swift Concurrency 版本的"发布/订阅"，作用等价于 Combine 的
/// `CurrentValueSubject<PlaybackState, Never>`：都是"最新值 + 多次更新"，区别只在于
/// `AsyncStream` 用 `for await` 消费，`CurrentValueSubject` 用 `.sink`/`@Published` 消费。
/// `.bufferingNewest(1)`（两个引擎的 `init()` 里都设了）就是在做 `CurrentValueSubject` 天生就有
/// 的"只关心最新一份，不用把每一次中间状态都攒起来重放"的语义。
///
/// **整份快照一次发布 / publish whole snapshots, never field by field**: 引擎用
/// `didSet { continuation.yield(state) }` 广播，所以每改一个字段就会发一份快照。一次改多个字段时
/// 如果逐个赋值，中间那几份快照就是"半新半旧"的（torn state）：真实出过的 bug 是换歌时先写新歌的
/// `duration`、后清零 `currentTime`，中间那一份是"没在播、当前 170 秒、总长 153 秒"，
/// `PlayerViewModel` 据此判断"播完了"，又跳了一首。规则：要同时改两个以上字段，就构造一个新的
/// `PlaybackState` 一次赋值。
public struct PlaybackState: Sendable, Equatable {
    public var isPlaying: Bool
    public var currentTime: TimeInterval
    public var duration: TimeInterval

    public init(isPlaying: Bool = false, currentTime: TimeInterval = 0, duration: TimeInterval = 0) {
        self.isPlaying = isPlaying
        self.currentTime = currentTime
        self.duration = duration
    }
}
