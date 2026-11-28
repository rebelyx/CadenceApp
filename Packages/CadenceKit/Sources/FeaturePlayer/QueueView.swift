import CoreDomain
import SwiftUI

// MARK: - MVVM: View（没有自己专属的 ViewModel / a View with no dedicated ViewModel of its own）
//
// `QueueView` 直接绑定 `QueueStore`（一个共享 Store，见 `QueueStore.swift`），而不是先包一层
// "QueueViewModel"再绑定——因为 `QueueStore` 已经就是这个屏幕需要的全部状态和动作
// （`queue.songs`/`queue.repeatMode` 读，`send(_:)` 写），再包一层 ViewModel 只会变成
// "原样转发 Store 的每一个属性和方法"的样板代码。这是 MVVM 实践里常见的取舍：不是每个 View 都
// 必须有一个专属 ViewModel，"这个 View 需要的状态/动作已经被一个足够薄的共享层完整覆盖了"的时候，
// 直接绑定那一层就够了——对比 `LibraryView`/`PlayerView` 各自有一个只属于自己的 ViewModel。
struct QueueView: View {
    @Bindable var queueStore: QueueStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(queueStore.queue.songs) { song in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(song.title)
                            Text(song.artist)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if song.id == queueStore.queue.currentSongID {
                            Image(systemName: "speaker.wave.2.fill")
                                .foregroundStyle(.tint)
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture {
                        queueStore.send(.selectSong(id: song.id))
                    }
                }
                .onMove { queueStore.send(.move(fromOffsets: $0, toOffset: $1)) }
                .onDelete { offsets in
                    for index in offsets {
                        queueStore.send(.remove(id: queueStore.queue.songs[index].id))
                    }
                }
            }
            .navigationTitle("Up Next")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                #if os(iOS)
                ToolbarItem(placement: .topBarTrailing) {
                    EditButton()
                }
                ToolbarItemGroup(placement: .bottomBar) {
                    shuffleButton
                    Spacer()
                    repeatButton
                }
                #else
                ToolbarItemGroup(placement: .primaryAction) {
                    shuffleButton
                    repeatButton
                }
                #endif
            }
        }
    }

    private var shuffleButton: some View {
        Button {
            queueStore.send(.shuffle)
        } label: {
            Label("Shuffle", systemImage: "shuffle")
        }
    }

    private var repeatButton: some View {
        Button {
            queueStore.send(.cycleRepeatMode)
        } label: {
            Label("Repeat", systemImage: repeatIconName)
        }
    }

    private var repeatIconName: String {
        switch queueStore.queue.repeatMode {
        case .off: "repeat"
        case .repeatAll: "repeat.circle.fill"
        case .repeatOne: "repeat.1.circle.fill"
        }
    }
}
