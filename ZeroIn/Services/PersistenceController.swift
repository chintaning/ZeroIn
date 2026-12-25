import Foundation
import SwiftData

@MainActor
final class PersistenceController {
    static let shared = PersistenceController()

    let container: ModelContainer

    init(inMemory: Bool = false) {
        if !inMemory {
            Self.migrateSandboxedStoreIfNeeded()
        }

        let schema = Schema([
            Project.self,
            TaskItem.self,
            TimeSession.self,
            SubtaskItem.self,
            AppUsageSession.self
        ])

        let configuration = ModelConfiguration(
            schema: schema,
            isStoredInMemoryOnly: inMemory,
            cloudKitDatabase: .none
        )

        do {
            container = try ModelContainer(for: schema, configurations: [configuration])
        } catch {
            fatalError("Failed to initialize SwiftData ModelContainer: \(error)")
        }
    }

    static func inMemory() -> PersistenceController {
        PersistenceController(inMemory: true)
    }

    /// Preserves existing local SwiftData store if migrating from an earlier sandboxed build.
    private static func migrateSandboxedStoreIfNeeded() {
        let fileManager = FileManager.default
        guard let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return
        }

        let destinationStore = appSupport.appendingPathComponent("default.store")
        guard !fileManager.fileExists(atPath: destinationStore.path) else {
            return
        }

        let sandboxAppSupport = fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Containers/com.zeroin.app/Data/Library/Application Support")
        let sandboxStore = sandboxAppSupport.appendingPathComponent("default.store")
        guard fileManager.fileExists(atPath: sandboxStore.path) else {
            return
        }

        try? fileManager.createDirectory(at: appSupport, withIntermediateDirectories: true)
        for suffix in ["", "-shm", "-wal"] {
            let src = sandboxAppSupport.appendingPathComponent("default.store\(suffix)")
            let dst = appSupport.appendingPathComponent("default.store\(suffix)")
            if fileManager.fileExists(atPath: src.path), !fileManager.fileExists(atPath: dst.path) {
                try? fileManager.copyItem(at: src, to: dst)
            }
        }
    }
}
