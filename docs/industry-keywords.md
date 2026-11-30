# 行业通识关键词 / Industry Keywords

每条两行：中文说明这个词对应的范式和本项目里的坑；英文是 agent 指令。指令按框架无关的规则写，具体 API 分 UIKit / SwiftUI 给出。
Each entry: one Chinese line (the paradigm and where this project hit it), one English directive. Directives state the rule framework-neutrally; concrete APIs are given per framework.

用法：任务里点到一个关键词 = 按这一条的指令做，不需要在任务里再复述；偏离指令时在 `docs/ARCHITECTURE.md` 里写明原因。报告现象时附上关键词，agent 按这一类问题的标准解法查，不对着现象调参数。
Usage: naming a keyword in a task means "apply this directive"; tasks do not restate it. Any deviation is justified in `docs/ARCHITECTURE.md`. A symptom report that names a keyword is investigated as that problem class, not tuned against.

## 手势 / Gestures

**Gesture disambiguation · failure requirements（手势仲裁 · 失败依赖）**
- 两个识别器争同一串触摸时，声明依赖关系（翻页必须等长按失败才能开始），不要各自调阈值赛跑；本项目的长按二倍速 vs 上下翻页前三次都在调阈值。
- When two recognizers compete for the same touches, declare a failure requirement instead of tuning thresholds, timers, or disabling scrolling. UIKit: `shouldBeRequiredToFailBy` / `require(toFail:)`, matched against the scroll view's own `panGestureRecognizer` by instance. SwiftUI: bridge with `UIGestureRecognizerRepresentable` when the competitor is a system recognizer.

## 架构 / Architecture

**Composition root · dependency injection（组合根 · 依赖注入）**
- 长期存在的对象在 App 层创建一次再往下传；本项目 `RootView` 的 `@State` 初始值每次初始化都新建整套对象。
- Create long-lived objects (view models, stores, engines) once at the app entry point and inject them; never construct them in a view or view controller initializer or a `@State` default expression.

**Single source of truth · unidirectional data flow（单一数据源 · 单向数据流）**
- 状态只有一个持有者，视图只读、改动只通过发 action；本项目轮播曾自己维护"当前页"并和 `QueueStore` 双向同步。
- Give each piece of state exactly one owner; views render it and send actions to change it. Never keep a second copy in a view and sync it in both directions.

**Reducer（纯状态转换）**
- 状态转换写成纯函数 `(state, action) -> state`，修改方法不对外暴露；本项目 `QueueReducer` 和 `PlaybackQueue` 职责重叠。
- Express state transitions as a pure `(State, Action) -> State` function on the value type; keep mutators private; isolate any non-pure step (e.g. shuffle randomness) and document it.

## 状态发布 / State publishing

**Atomic snapshot · torn read（原子快照 · 半新半旧状态）**
- 多个相关字段整体一次发布，不逐个赋值；本项目逐字段更新导致"新歌时长 + 旧歌结束时间"被误判为播完，跳过一首。
- Publish related fields as one value assignment (`state = State(...)`); never update them field by field where an observer can read an intermediate combination.

**Playback state machine（播放状态机）**
- 播放状态的转换要明确，不要靠多个布尔量拼；"播完"只能从当前曲目的完整快照判断。
- Model playback as explicit states and transitions (idle, loading, playing, paused, finished, failed); derive "finished" only from a consistent snapshot of the current item.

**Command serialization（命令串行化）**
- 对同一个引擎的命令（加载、播放、变速）一次只执行一个；本项目变速和换歌的加载撞在同一个 `AVAudioEngine` 上崩溃过。
- Route all commands to a shared engine (load, play, pause, seek, rate) through one serial path (an actor or a serial queue) so no two overlap; make repeatable commands idempotent (a repeated "held" report issues one rate change).

## SwiftUI 专用 / SwiftUI only

**State ownership（状态归属）**
- 先问"谁拥有它"再选包装器：自己拥有用 `@State`，注入用 `let`，要 `$` 绑定才用 `@Bindable`。
- Choose the property wrapper by ownership: `@State` only for state the view creates; plain `let` for injected `@Observable` objects; `@Bindable` only when `$` bindings are needed; `@ObservedObject` for injected `ObservableObject`.

## 生命周期 / Lifecycle

