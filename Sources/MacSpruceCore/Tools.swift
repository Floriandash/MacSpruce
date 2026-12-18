import Foundation
import CryptoKit
import ImageIO
import CoreGraphics

// MARK: - Fichiers à analyser

/// Parcours de fichiers réguliers d'un dossier choisi par l'utilisateur (ni liens symboliques, ni paquets, ni dossiers système).
enum FileWalker {
    static func files(in root: URL, extensions: Set<String>? = nil, minSize: Int64 = 0,
                      includeHidden: Bool = false) async throws -> [(url: URL, size: Int64, modified: Date?)] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]
        var opts: FileManager.DirectoryEnumerationOptions = [.skipsPackageDescendants]
        if !includeHidden { opts.insert(.skipsHiddenFiles) }
        guard let en = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys, options: opts, errorHandler: { _, _ in true }) else { return [] }
        var out: [(URL, Int64, Date?)] = []
        var n = 0
        while let u = en.nextObject() as? URL {
            n += 1
            if n % 512 == 0 { try Task.checkCancellation(); await Task.yield() }
            // Jamais de plongée dans la Bibliothèque, les dépôts git ou les dépendances.
            let name = u.lastPathComponent
            if name == "Library" || name == ".git" || name == "node_modules" { en.skipDescendants(); continue }
            guard let v = try? u.resourceValues(forKeys: Set(keys)), v.isRegularFile == true, v.isSymbolicLink != true else { continue }
            let size = Int64(v.fileSize ?? 0)
            guard size >= minSize else { continue }
            if let extensions, !extensions.contains(u.pathExtension.lowercased()) { continue }
            out.append((u, size, v.contentModificationDate))
        }
        return out
    }
}

// MARK: - Doublons

public struct DuplicateFile: Identifiable, Hashable, Sendable {
    public var id: String { url.path }
    public let url: URL
    public let modified: Date?
}

public struct DuplicateGroup: Identifiable, Hashable, Sendable {
    public let id: String          // empreinte SHA-256
    public let size: Int64
    public let files: [DuplicateFile]   // le premier est celui conseillé à conserver (le plus ancien)
    public init(id: String, size: Int64, files: [DuplicateFile]) { self.id = id; self.size = size; self.files = files }
    public var wastedBytes: Int64 { size * Int64(files.count - 1) }
}

/// Fichiers strictement identiques (même contenu, vérifié par empreinte SHA-256 complète).
/// Étapes : taille identique → empreinte du début et de la fin → empreinte complète.
public enum DuplicateFinder {
    public static func find(in root: URL, minSize: Int64 = 1_024,
                            progress: (@Sendable (String) -> Void)? = nil) async throws -> [DuplicateGroup] {
        progress?("Lecture du dossier…")
        let files = try await FileWalker.files(in: root, minSize: max(1, minSize))
        var bySize: [Int64: [(url: URL, size: Int64, modified: Date?)]] = [:]
        for f in files { bySize[f.size, default: []].append(f) }
        let candidates = bySize.values.filter { $0.count > 1 }

        var groups: [DuplicateGroup] = []
        var done = 0
        for list in candidates {
            try Task.checkCancellation()
            done += 1
            if done % 20 == 0 { progress?("Comparaison : \(done) / \(candidates.count) séries de même taille") }
            // Même fichier physique (lien dur) : pas un doublon.
            var seenInodes = Set<UInt64>()
            let unique = list.filter { f in
                var st = stat()
                guard stat(f.url.path, &st) == 0 else { return false }
                return seenInodes.insert(UInt64(st.st_ino)).inserted
            }
            guard unique.count > 1 else { continue }
            var byEdges: [String: [(url: URL, size: Int64, modified: Date?)]] = [:]
            for f in unique { if let h = edgeHash(f.url, size: f.size) { byEdges[h, default: []].append(f) } }
            for same in byEdges.values where same.count > 1 {
                var byFull: [String: [(url: URL, size: Int64, modified: Date?)]] = [:]
                for f in same { if let h = fullHash(f.url) { byFull[h, default: []].append(f) } }
                for (h, g) in byFull where g.count > 1 {
                    let sorted = g.sorted { ($0.modified ?? .distantFuture) < ($1.modified ?? .distantFuture) }
                    groups.append(DuplicateGroup(id: h, size: g[0].size, files: sorted.map { DuplicateFile(url: $0.url, modified: $0.modified) }))
                }
            }
            await Task.yield()
        }
        return groups.sorted { $0.wastedBytes > $1.wastedBytes }
    }

