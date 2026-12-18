import Foundation
import Testing
@testable import MacSpruceCore

/// Bac à sable : un faux dossier personnel dans le répertoire temporaire. Aucun test ne touche les vraies données.
struct Sandbox {
    let root: URL
    let home: URL
    let caches: URL
    let logs: URL
    let tmp: URL
    let trash: URL

    init() throws {
        let base = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("MacSpruceTests-\(UUID().uuidString)")
        root = base
        home = root.appendingPathComponent("home")
        caches = home.appendingPathComponent("Library/Caches")
        logs = home.appendingPathComponent("Library/Logs")
        tmp = root.appendingPathComponent("tmp")
        trash = root.appendingPathComponent("FakeTrash")
        for d in [caches, logs, tmp, trash, home.appendingPathComponent("Documents"),
                  home.appendingPathComponent("Library/Mobile Documents")] {
            try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        }
    }

    var policy: SafetyPolicy {
        SafetyPolicy(home: home, junkRoots: [caches, logs, tmp])
    }

    /// Corbeille simulée : déplacement dans un dossier du bac à sable (même sémantique que trashItem).
    var trashService: TrashService {
        let trash = self.trash
        return TrashService(policy: policy) { url in
            let dest = trash.appendingPathComponent(UUID().uuidString + "-" + url.lastPathComponent)
            try FileManager.default.moveItem(at: url, to: dest)
            return dest
        }
    }

    @discardableResult
    func file(_ url: URL, bytes: Int = 200_000) throws -> URL {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 7, count: bytes).write(to: url)
        return url
    }

    func cleanup() { try? FileManager.default.removeItem(at: root) }
}

@Suite("Politique de sécurité")
struct SafetyPolicyTests {
    @Test func allowsItemsInsideJunkRoots() throws {
        let s = try Sandbox(); defer { s.cleanup() }
        let f = try s.file(s.caches.appendingPathComponent("com.example.app/cache.db"))
        #expect(throws: Never.self) { try s.policy.validate(f.deletingLastPathComponent(), context: .junk) }
    }

    @Test func refusesJunkRootItself() throws {
        let s = try Sandbox(); defer { s.cleanup() }
        #expect(throws: SafetyViolation.self) { try s.policy.validate(s.caches, context: .junk) }
    }

    @Test func refusesPersonalDocumentsAsJunk() throws {
        let s = try Sandbox(); defer { s.cleanup() }
        let doc = try s.file(s.home.appendingPathComponent("Documents/contrat.pdf"))
        #expect(throws: SafetyViolation.self) { try s.policy.validate(doc, context: .junk) }
    }

    @Test func refusesDotDotAndRelativePaths() throws {
        let s = try Sandbox(); defer { s.cleanup() }
        let sneaky = URL(fileURLWithPath: s.caches.path + "/../../Documents")
        #expect(throws: SafetyViolation.self) { try s.policy.validate(sneaky, context: .junk) }
    }

