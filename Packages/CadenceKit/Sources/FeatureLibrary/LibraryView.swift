import CoreDomain
import SwiftUI

// MARK: - MVVM: View
//
// 这是 MVVM 里的 View 层：只读 `viewModel` 暴露出来的 `@Observable` 状态（`loadState`/`songs`）
// 来决定画什么，自己不发网络请求、不碰缓存、不知道 `SongCatalogFetching`/`ImageFetching` 这些
// 协议的存在——唯一会"发起动作"的地方是 `.task { await viewModel.load() }` 和 Retry 按钮里的
// `Task { await viewModel.load() }`，而且调的都是 ViewModel 暴露的方法，不是自己直接实现加载
// 逻辑。`onSelectSong` 闭包是这个 View 对外唯一的"发生了什么"信号，同样不知道点了之后外面会
// 怎么处理（是切 Tab？是塞进播放队列？），这个决定权在更上层的 `CadenceApp.RootView` ——
// MVVM 里 View 保持"笨"（dumb/presentational）到什么程度，这里是个具体例子。
public struct LibraryView: View {
    /// A plain `let`, not `@State`: this view doesn't own the view model, the app does.
    /// `@Observable` tracks whichever properties `body` reads, so no wrapper is needed for the
    /// view to re-render. Wrapping an injected object in `@State` would also silently ignore a
    /// different instance passed in later, since `@State` keeps only its first value.
    private let viewModel: LibraryViewModel
    private let onSelectSong: (Song) -> Void

    /// `onSelectSong` is the only thing this view exposes about "a song was tapped" — it has
    /// no idea a queue or a player exists on the other end, which is what keeps FeatureLibrary
    /// and FeaturePlayer from depending on each other.
    public init(viewModel: LibraryViewModel, onSelectSong: @escaping (Song) -> Void) {
        self.viewModel = viewModel
        self.onSelectSong = onSelectSong
    }

    public var body: some View {
        NavigationStack {
            Group {
                switch viewModel.loadState {
                case .loading:
                    ProgressView()
                case .failed:
                    // Distinct from "loading" and from a genuinely empty catalog — the
                    // simulated weak network's failureRate applies to this request too, and
                    // retrying already happens underneath (`RetryingSongCatalogFetcher`); this
                    // is only reached once those retries are exhausted, so it needs its own
                    // manual way back in rather than silently looking like an empty library.
                    ContentUnavailableView {
                        Label("Couldn't Load Songs", systemImage: "wifi.slash")
                    } description: {
                        Text("Check the simulated network conditions and try again.")
                    } actions: {
                        Button("Retry") {
                            Task { await viewModel.load() }
                        }
                    }
                case .loaded where viewModel.songs.isEmpty:
                    ContentUnavailableView(
                        "No Songs Yet",
                        systemImage: "music.note.list",
                        description: Text("The catalog is empty.")
                    )
                case .loaded:
                    List(viewModel.songs) { song in
                        SongRowView(
                            song: song,
                            likeCount: viewModel.likeCount(for: song.id),
                            imageFetcher: viewModel.imageFetcher
                        )
                            .contentShape(Rectangle())
                            .onTapGesture { onSelectSong(song) }
                    }
                }
            }
            .navigationTitle("Cadence")
            .task { await viewModel.load() }
        }
    }
}