    static func edgeHash(_ url: URL, size: Int64) -> String? {
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        let chunk = 64 * 1024
        var hasher = SHA256()
        guard let head = try? h.read(upToCount: chunk) else { return nil }
        hasher.update(data: head)
        if size > Int64(chunk) * 2 {
            try? h.seek(toOffset: UInt64(size) - UInt64(chunk))
            if let tail = try? h.read(upToCount: chunk) { hasher.update(data: tail) }
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func fullHash(_ url: URL) -> String? {
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        var hasher = SHA256()
        while true {
            let part: Data?
            do { part = try h.read(upToCount: 1 << 20) } catch { return nil }
            guard let data = part, !data.isEmpty else { break }   // nil ou vide = fin du fichier
            hasher.update(data: data)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - Images similaires

public struct SimilarImage: Identifiable, Hashable, Sendable {
    public var id: String { url.path }
    public let url: URL
    public let width: Int
    public let height: Int
    public let bytes: Int64
    public let modified: Date?
    public var pixels: Int { width * height }
}

public struct SimilarGroup: Identifiable, Hashable, Sendable {
    public var id: String { images[0].id }
    public let images: [SimilarImage]   // la première est la « meilleure » (définition puis poids)
    public init(images: [SimilarImage]) { self.images = images }
    public var reclaimableBytes: Int64 { images.dropFirst().reduce(0) { $0 + $1.bytes } }
}

/// Images visuellement proches (empreinte perceptuelle « dHash » 64 bits, distance de Hamming ≤ seuil, même proportions).
public enum SimilarImageFinder {
    static let extensions: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "tif", "tiff", "gif", "bmp", "webp"]
    public static let maxImages = 40_000

    static func signature(_ url: URL) -> (hash: UInt64, w: Int, h: Int)? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
        guard let w = props?[kCGImagePropertyPixelWidth] as? Int, let h = props?[kCGImagePropertyPixelHeight] as? Int, w > 0, h > 0 else { return nil }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                     kCGImageSourceThumbnailMaxPixelSize: 64,
                                     kCGImageSourceCreateThumbnailWithTransform: true]
        guard let th = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        var px = [UInt8](repeating: 0, count: 72)
        let ok: Bool = px.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: 9, height: 8, bitsPerComponent: 8, bytesPerRow: 9,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(th, in: CGRect(x: 0, y: 0, width: 9, height: 8))
            return true
        }
        guard ok else { return nil }
        var hash: UInt64 = 0
        for y in 0..<8 { for x in 0..<8 { hash <<= 1; if px[y * 9 + x] > px[y * 9 + x + 1] { hash |= 1 } } }
        // Orientation EXIF : proportions réelles après rotation
        let orient = props?[kCGImagePropertyOrientation] as? Int ?? 1
        return orient >= 5 ? (hash, h, w) : (hash, w, h)
    }

    public static func find(in root: URL, maxDistance: Int = 5,
                            progress: (@Sendable (String) -> Void)? = nil) async throws -> [SimilarGroup] {
        progress?("Lecture du dossier…")
        let files = try await FileWalker.files(in: root, extensions: extensions, minSize: 2_000)
        let list = Array(files.prefix(maxImages))
        var imgs: [(img: SimilarImage, hash: UInt64)] = []
        var i = 0
        let width = max(2, ProcessInfo.processInfo.activeProcessorCount - 1)
        try await withThrowingTaskGroup(of: (SimilarImage, UInt64)?.self) { group in
            func add() -> Bool {
                guard i < list.count else { return false }
                let f = list[i]; i += 1
                group.addTask {
                    guard let s = signature(f.url) else { return nil }
                    return (SimilarImage(url: f.url, width: s.w, height: s.h, bytes: f.size, modified: f.modified), s.hash)
                }
                return true
            }
            for _ in 0..<width { _ = add() }
            var n = 0
            while let r = try await group.next() {
                if let r { imgs.append((r.0, r.1)) }
                n += 1
                if n % 100 == 0 { progress?("Analyse des images : \(n) / \(list.count)") }
                try Task.checkCancellation()
                _ = add()
            }
        }
        progress?("Regroupement…")
        return cluster(imgs.map { ($0.img, $0.hash) }, maxDistance: maxDistance)
    }

    /// Regroupement (union-find) : deux images sont liées si leurs empreintes sont proches ET leurs proportions voisines.
    static func cluster(_ imgs: [(SimilarImage, UInt64)], maxDistance: Int) -> [SimilarGroup] {
        let n = imgs.count
        guard n > 1 else { return [] }
        var parent = Array(0..<n)
        func root(_ x: Int) -> Int { var x = x; while parent[x] != x { parent[x] = parent[parent[x]]; x = parent[x] }; return x }
        let ratios = imgs.map { Double($0.0.width) / Double(max($0.0.height, 1)) }
        for a in 0..<n {
            for b in (a + 1)..<n {
                if (imgs[a].1 ^ imgs[b].1).nonzeroBitCount <= maxDistance, abs(ratios[a] - ratios[b]) / max(ratios[a], 0.01) < 0.08 {
                    let ra = root(a), rb = root(b)
                    if ra != rb { parent[rb] = ra }
                }
            }
        }
        var buckets: [Int: [SimilarImage]] = [:]
        for k in 0..<n { buckets[root(k), default: []].append(imgs[k].0) }
        return buckets.values.filter { $0.count > 1 }
            .map { SimilarGroup(images: $0.sorted { ($0.pixels, $0.bytes) > ($1.pixels, $1.bytes) }) }
            .sorted { $0.reclaimableBytes > $1.reclaimableBytes }
    }
}

// MARK: - Confidentialité

public struct PrivacyItem: Identifiable, Hashable, Sendable {
    public var id: String { url.path }
    public let url: URL
    public let size: Int64
    public let app: String        // « Safari », « Google Chrome »…
    public let kind: String       // « Historique », « Cookies »…
    /// Application à quitter avant le nettoyage (les bases de données sont verrouillées).
    public let bundleID: String?
    public var isProbablyLocked: Bool { false }
}

/// Traces d'activité des navigateurs et listes de documents récents. Seuls des fichiers précis sont proposés.
/// Les favoris, mots de passe et extensions ne sont jamais concernés.
public enum PrivacyScanner {
    struct Browser { let name: String; let bundleID: String; let roots: [String]; let files: [(kind: String, name: String)] }

