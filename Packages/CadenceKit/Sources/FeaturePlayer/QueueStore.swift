import CoreDomain
import Observation

/// Single source of truth for the playback queue. `queue` is read-only from the outside —
/// every change goes through `send(_:)` into `PlaybackQueue.applying(_:)`, so the UI never mutates the
/// song array directly.
///
/// **MVVM 里它算什么角色 / Not quite a ViewModel, not quite a Model**: `QueueStore` 是"Redux 里
/// 的 Store"这个概念套进 MVVM 语境的样子——它比一个典型 ViewModel 更薄（自己不写任何业务逻辑，
/// `send(_:)` 一行代码就是把 action 转手给 `PlaybackQueue.applying(_:)` 这个纯函数），但又比 `PlaybackQueue`
/// 这个纯 Model 值类型多一层："谁能看到当前状态、状态怎么变"这件事被 `@Observable` 包了一层，
/// 让 `LibraryView`/`PlayerView`/`QueueView`——三个完全不同的 View、分属两个不同 Feature
/// 模块——可以*共享同一份*队列状态，而不需要各自维护一份、再互相同步。这跟 `LibraryViewModel`/
/// `PlayerViewModel`"一个 ViewModel 配一个屏幕"的形态不一样：这是"一份共享状态，配多个 View"。
@MainActor
@Observable
public final class QueueStore {
    public private(set) var queue: PlaybackQueue

    public init(queue: PlaybackQueue = PlaybackQueue()) {
        self.queue = queue
    }

    public func send(_ action: QueueAction) {
        queue = queue.applying(action)
    }
}
