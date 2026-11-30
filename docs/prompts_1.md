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

---

## Prompt 3 — Tab 2: Player

为什么这样写:Player 的风险集中在三处——音频引擎的状态发布、生命周期驱动的副作用、轮播的居中定义。本项目在这三处各踩过一次(跳过一首、切 tab 回来重播、轮播停在半路),所以这里把它们写成不变量和可测试的完成标准,而不是等它们出现再修。完成后用 Prompt 2 的验收流程过一遍。
Why it is written this way: Player risk concentrates in three places — engine state publishing, lifecycle-driven effects, and the carousel's centering definition. This project hit each once (a skipped song, a restart on tab return, a carousel stopping off-center), so they are stated here as invariants and testable done criteria instead of being fixed after they appear. Run the Prompt 2 acceptance procedure afterwards.

```text
# Task: build Tab 2 (Player). Prerequisite: the Tab 1 acceptance gate passed.

## Product
- Tapping a song in Library sets the play queue to the Library list starting at that song and
  switches to the Player tab.
- Player screen: horizontal cover carousel (current cover centered, neighbors peeking at the
  edges), title/artist, scrub bar with elapsed/total time, previous / play-pause / next.
- Queue sheet: reorder, delete, shuffle, repeat (off → all → one).
- Lock screen / Control Center: now-playing info and play, pause, next, previous, scrub.
- Track change crossfades; reaching the end of a track auto-advances per repeat mode.

## Hard constraints
Same as Prompt 1 (UIKit only, Swift 6 strict concurrency, iOS 18+, no third-party, MVVM, SPM
feature modules that never import each other). Library → Player coordination lives only in
the composition root.

## Architecture invariants (apply the standard solution for each)
- Queue as a value type with a pure reducer: `(Queue, Action) -> Queue`; mutators private.
  Shuffle is the one non-pure action: isolate the randomness and document it.
- Single source of truth: the queue store owns "which song is current". The carousel, the
  Next button, auto-advance, and remote commands all change it only by sending actions;
  no component keeps its own copy of the current index.
- Audio engine behind a protocol. Chunked streaming from the mock CDN with a fixed read-ahead
  window; buffers scheduled with `.dataRendered` completion; retry with backoff on every
  network call, including the stream descriptor/format fetch.
- Engine publishes playback state as one atomic snapshot per change (current item, time,
  duration, isPlaying). "Track finished" is derived only from a consistent snapshot of the
  current item, never from fields of two different tracks.
- Playback as an explicit state machine (idle, loading, playing, paused, finished, failed).
- Lifecycle-driven effects are idempotent: viewWillAppear / tab return never reloads or
  restarts the song already loaded.
- Peek carousel: snapping, programmatic scroll, and current-page detection use one centering
  definition. Commit a song change only when scrolling settles (debounce), not for every page
  passed during a fling.
- Audio focus: an app-level coordinator owns which source may play (the Feed tab will be a
  second source later). AVAudioSession interruptions pause and resume per defined rules;
  route change "old device unavailable" (headphones unplugged) pauses.
- Structured concurrency: a song change cancels all work for the previous song.

## Decisions left to you
Engine implementation (AVAudioEngine vs AVPlayer, with the reason), crossfade curve and
duration, read-ahead size, carousel layout approach, state machine transition table, error
UI. Before writing code, extend docs/ARCHITECTURE.md: engine data flow (fetch → decode →
schedule → render), the state machine table, the queue action list, and each decision with a
one-line reason. Then implement without stopping unless a decision changes product scope.

## Definition of done (verify each; report which were verified and how)
- Unit tests, each failing when its fix is reverted:
  - queue: next/previous at both ends under each repeat mode; shuffle keeps the current song
    current; deleting the current song selects a defined successor; reorder keeps the
    current song.
  - snapshot: a track change never produces a state where the new track looks finished.
  - idempotency: starting the already-loaded song again does not reload or restart it.
  - streaming: read-ahead keeps the configured number of chunks scheduled; a song change
    cancels in-flight chunk fetches; a failed descriptor fetch is retried.
  - audio focus: an interruption pauses; its end resumes only if playback was active before.
- In the simulator, each with recorded result:
  - Library tap → Player shows that song, carousel centered, audio starts.
  - Next, Previous, auto-advance at track end (scrub near the end): carousel settles
    centered on the new song; no song skipped.
  - Slow drag 60% left and 60% right: commits and settles centered. Drag 25%: springs back,
    song unchanged and not restarted.
  - Fast fling across several covers: exactly one song change, for the page it settles on.
  - Tab away and back: playback position continues, no restart.
  - Network failure rate 50%: songs still start and play through.
  - Queue sheet: reorder, delete, shuffle, repeat each reflected in the carousel and in what
    plays next.
- Instruments: no main-thread decode or audio scheduling stalls during a track change
  (Time Profiler, per-symbol).
- Report anything not verified explicitly.

## Human checkpoint (at most 5, with exact steps)
Crossfade feel; carousel swipe feel; on a real device: lock-screen controls, headphone
unplug pause, interruption by a call or alarm.

## Out of scope now
Feed tab (Tab 3) content, downloads/offline audio, lyrics, visual polish.
```

