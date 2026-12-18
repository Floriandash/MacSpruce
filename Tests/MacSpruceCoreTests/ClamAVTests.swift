import Foundation
import Testing
@testable import MacSpruceCore

/// Ces tests utilisent un FAUX `clamscan` (script shell) : ils valident l'intégration de MacSpruce
/// (arguments, lecture de la sortie, annulation, quarantaine), pas la détection du vrai moteur ClamAV.
/// Le marqueur PUREMAC-FAKE-MALWARE remplace volontairement la chaîne EICAR.
struct FakeClam {
    let box: Sandbox
    let bin: URL
    let db: URL
    let installation: ClamAVInstallation

    init() throws {
        box = try Sandbox()
        bin = box.root.appendingPathComponent("bin")
        db = box.root.appendingPathComponent("db")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: db, withIntermediateDirectories: true)
        let script = """
        #!/bin/sh
        if [ "$1" = "--version" ]; then echo "ClamAV 9.9.9/1/fake"; exit 0; fi
        for last; do :; done
        list=""; for a; do case "$a" in --file-list=*) list="${a#--file-list=}";; esac; done
        if [ -n "$list" ]; then files=$(cat "$list"); else files=$(find "$last" -type f); fi
        out=$(echo "$files" | while IFS= read -r f; do
          if grep -q PUREMAC-FAKE-MALWARE "$f"; then echo "$f: Fake.Test.Signature FOUND"; else echo "$f: OK"; fi
        done)
        echo "$out"
        echo "$out" | grep -q FOUND && exit 1
        exit 0
        """
        let scan = bin.appendingPathComponent("clamscan")
        try script.write(to: scan, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scan.path)
        installation = ClamAVInstallation(clamscan: scan, freshclam: nil, version: "fake")
        for n in ["daily.cvd", "main.cvd"] { try Data([0]).write(to: db.appendingPathComponent(n)) }
    }
}

@Suite("ClamAV (faux moteur)")
struct ClamAVTests {
    @Test func locatorFindsExecutableAndVersion() async throws {
        let f = try FakeClam(); defer { f.box.cleanup() }
        let found = await ClamAVLocator.locate(searchDirectories: [f.bin.path])
        #expect(found?.version == "ClamAV 9.9.9/1/fake")
        #expect(await ClamAVLocator.locate(searchDirectories: ["/nonexistent"]) == nil)
    }

    @Test func scanReportsDetectionsAndModifiesNothing() async throws {
        let f = try FakeClam(); defer { f.box.cleanup() }
        let dir = f.box.home.appendingPathComponent("Downloads")
        try f.box.file(dir.appendingPathComponent("ok1.txt"), bytes: 100)
        try f.box.file(dir.appendingPathComponent("ok2.txt"), bytes: 100)
        let bad = dir.appendingPathComponent("virus.bin")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("xxPUREMAC-FAKE-MALWAREyy".utf8).write(to: bad)

        let summary = try await ClamAVScanner(installation: f.installation, databaseDirectory: f.db).scan(paths: [dir])
        #expect(summary.scanned == 3)
        #expect(summary.detections == [MalwareDetection(path: bad.path, signature: "Fake.Test.Signature")])
        #expect(FileManager.default.fileExists(atPath: bad.path)) // l'analyse ne touche à rien
    }