**Idempotent side effects（幂等副作用）**
- 视图出现时触发的副作用会重复执行，必须可重复；本项目切 tab 回来歌曲从头播。
- Treat every appearance-driven effect (`viewWillAppear`, `.task`, `onAppear`) as re-runnable: repeating it for the same input is a no-op.

**State restoration · resume semantics（状态恢复 · 恢复语义）**
- 离开再回来时先定清楚"接着播还是重来"，用户主动暂停要保留；本项目 Reels 回来不自动播，且加载中离开会永远没声音。
- Define resume semantics for every leave/return path (tab switch, background, page swipe) as a decision table: resume if playback was active or pending; keep a user-initiated pause; reload anything whose in-flight work was cancelled on leave. Track "selected item" separately from "item loaded in the engine".

## 列表与滚动 / Lists and scrolling

**Diffable = structure only · observe high-frequency state（数据源只描述结构 · 高频状态走观察）**
- snapshot 只描述"有哪些条目、什么顺序"，进度这类每秒变几次的状态由 cell 内容自己观察；本项目曾每 0.2 秒 `reconfigureItems`。
- Apply diffable snapshots only when the item set or order changes. Configure a cell once per dequeue; deliver per-item high-frequency state (progress, playing, 2x) by observation inside the cell, never via `reconfigureItems`. UIKit: the cell subscribes to the view model and cancels the subscription in `prepareForReuse`. SwiftUI content: `UIHostingConfiguration` + `@ObservedObject`.

**Cell reuse · prefetching（复用 · 预取）**
- 无限 feed 靠 cell 复用控制内存，靠预取让下一页提前就绪；划走的页要取消预取。
- For endless lists use `UICollectionView` reuse; load the next items' assets in `UICollectionViewDataSourcePrefetching.prefetchItemsAt` and cancel them in `cancelPrefetchingForItemsAt`. Memory must stay flat over a full scroll.

**Cursor-based pagination · prefetch threshold（游标分页 · 预取阈值）**
- 每次向后端要 N 条，滚到离末尾一定距离时要下一页；同一页不能并发请求两次，失败的页单独重试。
- Fetch pages by cursor with a fixed page size; request the next page when the visible range comes within a threshold of the end; allow at most one in-flight request per page; retry a failed page without refetching earlier pages; append in order.

**Paging with content insets · scroll anchor（带留白的分页 · 滚动基准点）**
- 留白、吸附、程序滚动、"当前是哪页"必须用同一个居中定义；本项目用内容 padding + 无 anchor 的 `scrollPosition`，导致程序切歌停在半路、单方向松手回弹。
- For a peek carousel, snapping, programmatic scrolling, and current-page detection share one centering definition. UIKit: compositional layout with `orthogonalScrollingBehavior = .groupPagingCentered`, or flow layout with `contentInset` + `targetContentOffset(forProposedContentOffset:withScrollingVelocity:)`; scroll with `scrollToItem(at:at: .centeredHorizontally)`; current page = item nearest the center. SwiftUI: `contentMargins(_:for: .scrollContent)` + `.viewAligned` + `scrollPosition(id:anchor: .center)`, never `.padding` inside the content.

**Scroll settle detection（停稳判定）**
- 只在滚动真正停下时提交"当前页变了"，快速连划划过的页不算。
- Commit "current page changed" exactly once per settle. UIKit: `scrollViewDidEndDecelerating` plus `scrollViewDidEndDragging(_:willDecelerate: false)`. SwiftUI: `onScrollPhaseChange` to `.idle`, or a debounced `scrollPosition`.

**Debounce（防抖）**
- 一串连续事件只处理最后一次；本项目轮播 220ms、Reels 判断停稳都用它。
- Collapse bursts of events to the last one with cancellation-based debounce (a `Task` that sleeps and is cancelled by the next event; Combine `debounce`); run the side effect only if it survives.

## 音频 / Audio

**Audio focus · interruption · route change（音频焦点 · 打断 · 线路变化）**
- 同一时刻只有一个来源出声；被来电等打断时暂停、结束后按规则恢复；耳机拔出时暂停；本项目进 Reels 要暂停 Player。
- An app-level coordinator owns which source may play; starting one source pauses the others. On `AVAudioSession` interruption begin, pause; on end, resume only if playback was active before. On route change `.oldDeviceUnavailable`, pause.

