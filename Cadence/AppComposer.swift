import CoreAudioEngine
import CoreCache
import CoreDomain
import CoreNetworking
import FeatureLibrary
import FeaturePlayer
import FeatureReels
import Foundation

/// Composition root — the only place in the app that knows concrete Core* types. Feature layers
/// only ever see the CoreDomain protocols injected here; `FeatureLibrary`/`FeaturePlayer`/
/// `FeatureReels` never import each other, and every cross-feature wire-up (which fetcher, which
/// cache, which cache *instance*) happens only in this one file.
///
/// Why the layers are drawn this way:
/// - Plain constructor injection, no DI container: at this scale a container adds indirection
///   without paying for itself, and explicit constructors keep the wiring greppable.
/// - The audio engine sits behind `AudioEnginePlaying` in its own module because
///   `AVAudioEngine`/`AVAudioSession` are hardware-backed and awkward to build in a unit test;
///   behind the protocol, `PlayerViewModel` is tested against a fake engine.
/// - Caches are never visible to Feature code: hit/miss/eviction is "how do we serve this fast a
///   second time", a detail of fetching. A cache-checking decorator sits behind the fetching
///   protocol and is composed here, so a view model can't get eviction wrong.
/// - No app-wide MVI: Action/Reducer boilerplate pays off only where a screen has many
///   interdependent transitions. The playback queue is that screen (`PlaybackQueue.applying(_:)`
///   is its reducer); the list and transport controls stay plain MVVM.
/// - Core modules never import each other; this file is the only place they all meet, so it is
///   the only place a dependency cycle between them could be introduced.
@MainActor
enum AppComposer {
    private struct CatalogEntry {
        let id: String
        let title: String
        let audioFilename: String
        let coverFilename: String
    }

    private static let artist = "Traditional Guqin Repertoire"

    /// The 17 bundled recordings, paired positionally with the 17 bundled covers. Filenames
    /// carry the Chinese title alongside the English one; two obvious typos in the source
    /// filenames ("Remebering", "theTune") are corrected here since this becomes user-facing
    /// text, not just a file path.
    private static let catalogEntries: [CatalogEntry] = [
        CatalogEntry(id: "song1", title: "Remembering an Old Friend", audioFilename: "1_1忆故人_Remebering an Old Friend", coverFilename: "01_Snowbound_Vow"),
        CatalogEntry(id: "song2", title: "Incantation of Pu An", audioFilename: "1_2普庵咒_Incantation of Pu An", coverFilename: "02_The_Mountain_Forager"),
        CatalogEntry(id: "song3", title: "The Drunkard", audioFilename: "1_3酒狂_The Drunkard", coverFilename: "03_Beneath_Tianshan_Moonlight"),
        CatalogEntry(id: "song4", title: "Poem on the Autumn Wind", audioFilename: "1_4秋风词_Poem on the Autumn Wind", coverFilename: "04_Oath_Beneath_the_Guardian"),
        CatalogEntry(id: "song5", title: "A Drunken Fisherman Sings at Night", audioFilename: "1_5醉渔唱晚_A Drunken Fisherman Sings at Night", coverFilename: "05_Three_Fates_Under_One_Moon"),
        CatalogEntry(id: "song6", title: "Geese Alight on the Sand", audioFilename: "1_6平沙落雁_Geese Alight on the Sand", coverFilename: "06_Drum_Against_the_Heavens"),
        CatalogEntry(id: "song7", title: "Moon over the Mountain Pass", audioFilename: "1_7关山月_Moon over the Mountain Pass", coverFilename: "07_The_Fallen_Warrior"),
        CatalogEntry(id: "song8", title: "Conversation between a Fisherman and Woodcutter", audioFilename: "1_8渔樵问答_Conversation between a Fisherman and Woodcutter", coverFilename: "08_Cabinet_of_Tidal_Dreams"),
        CatalogEntry(id: "song9", title: "Three Variations on Parting at Yang Pass", audioFilename: "2_1阳关三叠_Three Variations on Parting at Yang Pass", coverFilename: "09_Mending_the_Moon"),
        CatalogEntry(id: "song10", title: "The Jade Pagoda at Dawn", audioFilename: "2_2玉楼春晓_The Jade Pagoda at Dawn", coverFilename: "10_The_Keeper_of_Small_Worlds"),
        CatalogEntry(id: "song11", title: "Three Variations on the Tune Plum Blossoms", audioFilename: "2_3梅花三弄_Three Variations on theTune Plum Blossoms", coverFilename: "11_Lessons_Beneath_the_Pine"),
        CatalogEntry(id: "song12", title: "Wind and Thunder Song", audioFilename: "2_4风雷引_Wind and Thunder Song", coverFilename: "12_Rain_Over_the_Water_Town"),
        CatalogEntry(id: "song13", title: "Autumn Reflections at Dongting", audioFilename: "2_5洞庭秋思_Autumn Reflections at Dongting", coverFilename: "13_Threads_Across_the_Abyss"),
        CatalogEntry(id: "song14", title: "Parasol Leaves Dancing in the Autumn Wind", audioFilename: "2_6梧叶舞秋风_Parasol Leaves Dancing in the Autumn Wind", coverFilename: "14_Adventure_in_the_Mustard_Flowers"),
        CatalogEntry(id: "song15", title: "Washing Clothes", audioFilename: "2_7捣衣_Washing Clothes", coverFilename: "15_Stories_Beneath_the_Moon"),
        CatalogEntry(id: "song16", title: "Lament at Changmen Palace", audioFilename: "2_8长门怨_Lament at Changmen Palace", coverFilename: "16_Walking_the_Starlit_Thread"),
        CatalogEntry(id: "song17", title: "Mist and Clouds over the Xiao and Xiang Rivers", audioFilename: "2_9潇湘水云_Mist and Clouds over the Xiao and Xiang Rivers", coverFilename: "17_Where_Starlight_Meets_the_Tide"),
    ]

