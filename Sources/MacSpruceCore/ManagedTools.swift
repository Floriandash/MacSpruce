import Foundation

/// Installation automatique des outils externes SANS Homebrew, dans le dossier de MacSpruce (aucun droit administrateur) :
/// - ClamAV : paquet officiel de Cisco (signé Developer ID, notarisé), vérifié avant utilisation ;
/// - mas : binaire officiel du projet mas-cli (GitHub), pour les mises à jour App Store.
public enum ManagedTools {
    public static var directory: URL { ClamAVPaths.supportDirectory.appendingPathComponent("tools") }
    public static var clamavRoot: URL { directory.appendingPathComponent("clamav") }
    public static var masRoot: URL { directory.appendingPathComponent("mas") }
    /// Dossiers d'exécutables gérés par MacSpruce (cherchés avant les autres).
    public static var binDirectories: [String] {
        [clamavRoot.appendingPathComponent("bin").path, clamavRoot.appendingPathComponent("sbin").path, masRoot.appendingPathComponent("bin").path]
    }
    public static var managedMas: String? {
        let p = masRoot.appendingPathComponent("bin/mas").path
        return FileManager.default.isExecutableFile(atPath: p) ? p : nil
    }

    static let ciscoTeamID = "DE8Y96K9QP"

    public struct Release: Decodable { public struct Asset: Decodable { public let name: String; public let browser_download_url: URL }
        public let tag_name: String; public let assets: [Asset] }

    public enum InstallError: LocalizedError {
        case noAsset(String), download(String), signature(String), expand(String), verify(String)
        public var errorDescription: String? {
            switch self {
            case .noAsset(let s): return "Aucun fichier d'installation trouvé pour \(s)."
            case .download(let s): return "Téléchargement impossible : \(s)"
            case .signature(let s): return "Signature du paquet refusée : \(s)"
            case .expand(let s): return "Extraction impossible : \(s)"
            case .verify(let s): return "L'outil installé ne démarre pas : \(s)"
            }
        }
    }

    /// Choisit le fichier à télécharger parmi les ressources d'une release.
    public static func pickAsset(_ assets: [Release.Asset], suffix: String) -> Release.Asset? {
        assets.first { $0.name.hasSuffix(suffix) && !$0.name.hasSuffix(".sig") }
    }

    static func latest(_ repo: String) async throws -> Release {
        var req = URLRequest(url: URL(string: "https://api.github.com/repos/\(repo)/releases/latest")!)
        req.setValue("MacSpruce", forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw InstallError.download("GitHub a répondu \((resp as? HTTPURLResponse)?.statusCode ?? 0)") }
        return try JSONDecoder().decode(Release.self, from: data)
    }