---

## Prompt 4 — Tab 3: Feed

为什么这样写:Feed 的风险在手势仲裁、"停稳"的判定、高频状态进 cell、离开/回来的恢复语义,以及和 Player 抢音频。本项目里长按二倍速 vs 翻页试了四次才落到失败依赖上,还因为两个引擎命令重叠崩过一次;进度每 0.2 秒 `reconfigureItems`;回来不自动播、加载中离开永远没声音;播放键图标表示状态而不是动作。这些全部写成不变量和完成标准。完成后用 Prompt 2 的验收流程过一遍。
Why it is written this way: Feed risk is in gesture disambiguation, settle detection, high-frequency state reaching cells, leave/return resume semantics, and audio focus against the Player. This project took four attempts to land long-press-2x vs paging on a failure requirement, crashed once on overlapping engine commands, reconfigured cells every 0.2 s for progress, failed to resume on tab return, went permanently silent after leaving mid-load, and used a state icon on the play button. All of these are stated as invariants and done criteria. Run the Prompt 2 acceptance procedure afterwards.

```text
# Task: build Tab 3 (Feed). Prerequisite: the Player acceptance gate passed.

## Product
- Vertical full-screen paging feed of songs from a separate feed endpoint (paginated, same
  mock API). One page per song: cover fills the screen, title/artist, page indicator,
  scrub bar, play/pause button.
- The page the user settles on plays from the start. Swiping to another page and back
  restarts that page.
- Press and hold anywhere on the page: play at 2x while held, hide the overlays and show a
  "2x" badge; release returns to 1x. While held, the feed must not page.
- Leaving the tab pauses; returning continues from the same position automatically, unless
  the user had paused manually.
- Entering the Feed pauses the Player; the Feed and Player never sound at the same time.

## Hard constraints
Same as Prompt 1. The tab bar stays visible over the full-bleed feed. Use a separate engine
instance from the Player's.
The Feed view model uses Combine (publishers + `ObservableObject`) on purpose, as a contrast
with async/await elsewhere; bridge to async code with `Publisher.values`. Document the
Combine + `@MainActor` isolation rule where it applies.

## Architecture invariants (apply the standard solution for each)
- Gesture disambiguation via a failure requirement: paging's pan must wait for the long-press
  to fail (`shouldBeRequiredToFailBy` against the collection view's own pan, matched by
  instance). No threshold tuning, timers, or scroll-disabling fallbacks.
- Settle detection from `scrollViewDidEndDecelerating` and
  `scrollViewDidEndDragging(_:willDecelerate: false)`: exactly one "page became current" per
  settle, regardless of how many pages a fling passed.
- Diffable snapshots describe structure only. Progress, isPlaying, and the 2x state reach the
  visible cell by observation; the cell is configured once per dequeue and never
  reconfigured per tick.
- Engine commands (load, play, pause, seek, rate) are serialized; a rate change can never
  overlap a load. Rate changes are idempotent: repeated "held" reports issue one change.
- Resume semantics: track "selected item" separately from "item loaded in the engine". On
  return: resume if playback was active or the load was pending; keep a manual pause;
  reload anything whose load was cancelled by leaving.
- Prefetch the next page's cover and audio with `UICollectionViewDataSourcePrefetching`;
  cancel prefetches for pages scrolled away from.
- Audio focus through the app-level coordinator from Prompt 3.
- Toggle buttons show the action (pause while playing), with matching accessibility labels.

## Decisions left to you
Long-press duration and allowable movement, how cells observe the view model, prefetch depth,
temp-file vs in-memory audio handoff to the engine, 2x implementation (with the reason).
Before writing code, extend docs/ARCHITECTURE.md: the gesture dependency graph, the
settle → load → play sequence, the resume decision table, and each decision with a one-line
reason. Then implement without stopping unless a decision changes product scope.

## Definition of done (verify each; report which were verified and how)
- Unit tests, each failing when its fix is reverted:
  - settling on a page loads and plays it once; settling on the same page again does not
    refetch; settling on another page and back restarts it.
  - fast-forward: held sets 2x once despite repeated reports; release sets 1x; the overlay
    state follows.
  - resume: tab round trip while playing resumes without reloading; after a manual pause
    stays paused; leaving mid-load reloads on return.
  - cell configuration runs once per dequeue, not per progress tick.
  - audio focus: entering the Feed pauses the Player.
- In the simulator, each with recorded result:
  - swipe up/down pages one item, plays it; fling across several pages → one load.
  - hold → 2x badge, overlays hidden, audio at 2x; while holding, drag vertically → no page
    change; release → 1x.
  - a quick swipe never triggers 2x.
  - tab away and back while playing → continues; pause, tab away and back → stays paused.
  - Player playing → enter Feed → Player paused; leave Feed → Feed paused.
  - network failure rate 50%: pages still start playing.
- Instruments: memory flat over a full scroll to the end and back (Allocations); no
  main-thread decode (Time Profiler, per-symbol).
- Report anything not verified explicitly.

## Human checkpoint (at most 5, with exact steps)
Long-press threshold feel; 2x audio quality; paging feel; on a real device: hold-then-drag
and fling while audio plays.

## Out of scope now
Likes, comments, sharing, video, visual polish.
```