    /// Registers every bundled song/cover with the simulated CDN and injects a modest
    /// weak-network profile — idempotent, safe to call from both composer methods since
    /// whichever screen builds first will do it for both.

    private static func registerAssets() {

        var songs: [Song] = []
        for entry in catalogEntries {
            if let audioURL = Bundle.main.url(forResource: entry.audioFilename, withExtension: "wav") {
                SimulatedCDNRegistry.shared.register(songID: entry.id, fileURL: audioURL)
            }
            var coverURL: URL?
            if let bundledCoverURL = Bundle.main.url(forResource: entry.coverFilename, withExtension: "jpg") {
                SimulatedCDNRegistry.shared.registerCover(songID: entry.id, fileURL: bundledCoverURL)
                coverURL = URL(string: "\(SimulatedCDNRegistry.scheme)://covers/\(entry.id)")
            }
            let streamURL = URL(string: "\(SimulatedCDNRegistry.scheme)://\(entry.id)")!
            songs.append(Song(id: entry.id, title: entry.title, artist: artist, coverURL: coverURL, streamURL: streamURL))
        }
        SimulatedCDNRegistry.shared.registerCatalog(songs)

        SimulatedCDNRegistry.shared.conditions = WeakNetworkConditions(
            artificialLatency: 0.15,
            bytesPerSecond: 400_000,
            failureRate: 0.1
        )
    }

    /// The single entry point the app calls, once per launch (see `CadenceApp`). Assets are
    /// registered here exactly once, and cross-feature wiring happens here too: the composition
    /// root is the one place allowed to know that "a song finished" in FeaturePlayer should
    /// advance the shared queue.
    static func makeDependencies() -> AppDependencies {
        registerAssets()
        // One store for both tabs: the single source of truth for like counts and the viewer's
        // liked state, so a like in Reels shows up in the Library list.
        let likes = makeLikesStore()
        let queueStore = makeQueueStore()
        let playerViewModel = makePlayerViewModel()
        // Wired here, not in `PlayerView.onAppear`: a view's lifecycle is the wrong owner for
        // a dependency connection, and `PlayerViewModel` never learns `QueueStore` exists.
        // No retain cycle: QueueStore holds no reference back to the player.
        playerViewModel.onPlaybackFinished = { queueStore.send(.next) }
        return AppDependencies(
            libraryViewModel: makeLibraryViewModel(likes: likes),
            playerViewModel: playerViewModel,
            queueStore: queueStore,
            carouselImageFetcher: makeCarouselImageFetcher(),
            reelsViewModel: makeReelsViewModel(likes: likes)
        )
    }

