import Foundation

public struct CloudMeta: Sendable {
    public let isUbiquitous: Bool
    public let downloaded: Bool
    public let uploaded: Bool
    public init(isUbiquitous: Bool, downloaded: Bool, uploaded: Bool) {
        self.isUbiquitous = isUbiquitous; self.downloaded = downloaded; self.uploaded = uploaded
    }

    public static let real: @Sendable (URL) -> CloudMeta? = { url in
        let keys: Set<URLResourceKey> = [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey, .ubiquitousItemIsUploadedKey]
        guard let v = try? url.resourceValues(forKeys: keys) else { return nil }
        return CloudMeta(isUbiquitous: v.isUbiquitousItem == true,
                         downloaded: v.ubiquitousItemDownloadingStatus == .current,
                         uploaded: v.ubiquitousItemIsUploaded == true)
    }
}

public struct CloudFile: Identifiable, Hashable, Sendable {
    public var id: String { url.path }
    public let url: URL
    public let size: Int64
    public let lastModified: Date?
    public var name: String { url.lastPathComponent }
}

public struct CloudProvider: Identifiable, Hashable, Sendable {
    public var id: String { url.path }
    public let name: String
    public let url: URL
    public let localBytes: Int64
    /// Seul iCloud Drive permet de retirer les copies locales depuis MacSpruce.
    public let canEvict: Bool
}

public enum CloudError: LocalizedError {
    case accessDenied
    public var errorDescription: String? { "Accès impossible à iCloud Drive : autorisez l'accès complet au disque pour MacSpruce." }
}

public enum CloudScanner {
    public static func iCloudRoot(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs")
    }

    /// Autres fournisseurs (Dropbox, Google Drive, OneDrive…) installés dans ~/Library/CloudStorage.
    public static func otherProviderFolders(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [URL] {
        let dir = home.appendingPathComponent("Library/CloudStorage")
        return ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
            .filter { !$0.lastPathComponent.hasPrefix(".") }
    }

    public static func providers(home: URL = FileManager.default.homeDirectoryForCurrentUser) async throws -> [CloudProvider] {
        var out: [CloudProvider] = []
        let icloud = iCloudRoot(home: home)
        if FileManager.default.fileExists(atPath: icloud.path) {
            out.append(CloudProvider(name: "iCloud Drive", url: icloud, localBytes: (try? FileSizer.allocatedSize(of: icloud)) ?? 0, canEvict: true))
        }
        for u in otherProviderFolders(home: home) {
            let name = u.lastPathComponent.replacingOccurrences(of: "-", with: " · ")
            out.append(CloudProvider(name: name, url: u, localBytes: (try? FileSizer.allocatedSize(of: u)) ?? 0, canEvict: false))
        }
        return out
    }

    /// Fichiers iCloud Drive présents sur ce Mac ET déjà envoyés vers iCloud (donc récupérables), du plus gros au plus petit.
    public static func downloadedICloudFiles(home: URL = FileManager.default.homeDirectoryForCurrentUser, minimumBytes: Int64 = 1_000_000,
                                             meta: @Sendable (URL) -> CloudMeta? = CloudMeta.real) async throws -> [CloudFile] {
        let root = iCloudRoot(home: home)
        let keys: [URLResourceKey] = [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .contentModificationDateKey]
        guard let en = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys, options: [.skipsPackageDescendants], errorHandler: { _, _ in true }) else {
            throw CloudError.accessDenied
        }
        var out: [CloudFile] = []
        var n = 0
        while let u = en.nextObject() as? URL {
            n += 1
            if n % 256 == 0 { try Task.checkCancellation(); await Task.yield() }
            guard let v = try? u.resourceValues(forKeys: Set(keys)), v.isRegularFile == true else { continue }
            let size = Int64(v.totalFileAllocatedSize ?? v.fileAllocatedSize ?? 0)
            guard size >= minimumBytes, let m = meta(u), m.isUbiquitous, m.downloaded, m.uploaded else { continue }
            out.append(CloudFile(url: u, size: size, lastModified: v.contentModificationDate))
        }
        if out.isEmpty && !FileManager.default.isReadableFile(atPath: root.path) { throw CloudError.accessDenied }
        return out.sorted { $0.size > $1.size }
    }
}

public struct CloudEvictResult: Sendable {
    public var evicted: [CloudFile] = []
    public var failures: [(path: String, reason: String)] = []
    public var bytes: Int64 { evicted.reduce(0) { $0 + $1.size } }
}