    static let browsers: [Browser] = [
        Browser(name: "Safari", bundleID: "com.apple.Safari", roots: ["Library/Safari"],
                files: [("Historique", "History.db"), ("Historique", "History.db-wal"), ("Historique", "History.db-shm"), ("Onglets fermés", "RecentlyClosedTabs.plist")]),
        Browser(name: "Safari", bundleID: "com.apple.Safari", roots: ["Library/Cookies"], files: [("Cookies", "Cookies.binarycookies")]),
        Browser(name: "Google Chrome", bundleID: "com.google.Chrome", roots: ["Library/Application Support/Google/Chrome"], files: chromium),
        Browser(name: "Brave", bundleID: "com.brave.Browser", roots: ["Library/Application Support/BraveSoftware/Brave-Browser"], files: chromium),
        Browser(name: "Microsoft Edge", bundleID: "com.microsoft.edgemac", roots: ["Library/Application Support/Microsoft Edge"], files: chromium),
        // Firefox : l'historique est dans places.sqlite avec les favoris, donc volontairement non proposé.
        Browser(name: "Firefox", bundleID: "org.mozilla.firefox", roots: ["Library/Application Support/Firefox/Profiles"],
                files: [("Cookies", "cookies.sqlite"), ("Formulaires", "formhistory.sqlite")])
    ]
    static let chromium: [(kind: String, name: String)] = [
        ("Historique", "History"), ("Historique", "History-journal"), ("Cookies", "Cookies"), ("Cookies", "Cookies-journal"),
        ("Pages visitées", "Visited Links"), ("Sites les plus visités", "Top Sites")
    ]
    /// Noms de fichiers que la règle de sécurité `.privacy` accepte.
    static var allowedNames: Set<String> {
        Set(browsers.flatMap { $0.files.map(\.name) })
    }
    static let allowedRoots: [String] = Array(Set(browsers.flatMap(\.roots))) + ["Library/Application Support/com.apple.sharedfilelist"]

