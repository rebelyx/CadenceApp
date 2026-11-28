#if canImport(UIKit)
import Combine
import CoreDomain
import UIKit

// MARK: - 为什么 Reels 这一屏用 UIKit / Why this one screen drops down to UIKit
//
// 全 app 默认 SwiftUI，只有这个竖向全屏 feed 的"滚动外壳"用 UIKit `UICollectionView`，cell 里面
// 的页面内容仍然是 SwiftUI（`ReelsPageCell` 用 `UIHostingConfiguration` 托管 `ReelsPageView`）。
// 这是路线图第 37 行"遇到性能瓶颈时局部切 UIKit"那条原则的具体落地：只下沉真正需要 UIKit 的那一层，
// 只下沉这一屏。
//
// **方法论 / How to decide**: 不是"UIKit 更快"这种笼统判断，而是逐项问"这个界面需要的能力，声明式
// 框架给不给"。生成表单、进度、结果列表这类"状态驱动的界面"，SwiftUI 更直接、迭代更快；无限长、需要
// 复用、预取、精确手势仲裁的滚动面，才值得付出多维护一种范式 + 一层桥接的代价。决定之前先量：同样的
// feed 塞几百条，两个版本分别刷到底，看 Allocations 的内存曲线。
//
// **SwiftUI（`ScrollView` + `LazyVStack`）vs UIKit（`UICollectionView`），逐项对比**:
//
// 1. 无限 feed 的内存 / Memory over an endless feed
//    - SwiftUI: `LazyVStack` 按需创建视图，但不像 cell 那样复用；刷得越深，留在内存里的越多。
//    - UIKit: cell 复用，内存基本不随滚动深度增长。这是 feed 场景选 UIKit 的核心理由。
//
// 2. 预取 / Prefetching
//    - SwiftUI: 没有预取接口，只能靠 `onAppear` 或滚动位置自己推算"下一个快要出现了"。
//    - UIKit: `UICollectionViewDataSourcePrefetching` 的 `prefetchItemsAt` / `cancelPrefetchingForItemsAt`，
//      可以把"下一首、下下一首的音频和封面"直接挂在系统给的时机上（和播放器"提前取 2 段"同一个思路）。
//
// 3. "停稳了"的时机 / Knowing the user actually settled on a page
//    - SwiftUI: `scrollPosition(id:)` 手指划过的每一页都会报告，没有"现在停住了"这个事件，所以被删掉
//      的 SwiftUI 版只能用 `.task(id:)` + 100ms `Task.sleep` + 取消来"猜"停稳（iOS 18 的
//      `onScrollPhaseChange` 能改善，但时机仍由框架决定）。100ms 而不是 0、也不是轮播的 220ms：竖向
//      feed 每划一次就整页提交，没有"边拖边犹豫"，只需要把一次快速连划合并成一次 `songBecameVisible`。
//    - UIKit: `scrollViewDidEndDecelerating` / `scrollViewDidEndDragging(_:willDecelerate:)` 在真正停稳
//      时各触发一次，见下面的 `UICollectionViewDelegate` 扩展。
//
// 4. 手势仲裁 / Gesture arbitration（长按 2 倍速 vs 翻页）
//    - 这里踩过的坑（教训本身比哪个框架更重要）：
//      a. 第一次：SwiftUI `.onLongPressGesture` + 调阈值（`maximumDistance` / `minimumDuration`）+
//         `.scrollDisabled` / `.onChange` 兜底。两个识别器各自看同一串触摸、各自凭计时器和位移猜自己
//         赢没赢，彼此没有协调，只是两个被调成"通常一致"的猜测。"通常"就是 bug：长按还在 pressing 的
//         几毫秒里，ScrollView 已经开始翻页，`setPlaybackRate` 和换歌的 `load()/play()` 撞在同一个
//         `AVAudioEngine` 上，直接崩溃；把阈值收紧防崩，反过来又把滚动弄死。
//      b. 第二次：换成 `minimumDistance: 0` 的 `DragGesture` + `.simultaneousGesture`。更糟：ScrollView
//         里的零距离拖拽会在 `UIScrollView` 自己的 pan 识别器看到触摸之前就抢走它。
//      c. 正解：不赛跑。用 `UIGestureRecognizerDelegate` 的 `shouldBeRequiredToFailBy`，让翻页的 pan
//         必须等长按"确定失败"才能开始（等价于 `panGestureRecognizer.require(toFail:)`）。真滑动在头几个
//         点就超出 `allowableMovement`，长按立即失败、pan 正常开始，没有可感知的延迟；而识别器一旦失败
//         就不能在同一次触摸里"复活"，所以已经在滚的触摸永远不会误入快进。真长按则被识别，"识别成功"
//         不等于"失败"，所以这次触摸剩下的时间里 pan 结构上无法开始。
//    - SwiftUI: 要拿到 c，必须用 iOS 18 的 `UIGestureRecognizerRepresentable` 桥回 UIKit，还只能按
//      类型（`is UIPanGestureRecognizer`）匹配，看不到 ScrollView 真正的那个 pan 实例。
//    - UIKit: 原生支持，直接对 `collectionView.panGestureRecognizer` 这个实例（`===`）声明关系。
//
// 5. 高频状态怎么进 cell / How high-frequency state reaches a cell
//    - 原则（两边一样）：数据源 / snapshot 只描述"有哪些条目、什么顺序"；每秒变好几次的播放进度、
//      播放状态，走"观察"直达 cell 内容，不走 `reconfigureItems`。
//    - 这里的做法（Apple WWDC22 "Use SwiftUI with UIKit" 推荐的模式）：`UIHostingConfiguration`
//      里的 `ReelsPageView` 用 `@ObservedObject` 观察 `ReelsViewModel`，数据一变 SwiftUI 自己更新那块
//      视图，不需要 UIKit 侧重建 configuration。早先版本用 `CombineLatest4` 订阅进度，每 0.2 秒
//      `reconfigureItems` 一次，等于每秒 5 次重跑 cell registration、重建 hosting 内容，就是把高频
//      状态塞进了数据源：错误的数据流，跟"有没有卡"无关。
//
// 6. 生成流程这类表单 / 进度界面
//    - SwiftUI 明显更好：`@Observable` + async/await，状态驱动，写起来短，迭代快。
//    - UIKit 啰嗦，没有优势。
//
// 7. 团队与一致性
//    - SwiftUI: 全 app 一种范式，上手快。
//    - UIKit: 多一种范式，多一层 SwiftUI ↔ UIKit 桥（`ReelsUIKitScreen` + `UIHostingConfiguration`）要维护。
//
// **结论 / Verdict**: app 整体 SwiftUI；只有"无限、复用、预取、精确手势"的 feed 外壳下沉 UIKit，cell
// 内容仍用 SwiftUI。反过来什么时候该选 SwiftUI：feed 只有几十条精选、或者团队只会 SwiftUI，那么
// SwiftUI 版更短、和其他页面一致，就该用它。
//
// 读 `ReelsViewModel`（`ObservableObject`）的方式也分两种，同一个 MVVM 契约：这里（UIKit 侧）只用原始
// Combine `$songs.sink` 订阅"条目列表变了"这一件事；cell 内容（SwiftUI 侧）用 `@ObservedObject` 订阅其余状态。
public final class ReelsCollectionViewController: UIViewController {
    private typealias DataSource = UICollectionViewDiffableDataSource<Int, Song>
    private typealias Snapshot = NSDiffableDataSourceSnapshot<Int, Song>

