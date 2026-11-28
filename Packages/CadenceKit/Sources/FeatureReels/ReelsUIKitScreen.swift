#if canImport(UIKit)
import SwiftUI

/// The real entry point into Reels — wraps `ReelsCollectionViewController` for use inside the
/// SwiftUI `TabView` in `CadenceApp`. This is the other direction of the same hybrid: a UIKit
/// screen hosted inside an otherwise-SwiftUI app shell, exactly how a real app would embed one
/// performance-critical UIKit screen without rewriting its whole navigation shell in UIKit too.
public struct ReelsUIKitScreen: UIViewControllerRepresentable {
    private let viewModel: ReelsViewModel

    public init(viewModel: ReelsViewModel) {
        self.viewModel = viewModel
    }

    public func makeUIViewController(context: Context) -> ReelsCollectionViewController {
        ReelsCollectionViewController(viewModel: viewModel)
    }

    public func updateUIViewController(_ uiViewController: ReelsCollectionViewController, context: Context) {
        // Nothing to push down here — the view controller observes `viewModel` directly via
        // Combine, so it doesn't need SwiftUI's own diffing to tell it something changed.
    }
}
#endif
