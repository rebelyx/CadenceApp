import Combine
import CoreDomain
import Foundation

// MARK: - MVVM: ViewModel（故意用"经典写法" / deliberately the "classic" flavor）
//
// Deliberately `ObservableObject` + `@Published` + Combine `.sink`/`.store(in:)`, NOT the
// `@Observable` macro used everywhere else in this app (`LibraryViewModel`, `PlayerViewModel`,
// `QueueStore`) — this ViewModel exists specifically to demonstrate the classic Combine-driven
// MVVM binding pattern, still extremely common in production codebases (especially ones mid-
// migration to Swift Concurrency), side by side with the modern approach, not to replace it.
//
// **两种 MVVM 绑定写法的直接对照 / same MVVM shape, two different binding mechanisms**：
// `ObservableObject` 协议 + `@Published` 属性包装器是 iOS 13 起就有的老写法——每个 `@Published`
// 属性变化时，Combine 在背后触发 `objectWillChange` 这个 `Publisher`，SwiftUI 通过
// `@StateObject`（View 自己创建并拥有它时）/ `@ObservedObject`（别人传进来时，比如
// `ReelsPageView`）订阅它来触发重绘；UIKit 侧则直接 `$property.sink`。`@Observable` 宏（Swift 5.9 起，`LibraryViewModel` 等用的）
// 做的是同一件事——"属性变了，通知 View 重绘"——但换了机制：宏在编译期展开出细粒度的属性级追踪
// （只有 View 实际读过的那些属性变化才会触发重绘，不需要 `@Published`；View 自己拥有它时用
// `@State`，别人传进来时用普通的 `let`，需要 `$` 双向绑定时用 `@Bindable`）。两者在"ViewModel 该长什么样"这件事上给出的
// 答案完全一样：都是"不 import SwiftUI 的 View 之外的一个可观察对象，持有状态、暴露方法"——区别
// 只在"可观察"这三个字具体怎么实现，MVVM 模式本身不因为选哪个而改变。
@MainActor
public final class ReelsViewModel: ObservableObject {
    @Published public private(set) var songs: [Song] = []
    @Published public private(set) var coverImagesBySongID: [String: Data] = [:]
    @Published public private(set) var currentSongID: String?
    @Published public private(set) var isPlaying = false
    @Published public private(set) var currentTime: TimeInterval = 0
    @Published public private(set) var duration: TimeInterval = 0
    /// Owned here, not by the view controller: the page's overlay (hide controls, show "2x")
    /// observes it the same way it observes playback state, so the controller never has to
    /// push it into cells by hand.
    @Published public private(set) var isFastForwarding = false
    /// Like counts and liked state, shared with the Library tab. An `@Observable` store, not
    /// `@Published` state on this `ObservableObject`: it's the app-wide single source of truth,
    /// and `ReelsPageView` reads it directly — SwiftUI tracks `@Observable` reads in `body` no
    /// matter which observation style the surrounding view model uses.
    public let likes: LikesStore

    private let catalog: any CombineSongCatalogFetching
    private let imageFetcher: any CombineImageFetching
    private let audioFetcher: any CombineAudioFetching
    private let engine: any AudioEnginePlaying & PlaybackRateControlling
    private let reelSongIDs: Set<String>

    private var cancellables = Set<AnyCancellable>()
    private var engineStateTask: Task<Void, Never>?
    private var playTask: Task<Void, Never>?
    /// The song the engine actually has loaded. Differs from `currentSongID` while a fetch/load
    /// is in flight — or forever, if leaving the screen cancelled that load.
    private var loadedSongID: String?
    /// Whether coming back to the screen should start sound again (see `screenWillAppear`).
    private var resumeOnReturn = false

    public init(
        catalog: any CombineSongCatalogFetching,
        imageFetcher: any CombineImageFetching,
        audioFetcher: any CombineAudioFetching,
        engine: any AudioEnginePlaying & PlaybackRateControlling,
        reelSongIDs: Set<String>,
        likes: LikesStore
    ) {
        self.catalog = catalog
        self.imageFetcher = imageFetcher
        self.audioFetcher = audioFetcher
        self.engine = engine
        self.reelSongIDs = reelSongIDs
        self.likes = likes
        observeEngineState()
        loadCatalog()
    }