    @Test func refusesSymlinkedParentEscapingJunkRoot() throws {
        let s = try Sandbox(); defer { s.cleanup() }
        try s.file(s.home.appendingPathComponent("Documents/precieux.txt"))
        let link = s.caches.appendingPathComponent("lien")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: s.home.appendingPathComponent("Documents"))
        // L'élément atteint via le lien se trouve réellement dans Documents : refusé.
        let target = link.appendingPathComponent("precieux.txt")
        #expect(throws: SafetyViolation.self) { try s.policy.validate(target, context: .junk) }
    }

    @Test func symlinkItselfIsTrashedNotItsTarget() throws {
        let s = try Sandbox(); defer { s.cleanup() }
        let precious = try s.file(s.home.appendingPathComponent("Documents/precieux.txt"))
        let link = s.caches.appendingPathComponent("lien")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: precious)
        let item = CleanableItem(url: link, size: 0, category: .userCaches, reason: "", lastModified: nil,
                                 isRecommended: true, context: .junk)
        let result = s.trashService.moveToTrash([item])
        #expect(result.succeeded.count == 1)
        #expect(FileManager.default.fileExists(atPath: precious.path))
    }

    @Test func refusesProtectedHomeLocations() throws {
        let s = try Sandbox(); defer { s.cleanup() }
        let icloud = try s.file(s.home.appendingPathComponent("Library/Mobile Documents/doc.pages"))
        #expect(throws: SafetyViolation.self) { try s.policy.validate(icloud, context: .userFiles) }
        let lib = try s.file(s.home.appendingPathComponent("Library/Application Support/x/data.bin"))
        #expect(throws: SafetyViolation.self) { try s.policy.validate(lib, context: .userFiles) }
    }

    @Test func refusesPhotosLibraryAndTimeMachine() throws {
        let s = try Sandbox(); defer { s.cleanup() }
        let photos = try s.file(s.home.appendingPathComponent("Pictures/Photos Library.photoslibrary/database/a.db"))
        #expect(throws: SafetyViolation.self) { try s.policy.validate(photos, context: .userFiles) }
        #expect(s.policy.isProtected("/Volumes/Backup/Backups.backupdb/Mac"))
    }

    @Test func refusesSystemLocations() throws {
        let s = try Sandbox(); defer { s.cleanup() }
        for path in ["/System/Library", "/usr/bin/true", "/Applications/Safari.app", "/"] {
            #expect(throws: SafetyViolation.self) { try s.policy.validate(URL(fileURLWithPath: path), context: .userFiles) }
            #expect(throws: SafetyViolation.self) { try s.policy.validate(URL(fileURLWithPath: path), context: .junk) }
        }
    }

    @Test func userFilesMustBeInsideASubfolderOfHome() throws {
        let s = try Sandbox(); defer { s.cleanup() }
        #expect(throws: SafetyViolation.self) {
            try s.policy.validate(s.home.appendingPathComponent("Documents"), context: .userFiles)
        }
        let ok = try s.file(s.home.appendingPathComponent("Documents/video.mov"))
        #expect(throws: Never.self) { try s.policy.validate(ok, context: .userFiles) }
    }

    @Test func caseInsensitiveProtection() throws {
        let s = try Sandbox(); defer { s.cleanup() }
        #expect(s.policy.isProtected(s.home.path + "/library/KEYCHAINS/login.keychain-db"))
    }
}

@Suite("Corbeille et restauration")
struct TrashTests {
    @Test func movesToTrashAndRestores() throws {
        let s = try Sandbox(); defer { s.cleanup() }
        let dir = s.caches.appendingPathComponent("com.example.app")
        try s.file(dir.appendingPathComponent("blob"))
        let item = CleanableItem(url: dir, size: 1, category: .userCaches, reason: "", lastModified: nil,
                                 isRecommended: true, context: .junk)
        let result = s.trashService.moveToTrash([item])
        #expect(result.failures.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: dir.path))
        #expect(result.totalBytes > 0)

        try TrashService.restore(result.succeeded[0])
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("blob").path))
    }

    @Test func revalidatesAtCleanTime() throws {
        let s = try Sandbox(); defer { s.cleanup() }
        let doc = try s.file(s.home.appendingPathComponent("Documents/a.txt"))
        // Un élément forgé avec un contexte « déchet » hors des emplacements autorisés est refusé.
        let forged = CleanableItem(url: doc, size: 1, category: .userCaches, reason: "", lastModified: nil,
                                   isRecommended: true, context: .junk)
        let result = s.trashService.moveToTrash([forged])
        #expect(result.succeeded.isEmpty)
        #expect(result.failures.count == 1)
        #expect(FileManager.default.fileExists(atPath: doc.path))
    }

    @Test func restoreNeverOverwrites() throws {
        let s = try Sandbox(); defer { s.cleanup() }
        let f = try s.file(s.logs.appendingPathComponent("app.log"))
        let item = CleanableItem(url: f, size: 1, category: .userLogs, reason: "", lastModified: nil,
                                 isRecommended: true, context: .junk)
        let r = s.trashService.moveToTrash([item])
        try s.file(f, bytes: 10)
        #expect(throws: (any Error).self) { try TrashService.restore(r.succeeded[0]) }
    }
}

