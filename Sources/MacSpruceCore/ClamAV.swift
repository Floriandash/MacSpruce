import Foundation

// ClamAV (GPLv2) est utilisé comme programme externe, piloté en ligne de commande : MacSpruce ne lie pas libclamav.

public enum ClamAVError: Error, LocalizedError, Sendable {
    case notInstalled, noSignatures, noFreshclam
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .notInstalled: return "ClamAV n'est pas installé."
        case .noSignatures: return "Les signatures de virus ne sont pas encore téléchargées."
        case .noFreshclam: return "L'outil de mise à jour (freshclam) est introuvable."
        case .failed(let s): return s.isEmpty ? "ClamAV a échoué." : s
        }
    }
}

public struct ClamAVInstallation: Sendable, Equatable {
    public let clamscan: URL
    public let freshclam: URL?
    public let version: String
    /// Démon et client (optionnels) : chargent les signatures une seule fois.
    public var clamd: URL?
    public var clamdscan: URL?
    public init(clamscan: URL, freshclam: URL?, version: String, clamd: URL? = nil, clamdscan: URL? = nil) {
        self.clamscan = clamscan
        self.freshclam = freshclam
        self.version = version
        self.clamd = clamd
        self.clamdscan = clamdscan
    }
}

final class LineSink: @unchecked Sendable {
    private let lock = NSLock()
    private var tail: [String] = []
    private let onLine: (@Sendable (String) -> Void)?
    init(_ onLine: (@Sendable (String) -> Void)?) { self.onLine = onLine }
    func add(_ line: String) {
        lock.lock()
        tail.append(line)
        if tail.count > 40 { tail.removeFirst() }
        lock.unlock()
        onLine?(line)
    }
    var text: String { lock.lock(); defer { lock.unlock() }; return tail.joined(separator: "\n") }
}

/// Lance un programme (sans shell), lit sa sortie ligne à ligne et l'arrête si la tâche est annulée.
public enum ProcessRunner {
    public static func run(_ executable: URL, _ arguments: [String],
                           onLine: (@Sendable (String) -> Void)? = nil) async throws -> (status: Int32, output: String) {
        try Task.checkCancellation()
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice
        let sink = LineSink(onLine)
        let reader = Task.detached {
            do { for try await line in pipe.fileHandleForReading.bytes.lines { sink.add(line) } } catch {}
        }
        let status: Int32 = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Int32, Error>) in
                process.terminationHandler = { cont.resume(returning: $0.terminationStatus) }
                do {
                    try process.run()
                    try? pipe.fileHandleForWriting.close()
                } catch {
                    try? pipe.fileHandleForWriting.close()
                    cont.resume(throwing: error)
                }
            }
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
        await reader.value
        try Task.checkCancellation()
        return (status, sink.text)
    }
}

public enum ClamAVPaths {
    public static var supportDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MacSpruce")
    }
    public static var databaseDirectory: URL { supportDirectory.appendingPathComponent("clamav") }
    public static var quarantineDirectory: URL { supportDirectory.appendingPathComponent("Quarantine") }

    static let signatureFiles = ["daily.cvd", "daily.cld", "main.cvd", "main.cld"]

    public static func hasSignatures(in dir: URL = databaseDirectory) -> Bool {
        let fm = FileManager.default
        let hasMain = ["main.cvd", "main.cld"].contains { fm.fileExists(atPath: dir.appendingPathComponent($0).path) }
        let hasDaily = ["daily.cvd", "daily.cld"].contains { fm.fileExists(atPath: dir.appendingPathComponent($0).path) }
        return hasMain && hasDaily
    }

    public static func signatureDate(in dir: URL = databaseDirectory) -> Date? {
        signatureFiles.compactMap {
            try? dir.appendingPathComponent($0).resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        }.max()
    }
}