**Now Playing · remote commands（锁屏信息 · 远程控制）**
- 锁屏和控制中心显示当前歌曲并能控制播放，是音乐播放器的基本要求。
- Publish `MPNowPlayingInfoCenter` info (title, artist, artwork, duration, elapsed, rate) on every track or state change; handle `MPRemoteCommandCenter` play, pause, next, previous, and change-playback-position by sending the same actions the UI sends.

**Gapless · crossfade · chunked streaming + read-ahead（无缝衔接 · 交叉淡入淡出 · 分段流式 + 提前读取）**
- 按段缓冲、提前取后面几段，切歌用淡入淡出；见 `StreamingAudioEnginePlayer`。
- Stream audio in chunks with a fixed read-ahead window; schedule buffers with `.dataRendered` completion; crossfade on track change; never block playback start on the full file; a track change cancels the previous track's fetches.

## 并发 / Concurrency

**Structured concurrency · cancellation propagation · actor isolation（结构化并发 · 取消传递 · actor 隔离）**
- 任务跟着所属对象的生命周期走，上层取消下层跟着取消；本项目 Combine 闭包继承 `@MainActor` 隔离导致崩溃。
- Tie every `Task` to its owner's lifetime and cancel it on teardown; check cancellation after each `await`. Combine inside a `@MainActor` type: mark closures `@Sendable` and hop with `Task { @MainActor in }`, not `receive(on:)`.

## 网络与缓存 / Networking and caching

**Retry with exponential backoff + jitter · decorator（指数退避加随机抖动重试 · 装饰器）**
- 重试算法只写一份，装饰器只决定哪些调用要重试；本项目三份复制的循环里漏了一处没重试。
- Implement retry with exponential backoff once as a shared function; wrap each protocol implementation in a decorator that routes every network call through it; test each wrapped method, including give-up after max attempts.

**Request de-duplication · cancellation on reuse（请求去重 · 复用时取消）**
- 同一个资源同时只发一个请求，多个调用方共享结果；cell 被复用时取消旧请求，防止错图。
- Coalesce concurrent requests for the same resource into one in-flight task shared by all callers; cancel a cell's request when the cell is reused or the item scrolls away, and check the item identity before applying a result.

**Stale-while-revalidate（先给缓存，再后台刷新）**
- 启动时先显示上次缓存的列表，再向网络要新数据；断网时缓存仍可用。
- On load, show the cached data immediately, then refresh from the network and apply the diff; when the network fails, keep showing the cache and surface the error unobtrusively.

## 图片 / Images

**Off-main decode · downsampling（后台解码 · 降采样）**
- 不在主线程解码图片；本项目三处在主线程解码封面。
- Never decode images on the main thread or in a view's render path. Downsample to display size with ImageIO (`CGImageSourceCreateThumbnailAtIndex`) or decode with `byPreparingForDisplay()` off the main thread, then apply the result on the main actor.

## 交互约定 / UI conventions

**Button shows the action, not the state（按钮图标表示动作，不表示状态）**
- 播放中显示暂停，暂停时显示播放；本项目 Reels 曾用喇叭图标表示"正在播"。
- Toggle buttons display the action a tap performs (pause while playing, play while paused) and carry a matching accessibility label.

## 性能 / Performance

**Hitch · main-thread budget（掉帧卡顿 · 主线程每帧预算）**
- 用 Instruments 量，看具体符号的耗时，不凭感觉；见 `docs/perf/README.md`。
- Measure with Instruments (Time Profiler, Allocations; Leaks and Animation Hitches on a device) and report per-symbol main-thread time and instance counts; do not claim a performance result without before/after numbers.

## 验证 / Verification

**Regression test fails before the fix（回归测试先在未修复代码上失败）**
- 新测试必须先在没修的代码上失败，才证明它能抓住这个 bug。
- For every fix and every done criterion, add a test, run it with the fix reverted, confirm it fails, restore the fix; also reproduce the original symptom in the running app before and after.

**Independent review（独立审查）**
- 写代码的推理和检查的推理是同一套、盲点也一样，所以请一个没看过结论的审查者。
- Review with a fresh agent that has not seen your conclusions: give it only the code, `docs/ARCHITECTURE.md`, and the task's keywords; ask for violations with file:line and a concrete failing scenario; reproduce each finding before acting on it.
