#if canImport(UIKit)
import Combine
import CoreDomain
import UIKit

/// UIKit replacement for `ReelsView` (SwiftUI) — this is the version actually wired into the app
/// (via `ReelsUIKitScreen` in `CadenceApp`). `ReelsView`/`ReelsPageView`/`FastForwardPressGesture`
/// are kept, still compiling, but nothing calls them anymore: a vertical short-form feed is
/// exactly the case where SwiftUI's declarative `ScrollView` hides the things a real feed needs —
/// an exact "this cell just left/entered the screen" callback (not a debounced guess), and the
/// ability to invalidate *one* cell in place instead of recomputing a whole row's `body` on any
/// observed state change. `UICollectionView` gives both directly, which is why every real
/// short-form feed (TikTok, Reels, YouTube Shorts) builds its main scroll surface on it, not on a
/// declarative list.
///
/// Reads `ReelsViewModel` — the same `ObservableObject` `ReelsView` binds to — through raw
/// Combine (`$property.sink`) instead of a SwiftUI property wrapper. Same MVVM contract, proof
/// it doesn't care which UI framework is on the other end of it.
public final class ReelsCollectionViewController: UIViewController {
    private typealias DataSource = UICollectionViewDiffableDataSource<Int, Song>
    private typealias Snapshot = NSDiffableDataSourceSnapshot<Int, Song>

    private let viewModel: ReelsViewModel
    private var cancellables = Set<AnyCancellable>()
    private var hasTriggeredInitialVisibility = false
    private var isFastForwarding = false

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
        // the `ReelsUIKitScreen` call site), same visual contract as the SwiftUI version.
        view.contentInsetAdjustmentBehavior = .never
        view.delegate = self
        return view
    }()

    private lazy var dataSource: DataSource = {
        let registration = UICollectionView.CellRegistration<ReelsPageCell, Song> { [weak self] cell, indexPath, song in
            self?.configure(cell: cell, song: song, index: indexPath.item)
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
        observeViewModel()
    }

    public override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        collectionView.frame = view.bounds
        // One `UICollectionViewFlowLayout` item fills the full page; cheap enough at this scale
        // (single section, under 20 items) to just invalidate on every layout pass rather than
        // track the previous size by hand.
        collectionView.collectionViewLayout.invalidateLayout()
    }

    public override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        viewModel.stop()
    }

    // MARK: - Combine

    private func observeViewModel() {
        viewModel.$songs
            .receive(on: DispatchQueue.main)
            .sink { [weak self] songs in self?.apply(songs: songs) }
            .store(in: &cancellables)

        Publishers.CombineLatest4(
            viewModel.$currentSongID, viewModel.$isPlaying, viewModel.$currentTime, viewModel.$duration
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _, _, _, _ in self?.reconfigureCurrentSong() }
        .store(in: &cancellables)

        viewModel.$coverImagesBySongID
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.reconfigureVisibleSongs() }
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

    /// Precise, local cell invalidation — `reconfigureItems` re-runs just these items' cell
    /// registration closure for whichever of them are already on screen, instead of SwiftUI's
    /// "any observed property changed → recompute the whole row's `body`."
    private func reconfigure(songIDs: [String]) {
        guard !songIDs.isEmpty else { return }
        var snapshot = dataSource.snapshot()
        let items = snapshot.itemIdentifiers.filter { songIDs.contains($0.id) }
        guard !items.isEmpty else { return }
        snapshot.reconfigureItems(items)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func reconfigureCurrentSong() {
        guard let currentSongID = viewModel.currentSongID else { return }
        reconfigure(songIDs: [currentSongID])
    }

    private func reconfigureVisibleSongs() {
        let visibleSongIDs = collectionView.indexPathsForVisibleItems.compactMap { dataSource.itemIdentifier(for: $0)?.id }
        reconfigure(songIDs: visibleSongIDs)
    }

    private func configure(cell: ReelsPageCell, song: Song, index: Int) {
        let isCurrent = song.id == viewModel.currentSongID
        cell.configure(
            song: song,
            coverData: viewModel.coverImagesBySongID[song.id],
            isCurrent: isCurrent,
            isPlaying: viewModel.isPlaying && isCurrent,
            currentTime: isCurrent ? viewModel.currentTime : 0,
            duration: isCurrent ? viewModel.duration : 0,
            pageLabel: "\(index + 1) / \(dataSource.snapshot().numberOfItems)",
            overlaysHidden: isCurrent && isFastForwarding,
            onTogglePlayPause: { [weak self] in self?.viewModel.togglePlayPause() },
            onSeek: { [weak self] in self?.viewModel.seek(to: $0) }
        )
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
            setFastForwarding(true)
        default:
            setFastForwarding(false)
        }
    }

    private func setFastForwarding(_ isFastForwarding: Bool) {
        guard self.isFastForwarding != isFastForwarding else { return }
        self.isFastForwarding = isFastForwarding
        viewModel.setFastForward(isFastForwarding)
        reconfigureCurrentSong()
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
    /// callback the SwiftUI version doesn't have: `ReelsView` has to fake the same "did the user
    /// actually settle here" signal with a 100ms `Task.sleep` + cancellation race, because
    /// `scrollPosition(id:)` just reports every page the finger passes over, continuously, with
    /// no "and now it's stopped" event of its own.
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
    /// The direct, non-bridged version of what `FastForwardPressGesture` (SwiftUI) needs
    /// `UIGestureRecognizerRepresentable` to reach: a real `UIGestureRecognizerDelegate`
    /// `shouldBeRequiredToFailBy` relationship against the collection view's own pan gesture, so
    /// paging cannot begin until this long-press has definitively failed — the same
    /// `panGestureRecognizer.require(toFail:)` precedence every native paging feed uses,
    /// written directly against a real instance (`===`) instead of matching by type through a
    /// SwiftUI interop layer that never gets to see the actual recognizer.
    public func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        otherGestureRecognizer === collectionView.panGestureRecognizer
    }
}
#endif
