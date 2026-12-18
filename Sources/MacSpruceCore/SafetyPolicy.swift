import Foundation
import Darwin

public enum SafetyViolation: Error, Equatable, LocalizedError, Sendable {
    case invalidPath(String)
    case doesNotExist(String)
    case protectedLocation(String)
    case outsideAllowedRoots(String)
    case rootItself(String)
    case tooShallow(String)

    public var errorDescription: String? {
        switch self {
        case .invalidPath(let p): return "Chemin refusé (relatif ou contenant « .. ») : \(p)"
        case .doesNotExist(let p): return "L'élément n'existe plus : \(p)"
        case .protectedLocation(let p): return "Emplacement protégé, opération refusée : \(p)"
        case .outsideAllowedRoots(let p): return "Hors des emplacements autorisés : \(p)"
        case .rootItself(let p): return "Un dossier racine ne peut pas être supprimé : \(p)"
        case .tooShallow(let p): return "Dossier principal protégé : \(p)"
        }
    }
}

/// Règles qui décident si un élément peut être déplacé vers la Corbeille.
/// Toute vérification porte sur l'emplacement *réel* de l'élément (liens symboliques des dossiers parents résolus).
public struct SafetyPolicy: Sendable {
    public let home: String
    public let junkRoots: [String]
    public let protectedRoots: [String]

    /// Dossiers du domicile jamais touchés, quel que soit le contexte.
    static let protectedHomeSubpaths = [
        "Library/Keychains", "Library/Mobile Documents", "Library/CloudStorage", "Library/Mail",
        "Library/Messages", "Library/Photos", "Library/Application Support/MobileSync",
        "Library/Containers", "Library/Group Containers", "Library/Accounts", "Library/Cookies",
        "Library/Safari", "Library/Calendars", "Library/Preferences", "Library/Daemon Containers",
        ".ssh", ".gnupg"
    ]

    /// Emplacements système (en plus, tout ce qui est hors du domicile est refusé par les deux contextes).
    static let systemRoots = [
        "/System", "/bin", "/sbin", "/usr", "/private/var/db", "/private/etc", "/Library",
        "/Applications", "/Volumes", "/cores", "/opt", "/Users/Shared"
    ]

    public init(home: URL, junkRoots: [URL], additionalProtected: [URL] = []) {
        let h = SafetyPolicy.canonical(home.path)
        self.home = h
        self.junkRoots = junkRoots.map { SafetyPolicy.canonical($0.path) }
        let homeProtected = SafetyPolicy.protectedHomeSubpaths.map { (h as NSString).appendingPathComponent($0) }
        self.protectedRoots = SafetyPolicy.systemRoots + homeProtected + additionalProtected.map { SafetyPolicy.canonical($0.path) }
    }

    public static func standard(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                                temporaryDirectory: URL = URL(fileURLWithPath: NSTemporaryDirectory())) -> SafetyPolicy {
        let lib = home.appendingPathComponent("Library")
        return SafetyPolicy(home: home, junkRoots: [
            lib.appendingPathComponent("Caches"),
            lib.appendingPathComponent("Logs"),
            temporaryDirectory,
            lib.appendingPathComponent("Developer/Xcode/DerivedData"),
            lib.appendingPathComponent("Developer/Xcode/iOS DeviceSupport"),
            lib.appendingPathComponent("Developer/CoreSimulator/Caches")
        ])
    }

    /// Vérifie qu'un élément peut être déplacé vers la Corbeille. Renvoie son emplacement réel.
    @discardableResult
    public func validate(_ url: URL, context: SafetyContext) throws -> String {
        let raw = url.path
        guard url.isFileURL, raw.hasPrefix("/") else { throw SafetyViolation.invalidPath(raw) }
        let components = raw.split(separator: "/")
        guard !components.contains(where: { $0 == ".." || $0 == "." }) else { throw SafetyViolation.invalidPath(raw) }

        var st = stat()
        guard lstat(raw, &st) == 0 else { throw SafetyViolation.doesNotExist(raw) }

        let parent = (raw as NSString).deletingLastPathComponent
        guard let realParent = SafetyPolicy.realPath(parent) else { throw SafetyViolation.doesNotExist(parent) }
        let location = (realParent as NSString).appendingPathComponent((raw as NSString).lastPathComponent)

        if context == .uninstall { return try validateUninstall(location) }
        if context == .privacy { return try validatePrivacy(location, isFile: (st.st_mode & S_IFMT) == S_IFREG) }
        if context == .mailAttachments { return try validateMail(location, isFile: (st.st_mode & S_IFMT) == S_IFREG) }
        if isProtected(location) { throw SafetyViolation.protectedLocation(location) }

        switch context {
        case .junk:
            if junkRoots.contains(location) { throw SafetyViolation.rootItself(location) }
            guard junkRoots.contains(where: { SafetyPolicy.isStrictlyInside(location, $0) }) else {
                throw SafetyViolation.outsideAllowedRoots(location)
            }
        case .uninstall, .privacy, .mailAttachments: break
        case .userFiles:
            guard SafetyPolicy.isStrictlyInside(location, home) else { throw SafetyViolation.outsideAllowedRoots(location) }
            let relative = location.dropFirst(home.count + 1).split(separator: "/")
            if relative.count < 2 { throw SafetyViolation.tooShallow(location) }
            if relative.first == "Library" { throw SafetyViolation.protectedLocation(location) }
        }
        return location
    }

