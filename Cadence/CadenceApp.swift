//
//  CadenceApp.swift
//  Cadence
//
//  Created by Xie, Yuxiao on 9/27/26.
//

import CoreDomain
import FeatureLibrary
import FeaturePlayer
import FeatureReels
import SwiftUI

@main
struct CadenceApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
        }
    }
}

/// Composition-root coordinator: the one place that knows both FeatureLibrary and
/// FeaturePlayer exist, so tapping a song in the Library can load it into the shared
/// `QueueStore` and switch to the Player tab — without either Feature module importing
/// the other.
private struct RootView: View {
    @State private var libraryViewModel = AppComposer.makeLibraryViewModel()
    @State private var playerViewModel = AppComposer.makePlayerViewModel()
    @State private var queueStore = AppComposer.makeQueueStore()
    private let carouselImageFetcher = AppComposer.makeCarouselImageFetcher()
    // `@StateObject`, not `@State` — `ReelsViewModel` is a Combine-era `ObservableObject`,
    // not an `@Observable` class, so it needs the wrapper that matches that protocol.
    @StateObject private var reelsViewModel = AppComposer.makeReelsViewModel()
    @State private var selectedTab = Tab.library

    private enum Tab: Hashable {
        case library
        case player
        case reels
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            LibraryView(viewModel: libraryViewModel) { song in
                queueStore.send(.setSongs(libraryViewModel.songs, startingAt: song.id))
                selectedTab = .player
            }
            .tabItem { Label("Library", systemImage: "music.note.list") }
            .tag(Tab.library)

            PlayerView(
                viewModel: playerViewModel,
                queueStore: queueStore,
                carouselImageFetcher: carouselImageFetcher
            )
            .tabItem { Label("Player", systemImage: "play.circle") }
            .tag(Tab.player)

            // `ReelsUIKitScreen` bridges to a UIKit `UICollectionView` feed. See
            // `ReelsCollectionViewController`'s doc comment for why a vertical feed is the one
            // screen in this app that's worth dropping down to UIKit.
            ReelsUIKitScreen(viewModel: reelsViewModel)
                .ignoresSafeArea()
                .tabItem { Label("Reels", systemImage: "play.square.stack") }
                .tag(Tab.reels)
        }
        // Reels wants exclusive audio focus while it's the active tab (its whole premise is
        // "the video/audio you're looking at right now"), so entering it pauses whatever
        // Player was doing. The reverse direction needs no code here:
        // `ReelsCollectionViewController.viewWillDisappear` pauses its own engine whenever the
        // tab is left. (TabView does NOT tear tab content down on switch: the Reels view
        // controller lives for the whole session, measured in Track 5.) FeatureLibrary/FeaturePlayer/FeatureReels still
        // never import each other — this cross-feature coordination lives only here, in the
        // composition root that already owns both view models.
        .onChange(of: selectedTab) { _, newValue in
            if newValue == .reels {
                playerViewModel.pause()
            }
        }
    }
}
