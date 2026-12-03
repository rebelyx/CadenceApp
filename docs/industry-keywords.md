# 行业通识关键词 / Industry Keywords

每条两行：中文说明这个词对应的范式和本项目里的坑；英文是可以直接放进提示词的指令。
Each entry: one Chinese line (the paradigm and where this project hit it), one English line (a directive usable verbatim in a prompt).

用法：描述现象时附上关键词，把问题直接归到一类，按这一类的标准解法做，不对着现象调参数。
Usage: attach the keyword to a symptom report so the agent classifies the problem and applies that class's standard solution instead of tuning against the symptom.

## 手势 / Gestures

**Gesture disambiguation · failure requirements（手势仲裁 · 失败依赖）**
- 两个识别器争同一串触摸时，声明依赖关系（翻页必须等长按失败才能开始），不要各自调阈值赛跑；本项目的长按二倍速 vs 上下翻页前三次都在调阈值。
- When two recognizers compete for the same touches, declare a failure requirement (`require(toFail:)` / `shouldBeRequiredToFailBy`, matched by instance) instead of tuning thresholds, timers, or `.scrollDisabled` fallbacks; in SwiftUI, bridge via `UIGestureRecognizerRepresentable` if the competing recognizer is a system one.

**Hit-testing before arbitration（先靠命中测试分流，再谈手势仲裁）**
- 只该在空白处生效的手势，放在控件下面单独一层，按钮上的触摸根本到不了它；本项目 Reels 双击挂在整页上，每个按钮都要等双击判定失败，快速点两下播放键还被吞掉一下。
- When a gesture should fire only on empty areas, put it on its own layer beneath the controls so hit-testing keeps touches on controls away from it; never attach a multi-tap recognizer to a container of buttons (every button waits for it to fail). Mark non-interactive overlays `.allowsHitTesting(false)`.

## 架构 / Architecture

**Composition root · dependency injection（组合根 · 依赖注入）**
- 长期存在的对象在 App 层创建一次再往下传；本项目 `RootView` 的 `@State` 初始值每次初始化都新建整套对象。
- Create long-lived objects (view models, stores, engines) once at the app entry point and pass them down; never construct them in a view initializer or a `@State` default expression.

**Dependency inversion · module boundaries（依赖倒置 · 模块边界）**
- Feature 只依赖 CoreDomain 里的协议，具体实现只在组合根出现；这样测播放器不需要真的音频引擎。
- Feature modules depend only on protocols in the domain module and never import each other; concrete types (URLSession, AVAudioEngine, caches) are named only in the composition root; every protocol with one implementation has a test double or a written reason.

**Single source of truth · unidirectional data flow（单一数据源 · 单向数据流）**
- 状态只有一个持有者，视图只读、改动只通过发 action；本项目轮播曾自己维护"当前页"并和 `QueueStore` 双向同步。
- Give each piece of state exactly one owner; views read it and send actions to change it. Do not keep a second copy in a view and sync it in both directions.

**Reducer（纯状态转换）**
- 状态转换写成纯函数 `(state, action) -> state`，修改方法不对外暴露；本项目 `QueueReducer` 和 `PlaybackQueue` 职责重叠。
- Express state transitions as a pure `(State, Action) -> State` function on the value type; keep mutators private; isolate any non-pure step (e.g. shuffle randomness) and document it.

**Stable identity · ID, not index（稳定标识：用 ID 不用下标）**
- 队列的"当前曲目"记 song ID；下标在重排、删除后会指向别的歌。见 `PlaybackQueue.currentSongID`。
- Identify the current item and list rows by a stable ID, never by array index; reordering or deleting other items must not change which item is current.

## 状态发布 / State publishing

**Atomic snapshot · torn read（原子快照 · 半新半旧状态）**
- 多个相关字段整体一次发布，不逐个赋值；本项目逐字段更新导致"新歌时长 + 旧歌结束时间"被误判为播完，跳过一首。
- Publish related fields as one value assignment (`state = State(...)`); never update them field by field where an observer can read an intermediate combination.

## 数据同步 / Data sync

