import Foundation
import UniformTypeIdentifiers

public struct YaraMatch: Identifiable, Sendable, Hashable {
    public var id: String { rule + "|" + path }
    public let rule: String
    public let path: String
    public let risk: AuditRisk
    public let explanation: String
    /// Extraits qui ont déclenché la règle, ex. « curl http://… | sh ».
    public var evidence: [String] = []
    public var size: Int64?
    public var modified: Date?
    public var kind: String = "Fichier"
}

/// Fichiers que l'utilisateur a choisi d'ignorer : ils ne réapparaissent plus dans les résultats des règles de scripts.
public struct YaraIgnoreList: Sendable {
    public let fileURL: URL
    public init(fileURL: URL = ScriptRuleEngine.defaultDirectory().appendingPathComponent("ignored.json")) { self.fileURL = fileURL }
    public func all() -> Set<String> {
        guard let d = try? Data(contentsOf: fileURL), let a = try? JSONDecoder().decode([String].self, from: d) else { return [] }
        return Set(a)
    }
    public func add(_ path: String) {
        var s = all(); s.insert(path); save(s)
    }
    public func clear() { save([]) }
    private func save(_ s: Set<String>) {
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(Array(s).sorted()).write(to: fileURL, options: .atomic)
    }
}

/// Règles intégrées de détection de scripts suspects, écrites en Swift (aucun programme externe, aucune installation).
/// Ce sont de simples heuristiques de texte : elles ne remplacent pas un antivirus (ClamAV s'en charge).
public enum ScriptRuleEngine {
    struct Rule {
        let name: String
        let prefilter: [String]            // au moins un de ces textes doit être présent (test rapide avant les expressions régulières)
        let hits: (String) -> [String]?    // nil = pas de correspondance, sinon les extraits
    }

