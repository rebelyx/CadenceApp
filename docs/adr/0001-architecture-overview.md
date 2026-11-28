# ADR 0001 — Cadence Architecture Overview

## Status

Accepted (Track 0).

## Context

Cadence is a single app used to demonstrate several Staff/Senior iOS interview
topics (streaming audio, concurrency, caching, queue state, list performance,
Instruments-driven fixes) without building a separate throwaway demo per topic.
Because later tracks (1-6) each drop real logic into this skeleton, the module
boundaries and dependency direction have to be right before any feature code
is written — reshuffling targets later would invalidate the whole "one
architecture, many tracks" pitch.

## Decision

Single local Swift package (`Packages/CadenceKit`) with library targets,
consumed by the `Cadence` Xcode app target:

```
                     App (composition root)
              ┌────────┼────────┬─────────┬──────────┐
       FeaturePlayer FeatureLibrary  CoreAudio  CoreNetworking  CoreCache
              └────────┴────────┴─────────┴──────────┘
                           CoreDomain
```

- **CoreDomain** — pure Swift (Foundation only). Models (`Song`) and the
  protocols every other module either implements or consumes
  (`AudioEnginePlaying`, `SongCatalogFetching`, `ChunkCaching`). Zero platform
  frameworks, zero SwiftUI.
- **CoreAudio / CoreNetworking / CoreCache** — each depends only on
  CoreDomain and implements one of its protocols with AVFoundation /
  URLSession / an in-memory store respectively. They do **not** depend on
  each other.
- **FeaturePlayer / FeatureLibrary** — SwiftUI views + `@Observable`
  ViewModels (MVVM). They import CoreDomain only — never CoreAudio,
  CoreNetworking, CoreCache, AVFoundation, or URLSession directly.
- **App** — the only target that imports concrete Core* types. It builds
  them and injects the protocol-typed instances into Feature ViewModels via
  plain constructor injection (`AppComposer.swift`). No DI container: at this
  scale a framework would add indirection without paying for itself, and
  explicit constructors keep the wiring greppable.

## Why not full MVI

Unidirectional state + reducers pay off when a screen has many
interdependent state transitions. Most Cadence screens (song list, basic
transport controls) don't have that — wrapping them in Action/Reducer
boilerplate would be pure ceremony. The one screen that *does* need it —
the reorderable playback queue (Track 3) — gets a local `QueueStore` with a
single data source and action-based mutation, without imposing that shape on
every other screen.

## Why the audio layer is isolated in CoreAudio

`AVAudioEngine`/`AVAudioSession` are heavyweight, hardware-backed, and slow
or awkward to construct in unit tests. Hiding them behind
`AudioEnginePlaying` means FeaturePlayer's ViewModel can be tested against a
fake engine — no real audio session, no simulator audio hardware required.

## Why the cache layer isn't exposed to the UI

LRU eviction policy, capacity, and memory-vs-disk tiering are "how do we
serve this data fast a second time" — an implementation detail of fetching,
not a UI concern. If ViewModels could see the cache directly they'd have to
reason about hits/misses/eviction, which makes them harder to test and
easier to get wrong. Feature code only ever talks to `SongCatalogFetching` /
future chunk-fetching protocols; a cache-checking decorator sits behind that
protocol, composed at the App root, transparent to the caller.

## Consequences

- Every cross-module call goes through a protocol — more indirection than a
  single-target app, in exchange for every Feature ViewModel being testable
  without touching AVFoundation, URLSession, or disk I/O.
- The App target is the only place that can introduce a dependency cycle
  between Core modules, because it's the only place all of them meet. Core
  modules stay siblings.
- Track 0 shipped only placeholder implementations (`NoopAudioEngine`,
  `MockSongCatalogFetcher`, `InMemoryNoopCache`) so the graph and the
  composition root were provably wired end to end before any real feature
  logic (Tracks 1-4) was written against these same protocols. Removed in the
  post-Track-7 cleanup pass (2026-09-28): every protocol they stood in for now
  has a real conformer wired into `AppComposer`, and nothing outside their own
  now-also-removed tests referenced them — their job (prove the graph compiles
  and composes before real logic exists) was done, and keeping them around
  afterward was pure unexercised surface, not living documentation.
