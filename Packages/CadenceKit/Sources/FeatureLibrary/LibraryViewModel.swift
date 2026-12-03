import CoreDomain
import Observation

// MARK: - MVVM: ViewModel
//
// 这是 MVVM 里的 ViewModel 层：把 Model 层（`SongCatalogFetching`/`SongCatalogCaching`/
// `ImageFetching`——都定义在 CoreDomain，是这套 MVVM 里的"Model"，即领域协议 + 数据）转换成
// `LibraryView` 能直接绑定渲染的状态（`songs`/`loadState`），并且这个转换过程完全不 `import
// SwiftUI`——这是判断"这是不是一个干净的 ViewModel"最直接的信号：如果一个 ViewModel 文件需要
// import SwiftUI 才能编译，通常说明它偷偷混进了 View 该管的东西。`@Observable`（Swift
// 5.9+ 的宏，对比 `ReelsViewModel` 用的更老的 `ObservableObject` + `@Published`——两种写法在
// 这个项目里刻意并存，为的是"两种 MVVM 绑定方式都要会"这个知识点）自动帮 `songs`/`loadState`
// 生成变更追踪，`LibraryView` 里一个普通的 `let viewModel: LibraryViewModel` 就能在这些属性
// 变化时自动重新渲染：追踪发生在 `body` 读取属性的那一刻，不需要任何属性包装器。
@MainActor
@Observable
public final class LibraryViewModel {
    public enum LoadState: Equatable, Sendable {
        case loading
        case loaded
        case failed
    }

    public private(set) var songs: [Song] = []
    public private(set) var loadState: LoadState = .loading
    public let imageFetcher: any ImageFetching

    private let catalog: SongCatalogFetching
    private let catalogCache: any SongCatalogCaching
    /// Shared with Reels (single source of truth, created in the composition root), so a like
    /// there shows up in this list without either feature knowing about the other.
    private let likes: LikesStore

    public init(
        catalog: SongCatalogFetching,
        imageFetcher: any ImageFetching,
        catalogCache: any SongCatalogCaching,
        likes: LikesStore
    ) {
        self.catalog = catalog
        self.imageFetcher = imageFetcher
        self.catalogCache = catalogCache
        self.likes = likes
    }

    /// `nil` until the server has answered: counts are live data and aren't in the disk cache.
    public func likeCount(for songID: String) -> Int? {
        likes.entry(for: songID)?.likeCount
    }

    public func load() async {
        // Cold-start non-negotiable: the Library must never render an empty list just because
        // the network hasn't answered yet — show the last good catalog immediately, then
        // refresh underneath it. Real streaming apps all do some form of
        // cache-first / stale-while-revalidate for exactly this reason; a blank screen behind a
        // network round-trip that might fail anyway is the one genuinely wrong answer.
        if let cached = catalogCache.loadCachedCatalog(), !cached.isEmpty {
            songs = cached
            loadState = .loaded
        }

        let snapshot = likes.snapshotToken()
        if let fetched = try? await catalog.fetchCatalog() {
            let fetchedSongs = fetched.map(\.song)
            songs = fetchedSongs
            loadState = .loaded
            likes.ingest(fetched, snapshot: snapshot)
            // Metadata only: stats and viewer state are live, and last launch's "liked" would be
            // wrong now. The cache's job is "never show an empty list", which metadata alone
            // does; counts appear once the server answers.
            catalogCache.store(fetchedSongs)
        } else if songs.isEmpty {
            // No cache and the network (already retried underneath, see
            // `RetryingSongCatalogFetcher`) still failed — genuinely nothing to show.
            loadState = .failed
        }
        // else: the refresh failed but a cached list is already on screen — stay `.loaded` and
        // keep showing it rather than regressing a perfectly good list to an error state.
    }
}
