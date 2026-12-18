import Foundation

public struct DetectionRecord: Codable, Identifiable, Hashable, Sendable {
    public enum Status: String, Codable, Sendable { case detected, quarantined, restored }
    public let id: UUID
    public let date: Date
    public let path: String
    public let signature: String
    public var status: Status
    public var quarantinedPath: String?
    public var permissions: Int?

    public init(path: String, signature: String, date: Date = Date()) {
        id = UUID()
        self.date = date
        self.path = path
        self.signature = signature
        status = .detected
    }
}

/// Historique local des détections.
public actor DetectionStore {
    public nonisolated let fileURL: URL
    private var records: [DetectionRecord] = []

    public init(fileURL: URL = ClamAVPaths.supportDirectory.appendingPathComponent("detections.json")) {
        self.fileURL = fileURL
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: fileURL), let r = try? d.decode([DetectionRecord].self, from: data) { records = r }
    }

    public func all() -> [DetectionRecord] { records.sorted { $0.date > $1.date } }

    public func upsert(_ new: [DetectionRecord]) throws {
        for r in new {
            if let i = records.firstIndex(where: { $0.id == r.id }) { records[i] = r } else { records.append(r) }
        }
        let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try e.encode(records).write(to: fileURL, options: .atomic)
    }
}

public enum QuarantineError: Error, LocalizedError, Equatable, Sendable {
    case protectedLocation(String), notRegularFile(String), missing(String), exists(String)

    public var errorDescription: String? {
        switch self {
        case .protectedLocation(let p): return "Emplacement protégé (traitez-le depuis le Finder) : \(p)"
        case .notRegularFile(let p): return "Seuls les fichiers ordinaires peuvent être mis en quarantaine : \(p)"
        case .missing(let p): return "Le fichier n'existe plus : \(p)"
        case .exists(let p): return "Un fichier existe déjà à l'emplacement d'origine : \(p)"
        }
    }
}

/// Quarantaine = déplacement (jamais de suppression) vers un dossier privé, sans droit d'exécution ; restaurable.
public struct QuarantineService: Sendable {
    public let policy: SafetyPolicy
    public let directory: URL

    public init(policy: SafetyPolicy, directory: URL = ClamAVPaths.quarantineDirectory) {
        self.policy = policy
        self.directory = directory
    }

    public func quarantine(_ record: DetectionRecord) throws -> DetectionRecord {
        let fm = FileManager.default
        var st = stat()
        guard lstat(record.path, &st) == 0 else { throw QuarantineError.missing(record.path) }
        guard (st.st_mode & S_IFMT) == S_IFREG else { throw QuarantineError.notRegularFile(record.path) }
        if policy.isProtected(record.path) { throw QuarantineError.protectedLocation(record.path) }

        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let dest = directory.appendingPathComponent(record.id.uuidString)
        let perms = (try? fm.attributesOfItem(atPath: record.path)[.posixPermissions] as? Int) ?? 0o644
        try fm.moveItem(atPath: record.path, toPath: dest.path)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: dest.path)

        var r = record
        r.status = .quarantined
        r.quarantinedPath = dest.path
        r.permissions = perms
        return r
    }

    public func restore(_ record: DetectionRecord) throws -> DetectionRecord {
        let fm = FileManager.default
        guard let q = record.quarantinedPath, fm.fileExists(atPath: q) else { throw QuarantineError.missing(record.quarantinedPath ?? record.path) }
        guard !fm.fileExists(atPath: record.path) else { throw QuarantineError.exists(record.path) }
        try fm.createDirectory(atPath: (record.path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try fm.moveItem(atPath: q, toPath: record.path)
        if let p = record.permissions { try? fm.setAttributes([.posixPermissions: p], ofItemAtPath: record.path) }
        var r = record
        r.status = .restored
        r.quarantinedPath = nil
        return r
    }
}
