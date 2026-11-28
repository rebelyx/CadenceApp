import CoreDomain
import Foundation
import SwiftUI

// MARK: - MVVM: View
//
// `PlayerView` 同时绑定了两个不同角色的状态源，是个值得注意的细节：`viewModel`
// （`PlayerViewModel`）是这个屏幕私有的 ViewModel，只管"引擎播放机制"（播/暂停/进度/淡入淡出）；
// `queueStore`（`QueueStore`）是跨屏幕共享的 Store，管"播放列表里现在是哪首歌"。View 层负责把
// 两者*粘在一起*——`.task(id: queueStore.queue.currentSong?.id)` 一看到 Store 里的"当前歌"变了
// 就调用 ViewModel 的 `crossfadeToCurrentQueueSong`——但这份"粘合逻辑"只活在 View 里，两个
// 状态源互相之间从未直接引用对方（`PlayerViewModel` 不 import `QueueStore` 的类型，反之亦然）。
public struct PlayerView: View {
    @State private var viewModel: PlayerViewModel
    @Bindable private var queueStore: QueueStore
    private let carouselImageFetcher: any ImageFetching
    @State private var isShowingQueue = false

    public init(
        viewModel: PlayerViewModel,
        queueStore: QueueStore,
        carouselImageFetcher: any ImageFetching
    ) {
        _viewModel = State(wrappedValue: viewModel)
        self.queueStore = queueStore
        self.carouselImageFetcher = carouselImageFetcher
    }

    public var body: some View {
        NavigationStack {
            Group {
                if let song = queueStore.queue.currentSong {
                    playerContent(for: song)
                } else {
                    ContentUnavailableView(
                        "Nothing Queued",
                        systemImage: "music.note.list",
                        description: Text("Pick a song from the Library to start playing.")
                    )
                }
            }
            .navigationTitle("Player")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        isShowingQueue = true
                    } label: {
                        Image(systemName: "list.bullet")
                    }
                }
            }
            .sheet(isPresented: $isShowingQueue) {
                QueueView(queueStore: queueStore)
            }
        }
        .onAppear {
            // Set once — PlayerViewModel doesn't know about QueueStore, so the "what happens
            // when a song finishes" policy is wired here, not inside the view model.
            guard viewModel.onPlaybackFinished == nil else { return }
            viewModel.onPlaybackFinished = { queueStore.send(.next) }
        }
        .task(id: queueStore.queue.currentSong?.id) {
            guard let song = queueStore.queue.currentSong else { return }
            // Crossfade-lite is now the one place every kind of song change (library tap,
            // prev/next buttons, natural auto-advance, carousel swipe) transitions playback.
            await viewModel.crossfadeToCurrentQueueSong(song)
        }
    }

    private func playerContent(for song: Song) -> some View {
        VStack(spacing: 24) {
            VStack(spacing: 4) {
                Text(song.title)
                    .font(.title3)
                    .multilineTextAlignment(.center)
                Text(song.artist)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal)

            // The cover *is* the carousel — swiping it left/right changes the song directly, no
            // separate full-screen page to tap into first. Left un-padded (full row width) so
            // the current card can sit centered and larger with the prev/next covers peeking in
            // at its edges — that partial peek is the "you can swipe here" indicator.
            CarouselView(
                queueStore: queueStore,
                imageFetcher: carouselImageFetcher,
                centerCardHeight: 235
            )

            VStack(spacing: 24) {
                Slider(
                    value: Binding(
                        get: { viewModel.state.currentTime },
                        set: { viewModel.seek(to: $0) }
                    ),
                    in: 0...max(viewModel.state.duration, 1)
                )

                HStack {
                    Text(Self.formatted(viewModel.state.currentTime))
                    Spacer()
                    Text(Self.formatted(viewModel.state.duration))
                }
                .font(.caption)
                .foregroundStyle(.secondary)

                HStack(spacing: 32) {
                    Button {
                        queueStore.send(.previous)
                    } label: {
                        Image(systemName: "backward.fill").font(.title2)
                    }

                    Button {
                        viewModel.togglePlayPause()
                    } label: {
                        Image(systemName: viewModel.state.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                            .font(.system(size: 64))
                    }

                    Button {
                        queueStore.send(.next)
                    } label: {
                        Image(systemName: "forward.fill").font(.title2)
                    }
                }
            }
            .padding(.horizontal)
        }
        .padding(.vertical)
    }

    private static func formatted(_ time: TimeInterval) -> String {
        let total = Int(time.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
