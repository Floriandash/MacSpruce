import Foundation

public enum FileSizer {
    /// Dossiers dont l'accès déclenche des demandes d'autorisation macOS (données d'autres apps) : ignorés.
    static let skippedDirectoryNames: Set<String> = ["Containers", "Group Containers", "Daemon Containers"]

    static let keys: Set<URLResourceKey> = [
        .isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey
    ]

    /// Taille réellement occupée sur le disque. Ne suit jamais les liens symboliques. Annulable.
    public static func allocatedSize(of url: URL) throws -> Int64 {
        let values = try url.resourceValues(forKeys: keys)
        if values.isSymbolicLink == true { return 0 }
        if values.isDirectory != true {
            return Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
        }
        guard let enumerator = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: Array(keys), options: [], errorHandler: { _, _ in true }
        ) else { return 0 }

        var total: Int64 = 0
        var count = 0
        while let next = enumerator.nextObject() as? URL {
            count += 1
            if count % 256 == 0 { try Task.checkCancellation() }
            guard let v = try? next.resourceValues(forKeys: keys) else { continue }
            if v.isDirectory == true {
                if skippedDirectoryNames.contains(next.lastPathComponent) { enumerator.skipDescendants() }
                continue
            }
            if v.isRegularFile == true {
                total += Int64(v.totalFileAllocatedSize ?? v.fileAllocatedSize ?? 0)
            }
        }
        return total
    }
}
