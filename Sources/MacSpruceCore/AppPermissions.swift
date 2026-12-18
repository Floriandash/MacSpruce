import Foundation

/// Autorisation de confidentialité (TCC) accordée à une application.
public struct PermissionGrant: Identifiable, Sendable, Hashable {
    public var id: String { service + "|" + client }
    public let service: String     // ex. kTCCServiceCamera
    public let client: String      // identifiant de l'application (ou chemin pour un outil)
    public var serviceName: String { AppPermissions.name(for: service) }
    /// Nom attendu par `tccutil reset` (kTCCServiceCamera -> Camera).
    public var tccutilName: String { service.hasPrefix("kTCCService") ? String(service.dropFirst("kTCCService".count)) : service }
    public init(service: String, client: String) { self.service = service; self.client = client }
}

/// Lecture des autorisations TCC accordées (base utilisateur, nécessite l'accès complet au disque) et réinitialisation via `tccutil`.
public enum AppPermissions {
    static let names: [String: String] = [
        "kTCCServiceCamera": "Caméra", "kTCCServiceMicrophone": "Microphone", "kTCCServiceScreenCapture": "Enregistrement de l'écran",
        "kTCCServiceSystemPolicyAllFiles": "Accès complet au disque", "kTCCServiceAccessibility": "Accessibilité",
        "kTCCServiceListenEvent": "Surveillance de la saisie", "kTCCServicePostEvent": "Envoi d'événements clavier",
        "kTCCServiceAddressBook": "Contacts", "kTCCServiceCalendar": "Calendriers", "kTCCServiceReminders": "Rappels",
        "kTCCServicePhotos": "Photos", "kTCCServiceSystemPolicyDocumentsFolder": "Dossier Documents",
        "kTCCServiceSystemPolicyDownloadsFolder": "Dossier Téléchargements", "kTCCServiceSystemPolicyDesktopFolder": "Dossier Bureau",
        "kTCCServiceAppleEvents": "Automatisation d'autres applications", "kTCCServiceSystemPolicyRemovableVolumes": "Volumes amovibles",
        "kTCCServiceSystemPolicyNetworkVolumes": "Volumes réseau", "kTCCServiceMediaLibrary": "Médiathèque",
    ]

    public static func name(for service: String) -> String {
        names[service] ?? service.replacingOccurrences(of: "kTCCService", with: "")
    }

    public static func defaultDatabase() -> URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/com.apple.TCC/TCC.db")
    }

    /// Lignes « service|client » de la requête sqlite3.
    public static func parse(_ output: String) -> [PermissionGrant] {
        output.components(separatedBy: "\n").compactMap { line in
            let parts = line.components(separatedBy: "|")
            guard parts.count >= 2, parts[0].hasPrefix("kTCCService"), !parts[1].isEmpty else { return nil }
            return PermissionGrant(service: parts[0], client: parts[1])
        }
    }

    public struct LoadResult: Sendable { public let grants: [PermissionGrant]; public let error: String? }

    public static func load(database: URL = defaultDatabase()) -> LoadResult {
        guard FileManager.default.isReadableFile(atPath: database.path) else {
            return LoadResult(grants: [], error: "La base des autorisations n'est pas lisible : accordez l'accès complet au disque à MacSpruce.")
        }
        let (out, err, status) = ScriptRuleEngine.runFull("/usr/bin/sqlite3",
            ["-readonly", "-separator", "|", database.path,
             "select service, client from access where client_type = 0 and auth_value = 2 order by service, client;"])
        guard status == 0 else { return LoadResult(grants: [], error: "Lecture impossible : \(err.prefix(200))") }
        return LoadResult(grants: parse(out), error: nil)
    }

    public static func reset(_ grant: PermissionGrant, executor: ((String, [String]) -> (String, String, Int32))? = nil) -> Bool {
        (executor ?? ScriptRuleEngine.runFull)("/usr/bin/tccutil", ["reset", grant.tccutilName, grant.client]).2 == 0
    }
}
