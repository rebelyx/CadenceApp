# Cadence — Current State

Re-derived from the repo on 2026-11-28, updated 2026-11-29 (the old 587-line log was dropped as stale).

Audio files (about 1 GB of WAV) are not in git: keep them in `Cadence/Resources/Audio/`.

Source-of-truth map:
- Roadmap / track definitions: `MiniApp练手.md` (the user's file; I don't edit it unasked)
- Architecture: `docs/adr/0001-architecture-overview.md`; likes: `docs/adr/0002-likes.md`
- Current state: this file, and the code itself

## Verified on 2026-11-29
- `swift build` (Packages/CadenceKit): passes
- `swift test` on host: all pass
- `xcodebuild` for generic iOS Simulator: BUILD SUCCEEDED
- Not re-run: iOS-only / audio-hardware tests, on-device behavior.

## Tracks
| Track | Status | What exists in code |
|---|---|---|
| 0 Skeleton / modular SPM | built | `Packages/CadenceKit` (CoreDomain, CoreAudioEngine, CoreNetworking, CoreCache, FeatureLibrary, FeaturePlayer, FeatureReels); `AppComposer` is the composition root |
| 1 Audio engine | built | `AVEngineAudioPlayer`, `AudioSessionInterruptionCoordinator` (interruption + route change) |
| 2 Chunked streaming + weak network | built | `StreamingAudioEnginePlayer` (`.dataRendered`, N+2 prefetch), simulated CDN via `URLProtocol`, retry/backoff, `LRUChunkCache` |
| 3 Playback queue | built | `PlaybackQueue` (keyed by `currentSongID`; `applying(_ action:)` is the only mutation entry), `QueueAction`, `QueueStore`, `QueueView` |
| 3.5 Carousel | built, inline | `CarouselView` is embedded in `PlayerView`'s cover slot: no push, no extra screen. 220ms debounce via `.task(id:)`. Edge-swipe-vs-back arbitration was dropped on purpose |
| 4 Catalog + async images + cancellation | built | `LibraryView`/`LibraryViewModel`, `.task(id:)` cancellation, `CachingImageFetcher`, `DiskSongCatalogCache` |
| 5 Instruments (leaks + jank) | done on simulator | one leak and one jank found, fixed, before/after recorded: `docs/perf/README.md`. Animation Hitches and the Leaks cycle view need a real device |
| 6 Interview narrative | NOT started | — |
| Likes (Prompt 6) | built | catalog returns `CatalogItem` (metadata / `SongStats` / `SongViewerState`); mock server owns counts (random 10...1000 per launch) and `PUT`/`DELETE api/songs/<id>/like`; one `LikesStore` (CoreDomain) shared by Library rows and the Reels heart button + double-tap |
| 7 MVVM + Combine + Reels | built | Combine fetchers, `ReelsViewModel` (`ObservableObject`), Reels tab (UIKit `UICollectionView` via `ReelsUIKitScreen`, SwiftUI page content via `UIHostingConfiguration`; SwiftUI-vs-UIKit tradeoff written up at the top of `ReelsCollectionViewController.swift`) |

App shape: three tabs (Library / Player / Reels). Library tap loads the shared `QueueStore` and
switches to Player; entering Reels pauses Player. Feature modules never import each other.

## Settled conclusions (don't relitigate)
- Reels hold-to-fast-forward vs paging scroll: `shouldBeRequiredToFailBy` against the collection
  view's pan (`ReelsCollectionViewController`). Tuning SwiftUI gestures, `.simultaneousGesture`, and `.scrollDisabled(state)` were all dead ends.
- High-frequency state (playback progress) reaches cells by observation, never through diffable `reconfigureItems`.
- Engines publish `PlaybackState` as whole snapshots; field-by-field updates leaked torn states that caused a skipped song.
- Long-lived objects are created once in `CadenceApp` (`AppComposer.makeDependencies()`) and passed down; views hold injected `@Observable` objects as plain `let`.
- Effects driven by view lifecycle (`.task`, `onAppear`) must be idempotent: `.task` re-runs on every tab return.
- Peek carousel: side inset via `contentMargins(for: .scrollContent)` + `scrollPosition(id:anchor: .center)`. Inner `.padding` + anchorless `scrollPosition` made programmatic scrolls stop off-center and made one drag direction spring back.
- Reels tab round-trip: resume if it was playing (or still loading) when left; a manual pause stays paused. Swiping to another page and back restarts that page.
- Play/pause buttons show the action (pause while playing), not the state. The like heart shows state (filled = liked), the common convention for that control.
- Likes are optimistic with per-song serialized writes; rollback happens only when a song's write queue drains. Catalog snapshots carry a `LikesStore.SnapshotToken` taken before the request; songs written after it are skipped, or a response sent before a like and answered after it would undo the like.
- Reels double-tap lives on its own layer *under* the page controls. On the whole page it delayed every button tap and swallowed the second of two quick play/pause taps.
- Combine + `@MainActor`: closures in a `@MainActor` class inherit isolation. Mark Combine closures `@Sendable` and hop with a real `Task { @MainActor in }`.
- `AVAudioPlayerNode.scheduleBuffer`: use `.dataRendered`, not the default `.dataConsumed`.
- Don't invent UI tiers (extra screens) just to create a talking point.
- Bash sandbox blocks CoreAudio HAL: audio tests and simulator launches need the sandbox off.
- `xcodebuild build` does not install: `simctl install` before launch. Simulator tap coordinates are points (pixel / 3).

## Open items
1. Track 6. Track 5 on a real device (Hitches, Leaks), if wanted.
2. `MiniApp练手.md` sections 3 and 4 don't cover Track 7 (user's file; edit only if asked).
