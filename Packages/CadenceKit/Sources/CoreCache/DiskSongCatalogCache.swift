import CoreDomain
import Foundation

// MARK: - 如果目录规模变大 / At scale: hundreds of songs, or an unbounded stream
//
// 这里用一个"整存整取"的单一 JSON 文件（single JSON blob）就够用，前提是整个 catalog 小到能
// 整体塞进内存——17 首歌 + 元数据撑死几 KB，`store()` 整份重写、`loadCachedCatalog()` 整份读入
// 反序列化，都是毫秒级的事，没有任何问题。但如果目录规模是几百首、几千首，甚至像 Spotify /
// YouTube Music 那样理论上无限长、靠不断分页加载、根本不存在"整个 catalog"这个概念的 stream，
// 这个"整存整取"策略会直接失效，原因有三个：
//
//   1. 内存峰值：把几万条记录一次性反序列化成 `[Song]` 数组，冷启动瞬间就是一次内存尖峰。
//   2. 写放大（write amplification）：哪怕只有一条记录的元数据变了，也要把整份文件重写一遍，
//      这个开销随目录增长线性变差，而变化量往往是常数级的（一次同步可能只改了几条）。
//   3. UI 需要"读了多少显示多少"（增量/分页加载），而不是"必须整份读完、反序列化完，才能渲染
//      List 的第一行"。
//
// 业界在这个规模下几乎统一转向本地结构化数据库——iOS 原生是 Core Data（内部就是对 SQLite 的
// ORM 封装），或者跳过 Core Data 直接用 SQLite（通常经由 GRDB.swift / FMDB 这类封装库）。核心
// 思路的转变是：不再缓存"catalog 这个对象"，而是拆成三件正交的事：
//
//   (a) 结构化数据库 + 分页查询（pagination） —— 而不是一次性反序列化整个数组
//   (b) 增量同步（delta sync） —— 只拉"上次同步之后变了什么"，而不是每次都拉全量列表
//   (c) 首屏优先（first-page-first） —— 冷启动只需要恰好够填满一屏的数据，不需要整个 catalog
//
// ---------------------------------------------------------------------------------------
// (a) Core Data 分页查询 / paginated fetch (pseudo-Swift):
//
//   let request = NSFetchRequest<CachedSongEntity>(entityName: "CachedSong")
//   request.sortDescriptors = [NSSortDescriptor(key: "sortIndex", ascending: true)]
//   request.fetchOffset = page * pageSize        // 跳过已经加载过的前面几页
//   request.fetchLimit  = pageSize               // 只要这一页
//   request.fetchBatchSize = pageSize            // SQLite 层也按批次物化，避免整批一次性加载
//   let rows = try context.fetch(request)
//
//   冷启动时只 fetch 第 0 页（比如 20 条），List 立刻可渲染；用户往下滚动到底部时再 fetch 下
//   一页——这正是 `NSFetchedResultsController` 存在的意义：它自带分页缓存和"新旧结果集"的
//   diff，UITableView/UICollectionView 可以直接从它的 delegate 回调拿到逐行的 insert/delete/
//   move，不需要自己手写"整份数组前后 diff"这一层，效果上就是给 Core Data 装了一层"响应式增量
//   视图"。
//
// ---------------------------------------------------------------------------------------
// (b) 增量同步 / delta sync (pseudocode):
//
//   struct CatalogSyncCursor { var lastSyncToken: String? }
//
//   func sync() async throws {
//       let cursor = loadCursorFromDisk()
//       // 服务端约定：只回"since 这个 token 之后新增/修改/删除的条目"，而不是全量列表——
//       // 这和 chunk streaming"只处理当前需要的那一小份，而不是全部"是同一个哲学。
//       let delta = try await api.fetchCatalogDelta(since: cursor.lastSyncToken)
//       try await backgroundContext.perform {
//           for row in delta.upserted { upsert(row, into: backgroundContext) }  // 按主键 upsert
//           for id in delta.deletedIDs { delete(id, from: backgroundContext) }   // 而非整表替换
//           try backgroundContext.save()
//       }
//       saveCursorToDisk(delta.newCursor)
//   }
//
//   这样即使目录有几万条，每次同步的网络 payload 和本地写入量都只和"这次变化了多少"成正比，
//   而不是和"目录总量"成正比。
//
// ---------------------------------------------------------------------------------------
// (c) 无限流/无限滚动目录的冷启动优化 —— 根本不存在"整个 catalog"可缓存，唯一合理的策略是把
// "最近一次看到的第一页"当成专门的冷启动占位内容来缓存：
//
//   1. 本地数据库里给 `sortIndex` 落在第一页范围内的行打一个 `isFirstPageSnapshot` 标记，
//      避免它们被 LRU/TTL 清理策略当成"过期数据"误删——它们的角色是"冷启动占位符"，不是普通缓存项。
//   2. 冷启动查询：`SELECT * FROM cached_song ORDER BY sortIndex LIMIT pageSize`——
//      这条查询的耗时和结果集大小永远是 O(pageSize)，跟目录总量有多大完全无关。
//   3. 拿到结果立刻渲染，同时后台照常对 page 0 发起网络刷新——还是同一套 stale-while-
//      revalidate，只是这里的 "stale" 现在只覆盖第一页，而不是整个目录。
//
//   SQLite 侧等价写法（GRDB 风格）：
//
//     try dbQueue.read { db in
//         try Song.order(Column("sortIndex")).limit(pageSize).fetchAll(db)
//     }
//
// ---------------------------------------------------------------------------------------
// 换句话说：`DiskSongCatalogCache` 这个"整存整取 JSON blob"的实现，是把上面 (a)(b)(c) 三件事
// 在"目录小到能整体放进内存"这个前提下简化、合并成了一件事——这是刻意的范围裁剪（YAGNI），不是
// 没考虑到规模问题；这段注释就是那条没写代码、但写在这里的"如果规模变了，这里要怎么长大"的路标。

/// Plain JSON file in the Caches directory — 17 songs is a few KB, nowhere near needing
/// anything heavier (Core Data, SQLite) for what's fundamentally "remember the last good list."
/// `NSLock`-guarded for the same reason as `LRUChunkCache`: nothing here assumes it's only ever
/// touched from one thread.
public final class DiskSongCatalogCache: SongCatalogCaching {
    private let fileURL: URL
    private let lock = NSLock()

    /// `directory` is overridable purely for testing (a throwaway temp directory) — production
    /// callers just take the default `.cachesDirectory`.
    public init(fileName: String = "song-catalog-cache.json", directory: URL? = nil) {
        let resolvedDirectory = directory
            ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        self.fileURL = resolvedDirectory.appendingPathComponent(fileName)
    }

    public func loadCachedCatalog() -> [Song]? {
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        return try? JSONDecoder().decode([Song].self, from: data)
    }

    public func store(_ songs: [Song]) {
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? JSONEncoder().encode(songs) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
