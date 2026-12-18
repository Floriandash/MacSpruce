import Foundation
import HelperKit

/// Tâche d'entretien du catalogue fixe. Les commandes sont des constantes : aucune saisie utilisateur, aucun shell.
public struct MaintenanceTask: Identifiable, Sendable, Hashable {
    public let id: String
    public let title: String
    public let detail: String
    public let requiresAdmin: Bool
    /// Commandes exécutées dans l'ordre (exécutable absolu + arguments).
    public let steps: [[String]]

    public static let flushDNS = MaintenanceTask(
        id: "dns", title: "Vider le cache DNS",
        detail: "Efface les adresses de sites mémorisées. Utile si un site ne se charge plus ou pointe vers une ancienne adresse.",
        requiresAdmin: true,
        steps: [["/usr/bin/dscacheutil", "-flushcache"], ["/usr/bin/killall", "-HUP", "mDNSResponder"]])
    public static let purgeMemory = MaintenanceTask(
        id: "purge", title: "Libérer la mémoire inactive",
        detail: "Vide le cache disque en mémoire (commande système « purge »). Les applications ouvertes ne sont pas fermées ; l'effet est temporaire.",
        requiresAdmin: true, steps: [["/usr/sbin/purge"]])
    public static let reindexSpotlight = MaintenanceTask(
        id: "spotlight", title: "Réindexer Spotlight",
        detail: "Reconstruit l'index de recherche du disque de démarrage. Peut ralentir le Mac pendant plusieurs minutes ou heures.",
        requiresAdmin: true, steps: [["/usr/bin/mdutil", "-E", "/"]])
    public static let restartFinderDock = MaintenanceTask(
        id: "finderdock", title: "Relancer le Finder et le Dock",
        detail: "Redémarre ces deux processus s'ils sont lents ou bloqués. Les fenêtres du Finder se ferment puis se rouvrent.",
        requiresAdmin: false, steps: [["/usr/bin/killall", "Finder"], ["/usr/bin/killall", "Dock"]])

    public static let catalog: [MaintenanceTask] = [flushDNS, purgeMemory, reindexSpotlight, restartFinderDock]

    /// Tâches proposées d'office. La mémoire n'est proposée que si elle est réellement sous pression.
    public static func recommended(memoryPressure: Double?) -> [MaintenanceTask] {
        var r = [flushDNS]
        if let p = memoryPressure, p > 0.75 { r.append(purgeMemory) }
        return r
    }
}

public struct MaintenanceOutcome: Sendable, Equatable {
    public let taskID: String
    public let success: Bool
    public let message: String
}

public struct CommandResult: Sendable {
    public let status: Int32
    public let output: String
    public init(status: Int32, output: String) { self.status = status; self.output = output }
}

public typealias CommandExecutor = @Sendable (_ argv: [String], _ admin: Bool) async -> CommandResult

public enum SystemCommand {
    /// Exécution réelle : sans shell. L'élévation passe par la boîte de dialogue d'authentification standard de macOS.
    /// Fournisseur d'exécution privilégiée (assistant d'administration installé une fois). Renvoie nil s'il n'est pas actif :
    /// on retombe alors sur la fenêtre d'authentification de macOS.
    public nonisolated(unsafe) static var privilegedProvider: (@Sendable ([String]) async -> CommandResult?)?

    /// Transforme « tmutil … && tmutil … » (construit par TimeMachineSnapshots) en liste de commandes.
    static func splitSnapshotChain(_ argv: [String]) -> [[String]]? {
        guard argv.count == 3, argv[0] == "/bin/sh", argv[1] == "-c" else { return nil }
        let parts = argv[2].components(separatedBy: " && ").map { $0.split(separator: " ").map(String.init) }
        return parts.allSatisfy({ PrivilegedWhitelist.isAllowed($0) }) ? parts : nil
    }

