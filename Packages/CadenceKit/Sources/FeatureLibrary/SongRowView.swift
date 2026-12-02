import CoreDomain
import CoreImage
import ImageIO
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Cover art loads via `.task(id:)`, not a hand-rolled `Task` the row owns and cancels itself.
/// `List` already tears a row's view down when it scrolls far enough off-screen and rebuilds
/// it when it scrolls back — which cancels this `.task` and re-runs it, exactly the "cancel
/// in-flight image loads on fast scroll" behavior, without any manual bookkeeping.
///
/// **Async Image 概念 / the `.task(id:)` idiom, generalized**: 异步加载图片这个操作本身很简单
/// （`await imageFetcher.fetchImageData(from:)`），真正容易出 bug 的是"什么时候该取消上一次还
/// 没完成的加载"——快速滑动列表时，如果每一行都老老实实等自己那次请求跑完再赋值，用户划走又划
/// 回来时，屏幕上可能同时有好几个行在恰好这个时刻不管三七二十一都写自己的 `imageData`，容易看到
/// 图片"跳错行"或者白白浪费一堆已经不需要的网络请求。`.task(id: song.id)` 把"取消"这件事完全
/// 交给 SwiftUI 的生命周期管理：`id` 参数变了（这一行被复用去显示别的歌），或者这个 View 从视图
/// 树里消失（划出屏幕），系统自动 cancel 掉上一个 `.task` 闭包里还在 `await` 的 Task，再决定要
/// 不要用新 `id` 重新跑一次——比自己攒一个 `Task?` 属性、在 `onDisappear`/`onChange` 里手动
/// `.cancel()`，样板代码少了一整层，`CarouselPageView`（FeaturePlayer）、`ReelsPageView` 的封面
/// 加载都是同一个套路。
///
/// **解码也要离开主线程 / decode off the main thread too**: 拿到的是 JPEG `Data`，`UIImage(data:)`
/// 本身很便宜，真正的解码发生在第一次绘制时，而且在主线程。写在 `body` 里，`body` 每重算一次就可能
/// 再解码一次。所以在 `.task` 里用 `byPreparingForDisplay()` 解码好再存进 `@State`，`body` 只负责
/// 显示一张已经解码完的图。`CarouselPageView`、`ReelsPageView` 的封面同理。
struct SongRowView: View {
    let song: Song
    /// Passed in as a value, not read from a store here: the row stays a plain function of its
    /// inputs, and `LibraryView` is the one place that observes where the number comes from.
    let likeCount: Int?
    let imageFetcher: any ImageFetching

    #if canImport(UIKit)
    @State private var image: UIImage?
    #endif
    @State private var glow: CGImage?

    var body: some View {
        HStack(spacing: 12) {
            cover
                .frame(width: 48, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: 6))

            VStack(alignment: .leading, spacing: 2) {
                Text(song.title)
                    .font(.body)
                Text(song.artist)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            // Display only. Hidden until the server has answered rather than showing a
            // placeholder "0", which would read as a real count.
            if let likeCount {
                Label {
                    Text(likeCount, format: .number)
                        .monospacedDigit()
                        .contentTransition(.numericText(value: Double(likeCount)))
                } icon: {
                    Image(systemName: "heart")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(likeCount) likes")
            }
        }
        .task(id: song.id) {
            guard let coverURL = song.coverURL else { return }
            let data = try? await imageFetcher.fetchImageData(from: coverURL)
            #if canImport(UIKit)
            let decoded = await data.flatMap(UIImage.init(data:))?.byPreparingForDisplay()
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) {
                image = decoded
            }
            #endif
            // Fixed (Track 5): the blur runs off the main thread, once per row appearance,
            // instead of inside `body` on every evaluation.
            if let data {
                glow = await Task.detached(priority: .userInitiated) { GlowRenderer.render(data) }.value
            }
        }
    }

    @ViewBuilder
    private var cover: some View {
        #if canImport(UIKit)
        if let image {
            Image(uiImage: image)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .background {
                    if let glow {
                        Image(decorative: glow, scale: 1).resizable().opacity(0.5)
                    }
                }
        } else {
            placeholder
        }
        #else
        placeholder
        #endif
    }

    private var placeholder: some View {
        RoundedRectangle(cornerRadius: 6)
            .fill(.secondary.opacity(0.2))
    }
}

/// Fixed (Track 5): one shared `CIContext` (creating one per call was the expensive part of the
/// original), and callers invoke this off the main thread. ImageIO + CoreImage only, so it
/// builds on the macOS host used for `swift test` too.
enum GlowRenderer {
    nonisolated(unsafe) private static let context = CIContext()

    static func render(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let decoded = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let input = CIImage(cgImage: decoded)
        let blurred = input.applyingGaussianBlur(sigma: 14).cropped(to: input.extent)
        return context.createCGImage(blurred, from: input.extent)
    }
}
