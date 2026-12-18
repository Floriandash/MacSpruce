import Foundation
import Darwin

public struct ProcessSample: Identifiable, Sendable, Equatable {
    public var id: Int32 { pid }
    public let pid: Int32
    public let name: String
    public let residentBytes: UInt64
    public let cpuFraction: Double
}

/// Échantillonne les processus via libproc (lecture seule : aucun processus n'est jamais arrêté).
public final class ProcessMonitor: @unchecked Sendable {
    private var lastCPU: [Int32: Double] = [:]
    private var lastTime: UInt64 = 0
    private let lock = NSLock()
    private static let timebase: mach_timebase_info_data_t = {
        var t = mach_timebase_info_data_t(); mach_timebase_info(&t); return t
    }()

    public init() {}

    private static func ns(_ ticks: UInt64) -> Double {
        Double(ticks) * Double(timebase.numer) / Double(timebase.denom)
    }

    public func sample(limit: Int = 12) -> [ProcessSample] {
        lock.lock(); defer { lock.unlock() }
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var pids = [Int32](repeating: 0, count: Int(count) + 32)
        let n = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<Int32>.size))
        guard n > 0 else { return [] }

        let now = mach_absolute_time()
        let elapsed = Self.ns(now &- lastTime)
        var cpuNow: [Int32: Double] = [:]
        var result: [ProcessSample] = []

        for pid in pids.prefix(Int(n)) where pid > 0 {
            var info = proc_taskinfo()
            let size = Int32(MemoryLayout<proc_taskinfo>.size)
            guard proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &info, size) == size else { continue }
            let totalNs = Self.ns(info.pti_total_user + info.pti_total_system)
            cpuNow[pid] = totalNs
            var cpu = 0.0
            if lastTime != 0, let prev = lastCPU[pid], elapsed > 0 {
                cpu = max(0, (totalNs - prev) / elapsed)
            }
            result.append(ProcessSample(pid: pid, name: Self.name(of: pid),
                                        residentBytes: info.pti_resident_size, cpuFraction: cpu))
        }
        lastCPU = cpuNow
        lastTime = now
        return Array(result.sorted {
            $0.cpuFraction != $1.cpuFraction ? $0.cpuFraction > $1.cpuFraction : $0.residentBytes > $1.residentBytes
        }.prefix(limit))
    }

    static func name(of pid: Int32) -> String {
        var buf = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        if proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 {
            let path = String(cString: buf)
            if let r = path.range(of: ".app/") {
                return (String(path[..<r.lowerBound]) as NSString).lastPathComponent
            }
            return (path as NSString).lastPathComponent
        }
        var nameBuf = [CChar](repeating: 0, count: 256)
        proc_name(pid, &nameBuf, UInt32(nameBuf.count))
        return String(cString: nameBuf)
    }
}
