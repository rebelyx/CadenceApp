# Senior iOS 备考：单 App 多考点练手方案
# Codename: Cadence
# Principle: 一个 app 骨架，多个 track；每个 track 对应一个面试考点；不重复造 demo。

## 0. 为什么不做多个mini app备考
所有考点，共享同一套领域模型：
Track / Chunk / Queue / Cache / Async Image / Player State / Network。

拆成多个 app 会重复：
- mock API
- 列表 UI
- 缓存层
- 并发模型
- 音频播放骨架

合并后：
- 一个 case study 可讲 5-7 个 Staff/Senior 考点
- 面试叙事集中，不散
- 低优先级考点直接排除

## 1. App 定义：Cadence
一个极简 AI 音乐播放器 + 歌曲列表 + 播放队列 + 流式音频缓存。

核心用户流程：
1. 打开 app，看到歌曲列表（mock API）
2. 滚动列表，高分辨率封面异步加载
3. 点击歌曲，进入播放器
4. 播放器流式加载音频 chunk，弱网下尽量 gapless
5. 播放队列可重排、可删除、可跳转
6. 全屏 Carousel 手势滑动切歌
7. 后台播放、来电中断、恢复
8. 用 Instruments 定位并修复一个内存泄漏 + 一个滚动卡顿

技术栈：
- 为展示音频、流媒体、高并发等常见技术栈/技术考点，本项目禁止引入“方便”的第三方库代替“手搓”考点。
- Swift + SwiftUI 为主
- 遇到性能瓶颈时局部切 UIKit / UICollectionView
- AVFoundation / AVAudioEngine / AVAudioPlayerNode
- async/await + TaskGroup + Task cancellation
- URLSession + 自定义弱网模拟
- 轻量 LRU 内存缓存 + 可选磁盘缓存
- XCTest 只测核心逻辑：LRU、Queue、Retry

## 2. Track 拆分：粒度细，但共享骨架

### Track 0 — 骨架与架构决策
目标：先定架构，再写功能。面试可讲“我如何为快速扩张的代码库选型”。

任务：
- 建 SPM 多 target：
  - App
  - FeaturePlayer
  - FeatureLibrary
  - CoreAudio
  - CoreNetworking
  - CoreCache
  - CoreDomain
- 定义依赖边界：UI 不直接依赖 URLSession / AVAudioEngine
- 选型：MVVM + 轻量 Clean
- 写一个 ADR（Architecture Decision Record）：
  - 为什么不用完整 MVI
  - 为什么音频层单独抽象
  - 为什么缓存层不暴露给 UI

考点：
- 架构选型 trade-off
- 模块化 / 依赖注入
- Staff 级别的技术方向定义

面试可讲：
“我为 Cadence 定了 4 层：UI、Feature、Core、Platform。音频引擎被隔离在 CoreAudio，UI 只依赖协议。这样测试播放队列时不需要真实音频引擎。”

### Track 1 — 本地播放 + Audio Session + 中断 + 后台
目标：覆盖音频播放基础，但不做流式。

任务：
- AVAudioEngine + AVAudioPlayerNode 播放本地文件
- 支持 play / pause / seek
- 配置 AVAudioSession：category、mode、options
- 支持后台播放
- 处理 interruption：
  - 来电模拟
  - 其他 app 抢占
  - route change（耳机拔出）
- 用 Instruments 测播放期间 CPU / 内存

考点：
- AVAudioEngine 架构
- Audio Session 生命周期
- 中断与恢复
- 后台播放约束
- Instruments 基础

面试可讲：
“我搭了一个最小播放器，发现 seek 后 player node 的 scheduleBuffer 状态没重置，导致 gapless 断裂。解决方式是重建 schedule 队列。”

### Track 2 — 流式 chunk + 缓存 + 弱网 + gapless
目标：最高优先级。直接对应 JD 的 streaming pipelines / real-time audio。

任务：
- 把本地播放改成 chunked streaming：
  - URLSession data task 分片下载
  - 每片写入临时文件或内存 buffer
  - AVAudioPlayerNode.scheduleBuffer 按序播放
- 实现预加载窗口：
  - 当前播放 chunk N
  - 确保 N+1、N+2 已就绪
- 实现 LRU 缓存：
  - 缓存已下载 chunk
  - 缓存上限，超出淘汰最久未使用
- 弱网模拟：
  - URLSessionConfiguration 限制带宽
  - 自定义延迟 / 丢包模拟
  - 观察 buffer underrun
- 加轻量 retry + exponential backoff：
  - 只重试失败的 chunk
  - 不搞完整线程安全网络管理器

考点：
- 流式音频
- gapless playback
- 缓存策略
- 弱网容错
- 重试与退避
- 音频延迟与内存权衡

面试可讲：
“弱网下 chunk N+1 没到，播放会断。我做了三件事：预加载窗口、LRU 缓存、指数退避重试。代价是内存换 gapless。”

