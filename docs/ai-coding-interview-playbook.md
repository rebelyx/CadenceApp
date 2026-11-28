# AI-Enabled Coding Interview Playbook / AI 协作面试作战手册

Reverse-engineered from Cadence: the final code is the target, and this playbook is the
collaboration order I (the AI) would want if we started over. 终极代码就是现在这个样子;
这份手册回答的是"重来一次,怎么分阶段、每阶段怎么开口,才能最快到这里"。

Prompts are in English on purpose: short, unambiguous, and the same language you'll use in an
English interview. 提示词全英文;解释和取舍用中文。

---

## 0. Calibration / 能力边界(别高估,也别低估)

**我可靠的 (reliable in one pass):**
- 模块划分、协议边界、数据结构选型(队列用 song ID 不用 index、reducer 纯函数化)。
- 把"硬约束"落实到代码:只要约束写出来、可检查,我基本照做(Task 取消点、`[weak self]`、并发上限)。
- 纯逻辑的单元测试(LRU、Queue、Retry)。

**我不能保证 (need execution feedback):**
- 框架运行时的真实行为。Cadence 里真实出过的:`scheduleBuffer` 默认 completion 过早触发;
  `Thread.sleep` 把并发请求串行化;Combine 闭包在 `@MainActor` 类里继承隔离而崩溃;
  长按手势与 ScrollView 分页抢同一个 touch;我以为 TabView 会销毁内容(其实没有)。
- 手势、音频硬件、生命周期时序、Instruments 才看得见的东西。
- 判断"我写的这段到底跑过没有"。我会把"编译通过"说成"验证过"——必须靠你要求证据来矫正。

**判断原则:** 静态可读出来的问题,靠"硬约束 + 自审清单"拦;运行时才暴露的问题,靠"跑一遍 + 拿数据"拦。
没有第三种办法,别指望一句"请写得健壮"。

## 1. Known failure modes / 双方已知的失误模式

### AI side (我)
| 失误 | Cadence 里的实例 | 上游怎么拦 |
|---|---|---|
| 把运行时假设当事实 | TabView 销毁假设;`.dataConsumed` | 让我标注 `Ran / Compiled only / Not run`;关键生命周期用 `deinit` 日志验证 |
| 并发时序想当然 | URLProtocol 里 `Thread.sleep` | 约束里写"模拟延迟不得阻塞线程",并要求一条"两个并发请求"的测试 |
| 隔离/Sendable 没落实 | Combine + `@MainActor` 崩溃 | 约束写"Swift 6 mode;跨 actor 的闭包必须说明隔离" |
| 手势问题反复调阈值 | 三次 SwiftUI 层调参全失败 | 约束写"两个手势抢同一 touch → 用 failure requirement 表达优先级;调参超过一次就停下来换层" |
| 自己发明 UI 层级 | 为面试话题硬造 push 页 | 写"对标真实产品(Spotify Now Playing),不得新增需求之外的屏幕" |
| 过度声称 / 过度装饰 | "verified"、大段教学注释 | 要求每条结论带证据;注释只写 non-obvious why |
| 单次回复里自己当裁判 | 自己写、自己审、自己说没问题 | 审查与实现分两条消息;审查必须给 file:line |

### Human side (你)——说得直白一点
| 常见问题 | 后果 | 改法 |
|---|---|---|
| 语焉不详("做得健壮一点") | 我只能猜,猜的往往是 happy path | 换成可判定的句子:"取消时 URLSession 任务必须在 100ms 内停止" |
| 抽象概念多、硬约束少 | 我用"听起来合理"填空 | 抽象概念最多 1 句,后面跟 ≤7 条 pass/fail 约束 |
| 怀疑链增生("你确定吗?""再检查一遍") | 我会重复同一套推理,不产生新信息 | 改成"给我命令输出或 file:line";要求新证据,不是新措辞 |
| 约束太多、太碎 | 打断端到端推理,我开始逐条应付而不是整体设计 | 分阶段下约束:每阶段只给本阶段要查的那几条 |
| 把诊断当事实贴给我 | 我会顺着你的诊断走(即使不对) | 贴原始报错/截图 + 单独一行 `Hypothesis:`,让我先独立判断 |
| 重复交代已决定的事 | 浪费上下文,还会引入矛盾 | 把已定结论写进 `PROGRESS.md`;提示词里只引用文件名 |
| 一条消息塞多个交付物 | 我会都做、都做浅 | 一条消息 = 一个交付物 + 一个"完成判据" |

