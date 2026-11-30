# Prompts — "if we did it again" (v2)

以 `prompts_1.md` 为底的精简版：通用的工作方式只在 Prompt 1 写一次；能被验收场景覆盖的、只针对某个历史 bug 的禁令删掉；只用真正的行业词，其余写成行为。
A trimmed version of `prompts_1.md`: the working method is stated once in Prompt 1; prohibitions that only targeted one past bug are dropped where a done scenario already covers the behavior; only real industry terms are used, everything else is written as behavior.

---

## Prompt 1 — Scaffold the app and build Tab 1

```text
# Task: scaffold the app and build Tab 1 (Library)

## Product
iOS music player, 3 tabs in a UITabBarController:
1. Library — song list with thumbnails. IN SCOPE NOW.
2. Player — now-playing screen. Placeholder only.
3. Feed — vertical full-screen short-form feed with streamed audio. Placeholder only.
Keep module boundaries open for Tabs 2/3; build nothing else for them.

## Constraints (apply to every later prompt too)
- UIKit only. Swift 6 strict concurrency. iOS 18+. No third-party dependencies.
- MVVM; view models do not import UIKit.
- SPM package: Core modules + one Feature module per tab. Feature modules never import each
  other; one composition root wires everything.
- async/await networking against a mock API (local catalog, simulated latency, injectable
  failure rate) behind a protocol, so a real backend can replace it later.

## Key design
- Composition root: long-lived objects are created once at app start and injected.
- Single source of truth: the list view model owns the songs; the view only renders them.
- Cursor-based pagination, page size 20; request the next page as the user nears the end.
- Thumbnails: memory + disk cache, request de-duplication, cancel on cell reuse,
  downsampling off the main thread, prefetch with UICollectionViewDataSourcePrefetching.
- Stale-while-revalidate for the list; works offline with the last cached pages.
- Exponential backoff retry on every API call. Structured concurrency throughout.

## Decisions for you
Module graph, type names, cache eviction, prefetch threshold, loading / empty / error UI.

## How we work (applies to every later prompt too)
- Before code, write your decisions into docs/ARCHITECTURE.md, one-line reason each. Then
  implement without stopping unless a decision changes product scope.
- Check every Done item yourself: a test where it is testable (the test must fail with the
  fix reverted), the simulator where it is UI behavior, Instruments numbers for performance.
  Say plainly which items you could not verify and why.
- End with at most 5 checks only I can judge, with exact steps.

## Done
- First page loads; scrolling to the end loads page 2 in order, no duplicate rows; two
  end-of-list triggers at once issue one request.
- A failed page retries without refetching earlier pages; retry gives up after max attempts.
- A cached thumbnail does not hit the network; fast fling shows no wrong thumbnail in a
  reused cell.
- Relaunch with the network failing shows the cached list.
- No image decode on the main thread.

## Out of scope
Playback, Tabs 2/3 content, visual polish.
```

---

## Prompt 2 — Acceptance gate for Tab 1 (before Tab 2)

为什么有这一步：agent 最常见的失败不是写不出来，而是自信地报"做完了"——"没崩溃"被当成验证、只验证用户报的那个表象。这一步用独立审查和对抗性运行检查给"做完"找证据；人只判断 agent 判断不了的手感问题。
Why this step exists: the agent's dominant failure mode is a confident false "done" (no crash taken as verification; only the reported symptom checked). This step demands evidence through an independent review and adversarial runtime checks; the human judges only what the agent cannot (feel, real-device layout).

```text
# Task: acceptance gate for Tab 1. Do not start Tab 2.

## Goal
Establish with evidence that Tab 1 meets docs/ARCHITECTURE.md and Prompt 1's Done list.
Fix what fails.

## Steps
1. Independent review: spawn a reviewer that has not seen your conclusions. Give it the code,
   docs/ARCHITECTURE.md, and Prompt 1's Key design and Done lists. Ask for violations, each
   with file:line and a concrete failing scenario. Do not give it your own assessment.
2. For each finding: reproduce it (test or simulator) before fixing. Classify it as design
   violation, bug, or style. Fix violations and bugs; record style findings without fixing.
   If a finding is a second attempt at the same problem, name the problem class and its
   standard solution before editing again.
3. Adversarial runtime checks in the simulator, each with recorded observed behavior:
   failure rate 50%; 2 s latency; fling to the end and back repeatedly; relaunch offline;
   simulated memory warning.
4. Write docs/VERIFICATION.md: one row per Done item → evidence (test name / simulator
   steps / Instruments number) → verified or not verified + why.

## Human checkpoint
End with at most 5 checks only a human can judge (scroll feel, thumbnail pop-in, real-device
layout), each with exact steps. Treat each result I report as evidence against the design,
not as a request to patch that symptom.

## Done
Every Done item has evidence or an explicit "not verified" with a reason.
No open design violations.
```