    public static let live: CommandExecutor = { argv, admin in
        if admin, let provider = privilegedProvider {
            let commands = splitSnapshotChain(argv) ?? [argv]
            if commands.allSatisfy({ PrivilegedWhitelist.isAllowed($0) }) {
                var last: CommandResult?
                for c in commands {
                    guard let r = await provider(c) else { last = nil; break }
                    last = r
                    if r.status != 0 { return r }
                }
                if let last { return last }
            }
        }
        if admin {
            let quoted = argv.map { "'" + $0.replacingOccurrences(of: "'", with: "'\\''") + "'" }.joined(separator: " ")
            let escaped = quoted.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            return await run(["/usr/bin/osascript", "-e", "do shell script \"\(escaped)\" with administrator privileges"])
        }
        return await run(argv)
    }

    static func run(_ argv: [String]) async -> CommandResult {
        await withCheckedContinuation { cont in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: argv[0])
            p.arguments = Array(argv.dropFirst())
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = pipe
            p.terminationHandler = { proc in
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                cont.resume(returning: CommandResult(status: proc.terminationStatus,
                                                     output: String(data: data, encoding: .utf8) ?? ""))
            }
            do { try p.run() } catch {
                cont.resume(returning: CommandResult(status: -1, output: error.localizedDescription))
            }
        }
    }
}

public struct MaintenanceRunner: Sendable {
    let executor: CommandExecutor
    public init(executor: @escaping CommandExecutor = SystemCommand.live) { self.executor = executor }

    public func run(_ task: MaintenanceTask) async -> MaintenanceOutcome {
        for step in task.steps {
            let r = await executor(step, task.requiresAdmin)
            if r.status != 0 {
                let text = r.output.trimmingCharacters(in: .whitespacesAndNewlines)
                let cancelled = text.contains("-128") || text.localizedCaseInsensitiveContains("User canceled")
                return MaintenanceOutcome(taskID: task.id, success: false,
                                          message: cancelled ? "Authentification annulée." : (text.isEmpty ? "Échec (code \(r.status))." : text))
            }
        }
        return MaintenanceOutcome(taskID: task.id, success: true, message: "Terminé.")
    }
}

// MARK: - Éléments d'arrière-plan

public enum LaunchItemError: LocalizedError {
    case notManageable(String)
    public var errorDescription: String? {
        if case .notManageable(let m) = self { return m }
        return nil
    }
}