    @Test func scanRequiresSignatures() async throws {
        let f = try FakeClam(); defer { f.box.cleanup() }
        let empty = f.box.root.appendingPathComponent("empty")
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        await #expect(throws: ClamAVError.self) {
            try await ClamAVScanner(installation: f.installation, databaseDirectory: empty).scan(paths: [f.box.home])
        }
    }

    @Test func scanIsCancellable() async throws {
        let f = try FakeClam(); defer { f.box.cleanup() }
        for i in 0..<200 { try f.box.file(f.box.home.appendingPathComponent("Downloads/f\(i).txt"), bytes: 10) }
        let scanner = ClamAVScanner(installation: f.installation, databaseDirectory: f.db)
        let task = Task { try await scanner.scan(paths: [f.box.home]) }
        task.cancel()
        let r = await task.result
        if case .success = r { return } // terminé avant l'annulation : acceptable
        if case .failure(let e) = r { #expect(e is CancellationError) }
    }

    @Test func quarantineMovesAndRestores() throws {
        let box = try Sandbox(); defer { box.cleanup() }
        let q = QuarantineService(policy: box.policy, directory: box.root.appendingPathComponent("Q"))
        let file = try box.file(box.home.appendingPathComponent("Downloads/virus.bin"), bytes: 50)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        let rec = DetectionRecord(path: file.path, signature: "Fake")

        let quarantined = try q.quarantine(rec)
        #expect(quarantined.status == .quarantined)
        #expect(!FileManager.default.fileExists(atPath: file.path))
        let perms = try FileManager.default.attributesOfItem(atPath: quarantined.quarantinedPath!)[.posixPermissions] as? Int
        #expect(perms == 0o600)

        let restored = try q.restore(quarantined)
        #expect(restored.status == .restored)
        #expect(FileManager.default.fileExists(atPath: file.path))
        let back = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
        #expect(back == 0o755)
    }

    @Test func quarantineRefusesSymlinksProtectedAndMissing() throws {
        let box = try Sandbox(); defer { box.cleanup() }
        let q = QuarantineService(policy: box.policy, directory: box.root.appendingPathComponent("Q"))
        let target = try box.file(box.home.appendingPathComponent("Documents/a.txt"))
        let link = box.home.appendingPathComponent("Downloads/link")
        try FileManager.default.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        #expect(throws: QuarantineError.self) { try q.quarantine(DetectionRecord(path: link.path, signature: "x")) }
        #expect(FileManager.default.fileExists(atPath: target.path))

        let keychain = try box.file(box.home.appendingPathComponent("Library/Keychains/x.db"))
        #expect(throws: QuarantineError.self) { try q.quarantine(DetectionRecord(path: keychain.path, signature: "x")) }
        #expect(throws: QuarantineError.self) { try q.quarantine(DetectionRecord(path: box.root.path + "/nope", signature: "x")) }
    }

    @Test func restoreNeverOverwrites() throws {
        let box = try Sandbox(); defer { box.cleanup() }
        let q = QuarantineService(policy: box.policy, directory: box.root.appendingPathComponent("Q"))
        let file = try box.file(box.home.appendingPathComponent("Downloads/v.bin"))
        let qr = try q.quarantine(DetectionRecord(path: file.path, signature: "x"))
        try box.file(file, bytes: 5)
        #expect(throws: QuarantineError.self) { try q.restore(qr) }
    }

    @Test func detectionStorePersists() async throws {
        let box = try Sandbox(); defer { box.cleanup() }
        let url = box.root.appendingPathComponent("d.json")
        let store = DetectionStore(fileURL: url)
        var r = DetectionRecord(path: "/tmp/x", signature: "S")
        try await store.upsert([r])
        r.status = .quarantined
        try await store.upsert([r])
        let reloaded = await DetectionStore(fileURL: url).all()
        #expect(reloaded.count == 1 && reloaded[0].status == .quarantined)
    }
}

@Suite("Cache d'analyse")
struct ScanCacheTests {
    @Test func unchangedFilesAreSkippedAndInfectedAreNeverCached() async throws {
        let f = try FakeClam(); defer { f.box.cleanup() }
        let dir = f.box.home.appendingPathComponent("Downloads")
        try f.box.file(dir.appendingPathComponent("a.txt"), bytes: 100)
        try f.box.file(dir.appendingPathComponent("b.txt"), bytes: 100)
        try Data("PUREMAC-FAKE-MALWARE".utf8).write(to: dir.appendingPathComponent("bad.bin"))
        var opts = ScanOptions()
        opts.cacheFile = f.box.root.appendingPathComponent("cache.json")
        let scanner = ClamAVScanner(installation: f.installation, databaseDirectory: f.db, options: opts)

        let first = try await scanner.scan(paths: [dir])
        #expect(first.scanned == 3 && first.unchanged == 0 && first.detections.count == 1)
        let second = try await scanner.scan(paths: [dir])
        #expect(second.unchanged == 2 && second.scanned == 1 && second.detections.count == 1)
        try Data("autre contenu plus long".utf8).write(to: dir.appendingPathComponent("a.txt"))
        let third = try await scanner.scan(paths: [dir])
        #expect(third.unchanged == 1 && third.scanned == 2)
    }

    @Test func cacheIsInvalidatedWhenSignaturesChange() async throws {
        let f = try FakeClam(); defer { f.box.cleanup() }
        let dir = f.box.home.appendingPathComponent("Downloads")
        try f.box.file(dir.appendingPathComponent("a.txt"), bytes: 100)
        var opts = ScanOptions()
        opts.cacheFile = f.box.root.appendingPathComponent("cache.json")
        let scanner = ClamAVScanner(installation: f.installation, databaseDirectory: f.db, options: opts)
        _ = try await scanner.scan(paths: [dir])
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(3600)],
                                              ofItemAtPath: f.db.appendingPathComponent("daily.cvd").path)
        let again = try await scanner.scan(paths: [dir])
        #expect(again.unchanged == 0 && again.scanned == 1)
    }
}
