import Foundation

/// File names like `CokacRecorder_2026-12-15_10-38-21_A1B2.mp4` (PRD 5.4).
public enum RecordingFileNamer {
    public static let prefix = "CokacRecorder_"
    public static let fileExtension = "mp4"

    public static func baseName(date: Date, timeZone: TimeZone = .current, uniqueID: UUID = UUID()) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        func p(_ n: Int?, _ width: Int = 2) -> String {
            let s = String(n ?? 0)
            return String(repeating: "0", count: max(0, width - s.count)) + s
        }
        let suffix = String(uniqueID.uuidString.replacingOccurrences(of: "-", with: "").prefix(4)).uppercased()
        return "\(prefix)\(p(c.year, 4))-\(p(c.month))-\(p(c.day))_\(p(c.hour))-\(p(c.minute))-\(p(c.second))_\(suffix)"
    }

    public static func fileName(date: Date, timeZone: TimeZone = .current, uniqueID: UUID = UUID()) -> String {
        baseName(date: date, timeZone: timeZone, uniqueID: uniqueID) + "." + fileExtension
    }
}
