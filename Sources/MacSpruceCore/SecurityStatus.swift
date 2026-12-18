import Foundation

/// État des protections natives de macOS (lecture seule). MacSpruce les complète, il ne les remplace pas.
public struct NativeProtectionStatus: Sendable, Equatable {
    public let gatekeeperEnabled: Bool?
    public let sipEnabled: Bool?
    public let xprotectVersion: String?
}

public struct PersistenceItem: Identifiable, Sendable, Hashable {
    public var id: String { path }
    public let path: String
    public let label: String
    public let program: String?
    public let scope: String
    public let programExists: Bool
}

public enum SecurityStatus {
    public static func native() async -> NativeProtectionStatus {
        async let gk = run("/usr/sbin/spctl", ["--status"])
        async let sip = run("/usr/bin/csrutil", ["status"])
        let gkOut = await gk, sipOut = await sip
        return NativeProtectionStatus(
            gatekeeperEnabled: gkOut.map { $0.contains("assessments enabled") },
            sipEnabled: sipOut.map { $0.contains("enabled") && !$0.contains("disabled") },
            xprotectVersion: xprotectVersion())
    }

    static func xprotectVersion() -> String? {
        let candidates = [
            "/Library/Apple/System/Library/CoreServices/XProtect.bundle/Contents/Info.plist",
            "/System/Library/CoreServices/XProtect.bundle/Contents/Info.plist"
        ]
        for path in candidates {
            if let d = NSDictionary(contentsOfFile: path), let v = d["CFBundleShortVersionString"] as? String { return v }
        }
        return nil
    }

    /// Inventaire en lecture seule des LaunchAgents / LaunchDaemons tiers.
    public static func persistenceItems(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [PersistenceItem] {
        let dirs: [(String, String)] = [
            (home.appendingPathComponent("Library/LaunchAgents").path, "Utilisateur"),
            ("/Library/LaunchAgents", "Tous les utilisateurs"),
            ("/Library/LaunchDaemons", "Système (daemon)")
        ]
        var items: [PersistenceItem] = []
        for (dir, scope) in dirs {
            guard let files = try? FileManager.default.contentsOfDirectory(atPath: dir) else { continue }
            for f in files where f.hasSuffix(".plist") {
                let path = (dir as NSString).appendingPathComponent(f)
                let plist = NSDictionary(contentsOfFile: path)
                let program = (plist?["Program"] as? String) ?? (plist?["ProgramArguments"] as? [String])?.first
                items.append(PersistenceItem(
                    path: path, label: plist?["Label"] as? String ?? f, program: program, scope: scope,
                    programExists: program.map { FileManager.default.fileExists(atPath: $0) } ?? false))
            }
        }
        return items.sorted { $0.label < $1.label }
    }

    /// Exécute un outil système en lecture seule (pas de shell, arguments fixes).
    static func run(_ tool: String, _ args: [String]) async -> String? {
        await withCheckedContinuation { cont in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: tool)
            p.arguments = args
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = pipe
            p.terminationHandler = { _ in
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                cont.resume(returning: String(data: data, encoding: .utf8)?.lowercased())
            }
            do { try p.run() } catch { cont.resume(returning: nil) }
        }
    }
}
