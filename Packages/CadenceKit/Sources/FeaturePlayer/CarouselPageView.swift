import CoreDomain
import Foundation
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// One page of the cover carousel, sized to whatever slot the caller gives it (a small inline
/// card in `PlayerView`, not a full screen). Its own `.task(id:)` for cover art — same idiom as
/// `SongRowView` — gets cancelled for free the moment `LazyHStack` tears this page's view down
/// because it scrolled far enough off-screen, no manual bookkeeping needed.
struct CarouselPageView: View {
    let song: Song
    let imageFetcher: any ImageFetching
    let size: CGSize

    #if canImport(UIKit)
    @State private var image: UIImage?
    #endif

    var body: some View {
        cover
            .frame(width: size.width, height: size.height)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .task(id: song.id) {
                guard let url = song.coverURL else { return }
                let data = try? await imageFetcher.fetchImageData(from: url)
                #if canImport(UIKit)
                // Decoded here, off the main thread, not by `UIImage(data:)` inside `body`
                // (see `SongRowView`'s doc comment).
                let decoded = await data.flatMap(UIImage.init(data:))?.byPreparingForDisplay()
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.2)) {
                    image = decoded
                }
                #endif
            }
    }

    @ViewBuilder
    private var cover: some View {
        #if canImport(UIKit)
        if let image {
            Image(uiImage: image)
                .resizable()
                .aspectRatio(contentMode: .fill)
        } else {
            Color.secondary.opacity(0.2)
        }
        #else
        Color.secondary.opacity(0.2)
        #endif
    }
}
