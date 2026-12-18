import Foundation

/// Détection et allègement des binaires universels (arm64 + x86_64).
/// L'allègement travaille sur une copie, re-signe en ad hoc, vérifie, puis place l'original dans la Corbeille.
public struct UniversalApp: Identifiable, Hashable, Sendable {
    public var id: String { url.path }
    public let url: URL
    public let name: String
    /// Octets économisés en retirant les tranches x86_64.
    public let savings: Int64
    public let fatFiles: [URL]
    /// Raison pour laquelle l'app ne peut pas être allégée (nil = possible).
    public let blocker: String?
}

public enum UniversalBinary {
    static let magics: Set<UInt32> = [0xCAFEBABE, 0xCAFEBABF]
    static let cpuX86_64: UInt32 = 0x01000007
    static let cpuARM64: UInt32 = 0x0100000C

    public struct Slice: Equatable { public let cpu: UInt32; public let size: Int64 }

    /// Lit l'en-tête « fat » (big-endian). Retourne nil si ce n'est pas un binaire universel.
    public static func slices(of url: URL) -> [Slice]? {
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        guard let head = try? h.read(upToCount: 8), head.count == 8 else { return nil }
        func be32(_ d: Data, _ o: Int) -> UInt32 {
            d.withUnsafeBytes { UInt32(bigEndian: $0.loadUnaligned(fromByteOffset: o, as: UInt32.self)) }
        }
        func be64(_ d: Data, _ o: Int) -> UInt64 {
            d.withUnsafeBytes { UInt64(bigEndian: $0.loadUnaligned(fromByteOffset: o, as: UInt64.self)) }
        }
        let magic = be32(head, 0)
        guard magics.contains(magic) else { return nil }
        let is64 = magic == 0xCAFEBABF
        let n = Int(be32(head, 4))
        guard n >= 1, n <= 8 else { return nil }   // (Java .class a le même magic avec un petit nombre : filtré par le contrôle ci-dessous)
        let entry = is64 ? 32 : 20
        guard let body = try? h.read(upToCount: n * entry), body.count == n * entry else { return nil }
        var out: [Slice] = []
        for i in 0..<n {
            let o = i * entry
            let cpu = be32(body, o)
            let size = is64 ? Int64(be64(body, o + 16)) : Int64(be32(body, o + 12))
            guard cpu == cpuX86_64 || cpu == cpuARM64 || (cpu & 0xFF) != 0 else { return nil }
            out.append(Slice(cpu: cpu, size: size))
        }
        return out
    }

    /// Un binaire est « allégeable » s'il contient arm64 ET x86_64.
    public static func removableBytes(of url: URL) -> Int64 {
        guard let s = slices(of: url), s.contains(where: { $0.cpu == cpuARM64 }) else { return 0 }
        return s.filter { $0.cpu == cpuX86_64 }.reduce(0) { $0 + $1.size }
    }

