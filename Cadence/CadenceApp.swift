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
    /// **谁来创建、谁来持有 / who creates and owns the app's objects**: 长期存在的对象（ViewModel、
    /// Store、引擎）在 App 这一层创建一次，然后往下传。`App` 值每次启动只创建一次，所以这里的初始值
    /// 只执行一次（Apple 文档 "Managing model data in your app" 的示例就是这个写法）。
    ///
    /// 反例就是之前的 `RootView`：它用 `@State private var x = AppComposer.makeX()`。`@State` 只保留
    /// 第一次的值，但等号右边的表达式在每次 View 初始化时都会执行，于是每次 `RootView` 重新初始化，
    /// 都会新建一整套 ViewModel、音频引擎，然后立刻丢掉。Track 5 里 `RowLoadWatcher` 修完后还有
    /// 26 个实例活着，是同一个原因。这个坑不会马上表现成 bug，但它是错误的所有权模型。
    @State private var dependencies = AppComposer.makeDependencies()

    var body: some Scene {
        WindowGroup {
            RootView(dependencies: dependencies)
        }
    }
}

/// Composition-root coordinator: the one place that knows both FeatureLibrary and
/// FeaturePlayer exist, so tapping a song in the Library can load it into the shared
/// `QueueStore` and switch to the Player tab — without either Feature module importing
/// the other.
private struct RootView: View {
    /// A plain `let`: RootView doesn't own these objects, `CadenceApp` does. `@State` is only for
    /// state this view creates itself, like `selectedTab` below.
    let dependencies: AppDependencies
    @State private var selectedTab = Tab.library

    private enum Tab: Hashable {
        case library
        case player
        case reels
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            LibraryView(viewModel: dependencies.libraryViewModel) { song in
                dependencies.queueStore.send(.setSongs(dependencies.libraryViewModel.songs, startingAt: song.id))
                selectedTab = .player
            }
            .tabItem { Label("Library", systemImage: "music.note.list") }
            .tag(Tab.library)

            PlayerView(
                viewModel: dependencies.playerViewModel,
                queueStore: dependencies.queueStore,
                carouselImageFetcher: dependencies.carouselImageFetcher
            )
            .tabItem { Label("Player", systemImage: "play.circle") }
            .tag(Tab.player)

            // `ReelsUIKitScreen` bridges to a UIKit `UICollectionView` feed. See
            // `ReelsCollectionViewController`'s doc comment for why a vertical feed is the one
            // screen in this app that's worth dropping down to UIKit.
            ReelsUIKitScreen(viewModel: dependencies.reelsViewModel)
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
                dependencies.playerViewModel.pause()
            }
        }
    }
}
