import Foundation

/// Files and history for recordings (PRD 5.4).
///
/// Layout under `rootDirectory` (default `~/Library/Application Support/CokacRecorder`):
/// - `Recordings/`  finished, validated MP4 files (the default recordings folder)
/// - `InProgress/`  files being written; moved to the recordings folder only after validation
/// - `history.json` metadata for the files in `Recordings/`
/// - `History/<id>.json` metadata for a folder the user chose, one file per folder, so
///   pins and durations come back when the user switches to that folder again
///
/// A folder the user chose is used as it is (files go straight into it) and holds other
/// files too: only files named like a recording (`CokacRecorder_….mp4`) are treated as
/// recordings there, so automatic cleanup never touches anything else.
@MainActor
public final class RecordingStore {
    public let rootDirectory: URL
    public private(set) var recordingsDirectory: URL
    public let inProgressDirectory: URL
    /// True when `recordingsDirectory` is a folder the user chose.
    public private(set) var usesCustomDirectory = false
    private var historyURL: URL
    private let fileManager: FileManager

    /// Why a chosen folder can't be used.
    public enum FolderError: Error, Equatable, CustomStringConvertible {
        case missing(String)
        case notWritable(String)
        case insideAppFolder(String)
        /// A recording is being made or saved; it must land in one folder.
        case busy

        public var description: String {
            switch self {
            case .missing(let path):
                return L(ko: "폴더가 없습니다: \(path)", en: "The folder does not exist: \(path)", ja: "フォルダがありません: \(path)", zh: "文件夹不存在：\(path)")
            case .notWritable(let path):
                return L(ko: "폴더에 쓸 수 없습니다: \(path)", en: "Can't write to the folder: \(path)", ja: "フォルダに書き込めません: \(path)", zh: "无法写入文件夹：\(path)")
            case .insideAppFolder(let path):
                return L(ko: "앱 내부 폴더는 고를 수 없습니다: \(path)", en: "The app's own folders can't be chosen: \(path)", ja: "アプリ内部のフォルダは選べません: \(path)", zh: "不能选择应用内部的文件夹：\(path)")
            case .busy:
                return L(ko: "녹화 중이거나 저장 중에는 바꿀 수 없습니다", en: "Can't change it while recording or saving", ja: "録画中または保存中は変更できません", zh: "录制或保存时无法更改")
            }
        }
    }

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

    /// The default recordings folder, `Recordings/` under the root.
    public var defaultRecordingsDirectory: URL {
        rootDirectory.appendingPathComponent("Recordings", isDirectory: true)
    }

    /// Checks that `folder` can hold recordings: it exists, is a folder, can be written
    /// to, and is not one of the app's own folders (which would mix up the files).
    public func checkFolder(_ folder: URL) throws {
        let path = folder.standardizedFileURL.path
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw FolderError.missing(path)
        }
        let root = rootDirectory.standardizedFileURL.path
        if path == root || path.hasPrefix(root + "/") {
            throw FolderError.insideAppFolder(path)
        }
        guard fileManager.isWritableFile(atPath: path) else {
            throw FolderError.notWritable(path)
        }
    }

    /// Switches where finished recordings go: `folder`, or the default folder for nil,
    /// and loads that folder's recordings. Recordings already saved stay where they are;
    /// they come back when the user switches back. Nothing changes when this throws.
    public func useRecordingsDirectory(_ folder: URL?) throws {
        if let folder { try checkFolder(folder) }
        let previous = (recordingsDirectory, historyURL, usesCustomDirectory, items)
        if let folder {
            recordingsDirectory = folder.standardizedFileURL
            historyURL = Self.historyURL(forCustomFolder: recordingsDirectory, root: rootDirectory)
            usesCustomDirectory = true
        } else {
            recordingsDirectory = defaultRecordingsDirectory
            historyURL = rootDirectory.appendingPathComponent("history.json")
            usesCustomDirectory = false
        }
        do {
            try load()
        } catch {
            (recordingsDirectory, historyURL, usesCustomDirectory, items) = previous
            throw error
        }
    }

    /// `History/<id>.json`, the id a stable hash of the folder's path (FNV-1a, 64 bits):
    /// Swift's `hashValue` changes from launch to launch.
    static func historyURL(forCustomFolder folder: URL, root: URL) -> URL {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in folder.standardizedFileURL.path.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        let id = String(hash, radix: 16)
        return root.appendingPathComponent("History", isDirectory: true).appendingPathComponent("\(id).json")
    }

    /// In a folder the user chose, only files named like a recording are ours.
    private func isRecordingFile(_ name: String) -> Bool {
        guard name.lowercased().hasSuffix(".mp4") else { return false }
        return !usesCustomDirectory || name.hasPrefix(RecordingFileNamer.prefix)
    }

    // MARK: Loading

    /// Creates the folders, reads the history, drops entries whose file is gone
    /// and adopts MP4 files in `Recordings/` that the history does not list.
    public func load() throws {
        // A chosen folder is never created: if it is gone (an unplugged drive), say so.
        if usesCustomDirectory {
            try checkFolder(recordingsDirectory)
        } else {
            try fileManager.createDirectory(at: recordingsDirectory, withIntermediateDirectories: true)
        }
        try fileManager.createDirectory(at: inProgressDirectory, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: historyURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        var loaded: [RecordingItem] = []
        if let data = try? Data(contentsOf: historyURL) {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            loaded = (try? decoder.decode([RecordingItem].self, from: data)) ?? []
        }
        var seen = Set<String>()
        loaded = loaded.filter { item in
            guard !seen.contains(item.fileName), isRecordingFile(item.fileName), fileExists(item.fileName) else { return false }
            seen.insert(item.fileName)
            return true
        }

        let onDisk = (try? fileManager.contentsOfDirectory(atPath: recordingsDirectory.path)) ?? []
        for name in onDisk where isRecordingFile(name) && !seen.contains(name) {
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

    /// The newest recording whose file is still in the recordings folder, for opening the
    /// folder with it selected; nil when there is none.
    public var newestExistingURL: URL? {
        items.first { fileExists($0.fileName) }.map(url(for:))
    }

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
        if usesCustomDirectory {
            // Gone since it was chosen: fail and leave the file in InProgress, where the
            // next launch recovers it (into the default folder if this one is still gone).
            try checkFolder(recordingsDirectory)
        } else {
            try fileManager.createDirectory(at: recordingsDirectory, withIntermediateDirectories: true)
        }
        // Across volumes (an external drive) this copies, then removes the original. If the
        // copy fails part way, remove what it left so a partial file is never taken for a
        // recording; the original stays in InProgress.
        do {
            try fileManager.moveItem(at: inProgressURL, to: destination)
        } catch {
            if fileManager.fileExists(atPath: inProgressURL.path) {
                try? fileManager.removeItem(at: destination)
            }
            throw error
        }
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
        // A chosen folder that is gone as a whole (an unplugged drive) has not lost its
        // files: keep the history so pins and durations are there when it comes back.
        if usesCustomDirectory, (try? checkFolder(recordingsDirectory)) == nil { return [] }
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