## 2. Rules for every prompt / 每条提示词的通用规则
1. **One message, one deliverable, one done-criterion.** 完成判据必须能用一条命令或一个肉眼可见现象判定。
2. **≤ 7 hard constraints**, each pass/fail, each with a one-clause *why*。
3. **Separate MUST from PREFER.** 否则我会把偏好当铁律或当建议。
4. **State non-goals.** 防止我顺手加功能。
5. **Reference real products, not abstractions** ("like Spotify's Now Playing", not "elegant UX")。
6. **Ask for review and implementation in different messages.**
7. **Demand evidence labels:** `Ran` (with output) / `Compiled only` / `Not run`。
8. **Give me permission to push back** and to stop at a stage boundary。
9. **Environment facts up front** (sandbox, simulator UDID, build/test commands)。
10. **Compact at stage end:** update `PROGRESS.md`, so the next stage starts from files, not from chat.

---

## 3. Stages / 阶段划分

建议总时长按 60 分钟面试:S0 5' → S1 10' → S2 15' → S3 7' → S4 15'(能做几个做几个) → S5 8'。
S4 之后的功能都是"加分项",主需求在 S2 结束时必须已经能演示。

### Stage 0 — Contract / 契约(你写,我不写代码)
- **核心思路:** 先对齐"做什么、不做什么、硬约束、怎么验证",再动手。便宜,但决定后面 80% 的返工量。
- **要点:** 目标 3 句话;non-goals;≤7 条硬约束;环境事实;让我复述 + 列假设 + 列最可能出错的 3 处。
- **欲实现功能:** 无(只产出计划)。
- **合理约束:** 只用 Apple 框架;单 SPM 包分 target;Feature 模块互不 import;每个 Task 有取消点;并发有上限;
  状态单一所有者;队列用 ID 不用 index;测试只测纯逻辑。
- **Done when:** 我的复述与你的意图一致,3 个风险点你认可或补充。

```text
Goal: Build a minimal music player in SwiftUI (iOS 18+): a song list from a mock API, tap to
play, a play queue, and streamed audio with a cache. This is an interview exercise and I will
explain every design decision aloud, so prefer simple, explainable designs over clever ones.

Non-goals: accounts, downloads, widgets, social features, anything not listed above.

Hard constraints (each is pass/fail):
1. Apple frameworks only. No third-party packages.
2. One local SPM package. CoreDomain holds protocols and models (Foundation only); Core*
   targets implement them; Feature* targets hold UI. Feature targets never import each other.
   The app target is the only composition root.
3. Every Task has a named owner and a cancellation point (.task(id:) or explicit cancel in deinit).
4. Concurrency is bounded: every fan-out states its max concurrency and why.
5. Every piece of mutable state has exactly one owner; UI state is derived, never duplicated.
6. A queue position is identified by song ID, never by array index.
7. Tests cover pure logic only (LRU, queue reducer, retry). No UI tests.

Environment: macOS, Xcode 26, iPhone 17 Pro simulator. The sandbox blocks CoreAudio, so audio
runs need the sandbox disabled. Build: `xcodebuild ... -destination 'id=<UDID>' build`; tests:
`swift test` in Packages/CadenceKit. `xcodebuild build` does not install; run `simctl install`.

Do not write code yet. Reply with: (a) a 5-line restatement of the goal, (b) the assumptions
you are making, (c) the 3 places you think are most likely to go wrong, (d) a stage plan.
Label anything you cannot verify without running it.
```

### Stage 1 — Walking skeleton / 骨架(先能跑通一条线)
- **核心思路:** 先用 fake 打通 `列表 → 点击 → 播放` 整条线,把模块边界和依赖方向一次定死。
  骨架错了后面全是返工;骨架对了,换真实现只是替换协议后面的东西。
- **要点:** CoreDomain 协议先行(`AudioEnginePlaying`、`SongCatalogFetching`、`ImageFetching`);
  composition root 只在 app target;fake 实现够用即可。
- **欲实现功能:** 列表显示 mock 歌曲;点击切到播放页;播放/暂停(fake engine 也行)。
- **合理约束:** 沿用 S0 的 1–7;不做缓存/流式/队列编辑/轮播。
- **Done when:** `swift build` + `swift test` 绿;app 能在模拟器启动并走完这条线;依赖图里没有 Feature→Feature。

```text
Stage 1: walking skeleton. Build the module layout from the contract and one end-to-end path
using fakes: song list -> tap -> player screen -> play/pause.

Deliverable: the package and app compile, and the path works with fake implementations behind
CoreDomain protocols.
Done when: `swift build` and `swift test` pass; I can launch the app on the simulator and tap
through the path; no Feature target imports another Feature target.

Out of scope for this stage: caching, streaming, queue editing, carousel, background audio.
Keep the S0 constraints. Report with labels: Ran (with output) / Compiled only / Not run.
```

