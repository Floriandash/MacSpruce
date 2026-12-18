import Foundation

/// Docker et simulateurs Xcode : actions sûres uniquement (jamais les volumes Docker).
public enum DockerTool {
    public struct Row: Identifiable, Hashable, Sendable {
        public var id: String { type }
        public let type: String, total: String, active: String, size: String, reclaimable: String
    }
    public enum Prune: String, CaseIterable, Sendable {
        case buildCache, danglingImages, stoppedContainers
        public var args: [String] {
            switch self {
            case .buildCache: return ["builder", "prune", "-f"]
            case .danglingImages: return ["image", "prune", "-f"]
            case .stoppedContainers: return ["container", "prune", "-f"]
            }
        }
        public var title: String {
            switch self { case .buildCache: return "Cache de build"; case .danglingImages: return "Images orphelines"; case .stoppedContainers: return "Conteneurs arrêtés" }
        }
        public var detail: String {
            switch self {
            case .buildCache: return "Couches intermédiaires de « docker build ». Reconstruites au prochain build."
            case .danglingImages: return "Images sans nom ni conteneur (« <none> »). Les images utilisées sont conservées."
            case .stoppedContainers: return "Conteneurs arrêtés. Leurs volumes ne sont pas supprimés."
            }
        }
    }

    public static func locate() -> String? {
        ["/usr/local/bin/docker", "/opt/homebrew/bin/docker", "/Applications/Docker.app/Contents/Resources/bin/docker"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static func run(_ exe: String, _ args: [String]) -> (status: Int32, out: String) {
        let p = Process(); p.executableURL = URL(fileURLWithPath: exe); p.arguments = args
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = pipe
        do { try p.run() } catch { return (-1, error.localizedDescription) }
        let d = pipe.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
        return (p.terminationStatus, String(decoding: d, as: UTF8.self))
    }

    public static func parseDF(_ text: String) -> [Row] {
        text.split(separator: "\n").compactMap { line in
            guard let d = line.data(using: .utf8), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return nil }
            func s(_ k: String) -> String { (o[k] as? String) ?? (o[k].map { "\($0)" } ?? "") }
            let type = s("Type"); guard !type.isEmpty else { return nil }
            return Row(type: type, total: s("TotalCount"), active: s("Active"), size: s("Size"), reclaimable: s("Reclaimable"))
        }
    }

    public static func usage() -> Result<[Row], ToolError> {
        guard let docker = locate() else { return .failure(ToolError("Docker n'est pas installé sur ce Mac.")) }
        let r = run(docker, ["system", "df", "--format", "{{json .}}"])
        if r.status != 0 { return .failure(ToolError("Docker ne répond pas (le moteur est-il démarré ?).")) }
        return .success(parseDF(r.out))
    }

    public static func prune(_ k: Prune) -> Result<String, ToolError> {
        guard let docker = locate() else { return .failure(ToolError("Docker n'est pas installé.")) }
        let r = run(docker, k.args)
        if r.status != 0 { return .failure(ToolError(r.out.trimmingCharacters(in: .whitespacesAndNewlines))) }
        let last = r.out.split(separator: "\n").last.map(String.init) ?? "Terminé."
        return .success(last)
    }
}

public struct ToolError: Error, LocalizedError, Sendable {
    public let message: String
    public init(_ m: String) { message = m }
    public var errorDescription: String? { message }
}

public enum SimulatorTool {
    public static var devicesFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Developer/CoreSimulator/Devices")
    }
    public static func size() -> Int64 { (try? FileSizer.allocatedSize(of: devicesFolder)) ?? 0 }
    public static func available() -> Bool { FileManager.default.isExecutableFile(atPath: "/usr/bin/xcrun") && FileManager.default.fileExists(atPath: devicesFolder.path) }

    /// Supprime les simulateurs devenus inutilisables (runtimes disparus).
    public static func deleteUnavailable() -> Result<String, ToolError> {
        let r = DockerTool.run("/usr/bin/xcrun", ["simctl", "delete", "unavailable"])
        return r.status == 0 ? .success("Simulateurs inutilisables supprimés.") : .failure(ToolError(r.out.trimmingCharacters(in: .whitespacesAndNewlines)))
    }
}
