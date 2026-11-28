import CoreDomain
import Foundation
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// One full-screen page. First pass at this used a plain fixed `.padding(.bottom, 40)` for the
/// title/artist block, which clipped against the home indicator / hidden-tab-bar area on real
/// layout — a guessed constant instead of the actual safe area. Reads `proxy.safeAreaInsets`
/// via `GeometryReader` instead, so the text block clears whatever the device's real safe area
/// is, not a number that happened to look fine in one screenshot.
struct ReelsPageView: View {
    let song: Song
    let coverData: Data?
    let isCurrent: Bool
    let isPlaying: Bool
    let currentTime: TimeInterval
    let duration: TimeInterval
    let pageLabel: String
    let overlaysHidden: Bool
    let onTogglePlayPause: () -> Void
    let onSeek: (TimeInterval) -> Void

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .bottom) {
                cover
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .clipped()

                LinearGradient(
                    colors: [.clear, .clear, .black.opacity(0.85)],
                    startPoint: .top,
                    endPoint: .bottom
                )

                // Top-CENTER page indicator ("2 / 9") — the affordance a real Reels/TikTok feed
                // always has, so the viewer knows there's more than one item without swiping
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
                .opacity(overlaysHidden ? 0 : 1)

                // Bottom scrub bar + title/artist row + play-state badge. Padding is
                // `proxy.safeAreaInsets.bottom` plus a generous flat margin, not just the raw
                // inset: that measured correctly *only* while the tab bar was hidden (home
                // indicator alone, ~34pt); with the tab bar restored as a floating overlay (see
                // `ReelsView`), the reported inset didn't grow to match the now-larger overlap,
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

                        // Was purely decorative at first — looked exactly like a button, tapping
                        // it did nothing. Now a real play/pause toggle for the current song.
                        Button(action: onTogglePlayPause) {
                            Image(systemName: isPlaying ? "speaker.wave.2.fill" : "pause.fill")
                                .font(.title3)
                                .frame(width: 40, height: 40)
                                .background(.white.opacity(0.18), in: Circle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, max(proxy.safeAreaInsets.bottom, 34) + 70)
                .opacity(overlaysHidden ? 0 : 1)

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

    @ViewBuilder
    private var cover: some View {
        #if canImport(UIKit)
        if let coverData, let uiImage = UIImage(data: coverData) {
            Image(uiImage: uiImage)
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