    /// Sous-dossiers de la Bibliothèque dans lesquels une application laisse des données (un élément de premier niveau à la fois).
    static let uninstallLibraryRoots = [
        "Application Support", "Caches", "Preferences", "Containers", "Group Containers", "Saved Application State",
        "Logs", "HTTPStorages", "WebKit", "Application Scripts", "LaunchAgents", "Cookies"
    ]

    /// Désinstallation : un .app directement dans /Applications ou ~/Applications (jamais une application Apple ni MacSpruce),
    /// ou un élément de premier niveau d'un des dossiers de la Bibliothèque ci-dessus.
    private func validateUninstall(_ location: String) throws -> String {
        let parent = (location as NSString).deletingLastPathComponent
        let name = (location as NSString).lastPathComponent
        let apps = (home as NSString).appendingPathComponent("Applications")
        if name.hasSuffix(".app") && (parent == "/Applications" || parent == apps) {
            let id = Bundle(path: location)?.bundleIdentifier?.lowercased() ?? ""
            if id.hasPrefix("com.apple.") || (!id.isEmpty && id == Bundle.main.bundleIdentifier?.lowercased()) {
                throw SafetyViolation.protectedLocation(location)
            }
            return location
        }
        let lib = (home as NSString).appendingPathComponent("Library")
        guard SafetyPolicy.uninstallLibraryRoots.contains(where: { (lib as NSString).appendingPathComponent($0) == parent }) else {
            throw SafetyViolation.outsideAllowedRoots(location)
        }
        return location
    }

    /// Confidentialité : un fichier d'historique ou de cookies précis, dans le dossier d'un navigateur connu.
    private func validatePrivacy(_ location: String, isFile: Bool) throws -> String {
        guard isFile else { throw SafetyViolation.outsideAllowedRoots(location) }
        let name = (location as NSString).lastPathComponent
        for r in PrivacyScanner.allowedRoots {
            let root = (home as NSString).appendingPathComponent(r)
            guard SafetyPolicy.isStrictlyInside(location, root) else { continue }
            if r.hasSuffix("com.apple.sharedfilelist") {
                if ["sfl2", "sfl3"].contains((name as NSString).pathExtension) { return location }
            } else if PrivacyScanner.allowedNames.contains(name) {
                return location
            }
        }
        throw SafetyViolation.outsideAllowedRoots(location)
    }

    /// Mail : un fichier dans « Mail Downloads », ou dans un dossier « Attachments » de ~/Library/Mail/V*.
    private func validateMail(_ location: String, isFile: Bool) throws -> String {
        guard isFile else { throw SafetyViolation.outsideAllowedRoots(location) }
        let downloads = (home as NSString).appendingPathComponent("Library/Containers/com.apple.mail/Data/Library/Mail Downloads")
        if SafetyPolicy.isStrictlyInside(location, downloads) { return location }
        let mail = (home as NSString).appendingPathComponent("Library/Mail")
        if SafetyPolicy.isStrictlyInside(location, mail) {
            let rel = location.dropFirst(mail.count + 1).split(separator: "/").map(String.init)
            if rel.first?.hasPrefix("V") == true, rel.dropLast().contains("Attachments") { return location }
        }
        throw SafetyViolation.outsideAllowedRoots(location)
    }

    /// Comparaison insensible à la casse (APFS par défaut) : plus stricte, donc plus sûre.
    /// Le chemin est testé tel quel puis résolu (liens symboliques) : protégé si l'une des deux formes l'est.
    public func isProtected(_ location: String) -> Bool {
        if isProtectedLiteral(location) { return true }
        if let resolved = SafetyPolicy.realPath(location), resolved != location { return isProtectedLiteral(resolved) }
        let viaAncestor = SafetyPolicy.resolvingExistingAncestor(location)
        return viaAncestor != location && isProtectedLiteral(viaAncestor)
    }

    /// Résout le plus proche ancêtre existant puis rajoute la partie restante du chemin.
    static func resolvingExistingAncestor(_ path: String) -> String {
        var head = path
        var tail: [String] = []
        while head != "/" && !head.isEmpty {
            if let rp = realPath(head) {
                return tail.reversed().reduce(rp) { ($0 as NSString).appendingPathComponent($1) }
            }
            tail.append((head as NSString).lastPathComponent)
            head = (head as NSString).deletingLastPathComponent
        }
        return path
    }

    private func isProtectedLiteral(_ location: String) -> Bool {
        let lower = location.lowercased()
        if lower == "/" || lower == home.lowercased() { return true }
        for root in protectedRoots {
            let r = root.lowercased()
            if lower == r || lower.hasPrefix(r + "/") { return true }
        }
        for c in lower.split(separator: "/") {
            if c.hasSuffix(".photoslibrary") || c == "backups.backupdb" || c.hasSuffix(".backupbundle") {
                return true
            }
        }
        return false
    }

    static func isStrictlyInside(_ path: String, _ root: String) -> Bool {
        path.hasPrefix(root.hasSuffix("/") ? root : root + "/")
    }

    static func canonical(_ path: String) -> String {
        realPath(path) ?? path
    }

    static func realPath(_ path: String) -> String? {
        guard let r = Darwin.realpath(path, nil) else { return nil }
        defer { free(r) }
        return String(cString: r)
    }
}