---

## Prompt 5 — Wrap-up: whole-app acceptance, simplification, hygiene

为什么这样写:三个 tab 各自验收过,不代表整个 app 没问题——跨 tab 的音频焦点、生命周期、内存只有放在一起才看得到。本项目收尾时还暴露了另外三类问题:过度设计(只有一个实现的抽象、复制了三份的重试循环、和值类型重叠的 reducer)、残留物(改名后的旧工程文件、只为练习存在的死代码)、命名卫生(代码和文档里出现现有产品名)。同时注释是复习教材,删之前必须区分"死代码"和"故意保留的对照教材"。这一条把这些写成可检查的完成标准。
Why it is written this way: three per-tab gates don't prove the whole app works — cross-tab audio focus, lifecycle, and memory only show up together. This project's wrap-up also surfaced over-engineering (single-implementation abstractions, a retry loop copied three times, a reducer overlapping its value type), leftovers (stale project files after a rename, exercise-only dead code), and naming hygiene (existing product names in code and docs). Comments are study material, so deletion must distinguish dead code from intentional teaching contrasts. This prompt turns all of that into checkable done criteria.

```text
# Task: wrap up the app. Prerequisite: all three tab acceptance gates passed.
Do not add features.

## 1. Whole-app acceptance
Run one continuous session in the simulator and record the result of each step:
Library tap → Player plays → Next → auto-advance at track end → open Feed (Player pauses,
Feed plays) → hold 2x → swipe → back to Player (Feed pauses; Player resumes only per the
audio-focus rules) → back to Feed (continues) → relaunch offline (cached Library shows,
playback errors are surfaced, no crash).
Instruments over the same session: Allocations (no growth across repeated tab round trips;
count live instances of each view model and engine — expect exactly one each), Time Profiler
(no main-thread decode or audio scheduling). On a real device if available: Leaks,
Animation Hitches. Report numbers, not impressions.

## 2. Simplification review
Spawn an independent reviewer that has not seen your conclusions. Give it the code and
docs/ARCHITECTURE.md. Ask it to list, with file:line:
- abstractions with one implementation and no test double or documented reason;
- duplicated logic (same algorithm in more than one place);
- types whose responsibilities overlap;
- state stored in two places.
For each finding decide fix / keep, with a one-line reason. Fix, then rerun all tests.
Treat a reviewer's list as hypotheses: verify each against the code before acting.

## 3. Dead code vs teaching material
Comments and contrasting implementations in this repo are study material.
- Before deleting anything unused, read its comments. If it is documented as an intentional
  contrast (e.g. the same thing written two ways), keep it.
- Delete only code that is unused and undocumented, or that existed only for a finished
  exercise; record where it lives in git history (`git log -S`).
- Every non-obvious decision has a comment stating why, and the alternative that was
  rejected and why. Add missing ones; do not trim existing ones.

## 4. Hygiene
- No existing app, product, or company names anywhere: code, comments, identifiers, bundle
  IDs, URL schemes, docs. Use generic descriptions ("vertical short-form feed").
  Verify with a case-insensitive search and list every remaining hit with a reason.
- No leftover artifacts: stale project files from renames, unused targets/schemes, build
  products in the repo, orphaned assets. Verify from a fresh clone.
- Commit messages: one line, no attribution trailers.

## 5. Documentation
- docs/ARCHITECTURE.md matches the code (module graph, data flows, decisions).
- docs/VERIFICATION.md: one row per definition-of-done item from Prompts 1, 3, 4 and this
  prompt → evidence → verified / not verified + why.
- docs/PROGRESS.md: settled conclusions (rules not to relitigate) and open items only.
  No history narration; history is in git.

## Definition of done
- A fresh clone builds and every test passes; paste the actual output.
- Every whole-app step and Instruments check has a recorded result or an explicit
  "not verified" with a reason.
- Every simplification finding is fixed or kept with a reason.
- The product-name search returns no unexplained hits.
- `git status` clean.

## Human checkpoint (at most 5, with exact steps)
Whole-app feel on a real device: tab switching with audio, lock-screen controls during
Feed playback, a call interrupting each tab.
```
