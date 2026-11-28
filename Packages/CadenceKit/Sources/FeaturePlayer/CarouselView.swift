import CoreDomain
import SwiftUI

/// Inline cover carousel — lives directly in `PlayerView`'s artwork slot, not pushed as its own
/// screen. Swiping only ever does one thing — `queueStore.send(.selectSong(id:))` — there's no
/// separate "carousel's own current index"; `PlayerView`'s existing
/// `.task(id: queueStore.queue.currentSong?.id)` (now crossfading instead of a hard cut) is
/// what actually drives playback, so this view stays decoupled from `PlayerViewModel` entirely.
///
/// Full-width "peek" layout: the current card sits centered at full size with the prev/next
/// covers peeking in at the edges, scaled down via `.scrollTransition` — the partial neighbor is
/// the affordance that tells the user "swipe here" without any extra label.
///
/// **MVVM 里它是什么角色 / a View with no ViewModel, by design**: `CarouselView` 不持有任何
/// 专属 ViewModel——它拿到的 `queueStore`/`imageFetcher` 都是调用方（`PlayerView`）传进来的
/// 依赖，自己只有一个纯 UI 用途的 `@State private var visiblePageID`。这跟"每个 View 都该有个
/// ViewModel"的刻板印象不同：足够小、状态足够简单、不需要独立测试业务逻辑的 View，直接接收上级
/// 传下来的依赖和共享状态就够了，不必强行包一层只做转发的 ViewModel。
public struct CarouselView: View {
    let queueStore: QueueStore
    let imageFetcher: any ImageFetching
    let centerCardHeight: CGFloat

    /// `scrollPosition(id:)` updates continuously as a finger drags or a fling decelerates —
    /// every page it passes over lands here, not just the one it settles on.
    @State private var visiblePageID: String?

    public init(queueStore: QueueStore, imageFetcher: any ImageFetching, centerCardHeight: CGFloat) {
        self.queueStore = queueStore
        self.imageFetcher = imageFetcher
        self.centerCardHeight = centerCardHeight
    }

    public var body: some View {
        GeometryReader { proxy in
            carousel(width: proxy.size.width)
        }
        .frame(height: centerCardHeight)
        .onAppear {
            visiblePageID = queueStore.queue.currentSongID
        }
        .onChange(of: queueStore.queue.currentSongID) { _, newValue in
            // Reverse direction of the same sync: a song finishing naturally (or a queue edit
            // made from the Queue sheet) must move the carousel too, not just react to swipes.
            guard visiblePageID != newValue else { return }
            withAnimation { visiblePageID = newValue }
        }
        .task(id: visiblePageID) {
            // Debounce-via-cancellation: every page a fast swipe passes through starts this
            // same task, sleeping 220ms before committing. The next page's id change cancels
            // it immediately — only a page the finger actually settles on survives long enough
            // to call `selectSong`, which is what keeps the sound from lagging the picture.
            guard let visiblePageID, visiblePageID != queueStore.queue.currentSongID else { return }
            try? await Task.sleep(for: .milliseconds(220))
            guard !Task.isCancelled else { return }
            queueStore.send(.selectSong(id: visiblePageID))
        }
        .task(id: queueStore.queue.currentSongID) {
            // Same "have the next window ready before it's asked for" idea as chunk
            // prefetching, applied to cover art: warm the immediate neighbors' images into
            // `imageFetcher`'s cache as soon as the current song settles, so a mid-drag peek at
            // prev/next never shows a blank window while the (simulated weak) network catches up.
            //
            // TaskGroup 概念详解见 `StreamingAudioEnginePlayer.scheduleAhead` 那份注释——这里是
            // 同一个工具的另一处应用：并发数量固定是 2（prev + next），本可以用 `async let` 写，
            // 这里选 `withTaskGroup` 是因为 `neighbor?.coverURL` 可能是 `nil`（比如没有上一首），
            // 实际发出去的并发请求数是 0/1/2 中的某一个，运行时才知道具体是几个。
            await withTaskGroup(of: Void.self) { group in
                for neighbor in [queueStore.queue.previousSong, queueStore.queue.nextSong] {
                    guard let url = neighbor?.coverURL else { continue }
                    group.addTask { _ = try? await imageFetcher.fetchImageData(from: url) }
                }
            }
        }
    }

    private func carousel(width: CGFloat) -> some View {
        let cardWidth = width * 0.56
        let sidePadding = (width - cardWidth) / 2

        return ScrollView(.horizontal) {
            LazyHStack(spacing: 14) {
                ForEach(queueStore.queue.songs) { song in
                    CarouselPageView(
                        song: song,
                        imageFetcher: imageFetcher,
                        size: CGSize(width: cardWidth, height: centerCardHeight)
                    )
                    .scrollTransition(.interactive) { content, phase in
                        content
                            .scaleEffect(phase.isIdentity ? 1 : 0.82)
                            .opacity(phase.isIdentity ? 1 : 0.78)
                    }
                }
            }
            .scrollTargetLayout()
        }
        // **吸附、位置、两侧留白必须用同一套坐标 / snapping, position and side inset must agree**:
        // 早先版本用 `.padding(.horizontal, sidePadding)` 包在滚动内容里，再配不带 anchor 的
        // `.scrollPosition(id:)`。三者各说各话：padding 只是"内容更宽了"，`.viewAligned` 不知道这段留白
        // 是给居中用的；不带 anchor 的 `scrollPosition` 按视图前缘定位、也按前缘报告"当前是哪一页"
        // （停稳时最靠前的是左边露出来的那张上一首）。结果有两个症状，同一个根因：
        //   1. 程序切歌（Next、自动下一首）时，`scrollPosition` 把卡片滚到它理解的位置，停在离居中
        //      约 1/4 页的地方，之后没有任何手势触发吸附来纠正。
        //   2. 从这个歪的位置往一个方向拖，要拖过远超一半的距离才算翻页，松手就弹回原歌；反方向则很容易。
        // 标准写法（Apple 的 "peek" 轮播示例）：两侧留白用 `contentMargins(for: .scrollContent)`，
        // `.viewAligned` 会把它当成对齐的基准；`scrollPosition` 用 `anchor: .center`，"滚到哪页"和
        // "现在是哪页"都按屏幕中心算。三者共用一个"居中"的定义，程序滚动和手指拖拽才会停在同一个位置。
        .contentMargins(.horizontal, sidePadding, for: .scrollContent)
        // 原生分页组件本身就正确处理了"停顿取消 vs 轻扫提交"，不需要额外写自定义 UIPanGestureRecognizer 阈值逻辑（那样反而是重造轮子）。
        // The native paging component already gets "hold-still cancels vs. quick-flick commits" right for free — no custom UIPanGestureRecognizer threshold logic needed (that would just be reinventing it).
        .scrollTargetBehavior(.viewAligned)
        .scrollPosition(id: $visiblePageID, anchor: .center)
        .scrollIndicators(.hidden)
    }
}