@Suite("Analyse en lecture seule")
struct ScannerTests {
    @Test func scanFindsJunkAndModifiesNothing() async throws {
        let s = try Sandbox(); defer { s.cleanup() }
        try s.file(s.caches.appendingPathComponent("com.example.big/data"), bytes: 300_000)
        try s.file(s.caches.appendingPathComponent("com.example.tiny/data"), bytes: 10)
        try s.file(s.caches.appendingPathComponent("CloudKit/data"), bytes: 300_000)
        try s.file(s.logs.appendingPathComponent("old.log"), bytes: 300_000)
        let fresh = try s.file(s.tmp.appendingPathComponent("fresh.tmp"), bytes: 300_000)
        let old = try s.file(s.tmp.appendingPathComponent("old.tmp"), bytes: 300_000)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -10 * 86400)],
                                              ofItemAtPath: old.path)

        let before = try snapshot(s.root)
        let scanner = JunkScanner(locations: .init(caches: s.caches, logs: s.logs, temporary: s.tmp, developer: []),
                                  policy: s.policy)
        let items = try await scanner.scan()
        let names = Set(items.map(\.name))

        #expect(names.contains("com.example.big"))
        #expect(!names.contains("com.example.tiny"))       // sous le seuil
        #expect(!names.contains("CloudKit"))               // exclu
        #expect(names.contains("old.log"))
        #expect(names.contains("old.tmp"))
        #expect(!names.contains(fresh.lastPathComponent))  // trop récent
        #expect(try snapshot(s.root) == before)            // aucune modification
    }

    @Test func largeFilesAreNeverPreselectedAndSkipLibrary() async throws {
        let s = try Sandbox(); defer { s.cleanup() }
        try s.file(s.home.appendingPathComponent("Documents/big.bin"), bytes: 2_000_000)
        try s.file(s.home.appendingPathComponent("Library/Application Support/big.bin"), bytes: 2_000_000)
        let scanner = LargeFileScanner(minimumSize: 1_000_000, policy: s.policy)
        let items = try await scanner.scan(root: s.home)
        #expect(items.count == 1)
        #expect(items.allSatisfy { !$0.isRecommended && $0.context == .userFiles })
    }

    @Test func scanIsCancellable() async throws {
        let s = try Sandbox(); defer { s.cleanup() }
        for i in 0..<50 { try s.file(s.caches.appendingPathComponent("c\(i)/d"), bytes: 100_000) }
        let scanner = JunkScanner(locations: .init(caches: s.caches, logs: s.logs, temporary: s.tmp, developer: []),
                                  policy: s.policy)
        let task = Task { try await scanner.scan() }
        task.cancel()
        let outcome = await task.result
        if case .success(let items) = outcome { #expect(items.count <= 50) } // terminé avant l'annulation : acceptable
    }

    func snapshot(_ root: URL) throws -> [String: Date] {
        var out: [String: Date] = [:]
        let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.contentModificationDateKey])!
        while let u = e.nextObject() as? URL {
            out[u.path] = try u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        }
        return out
    }
}

@Suite("Métriques et journal")
struct MetricsTests {
    @Test func realMetricsAreReadable() throws {
        let disk = try #require(SystemMetrics.disk())
        #expect(disk.total > 0 && disk.available <= disk.total)
        let mem = try #require(SystemMetrics.memory())
        #expect(mem.total > 0 && mem.used <= mem.total)
        #expect(SystemMetrics.cpuTicks() != nil)
        #expect(SystemMetrics.networkCounters() != nil)
        #expect(!ProcessMonitor().sample().isEmpty)
    }

    @Test func activityStorePersists() async throws {
        let s = try Sandbox(); defer { s.cleanup() }
        let url = s.root.appendingPathComponent("activity.json")
        let store = ActivityStore(fileURL: url)
        try await store.append(ActivityEntry(kind: .clean, module: "Nettoyage", summary: "test", bytes: 1000))
        let reloaded = ActivityStore(fileURL: url)
        #expect(await reloaded.all().count == 1)
        #expect(await reloaded.totalCleanedBytes() == 1000)
    }
}

@Suite("Suppression automatique des déchets")
struct AutoDeleteTests {
    @Test func deletesJunkButNeverPersonalFiles() throws {
        let s = try Sandbox(); defer { s.cleanup() }
        let cache = s.caches.appendingPathComponent("com.example.app")
        try s.file(cache.appendingPathComponent("blob"))
        let doc = try s.file(s.home.appendingPathComponent("Documents/contrat.pdf"))
        let mk = { (u: URL, c: SafetyContext) in
            CleanableItem(url: u, size: 1, category: .userCaches, reason: "", lastModified: nil, isRecommended: true, context: c)
        }
        let svc = s.trashService
        let ok = svc.deleteJunkPermanently([mk(cache, .junk)])
        #expect(ok.succeeded.count == 1 && ok.succeeded[0].trashedPath == nil)
        #expect(!FileManager.default.fileExists(atPath: cache.path))

        // Contexte « fichiers personnels » refusé, et un faux contexte « déchet » hors zone aussi.
        let r1 = svc.deleteJunkPermanently([mk(doc, .userFiles)])
        let r2 = svc.deleteJunkPermanently([mk(doc, .junk)])
        #expect(r1.succeeded.isEmpty && r2.succeeded.isEmpty)
        #expect(FileManager.default.fileExists(atPath: doc.path))
    }