    public static func scan(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [PrivacyItem] {
        var out: [PrivacyItem] = []
        for b in browsers {
            for r in b.roots {
                let root = home.appendingPathComponent(r)
                guard let en = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsPackageDescendants]) else { continue }
                while let u = en.nextObject() as? URL {
                    if en.level > 3 { en.skipDescendants(); continue }
                    guard let f = b.files.first(where: { $0.name == u.lastPathComponent }),
                          (try? u.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
                    let size = (try? FileSizer.allocatedSize(of: u)) ?? 0
                    guard size > 0 else { continue }
                    out.append(PrivacyItem(url: u, size: size, app: b.name, kind: f.kind, bundleID: b.bundleID))
                }
            }
        }
        let recent = home.appendingPathComponent("Library/Application Support/com.apple.sharedfilelist")
        if let en = FileManager.default.enumerator(at: recent, includingPropertiesForKeys: [.isRegularFileKey]) {
            while let u = en.nextObject() as? URL {
                guard ["sfl2", "sfl3"].contains(u.pathExtension), u.lastPathComponent.contains("Recent") || u.deletingLastPathComponent().lastPathComponent.contains("Recent") else { continue }
                let size = (try? FileSizer.allocatedSize(of: u)) ?? 0
                out.append(PrivacyItem(url: u, size: size, app: "macOS", kind: u.lastPathComponent.contains("Application") ? "Applications récentes" : "Documents récents", bundleID: nil))
            }
        }
        return out.sorted { ($0.app, $0.kind, $0.url.path) < ($1.app, $1.kind, $1.url.path) }
    }
}

// MARK: - Pièces jointes Mail

public enum MailAttachmentScanner {
    public static func roots(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [URL] {
        var r = [home.appendingPathComponent("Library/Containers/com.apple.mail/Data/Library/Mail Downloads")]
        let mail = home.appendingPathComponent("Library/Mail")
        for v in (try? FileManager.default.contentsOfDirectory(at: mail, includingPropertiesForKeys: nil)) ?? [] where v.lastPathComponent.hasPrefix("V") {
            r.append(v)
        }
        return r
    }

    /// Pièces jointes enregistrées localement par Mail, des plus grosses aux plus petites.
    public static func scan(home: URL = FileManager.default.homeDirectoryForCurrentUser, minimumBytes: Int64 = 1) async -> [CleanableItem] {
        var out: [CleanableItem] = []
        for root in roots(home: home) {
            let isDownloads = root.lastPathComponent == "Mail Downloads"
            guard let en = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey], options: []) else { continue }
            var n = 0
            while let u = en.nextObject() as? URL {
                n += 1
                if n % 512 == 0 { await Task.yield() }
                guard (try? u.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
                if !isDownloads && !u.pathComponents.contains("Attachments") { continue }
                let size = (try? FileSizer.allocatedSize(of: u)) ?? 0
                guard size >= minimumBytes else { continue }
                let date = try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
                out.append(CleanableItem(url: u, size: size, category: .largeFiles,
                                         reason: isDownloads ? "Pièce jointe ouverte depuis Mail" : "Pièce jointe enregistrée par Mail",
                                         lastModified: date, isRecommended: false, context: .mailAttachments))
            }
        }
        return out.sorted { $0.size > $1.size }
    }
}

// MARK: - Instantanés Time Machine

public enum TimeMachineSnapshots {
    /// Date d'instantané au format macOS : 2026-12-17-120000
    public static func isValid(_ date: String) -> Bool {
        date.range(of: #"^\d{4}-\d{2}-\d{2}-\d{6}$"#, options: .regularExpression) != nil
    }

    public static func parse(_ output: String) -> [String] {
        output.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter(isValid).sorted(by: >)
    }

    public static func list(executor: CommandExecutor = SystemCommand.live) async -> Result<[String], Error> {
        let r = await executor(["/usr/bin/tmutil", "listlocalsnapshotdates", "/"], false)
        if r.status != 0 { return .failure(NSError(domain: "tmutil", code: Int(r.status), userInfo: [NSLocalizedDescriptionKey: r.output.trimmingCharacters(in: .whitespacesAndNewlines)])) }
        return .success(parse(r.output))
    }

    /// Suppression d'un instantané local (droits administrateur requis par macOS).
    public static func delete(_ date: String, executor: CommandExecutor = SystemCommand.live) async -> CommandResult {
        guard isValid(date) else { return CommandResult(status: -1, output: "Date d'instantané invalide.") }
        return await executor(["/usr/bin/tmutil", "deletelocalsnapshots", date], true)
    }
}

public extension TimeMachineSnapshots {
    /// Supprime plusieurs instantanés en UNE seule demande de mot de passe. Toutes les dates sont validées strictement avant d'être placées dans la commande.
    static func deleteMany(_ dates: [String], executor: CommandExecutor = SystemCommand.live) async -> CommandResult {
        guard !dates.isEmpty, dates.allSatisfy(isValid) else { return CommandResult(status: -1, output: "Date d'instantané invalide.") }
        let script = dates.map { "/usr/bin/tmutil deletelocalsnapshots \($0)" }.joined(separator: " && ")
        return await executor(["/bin/sh", "-c", script], true)
    }
}
