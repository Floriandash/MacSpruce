import Foundation

/// Appareil Bluetooth actuellement connecté (lecture seule, via system_profiler).
public struct ConnectedDevice: Identifiable, Hashable, Sendable {
    public var id: String { name }
    public let name: String
    /// Niveau de batterie en %, si l'appareil le communique (pour un casque : le plus bas des éléments).
    public let battery: Int?
    public init(name: String, battery: Int?) { self.name = name; self.battery = battery }
}

public enum BluetoothDevices {
    public static func parse(_ data: Data) -> [ConnectedDevice] {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let blocks = root["SPBluetoothDataType"] as? [[String: Any]] else { return [] }
        var out: [ConnectedDevice] = []
        for block in blocks {
            for entry in (block["device_connected"] as? [[String: Any]]) ?? [] {
                for (name, v) in entry {
                    let info = v as? [String: Any] ?? [:]
                    let levels = ["device_batteryLevelMain", "device_batteryLevelLeft", "device_batteryLevelRight", "device_batteryLevel"]
                        .compactMap { info[$0] as? String }
                        .compactMap { Int($0.filter(\.isNumber)) }
                    out.append(ConnectedDevice(name: name, battery: levels.min()))
                }
            }
        }
        return out.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    public static func read() async -> [ConnectedDevice] {
        await Task.detached(priority: .utility) {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
            p.arguments = ["SPBluetoothDataType", "-json"]
            let o = Pipe()
            p.standardOutput = o; p.standardError = FileHandle.nullDevice
            do { try p.run() } catch { return [] }
            let data = o.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            return parse(data)
        }.value
    }
}