### Track 3 — 播放队列 + 重排 + State 管理
目标：覆盖 code-pairing 中“重排播放队列”和复杂 UI state。

任务：
- 播放队列数据模型：
  - 当前 index
  - 下一首
  - 历史
- 支持：
  - 拖拽重排
  - 删除
  - 跳转
  - 随机 / 循环
- State 管理：
  - 单一数据源
  - 用 @Observable 或 ObservableObject
  - 可选：reducer 思路，避免 UI 直接改数组
- 处理边界：
  - 删除当前播放曲目
  - 重排后当前曲目 index 变化
  - 播放中队列被修改

考点：
- 复杂 UI state
- 数据流一致性
- 播放队列生命周期
- 可测试性

面试可讲：
“重排队列时最容易出 bug 的是当前 index 失效。我把队列操作收敛到一个 QueueStore，所有变更走 action，UI 只读状态。”

### Track 3.5 — 全屏 Carousel 手势切歌 + 状态同步
目标：覆盖音乐播放器必考的横向分页手势与音频联动。

任务：
- 实现全屏横向分页 Carousel（SwiftUI 原生 Paging 或 UIKit Compositional Layout 桥接）
- 封面图与 QueueStore 绑定，滑动切歌时 UI 与音频单一数据源同步
- 快速滑动的 Task cancellation 防抖：
  - 杀掉上一页图片下载与音频预加载
  - 防止状态错乱（UI 显示第 3 首，声音是第 5 首）
- 处理系统边缘返回手势冲突（Edge Swipe）
- 音频预加载与 Crossfade（结合 Track 2）
- 封面图异步加载 + 降采样（结合 Track 4）

考点：
- 高频手势交互 120Hz 流畅度
- UI/Audio 状态同步
- Task Cancellation 链
- 手势冲突处理

面试可讲：
“Carousel 切歌时遇到 UI 与音频状态错位，通过 QueueStore 收敛状态解决。快速滑动导致内存峰值，通过降采样 + 任务取消解决。”

### Track 4 — 歌曲列表 + 异步图片 + LRU + Cancellation
目标：覆盖 Swift Concurrency 和列表性能。

任务：
- mock API 返回歌曲列表 JSON
- SwiftUI LazyVStack 展示
- 高分辨率封面异步加载：
  - async/await
  - TaskGroup 并发加载
  - 图片降采样
- LRU 缓存图片和元数据
- Task cancellation：
  - 快速滚动时取消未完成请求
- MainActor 隔离：
  - UI 更新在主线程
  - 解码 / 解析在后台

考点：
- Swift Concurrency
- @MainActor / Sendable
- Task cancellation
- LRU 缓存
- 列表性能
- 内存与 CPU 平衡

面试可讲：
“快速滚动时旧请求还在跑，导致卡顿。我用 Task cancellation + 降采样 + LRU，把滚动帧率拉回 60。”

### Track 5 — Instruments + 性能优化 + 内存泄漏
目标：覆盖最容易被问的 iOS 性能题。

任务：
- 故意制造一个内存泄漏：
  - Task 强引用 self
  - 或闭包捕获 self
- 用 Instruments Leaks / Allocations 定位
- 修复
- 用 Time Profiler 看滚动 CPU
- 用 Animation Hitches 看卡顿
- 记录前后数据：
  - 内存峰值
  - CPU 占用
  - 帧率

考点：
- Instruments 工具选择
- 内存泄漏定位
- 性能优化
- 数据驱动调试

面试可讲：
“我用 Leaks 发现一个 Task 捕获了 self，导致播放器退出后不释放。改成 weak self 后内存峰值降了 X%。”

### Track 6 — 系统设计口头映射 + 面试叙事
目标：把 app 变成 System Design 和 Behavioral 的素材。

任务：
- 画一张架构图：
  - UI → Feature → CoreAudio / CoreNetworking / CoreCache → Platform
- 准备 3 个故事：
  1. 流式音频 gapless + 弱网
  2. 列表性能 + 内存泄漏
  3. 播放队列 state 管理 + 架构决策
  4. Carousel 手势 + 状态同步
- 口头练习：
  - “如果规模扩大 10 倍，哪里会先崩？”
  - “如果 chunk 下载失败率 10%，你怎么改？”
  - “为什么不用 MVI？”
  - “你如何决定哪些工作放 main actor？”

考点：
- System Design
- Trade-off 表达
- Staff 级别技术方向
- Behavioral / Ownership

### Track 7 — MVVM + Combine Framework（原计划漏项，2026-09-28 补上）
目标：原始技术栈只写了 "async/await + TaskGroup + Task cancellation"，完全没覆盖 MVVM 面试里同样
高频的 Combine 路径（`dataTaskPublisher` → operator 链 → `ObservableObject`/`@Published` 绑定）。
这是很多生产代码库仍在用、或正在向 async/await 迁移过程中的真实场景，值得单独占一个 Track，而
不是补丁式地塞进已有代码。

