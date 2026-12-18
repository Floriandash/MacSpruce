import Foundation

/// Test de débit avec l'outil intégré à macOS (`networkQuality`). N'est lancé qu'à la demande de l'utilisateur.
public enum SpeedTest {
    public struct Result: Sendable, Equatable { public let down: Double; public let up: Double }   // bits par seconde

    public static func parse(_ data: Data) -> Result? {
        guard let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let d = (j["dl_throughput"] as? NSNumber)?.doubleValue, let u = (j["ul_throughput"] as? NSNumber)?.doubleValue else { return nil }
        return Result(down: d, up: u)
    }

    public static func run() async -> Result? {
        await Task.detached(priority: .utility) {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/networkQuality")
            p.arguments = ["-c", "-s"]
            let o = Pipe()
            p.standardOutput = o; p.standardError = FileHandle.nullDevice
            guard (try? p.run()) != nil else { return nil }
            let data = o.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            return parse(data)
        }.value
    }

    public static func format(_ bitsPerSecond: Double) -> String { String(format: "%.0f Mb/s", bitsPerSecond / 1_000_000) }
}