/// Désactive un élément de lancement. Utilisateur : arrêt via launchctl puis Corbeille. Système (/Library) : même chose
/// avec autorisation administrateur, le fichier étant déplacé dans un dossier de sauvegarde restaurable.
public struct LaunchItemManager: Sendable {
    let agentsDir: String
    let systemDirs: [String]
    let backupDir: URL
    let uid: UInt32
    let executor: CommandExecutor
    let mover: @Sendable (URL) throws -> URL?

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                uid: UInt32 = getuid(),
                systemDirs: [String] = ["/Library/LaunchAgents", "/Library/LaunchDaemons"],
                executor: @escaping CommandExecutor = SystemCommand.live,
                mover: (@Sendable (URL) throws -> URL?)? = nil) {
        self.agentsDir = home.appendingPathComponent("Library/LaunchAgents").resolvingSymlinksInPath().path
        self.systemDirs = systemDirs.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path }
        self.backupDir = home.appendingPathComponent("Library/Application Support/MacSpruce/DisabledLaunchItems")
        self.uid = uid
        self.executor = executor
        self.mover = mover ?? { url in
            var out: NSURL?
            try FileManager.default.trashItem(at: url, resultingItemURL: &out)
            return out as URL?
        }
    }

    static func validLabel(_ s: String) -> Bool {
        !s.isEmpty && s.range(of: "^[A-Za-z0-9._-]+$", options: .regularExpression) != nil
    }

    enum Kind { case user, systemAgent, systemDaemon }

    func classify(_ url: URL) -> Kind? {
        let parent = url.deletingLastPathComponent().resolvingSymlinksInPath().path
        if parent == agentsDir { return .user }
        guard let i = systemDirs.firstIndex(of: parent) else { return nil }
        return i == 0 ? .systemAgent : .systemDaemon
    }

    /// Un élément est gérable s'il est dans un dossier de lancement connu et n'appartient pas à Apple.
    public func check(_ item: PersistenceItem) throws -> URL {
        guard !item.label.hasPrefix("com.apple.") else { throw LaunchItemError.notManageable("Élément Apple protégé.") }
        guard Self.validLabel(item.label) else { throw LaunchItemError.notManageable("Identifiant inhabituel : refusé par prudence.") }
        let url = URL(fileURLWithPath: item.path)
        let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey])
        guard values?.isSymbolicLink != true, values?.isRegularFile == true, url.pathExtension == "plist" else {
            throw LaunchItemError.notManageable("Ce n'est pas un fichier .plist ordinaire.")
        }
        guard classify(url) != nil else { throw LaunchItemError.notManageable("Hors des dossiers de lancement connus.") }
        return url
    }

    /// Vrai si l'opération demandera l'autorisation administrateur.
    public func requiresAdmin(_ item: PersistenceItem) -> Bool { classify(URL(fileURLWithPath: item.path)).map { $0 != .user } ?? false }

    func domain(_ k: Kind) -> String { k == .systemDaemon ? "system" : "gui/\(uid)" }

    public func disable(_ item: PersistenceItem) async throws -> TrashRecord {
        let url = try check(item)
        let kind = classify(url) ?? .user
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map { Int64($0 ?? 0) } ?? 0
        if kind == .user {
            _ = await executor(["/bin/launchctl", "bootout", "\(domain(kind))/\(item.label)"], false) // ignoré s'il n'est pas chargé
            let trashed = try mover(url)
            return TrashRecord(originalPath: url.path, trashedPath: trashed?.path, size: size, category: nil)
        }
        try FileManager.default.createDirectory(at: backupDir, withIntermediateDirectories: true)
        var dest = backupDir.appendingPathComponent(url.lastPathComponent)
        if FileManager.default.fileExists(atPath: dest.path) {
            dest = backupDir.appendingPathComponent(UUID().uuidString.prefix(8) + "-" + url.lastPathComponent)
        }
        let script = "/bin/launchctl bootout \"$1\" >/dev/null 2>&1; /bin/mv -n \"$2\" \"$3\""
        let r = await executor(["/bin/sh", "-c", script, "sh", "\(domain(kind))/\(item.label)", url.path, dest.path], true)
        guard r.status == 0, !FileManager.default.fileExists(atPath: url.path) else {
            let t = r.output.trimmingCharacters(in: .whitespacesAndNewlines)
            throw LaunchItemError.notManageable(t.contains("-128") ? "Authentification annulée." : (t.isEmpty ? "Échec de la désactivation." : t))
        }
        return TrashRecord(originalPath: url.path, trashedPath: dest.path, size: size, category: nil)
    }

    public func restore(_ record: TrashRecord) async throws {
        let orig = URL(fileURLWithPath: record.originalPath)
        guard let kind = classify(orig) else { throw LaunchItemError.notManageable("Emplacement d'origine non reconnu.") }
        if kind == .user {
            try TrashService.restore(record)
            _ = await executor(["/bin/launchctl", "bootstrap", domain(kind), record.originalPath], false)
            return
        }
        guard let backup = record.trashedPath, URL(fileURLWithPath: backup).deletingLastPathComponent().path == backupDir.path,
              FileManager.default.fileExists(atPath: backup) else { throw LaunchItemError.notManageable("Sauvegarde introuvable.") }
        guard !FileManager.default.fileExists(atPath: orig.path) else { throw LaunchItemError.notManageable("Un élément existe déjà à l'emplacement d'origine.") }
        let script = "/bin/mv -n \"$1\" \"$2\" && /bin/launchctl bootstrap \"$3\" \"$2\""
        let r = await executor(["/bin/sh", "-c", script, "sh", backup, orig.path, domain(kind)], true)
        guard FileManager.default.fileExists(atPath: orig.path) else {
            throw LaunchItemError.notManageable(r.output.isEmpty ? "Restauration impossible." : r.output)
        }
    }
}