---

## Prompt 3 — Tab 2: Player

为什么这样写：Player 的风险在引擎状态、生命周期和轮播居中。本项目在这三处各踩过一次（跳过一首、切 tab 回来重播、轮播停在半路），这里把它们写成验收场景，而不是实现禁令。完成后跑 Prompt 2 的验收流程。
Why: Player risk sits in engine state, lifecycle, and carousel centering. This project hit each once (a skipped song, a restart on tab return, a carousel stopping off-center); they are written here as done scenarios, not implementation prohibitions. Run the Prompt 2 gate afterwards.

```text
# Task: build Tab 2 (Player). Prerequisite: the Tab 1 gate passed.
Constraints and working method: as in Prompt 1.

## Product
- Tapping a song in Library sets the queue to the Library list starting at that song and
  switches to Player.
- Horizontal cover carousel (current cover centered, neighbors peeking), title/artist,
  scrub bar with elapsed/total, previous / play-pause / next.
- Queue sheet: reorder, delete, shuffle, repeat (off → all → one).
- Crossfade on track change; auto-advance at track end per repeat mode.
- Lock screen / Control Center: Now Playing info and remote commands.
- Only one audio source plays at a time (the Feed becomes a second source later).
  An AVAudioSession interruption pauses; its end resumes only if playback was active.
  Unplugging headphones pauses.

## Key design
- The queue is a value type with a pure reducer; shuffle's randomness is isolated.
- Single source of truth: the queue store owns the current song. The carousel, Next,
  auto-advance, and remote commands only send it actions.
- Playback is an explicit state machine.
- Audio engine behind a protocol; chunked streaming from the mock CDN with read-ahead.

## Decisions for you
AVAudioEngine vs AVPlayer, crossfade curve and duration, read-ahead size, carousel layout,
the state transition table, error UI.

## Done
- Library tap → that song plays, carousel centered.
- Next, Previous, auto-advance (scrub near the end): the carousel settles centered on the
  new song; no song is skipped.
- Slow drag 60% left and 60% right: commits and settles centered. Drag 25%: springs back,
  the song is unchanged and not restarted.
- A fast fling across several covers changes the song exactly once.
- Tab away and back: playback continues, no restart.
- Queue: next/previous at both ends under each repeat mode; deleting the current song
  selects a defined successor; shuffle and reorder keep the current song; every edit shows
  in the carousel and in what plays next.
- A song change cancels the previous song's fetches. Failure rate 50%: songs still start
  and play through.
- No main-thread decode or audio scheduling stall during a track change.

## Human checks
Crossfade feel, swipe feel; on a device: lock-screen controls, headphone unplug, a call.

## Out of scope
Feed content, downloads, lyrics, visual polish.
```

---

## Prompt 4 — Tab 3: Feed

为什么这样写：Feed 的风险在长按二倍速和翻页抢手势、离开/回来怎么恢复、和 Player 抢声音。本项目长按 vs 翻页试了四次才用对方法，所以这里直接点名标准解法；其余的历史问题都写成验收场景。完成后跑 Prompt 2 的验收流程。
Why: Feed risk sits in hold-to-2x vs paging, leave/return resume, and audio against the Player. Hold vs paging took four attempts here, so the standard solution is named directly; the other past problems are written as done scenarios. Run the Prompt 2 gate afterwards.

