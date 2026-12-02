import Foundation
import Observation

// MARK: - 三层数据 / Three layers of data per song
//
// 一首歌在接口里有三种性质不同的数据，真实后台会分开下发、分开失效：
//   1. 歌曲信息（metadata，`Song`）：歌名、歌手、封面、音频地址。几乎不变，可以放心缓存。
//   2. 互动统计（engagement stats，`SongStats`）：点赞数。对所有人都在变。
//   3. 当前用户状态（viewer state，`SongViewerState`）：我有没有赞过。只跟当前用户有关。
// 把点赞数和"我赞过"塞进 `Song` 当成两个字段最省事，但接真后台时就要返工：缓存策略不同（metadata
// 可以长期缓存，viewer state 换个账号就错）、刷新频率不同、来源接口也可能不同。所以客户端也保持三个类型。

/// Engagement stats: shared by every viewer, changes all the time.
public struct SongStats: Codable, Hashable, Sendable {
    public let likeCount: Int

    public init(likeCount: Int) {
        self.likeCount = likeCount
    }
}

/// Viewer state: what the current user has done with this song.
public struct SongViewerState: Codable, Hashable, Sendable {
    public let isLiked: Bool

    public init(isLiked: Bool) {
        self.isLiked = isLiked
    }
}

/// One element of the catalog response: the three layers side by side, not merged.
public struct CatalogItem: Codable, Hashable, Sendable {
    public let song: Song
    public let stats: SongStats
    public let viewer: SongViewerState

    public init(song: Song, stats: SongStats, viewer: SongViewerState) {
        self.song = song
        self.stats = stats
        self.viewer = viewer
    }
}

/// Write-back seam for likes. Sets the *target* state (like or unlike), never "toggle": the
/// same request sent twice leaves the server where one request would — idempotent — so a
/// retry after a lost response can't count a like twice.
public protocol LikeWriting: Sendable {
    func setLiked(_ isLiked: Bool, songID: String) async throws
}

// MARK: - LikesStore
//
// **单一数据源 / single source of truth**: Library 和 Reels 两个 tab 显示同一个数字，两个 Feature
// 模块又互相不能 import，所以这份状态放在 CoreDomain，由组合根创建一次、注入两边。
//
// **乐观更新 / optimistic update**: 点一下界面立刻变，请求在后面发；失败了再回滚到服务器的状态。
// 难点在"回滚到哪"和"谁的结果算数"：
//   - 同一首歌的请求按顺序一个一个发（`writeChains`）。如果并发发出去，"赞、取消、赞、取消"四个
//     请求到达服务器的顺序不一定等于用户点的顺序，服务器最后可能停在"赞"。
//   - 屏幕上显示的是用户最后一次的选择（`displayed`）；`confirmed` 记录服务器确认过的状态。
//     还有请求没完成时，任何一个请求的结果都不去改屏幕，否则一个早先请求的失败会把用户更新的
//     选择冲掉。
//   - 队列清空时，屏幕 = 服务器确认的状态。最后一个请求成功时，两者本来就相等；最后一个失败时，
//     这一步就是回滚。
//   - 服务器快照（刷新列表带回来的数字）可能比本地的写更旧：一个列表请求在点赞之前发出、在点赞
//     写完之后才回来，带回的就是点赞前的数字。所以快照要带版本：发请求前用 `snapshotToken()`
//     记下当前的写序号，回来时凡是在这之后被写过（或者还在写）的歌，都跳过这份快照。只看"现在
//     还有没有请求在路上"是不够的——那个写可能已经完成了，旧快照照样会把它冲掉。

/// The single, app-wide owner of like counts and the viewer's liked state. Read by both tabs;
/// changed only through `toggle(songID:)` and `ingest(_:)`.
@MainActor
@Observable
public final class LikesStore {
    public struct Entry: Equatable, Sendable {
        public let likeCount: Int
        public let isLiked: Bool

        public init(likeCount: Int, isLiked: Bool) {
            self.likeCount = likeCount
            self.isLiked = isLiked
        }

