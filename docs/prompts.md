# Prompts — "if we did it again"

如果从头再做一遍，按顺序给 agent 的提示词。每条只写死"要什么"和"必须守住什么"，"怎么写"留给 agent，但要求它把决定和理由写出来。关键词含义见 `industry-keywords.md`。
The prompts we would give an agent, in order, if we built this project again. Each fixes the *what* and the *invariants*; the *how* is left to the agent, which must write down its decisions and reasons. Keyword meanings: `industry-keywords.md`.

---

## Prompt 1 — Scaffold the app and complete Tab 1

```text
# Task: scaffold the app and complete Tab 1

## Product
iOS music player, 3 tabs in a UITabBarController:
1. Library — song list with thumbnails. IN SCOPE NOW.
2. Player — now-playing screen. ROADMAP: placeholder view controller only.
3. Feed — vertical full-screen short-form feed with streamed audio. ROADMAP: placeholder only.
Do not design for Tabs 2/3 beyond keeping module boundaries open for them.

## Hard constraints
- UIKit only (no SwiftUI). Swift 6, strict concurrency. iOS 18+. No third-party dependencies.
- MVVM. View controllers bind to view models; view models do not import UIKit.
- Modular SPM package: Core modules (Domain, Networking, Cache) + one Feature module per tab.
  Feature modules never import each other. One composition root wires everything.
- Networking: async/await.
- No real backend exists: build a mock API (local catalog + simulated latency + injectable
  failure rate) behind a protocol, so the real one can replace it later.

## Architecture invariants (apply the standard solution for each)
- Composition root / dependency injection: long-lived objects created once at app start.
- Single source of truth: the list view model owns the song list; the view only renders it.
- Paginated fetch (cursor-based, page size N=20): request the next page when the user scrolls
  within a prefetch threshold of the end. No duplicate in-flight page requests. A failed page
  can be retried without refetching earlier pages.
- Diffable data source describes structure only (which items, in what order).
- Image pipeline: memory cache + disk cache, request de-duplication, cancellation on cell
  reuse, off-main decode and downsampling to display size. Use
  UICollectionViewDataSourcePrefetching for thumbnails.
- List cache: show the cached list immediately on launch, then refresh from the API
  (stale-while-revalidate). Works offline with the last cached pages.
- Retry with exponential backoff, implemented once, applied to every API call via decorators.
- Structured concurrency: every Task is tied to its owner's lifetime and cancelled on teardown.

## Decisions left to you
Module graph, type names, cache eviction policy, prefetch threshold value, error/empty/loading
UI. Before writing code, write docs/ARCHITECTURE.md: module graph, data flow for
"scroll to end → next page", and each decision above with a one-line reason. Then implement
without stopping for confirmation unless a decision changes product scope.

## Definition of done (verify each; report which were verified and how)
- Builds; unit tests pass, including: pagination appends in order; concurrent end-of-list
  triggers issue one request; failed page retries; cache hit avoids network; cancelled
  thumbnail request on reuse; retry gives up after max attempts. Each test fails when its
  fix is reverted.
- In the simulator: first page loads; scrolling to the end loads page 2 with no duplicate
  rows; fast scrolling shows no wrong thumbnails in reused cells; relaunch with the network
  failing shows the cached list.
- No image decode on the main thread (Time Profiler, per-symbol).
- Report anything not verified explicitly. Do not claim a performance result without numbers.

## Out of scope now
Playback, audio, Tabs 2/3 content, visual polish, animations.
```

---

## Prompt 2 — Acceptance gate for Tab 1 (before Tab 2)

为什么有这一步：agent 最常见的失败不是写不出来，而是自信地报"做完了"——"没崩溃"被当成验证、只验证用户报的那个表象。这一步用独立审查和对抗性运行检查给"做完"找证据；人只判断 agent 判断不了的手感问题。
Why this step exists: the agent's dominant failure mode is a confident false "done" (no crash taken as verification; only the reported symptom checked). This step demands evidence through an independent review and adversarial runtime checks; the human judges only what the agent cannot (feel, real-device layout).

```text
# Task: acceptance gate for Tab 1. Do not start Tab 2.

## Goal
Establish with evidence that Tab 1 meets docs/ARCHITECTURE.md and the Prompt 1 definition of
done. Fix what fails.

## Steps
1. Independent review: spawn a reviewer that has not seen your conclusions. Give it the code,
   docs/ARCHITECTURE.md, and the Prompt 1 invariant list. Ask for violations of each invariant,
   each with file:line and a concrete failing scenario. Do not give it your own assessment.
2. For each finding: reproduce it (test or simulator) before fixing. Classify it as invariant
   violation, bug, or style. Fix violations and bugs; record style findings without fixing.
   If a finding is a second attempt at the same problem, name the problem class and its
   standard solution before editing again.
3. Adversarial runtime checks in the simulator, each with recorded observed behavior:
   failure rate 50%; 2 s latency; fling to the end and back repeatedly; relaunch offline;
   simulated memory warning.
4. Write docs/VERIFICATION.md: one row per definition-of-done item →
   evidence (test name / simulator steps / Instruments number) → verified or not verified + why.

## Human checkpoint
End with at most 5 checks only a human can judge (scroll feel, thumbnail pop-in, real-device
layout), each with exact steps. Treat each result I report as evidence against an invariant,
not as a request to patch that symptom.

## Done
Every definition-of-done item has evidence or an explicit "not verified" with a reason.
No open invariant violations.
```