    static func regex(_ p: String, _ o: NSRegularExpression.Options = []) -> NSRegularExpression { try! NSRegularExpression(pattern: p, options: o) }
    static func first(_ r: NSRegularExpression, in t: String) -> String? {
        guard let m = r.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)), let rg = Range(m.range, in: t) else { return nil }
        return String(t[rg].prefix(140))
    }

    static let curlPipe = regex(#"curl[^\n|]{0,200}\|[ \t]*(sudo[ \t]+)?(ba|z)?sh"#)
    static let wgetPipe = regex(#"wget[^\n|]{0,200}\|[ \t]*(sudo[ \t]+)?(ba|z)?sh"#)
    static let b64Exec = regex(#"base64[ \t]+(-d|-D|--decode)[^\n]{0,120}\|[ \t]*(ba|z)?sh"#)
    static let bashI = regex(#"bash[ \t]+-i"#)
    static let ncE = regex(#"nc[ \t]+-e[ \t]"#)
    static let keychainRead = regex(#"security[ \t]+find-generic-password[^\n]{0,60}-[a-z]*g"#)

    static let rules: [Rule] = [
        Rule(name: "MacSpruce_Remote_Code_Pipe", prefilter: ["curl", "wget"]) { t in
            let h = [first(curlPipe, in: t), first(wgetPipe, in: t)].compactMap { $0 }; return h.isEmpty ? nil : h },
        Rule(name: "MacSpruce_Base64_Decode_Exec", prefilter: ["base64"]) { t in first(b64Exec, in: t).map { [$0] } },
        Rule(name: "MacSpruce_Reverse_Shell", prefilter: ["/dev/tcp/", "nc -e", "nc\t-e", "mkfifo"]) { t in
            let a = t.contains("/dev/tcp/") ? "/dev/tcp/" : nil
            let b = first(bashI, in: t), c = first(ncE, in: t), d = t.contains("mkfifo") ? "mkfifo" : nil
            if let a, let b { return [a, b] }
            if let c { return [c] }
            if let d, let a { return [d, a] }
            return nil },
        Rule(name: "MacSpruce_Fake_Password_Prompt", prefilter: ["osascript"]) { t in
            let lower = t.lowercased()
            return ["osascript", "display dialog", "hidden answer", "password"].allSatisfy { lower.contains($0) } ? ["osascript … display dialog … hidden answer"] : nil },
        Rule(name: "MacSpruce_Gatekeeper_Disable", prefilter: ["spctl"]) { t in
            ["spctl --master-disable", "spctl --global-disable"].first(where: t.contains).map { [$0] } },
        Rule(name: "MacSpruce_Keychain_Dump", prefilter: ["dump-keychain", "find-generic-password"]) { t in
            if t.contains("dump-keychain") { return ["dump-keychain"] }
            return first(keychainRead, in: t).map { [$0] } },
    ]

    public static let ruleCount = rules.count

    static let info: [String: (AuditRisk, String)] = [
        "MacSpruce_Remote_Code_Pipe": (.review, "Télécharge puis exécute directement du code distant (courant dans les installateurs légitimes, à vérifier)."),
        "MacSpruce_Base64_Decode_Exec": (.suspicious, "Décode puis exécute du texte masqué : technique fréquente pour cacher un programme."),
        "MacSpruce_Reverse_Shell": (.suspicious, "Ouvre un accès distant au terminal de ce Mac."),
        "MacSpruce_Fake_Password_Prompt": (.suspicious, "Affiche une fausse fenêtre de mot de passe : technique de vol d'identifiants."),
        "MacSpruce_Gatekeeper_Disable": (.suspicious, "Désactive la protection Gatekeeper de macOS."),
        "MacSpruce_Keychain_Dump": (.review, "Extrait des éléments du Trousseau."),
    ]

    static let maxSize = 1_048_576
    static let skipExtensions: Set<String> = ["jpg", "jpeg", "png", "gif", "heic", "webp", "tiff", "mp3", "m4a", "wav", "aac", "mp4", "mov", "mkv", "avi", "pdf", "icns", "ttf", "otf", "woff", "woff2", "plist", "strings", "car"]

    /// Analyse un fichier (taille maximale 1 Mo). Retourne une entrée par règle déclenchée.
    public static func scanFile(_ url: URL) -> [YaraMatch] {
        guard !skipExtensions.contains(url.pathExtension.lowercased()),
              let v = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), v.isRegularFile == true,
              let size = v.fileSize, size > 0, size < maxSize,
              let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return [] }
        let text = String(decoding: data, as: UTF8.self)
        var out: [YaraMatch] = []
        for r in rules where r.prefilter.contains(where: { text.contains($0) }) {
            guard let ev = r.hits(text) else { continue }
            let (risk, why) = info[r.name] ?? (.review, "Correspondance trouvée.")
            var m = YaraMatch(rule: r.name, path: url.path, risk: risk, explanation: why)
            m.evidence = Array(ev.prefix(3))
            out.append(enrich(m))
        }
        return out
    }

    static func enrich(_ m: YaraMatch) -> YaraMatch {
        var m = m
        let a = try? FileManager.default.attributesOfItem(atPath: m.path)
        m.size = (a?[.size] as? NSNumber)?.int64Value
        m.modified = a?[.modificationDate] as? Date
        let ext = (m.path as NSString).pathExtension
        m.kind = (ext.isEmpty ? nil : UTType(filenameExtension: ext)?.localizedDescription).map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? (ext.isEmpty ? "Fichier sans extension" : "Fichier .\(ext)")
        return m
    }

    public static func defaultDirectory() -> URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/MacSpruce/rules")
    }

    public static func defaultTargets(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [URL] {
        [home.appendingPathComponent("Downloads"), home.appendingPathComponent("Desktop"),
         home.appendingPathComponent("Library/LaunchAgents"), URL(fileURLWithPath: "/Library/LaunchAgents"),
         URL(fileURLWithPath: "/Library/LaunchDaemons"), URL(fileURLWithPath: "/tmp"), URL(fileURLWithPath: "/Users/Shared")]
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    public struct Result: Sendable { public let matches: [YaraMatch]; public let errors: [String] }

    /// Analyse des dossiers ou fichiers (récursif). Lecture seule.
    public static func scan(targets: [URL], onTarget: (@Sendable (URL) -> Void)? = nil) async -> Result {
        await Task.detached(priority: .utility) {
            var matches: [YaraMatch] = []
            let fm = FileManager.default
            for t in targets {
                if Task.isCancelled { break }
                onTarget?(t)
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: t.path, isDirectory: &isDir) else { continue }
                if !isDir.boolValue { matches += scanFile(t); continue }
                guard let en = fm.enumerator(at: t, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey], options: [.skipsPackageDescendants]) else { continue }
                var visited = 0
                while let u = en.nextObject() as? URL {
                    if Task.isCancelled { break }
                    if en.level > 8 { en.skipDescendants(); continue }
                    visited += 1; if visited > 200_000 { break }
                    matches += scanFile(u)
                }
            }
            var seen = Set<String>()
            let ignored = YaraIgnoreList().all()
            return Result(matches: matches.filter { !ignored.contains($0.path) && seen.insert($0.id).inserted }, errors: [])
        }.value
    }

    /// Exécute un programme système (sans shell) et renvoie (sortie, erreurs, code). Utilitaire partagé.
    static func runFull(_ exe: String, _ args: [String]) -> (String, String, Int32) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        let o = Pipe(), e = Pipe()
        p.standardOutput = o; p.standardError = e
        do { try p.run() } catch { return ("", error.localizedDescription, -1) }
        let errBox = ErrBox()
        let t = Thread { errBox.data = e.fileHandleForReading.readDataToEndOfFile() }
        t.start()
        let out = o.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        while !t.isFinished { usleep(1000) }
        return (String(decoding: out, as: UTF8.self), String(decoding: errBox.data, as: UTF8.self), p.terminationStatus)
    }
    final class ErrBox: @unchecked Sendable { var data = Data() }
}
