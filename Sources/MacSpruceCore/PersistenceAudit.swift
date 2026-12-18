import Foundation
import Security

/// Niveau d'attention d'un constat d'audit. Ce sont des indices à vérifier, jamais un verdict de malveillance.
public enum AuditRisk: Int, Comparable, Sendable {
    case info = 0, review, suspicious
    public static func < (a: AuditRisk, b: AuditRisk) -> Bool { a.rawValue < b.rawValue }
    public var title: String { switch self { case .info: "Information"; case .review: "À vérifier"; case .suspicious: "Suspect" } }
}

public enum AuditCategory: String, CaseIterable, Sendable {
    case launch = "Éléments de lancement"
    case cron = "Tâches planifiées (cron)"
    case shell = "Fichiers de démarrage du shell"
    case browser = "Extensions de navigateur"
}

public struct AuditFinding: Identifiable, Sendable, Hashable {
    public var id: String { category.rawValue + "|" + (path ?? title) + "|" + title }
    public let category: AuditCategory
    public let risk: AuditRisk
    public let title: String
    public let detail: String
    public let path: String?
    public init(category: AuditCategory, risk: AuditRisk, title: String, detail: String, path: String?) {
        self.category = category; self.risk = risk; self.title = title; self.detail = detail; self.path = path
    }
}

/// Contrôles de persistance du type KnockKnock : où un programme peut s'accrocher pour se relancer seul.
/// Lecture seule. Les constats sont des heuristiques : un résultat « À vérifier » n'est pas une infection.
public enum PersistenceAudit {
    static let riskyPrefixes = ["/tmp/", "/private/tmp/", "/var/tmp/", "/private/var/tmp/", "/Users/Shared/", "/var/folders/", "/private/var/folders/"]
    static let tolerantHidden: Set<String> = [".local", ".cargo", ".rustup", ".nvm", ".pyenv", ".config", ".docker", ".volta", ".bun", ".npm", ".pnpm", ".sdkman", ".asdf", ".rbenv", ".deno"]

    // MARK: Éléments de lancement

    public static func classify(launch item: PersistenceItem, home: String) -> AuditFinding? {
        var reasons: [(AuditRisk, String)] = []
        if let program = item.program {
            if riskyPrefixes.contains(where: { program.hasPrefix($0) }) ||
                [home + "/Downloads/", home + "/Desktop/", home + "/.Trash/"].contains(where: { program.hasPrefix($0) }) {
                reasons.append((.suspicious, "Le programme se trouve dans un dossier temporaire, de téléchargement ou de bureau"))
            }
            if program.hasPrefix(home + "/") {
                let rel = program.dropFirst(home.count + 1).split(separator: "/").map(String.init)
                if let first = rel.first, first.hasPrefix("."), !tolerantHidden.contains(first) {
                    reasons.append((.review, "Le programme se trouve dans un dossier caché (\(first))"))
                }
            }
            if item.programExists == false { reasons.append((.review, "Le programme n'existe plus (résidu probable)")) }
        }
        if item.label.hasPrefix("com.apple."), !item.path.hasPrefix("/System/") {
            reasons.append((.suspicious, "Le nom imite celui d'Apple mais le fichier ne se trouve pas dans le système"))
        }
        guard let top = reasons.map(\.0).max() else { return nil }
        return AuditFinding(category: .launch, risk: top, title: item.label,
                            detail: reasons.map(\.1).joined(separator: ". ") + ".", path: item.path)
    }

    // MARK: Cron

    static let remoteExec = try! NSRegularExpression(pattern: #"(curl|wget)[^|\n]*\|\s*(sudo\s+)?(ba|z)?sh|base64\s+(-d|-D|--decode)[^\n]*\|\s*(ba|z)?sh|/dev/tcp/|\bnc\s+(-e|-c)\b|eval\s*"?\$\(\s*(curl|wget)"#)

    public static func classify(cron text: String) -> [AuditFinding] {
        text.split(separator: "\n").compactMap { raw in
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#") else { return nil }
            let ns = line as NSString
            let bad = remoteExec.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) != nil
            return AuditFinding(category: .cron, risk: bad ? .suspicious : .review,
                                title: String(line.prefix(80)),
                                detail: bad ? "Tâche planifiée qui télécharge ou exécute du code distant." : "Tâche planifiée de l'utilisateur : vérifiez que vous la reconnaissez.",
                                path: nil)
        }
    }

    // MARK: Fichiers de démarrage du shell