    public static func analyze(app: URL, running: Set<String> = []) -> UniversalApp? {
        let fm = FileManager.default
        guard let e = fm.enumerator(at: app, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey], options: []) else { return nil }
        var fat: [URL] = []
        var total: Int64 = 0
        for case let u as URL in e {
            let v = try? u.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard v?.isRegularFile == true, v?.isSymbolicLink != true, (v?.fileSize ?? 0) > 4096 else { continue }
            let b = removableBytes(of: u)
            if b > 0 { fat.append(u); total += b }
        }
        guard total > 0 else { return nil }
        return UniversalApp(url: app, name: app.deletingPathExtension().lastPathComponent, savings: total, fatFiles: fat,
                            blocker: blocker(for: app, running: running))
    }

    public static func blocker(for app: URL, running: Set<String> = []) -> String? {
        let fm = FileManager.default
        if fm.fileExists(atPath: app.appendingPathComponent("Contents/_MASReceipt").path) { return "Application du Mac App Store (la re-signature la casserait)." }
        if fm.fileExists(atPath: app.appendingPathComponent("Contents/embedded.provisionprofile").path) { return "Profil de provisionnement embarqué (services Apple liés à la signature d'origine)." }
        if !fm.isWritableFile(atPath: app.deletingLastPathComponent().path) { return "Dossier non modifiable sans droits administrateur." }
        if let id = Bundle(url: app)?.bundleIdentifier {
            if id.hasPrefix("com.apple.") { return "Application Apple." }
            if running.contains(id) { return "Application en cours d'exécution : quittez-la d'abord." }
        }
        return nil
    }

    /// Analyse les apps tierces de /Applications et ~/Applications.
    public static func scan(running: Set<String> = [], progress: ((String) -> Void)? = nil) -> [UniversalApp] {
        let fm = FileManager.default
        let roots = [URL(fileURLWithPath: "/Applications"), fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications")]
        var out: [UniversalApp] = []
        for r in roots {
            guard let items = try? fm.contentsOfDirectory(at: r, includingPropertiesForKeys: nil) else { continue }
            for a in items where a.pathExtension == "app" {
                if Bundle(url: a)?.bundleIdentifier?.hasPrefix("com.apple.") == true { continue }
                progress?(a.deletingPathExtension().lastPathComponent)
                if let u = analyze(app: a, running: running) { out.append(u) }
            }
        }
        return out.sorted { $0.savings > $1.savings }
    }

    public enum ThinError: Error, LocalizedError {
        case blocked(String), tool(String)
        public var errorDescription: String? { switch self { case .blocked(let s), .tool(let s): return s } }
    }

    @discardableResult
    static func run(_ exe: String, _ args: [String]) throws -> String {
        let p = Process(); p.executableURL = URL(fileURLWithPath: exe); p.arguments = args
        let out = Pipe(); p.standardOutput = out; p.standardError = out
        try p.run()
        let d = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let s = String(decoding: d, as: UTF8.self)
        if p.terminationStatus != 0 { throw ThinError.tool("\(URL(fileURLWithPath: exe).lastPathComponent) : \(s.trimmingCharacters(in: .whitespacesAndNewlines).prefix(300))") }
        return s
    }

    /// Allège l'application : copie de travail → lipo → re-signature ad hoc → vérification → original à la Corbeille → copie en place.
    /// Retourne les octets réellement gagnés (taille avant − après).
    /// `lipo` fait partie des « Outils de ligne de commande » d'Apple (gratuits, sans Xcode) : sans eux, l'allègement est impossible.
    public static func commandLineToolsInstalled() -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/xcode-select")
        p.arguments = ["-p"]
        p.standardOutput = Pipe(); p.standardError = Pipe()
        do { try p.run() } catch { return false }
        p.waitUntilExit()
        return p.terminationStatus == 0
    }

    public static func thin(_ app: UniversalApp, running: Set<String> = [], useTrash: Bool = true) throws -> Int64 {
        guard commandLineToolsInstalled() else {
            throw ToolError("Cet outil a besoin des « Outils de ligne de commande » d'Apple (gratuits, sans Xcode). Installez-les avec la commande : xcode-select --install")
        }
        if let b = blocker(for: app.url, running: running) { throw ThinError.blocked(b) }
        let fm = FileManager.default
        let stage = fm.temporaryDirectory.appendingPathComponent("macspruce-thin-\(UUID().uuidString)")
        try fm.createDirectory(at: stage, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: stage) }
        let copy = stage.appendingPathComponent(app.url.lastPathComponent)
        try run("/bin/cp", ["-cRp", app.url.path, copy.path])
        let before = ((try? FileSizer.allocatedSize(of: app.url)) ?? 0)
        // Retirer x86_64 de chaque binaire universel (chemin relatif conservé).
        for f in app.fatFiles {
            let marker = "/" + app.url.lastPathComponent + "/"
            guard let r = f.path.range(of: marker) else { continue }
            let rel = String(f.path[r.upperBound...])
            let target = copy.appendingPathComponent(rel)
            guard removableBytes(of: target) > 0 else { continue }
            let attrs = try? fm.attributesOfItem(atPath: target.path)
            let tmp = target.appendingPathExtension("thin")
            try run("/usr/bin/lipo", [target.path, "-remove", "x86_64", "-output", tmp.path])
            try fm.removeItem(at: target)
            try fm.moveItem(at: tmp, to: target)
            if let perm = attrs?[.posixPermissions] { try? fm.setAttributes([.posixPermissions: perm], ofItemAtPath: target.path) }
        }
        _ = try? run("/usr/bin/xattr", ["-cr", copy.path])
        try run("/usr/bin/codesign", ["--force", "--deep", "--sign", "-", "--preserve-metadata=entitlements", copy.path])
        try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", copy.path])
        // Vérifier qu'il ne reste que arm64 dans l'exécutable principal.
        if let exe = Bundle(url: copy)?.executableURL, let archs = try? run("/usr/bin/lipo", ["-archs", exe.path]), archs.contains("x86_64") {
            throw ThinError.tool("Le binaire principal contient encore x86_64 ")
        }
        let after = ((try? FileSizer.allocatedSize(of: copy)) ?? 0)
        // Remplacement : original → Corbeille (restaurable), puis copie allégée à sa place.
        // useTrash == false : réservé aux tests (l'original est écarté dans le dossier de travail, jamais dans la vraie Corbeille).
        var trashed: NSURL?
        let sideline = stage.appendingPathComponent("original-" + app.url.lastPathComponent)
        if useTrash { try fm.trashItem(at: app.url, resultingItemURL: &trashed) } else { try fm.moveItem(at: app.url, to: sideline) }
        do { try fm.moveItem(at: copy, to: app.url) }
        catch {
            if let t = (trashed as URL?) ?? (useTrash ? nil : sideline) { try? fm.moveItem(at: t, to: app.url) }
            throw ThinError.tool("Remplacement impossible : \(error.localizedDescription). L'original a été remis en place.")
        }
        return max(0, before - after)
    }
}