    private let viewModel: ReelsViewModel
    private var cancellables = Set<AnyCancellable>()
    private var hasTriggeredInitialVisibility = false

    private lazy var collectionView: UICollectionView = {
        let layout = UICollectionViewFlowLayout()
        layout.scrollDirection = .vertical
        layout.minimumLineSpacing = 0
        layout.minimumInteritemSpacing = 0
        let view = UICollectionView(frame: .zero, collectionViewLayout: layout)
        view.isPagingEnabled = true
        view.showsVerticalScrollIndicator = false
        view.backgroundColor = .black
        // Full-bleed per page — the tab bar floats on top as a translucent overlay (set up at
        // the `ReelsUIKitScreen` call site). The tab bar is never hidden: an earlier pass hid it
        // for a "fuller" screen, which left no way to leave this tab at all. "Full screen" means
        // the content reaches every edge, not that the tab bar gets suppressed.
        view.contentInsetAdjustmentBehavior = .never
        view.delegate = self
        return view
    }()

    /// The cell registration runs only when a cell is dequeued for an item (first appearance or
    /// reuse) — never on a playback tick. Everything that changes while a page is on screen
    /// reaches it through `@ObservedObject` inside `ReelsPageView` (point 5 above).
    private lazy var dataSource: DataSource = {
        let registration = UICollectionView.CellRegistration<ReelsPageCell, Song> { [weak self] cell, _, song in
            guard let self else { return }
            cell.configure(song: song, viewModel: self.viewModel)
        }
        return DataSource(collectionView: collectionView) { collectionView, indexPath, song in
            collectionView.dequeueConfiguredReusableCell(using: registration, for: indexPath, item: song)
        }
    }()

