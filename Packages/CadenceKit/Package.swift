// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "CadenceKit",
    platforms: [
        // macOS is declared only so `swift build`/`swift test` can run fast on the host
        // during development — the product only ever ships as part of the iOS app.
        .iOS(.v26),
        .macOS(.v26),
    ],
    products: [
        .library(name: "CoreDomain", targets: ["CoreDomain"]),
        .library(name: "CoreAudioEngine", targets: ["CoreAudioEngine"]),
        .library(name: "CoreNetworking", targets: ["CoreNetworking"]),
        .library(name: "CoreCache", targets: ["CoreCache"]),
        .library(name: "FeatureLibrary", targets: ["FeatureLibrary"]),
        .library(name: "FeaturePlayer", targets: ["FeaturePlayer"]),
        .library(name: "FeatureReels", targets: ["FeatureReels"]),
    ],
    targets: [
        // MARK: Core — no cross-dependencies between CoreAudio / CoreNetworking / CoreCache.
        // Orchestration (e.g. "check cache before network") lives at the App composition root.
        .target(name: "CoreDomain"),
        // Named CoreAudioEngine, not CoreAudio — the latter collides with Apple's own
        // CoreAudio.framework and trips a "circular dependency" compiler error.
        .target(name: "CoreAudioEngine", dependencies: ["CoreDomain"]),
        .target(name: "CoreNetworking", dependencies: ["CoreDomain"]),
        .target(name: "CoreCache", dependencies: ["CoreDomain"]),

        // MARK: Feature — depends only on CoreDomain's protocols, never on Core* concrete types.
        .target(name: "FeatureLibrary", dependencies: ["CoreDomain"]),
        .target(name: "FeaturePlayer", dependencies: ["CoreDomain"]),
        // Songs 2_1-2_9 only (Track 7) — a from-scratch Combine-flavored MVVM stack
        // (ObservableObject/@Published, dataTaskPublisher chains) sitting next to
        // FeatureLibrary/FeaturePlayer's async/await + @Observable stack, same CoreDomain-only
        // import rule.
        .target(name: "FeatureReels", dependencies: ["CoreDomain"]),

        // MARK: Tests — scoped to the core logic tracks call out (LRU, Queue, Retry),
        // plus CoreAudio's seek math and interruption state machine (Track 1).
        .testTarget(name: "CoreDomainTests", dependencies: ["CoreDomain"]),
        .testTarget(name: "CoreCacheTests", dependencies: ["CoreCache", "CoreDomain"]),
        .testTarget(
            name: "CoreNetworkingTests",
            dependencies: ["CoreNetworking", "CoreDomain"],
            resources: [.copy("Fixtures/tiny.wav")]
        ),
        .testTarget(
            name: "CoreAudioEngineTests",
            dependencies: ["CoreAudioEngine", "CoreDomain"],
            resources: [.copy("Fixtures/test-tone.wav")]
        ),
        // First Feature-layer test target — the fade-volume math (Track 3.5) is the first
        // Feature-layer logic worth testing in isolation from a real engine/UI.
        .testTarget(name: "FeaturePlayerTests", dependencies: ["FeaturePlayer", "CoreDomain"]),
        .testTarget(name: "FeatureLibraryTests", dependencies: ["FeatureLibrary", "CoreDomain"]),
        .testTarget(name: "FeatureReelsTests", dependencies: ["FeatureReels", "CoreDomain"]),
    ]
)
