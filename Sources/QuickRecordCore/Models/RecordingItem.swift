import Foundation

/// A finished recording stored in the recordings folder.
/// The file name is stored, not an absolute path, so the folder can move.
public struct RecordingItem: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public var fileName: String
    public var createdAt: Date
    public var durationSeconds: Double
    public var sizeBytes: Int64
    public var pixelWidth: Int?
    public var pixelHeight: Int?
    public var isPinned: Bool
    public var lastCopiedAt: Date?
    /// Recovered at launch from an interrupted recording.
    public var isRecovered: Bool

    public init(
        id: UUID = UUID(),
        fileName: String,
        createdAt: Date,
        durationSeconds: Double,
        sizeBytes: Int64,
        pixelWidth: Int? = nil,
        pixelHeight: Int? = nil,
        isPinned: Bool = false,
        lastCopiedAt: Date? = nil,
        isRecovered: Bool = false
    ) {
        self.id = id
        self.fileName = fileName
        self.createdAt = createdAt
        self.durationSeconds = durationSeconds
        self.sizeBytes = sizeBytes
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.isPinned = isPinned
        self.lastCopiedAt = lastCopiedAt
        self.isRecovered = isRecovered
    }

    /// "0:42" or "1:02:03".
    public var durationText: String {
        let total = max(0, Int(durationSeconds.rounded()))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        if h > 0 { return "\(h):" + pad(m) + ":" + pad(s) }
        return "\(m):" + pad(s)
    }

    private func pad(_ n: Int) -> String { n < 10 ? "0\(n)" : "\(n)" }
}