任务：
- 歌曲 2_1-2_9（`song9`...`song17`）单独开一个 Tab："Reels" —— TikTok/Reels 风格全屏竖向
  分页：进入即播放当前页，手指上滑（scroll down）立刻切到下一首并播放。
- 网络层全部用 Combine，不用 async/await：`CombineSongCatalogFetcher`/`CombineImageFetcher`/
  `CombineAudioFetcher`（CoreNetworking），对应的协议在 CoreDomain（`CombineNetworking.swift`，
  刻意打破"CoreDomain 只 import Foundation"的规则，注释里写明原因）。
- ViewModel 绑定层也用 Combine：`ReelsViewModel` 是 `ObservableObject` + `@Published`，不是
  这个项目其他地方统一用的 `@Observable` 宏 —— 两种绑定方式在同一个 app 里并排存在，作为一个
  明确的对比点。
- 音频本身走一个新的模拟 CDN 端点 `cadence-cdn://<songID>/full`（整个文件一次性返回，不走
  Track 2 的 chunk 切片），配合 Combine 的 `Publisher.values` 桥接回 async/await 去驱动
  Track 1 的 `AVEngineAudioPlayer`（整曲播放，不是 gapless 流式播放——这里的重点是网络层，不是
  重新演示 Track 2）。

踩坑记录（真实发生，不是假设）：
1. **Swift 6 + `@MainActor` + Combine 的一个真实崩溃**：在 `@MainActor` 类的方法里写的闭包，
   哪怕闭包本身完全不碰 `self`，也会默认继承 `@MainActor` 隔离——但 Combine 的 `sink`/`map`
   闭包类型不是 `@Sendable`，编译器不会报错，实际跑起来 Combine 从后台线程直接调用这个闭包，
   触发 `swift_task_checkIsolatedSwift` 崩溃（`BUG IN CLIENT OF LIBDISPATCH`）。
   `.receive(on: DispatchQueue.main)` 救不了——那是 GCD 层面的重新调度，不是 Swift Concurrency
   真正的 actor 切换。修复：给每个 Combine 会调用的闭包显式标 `@Sendable`，内部需要碰
   `@Published` 状态时用真正的 `Task { @MainActor in ... }` 去切。
2. **弱网带宽模拟不能不分场景地套用在整个文件下载上**：chunk/封面图用的 400KB/s 带宽上限是为
   ~1 秒的小 chunk 校准的；套用在一整个 ~60MB 的 WAV 文件上会让"点开就该秒播"变成等 2 分钟以
   上——不只是不真实，连正常演示都做不到。修复：给 `/full` 端点单独一套不限带宽（只保留延迟和
   失败率）的模拟条件，并在代码注释里说明为什么这两种端点不能共用同一套带宽假设。

考点：
- MVVM + Combine（`dataTaskPublisher`、`map`/`tryMap`/`decode`/`retry`/`catch`、
  `Publishers.MergeMany`）
- Combine ⇄ async/await 双向桥接（`Publisher.values` 消费；`AsyncStream` 结果发布为
  `@Published`）
- `ObservableObject`+`@Published` vs `@Observable` 宏的取舍
- Swift 6 严格并发下 Combine 闭包的隔离陷阱（真实踩过的坑，不是背题）

## 3. 考点矩阵

Track                      Audio  Concurrency  Cache  Network  Perf  Arch  State  Test
-------------------------  -----  -----------  -----  -------  ----  ----  -----  ----
Track 0 Skeleton             -        -          -       -       -   YES    -      -
Track 1 Local Play         YES        -          -       -     YES    -     -      -
Track 2 Streaming          YES      YES        YES     YES       -    -     -      -
Track 3 Queue              YES        -          -       -       -    -   YES    YES
Track 3.5 Carousel         YES      YES        YES       -     YES    -   YES     -
Track 4 List + Images        -      YES        YES     YES     YES    -     -      -
Track 5 Instruments          -        -          -       -     YES    -     -      -
Track 6 Narrative          YES      YES        YES     YES     YES  YES   YES    YES

## 4. 简历与面试映射

简历 bullet 可写：
- Built Cadence, a streaming audio player with gapless playback, LRU chunk cache, weak-network retry, and queue reordering.
- Implemented async image pipeline with TaskGroup, cancellation, downsampling, and LRU cache; fixed scroll jank via Instruments.
- Defined modular architecture with SPM targets and protocol boundaries; isolated audio engine for testability.
- Built full-screen carousel with gesture-driven paging, synchronized UI/audio state via single source of truth, and task cancellation for rapid swipes.

面试可展开：
- 为什么用 AVAudioEngine 而不是 AVPlayer
- 为什么预加载窗口是 N+2
- 为什么 LRU 容量这么设
- 为什么 cancellation 比降优先级更有效
- 如何用 Instruments 数据说服团队做优化
- Carousel 快速滑动时如何防止 UI 和音频状态错位