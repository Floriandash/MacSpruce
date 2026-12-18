import Foundation

/// Dossiers générés par les outils de développement (dépendances, compilations), recréés à la demande.
/// Lecture seule : l'analyse ne modifie rien. Les éléments vont à la Corbeille (restaurables), jamais supprimés définitivement.
public struct ProjectJunkScanner: Sendable {
    struct Rule { let folder: String; let manifests: [String]; let marker: String?; let label: String }

    static let rules: [Rule] = [
        Rule(folder: "node_modules", manifests: ["package.json"], marker: nil, label: "Dépendances JavaScript — réinstallées par « npm install »."),
        Rule(folder: ".next", manifests: ["package.json"], marker: nil, label: "Compilation Next.js — régénérée au prochain build."),
        Rule(folder: ".nuxt", manifests: ["package.json"], marker: nil, label: "Compilation Nuxt — régénérée au prochain build."),
        Rule(folder: "target", manifests: ["Cargo.toml", "pom.xml"], marker: nil, label: "Compilation Rust/Java — régénérée au prochain build."),
        Rule(folder: "Pods", manifests: ["Podfile"], marker: nil, label: "Dépendances CocoaPods — réinstallées par « pod install »."),
        Rule(folder: ".build", manifests: ["Package.swift"], marker: nil, label: "Compilation Swift Package — régénérée au prochain build."),
        Rule(folder: ".venv", manifests: [], marker: "pyvenv.cfg", label: "Environnement virtuel Python — recréable."),
        Rule(folder: "venv", manifests: [], marker: "pyvenv.cfg", label: "Environnement virtuel Python — recréable."),
    ]

    public var roots: [URL]
    public var maxDepth = 7
    /// Un projet modifié depuis moins de ce délai n'est pas présélectionné.
    public var recentDays = 30
    public var minimumSize: Int64 = 1_048_576

    public static func defaultRoots(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [URL] {
        ["Documents", "Desktop", "Developer", "Projects", "Code", "dev", "src", "Sites", "workspace", "repos", "GitHub", "git"]
            .map { home.appendingPathComponent($0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    public init(roots: [URL] = ProjectJunkScanner.defaultRoots()) { self.roots = roots }

    public func scan() async throws -> [CleanableItem] {
        let found = try await Task.detached(priority: .utility) { try self.walk() }.value
        return found.sorted { $0.size > $1.size }
    }

    func walk() throws -> [CleanableItem] {
        let fm = FileManager.default
        var out: [CleanableItem] = []
        let skipNames: Set<String> = ["Library", ".Trash", ".git", "Pictures", "Music", "Movies", "Applications"]
        for root in roots {
            let base = root.pathComponents.count
            guard let en = fm.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                                         options: [.skipsPackageDescendants]) else { continue }
            while let url = en.nextObject() as? URL {
                try Task.checkCancellation()
                if url.pathComponents.count - base > maxDepth { en.skipDescendants(); continue }
                let v = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                guard v?.isDirectory == true, v?.isSymbolicLink != true else { continue }
                let name = url.lastPathComponent
                if skipNames.contains(name) { en.skipDescendants(); continue }
                guard let rule = Self.rules.first(where: { $0.folder == name }), let project = Self.project(of: url, rule: rule) else { continue }
                en.skipDescendants()
                let size = (try? FileSizer.allocatedSize(of: url)) ?? 0
                guard size >= minimumSize else { continue }
                let activity = Self.lastActivity(project: project, manifests: project.manifests)
                let days = activity.map { Int(Date().timeIntervalSince($0) / 86_400) }
                let recent = (days ?? Int.max) < recentDays
                let reason = rule.label + (recent ? " Projet modifié il y a \(days ?? 0) jour(s) : non présélectionné." : "")
                out.append(CleanableItem(url: url, size: size, category: .projectJunk, reason: reason,
                                         lastModified: activity, isRecommended: !recent, context: .userFiles))
            }
        }
        return out
    }

    struct Project { let folder: URL; let manifests: [URL] }

    /// Le dossier n'est proposé que s'il appartient à un vrai projet (fichier de configuration voisin ou marqueur à l'intérieur).
    static func project(of dir: URL, rule: Rule) -> Project? {
        let fm = FileManager.default
        let parent = dir.deletingLastPathComponent()
        if let marker = rule.marker {
            return fm.fileExists(atPath: dir.appendingPathComponent(marker).path) ? Project(folder: parent, manifests: [dir.appendingPathComponent(marker)]) : nil
        }
        let existing = rule.manifests.map { parent.appendingPathComponent($0) }.filter { fm.fileExists(atPath: $0.path) }
        return existing.isEmpty ? nil : Project(folder: parent, manifests: existing)
    }

    /// Dernière activité du projet : la plus récente entre ses fichiers de configuration et le dossier qui les contient.
    static func lastActivity(project: Project, manifests: [URL]) -> Date? {
        let urls = manifests + [project.folder]
        return urls.compactMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }.max()
    }
}
