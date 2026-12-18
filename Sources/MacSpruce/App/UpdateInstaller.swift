import Foundation
import AppKit
import MacSpruceCore

/// Installation d'une mise à jour téléchargée depuis GitHub Releases.
/// Garde-fou : l'application téléchargée doit porter la MÊME signature (exigence de désignation) que celle qui tourne.
/// Les builds signés « ad hoc » n'ont pas d'identité stable : dans ce cas rien n'est remplacé automatiquement,
/// et l'utilisateur installe la mise à jour à la main.
enum UpdateInstaller {
    enum Failure: LocalizedError {
        case noArchive, unzip, missingApp, signature(String), notWritable
        var errorDescription: String? {
            switch self {
            case .noArchive: "Cette version ne contient pas d'archive (.zip)."
            case .unzip: "Impossible d'ouvrir l'archive téléchargée."
            case .missingApp: "L'archive ne contient pas MacSpruce."
            case .signature(let m): m
            case .notWritable: "MacSpruce n'a pas le droit de remplacer son propre dossier. Installez la mise à jour à la main."
            }
        }
    }

    @discardableResult
    static func run(_ tool: String, _ args: [String]) -> (status: Int32, out: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe; p.standardError = pipe
        do { try p.run() } catch { return (-1, "\(error)") }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    /// Exigence de désignation du code (nil si ad hoc ou illisible).
    static func requirement(of app: URL) -> String? {
        let r = run("/usr/bin/codesign", ["-d", "-r-", app.path])
        guard r.status == 0, let line = r.out.split(separator: "\n").first(where: { $0.hasPrefix("designated =>") }) else { return nil }
        let s = String(line)
        return s.contains("cdhash") ? nil : s
    }

    /// Télécharge, vérifie et prépare la nouvelle application. Retourne son emplacement temporaire.
    static func prepare(_ release: ReleaseInfo) async throws -> URL {
        guard let zip = release.zipURL else { throw Failure.noArchive }
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("MacSpruceUpdate-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        var req = URLRequest(url: zip)
        req.setValue("MacSpruce", forHTTPHeaderField: "User-Agent")
        let (tmp, resp) = try await URLSession.shared.download(for: req)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        let zipFile = work.appendingPathComponent("update.zip")
        try FileManager.default.moveItem(at: tmp, to: zipFile)

        return try await Task.detached {
            let out = work.appendingPathComponent("out")
            try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            guard run("/usr/bin/ditto", ["-x", "-k", zipFile.path, out.path]).status == 0 else { throw Failure.unzip }
            let dst = out.appendingPathComponent("MacSpruce.app")
            guard FileManager.default.fileExists(atPath: dst.path) else { throw Failure.missingApp }
            guard run("/usr/bin/codesign", ["--verify", "--strict", dst.path]).status == 0 else {
                throw Failure.signature("La signature de la mise à jour est invalide : installation annulée.")
            }
            guard let mine = requirement(of: Bundle.main.bundleURL) else {
                throw Failure.signature("Cette copie de MacSpruce est signée « ad hoc » : l'authenticité de la mise à jour ne peut pas être vérifiée. Installez-la à la main depuis la page de la version.")
            }
            guard requirement(of: dst) == mine else {
                throw Failure.signature("La mise à jour n'est pas signée par la même identité que cette application : installation annulée.")
            }
            return dst
        }.value
    }

    /// Remplace l'application puis la relance (processus indépendant, après la fermeture de celle-ci).
    static func installAndRelaunch(_ newApp: URL) throws {
        let target = Bundle.main.bundleURL
        guard FileManager.default.isWritableFile(atPath: target.deletingLastPathComponent().path) else { throw Failure.notWritable }
        let script = """
        while kill -0 "$1" 2>/dev/null; do sleep 0.2; done
        old="$2.old"; rm -rf "$old"
        if mv "$2" "$old"; then
          if /usr/bin/ditto "$3" "$2"; then rm -rf "$old"; else rm -rf "$2"; mv "$old" "$2"; fi
        fi
        rm -rf "$(dirname "$3")"
        /usr/bin/open "$2"
        """
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", script, "sh", String(ProcessInfo.processInfo.processIdentifier), target.path, newApp.path]
        try p.run()
        AppQuit.now()
    }
}