public enum ClamAVLocator {
    public static var defaultDirectories: [String] {
        let path = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
        return ManagedTools.binDirectories + ["/opt/homebrew/bin", "/opt/homebrew/sbin", "/usr/local/bin", "/usr/local/sbin", "/opt/local/bin", "/usr/bin"] + path
    }

    public static func locate(searchDirectories: [String] = defaultDirectories) async -> ClamAVInstallation? {
        let fm = FileManager.default
        func find(_ name: String) -> URL? {
            for d in searchDirectories {
                let p = (d as NSString).appendingPathComponent(name)
                if fm.isExecutableFile(atPath: p) { return URL(fileURLWithPath: p) }
            }
            return nil
        }
        guard let scan = find("clamscan") else { return nil }
        let out = try? await ProcessRunner.run(scan, ["--version"])
        let version = out?.output.split(separator: "\n").first.map(String.init) ?? "ClamAV"
        return ClamAVInstallation(clamscan: scan, freshclam: find("freshclam"), version: version, clamd: find("clamd"), clamdscan: find("clamdscan"))
    }

    /// Met à jour les signatures dans le dossier de MacSpruce (réseau : uniquement sur demande de l'utilisateur).
    public static func updateSignatures(_ installation: ClamAVInstallation,
                                        databaseDirectory: URL = ClamAVPaths.databaseDirectory) async throws -> String {
        guard let fresh = installation.freshclam else { throw ClamAVError.noFreshclam }
        let fm = FileManager.default
        try fm.createDirectory(at: databaseDirectory, withIntermediateDirectories: true)
        let conf = databaseDirectory.appendingPathComponent("freshclam.conf")
        try "DatabaseDirectory \(databaseDirectory.path)\nDatabaseMirror database.clamav.net\n"
            .write(to: conf, atomically: true, encoding: .utf8)
        let r = try await ProcessRunner.run(fresh, ["--config-file=\(conf.path)", "--datadir=\(databaseDirectory.path)"])
        ClamDaemon.shared.stop()   // il rechargera les nouvelles signatures au prochain besoin
        guard r.status == 0 else { throw ClamAVError.failed("Mise à jour impossible :\n" + r.output) }
        return r.output
    }
}

public struct MalwareDetection: Codable, Hashable, Sendable {
    public let path: String
    public let signature: String
}

public struct MalwareScanSummary: Sendable {
    public let scanned: Int
    public let errors: Int
    public let detections: [MalwareDetection]
    public let duration: TimeInterval
    /// Fichiers ignorés car inchangés depuis une analyse précédente sans menace.
    public var unchanged = 0
}

final class ScanAccumulator: @unchecked Sendable {
    private let lock = NSLock()
    private(set) var scanned = 0
    private(set) var errors = 0
    private(set) var detections: [MalwareDetection] = []
    var trackClean = false
    private var clean: [String] = []
    var cleanPaths: [String] { lock.lock(); defer { lock.unlock() }; return clean }

    /// Renvoie (fichiers analysés, fichier courant) quand il faut notifier la progression.
    func handle(_ line: String) -> (Int, String)? {
        lock.lock(); defer { lock.unlock() }
        if line.hasSuffix(" FOUND"), let r = line.range(of: ": ", options: .backwards) {
            let sig = String(line[r.upperBound...].dropLast(6))
            detections.append(MalwareDetection(path: String(line[..<r.lowerBound]), signature: sig))
            scanned += 1
            return (scanned, String(line[..<r.lowerBound]))
        }
        if line.hasSuffix(": OK") {
            scanned += 1
            if trackClean { clean.append(String(line.dropLast(4))) }
            return scanned % 25 == 0 ? (scanned, String(line.dropLast(4))) : nil
        }
        if line.hasSuffix(" ERROR") { errors += 1 }
        return nil
    }
}