### Stage 2 — Main requirement, for real / 主需求落地(能演示就是及格线)
- **核心思路:** 用真实现替换 fake:真实 mock API(自定义 URLProtocol)、真实封面异步加载、真实音频引擎,先整文件播放。
  这一阶段结束,面试的 main requirement 必须已经能演示。
- **要点:** 封面用 `.task(id:)` 取消并降采样;引擎先做整文件(`AVAudioEngine` + `AVAudioPlayerNode`);
  音频会话与中断处理放进一个共享协调者,不要散落。
- **欲实现功能:** 真实歌曲列表(含 loading/failed/empty 三态);点击进入播放器并真正出声;进度、seek。
- **合理约束:** S0 的 1–7;模拟延迟不得阻塞线程;`scheduleBuffer` 必须声明 completion 语义;
  所有"依赖运行时行为"的结论必须在模拟器上跑过再声称。
- **Done when:** 模拟器里能出声、能 seek;你看到截图或日志;`swift test` 绿。

```text
Stage 2: replace the fakes with real implementations for the main requirement.

Build: a mock catalog API served through a custom URLProtocol (simulated latency must never
block a thread), async cover loading with downsampling and cancellation via .task(id:), and a
whole-file AVAudioEngine + AVAudioPlayerNode player with a shared audio-session interruption
coordinator. The list needs loading / failed / empty states.

Done when: on the simulator, tapping a song plays audible audio, seek works, and the list scrolls
without loading covers for rows that already left the screen. `swift test` passes.

Constraints beyond the contract: when you call scheduleBuffer/scheduleSegment, state which
completion type you chose and why. Any claim that depends on runtime behavior (lifecycle,
audio, gestures) must be marked Not run until you have actually run it on the simulator and
quoted the observed result. Do not add screens that are not in the requirement.
```

### Stage 3 — Self-audit before enhancing / 先审再加(只审不改)
- **核心思路:** 在叠加复杂度之前,用清单把"静态可发现"的雷排掉。这是最便宜的一次质量投资。
  审与改必须分开:同一条消息里"边审边改"我会倾向于说没问题。
- **要点:** 每条清单要求 file:line 或"无";我必须区分"确认的问题"和"可能的问题"。
- **欲实现功能:** 无新功能。
- **合理约束:** 不得修改代码;不得泛泛而谈。
- **Done when:** 拿到一份带行号的发现清单;你逐条决定修或不修;修完再单独一条消息验证。

```text
Stage 3: audit only. Do NOT modify any file in this message.

Review the code written so far against this checklist. For each item, cite file:line for every
finding, or write "none" explicitly. Separate CONFIRMED defects from SUSPECTED ones, and say
what you would run to confirm each suspected one.
1. Every Task and closure that captures self: who owns it, can it form a cycle, can it outlive
   its owner?
2. Every async operation: is it cancelled when the view or owner goes away?
3. Every fan-out: what bounds the concurrency?
4. Every type crossing an actor boundary: is isolation or Sendable actually satisfied?
5. Every claim in comments or docs that depends on runtime behavior: was it ever run?
```

### Stage 4 — Enhancements, one at a time / 逐项增强(每次只加一个)
- **核心思路:** 每个增强先写"失败场景",再写实现,再写覆盖这些场景的测试。顺序:
  ① 分块流式 + 预取 + gapless(弱网模拟、重试退避);② LRU 缓存 + 磁盘目录缓存;③ 播放队列(重排、删除、跳转);
  ④ 轮播切歌;⑤ 后台播放 + 来电中断恢复。
- **要点:** 一个增强一条消息;每条都带 failure scenarios 和 done-criterion;
  手势类需求写"优先级关系"而不是"阈值"。
- **合理约束:** 并发有上限且说明;缓存容量有界;队列状态走纯 reducer;轮播嵌在播放页内,不 push 新页面;
  手势冲突必须用 recognizer 级别的 failure requirement,调阈值最多一次。
- **Done when(每项):** 失败场景各有一个测试或一次可复现的模拟器操作;`swift test` 绿。

```text
Stage 4.1: chunked streaming with prefetch and gapless playback.

Requirements: stream audio in fixed-size PCM chunks through a CoreDomain protocol; prefetch the
next 2 chunks concurrently with an explicit max concurrency of 2, and reorder results into
playback order; retry with exponential backoff; cache chunks in a bounded LRU.
Failure scenarios to handle and test first: (a) a chunk fails twice then succeeds, (b) two
requests in flight at once complete out of order, (c) the user skips songs mid-prefetch and the
old prefetch must be cancelled, (d) the cache is at capacity.
Done when: tests for (a)-(d) pass, and on the simulator with 150 ms latency / 10% failure rate,
playback has no audible gap across chunk boundaries (report what you observed, not what you expect).
Out of scope: UI changes, queue editing.
```

