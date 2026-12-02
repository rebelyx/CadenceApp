import CoreDomain
import Foundation
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - MVVM: View
//
// 绑定的是 `@ObservedObject`，不是别的 Feature 用的 `let` / `@Bindable`——因为
// `viewModel: ReelsViewModel` 是 `ObservableObject`（Combine 那一套），不是 `@Observable` 宏
// 生成的类型，属性包装器必须跟 ViewModel 自己选的可观察机制配对，不能混用。除此之外仍然是标准的
// MVVM View：只读 ViewModel 的状态来渲染，唯一改状态的入口是调用它的方法。
//
// **高频状态怎么进 cell**（见 `ReelsCollectionViewController` 顶部第 5 点）：这个 View 托管在
// `UIHostingConfiguration` 里，由它自己观察 ViewModel，进度每 0.2 秒一变时 SwiftUI 只更新受影响的
// 部分，UIKit 侧不需要 `reconfigureItems`。
//
// **ObservableObject 的粒度问题和应对**：`objectWillChange` 是整个对象一个信号，任何 `@Published`
// 变了，所有观察它的 View 都会重算 `body`（`@Observable` 是按属性追踪，没有这个问题）。所以这里
// 拆成两层：外层 `ReelsPageView` 只做"从 ViewModel 取出这一页需要的值"这件便宜的事；真正的布局在
// 只接收值的 `ReelsPageContent` 里，封面再下沉到 `ReelsCoverView`。SwiftUI 比较子 View 的输入，
// 输入没变就跳过它的 `body`，所以进度一跳，只有当前页的进度条那一小块真正重算，封面不会。
struct ReelsPageView: View {
    let song: Song
    @ObservedObject var viewModel: ReelsViewModel

    var body: some View {
        let isCurrent = song.id == viewModel.currentSongID
        // Read from the shared `@Observable` store in `body`, so SwiftUI re-renders this page
        // when its like state changes — including a change made from another tab.
        let like = viewModel.likes.entry(for: song.id)
        ReelsPageContent(
            song: song,
            coverData: viewModel.coverImagesBySongID[song.id],
            isCurrent: isCurrent,
            isPlaying: isCurrent && viewModel.isPlaying,
            currentTime: isCurrent ? viewModel.currentTime : 0,
            duration: isCurrent ? viewModel.duration : 0,
            pageLabel: pageLabel,
            overlaysHidden: isCurrent && viewModel.isFastForwarding,
            like: like,
            onTogglePlayPause: { viewModel.togglePlayPause() },
            onSeek: { viewModel.seek(to: $0) },
            onToggleLike: { viewModel.toggleLike(songID: song.id) }
        )
    }

    /// Derived from the ViewModel's song list, not passed in at cell-configure time: the cell
    /// registration only reruns on dequeue, so a position baked in there would go stale if the
    /// list ever changed while this page stayed on screen.
    private var pageLabel: String {
        let position = (viewModel.songs.firstIndex { $0.id == song.id } ?? 0) + 1
        return "\(position) / \(viewModel.songs.count)"
    }
}

/// One full-screen page. First pass at this used a plain fixed `.padding(.bottom, 40)` for the
/// title/artist block, which clipped against the home indicator / hidden-tab-bar area on real
/// layout — a guessed constant instead of the actual safe area. Reads `proxy.safeAreaInsets`
/// via `GeometryReader` instead, so the text block clears whatever the device's real safe area
/// is, not a number that happened to look fine in one screenshot.
private struct ReelsPageContent: View {
    let song: Song
    let coverData: Data?
    let isCurrent: Bool
    let isPlaying: Bool
    let currentTime: TimeInterval
    let duration: TimeInterval
    let pageLabel: String
    let overlaysHidden: Bool
    let like: LikesStore.Entry?
    let onTogglePlayPause: () -> Void
    let onSeek: (TimeInterval) -> Void
    /// Returns the new liked state, or `nil` if the song's numbers aren't loaded yet.
    let onToggleLike: () -> Bool?

