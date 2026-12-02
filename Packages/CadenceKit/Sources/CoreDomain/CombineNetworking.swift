import Combine
import Foundation

// MARK: - 为什么这里出现了 Combine / Why Combine shows up in CoreDomain here
//
// CoreDomain 的原则是"纯 Swift、只 import Foundation、零平台框架"——这三个协议是刻意的唯一
// 例外，因为 Combine 是 Apple 平台专属框架。破例的原因：这个 app 的其余部分全用 async/await +
// `@Observable`，如果没有一处用 Combine 写完整的 MVVM 绑定链路（`dataTaskPublisher` →
// operator 链 → `@Published`/`ObservableObject`），就少了"两种响应式风格分别是什么样、怎么
// 互相对照"这一块——很多生产代码库仍在用 Combine，或者正处在向 async/await 迁移的中途，两种都
// 认识、知道怎么互相桥接，是实际会遇到的场景，不是纯学术练习。`FeatureReels` 就是这三个协议
// 唯一的消费方——它的 ViewModel/Fetcher 全部用 Combine 写，跟其余 Feature 的 async/await +
// `@Observable` 写法并排存在，方便直接对照阅读。

/// Combine counterpart to `SongCatalogFetching` — same data, fetched and delivered through a
/// publisher chain instead of `async throws`.
public protocol CombineSongCatalogFetching: Sendable {
    func catalogPublisher() -> AnyPublisher<[CatalogItem], Error>
}

/// Combine counterpart to `ImageFetching`.
public protocol CombineImageFetching: Sendable {
    func imagePublisher(for url: URL) -> AnyPublisher<Data, Error>
}

/// Combine counterpart to `ChunkStreaming.fetchDescriptor`/`fetchChunk` — but deliberately
/// whole-file, not chunked. This protocol isn't re-demonstrating chunked/gapless streaming; it
/// needs a payload that's actually non-trivial in size (a whole song, not a thumbnail) to make
/// "practicing a real `dataTaskPublisher` request-response" mean something, which chunking
/// would only obscure.
public protocol CombineAudioFetching: Sendable {
    func audioDataPublisher(songID: String) -> AnyPublisher<Data, Error>
}
