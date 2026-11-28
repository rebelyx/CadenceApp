#if canImport(UIKit)
import CoreDomain
import Foundation
import SwiftUI
import UIKit

/// `UICollectionViewCell` hosting the existing SwiftUI `ReelsPageView` via `UIHostingConfiguration`
/// — the other half of the hybrid: UIKit owns the scroll surface and cell lifecycle
/// (`ReelsCollectionViewController`), SwiftUI still owns this page's declarative visual layout.
/// That split is deliberate, not a half-measure — the cover/gradient/overlay chrome here has no
/// scroll-performance or precise-lifecycle requirement of its own, so re-deriving it in UIKit
/// would just be busywork; the thing that actually needed UIKit was the scroll view and its
/// gesture/visibility callbacks, not every pixel on screen.
final class ReelsPageCell: UICollectionViewCell {
    func configure(
        song: Song,
        coverData: Data?,
        isCurrent: Bool,
        isPlaying: Bool,
        currentTime: TimeInterval,
        duration: TimeInterval,
        pageLabel: String,
        overlaysHidden: Bool,
        onTogglePlayPause: @escaping () -> Void,
        onSeek: @escaping (TimeInterval) -> Void
    ) {
        contentConfiguration = UIHostingConfiguration {
            ReelsPageView(
                song: song,
                coverData: coverData,
                isCurrent: isCurrent,
                isPlaying: isPlaying,
                currentTime: currentTime,
                duration: duration,
                pageLabel: pageLabel,
                overlaysHidden: overlaysHidden,
                onTogglePlayPause: onTogglePlayPause,
                onSeek: onSeek
            )
        }
        .margins(.all, 0)
    }
}
#endif