        /// The same entry with `isLiked` set to `target`, counting the change the way the server
        /// does: setting the state it's already in changes nothing.
        func setting(isLiked target: Bool) -> Entry {
            guard target != isLiked else { return self }
            return Entry(likeCount: likeCount + (target ? 1 : -1), isLiked: target)
        }
    }

    /// What the screen shows: the user's latest choice.
    private var displayed: [String: Entry] = [:]
    @ObservationIgnored private var confirmed: [String: Entry] = [:]
    @ObservationIgnored private var pendingWriteCount: [String: Int] = [:]
    @ObservationIgnored private var writeChains: [String: Task<Void, Never>] = [:]
    /// Bumped on every toggle; `lastWriteSequence` records the value for each song's latest
    /// write, so a snapshot requested before that write can be recognized as older.
    @ObservationIgnored private var writeSequence = 0
    @ObservationIgnored private var lastWriteSequence: [String: Int] = [:]
    @ObservationIgnored private let writer: any LikeWriting

    public init(writer: any LikeWriting) {
        self.writer = writer
    }

    /// `nil` until the server has told us about this song.
    public func entry(for songID: String) -> Entry? {
        displayed[songID]
    }

    /// Identifies "the store's state when this catalog request was sent". Take it right before
    /// requesting, pass it to `ingest(_:snapshot:)` with the response.
    public struct SnapshotToken: Sendable {
        fileprivate let writeSequence: Int
    }

    public func snapshotToken() -> SnapshotToken {
        SnapshotToken(writeSequence: writeSequence)
    }

    /// Takes the server's numbers from a catalog response. Skips every song written since the
    /// request was sent, or still being written: for those, the response may predate the write.
    public func ingest(_ items: [CatalogItem], snapshot: SnapshotToken) {
        for item in items where pendingWriteCount[item.song.id, default: 0] == 0
            && lastWriteSequence[item.song.id, default: -1] < snapshot.writeSequence {
            let entry = Entry(likeCount: item.stats.likeCount, isLiked: item.viewer.isLiked)
            confirmed[item.song.id] = entry
            if displayed[item.song.id] != entry {
                displayed[item.song.id] = entry
            }
        }
    }

    /// Flips the liked state on screen immediately and sends one request with the new target
    /// state. Returns the new `isLiked`, or `nil` if the song's numbers aren't known yet.
    @discardableResult
    public func toggle(songID: String) -> Bool? {
        guard let current = displayed[songID] else { return nil }
        let target = !current.isLiked
        displayed[songID] = current.setting(isLiked: target)
        pendingWriteCount[songID, default: 0] += 1
        lastWriteSequence[songID] = writeSequence
        writeSequence += 1

        let previous = writeChains[songID]
        let writer = writer
        writeChains[songID] = Task { [weak self] in
            // Wait for the previous request for this song, so the server sees them in order.
            await previous?.value
            let succeeded: Bool
            do {
                try await writer.setLiked(target, songID: songID)
                succeeded = true
            } catch {
                succeeded = false
            }
            self?.finishWrite(songID: songID, target: target, succeeded: succeeded)
        }
        return target
    }

    private func finishWrite(songID: String, target: Bool, succeeded: Bool) {
        if succeeded, let serverState = confirmed[songID] {
            confirmed[songID] = serverState.setting(isLiked: target)
        }
        let remaining = pendingWriteCount[songID, default: 1] - 1
        pendingWriteCount[songID] = remaining
        guard remaining == 0 else { return }
        writeChains[songID] = nil
        if let serverState = confirmed[songID], displayed[songID] != serverState {
            displayed[songID] = serverState // rollback when the last write failed
        }
    }

    /// Test hook: returns once every queued write has finished. Polls the pending count and
    /// sleeps between checks instead of awaiting the chain tasks, so it can't spin on the main
    /// actor (and starve the writes it waits for) if a chain finishes before its count drains.
    func waitForPendingWrites() async {
        while pendingWriteCount.values.contains(where: { $0 > 0 }) {
            try? await Task.sleep(for: .milliseconds(2))
        }
    }
}