```text
# Task: build Tab 3 (Feed). Prerequisite: the Player gate passed.
Constraints and working method: as in Prompt 1.

## Product
- Vertical full-screen paging feed from a separate paginated feed endpoint. Per page: cover
  fills the screen, title/artist, page indicator, scrub bar, play/pause button (shows pause
  while playing). The tab bar stays visible over the full-bleed content.
- The page the user settles on plays from the start; swiping away and back restarts it.
- Press and hold: 2x while held, overlays hidden, a "2x" badge; release returns to 1x.
  No paging while held.
- Leaving the tab pauses; returning continues automatically unless the user paused.
- Entering the Feed pauses the Player. A separate engine instance from the Player's.
- The next page's cover and audio are prefetched.

## Key design
- Hold vs paging: a gesture recognizer failure requirement — paging waits for the long press
  to fail.
- The Feed view model uses Combine (ObservableObject + publishers) on purpose, as a contrast
  with async/await elsewhere; bridge with Publisher.values.

## Decisions for you
Long-press duration and allowable movement, how cells observe the view model, prefetch
depth, audio handoff to the engine, 2x implementation.

## Done
- Swipe pages one item and plays it; a fling across several pages loads once.
- Hold: 2x badge, overlays hidden, audio at 2x; dragging while holding does not page;
  release returns to 1x. A quick swipe never triggers 2x.
- Holding while the next page is still loading does not crash.
- Progress updates do not reconfigure cells; a cell is configured once per dequeue.
- Tab away and back while playing: continues. Pause, tab away and back: stays paused.
  Leave while a page is still loading, come back: it loads and plays.
- Player playing → enter Feed → Player paused. Leave Feed → Feed paused.
- Failure rate 50%: pages still start playing. Memory stays flat over a full scroll to the
  end and back.

## Human checks
Long-press threshold feel, 2x audio quality, paging feel; on a device: hold-then-drag and
fling while audio plays.

## Out of scope
Likes, comments, sharing, video, visual polish.
```

---

## Prompt 5 — Wrap-up

为什么这样写：三个 tab 各自验收过，不代表整个 app 没问题——跨 tab 的声音、生命周期、内存只有放在一起才看得到。收尾还要处理过度设计、残留物和产品名；注释是复习教材，删代码前要区分死代码和故意保留的对照。
Why: per-tab gates don't prove the whole app — cross-tab audio, lifecycle, and memory only show up together. Wrap-up also handles over-engineering, leftovers, and product names; comments are study material, so deletion distinguishes dead code from intentional contrasts.

```text
# Task: wrap up the app. Prerequisite: all three tab gates passed. No new features.
Working method: as in Prompt 1.

## Whole-app session
One continuous simulator run, recording each step:
Library tap → Player plays → Next → auto-advance → open Feed (Player pauses, Feed plays) →
hold 2x → swipe → back to Player (Feed pauses) → back to Feed (continues) → relaunch offline
(cached Library shows, playback errors are surfaced, no crash).
Instruments over the same run: exactly one live instance of each view model and engine, no
growth across repeated tab round trips, no main-thread decode. On a device if available:
Leaks, Animation Hitches.

## Simplification review
An independent reviewer that has not seen your conclusions lists, with file:line:
abstractions with one implementation and no test double or recorded reason; logic duplicated
in more than one place; types with overlapping responsibilities; state stored in two places.
Verify each against the code, then fix or keep it with a one-line reason. Rerun all tests.

## Dead code vs teaching material
Comments and contrasting implementations here are study material. Before deleting anything
unused, read its comments; keep anything documented as an intentional contrast. Delete only
unused, undocumented code or code that existed for a finished exercise, and note its
`git log -S` location. Every non-obvious decision has a comment with the reason and the
rejected alternative; add missing ones, trim none.

## Hygiene
- No existing app, product, or company names anywhere (code, identifiers, bundle IDs, URL
  schemes, docs); verify with a case-insensitive search.
- No leftovers: stale project files from renames, unused targets/schemes, build products,
  orphaned assets. Verify from a fresh clone.
- Commit messages: one line, no attribution trailers.

## Docs
ARCHITECTURE.md matches the code. VERIFICATION.md covers every Done item from Prompts 1, 3,
4 and this one. PROGRESS.md holds only settled rules and open items.

## Done
A fresh clone builds and every test passes (paste the output); every whole-app step and
Instruments check has a result or "not verified" with a reason; every review finding is
fixed or kept with a reason; the name search has no unexplained hits; `git status` clean.
```
