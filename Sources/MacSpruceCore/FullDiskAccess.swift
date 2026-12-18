import Foundation

/// Détection de l'« Accès complet au disque » (lecture d'un fichier protégé par TCC, rien n'est modifié).
public enum FullDiskAccess {
    public static let settingsURL = "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"

    public static func isGranted(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Bool {
        let probes = [
            "/Library/Application Support/com.apple.TCC/TCC.db",
            home.appendingPathComponent("Library/Safari/Bookmarks.plist").path,
            home.appendingPathComponent("Library/Mail").path
        ]
        for p in probes where FileManager.default.fileExists(atPath: p) {
            if let h = FileHandle(forReadingAtPath: p) { try? h.close(); return true }
            if (try? FileManager.default.contentsOfDirectory(atPath: p)) != nil { return true }
            return false
        }
        return false
    }
}
