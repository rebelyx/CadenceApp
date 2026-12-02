# ADR 0002 — Likes

## Status

Accepted (Prompt 6).

## Decisions

- **Three layers per song in the API response.** `catalog/list` returns
  `[CatalogItem]` = `Song` (metadata) + `SongStats` (`likeCount`) + `SongViewerState`
  (`isLiked`). Reason: metadata is cacheable and rarely changes, stats change for everyone,
  viewer state changes per user; a real backend ships and invalidates them differently, so
  the client keeps them as separate types instead of extra fields on `Song`.
- **The mock server owns the numbers.** `SimulatedCDNRegistry.registerCatalog` assigns each
  song a random `likeCount` in 10...1000 once per launch; nothing is liked at launch. Reason:
  both tabs fetch the catalog (Library via async/await, Reels via Combine) and Library
  revalidates; randomizing per request would show different numbers per tab and erase likes
  on refresh.
- **Write-back: `PUT` / `DELETE cadence-cdn://api/songs/<id>/like`, no body.** Sets the
  target state, idempotent on the server. Reason: a repeated or retried request can't
  double-count, which is what makes the shared exponential-backoff retry safe here.
- **One `LikesStore` in CoreDomain, created in the composition root, injected into both
  view models.** Reason: FeatureLibrary and FeatureReels can't import each other; the store
  is the single source of truth both read.
- **Optimistic update with per-song serialized writes.** A toggle changes the displayed
  state at once and enqueues one request; requests for the same song run one at a time in
  order, so the server applies them in the user's order. While any write for a song is
  pending, server snapshots for it are ignored and failures don't touch the screen; when the
  queue drains, the displayed state becomes the last server-confirmed state (equal to the
  user's last choice unless the last write failed — that is the rollback). Reason: rollback
  must not let an earlier request's result overwrite a newer choice.
- **Catalog snapshots are versioned.** Each catalog request takes a
  `LikesStore.SnapshotToken` (the store's write sequence) before it goes out; the response
  skips every song written after that point. Reason: "skip songs with a write in flight" is
  not enough — a request sent before a like and answered after the like completed carries
  the pre-like numbers with nothing pending, and would undo the like.
- **The disk cache keeps storing metadata only.** Counts appear once the server answers.
  Reason: stats and viewer state are live data; showing last launch's "liked" state would be
  wrong, and the cache's job is "never show an empty list", which metadata alone satisfies.
- **Double-tap on a dedicated layer under the page's controls, not on the whole page and not
  as a UIKit recognizer on the collection view.** Reason: touches on play/pause, the heart
  button and the slider are hit-tested to those controls and never reach the double-tap, so
  they respond without waiting for a possible second tap. A double-tap attached to the whole
  page was tried first and measured in the simulator: every button tap lagged and the second
  of two quick play/pause taps was swallowed. A collection-view tap recognizer has the same
  problem (`delaysTouchesEnded`). The hold vs paging failure requirement stays as it is: the
  double-tap doesn't move, so paging never waits for it.
