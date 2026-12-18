import Foundation

public struct ActivityEntry: Codable, Identifiable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable { case scan, clean, restore }
    public let id: UUID
    public let date: Date
    public let kind: Kind
    public let module: String
    public let summary: String
    public let bytes: Int64
    public let records: [TrashRecord]

    public init(kind: Kind, module: String, summary: String, bytes: Int64, records: [TrashRecord] = [], date: Date = Date()) {
        self.id = UUID()
        self.date = date
        self.kind = kind
        self.module = module
        self.summary = summary
        self.bytes = bytes
        self.records = records
    }
}

/// Journal local des opérations (JSON dans Application Support). Rien n'est envoyé hors du Mac.
public actor ActivityStore {
    public nonisolated let fileURL: URL
    private var entries: [ActivityEntry] = []

    public init(fileURL: URL = ActivityStore.defaultURL) {
        self.fileURL = fileURL
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? Self.decoder.decode([ActivityEntry].self, from: data) {
            entries = decoded
        }
    }

    public static var defaultURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("MacSpruce/activity.json")
    }

    public func all() -> [ActivityEntry] { entries.sorted { $0.date > $1.date } }

    public func append(_ entry: ActivityEntry) throws {
        entries.append(entry)
        if entries.count > 2000 { entries.removeFirst(entries.count - 2000) }
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Self.encoder.encode(entries).write(to: fileURL, options: .atomic)
    }

    public func totalCleanedBytes() -> Int64 {
        let cleaned = entries.filter { $0.kind == .clean }.reduce(Int64(0)) { $0 + $1.bytes }
        let restored = entries.filter { $0.kind == .restore }.reduce(Int64(0)) { $0 + $1.bytes }
        return max(0, cleaned - restored)
    }

    static let encoder: JSONEncoder = { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; return e }()
    static let decoder: JSONDecoder = { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }()
}
