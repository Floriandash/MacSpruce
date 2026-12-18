import Foundation

/// Mémoire des fichiers déjà analysés sans menace : un fichier inchangé (taille + date) avec les mêmes signatures n'est pas ré-analysé.
public struct ScanCache: Codable, Sendable {
    var stamp: String
    var entries: [String: String]
    static let maxEntries = 500_000

    public static func load(from url: URL, stamp: String) -> ScanCache {
        if let d = try? Data(contentsOf: url), let c = try? JSONDecoder().decode(ScanCache.self, from: d), c.stamp == stamp { return c }
        return ScanCache(stamp: stamp, entries: [:])
    }

    public func save(to url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(self) { try? d.write(to: url, options: .atomic) }
    }

    static func signature(size: Int, mtime: Date) -> String { "\(size)-\(Int(mtime.timeIntervalSince1970))" }

    func isUnchanged(_ path: String, size: Int, mtime: Date) -> Bool { entries[path] == Self.signature(size: size, mtime: mtime) }

    mutating func record(_ path: String) {
        guard entries.count < Self.maxEntries,
              let v = try? URL(fileURLWithPath: path).resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
              let size = v.fileSize, let m = v.contentModificationDate else { return }
        entries[path] = Self.signature(size: size, mtime: m)
    }
}

enum ScanCandidates {
    struct Result { var toScan: [(path: String, size: Int)] = []; var unchanged = 0 }

    /// Types de fichiers pouvant porter une menace même sans bit d'exécution.
    static let riskyExtensions: Set<String> = [
        "app", "exe", "dll", "msi", "bat", "cmd", "ps1", "vbs", "scr", "com", "jar", "class", "apk", "swf",
        "sh", "bash", "zsh", "command", "tool", "scpt", "scptd", "applescript", "workflow", "action", "py", "pl", "rb", "js", "jse", "php",
        "dylib", "so", "bundle", "kext", "plugin", "framework", "xpc", "pkg", "mpkg", "dmg", "iso", "img",
        "zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "xz", "cab", "lzh",
        "pdf", "rtf", "doc", "docm", "dot", "dotm", "xls", "xlsm", "xlm", "ppt", "pptm", "xla", "xlam", "ppam", "html", "htm", "hta", "lnk", "eml", "emlx", "webloc", "terminal", "plist",
    ]

    static func regexes(_ patterns: [String]) -> [NSRegularExpression] { patterns.compactMap { try? NSRegularExpression(pattern: $0) } }
    static func matches(_ res: [NSRegularExpression], _ s: String) -> Bool {
        let r = NSRange(s.startIndex..., in: s)
        return res.contains { $0.firstMatch(in: s, range: r) != nil }
    }

    /// Énumère les fichiers à analyser en appliquant les mêmes exclusions que clamscan, et écarte ceux déjà connus comme sains.
    static func collect(paths: [URL], options: ScanOptions, extraExcludedDirs: [URL], cache: ScanCache) async throws -> Result {
        let dirRe = regexes(options.excludeDirRegexes + extraExcludedDirs.map { NSRegularExpression.escapedPattern(for: $0.path) })
        let fileRe = regexes(options.excludeFileRegexes)
        let maxBytes = options.maxFileSizeMB * 1_048_576
        let keys: [URLResourceKey] = [.isExecutableKey, .isDirectoryKey, .isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        var out = Result()
        var visited = 0

        func consider(_ url: URL, _ v: URLResourceValues) {
            guard v.isRegularFile == true, let size = v.fileSize, size <= maxBytes, !url.path.contains("\n") else { return }
            if matches(fileRe, url.path) { return }
            if options.riskyOnly, v.isExecutable != true, !Self.riskyExtensions.contains(url.pathExtension.lowercased()) { return }
            if let m = v.contentModificationDate, cache.isUnchanged(url.path, size: size, mtime: m) { out.unchanged += 1 } else { out.toScan.append((url.path, size)) }
        }

        for root in paths {
            guard let rv = try? root.resourceValues(forKeys: Set(keys)), rv.isSymbolicLink != true else { continue }
            if rv.isDirectory != true { consider(root, rv); continue }
            guard let en = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys, options: [], errorHandler: { _, _ in true }) else { continue }
            while let url = en.nextObject() as? URL {
                visited += 1
                if visited % 2000 == 0 { try Task.checkCancellation(); await Task.yield() }
                guard let v = try? url.resourceValues(forKeys: Set(keys)), v.isSymbolicLink != true else {
                    continue
                }
                if v.isDirectory == true {
                    if matches(dirRe, url.path) { en.skipDescendants() }
                } else { consider(url, v) }
            }
        }
        return out
    }
}
