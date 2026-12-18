import Foundation

/// Démon ClamAV (clamd) privé à MacSpruce : les signatures sont chargées une seule fois, puis réutilisées par plusieurs analyses.
/// Il tourne sous le compte de l'utilisateur, écoute sur un socket local de MacSpruce, et s'arrête seul après un temps d'inactivité.
public final class ClamDaemon: @unchecked Sendable {
    public static let shared = ClamDaemon()
    public static let idleSeconds: UInt64 = 20 * 60

    private let lock = NSLock()
    private var process: Process?
    private var configKey = ""
    private var starting: Task<Bool, Never>?
    private var idle: Task<Void, Never>?

    static var runDirectory: URL { ClamAVPaths.supportDirectory.appendingPathComponent("run", isDirectory: true) }
    public static var configURL: URL { runDirectory.appendingPathComponent("clamd.conf") }
    static var socketURL: URL { runDirectory.appendingPathComponent("clamd.sock") }
    static var pidURL: URL { runDirectory.appendingPathComponent("clamd.pid") }

    static func configuration(database: URL, scanArchives: Bool, threads: Int) -> String {
        """
        DatabaseDirectory \(database.path)
        LocalSocket \(socketURL.path)
        Foreground yes
        FixStaleSocket yes
        MaxThreads \(threads)
        MaxFileSize 200M
        MaxScanSize 400M
        MaxRecursion 8
        ScanArchive \(scanArchives ? "yes" : "no")
        FollowDirectorySymlinks no
        FollowFileSymlinks no
        """
    }

    public var isRunning: Bool { lock.lock(); defer { lock.unlock() }; return process?.isRunning == true }

    /// Démarre le démon (ou réutilise celui qui tourne). Renvoie false s'il est inutilisable : l'appelant se rabat alors sur clamscan.
    public func ensure(_ inst: ClamAVInstallation, database: URL, scanArchives: Bool) async -> Bool {
        guard let clamd = inst.clamd, let client = inst.clamdscan else { return false }
        let key = "\(database.path)|\(scanArchives)|\(ClamAVPaths.signatureDate(in: database)?.timeIntervalSince1970 ?? 0)"
        let (reuse, pending, old): (Bool, Task<Bool, Never>?, Process?) = locked {
            if let p = process, p.isRunning, configKey == key { return (true, starting, nil) }
            let o = process; process = nil
            return (false, nil, o)
        }
        if reuse {
            if let pending { return await pending.value }
            scheduleIdle()
            return true
        }
        if let old, old.isRunning { old.terminate(); old.waitUntilExit() }
        Self.killStale()

        let fm = FileManager.default
        do {
            try fm.createDirectory(at: Self.runDirectory, withIntermediateDirectories: true)
            try Self.configuration(database: database, scanArchives: scanArchives,
                                   threads: max(2, min(8, ProcessInfo.processInfo.activeProcessorCount)))
                .write(to: Self.configURL, atomically: true, encoding: .utf8)
        } catch { return false }

        let p = Process()
        p.executableURL = clamd
        p.arguments = ["--config-file=\(Self.configURL.path)"]
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return false }
        try? "\(p.processIdentifier)".write(to: Self.pidURL, atomically: true, encoding: .utf8)

        let t = Task<Bool, Never> { await Self.waitUntilReady(client: client, process: p) }
        locked { process = p; configKey = key; starting = t }
        let ok = await t.value
        locked { starting = nil }
        if !ok { stop() } else { scheduleIdle() }
        return ok
    }

    static func waitUntilReady(client: URL, process: Process) async -> Bool {
        for _ in 0..<120 {   // jusqu'à ~4 minutes pour charger les signatures
            if Task.isCancelled || !process.isRunning { return false }
            if let r = try? await ProcessRunner.run(client, ["--config-file=\(configURL.path)", "--ping", "1"]), r.status == 0 { return true }
            try? await Task.sleep(nanoseconds: 2_000_000_000)
        }
        return false
    }

    private func locked<T>(_ body: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return body() }

    private func scheduleIdle() {
        let t = Task.detached { [weak self] in
            try? await Task.sleep(nanoseconds: Self.idleSeconds * 1_000_000_000)
            if !Task.isCancelled { self?.stop() }
        }
        locked { idle?.cancel(); idle = t }
    }

    /// Arrête le démon (fin d'inactivité, mise à jour des signatures, fermeture de l'application).
    public func stop() {
        lock.lock()
        let p = process; process = nil; idle?.cancel(); idle = nil; starting = nil
        lock.unlock()
        if let p, p.isRunning { p.terminate() }
        try? FileManager.default.removeItem(at: Self.socketURL)
        try? FileManager.default.removeItem(at: Self.pidURL)
    }

    /// Termine un clamd de MacSpruce resté actif après une fermeture brutale (reconnu à son fichier de configuration).
    static func killStale() {
        guard let s = try? String(contentsOf: pidURL, encoding: .utf8), let pid = Int32(s.trimmingCharacters(in: .whitespacesAndNewlines)), pid > 1 else { return }
        let ps = Process()
        ps.executableURL = URL(fileURLWithPath: "/bin/ps")
        ps.arguments = ["-p", "\(pid)", "-o", "command="]
        let out = Pipe()
        ps.standardOutput = out; ps.standardError = FileHandle.nullDevice
        guard (try? ps.run()) != nil else { return }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        ps.waitUntilExit()
        if String(decoding: data, as: UTF8.self).contains(configURL.path) { kill(pid, SIGTERM) }
    }
}