    /// Hearts currently animating, one per not-liked → liked double-tap. View-local: purely
    /// visual, nothing else needs to know about them.
    @State private var bursts: [HeartBurst] = []

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .bottom) {
                ReelsCoverView(coverData: coverData)
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .clipped()

                LinearGradient(
                    colors: [.clear, .clear, .black.opacity(0.85)],
                    startPoint: .top,
                    endPoint: .bottom
                )

                // Double-tap anywhere on the page toggles the like. This layer sits *below* the
                // controls in the ZStack, as a sibling — not as a gesture on the whole page. That
                // placement is the point: a touch that lands on the play/pause button, the heart
                // button or the slider is hit-tested to that control and never reaches this
                // recognizer, so those controls respond immediately and a double-tap on
                // play/pause stays two play/pause taps.
                //
                // The first version attached `.onTapGesture(count: 2)` to the whole page instead,
                // assuming SwiftUI would give child buttons priority. Measured in the simulator,
                // it doesn't: every button tap waited for the double-tap to fail before firing
                // (a visible lag), and the second tap of a quick double-tap on play/pause was
                // swallowed. The same would happen with a UIKit tap recognizer on the collection
                // view, which also sees touches on the buttons and delays them while it waits for
                // a second tap (`delaysTouchesEnded`).
                //
                // Non-interactive text drawn above this layer (page label, title) opts out of hit
                // testing below, so a double-tap on it still reaches this layer. Paging needs no
                // failure requirement against this recognizer — a tap doesn't move, so it never
                // competes with the pan; the hold-to-2x recognizer is only recognized after
                // 0.35 s of holding, by which time a tap has already failed.
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2, coordinateSpace: .local) { location in
                        handleDoubleTap(at: location)
                    }

                // Top-CENTER page indicator ("2 / 9") — the affordance a full-screen feed always
                // has, so the viewer knows there's more than one item without swiping
                // blind. Centered, not top-leading: the system status bar's clock already owns
                // the top-left corner, and the first pass collided with it there.
                //
                // `proxy.safeAreaInsets.top` measured as ~0 here in practice (unlike `.bottom`,
                // which behaved correctly below) — nested `GeometryReader`s under
                // `containerRelativeFrame`/`.ignoresSafeArea()` don't reliably report the top
                // inset the same way. Rather than chase that further, a flat constant clearing
                // the Dynamic Island/status bar on every current device is the pragmatic,
                // visibly-correct choice over a "more correct in theory" value that measured
                // as effectively zero and rendered the indicator invisible under the status bar.
                VStack {
                    Text(pageLabel)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(.black.opacity(0.55), in: Capsule())
                        .padding(.top, 56)
                    Spacer()
                }
                .frame(maxWidth: .infinity)
                .allowsHitTesting(false)
                .opacity(overlaysHidden ? 0 : 1)

                // Bottom scrub bar + title/artist row + play-state badge. Padding is
                // `proxy.safeAreaInsets.bottom` plus a generous flat margin, not just the raw
                // inset: that measured correctly *only* while the tab bar was hidden (home
                // indicator alone, ~34pt); with the tab bar restored as a floating overlay, the
                // reported inset didn't grow to match the now-larger overlap,
                // and text tucked back in underneath it. Same lesson as the top indicator's
                // constant above: don't keep chasing a "properly reactive" safe-area value
                // through `.ignoresSafeArea()` + `containerRelativeFrame` when a generous fixed
                // floor is visibly correct.
                VStack(spacing: 10) {
                    if isCurrent {
                        Slider(
                            value: Binding(get: { currentTime }, set: onSeek),
                            in: 0...max(duration, 1)
                        )
                        .tint(.white)
                    }

                    HStack(alignment: .bottom, spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(song.title)
                                .font(.headline)
                                .lineLimit(2)
                            Text(song.artist)
                                .font(.subheadline)
                                .foregroundStyle(.white.opacity(0.75))
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .allowsHitTesting(false)

                        // Was purely decorative at first — looked exactly like a button, tapping
                        // it did nothing. Now a real play/pause toggle for the current song.
                        //
                        // 按钮图标表示"点了会发生什么"，不是"现在是什么状态"（HIG 的通用约定，
                        // Player 页的大按钮也是这样）：播放中显示暂停，暂停时显示播放。早先版本播放中
                        // 显示喇叭、暂停时显示暂停，把状态和动作混在一起，用户看到暂停图标会以为在播。
                        Button(action: onTogglePlayPause) {
                            Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                                .font(.title3)
                                .frame(width: 40, height: 40)
                                .background(.white.opacity(0.18), in: Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(isPlaying ? "Pause" : "Play")
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, max(proxy.safeAreaInsets.bottom, 34) + 70)
                .opacity(overlaysHidden ? 0 : 1)

                // Right-edge like button: outline = not liked by me, filled = liked. The heart
                // shows state, not the action — the near-universal convention for a like
                // control, unlike play/pause; VoiceOver gets the state as `.isSelected`.
                if let like {
                    Button {
                        onToggleLike()
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: like.isLiked ? "heart.fill" : "heart")
                                .font(.system(size: 30, weight: .semibold))
                                .foregroundStyle(like.isLiked ? Color.red : Color.white)
                                .contentTransition(.symbolEffect(.replace))
                            Text(like.likeCount, format: .number)
                                .font(.caption.weight(.semibold))
                                .monospacedDigit()
                                .contentTransition(.numericText(value: Double(like.likeCount)))
                        }
                        .frame(width: 56)
                        .shadow(color: .black.opacity(0.4), radius: 4)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Like")
                    .accessibilityValue("\(like.likeCount) likes")
                    .accessibilityAddTraits(like.isLiked ? .isSelected : [])
                    .padding(.trailing, 12)
                    .padding(.bottom, max(proxy.safeAreaInsets.bottom, 34) + 190)
                    .frame(width: proxy.size.width, height: proxy.size.height, alignment: .bottomTrailing)
                    .opacity(overlaysHidden ? 0 : 1)
                    .animation(.snappy(duration: 0.2), value: like)
                }

                ZStack {
                    ForEach(bursts) { burst in
                        HeartBurstView(tilt: burst.tilt)
                            .position(burst.location)
                    }
                }
                .frame(width: proxy.size.width, height: proxy.size.height)
                .allowsHitTesting(false)

                // The long-press's own feedback: every other floating control just disappears,
                // which on its own leaves no indication *why* — a simple centered badge saying
                // what's actually happening now stands in their place.
                if overlaysHidden {
                    Label("2x Speed", systemImage: "forward.fill")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.black.opacity(0.55), in: Capsule())
                        .frame(width: proxy.size.width, height: proxy.size.height, alignment: .center)
                }
            }
        }
        .foregroundStyle(.white)
        .background(Color.black)
        .animation(.easeInOut(duration: 0.15), value: overlaysHidden)
    }

    private func handleDoubleTap(at location: CGPoint) {
        let wasLiked = like?.isLiked
        guard let isLikedNow = onToggleLike() else { return }
        // Animation only on not liked → liked, matching the product rule; unliking is quiet.
        guard wasLiked == false, isLikedNow else { return }
        let burst = HeartBurst(location: location, tilt: .random(in: -18...18))
        bursts.append(burst)
        Task {
            try? await Task.sleep(for: .seconds(1))
            bursts.removeAll { $0.id == burst.id }
        }
    }
}