**Optimistic update · rollback · per-key serialized writes（乐观更新 · 回滚 · 同一条目的写按顺序发）**
- 点了界面立刻变，请求在后面发；同一首歌的请求一个接一个发，这首歌的写全部结束时才对齐到服务器确认的状态（最后一个失败就是回滚）；并发发出去的话，"赞、取消、赞、取消"可能停在"赞"。
- Apply the change on screen at once; send writes for the same key one at a time, in order; reconcile to the last server-confirmed state only when that key's queue drains, so an earlier request's result never overwrites a newer choice.

**Versioned snapshots · stale response（快照带版本 · 过期响应）**
- 读请求发出前记下本地写序号，回来时跳过在那之后被写过的条目；本项目一个点赞前发出、点赞后才返回的列表请求会把赞冲掉，只看"还有没有写在路上"不够。
- Stamp each read request with the local write sequence before sending it; when the response arrives, skip every entry written after that stamp, not only entries with a write still in flight.

**Stale-while-revalidate（先显示缓存，再后台刷新）**
- 冷启动先显示上次缓存的列表，再请求新数据替换；只缓存跨启动仍然正确的数据（歌曲信息），不缓存点赞数、"我赞过"这类实时数据。
- Render the cached copy immediately, refresh in the background, replace it on success and keep it on failure; cache only data that stays valid across sessions (metadata), never live counts or per-user state.

## SwiftUI

**State ownership（状态归属）**
- 先问"谁拥有它"再选包装器：自己拥有用 `@State`，注入用 `let`，要 `$` 绑定才用 `@Bindable`。
- Choose the property wrapper by ownership: `@State` only for state the view creates; plain `let` for injected `@Observable` objects; `@Bindable` only when `$` bindings are needed; `@ObservedObject` for injected `ObservableObject`.

**Idempotent side effects（幂等副作用）**
- `.task` / `onAppear` 每次视图重新出现都会再跑，副作用必须可重复执行；本项目切 tab 回来歌曲从头播。
- Treat every `.task` / `onAppear` / `viewWillAppear` effect as re-runnable: guard it so repeating it for the same input is a no-op.

## 列表与滚动 / Lists and scrolling

**Diffable = structure only · observe high-frequency state（数据源只描述结构 · 高频状态走观察）**
- snapshot 只描述"有哪些条目、什么顺序"，进度这类每秒变几次的状态由 cell 内容自己观察；本项目曾每 0.2 秒 `reconfigureItems`。
- Apply diffable snapshots only when the item set or order changes; deliver per-item high-frequency state (progress, playing flag) through observation inside the cell (`UIHostingConfiguration` + `@ObservedObject`), never via `reconfigureItems`.

**Cell reuse · prefetching（复用 · 预取）**
- 无限 feed 需要复用和预取时用 `UICollectionView`，状态驱动的表单和进度界面用 SwiftUI。
- For endless feeds that need reuse, prefetching (`UICollectionViewDataSourcePrefetching`), precise settle callbacks, or instance-level gesture arbitration, use `UICollectionView`; otherwise default to SwiftUI.

**Paging with content insets · scroll anchor（带留白的分页 · 滚动基准点）**
- 留白、吸附、滚动位置必须用同一个基准；本项目用内容 padding + 无 anchor 的 `scrollPosition`，导致程序切歌停在半路、单方向松手回弹。
- For a peek carousel, set side insets with `contentMargins(_:for: .scrollContent)`, snap with `.viewAligned`, and bind `scrollPosition(id:anchor: .center)`; never inset with `.padding` inside the scroll content.

**Debounce（防抖）**
- 一串连续事件只处理最后一次；本项目轮播 220ms、Reels 判断停稳都用它。
- Collapse bursts of events (scroll position changes, search input) to the last one with cancellation-based debounce (`.task(id:)` + `Task.sleep`); commit side effects only after it survives.

## 生命周期 / Lifecycle

**State restoration · resume semantics（状态恢复 · 恢复语义）**
- 离开再回来时先定清楚"接着播还是重来"，用户主动暂停要保留；本项目 Reels 回来不自动播，且加载中离开会永远没声音。
- Define resume semantics explicitly for every leave/return path (tab switch, background, page swipe): resume if playback was active or pending, keep a user-initiated pause, and reload anything whose in-flight work was cancelled on leave.

