import CoreDomain
import SwiftUI

// MARK: - MVVM: View
//
// 绑定的是 `@ObservedObject`，不是别的 Feature 用的 `@State`/`@Bindable`——因为
// `viewModel: ReelsViewModel` 是 `ObservableObject`（Combine 那一套），不是 `@Observable` 宏
// 生成的类型，两种绑定属性包装器必须跟 ViewModel 自己选的可观察机制配对，不能混用。除此之外这
// 仍然是标准的 MVVM View：只读 `viewModel.songs`/`.currentSongID`/`.isPlaying` 等状态来渲染，
// 唯一改状态的入口是调用 `viewModel.songBecameVisible(_:)`/`.setFastForward(_:)` 这些方法。
//
// Kept compiling, not called from anywhere real — `ReelsUIKitScreen`/`ReelsCollectionViewController`
// is the version actually wired into `CadenceApp` now. Left here deliberately as the SwiftUI
// side of the comparison.

/// Full-screen vertical pager over this feature's song set — TikTok/Reels style: enter the tab and
/// the first song auto-plays; swipe up (scroll down) to advance, and the next song starts
/// playing right away, not after a long "did you really mean to swipe" debounce like the
/// horizontal Now Playing carousel. A vertical feed commits fully per swipe (there's no "peek
/// at the next card while still deciding" the way the carousel's continuous horizontal drag
/// has), so a short 100ms settle — just enough to collapse a fast multi-page fling into one
/// `songBecameVisible` call — is the right amount of debounce, not zero and not 220ms.
public struct ReelsView: View {
    @ObservedObject private var viewModel: ReelsViewModel
    @State private var visiblePageID: String?
    // Single flag, not per-page: only one page is ever actually current, so there's no need to
    // track "which page is being long-pressed" — whichever one the finger is on *is* the
    // current one.
    //
    // Backed by `FastForwardPressGesture`, not SwiftUI's `.onLongPressGesture` — see that file
    // for why this needs real `UIGestureRecognizerDelegate`-level precedence against the
    // `ScrollView`'s pan gesture instead of another heuristic tuned to "usually" not conflict
    // with it (the two previous attempts at this exact spot, both dead ends: a crash from the
    // two gestures racing, then dead scrolling from trying to out-race the `ScrollView` instead).
    @State private var isFastForwarding = false

    public init(viewModel: ReelsViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        ScrollView(.vertical) {
            LazyVStack(spacing: 0) {
                ForEach(Array(viewModel.songs.enumerated()), id: \.element.id) { index, song in
                    let isCurrent = song.id == viewModel.currentSongID
                    ReelsPageView(
                        song: song,
                        coverData: viewModel.coverImagesBySongID[song.id],
                        isCurrent: isCurrent,
                        isPlaying: viewModel.isPlaying && isCurrent,
                        currentTime: isCurrent ? viewModel.currentTime : 0,
                        duration: isCurrent ? viewModel.duration : 0,
                        pageLabel: "\(index + 1) / \(viewModel.songs.count)",
                        overlaysHidden: isFastForwarding,
                        onTogglePlayPause: { viewModel.togglePlayPause() },
                        onSeek: { viewModel.seek(to: $0) }
                    )
                    .containerRelativeFrame([.horizontal, .vertical])
                    #if canImport(UIKit)
                    .gesture(
                        FastForwardPressGesture(
                            minimumPressDuration: 0.35,
                            allowableMovement: 10,
                            onPressingChanged: { pressing in
                                isFastForwarding = pressing
                                viewModel.setFastForward(pressing)
                            }
                        )
                    )
                    #else
                    .onLongPressGesture(
                        minimumDuration: 0.35,
                        maximumDistance: 10,
                        pressing: { pressing in
                            isFastForwarding = pressing
                            viewModel.setFastForward(pressing)
                        },
                        perform: {}
                    )
                    #endif
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $visiblePageID)
        .scrollIndicators(.hidden)
        // No `.scrollDisabled`/`.onChange` backstop needed here (a previous attempt had one): with
        // `FastForwardPressGesture` making the `ScrollView`'s own pan gesture require this
        // long-press to fail before it can begin, the scroll position structurally cannot move
        // once fast-forward is engaged — there's no drift left to revert.
        // Full-bleed content sits *behind* the tab bar (extends into its safe area), the tab
        // bar floats on top as its usual translucent overlay — the tab bar is never hidden.
        // An earlier pass used `.toolbarVisibility(.hidden, for: .tabBar)` to get a "fuller"
        // full screen, which meant there was no way to leave this tab at all once on it: no
        // back button, no visible tab bar, nothing tappable. "Full screen" here means the
        // content reaches every edge, not that the tab bar gets suppressed to make room for it.
        .ignoresSafeArea()
        .onAppear {
            guard visiblePageID == nil else { return }
            visiblePageID = viewModel.songs.first?.id
        }
        .onChange(of: viewModel.songs) { _, newSongs in
            guard visiblePageID == nil else { return }
            visiblePageID = newSongs.first?.id
        }
        .task(id: visiblePageID) {
            guard let visiblePageID else { return }
            try? await Task.sleep(for: .milliseconds(100))
            guard !Task.isCancelled else { return }
            guard let song = viewModel.songs.first(where: { $0.id == visiblePageID }) else { return }
            viewModel.songBecameVisible(song)
        }
        .onDisappear {
            viewModel.stop()
        }
    }
}