private struct HeartBurst: Identifiable {
    let id = UUID()
    let location: CGPoint
    let tilt: Double
}

/// The double-tap like animation: a heart pops in with a spring at the tap point, holds, then
/// floats up and fades. Driven by `keyframeAnimator` so scale, opacity and offset each follow
/// their own timeline from one trigger. `initialValue` is fully transparent on purpose: when
/// the keyframes finish, the animator falls back to it, so the heart must already be
/// invisible there rather than snapping back on screen.
private struct HeartBurstView: View {
    let tilt: Double
    @State private var started = false

    private struct Frame {
        var scale = 0.4
        var opacity = 0.0
        var offsetY = 0.0
    }

    var body: some View {
        Image(systemName: "heart.fill")
            .font(.system(size: 100))
            .foregroundStyle(Color.red.gradient)
            .shadow(color: .black.opacity(0.3), radius: 8)
            .rotationEffect(.degrees(tilt))
            .keyframeAnimator(initialValue: Frame(), trigger: started) { content, frame in
                content
                    .scaleEffect(frame.scale)
                    .opacity(frame.opacity)
                    .offset(y: frame.offsetY)
            } keyframes: { _ in
                KeyframeTrack(\.scale) {
                    SpringKeyframe(1.0, duration: 0.25, spring: .bouncy(extraBounce: 0.2))
                    LinearKeyframe(1.0, duration: 0.3)
                    CubicKeyframe(1.25, duration: 0.3)
                }
                KeyframeTrack(\.opacity) {
                    LinearKeyframe(1, duration: 0.06)
                    LinearKeyframe(1, duration: 0.49)
                    LinearKeyframe(0, duration: 0.3)
                }
                KeyframeTrack(\.offsetY) {
                    LinearKeyframe(0, duration: 0.55)
                    CubicKeyframe(-80, duration: 0.3)
                }
            }
            .onAppear { started = true }
    }
}

/// Decodes the JPEG off the main thread, once per distinct `coverData`. `UIImage(data:)` inside
/// `body` would decode on the main thread every time `body` ran; `byPreparingForDisplay()`
/// returns an already-decoded image, so drawing it later costs nothing extra on the main thread.
private struct ReelsCoverView: View {
    let coverData: Data?
    #if canImport(UIKit)
    @State private var image: UIImage?
    #endif

    var body: some View {
        #if canImport(UIKit)
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                Color.secondary.opacity(0.2)
            }
        }
        .task(id: coverData) {
            guard let coverData else {
                image = nil
                return
            }
            image = await UIImage(data: coverData)?.byPreparingForDisplay()
        }
        #else
        Color.secondary.opacity(0.2)
        #endif
    }
}