    static let shellRules: [(NSRegularExpression, AuditRisk, String)] = [
        (remoteExec, .suspicious, "télécharge ou exécute du code distant"),
        (try! NSRegularExpression(pattern: #"DYLD_INSERT_LIBRARIES|LD_PRELOAD"#), .suspicious, "injecte une bibliothèque dans les programmes lancés"),
        (try! NSRegularExpression(pattern: #"^\s*alias\s+sudo\s*="#), .suspicious, "remplace la commande sudo"),
    ]

    public static func scan(shellFile text: String, path: String) -> [AuditFinding] {
        var out: [AuditFinding] = []
        for (i, raw) in text.components(separatedBy: "\n").enumerated() {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }
            let ns = line as NSString
            for (rx, risk, why) in shellRules where rx.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) != nil {
                out.append(AuditFinding(category: .shell, risk: risk, title: "\((path as NSString).lastPathComponent), ligne \(i + 1)",
                                        detail: "Cette ligne \(why) : \(line.prefix(120))", path: path))
                break
            }
        }
        return out
    }

    // MARK: Extensions de navigateur (Chromium)

    static let powerfulPermissions: Set<String> = ["<all_urls>", "*://*/*", "http://*/*", "https://*/*", "webRequestBlocking", "nativeMessaging", "debugger", "proxy", "cookies"]

    public static func classify(extensionManifest json: [String: Any], id: String, browser: String, path: String) -> AuditFinding {
        var name = (json["name"] as? String) ?? id
        if name.hasPrefix("__MSG_") { name = id }
        let perms = ((json["permissions"] as? [Any]) ?? []).compactMap { $0 as? String }
            + ((json["host_permissions"] as? [Any]) ?? []).compactMap { $0 as? String }
        let strong = perms.filter { powerfulPermissions.contains($0) }
        let hasAllSites = strong.contains { $0.contains("//") || $0 == "<all_urls>" }
        let risky = strong.contains { !$0.contains("//") && $0 != "<all_urls>" }
        let risk: AuditRisk = (hasAllSites && risky) ? .review : .info
        let detail = strong.isEmpty ? "\(browser) · aucune autorisation étendue"
            : "\(browser) · autorisations étendues : " + strong.sorted().joined(separator: ", ")
        return AuditFinding(category: .browser, risk: risk, title: name, detail: detail, path: path)
    }

    static func browserExtensions(home: URL) -> [AuditFinding] {
        let support = home.appendingPathComponent("Library/Application Support")
        let browsers: [(String, String)] = [("Chrome", "Google/Chrome"), ("Brave", "BraveSoftware/Brave-Browser"),
                                           ("Edge", "Microsoft Edge"), ("Chromium", "Chromium")]
        let fm = FileManager.default
        var out: [AuditFinding] = []
        for (name, rel) in browsers {
            let root = support.appendingPathComponent(rel)
            guard let profiles = try? fm.contentsOfDirectory(atPath: root.path) else { continue }
            for profile in profiles where profile == "Default" || profile.hasPrefix("Profile ") {
                let ext = root.appendingPathComponent(profile).appendingPathComponent("Extensions")
                for id in (try? fm.contentsOfDirectory(atPath: ext.path)) ?? [] {
                    let idDir = ext.appendingPathComponent(id)
                    guard let version = ((try? fm.contentsOfDirectory(atPath: idDir.path)) ?? []).sorted().last,
                          let data = try? Data(contentsOf: idDir.appendingPathComponent(version).appendingPathComponent("manifest.json")),
                          let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                    out.append(classify(extensionManifest: obj, id: id, browser: name, path: idDir.path))
                    if out.count >= 300 { return out }
                }
            }
        }
        return out
    }

    // MARK: Signature

    public static func isMachO(_ path: String) -> Bool {
        guard let h = FileHandle(forReadingAtPath: path) else { return false }
        defer { try? h.close() }
        guard let d = try? h.read(upToCount: 4), d.count == 4 else { return false }
        let magic = d.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        return [0xFEEDFACE, 0xFEEDFACF, 0xCEFAEDFE, 0xCFFAEDFE, 0xCAFEBABE, 0xBEBAFECA].contains(magic)
    }

    /// Vrai si le binaire Mach-O n'a pas de signature de code valide.
    public static func isUnsignedBinary(_ path: String) -> Bool {
        guard isMachO(path) else { return false }
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code) == errSecSuccess, let code else { return true }
        return SecStaticCodeCheckValidityWithErrors(code, [], nil, nil) != errSecSuccess
    }

    // MARK: Exécution

    static func crontab() -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/crontab")
        p.arguments = ["-l"]
        let out = Pipe()
        p.standardOutput = out; p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return "" }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return p.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : ""
    }

    public static func run(items: [PersistenceItem],
                           home: URL = FileManager.default.homeDirectoryForCurrentUser,
                           crontabText: String? = nil,
                           isUnsigned: (String) -> Bool = PersistenceAudit.isUnsignedBinary) -> [AuditFinding] {
        var out: [AuditFinding] = []
        for item in items {
            if let f = classify(launch: item, home: home.path) {
                out.append(f)
            } else if let p = item.program, item.programExists, !p.hasPrefix("/System/"), !p.hasPrefix("/usr/"), isUnsigned(p) {
                out.append(AuditFinding(category: .launch, risk: .review, title: item.label,
                                        detail: "Le programme lancé n'a pas de signature de code valide.", path: item.path))
            }
        }
        out += classify(cron: crontabText ?? crontab())
        for name in [".zshrc", ".zprofile", ".zshenv", ".zlogin", ".bash_profile", ".bashrc", ".profile"] {
            let url = home.appendingPathComponent(name)
            if let text = try? String(contentsOf: url, encoding: .utf8) { out += scan(shellFile: text, path: url.path) }
        }
        out += browserExtensions(home: home)
        return out.sorted { ($0.risk, $1.title) > ($1.risk, $0.title) }
    }
}
