import Foundation
import Darwin
import IOKit.ps

public struct DiskInfo: Sendable, Equatable {
    public let volumeName: String
    public let total: Int64
    public let available: Int64
    public var used: Int64 { max(0, total - available) }
    public var usedFraction: Double { total > 0 ? Double(used) / Double(total) : 0 }
}

public struct MemoryInfo: Sendable, Equatable {
    public let total: UInt64
    public let used: UInt64
    public let compressed: UInt64
    public let wired: UInt64
    /// Approximation de la « pression » : (app + câblée + compressée) / total.
    public var pressure: Double { total > 0 ? Double(used) / Double(total) : 0 }
}

public struct BatteryInfo: Sendable, Equatable {
    public let percent: Int
    public let isCharging: Bool
    public let isPluggedIn: Bool
    public let timeRemainingMinutes: Int?
}

public struct NetworkCounters: Sendable, Equatable {
    public let bytesIn: UInt64
    public let bytesOut: UInt64
}

public struct CPUTicks: Sendable, Equatable {
    let user: UInt64, system: UInt64, idle: UInt64, nice: UInt64
}

/// Lecture des métriques système via les API publiques (Mach, IOKit, getifaddrs). Aucune donnée simulée.
public enum SystemMetrics {
    public static func disk(for url: URL = URL(fileURLWithPath: "/")) -> DiskInfo? {
        let keys: Set<URLResourceKey> = [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey,
                                         .volumeAvailableCapacityKey, .volumeLocalizedNameKey]
        guard let v = try? url.resourceValues(forKeys: keys), let total = v.volumeTotalCapacity else { return nil }
        let available = v.volumeAvailableCapacityForImportantUsage ?? Int64(v.volumeAvailableCapacity ?? 0)
        return DiskInfo(volumeName: v.volumeLocalizedName ?? "Disque", total: Int64(total), available: available)
    }

    public static func memory() -> MemoryInfo? {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return nil }
        let page = UInt64(vm_kernel_page_size)
        let total = ProcessInfo.processInfo.physicalMemory
        let app = (UInt64(stats.internal_page_count) - UInt64(stats.purgeable_count)) * page
        let wired = UInt64(stats.wire_count) * page
        let compressed = UInt64(stats.compressor_page_count) * page
        return MemoryInfo(total: total, used: min(total, app + wired + compressed), compressed: compressed, wired: wired)
    }

    public static func cpuTicks() -> CPUTicks? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return nil }
        return CPUTicks(user: UInt64(info.cpu_ticks.0), system: UInt64(info.cpu_ticks.1),
                        idle: UInt64(info.cpu_ticks.2), nice: UInt64(info.cpu_ticks.3))
    }

    /// Charge CPU globale entre deux relevés (0...1).
    public static func cpuUsage(from a: CPUTicks, to b: CPUTicks) -> Double {
        let busy = Double((b.user &- a.user) &+ (b.system &- a.system) &+ (b.nice &- a.nice))
        let idle = Double(b.idle &- a.idle)
        return busy + idle > 0 ? busy / (busy + idle) : 0
    }

    public static func battery() -> BatteryInfo? {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for ps in list {
            guard let d = IOPSGetPowerSourceDescription(blob, ps)?.takeUnretainedValue() as? [String: Any],
                  (d[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType else { continue }
            let cur = d[kIOPSCurrentCapacityKey] as? Int ?? 0
            let max = d[kIOPSMaxCapacityKey] as? Int ?? 100
            let tte = d[kIOPSTimeToEmptyKey] as? Int
            return BatteryInfo(percent: max > 0 ? cur * 100 / max : cur,
                               isCharging: d[kIOPSIsChargingKey] as? Bool ?? false,
                               isPluggedIn: (d[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue,
                               timeRemainingMinutes: (tte ?? -1) > 0 ? tte : nil)
        }
        return nil
    }

    public static func networkCounters() -> NetworkCounters? {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return nil }
        defer { freeifaddrs(head) }
        var inB: UInt64 = 0, outB: UInt64 = 0
        var cur: UnsafeMutablePointer<ifaddrs>? = first
        while let p = cur {
            let ifa = p.pointee
            if let addr = ifa.ifa_addr, addr.pointee.sa_family == UInt8(AF_LINK), let data = ifa.ifa_data {
                let name = String(cString: ifa.ifa_name)
                if !name.hasPrefix("lo") {
                    let d = data.assumingMemoryBound(to: if_data.self).pointee
                    inB += UInt64(d.ifi_ibytes)
                    outB += UInt64(d.ifi_obytes)
                }
            }
            cur = ifa.ifa_next
        }
        return NetworkCounters(bytesIn: inB, bytesOut: outB)
    }

    public static var modelName: String {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        guard size > 0 else { return "Mac" }
        var buf = [CChar](repeating: 0, count: size)
        sysctlbyname("hw.model", &buf, &size, nil, 0)
        let id = String(cString: buf)
        if id.hasPrefix("MacBookPro") { return "MacBook Pro" }
        if id.hasPrefix("MacBookAir") { return "MacBook Air" }
        if id.hasPrefix("Macmini") { return "Mac mini" }
        if id.hasPrefix("iMac") { return "iMac" }
        if id.hasPrefix("MacPro") { return "Mac Pro" }
        if id.hasPrefix("Mac") { return "Mac (\(id))" }
        return id
    }

    public static var uptime: TimeInterval { ProcessInfo.processInfo.systemUptime }
}