    static func download(_ url: URL, to dest: URL) async throws {
        var req = URLRequest(url: url); req.setValue("MacSpruce", forHTTPHeaderField: "User-Agent")
        let (tmp, resp) = try await URLSession.shared.download(for: req)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw InstallError.download("réponse \((resp as? HTTPURLResponse)?.statusCode ?? 0)") }
        try? FileManager.default.removeItem(at: dest)
        try FileManager.default.moveItem(at: tmp, to: dest)
    }

    @discardableResult
    static func sh(_ exe: String, _ args: [String]) async -> (status: Int32, output: String) {
        (try? await ProcessRunner.run(URL(fileURLWithPath: exe), args)) ?? (-1, "")
    }

    // MARK: ClamAV

    public static func isClamAVInstalled() -> Bool {
        FileManager.default.isExecutableFile(atPath: clamavRoot.appendingPathComponent("bin/clamscan").path)
    }

    public static func installClamAV(progress: @Sendable (String) -> Void = { _ in }) async throws {
        let fm = FileManager.default
        progress("Recherche de la dernière version de ClamAV…")
        let release = try await latest("Cisco-Talos/clamav")
        guard let asset = pickAsset(release.assets, suffix: ".macos.universal.pkg") else { throw InstallError.noAsset("ClamAV") }
        let work = fm.temporaryDirectory.appendingPathComponent("macspruce-clamav-\(UUID().uuidString)")
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }
        progress("Téléchargement de ClamAV (environ 150 Mo)…")
        let pkg = work.appendingPathComponent("clamav.pkg")
        try await download(asset.browser_download_url, to: pkg)

        progress("Vérification de la signature du paquet…")
        let sig = await sh("/usr/sbin/pkgutil", ["--check-signature", pkg.path])
        guard sig.status == 0, sig.output.contains(ciscoTeamID), sig.output.contains("Notarization: trusted") else {
            throw InstallError.signature("le paquet n'est pas signé et notarisé par Cisco.")
        }
        progress("Installation de ClamAV…")
        let expanded = work.appendingPathComponent("x")
        let ex = await sh("/usr/sbin/pkgutil", ["--expand-full", pkg.path, expanded.path])
        guard ex.status == 0 else { throw InstallError.expand(String(ex.output.suffix(200))) }

        let staging = work.appendingPathComponent("clamav")
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        let parts = (try? fm.contentsOfDirectory(atPath: expanded.path)) ?? []
        for p in parts where p.hasSuffix("-programs.pkg") || p.hasSuffix("-libraries.pkg") {
            let root = expanded.appendingPathComponent(p).appendingPathComponent("Payload/usr/local/clamav")
            for sub in ["bin", "sbin", "lib"] where fm.fileExists(atPath: root.appendingPathComponent(sub).path) {
                try fm.createDirectory(at: staging.appendingPathComponent(sub), withIntermediateDirectories: true)
                _ = await sh("/bin/cp", ["-R", root.appendingPathComponent(sub).path + "/.", staging.appendingPathComponent(sub).path])
            }
        }
        // Allègement : le strict nécessaire.
        let keepBin: Set<String> = ["clamscan", "clamdscan", "freshclam", "sigtool"]
        for f in (try? fm.contentsOfDirectory(atPath: staging.appendingPathComponent("bin").path)) ?? [] where !keepBin.contains(f) {
            try? fm.removeItem(at: staging.appendingPathComponent("bin/\(f)"))
        }
        for f in (try? fm.contentsOfDirectory(atPath: staging.appendingPathComponent("lib").path)) ?? [] where f.hasSuffix(".a") || f == "pkgconfig" || f == "cmake" {
            try? fm.removeItem(at: staging.appendingPathComponent("lib/\(f)"))
        }
        // Les exécutables cherchent leurs bibliothèques dans /usr/local/clamav/lib : on les pointe vers le dossier voisin, puis on re-signe (ad hoc).
        var signables: [String] = []
        for dir in ["bin", "sbin"] {
            for f in (try? fm.contentsOfDirectory(atPath: staging.appendingPathComponent(dir).path)) ?? [] {
                let p = staging.appendingPathComponent("\(dir)/\(f)").path
                _ = await sh("/usr/bin/install_name_tool", ["-add_rpath", "@executable_path/../lib", p])
                signables.append(p)
            }
        }
        for f in (try? fm.contentsOfDirectory(atPath: staging.appendingPathComponent("lib").path)) ?? [] where f.hasSuffix(".dylib") {
            let u = staging.appendingPathComponent("lib/\(f)")
            if (try? u.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true { signables.append(u.path) }
        }
        for p in signables { _ = await sh("/usr/bin/codesign", ["--force", "--sign", "-", p]) }

        let check = await sh(staging.appendingPathComponent("bin/clamscan").path, ["--version"])
        guard check.status == 0, check.output.contains("ClamAV") else { throw InstallError.verify(String(check.output.suffix(200))) }

        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        try? fm.removeItem(at: clamavRoot)
        try fm.moveItem(at: staging, to: clamavRoot)
        progress("ClamAV est installé.")
    }

    // MARK: mas

    public static func installMas(progress: @Sendable (String) -> Void = { _ in }) async throws {
        let fm = FileManager.default
        #if arch(arm64)
        let suffix = "-arm64.pkg"
        #else
        let suffix = "-x86_64.pkg"
        #endif
        progress("Installation de « mas »…")
        let release = try await latest("mas-cli/mas")
        guard let asset = pickAsset(release.assets, suffix: suffix) else { throw InstallError.noAsset("mas") }
        let work = fm.temporaryDirectory.appendingPathComponent("macspruce-mas-\(UUID().uuidString)")
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }
        let pkg = work.appendingPathComponent("mas.pkg")
        try await download(asset.browser_download_url, to: pkg)
        let expanded = work.appendingPathComponent("x")
        let ex = await sh("/usr/sbin/pkgutil", ["--expand-full", pkg.path, expanded.path])
        guard ex.status == 0 else { throw InstallError.expand(String(ex.output.suffix(200))) }
        var src: URL?
        if let en = fm.enumerator(at: expanded, includingPropertiesForKeys: nil) {
            for case let u as URL in en where u.path.hasSuffix("opt/mas") { src = u; break }
        }
        guard let src else { throw InstallError.expand("contenu inattendu") }
        let staging = work.appendingPathComponent("mas")
        try fm.copyItem(at: src, to: staging)
        let check = await sh(staging.appendingPathComponent("bin/mas").path, ["version"])
        guard check.status == 0 else { throw InstallError.verify(String(check.output.suffix(200))) }
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        try? fm.removeItem(at: masRoot)
        try fm.moveItem(at: staging, to: masRoot)
    }
}