```text
Stage 4.3: playback queue with reorder, delete, and jump.

Requirements: model the queue as a value type keyed by currentSongID (never an index) with a
pure reducer (QueueAction -> new state) and a thin @Observable store. Deleting the current song
must advance to its neighbor; moving rows must not change which song is current.
Done when: reducer tests cover delete-current, move-current, jump, and empty-queue; the queue
screen supports drag-reorder, swipe-delete, and tap-to-jump on the simulator.
```

```text
Stage 4.4: swipe-to-change-song carousel inside the player screen.

Requirements: the cover area of the existing player screen is a horizontally paging carousel;
neighbors peek at the edges; settling on a page selects that song after a short debounce
implemented by task cancellation, not a timer property. Do not add a pushed or full-screen
page; match how Spotify's Now Playing behaves.
Done when: a fast multi-page flick commits only the page it settles on (verify by logging
selectSong calls and quote them), and finishing a song moves the carousel too.
```

```text
Stage 4.5: background playback and interruption handling.

Requirements: audio background mode enabled; pause on interruption began, resume on ended only
if shouldResume was set and we were playing before; pause when the output route disappears.
Done when: you have simulated an interruption and a route change on the simulator or explain
precisely what you could not exercise; report Ran / Not run for each.
```

### Stage 5 — Verify with tools / 用工具验证,不靠口头保证
- **核心思路:** Instruments 找泄漏和卡顿,拿前后数据。面试里能说"我用 Allocations 看到 X 个实例,
  修复后是 Y 个"远比"我觉得没泄漏"有说服力。
- **要点:** 先让我给出复现脚本(模板、操作、指标),你(或我)执行,数据回灌后再修。
  模拟器不支持 Leaks 和 Animation Hitches(Allocations、Time Profiler 可用);要 hitch 数据得上真机。
- **合理约束:** 只汇报测到的数,不编"峰值降低 X%";修复前后用同一套操作。
- **Done when:** 每个问题有"定位依据 + 修复 + 前后数字"。

```text
Stage 5: measure, then fix. Do not guess.

Step 1 (no code changes): give me a repeatable measurement plan for (a) a memory leak and
(b) scroll jank in the song list: which Instruments template, the exact scripted interaction,
and the single metric you will read (e.g. live instance count of class X; main-thread time under
symbol Y). Note which templates do not run on the simulator.
Step 2: after we run it, I will paste the numbers. Locate the cause from the data, fix it, and
re-run the identical script. Report before/after numbers only; if a number did not improve,
say so.
```

### Stage 6 — Narrative / 面试叙事(最后做,基于真实代码)
- **核心思路:** 讲故事只讲代码里真实存在、跑过的东西;每个考点对应一个文件和一个取舍。
- **要点:** 架构图(模块依赖方向);每个难点:问题 → 取舍 → 证据;诚实标出未做/未实测部分。
- **Done when:** 一页纸:每个 talking point 有对应文件和一句数据或测试证据。

```text
Stage 6: interview narrative. Using only what exists in the repo, write a one-page cheat sheet:
for each of the 6 hardest problems (streaming/gapless, cancellation, queue state, gesture
arbitration, Combine/MainActor isolation, leak and jank hunt) give: the problem, the decision
and the alternative rejected, and the evidence (file, test name, or measured number). Add a
final section "Known gaps" listing what was not built or not run on a device. Do not invent
numbers; if there is no evidence, write "no evidence".
```

---

## 4. Per-stage gate / 阶段门禁(每次收工做这件事)
1. 我更新 `docs/PROGRESS.md`:只写"能改变下一步动作"的事实和已定结论(不写测试数量、不写流水账)。
2. 你只确认两件事:Done-when 是否达到;有没有要改的约束。
3. 下一阶段的提示词只引用 `PROGRESS.md`,不重述前文。
4. 若中途出现崩溃:贴原始报错 + 一行 `Hypothesis:`;我先独立诊断,再对比你的假设。

## 5. What I need from you most / 我最需要你做到的三件事
1. **约束写成可判定的句子,且少。** 7 条以内,pass/fail。
2. **要证据,不要要保证。** "给我日志/命令输出/file:line",而不是"你确定吗"。
3. **运行时的事让我跑。** 手势、音频、生命周期——看到模拟器的结果再继续,别接受"理论上没问题"。