/// Réglages d'une analyse (limites de taille, exclusions, parallélisme).
public struct ScanOptions: Sendable, Equatable {
    public var maxFileSizeMB = 200
    public var maxScanSizeMB = 400
    public var maxRecursion = 8
    public var scanArchives = true
    public var excludeDirRegexes: [String] = []
    public var excludeFileRegexes: [String] = []
    /// Nombre de processus clamscan en parallèle (chacun charge les signatures une fois).
    public var workers = 1
    /// Ne garde que les fichiers capables de porter une menace (exécutables, scripts, installeurs, archives, documents à macros).
    public var riskyOnly = false
    /// Si renseigné : fichier de cache des analyses précédentes (accélère fortement les analyses répétées).
    public var cacheFile: URL?
    public init() {}
}

/// Analyse manuelle via `clamscan` : lecture seule, liens symboliques non suivis, annulable, parallélisable.
public struct ClamAVScanner: Sendable {
    public let installation: ClamAVInstallation
    public let databaseDirectory: URL
    public var excludedDirectories: [URL]
    public var options: ScanOptions

    public init(installation: ClamAVInstallation, databaseDirectory: URL = ClamAVPaths.databaseDirectory,
                excludedDirectories: [URL] = [ClamAVPaths.quarantineDirectory], options: ScanOptions = ScanOptions()) {
        self.installation = installation
        self.databaseDirectory = databaseDirectory
        self.excludedDirectories = excludedDirectories
        self.options = options
    }

    func arguments(for paths: [URL], fileList: URL? = nil) -> [String] {
        var args = ["--recursive", "--stdout", "--no-summary",
                    "--database=\(databaseDirectory.path)",
                    "--follow-dir-symlinks=0", "--follow-file-symlinks=0", "--cross-fs=no",
                    "--max-filesize=\(options.maxFileSizeMB)M", "--max-scansize=\(options.maxScanSizeMB)M",
                    "--max-recursion=\(options.maxRecursion)",
                    "--scan-archive=\(options.scanArchives ? "yes" : "no")"]
        for d in excludedDirectories { args.append("--exclude-dir=" + NSRegularExpression.escapedPattern(for: d.path)) }
        for r in options.excludeDirRegexes { args.append("--exclude-dir=" + r) }
        for r in options.excludeFileRegexes { args.append("--exclude=" + r) }
        if let fileList { return args + ["--file-list=" + fileList.path] }
        return args + paths.map(\.path)
    }