    public init(viewModel: ReelsViewModel) {
        self.viewModel = viewModel
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        collectionView.frame = view.bounds
        view.addSubview(collectionView)
        configureFastForwardGesture()
        observeSongs()
    }

    public override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        collectionView.frame = view.bounds
        // One `UICollectionViewFlowLayout` item fills the full page; cheap enough at this scale
        // (single section, under 20 items) to just invalidate on every layout pass rather than
        // track the previous size by hand.
        collectionView.collectionViewLayout.invalidateLayout()
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        viewModel.screenWillAppear()
    }

    public override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        viewModel.screenWillDisappear()
    }

    // MARK: - Combine

    /// The only thing UIKit subscribes to: the list of items. Structure goes through the
    /// diffable snapshot; per-page state does not (point 5 above).
    private func observeSongs() {
        viewModel.$songs
            .receive(on: DispatchQueue.main)
            .sink { [weak self] songs in self?.apply(songs: songs) }
            .store(in: &cancellables)
    }

    private func apply(songs: [Song]) {
        var snapshot = Snapshot()
        snapshot.appendSections([0])
        snapshot.appendItems(songs, toSection: 0)
        dataSource.apply(snapshot, animatingDifferences: false)

        guard !hasTriggeredInitialVisibility, let first = songs.first else { return }
        hasTriggeredInitialVisibility = true
        viewModel.songBecameVisible(first)
    }

    // MARK: - Long-press-to-fast-forward

    private func configureFastForwardGesture() {
        let recognizer = UILongPressGestureRecognizer(target: self, action: #selector(handleFastForwardGesture(_:)))
        recognizer.minimumPressDuration = 0.35
        recognizer.allowableMovement = 10
        recognizer.delegate = self
        collectionView.addGestureRecognizer(recognizer)
    }

    @objc private func handleFastForwardGesture(_ recognizer: UILongPressGestureRecognizer) {
        switch recognizer.state {
        case .began, .changed:
            viewModel.setFastForward(true)
        default:
            // .ended, .cancelled, .failed, .possible — none of these mean "still fast-forwarding".
            viewModel.setFastForward(false)
        }
    }
}

extension ReelsCollectionViewController: UICollectionViewDelegateFlowLayout {
    /// `UICollectionViewFlowLayout.itemSize` defaults to 50×50 — without this, every page tiles
    /// into a tiny grid instead of filling the screen one-per-swipe. Computed here (not set once
    /// as a stored `layout.itemSize`) so it stays correct across rotation/size-class changes
    /// without separate bookkeeping.
    public func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        sizeForItemAt indexPath: IndexPath
    ) -> CGSize {
        view.bounds.size
    }
}

extension ReelsCollectionViewController: UICollectionViewDelegate {
    /// Fires exactly once per real settle — a fling re-fires this once it actually stops, a
    /// drag that ends with no fling never reaches this at all (see
    /// `scrollViewDidEndDragging(_:willDecelerate:)` below for that case). This is the precise
    /// "the user settled here" callback that SwiftUI's `scrollPosition(id:)` doesn't have
    /// (point 3 above).
    public func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        handleSettledPaging(scrollView)
    }

    public func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        guard !decelerate else { return }
        handleSettledPaging(scrollView)
    }

    private func handleSettledPaging(_ scrollView: UIScrollView) {
        let itemCount = dataSource.snapshot().numberOfItems
        guard scrollView.bounds.height > 0, itemCount > 0 else { return }
        let rawIndex = Int(round(scrollView.contentOffset.y / scrollView.bounds.height))
        let index = min(max(rawIndex, 0), itemCount - 1)
        guard let song = dataSource.itemIdentifier(for: IndexPath(item: index, section: 0)) else { return }
        viewModel.songBecameVisible(song)
    }
}

extension ReelsCollectionViewController: UIGestureRecognizerDelegate {
    /// Point 4c above, written directly: paging's pan gesture may not begin until this long-press
    /// has definitively failed. Matched against the real instance (`===`), which a SwiftUI
    /// `UIGestureRecognizerRepresentable` can't do — it only sees other recognizers by type.
    /// UIKit queries this for every other in-flight recognizer (button taps, the scrub `Slider`,
    /// the pan); only the collection view's own pan is made to wait.
    public func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        otherGestureRecognizer === collectionView.panGestureRecognizer
    }
}
#endif
