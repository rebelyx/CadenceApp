import Foundation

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

/// Pure data transformation, no platform types and no `@Observable` — every "what happens if
/// you reorder/delete/shuffle while X is playing" edge case is testable here without a real
/// audio engine or UI. `QueueStore` (FeaturePlayer) is the only thing that calls this.
///
/// **单向数据流 / Unidirectional data flow, a.k.a. "Redux/TCA pattern"**: `QueueAction` + this
/// reducer + `PlaybackQueue` 三者合起来，就是 Redux（网页前端）/ TCA（`swift-composable-
/// architecture`）里那套大家常说的 "Action → Reducer → State" 单向数据流，只是这里没有引入任何
/// 第三方框架，手写了最小版本：View 层从不直接改状态，只能"发一个 Action 表达意图"
/// （`QueueStore.send(_:)`），`reduce(_:_:)` 是唯一一处真正执行状态变更的地方，而且是个
/// **纯函数**——同样的 `(queue, action)` 输入，永远得到同样的 `queue` 输出，不读任何外部可变
/// 状态、不产生任何副作用（不发网络请求、不碰 UI）。这个"纯"是它好测试的根本原因：`QueueReducerTests`
/// 能把"打乱顺序时正在播的歌会怎样""删掉当前歌之后指针指向哪"这类边界情况，全部写成
/// "给定输入 → 断言输出"的普通单元测试，不需要真的起一个播放引擎或渲染一个 View。
public enum QueueReducer {
    public static func reduce(_ queue: PlaybackQueue, _ action: QueueAction) -> PlaybackQueue {
        var queue = queue
        switch action {
        case let .setSongs(songs, startingAt):
            queue.setSongs(songs, startingAt: startingAt)
        case let .selectSong(id):
            queue.select(songID: id)
        case .next:
            queue.advanceToNext()
        case .previous:
            queue.advanceToPrevious()
        case let .remove(id):
            queue.remove(songID: id)
        case let .move(fromOffsets, toOffset):
            queue.move(fromOffsets: fromOffsets, toOffset: toOffset)
        case .shuffle:
            queue.shuffle()
        case .cycleRepeatMode:
            queue.setRepeatMode(nextRepeatMode(after: queue.repeatMode))
        }
        return queue
    }

    private static func nextRepeatMode(after mode: PlaybackQueue.RepeatMode) -> PlaybackQueue.RepeatMode {
        switch mode {
        case .off: .repeatAll
        case .repeatAll: .repeatOne
        case .repeatOne: .off
        }
    }
}