## 音频 / Audio

**Audio focus · interruption（音频焦点 · 被打断）**
- 同一时刻只有一个来源出声，切换和被打断时暂停、结束后按规则恢复；本项目进 Reels 要暂停 Player。
- Allow one audible source at a time: on switching sources or on an `AVAudioSession` interruption, pause the other source, and resume only per the defined resume semantics.

**Audio session · background mode · route change（音频会话 · 后台播放 · 输出设备变化）**
- category 用 `.playback` 并打开 audio 后台模式；拔耳机暂停；中断结束只在系统给了 `shouldResume` 且之前在播时才恢复。见 `AudioSessionInterruptionCoordinator`。
- Configure `AVAudioSession` with `.playback` and the audio background mode; pause on a route change with reason `.oldDeviceUnavailable`; after an interruption ends, resume only if `.shouldResume` is set and playback was active before it began.

**Now Playing · remote commands（锁屏信息 · 远程控制）**
- 锁屏和控制中心显示歌曲信息，远程命令和屏幕按钮走同一个 action；本项目尚未实现。
- Update `MPNowPlayingInfoCenter` (title, duration, elapsed time, rate) on every playback state change, and route `MPRemoteCommandCenter` commands through the same actions as the on-screen buttons.

**Gapless · crossfade · chunked streaming + read-ahead（无缝衔接 · 交叉淡入淡出 · 分段流式 + 提前读取）**
- 按段缓冲、提前取后面几段，切歌用淡入淡出；见 `StreamingAudioEnginePlayer`。
- Stream audio in chunks with a fixed read-ahead window, schedule buffers with `.dataRendered` completion, and crossfade on track change; never block playback start on the full file.

**Playback state machine（播放状态机）**
- 播放状态的转换要明确，不要靠多个布尔量拼；切歌、播完、暂停的判定都基于完整快照。
- Model playback as explicit states and transitions (idle, loading, playing, paused, finished); derive "finished" only from a consistent snapshot of the current item.

## 并发 / Concurrency

**Structured concurrency · cancellation propagation · actor isolation（结构化并发 · 取消传递 · actor 隔离）**
- 任务跟着所属对象的生命周期走，上层取消下层跟着取消；本项目 Combine 闭包继承 `@MainActor` 隔离导致崩溃。
- Tie every `Task` to its owner's lifetime and cancel it on teardown; check cancellation after each `await`; mark Combine closures `@Sendable` and hop to the main actor with `Task { @MainActor in }`, not `receive(on:)`.

**Bounded concurrency（并发上限）**
- 每个扇出都写明最多同时几个、为什么；本项目流式播放提前取后两段，最多同时 2 个，结果按播放顺序重排。
- State a max concurrency for every fan-out (`withTaskGroup` adding tasks only up to the limit) and the reason for that number; reorder results into consumption order.

**Retain cycle · long-lived Task capturing self（循环引用 · 长时间运行的 Task 强持有 self）**
- 循环或订阅类的 Task 强持有 self，对象永远不释放；本项目练习里每个列表行一个永不结束的 Task，Allocations 里实例数只增不减（124 → 修复后 26）。
- In a `Task` or closure that outlives the call (loops, subscriptions, stored callbacks), capture `[weak self]`, exit when self is gone, store the Task and cancel it in `deinit`; confirm with the Allocations live-instance count, not by reading the code.

**Combine ⇄ async/await bridging（Combine 与 async/await 互通）**
- Combine 结果用 `.values` 转成异步序列消费；`ObservableObject + @Published`（Reels）和 `@Observable`（其余）在本项目并存做对照。
- Consume a publisher from async code with `.values`; publish async results to `@Published` on the main actor; use `@Observable` for new code and keep `ObservableObject` where Combine pipelines feed it.

## 网络 / Networking

**Retry with exponential backoff + jitter · decorator（指数退避加随机抖动重试 · 装饰器）**
- 重试算法只写一份，装饰器只决定哪些调用要重试；本项目三份复制的循环里漏了一处没重试。
- Implement retry with exponential backoff once as a shared function; wrap protocol implementations in decorators that route every network call through it; add a test per wrapped method.