    private static func makeLikesStore() -> LikesStore {
        LikesStore(writer: RetryingLikeWriter(upstream: RemoteLikeWriter(session: SimulatedCDNRegistry.makeSimulatedSession())))
    }

    private static func makeLibraryViewModel(likes: LikesStore) -> LibraryViewModel {
        let session = SimulatedCDNRegistry.makeSimulatedSession()
        return LibraryViewModel(
            catalog: RetryingSongCatalogFetcher(upstream: RemoteSongCatalogFetcher(session: session)),
            imageFetcher: CachingImageFetcher(
                cache: LRUChunkCache(capacity: 40),
                upstream: RetryingImageFetcher(upstream: RemoteImageFetcher(session: session))
            ),
            catalogCache: DiskSongCatalogCache(),
            likes: likes
        )
    }

    private static func makeQueueStore() -> QueueStore {
        QueueStore()
    }

    /// A separate cache instance (and a larger downsample target) from the list's thumbnail
    /// fetcher — sharing one `LRUChunkCache` between a 240px thumbnail fetch and this ~220pt
    /// (660px @3x) player-cover fetch for the *same* cover URL would mean whichever size asked
    /// first "poisons" the cache entry for the other.
    private static func makeCarouselImageFetcher() -> any ImageFetching {
        CachingImageFetcher(
            cache: LRUChunkCache(capacity: 10),
            upstream: RetryingImageFetcher(
                upstream: RemoteImageFetcher(session: SimulatedCDNRegistry.makeSimulatedSession(), maxPixelSize: 660)
            )
        )
    }

    private static func makePlayerViewModel() -> PlayerViewModel {

        let streamer = CachingChunkStreamer(
            cache: LRUChunkCache(),
            upstream: RetryingChunkStreamer(
                upstream: RemoteChunkStreamer(session: SimulatedCDNRegistry.makeSimulatedSession())
            )
        )
        let engine = StreamingAudioEnginePlayer(streaming: streamer)
        return PlayerViewModel(engine: engine)
    }

    /// Reels only ever shows songs 2_1 through 2_9 (`song9`...`song17`) — a from-scratch
    /// Combine-flavored MVVM stack (see `CombineNetworking.swift` in CoreDomain) sitting next to
    /// the async/await + `@Observable` stack everything else in this app uses. Its own
    /// `AVEngineAudioPlayer` instance (the whole-file engine, not `StreamingAudioEnginePlayer` —
    /// Reels isn't re-demonstrating chunked/gapless streaming) so switching tabs never fights
    /// `PlayerViewModel`'s engine for the same `AVAudioEngine`.
    private static func makeReelsViewModel(likes: LikesStore) -> ReelsViewModel {
        let session = SimulatedCDNRegistry.makeSimulatedSession()
        let reelSongIDs: Set<String> = Set((9...17).map { "song\($0)" })
        return ReelsViewModel(
            catalog: CombineSongCatalogFetcher(session: session),
            imageFetcher: CombineImageFetcher(session: session),
            audioFetcher: CombineAudioFetcher(session: session),
            engine: AVEngineAudioPlayer(),
            reelSongIDs: reelSongIDs,
            likes: likes
        )
    }
}

/// Every long-lived object the screens share, created once by `AppComposer.makeDependencies()`
/// and handed down. A class, not a struct, so passing it around never copies anything and every
/// screen sees the same instances.
@MainActor
final class AppDependencies {
    let libraryViewModel: LibraryViewModel
    let playerViewModel: PlayerViewModel
    let queueStore: QueueStore
    let carouselImageFetcher: any ImageFetching
    let reelsViewModel: ReelsViewModel

    init(
        libraryViewModel: LibraryViewModel,
        playerViewModel: PlayerViewModel,
        queueStore: QueueStore,
        carouselImageFetcher: any ImageFetching,
        reelsViewModel: ReelsViewModel
    ) {
        self.libraryViewModel = libraryViewModel
        self.playerViewModel = playerViewModel
        self.queueStore = queueStore
        self.carouselImageFetcher = carouselImageFetcher
        self.reelsViewModel = reelsViewModel
    }
}