/// Retire la copie locale d'un fichier iCloud (il reste dans iCloud et se retélécharge à l'ouverture).
public struct CloudEvictor: Sendable {
    let root: String
    let meta: @Sendable (URL) -> CloudMeta?
    let evict: @Sendable (URL) throws -> Void

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                meta: @escaping @Sendable (URL) -> CloudMeta? = CloudMeta.real,
                evict: @escaping @Sendable (URL) throws -> Void = { try FileManager.default.evictUbiquitousItem(at: $0) }) {
        self.root = CloudScanner.iCloudRoot(home: home).resolvingSymlinksInPath().path
        self.meta = meta
        self.evict = evict
    }

    public func evict(_ files: [CloudFile]) -> CloudEvictResult {
        var r = CloudEvictResult()
        for f in files {
            let path = f.url.resolvingSymlinksInPath().path
            guard path.hasPrefix(root + "/") else { r.failures.append((f.url.path, "Hors d'iCloud Drive.")); continue }
            // Revérification au moment de l'opération : jamais de retrait d'un fichier non encore envoyé vers iCloud.
            guard let m = meta(f.url), m.isUbiquitous, m.uploaded else { r.failures.append((f.url.path, "Pas encore synchronisé avec iCloud : conservé.")); continue }
            do { try evict(f.url); r.evicted.append(f) } catch { r.failures.append((f.url.path, error.localizedDescription)) }
        }
        return r
    }
}

/// Espace restant sur le compte iCloud, lu via l'outil système `brctl quota` (lecture seule).
/// macOS n'indique pas la taille de l'offre ni l'espace utilisé : on n'affiche que ce qui est réellement connu.
public enum ICloudQuota {
    public static func parse(_ output: String) -> Int64? {
        let words = output.split(whereSeparator: { $0.isWhitespace })
        guard words.count >= 2, words[1] == "bytes", let n = Int64(words[0]) else { return nil }
        return n
    }

    public static func remaining() async -> Int64? {
        await Task.detached { () -> Int64? in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/brctl")
            p.arguments = ["quota"]
            let pipe = Pipe()
            p.standardOutput = pipe; p.standardError = Pipe()
            guard (try? p.run()) != nil else { return nil }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            return parse(String(decoding: data, as: UTF8.self))
        }.value
    }
}

/// Inventaire COMPLET d'iCloud Drive : tout ce que macOS sait localement, y compris les fichiers uniquement dans iCloud
/// (leur taille réelle est connue du système même quand le contenu n'est pas téléchargé). Lecture seule.
public struct ICloudEntry: Identifiable, Hashable, Sendable {
    public var id: String { url.path }
    public let url: URL
    public let size: Int64          // taille réelle du fichier
    public let onMac: Bool          // contenu présent sur ce Mac
    public let modified: Date?
    public var name: String { url.lastPathComponent }
}

public struct ICloudInventory: Sendable {
    public var totalBytes: Int64 = 0
    public var onMacBytes: Int64 = 0
    public var fileCount = 0
    public var largest: [ICloudEntry] = []
    public init() {}
    public var cloudOnlyBytes: Int64 { max(0, totalBytes - onMacBytes) }
}

public extension CloudScanner {
    static func inventory(home: URL = FileManager.default.homeDirectoryForCurrentUser, top: Int = 200,
                          meta: @Sendable (URL) -> CloudMeta? = CloudMeta.real) async throws -> ICloudInventory {
        let root = iCloudRoot(home: home)
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .totalFileAllocatedSizeKey, .contentModificationDateKey]
        guard let en = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys, options: [.skipsPackageDescendants], errorHandler: { _, _ in true }) else {
            throw CloudError.accessDenied
        }
        var inv = ICloudInventory()
        var all: [ICloudEntry] = []
        var n = 0
        while let u = en.nextObject() as? URL {
            n += 1
            if n % 256 == 0 { try Task.checkCancellation(); await Task.yield() }
            guard let v = try? u.resourceValues(forKeys: Set(keys)), v.isRegularFile == true else { continue }
            let logical = Int64(v.fileSize ?? 0)
            let local = Int64(v.totalFileAllocatedSize ?? 0)
            let downloaded = meta(u)?.downloaded ?? (local > 0)
            inv.fileCount += 1
            inv.totalBytes += logical
            if downloaded { inv.onMacBytes += logical }
            if logical >= 1_000_000 { all.append(ICloudEntry(url: u, size: logical, onMac: downloaded, modified: v.contentModificationDate)) }
        }
        if inv.fileCount == 0 && !FileManager.default.isReadableFile(atPath: root.path) { throw CloudError.accessDenied }
        inv.largest = Array(all.sorted { $0.size > $1.size }.prefix(top))
        return inv
    }
}