**Idempotent write · set the target state（幂等写：发目标状态，不发"切换"）**
- 写接口发"赞 / 取消赞"，不发"切换"；重复发和重试都不会多算，所以重试才安全。
- Write endpoints set the target state (PUT to like, DELETE to unlike), never toggle, so a duplicated or retried request cannot double-count; only idempotent requests go through automatic retry.

**URLProtocol mock backend · simulated network conditions（URLProtocol 模拟后台 · 弱网模拟）**
- mock 后台走自定义 `URLProtocol`，延迟、带宽、失败率可配；本项目早先用 `Thread.sleep` 模拟延迟，把并发请求串行化了；整首歌下载套用小分段的带宽上限，点开要等两分钟。
- Serve the mock backend through a custom `URLProtocol` with injectable latency, bandwidth, and failure rate; implement delay without blocking a thread (never `Thread.sleep`); calibrate bandwidth per endpoint type.

## 图片 / Images

**Off-main decode · downsampling（后台解码 · 降采样）**
- 不在 `body` 里解码图片；本项目三处在主线程解码封面。
- Never decode images in `body` or on the main thread; decode in `.task(id:)` with `byPreparingForDisplay()` (or downsample via ImageIO to display size) and store the result in `@State`.

**Bounded LRU · cache key · request de-duplication（有界 LRU · 缓存键 · 同一请求去重）**
- 缓存必须有容量上限；缓存键要包含所有影响结果的参数，本项目同一封面两种尺寸若共用一个缓存，先请求的那个尺寸会污染另一个；同一 URL 同时只该发一次请求（本项目图片缓存尚未去重）。
- Bound every cache by count or bytes with LRU eviction; key entries by everything that changes the result (URL + target size); coalesce concurrent requests for the same key into one; keep caches behind the fetching protocol as a decorator.

## 交互约定 / UI conventions

**Button shows the action, not the state（按钮图标表示动作，不表示状态）**
- 播放中显示暂停，暂停时显示播放；本项目 Reels 曾用喇叭图标表示"正在播"。例外：点赞心形表示状态（实心=已赞），这是这类控件的通行做法。
- Toggle buttons display the action a tap performs (pause while playing, play while paused) and carry a matching accessibility label. Exception: a like heart shows state (filled = liked), the common convention for that control.

## 性能 / Performance

**Hitch · main-thread budget（掉帧卡顿 · 主线程每帧预算）**
- 用 Instruments 量，看具体符号的耗时，不凭感觉；本项目主线程里每次 `body` 都新建 `CIContext` 做模糊，同一段滚动 176 ms，挪到后台后为 0。模拟器能跑 Allocations 和 Time Profiler，Leaks 和 Animation Hitches 要真机。
- Measure with Instruments (Time Profiler, Allocations, Animation Hitches on device) and report per-symbol main-thread time; do not claim a performance fix without before/after numbers.

## 验证 / Verification

**Regression test fails before the fix（回归测试先在未修复代码上失败）**
- 新测试必须先在没修的代码上失败，才证明它能抓住这个 bug。
- For every bug fix, add a test, run it against the code with the fix reverted, confirm it fails, then restore the fix; also reproduce the original symptom in the running app before and after.

**Evidence labels · Ran / Compiled only / Not run（证据标签）**
- 每条结论标明真跑过、只编译过、还是没跑；"编译通过""没崩溃"不算验证行为。
- Label every claim Ran (with the observed output), Compiled only, or Not run; a successful build or "no crash" verifies nothing about behavior.

**Independent review（独立审查）**
- 审查和实现分开，审查者看不到实现者的结论；同一条消息里边审边改，agent 倾向于说没问题。
- Review in a separate pass by a reviewer that has not seen your conclusions; require file:line and a concrete failing scenario per finding; do not fix in the review pass.

**Raw error + hypothesis（原始报错 + 单独一行假设）**
- 报问题时贴原始报错或日志，自己的猜测单独写一行 `Hypothesis:`；agent 会顺着贴来的诊断走，即使它是错的。
- When a failure is reported, read the raw error first and diagnose independently; treat the reporter's `Hypothesis:` line as one candidate to confirm or reject with evidence.
