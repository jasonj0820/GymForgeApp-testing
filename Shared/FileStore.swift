import Foundation

public final class FileStore {
    public static let shared = FileStore()
    private init() {}

    public func loadSnapshot(from url: URL) throws -> AppSnapshot {
        let data = try Data(contentsOf: url)
        return try JSONDecoder.gymForge.decode(AppSnapshot.self, from: data)
    }

    public func save(_ snapshot: AppSnapshot, to url: URL) throws {
        let data = try JSONEncoder.gymForge.encode(snapshot)
        try data.write(to: url, options: [.atomic])
    }
}

/// MK28.2: most of Settings lives in UserDefaults, outside the data file, so no backup had it. "Export everything" takes these.
public enum BackupSettings {
    /// This install's, or this moment's, rather than yours: where its backups go, what's running, widget feeds, logs.
    static let installOnly = ["autobackup.", "safetycopy.", "fullbackup.", "gymforge.fullbackup.", "gymforge.lastBackup",
                              "gymforge.sleepStartedAt", "applog.", "usage.", "whatsnew.", "mt.", "healthbridge.", "dayfold.",
                              "liveCardio", "phoneCardio", "cluck.snapshot", "routine.widget.", "sharedGroup.", "com.apple."]

    /// iOS's own keys start with a capital or an underscore.
    public static func keep(_ key: String) -> Bool {
        key.first?.isLowercase == true && !installOnly.contains { key.hasPrefix($0) }
    }

    /// Notification times and quote topics are shared with the widgets.
    public static func isShared(_ key: String) -> Bool { key.hasPrefix("time.") || key.hasPrefix("quotes.") }
}

public extension JSONEncoder {
    static var gymForge: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }
}

public extension JSONDecoder {
    static var gymForge: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
