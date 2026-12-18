import Foundation
import AppKit
import MacSpruceCore

/// Met à jour une application installée sans quitter MacSpruce.
/// - Flux de l'éditeur (Sparkle) : téléchargement (.zip ou .dmg), vérification de signature, remplacement de l'application
///   (l'ancienne va dans la Corbeille), puis réouverture si elle était ouverte.
/// - App Store : Apple n'offre aucune interface publique pour installer une mise à jour. Si l'outil libre `mas` est installé,
///   il est utilisé ; sinon l'App Store s'ouvre sur la page de l'application, avec la mise à jour prête à lancer.
enum AppUpdateInstaller {
    enum Outcome { case installed, openedStore }

    struct Failure: LocalizedError { let message: String; var errorDescription: String? { message } }

    static func update(_ u: AppUpdate) async throws -> Outcome {
        switch u.source {
        case .appStore(let url): return try await appStore(u.app, url)
        case .sparkle(let url):
            guard let url else { throw Failure(message: "Aucun téléchargement direct proposé par l'éditeur.") }
            try await sparkle(u.app, url)
            return .installed
        }
    }

    // MARK: App Store

    static func masPath() -> String? {
        ([ManagedTools.managedMas].compactMap { $0 } + ["/opt/homebrew/bin/mas", "/usr/local/bin/mas"]).first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    private static func appStore(_ app: InstalledApp, _ page: URL?) async throws -> Outcome {
        if let mas = masPath(), let id = page.flatMap(adamID) {
            let r = await Task.detached { UpdateInstaller.run(mas, ["upgrade", id]) }.value
            if r.status == 0 { return .installed }
            throw Failure(message: "« mas » a échoué : \(r.out.trimmingCharacters(in: .whitespacesAndNewlines).suffix(200))")
        }
        if let id = page.flatMap(adamID), let u = URL(string: "macappstore://apps.apple.com/app/id\(id)") { NSWorkspace.shared.open(u) }
        else { NSWorkspace.shared.open(URL(string: "macappstore://showUpdatesPage")!) }
        return .openedStore
    }

    private static func adamID(_ url: URL) -> String? {
        url.pathComponents.last(where: { $0.hasPrefix("id") && $0.dropFirst(2).allSatisfy(\.isNumber) }).map { String($0.dropFirst(2)) }
    }

    // MARK: Éditeur (Sparkle)

    private static func sparkle(_ app: InstalledApp, _ download: URL) async throws {
        let ext = download.pathExtension.lowercased()
        guard ["zip", "dmg"].contains(ext) else { throw Failure(message: "Format de téléchargement non géré (\(ext.isEmpty ? "inconnu" : ext)).") }
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("MacSpruceAppUpdate-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }

        var req = URLRequest(url: download)
        req.setValue("MacSpruce", forHTTPHeaderField: "User-Agent")
        let (tmp, resp) = try await URLSession.shared.download(for: req)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw Failure(message: "Téléchargement impossible.") }
        let file = work.appendingPathComponent("dl.\(ext)")
        try FileManager.default.moveItem(at: tmp, to: file)

        let staged = try await Task.detached { () -> URL in
            let out = work.appendingPathComponent("out")
            try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            var searchRoot = out
            var mount: URL?
            if ext == "zip" {
                guard UpdateInstaller.run("/usr/bin/ditto", ["-x", "-k", file.path, out.path]).status == 0 else { throw Failure(message: "Archive illisible.") }
            } else {
                let mnt = work.appendingPathComponent("mnt")
                try FileManager.default.createDirectory(at: mnt, withIntermediateDirectories: true)
                guard UpdateInstaller.run("/usr/bin/hdiutil", ["attach", "-nobrowse", "-readonly", "-noverify", "-mountpoint", mnt.path, file.path]).status == 0
                else { throw Failure(message: "Image disque illisible.") }
                mount = mnt; searchRoot = mnt
            }
            defer { if let mount { UpdateInstaller.run("/usr/bin/hdiutil", ["detach", "-force", mount.path]) } }
            guard let found = findApp(in: searchRoot, bundleID: app.bundleID) else { throw Failure(message: "L'application n'a pas été trouvée dans le téléchargement.") }
            let dst = work.appendingPathComponent("new").appendingPathComponent(found.lastPathComponent)
            try FileManager.default.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard UpdateInstaller.run("/usr/bin/ditto", [found.path, dst.path]).status == 0 else { throw Failure(message: "Copie impossible.") }
            guard UpdateInstaller.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", dst.path]).status == 0 else {
                throw Failure(message: "La signature de la mise à jour est invalide : installation annulée.")
            }
            // Même éditeur que l'application installée (exigence de désignation identique) : sinon on ne remplace rien.
            guard let old = UpdateInstaller.requirement(of: app.url), let new = UpdateInstaller.requirement(of: dst), old == new else {
                throw Failure(message: "La signature de la mise à jour ne correspond pas à celle de l'application installée : installation annulée.")
            }
            return dst
        }.value

        guard FileManager.default.isWritableFile(atPath: app.url.deletingLastPathComponent().path) else {
            throw Failure(message: "MacSpruce n'a pas le droit de modifier ce dossier. Mettez l'application à jour depuis l'éditeur.")
        }
        let wasRunning = NSWorkspace.shared.runningApplications.filter { $0.bundleIdentifier == app.bundleID }
        for r in wasRunning { r.terminate() }
        for _ in 0..<50 where wasRunning.contains(where: { !$0.isTerminated }) { try await Task.sleep(nanoseconds: 200_000_000) }
        if wasRunning.contains(where: { !$0.isTerminated }) {
            throw Failure(message: "\(app.name) est toujours ouverte (document non enregistré ?). Quittez-la puis réessayez.")
        }
        // L'ancienne version va dans la Corbeille : rien n'est perdu si la nouvelle pose problème.
        try FileManager.default.trashItem(at: app.url, resultingItemURL: nil)
        do {
            try FileManager.default.copyItem(at: staged, to: app.url)
        } catch {
            throw Failure(message: "Copie de la nouvelle version impossible : \(error.localizedDescription). L'ancienne est dans la Corbeille.")
        }
        if !wasRunning.isEmpty { NSWorkspace.shared.open(app.url) }
    }

    private static func findApp(in root: URL, bundleID: String) -> URL? {
        guard let en = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return nil }
        while let u = en.nextObject() as? URL {
            if en.level > 3 { en.skipDescendants(); continue }
            if u.pathExtension == "app", Bundle(url: u)?.bundleIdentifier == bundleID { return u }
        }
        return nil
    }
}
