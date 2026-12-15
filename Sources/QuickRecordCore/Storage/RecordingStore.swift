import Foundation

/// Files and history for recordings (PRD 5.4).
///
/// Layout under `rootDirectory` (default `~/Library/Application Support/CokacRecorder`):
/// - `Recordings/`  finished, validated MP4 files
/// - `InProgress/`  files being written; moved to `Recordings/` only after validation
/// - `history.json` metadata for the files in `Recordings/`
@MainActor
public final class RecordingStore {
    public let rootDirectory: URL
    public let recordingsDirectory: URL
    public let inProgressDirectory: URL
    private let historyURL: URL
    private let fileManager: FileManager

    /// Newest first.
    public private(set) var items: [RecordingItem] = []

    public static func defaultRootDirectory(fileManager: FileManager = .default) -> URL {
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("CokacRecorder", isDirectory: true)
    }

    /// The app was called QuickRecord before. Moves its folder (recordings and history)
    /// to `root` when `root` does not exist yet. Returns true when something was moved.
    @discardableResult
    public static func migrateLegacyRoot(to root: URL, fileManager: FileManager = .default) -> Bool {
        let legacy = root.deletingLastPathComponent().appendingPathComponent("QuickRecord", isDirectory: true)
        guard fileManager.fileExists(atPath: legacy.path), !fileManager.fileExists(atPath: root.path) else { return false }
        do {
            try fileManager.moveItem(at: legacy, to: root)
            return true
        } catch {
            return false
        }
    }

    public init(rootDirectory: URL, fileManager: FileManager = .default) {
        self.rootDirectory = rootDirectory
        self.recordingsDirectory = rootDirectory.appendingPathComponent("Recordings", isDirectory: true)
        self.inProgressDirectory = rootDirectory.appendingPathComponent("InProgress", isDirectory: true)
        self.historyURL = rootDirectory.appendingPathComponent("history.json")
        self.fileManager = fileManager
    }

    // MARK: Loading

    /// Creates the folders, reads the history, drops entries whose file is gone
    /// and adopts MP4 files in `Recordings/` that the history does not list.
    public func load() throws {
        try fileManager.createDirectory(at: recordingsDirectory, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: inProgressDirectory, withIntermediateDirectories: true)

        var loaded: [RecordingItem] = []
        if let data = try? Data(contentsOf: historyURL) {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            loaded = (try? decoder.decode([RecordingItem].self, from: data)) ?? []
        }
        var seen = Set<String>()
        loaded = loaded.filter { item in
            guard !seen.contains(item.fileName), fileExists(item.fileName) else { return false }
            seen.insert(item.fileName)
            return true
        }

        let onDisk = (try? fileManager.contentsOfDirectory(atPath: recordingsDirectory.path)) ?? []
        for name in onDisk where name.lowercased().hasSuffix(".mp4") && !seen.contains(name) {
            let url = recordingsDirectory.appendingPathComponent(name)
            let attributes = try? fileManager.attributesOfItem(atPath: url.path)
            let created = (attributes?[.creationDate] as? Date) ?? (attributes?[.modificationDate] as? Date) ?? Date()
            loaded.append(RecordingItem(fileName: name, createdAt: created, durationSeconds: 0, sizeBytes: fileSize(url)))
        }
        items = loaded.sorted { $0.createdAt > $1.createdAt }
        try save()
    }

    // MARK: Paths

    public func url(for item: RecordingItem) -> URL {
        recordingsDirectory.appendingPathComponent(item.fileName)
    }

    public func item(id: UUID) -> RecordingItem? {
        items.first { $0.id == id }
    }

    public var recent: [RecordingItem] { Array(items.prefix(10)) }

    public var totalBytes: Int64 { items.reduce(0) { $0 + $1.sizeBytes } }

    /// A fresh path in `InProgress/` for a recording starting at `date`.
    public func makeInProgressURL(date: Date) -> URL {
        inProgressDirectory.appendingPathComponent(RecordingFileNamer.fileName(date: date))
    }

    public func inProgressFiles() -> [URL] {
        let names = (try? fileManager.contentsOfDirectory(atPath: inProgressDirectory.path)) ?? []
        return names.filter { !$0.hasPrefix(".") }.map { inProgressDirectory.appendingPathComponent($0) }
    }

    // MARK: Changes

    /// Moves a validated file from `InProgress/` to `Recordings/` and records it.
    public func commit(
        inProgressURL: URL,
        createdAt: Date,
        durationSeconds: Double,
        pixelSize: PixelSize?,
        isRecovered: Bool = false
    ) throws -> RecordingItem {
        var name = inProgressURL.lastPathComponent
        if fileExists(name) {
            name = RecordingFileNamer.fileName(date: createdAt)
        }
        let destination = recordingsDirectory.appendingPathComponent(name)
        try fileManager.createDirectory(at: recordingsDirectory, withIntermediateDirectories: true)
        try fileManager.moveItem(at: inProgressURL, to: destination)
        let item = RecordingItem(
            fileName: name,
            createdAt: createdAt,
            durationSeconds: durationSeconds,
            sizeBytes: fileSize(destination),
            pixelWidth: pixelSize?.width,
            pixelHeight: pixelSize?.height,
            isRecovered: isRecovered
        )
        items.insert(item, at: 0)
        items.sort { $0.createdAt > $1.createdAt }
        try save()
        return item
    }

    /// Removes a file that will never be committed. Errors are ignored.
    public func discard(_ url: URL) {
        try? fileManager.removeItem(at: url)
    }

    public func setPinned(_ pinned: Bool, id: UUID) {
        mutate(id) { $0.isPinned = pinned }
    }

    public func markCopied(id: UUID, at date: Date) {
        mutate(id) { $0.lastCopiedAt = date }
    }

    public func delete(id: UUID) {
        guard let item = item(id: id) else { return }
        try? fileManager.removeItem(at: url(for: item))
        items.removeAll { $0.id == id }
        try? save()
    }

    /// Drops history entries whose file was deleted outside the app.
    @discardableResult
    public func pruneMissingFiles() -> [RecordingItem] {
        let missing = items.filter { !fileExists($0.fileName) }
        guard !missing.isEmpty else { return [] }
        let ids = Set(missing.map(\.id))
        items.removeAll { ids.contains($0.id) }
        try? save()
        return missing
    }

    /// Deletes what `policy` allows and reports whether the total is within the limit.
    @discardableResult
    public func applyRetention(_ policy: RetentionPolicy, protectedIDs: Set<UUID>, now: Date) -> RetentionPolicy.Plan {
        pruneMissingFiles()
        let plan = policy.plan(items: items, protectedIDs: protectedIDs, now: now)
        for id in plan.deletions {
            if let item = item(id: id) {
                try? fileManager.removeItem(at: url(for: item))
            }
        }
        if !plan.deletions.isEmpty {
            let ids = Set(plan.deletions)
            items.removeAll { ids.contains($0.id) }
            try? save()
        }
        return plan
    }

    // MARK: Helpers

    private func mutate(_ id: UUID, _ change: (inout RecordingItem) -> Void) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[index])
        try? save()
    }

    private func fileExists(_ name: String) -> Bool {
        fileManager.fileExists(atPath: recordingsDirectory.appendingPathComponent(name).path)
    }

    public func fileSize(_ url: URL) -> Int64 {
        let attributes = try? fileManager.attributesOfItem(atPath: url.path)
        return (attributes?[.size] as? NSNumber)?.int64Value ?? 0
    }

    private func save() throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(items)
        try data.write(to: historyURL, options: .atomic)
    }
}
