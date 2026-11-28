import Foundation

/// `currentSongID` is the single source of truth for "what's playing" — `currentIndex` is
/// always recomputed from it, never stored, so reordering or deleting *other* songs can never
/// leave "current" pointing at the wrong entry. `applying(_:)` is the only way to change it.
///
/// **Queue 概念 / "queue" here is a domain concept, not the data-structure kind**: 这里的
/// "queue"不是教科书里"先进先出"的 FIFO 队列（`nextSong`/`previousSong` 能双向移动，`shuffle`
/// 能整个打乱顺序，跟 FIFO 的语义完全不沾边）——它就是播放器 App 里"播放列表 + 当前播到哪首"这个
/// 领域概念，业界都叫它 Playback Queue（Spotify/Apple Music 的"接下来播放"就是这个）。真正值得
/// 学的是这个类型本身的设计：只暴露只读计算属性（`currentSong`/`nextSong`/`previousSong`）给
/// 外部读，所有会改变状态的操作都是 `private mutating func`（只有这个类型自己能调）——外部世界
/// 只能通过 `applying(_:)` 传一个 `QueueAction` 进来得到新状态，不能直接摆弄
/// `songs`/`currentSongID`/`repeatMode`，这就是 Redux 风格单向数据流（见 `QueueAction.swift`）。
public struct PlaybackQueue: Sendable, Equatable {
    public enum RepeatMode: Sendable, Equatable {
        case off
        case repeatOne
        case repeatAll
    }

    public private(set) var songs: [Song]
    public private(set) var currentSongID: String?
    public private(set) var repeatMode: RepeatMode

    public init(songs: [Song] = [], currentSongID: String? = nil, repeatMode: RepeatMode = .off) {
        self.songs = songs
        self.currentSongID = currentSongID
        self.repeatMode = repeatMode
    }

    public var currentIndex: Int? {
        guard let currentSongID else { return nil }
        return songs.firstIndex { $0.id == currentSongID }
    }

    public var currentSong: Song? {
        currentIndex.map { songs[$0] }
    }

    /// `nil` means "nothing more to play" — reached the end with `repeatMode == .off`.
    public var nextSong: Song? {
        guard let currentIndex else { return songs.first }
        switch repeatMode {
        case .repeatOne:
            return songs[currentIndex]
        case .off:
            let nextIndex = currentIndex + 1
            return songs.indices.contains(nextIndex) ? songs[nextIndex] : nil
        case .repeatAll:
            let nextIndex = (currentIndex + 1) % songs.count
            return songs[nextIndex]
        }
    }

    public var previousSong: Song? {
        guard let currentIndex else { return nil }
        let previousIndex = currentIndex - 1
        if songs.indices.contains(previousIndex) {
            return songs[previousIndex]
        }
        return repeatMode == .repeatAll && !songs.isEmpty ? songs.last : nil
    }

    // MARK: - The single entry point for change

    /// Returns the queue after `action`, leaving `self` untouched. A value type plus a
    /// non-mutating method is already the pure `(State, Action) -> State` function a reducer
    /// is; `QueueStore.send(_:)` just stores the result.
    public func applying(_ action: QueueAction) -> PlaybackQueue {
        var queue = self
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
            queue.songs.shuffle()
        case .cycleRepeatMode:
            queue.repeatMode = Self.repeatMode(after: queue.repeatMode)
        }
        return queue
    }

    private static func repeatMode(after mode: RepeatMode) -> RepeatMode {
        switch mode {
        case .off: .repeatAll
        case .repeatAll: .repeatOne
        case .repeatOne: .off
        }
    }

    // MARK: - Mutations (private: only `applying(_:)` calls these)

    private mutating func setSongs(_ newSongs: [Song], startingAt songID: String?) {
        songs = newSongs
        currentSongID = songID ?? newSongs.first?.id
    }

    private mutating func select(songID: String) {
        guard songs.contains(where: { $0.id == songID }) else { return }
        currentSongID = songID
    }

    private mutating func advanceToNext() {
        currentSongID = nextSong?.id
    }

    private mutating func advanceToPrevious() {
        currentSongID = previousSong?.id ?? currentSongID
    }

    private mutating func remove(songID: String) {
        let wasCurrent = songID == currentSongID
        let removedIndex = songs.firstIndex { $0.id == songID }
        songs.removeAll { $0.id == songID }

        guard wasCurrent else { return }
        guard let removedIndex, !songs.isEmpty else {
            currentSongID = nil
            return
        }
        // Whatever now sits at the removed song's old position is the natural "next" song;
        // clamp to the last index if the removed song was at the end.
        let successorIndex = min(removedIndex, songs.count - 1)
        currentSongID = songs[successorIndex].id
    }

    private mutating func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        // `Array.move(fromOffsets:toOffset:)` is a SwiftUI extension — CoreDomain imports
        // nothing but Foundation, so the same List.onMove algorithm is reimplemented here.
        let itemsToMove = source.map { songs[$0] }
        for index in source.sorted(by: >) {
            songs.remove(at: index)
        }
        let adjustedDestination = destination - source.filter { $0 < destination }.count
        songs.insert(contentsOf: itemsToMove, at: adjustedDestination)
        // currentSongID is untouched on purpose — currentIndex will simply recompute to the
        // song's new position next time it's read.
    }


}