    public func scan(paths: [URL], progress: (@Sendable (Int, String) -> Void)? = nil,
                     onPlan: (@Sendable (Int) -> Void)? = nil) async throws -> MalwareScanSummary {
        guard ClamAVPaths.hasSignatures(in: databaseDirectory) else { throw ClamAVError.noSignatures }
        let start = Date()
        let acc = ScanAccumulator()
        var cache: ScanCache?
        var unchanged = 0
        var jobs: [(paths: [URL], list: URL?)] = []
        var listFiles: [URL] = []
        defer { for f in listFiles { try? FileManager.default.removeItem(at: f) } }

        // Listes temporaires laissées par d'anciennes analyses interrompues.
        let staleTmp = options.cacheFile?.deletingLastPathComponent().appendingPathComponent("tmp", isDirectory: true)
        if let staleTmp, let old = try? FileManager.default.contentsOfDirectory(at: staleTmp, includingPropertiesForKeys: [.contentModificationDateKey]) {
            for f in old where f.lastPathComponent.hasPrefix("list-") {
                if let d = try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, Date().timeIntervalSince(d) > 600 {
                    try? FileManager.default.removeItem(at: f)
                }
            }
        }

        let n0 = max(1, options.workers)
        if let cacheFile = options.cacheFile {
            let stamp = "\(ClamAVPaths.signatureDate(in: databaseDirectory)?.timeIntervalSince1970 ?? 0)-\(options.scanArchives)-\(options.maxFileSizeMB)-\(options.maxRecursion)"
            let c = ScanCache.load(from: cacheFile, stamp: stamp)
            let found = try await ScanCandidates.collect(paths: paths, options: options, extraExcludedDirs: excludedDirectories, cache: c)
            cache = c
            unchanged = found.unchanged
            onPlan?(found.toScan.count)
            acc.trackClean = true
            let n = max(1, min(n0, found.toScan.count))
            // Répartition équilibrée par taille : les plus gros fichiers d'abord, chacun vers le processus le moins chargé.
            var groups = Array(repeating: [String](), count: n)
            var load = Array(repeating: 0, count: n)
            for f in found.toScan.sorted(by: { $0.size > $1.size }) {
                let k = load.indices.min { load[$0] < load[$1] } ?? 0
                groups[k].append(f.path); load[k] += max(f.size, 50_000)
            }
            let tmp = cacheFile.deletingLastPathComponent().appendingPathComponent("tmp", isDirectory: true)
            try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
            for g in groups where !g.isEmpty {
                let f = tmp.appendingPathComponent("list-\(UUID().uuidString).txt")
                try g.joined(separator: "\n").write(to: f, atomically: true, encoding: .utf8)
                listFiles.append(f)
                jobs.append(([], f))
            }
        } else {
            let n = max(1, min(n0, paths.count))
            var groups = Array(repeating: [URL](), count: n)
            for (i, p) in paths.enumerated() { groups[i % n].append(p) }
            jobs = groups.map { ($0, nil) }
        }

        let clam = installation.clamscan
        // Démon : signatures chargées une seule fois ; repli sur clamscan s'il est indisponible.
        var daemon = false
        if options.cacheFile != nil, !jobs.isEmpty {
            daemon = await ClamDaemon.shared.ensure(installation, database: databaseDirectory, scanArchives: options.scanArchives)
        }
        // Le cache est enregistré toutes les 20 s et même si l'analyse est arrêtée : rien n'est à refaire à la fois suivante.
        let saver: Task<Void, Never>? = {
            guard let base = cache, let cacheFile = options.cacheFile else { return nil }
            return Task.detached(priority: .utility) {
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 20_000_000_000)
                    if Task.isCancelled { break }
                    var c = base
                    for p in acc.cleanPaths { c.record(p) }
                    c.save(to: cacheFile)
                }
            }
        }()
        var failures: [String] = []
        var scanError: Error?
        func runAll(useDaemon: Bool) async throws -> [String] {
            try await withThrowingTaskGroup(of: String?.self) { group -> [String] in
                for j in jobs {
                    let exe = useDaemon ? (installation.clamdscan ?? clam) : clam
                    let args = useDaemon
                        ? ["--config-file=\(ClamDaemon.configURL.path)", "--fdpass", "--no-summary", "--file-list=" + (j.list?.path ?? "")]
                        : arguments(for: j.paths, fileList: j.list)
                    group.addTask {
                        let r = try await ProcessRunner.run(exe, args) { line in
                            if let p = acc.handle(line) { progress?(p.0, p.1) }
                        }
                        return r.status >= 2 ? r.output : nil
                    }
                }
                var out: [String] = []
                for try await f in group { if let f { out.append(f) } }
                return out
            }
        }
        do {
            failures = try await runAll(useDaemon: daemon)
            // Le démon a échoué sans rien analyser : on refait l'analyse avec clamscan.
            if daemon, !failures.isEmpty, acc.scanned == 0 {
                ClamDaemon.shared.stop()
                failures = try await runAll(useDaemon: false)
            }
        } catch { scanError = error }
        saver?.cancel()
        if var c = cache, let cacheFile = options.cacheFile {
            for p in acc.cleanPaths { c.record(p) }
            c.save(to: cacheFile)
        }
        if let scanError { throw scanError }
        if !failures.isEmpty && acc.scanned == 0 && unchanged == 0 { throw ClamAVError.failed(failures[0]) }

        var summary = MalwareScanSummary(scanned: acc.scanned, errors: acc.errors, detections: acc.detections,
                                         duration: Date().timeIntervalSince(start))
        summary.unchanged = unchanged
        return summary
    }
}