    // A real crash hit during development, worth keeping as documentation (see also
    // `loadCoverImages` below, same fix applied): merely writing a closure literal *inside* a
    // `@MainActor` class's method makes that closure inherit `@MainActor` isolation from its
    // lexical context — regardless of whether its body ever touches `self` or any isolated
    // state. Combine's operator signatures (`map`, `sink`, ...) take plain, non-`@Sendable`
    // closures, so the compiler happily accepts a MainActor-isolated closure there — but at
    // *runtime*, `dataTaskPublisher` delivers on a CFNetwork background queue, and Combine
    // calls the closure directly on whatever thread that is, with no actor hop of its own.
    // Swift's runtime isolation check (`swift_task_checkIsolatedSwift`) then fires regardless
    // of the closure's body, crashing with `EXC_BREAKPOINT`
    // (`BUG IN CLIENT OF LIBDISPATCH: ... expected to execute on queue com.apple.main-thread`).
    // `.receive(on: DispatchQueue.main)` does not fix this either — it's a raw GCD re-dispatch,
    // not a real Swift Concurrency executor switch, so it doesn't change what the runtime
    // isolation check sees. The actual fix: mark every closure Combine will invoke `@Sendable`
    // (forcing it `nonisolated`, opting out of the ambient inheritance), pre-capture any
    // instance properties they need as local `let`s (a `@Sendable` closure can't implicitly
    // capture `self` on a non-`Sendable` class), and do the real actor hop with an explicit
    // `Task { @MainActor in ... }` wherever the result needs to reach `@Published` state.
    private func loadCatalog() {
        let snapshot = likes.snapshotToken()
        catalog.catalogPublisher()
            // The classic "map(handleResponse)" step — narrow the shared 17-song catalog down
            // to just this feed's songs, right in the response-handling chain.
            .map { @Sendable [reelSongIDs] items in items.filter { reelSongIDs.contains($0.song.id) } }
            .sink(
                receiveCompletion: { @Sendable _ in /* best-effort, matches the rest of the app */ },
                receiveValue: { @Sendable [weak self, snapshot] items in
                    Task { @MainActor in
                        guard let self else { return }
                        let songs = items.map(\.song)
                        self.likes.ingest(items, snapshot: snapshot)
                        self.songs = songs
                        self.loadCoverImages(for: songs)
                    }
                }
            )
            .store(in: &cancellables)
    }

    // **Async Image 概念 / this feature prefetches every cover up front, on purpose**: 跟
    // `SongRowView`/`CarouselPageView` 那种"每一行自己用 `.task(id:)` 按需加载"不同——Reels 一次
    // 性把 *当前 9 首全部* 封面都发出请求（下面这个方法），因为上下滑动可能瞬间划过好几首，"划到
    // 哪首才临时去请求那首的封面"会让快速连续滑动时明显看到封面从空白慢慢加载出来。
    //
    // `Publishers.MergeMany` 是这个"并发发出一堆同类型请求，谁先回来就先处理谁"想法的 Combine
    // 版本——概念上完全对应 `StreamingAudioEnginePlayer.scheduleAhead` 里 Swift Concurrency 的
    // `withTaskGroup`：`MergeMany` 吃一堆 `Publisher`，把它们的输出合并进*同一条*输出流，每个
    // 上游一有值就立刻转发，不等其他上游；`withTaskGroup` 吃一堆 `async` 任务，`for await` 逐个
    // 收*谁先完成就先给谁*的结果。两边解决的是同一类"一批独立的异步操作，等结果各自到达时分别
    // 处理"的问题，只是分别用 Combine 和 Swift Concurrency 的语汇表达。
    private func loadCoverImages(for songs: [Song]) {
        let imageFetcher = imageFetcher
        let perSongPublishers = songs.compactMap { @Sendable song -> AnyPublisher<(String, Data), Never>? in
            guard let url = song.coverURL else { return nil }
            return imageFetcher.imagePublisher(for: url)
                .map { @Sendable data in (song.id, data) }
                // One failed cover shouldn't cancel the whole merged subscription — it just
                // never contributes an entry, same failure mode as the async version's `try?`.
                .catch { @Sendable _ in Empty<(String, Data), Never>() }
                .eraseToAnyPublisher()
        }
        Publishers.MergeMany(perSongPublishers)
            .sink { @Sendable [weak self] songID, data in
                guard let self else { return }
                Task { @MainActor in
                    self.coverImagesBySongID[songID] = data
                }
            }
            .store(in: &cancellables)
    }

    private func observeEngineState() {
        let engine = engine
        engineStateTask = Task { [weak self] in
            for await state in engine.statesStream {
                guard let self else { return }
                self.isPlaying = state.isPlaying
                self.currentTime = state.currentTime
                self.duration = state.duration
            }
        }
    }