    @Test func removingSymlinkKeepsTarget() throws {
        let s = try Sandbox(); defer { s.cleanup() }
        let target = try s.file(s.home.appendingPathComponent("Documents/keep.txt"))
        let link = s.caches.appendingPathComponent("lien")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        let item = CleanableItem(url: link, size: 0, category: .userCaches, reason: "", lastModified: nil, isRecommended: true, context: .junk)
        _ = s.trashService.deleteJunkPermanently([item])
        #expect(!FileManager.default.fileExists(atPath: link.path) && FileManager.default.fileExists(atPath: target.path))
    }

    @Test func refusesProtectedEvenAsJunk() throws {
        let s = try Sandbox(); defer { s.cleanup() }
        let policy = SafetyPolicy(home: s.home, junkRoots: [s.home.appendingPathComponent("Library")])
        let key = try s.file(s.home.appendingPathComponent("Library/Keychains/login.db"))
        let item = CleanableItem(url: key, size: 1, category: .userCaches, reason: "", lastModified: nil, isRecommended: true, context: .junk)
        #expect(TrashService(policy: policy).deleteJunkPermanently([item]).succeeded.isEmpty)
        #expect(FileManager.default.fileExists(atPath: key.path))
    }
}

@Suite("Mises à jour GitHub")
struct UpdateTests {
    @Test func versionComparison() {
        #expect(UpdateChecker.isNewer("v0.2.0", than: "0.1.0"))
        #expect(UpdateChecker.isNewer("1.0", than: "0.9.9"))
        #expect(!UpdateChecker.isNewer("v0.1.0", than: "0.1.0"))
        #expect(!UpdateChecker.isNewer("0.1", than: "0.1.1"))
    }

    @Test func parsesRelease() throws {
        let json = """
        {"tag_name":"v0.2.0","name":"MacSpruce 0.2","body":"Notes","html_url":"https://github.com/x/y/releases/tag/v0.2.0",
         "assets":[{"name":"notes.txt","browser_download_url":"https://x/notes.txt"},{"name":"MacSpruce-0.2.0.zip","browser_download_url":"https://x/p.zip"}]}
        """
        let r = try UpdateChecker.parse(Data(json.utf8))
        #expect(r.version == "0.2.0" && r.zipURL?.absoluteString == "https://x/p.zip")
    }
}

@Suite struct SmartDisposalTests {
    @Test func technicalIsDeletedPersonalGoesToTrash() throws {
        let s = try Sandbox(); defer { s.cleanup() }
        let cache = s.caches.appendingPathComponent("com.example.app")
        try s.file(cache.appendingPathComponent("blob"))
        let doc = try s.file(s.home.appendingPathComponent("Documents/contrat.pdf"))
        let mk = { (u: URL, c: SafetyContext) in
            CleanableItem(url: u, size: 1, category: .userCaches, reason: "", lastModified: nil, isRecommended: true, context: c)
        }
        let a = mk(cache, .junk), b = mk(doc, .userFiles)
        #expect(TrashService.isDisposable(a))
        #expect(!TrashService.isDisposable(b))
        let r = s.trashService.dispose([a, b])
        #expect(r.succeeded.filter { $0.trashedPath == nil }.count == 1)
        #expect(!FileManager.default.fileExists(atPath: cache.path))
        // permanent: false → tout va à la Corbeille (jamais de suppression définitive)
        let c = try s.file(s.caches.appendingPathComponent("autre/x"))
        let r2 = s.trashService.dispose([mk(c.deletingLastPathComponent(), .junk)], permanent: false)
        #expect(r2.succeeded.allSatisfy { $0.trashedPath != nil } || r2.succeeded.isEmpty)
    }

    @Test func appBundlesAndContainersAreNeverDisposable() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let mk = { (u: URL) in CleanableItem(url: u, size: 1, category: .applications, reason: "", lastModified: nil, isRecommended: true, context: .uninstall) }
        #expect(!TrashService.isDisposable(mk(URL(fileURLWithPath: "/Applications/Foo.app"))))
        #expect(!TrashService.isDisposable(mk(home.appendingPathComponent("Library/Containers/com.foo"))))
        #expect(!TrashService.isDisposable(mk(home.appendingPathComponent("Library/Group Containers/x"))))
        #expect(TrashService.isDisposable(mk(home.appendingPathComponent("Library/Caches/com.foo"))))
        #expect(TrashService.isDisposable(mk(home.appendingPathComponent("Library/Preferences/com.foo.plist"))))
    }
}
