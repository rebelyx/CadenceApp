import Foundation

/// What the UI is allowed to ask the queue to do. `PlaybackQueue.applying(_:)` is the only
/// place an action turns into a state change.
///
/// **为什么没有单独的 `QueueReducer` 了 / why there's no separate `QueueReducer` anymore**:
/// 早先的版本里，`QueueReducer.reduce(_:_:)` 的 switch 只是把每个 action 原样转给 `PlaybackQueue`
/// 上同名的修改方法（只有切换循环模式有一点自己的逻辑），改一个行为要同时看两个地方，这就是"透传层"。
/// Redux 里 reducer 是一个独立函数，是因为 JavaScript 的状态对象没有值语义；Swift 的 struct 本身就是
/// 值类型，`PlaybackQueue.applying(_:)` 接收旧状态、返回新状态、不改动外部任何东西，本身就是同一个
/// "(State, Action) -> State" 纯函数，所以 reducer 直接写成这个类型自己的方法即可。
///
/// **单向数据流 / Unidirectional data flow, a.k.a. "Redux/TCA pattern"**: `QueueAction` + `PlaybackQueue.applying(_:)`
/// 两者合起来，就是 Redux（网页前端）/ TCA（`swift-composable-
/// architecture`）里那套大家常说的 "Action → Reducer → State" 单向数据流，只是这里没有引入任何
/// 第三方框架，手写了最小版本：View 层从不直接改状态，只能"发一个 Action 表达意图"
/// （`QueueStore.send(_:)`），`applying(_:)` 是唯一一处真正执行状态变更的地方，而且是个
/// **纯函数**——同样的 `(queue, action)` 输入，永远得到同样的 `queue` 输出，不读任何外部可变
/// 状态、不产生任何副作用（不发网络请求、不碰 UI）。唯一的例外是 `.shuffle`：它用了随机数，
/// 输出不确定，所以它的测试只断言"歌还是那些歌、当前歌没变"，不断言具体顺序；想让它也完全
/// 确定，标准做法是把随机数生成器作为参数注入。这个"纯"是它好测试的根本原因：`PlaybackQueueTests`
/// 能把"打乱顺序时正在播的歌会怎样""删掉当前歌之后指针指向哪"这类边界情况，全部写成
/// "给定输入 → 断言输出"的普通单元测试，不需要真的起一个播放引擎或渲染一个 View。
public enum QueueAction: Sendable, Equatable {
    /// Replaces the whole queue — e.g. tapping a song in the library loads that song's
    /// catalog as the new queue, starting at the tapped song.
    case setSongs([Song], startingAt: String?)
    case selectSong(id: String)
    case next
    case previous
    case remove(id: String)
    case move(fromOffsets: IndexSet, toOffset: Int)
    case shuffle
    case cycleRepeatMode
}