    /// Called once a page settles as "the one on screen" — fetches (via Combine) and plays that
    /// song, cancelling whatever the previous page was doing.
    public func songBecameVisible(_ song: Song) {
        guard song.id != currentSongID else { return }
        currentSongID = song.id
        loadedSongID = nil
        playTask?.cancel()
        let audioFetcher = audioFetcher
        let engine = engine
        playTask = Task { [weak self] in
            do {
                // Combine -> async/await bridge: `Publisher.values` is an `AsyncSequence`: a
                // single-shot `dataTaskPublisher` chain has exactly one value before it
                // completes, so the first element *is* the whole response. This is the
                // Apple-recommended way to consume an existing Combine pipeline from `async`
                // code without rewriting it — the mirror image of `RetryingImageFetcher`'s
                // plain `async` call being wrapped in a Combine `Future` if the reverse were
                // ever needed. A plain `for try await` loop (rather than `.first(where:)`)
                // sidesteps Swift 6 strict concurrency flagging a closure crossing into the
                // `AsyncSequence`'s nonisolated generic machinery.
                var data: Data?
                for try await value in audioFetcher.audioDataPublisher(songID: song.id).values {
                    data = value
                    break
                }
                guard let data else { return }
                guard !Task.isCancelled else { return }
                // `AVAudioFile` (the whole-file engine, `AVEngineAudioPlayer`) reads real file URLs, not the
                // simulated CDN's custom `cadence-cdn://` scheme — write the fetched bytes to
                // a temp file first, same shape as any real app handing a downloaded asset off
                // to a file-based decoder. A UUID suffix, not just `song.id`, avoids two
                // overlapping fetches for the *same* song (swipe back to it before the first
                // finished) racing to write the same path — cancellation isn't preemptive, so
                // without this an in-flight write from a superseded task could still land.
                let tempURL = FileManager.default.temporaryDirectory
                    .appendingPathComponent("\(song.id)-\(UUID().uuidString)-reel.wav")
                try data.write(to: tempURL, options: .atomic)
                guard !Task.isCancelled else { return }
                try await engine.load(url: tempURL)
                guard !Task.isCancelled else { return }
                self?.loadedSongID = song.id
                engine.play()
            } catch {
                // Best-effort, matches the rest of the app's playback error handling.
            }
        }
    }

    // MARK: - Leaving and returning to the screen
    //
    // **短视频的行业约定 / the short-video convention**: 上下滑走再滑回来 = 重新开始（`songBecameVisible`
    // 对新的一页总是从头加载）；切到别的 tab 再回来 = 同一条接着播，而且自动继续，不用再点。例外是
    // 用户自己按了暂停：那是用户的意图，回来以后保持暂停。
    //
    // 早先只有一个 `stop()`：离开时暂停，回来什么都不做。除了"回来不出声"，还有一个隐藏 bug：歌还在
    // 下载/加载时离开，`stop()` 取消了加载任务，但 `currentSongID` 已经是这首了，`songBecameVisible`
    // 的去重 guard 会挡住重新加载，这一页从此永远没声音。`loadedSongID` 把"选中了哪首"和"引擎里装的是
    // 哪首"分开记，回来时就能区分"接着播"和"重新加载"。

    /// Called when the Reels screen is about to go off screen (tab switch).
    public func screenWillDisappear() {
        // Resume later if sound was playing, or was about to (a load still in flight counts as
        // "about to" — the user never chose to pause it).
        resumeOnReturn = isPlaying || (currentSongID != nil && loadedSongID != currentSongID)
        playTask?.cancel()
        engine.pause()
    }

    /// Called when the Reels screen comes back on screen.
    public func screenWillAppear() {
        guard resumeOnReturn, let currentSongID else { return }
        resumeOnReturn = false
        if loadedSongID == currentSongID {
            engine.play()
        } else if let song = songs.first(where: { $0.id == currentSongID }) {
            // The load was cancelled on the way out; start it again for the same page.
            self.currentSongID = nil
            songBecameVisible(song)
        }
    }

    /// Wired to the tap on the bottom-right status badge — it was a purely decorative icon at
    /// first (looked exactly like a button, did nothing when tapped), which is worse than not
    /// having it at all.
    public func togglePlayPause() {
        isPlaying ? engine.pause() : engine.play()
    }

    /// Double-tap on a page, or the heart button: like ↔ unlike. Returns the new liked state
    /// (`nil` while the song's numbers aren't loaded yet), so the page knows whether to play the
    /// like animation.
    @discardableResult
    public func toggleLike(songID: String) -> Bool? {
        likes.toggle(songID: songID)
    }

    /// Backs the per-page scrub bar — `ReelsPageView` only renders/enables it for whichever
    /// page is actually current, so this is never called against a song that isn't playing.
    public func seek(to time: TimeInterval) {
        engine.seek(to: time)
    }

    /// Long-press-to-fast-forward, the standard short-video feed gesture: hold anywhere on the
    /// current page to preview at 2x while the floating controls get out of the way, let go to
    /// snap back to normal speed.
    public func setFastForward(_ isFastForwarding: Bool) {
        // Idempotency guard: a long-press recognizer reports `.changed` many times while held,
        // and `setPlaybackRate` is exactly the call a prior crash traced back to overlapping
        // with a song change on the same `AVAudioEngine`, so only real transitions reach it.
        guard isFastForwarding != self.isFastForwarding else { return }
        self.isFastForwarding = isFastForwarding
        engine.setPlaybackRate(isFastForwarding ? 2.0 : 1.0)
    }

    deinit {
        engineStateTask?.cancel()
        playTask?.cancel()
    }
}
