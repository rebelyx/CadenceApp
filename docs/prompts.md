# Prompts — "if we did it again"

如果从头再做一遍，按顺序给 agent 的提示词。
The prompts we would give an agent, in order, if we built this project again.

**写法规则 / How these are written**
- 每次任务都适用的规则放在 Prompt 0（项目的 `CLAUDE.md`，每个会话和每次上下文压缩后都会重新加载），任务提示词里不再重复。
  Rules that apply to every task live in Prompt 0 (the project's `CLAUDE.md`, reloaded every session and after every context compaction); task prompts don't repeat them.
- 标准解法唯一的地方只写关键词（定义见 `industry-keywords.md`）；只有关键词带不出来的东西才写成句子：产品范围、用户自己的决定、项目参数、行为验收场景。
  Where the standard solution is unique, name the keyword (defined in `industry-keywords.md`). Write sentences only for what a keyword can't carry: product scope, the user's own decisions, project parameters, behavioral acceptance scenarios.
- 关键词后面括号里的内容只写本任务特有的参数或范围，不复述指令。
  Text in parentheses after a keyword gives only this task's parameters or scope, never a restatement of the directive.

---

## Prompt 0 — Standing context (`CLAUDE.md`)

```text
# Project rules

@docs/industry-keywords.md

## Keywords
A keyword named in a task means: apply that entry's directive. If you deviate, record why in
docs/ARCHITECTURE.md.

## Stack
UIKit only. Swift 6 strict concurrency. iOS 18+. No third-party dependencies.
MVVM; view models do not import UIKit.
SPM package: Core modules (Domain, Networking, Cache, Audio) + one Feature module per tab.
Feature modules never import each other; cross-feature coordination lives only in the
composition root.
No real backend: mock API and mock CDN behind protocols, with simulated latency and an
injectable failure rate.

## Protocol for every task
1. Before code: add the task's decisions to docs/ARCHITECTURE.md, one-line reason each. Then
   implement without stopping unless a decision changes product scope.
2. Every done scenario and every bug fix has a test that fails with the fix reverted.
3. Verify every done scenario yourself (tests, simulator, Instruments). Record each in
   docs/VERIFICATION.md: scenario → evidence → verified / not verified + why.
   Performance claims need Instruments numbers.
4. A second attempt at the same problem: name the problem class and its standard solution
   before editing again.
5. End with at most 5 checks only a human can judge, with exact steps. Treat each result the
   human reports as evidence against an invariant, not as a request to patch that symptom.

## Acceptance gate (run after each tab, when a task says "gate")
Independent review against the task's keywords; fix confirmed violations and bugs, record
style findings. Adversarial runtime checks: failure rate 50%, 2 s latency, fling end to end
and back, relaunch offline, memory warning. Update docs/VERIFICATION.md.

## Repo rules
- Comments are study material: every non-obvious decision states why and the rejected
  alternative. Never delete code documented as an intentional contrast.
- No existing app, product, or company names anywhere (code, identifiers, bundle IDs, URL
  schemes, docs).
- Commit messages: one line, no attribution trailers.
```

---

## Prompt 1 — Scaffold + Tab 1 (Library)

```text
# Task: scaffold the app and build Tab 1 (Library).

## Product
UITabBarController with 3 tabs: Library (now), Player (placeholder), Feed — a vertical
full-screen short-form feed (placeholder). Keep module boundaries open for Tabs 2/3; build
nothing else for them.
Library: song list with thumbnails from the mock API.

## Keywords
Composition root · Single source of truth (the list view model owns the songs) ·
Cursor-based pagination (page size 20) · Diffable = structure only · Cell reuse · prefetching ·
Request de-duplication · Off-main decode · Stale-while-revalidate ·
Retry with exponential backoff · Structured concurrency

## Decisions for you
Module graph, cache eviction policy, prefetch threshold, loading / empty / error UI.

## Done
- First page loads; scrolling to the end loads page 2 with no duplicate rows; two
  end-of-list triggers at once issue one request.
- Fast fling: no wrong thumbnail in any reused cell.
- Failure rate 50%: a failed page retries without refetching earlier pages.
- Relaunch offline: the cached list shows.

## Out of scope
Playback, Tabs 2/3, visual polish.
```

---

## Prompt 2 — Gate for Tab 1

为什么单独一条：agent 最常见的失败是自信地报"做完了"。验收流程本身定义在 Prompt 0，这里只负责在进入下一个 tab 之前触发它。
Why it is its own prompt: the agent's dominant failure mode is a confident false "done". The procedure is defined in Prompt 0; this prompt only triggers it before the next tab.

```text
Run the acceptance gate for Tab 1 against Prompt 1's keywords and done scenarios.
Do not start Tab 2.
```

---

## Prompt 3 — Tab 2 (Player)

```text
# Task: build Tab 2 (Player). Then run the gate.

## Product
- Library tap → the queue becomes the Library list starting at that song → switch to Player.
- Peek cover carousel, title/artist, scrub bar with elapsed/total, previous / play-pause / next.
- Queue sheet: reorder, delete, shuffle, repeat (off → all → one).
- Crossfade on track change; auto-advance per repeat mode.
- Lock screen / Control Center controls.

## Keywords
Reducer (the queue) · Single source of truth (the queue store owns the current song; the
carousel, Next, auto-advance, and remote commands only send actions) ·
Chunked streaming + read-ahead (retry includes the descriptor/format fetch) · Atomic snapshot ·
Playback state machine · Idempotent side effects · Paging with content insets ·
Scroll settle detection · Audio focus (Feed becomes the second source later) ·
Now Playing · remote commands · Structured concurrency

## Decisions for you
Engine (AVAudioEngine vs AVPlayer), crossfade curve and duration, read-ahead size, carousel
layout, state transition table, error UI.

## Done
- Library tap → that song plays, carousel centered.
- Next, Previous, auto-advance (scrub near the end): settles centered on the new song, no
  song skipped.
- Slow drag 60% left and 60% right: commits and settles centered. Drag 25%: springs back,
  song unchanged and not restarted.
- Fling across several covers: exactly one song change.
- Tab away and back: playback continues, no restart.
- Queue: next/previous at both ends under each repeat mode; deleting the current song
  selects a defined successor; shuffle and reorder keep the current song current; every
  edit shows in the carousel and in what plays next.

## Human checks
Crossfade feel, swipe feel; on a device: lock-screen controls, headphone unplug, a call.
```

---

## Prompt 4 — Tab 3 (Feed)

```text
# Task: build Tab 3 (Feed). Then run the gate.

## Product
- Vertical full-screen paging feed from a separate paginated feed endpoint. Per page: cover
  fills the screen, title/artist, page indicator, scrub bar, play/pause button. The tab bar
  stays visible over the full-bleed content.
- The page the user settles on plays from the start; swiping away and back restarts it.
- Press and hold: 2x while held, overlays hidden, "2x" badge; release returns to 1x. No paging
  while held.
- Leaving the tab pauses; returning continues automatically unless the user paused.
- Separate engine instance from the Player's.
- The Feed view model uses Combine (`ObservableObject` + publishers) on purpose, as a contrast
  with async/await elsewhere; bridge to async code with `Publisher.values`.

## Keywords
Gesture disambiguation · Scroll settle detection · Diffable = structure only ·
Cell reuse · prefetching · Cursor-based pagination · Command serialization ·
Resume semantics · Audio focus (entering the Feed pauses the Player) ·
Button shows the action · Structured concurrency (including the Combine + @MainActor rule)

## Decisions for you
Long-press duration and allowable movement, how cells observe the view model, prefetch
depth, audio handoff to the engine (temp file vs memory), 2x implementation.

## Done
- Swipe pages one item and plays it; a fling across several pages loads once.
- Hold: 2x badge, overlays hidden, audio at 2x; dragging while holding does not page;
  release returns to 1x. A quick swipe never triggers 2x.
- Tab away and back while playing: continues. Pause, tab away and back: stays paused.
  Leave while a page is still loading, come back: it loads and plays.
- Player playing → enter Feed → Player paused. Leave Feed → Feed paused.
- Memory stays flat over a full scroll to the end and back.

## Human checks
Long-press threshold feel, 2x audio quality, paging feel; on a device: hold-then-drag and
fling while audio plays.
```

---

## Prompt 5 — Wrap-up

为什么：各 tab 分别验收过，不代表整个 app 没问题；跨 tab 的音频焦点、生命周期、内存只有放在一起才看得到。另外收尾要清掉过度设计、残留物和产品名。
Why: per-tab gates don't prove the whole app; cross-tab audio focus, lifecycle, and memory only show up together. Wrap-up also removes over-engineering, leftovers, and product names.

```text
# Task: wrap up. No new features.

## Whole-app session (simulator, one continuous run)
Library tap → Player plays → Next → auto-advance → Feed (Player pauses, Feed plays) → hold 2x
→ swipe → Player (Feed pauses) → Feed (continues) → relaunch offline (cached Library, errors
surfaced, no crash).
Instruments over the same run: exactly one live instance of each view model and engine;
no growth across repeated tab round trips; no main-thread decode.

## Simplification
Independent review for: abstractions with one implementation and no test double or recorded
reason; logic duplicated in more than one place; types with overlapping responsibilities;
state stored in two places. Fix or keep each, with a reason.

## Hygiene
- Delete only unused code that is undocumented or existed for a finished exercise; note its
  `git log -S` location. Keep intentional contrasts.
- Product-name search (case-insensitive) across the repo: no unexplained hits.
- Fresh clone: builds, all tests pass (paste the output), no stale project files or build
  products, `git status` clean.

## Docs
ARCHITECTURE.md matches the code. VERIFICATION.md covers every done scenario from
Prompts 1, 3, 4, and this one. PROGRESS.md holds only settled rules and open items.
```
