import Foundation

/// PRD 5.4 default: delete recordings older than 7 days, then the oldest
/// until the total is under 5 GB. Pinned and protected recordings are never deleted.
public struct RetentionPolicy: Equatable, Sendable {
    public var maxAge: TimeInterval
    public var maxTotalBytes: Int64

    public init(maxAge: TimeInterval, maxTotalBytes: Int64) {
        self.maxAge = maxAge
        self.maxTotalBytes = maxTotalBytes
    }

    public struct Plan: Equatable, Sendable {
        /// Oldest first.
        public var deletions: [UUID]
        public var remainingBytes: Int64
        /// False when protected or pinned items alone already reach the limit.
        public var isWithinLimit: Bool
    }

    public func plan(items: [RecordingItem], protectedIDs: Set<UUID>, now: Date) -> Plan {
        let oldestFirst = items.sorted { $0.createdAt < $1.createdAt }
        var deletions: [UUID] = []
        var deleted = Set<UUID>()
        var total = items.reduce(Int64(0)) { $0 + max(0, $1.sizeBytes) }

        func canDelete(_ item: RecordingItem) -> Bool {
            !item.isPinned && !protectedIDs.contains(item.id) && !deleted.contains(item.id)
        }
        func delete(_ item: RecordingItem) {
            deletions.append(item.id)
            deleted.insert(item.id)
            total -= max(0, item.sizeBytes)
        }

        for item in oldestFirst where canDelete(item) && now.timeIntervalSince(item.createdAt) > maxAge {
            delete(item)
        }
        for item in oldestFirst where total >= maxTotalBytes && canDelete(item) {
            delete(item)
        }
        return Plan(deletions: deletions, remainingBytes: total, isWithinLimit: total < maxTotalBytes)
    }
}

/// What the system clipboard holds, as far as CokacRecorder can tell.
public struct ClipboardSnapshot: Equatable, Sendable {
    public var changeCount: Int
    public var fileURLs: [URL]

    public init(changeCount: Int, fileURLs: [URL]) {
        self.changeCount = changeCount
        self.fileURLs = fileURLs
    }
}

/// Which recordings automatic cleanup must keep because of the clipboard (PRD 5.4):
/// - a recording whose file is on the clipboard now;
/// - when the clipboard cannot be read, the most recently copied recording;
/// - any recording copied within `grace`, because an app the user pasted into
///   may read the file later, after the clipboard has moved on.
public enum ClipboardProtection {
    public static let defaultGrace: TimeInterval = 60 * 60

    public static func protectedIDs(
        items: [RecordingItem],
        directory: URL,
        clipboard: ClipboardSnapshot?,
        now: Date,
        grace: TimeInterval = defaultGrace
    ) -> Set<UUID> {
        var result = Set<UUID>()
        if let clipboard {
            let onClipboard = Set(clipboard.fileURLs.map { normalizedPath($0) })
            for item in items where onClipboard.contains(normalizedPath(directory.appendingPathComponent(item.fileName))) {
                result.insert(item.id)
            }
        } else if let last = items.filter({ $0.lastCopiedAt != nil }).max(by: { $0.lastCopiedAt! < $1.lastCopiedAt! }) {
            result.insert(last.id)
        }
        for item in items {
            if let copied = item.lastCopiedAt, now.timeIntervalSince(copied) < grace {
                result.insert(item.id)
            }
        }
        return result
    }

    static func normalizedPath(_ url: URL) -> String {
        url.standardizedFileURL.resolvingSymlinksInPath().path
    }
}
