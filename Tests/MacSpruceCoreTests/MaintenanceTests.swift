import Foundation
import Testing
@testable import MacSpruceCore

actor CommandLog {
    var calls: [[String]] = []
    func add(_ c: [String]) { calls.append(c) }
}

@Suite struct MaintenanceTests {
    @Test func catalogHasOnlyAbsoluteExecutables() {
        for t in MaintenanceTask.catalog {
            for s in t.steps { #expect(s[0].hasPrefix("/")) }
        }
    }

    @Test func recommendationDependsOnMemoryPressure() {
        #expect(MaintenanceTask.recommended(memoryPressure: 0.3).map(\.id) == ["dns"])
        #expect(MaintenanceTask.recommended(memoryPressure: 0.9).map(\.id) == ["dns", "purge"])
    }

    @Test func runnerStopsAtFirstFailure() async {
        let log = CommandLog()
        let runner = MaintenanceRunner(executor: { argv, _ in
            await log.add(argv)
            return CommandResult(status: argv.contains("-HUP") ? 1 : 0, output: "boom")
        })
        let o = await runner.run(.flushDNS)
        #expect(!o.success)
        #expect(o.message == "boom")
        #expect(await log.calls.count == 2)
        let ok = await MaintenanceRunner(executor: { _, _ in CommandResult(status: 0, output: "") }).run(.restartFinderDock)
        #expect(ok.success)
    }

    @Test func runnerPassesAdminFlag() async {
        let flags = CommandLog()
        let runner = MaintenanceRunner(executor: { argv, admin in
            await flags.add([admin ? "admin" : "user"])
            return CommandResult(status: 0, output: "")
        })
        _ = await runner.run(.purgeMemory)
        _ = await runner.run(.restartFinderDock)
        #expect(await flags.calls == [["admin"], ["user"], ["user"]])
    }
}

@Suite struct LaunchItemTests {
    func make(_ sb: Sandbox, name: String, label: String) throws -> PersistenceItem {
        let dir = sb.home.appendingPathComponent("Library/LaunchAgents")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(name)
        try Data("<plist/>".utf8).write(to: url)
        return PersistenceItem(path: url.path, label: label, program: nil, scope: "Utilisateur", programExists: false)
    }

    func manager(_ sb: Sandbox, log: CommandLog) -> LaunchItemManager {
        let trash = sb.trash
        return LaunchItemManager(home: sb.home, uid: 501,
            executor: { argv, _ in await log.add(argv); return CommandResult(status: 0, output: "") },
            mover: { url in
                let dest = trash.appendingPathComponent(url.lastPathComponent)
                try FileManager.default.moveItem(at: url, to: dest)
                return dest
            })
    }

    @Test func disableThenRestore() async throws {
        let sb = try Sandbox()
        let item = try make(sb, name: "com.example.app.plist", label: "com.example.app")
        let log = CommandLog()
        let m = manager(sb, log: log)
        let rec = try await m.disable(item)
        #expect(!FileManager.default.fileExists(atPath: item.path))
        #expect(await log.calls.first == ["/bin/launchctl", "bootout", "gui/501/com.example.app"])
        try await m.restore(rec)
        #expect(FileManager.default.fileExists(atPath: item.path))
        #expect(await log.calls.last == ["/bin/launchctl", "bootstrap", "gui/501", item.path])
    }

    @Test func refusesAppleSystemSymlinkAndOddLabels() async throws {
        let sb = try Sandbox()
        let log = CommandLog()
        let m = manager(sb, log: log)
        let apple = try make(sb, name: "com.apple.x.plist", label: "com.apple.x")
        await #expect(throws: LaunchItemError.self) { try await m.disable(apple) }
        let odd = try make(sb, name: "odd.plist", label: "a b; rm")
        await #expect(throws: LaunchItemError.self) { try await m.disable(odd) }
        let sys = PersistenceItem(path: "/Library/LaunchDaemons/x.plist", label: "x", program: nil, scope: "Système (daemon)", programExists: false)
        await #expect(throws: LaunchItemError.self) { try await m.disable(sys) }
        let target = sb.root.appendingPathComponent("elsewhere.plist")
        try Data("x".utf8).write(to: target)
        let link = sb.home.appendingPathComponent("Library/LaunchAgents/link.plist")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        let linked = PersistenceItem(path: link.path, label: "link", program: nil, scope: "Utilisateur", programExists: false)
        await #expect(throws: LaunchItemError.self) { try await m.disable(linked) }
        let outside = PersistenceItem(path: target.path, label: "elsewhere", program: nil, scope: "Utilisateur", programExists: false)
        await #expect(throws: LaunchItemError.self) { try await m.disable(outside) }
        #expect(await log.calls.isEmpty)
        #expect(FileManager.default.fileExists(atPath: target.path))
    }
}

@Suite struct SystemLaunchItemTests {
    /// L'exécuteur simulé joue le rôle de l'administrateur : il exécute le script sh fourni.
    func fakeAdmin(_ log: CommandLog) -> CommandExecutor {
        { argv, admin in
            await log.add([admin ? "admin" : "user"] + argv)
            guard admin, argv.first == "/bin/sh" else { return CommandResult(status: 0, output: "") }
            // Simule uniquement le déplacement (pas de launchctl réel).
            if argv[3] == "sh", argv.count == 7 {
                let isDisable = argv[2].contains("bootout")
                let (from, to) = isDisable ? (argv[5], argv[6]) : (argv[4], argv[5])
                try? FileManager.default.moveItem(atPath: from, toPath: to)
            }
            return CommandResult(status: 0, output: "")
        }
    }

    @Test func systemItemIsDisabledWithAdminThenRestored() async throws {
        let sb = try Sandbox()
        let sysDir = sb.root.appendingPathComponent("Library/LaunchDaemons")
        try FileManager.default.createDirectory(at: sysDir, withIntermediateDirectories: true)
        let plist = sysDir.appendingPathComponent("com.vendor.helper.plist")
        try Data("<plist/>".utf8).write(to: plist)
        let item = PersistenceItem(path: plist.path, label: "com.vendor.helper", program: nil, scope: "Système (daemon)", programExists: false)
        let log = CommandLog()
        let m = LaunchItemManager(home: sb.home, uid: 501, systemDirs: [sb.root.appendingPathComponent("Library/LaunchAgents").path, sysDir.path],
                                  executor: fakeAdmin(log))
        #expect(m.requiresAdmin(item))
        let rec = try await m.disable(item)
        #expect(!FileManager.default.fileExists(atPath: plist.path))
        #expect(rec.trashedPath.map { FileManager.default.fileExists(atPath: $0) } == true)
        let first = await log.calls.first
        #expect(first?.first == "admin" && first?.contains("system/com.vendor.helper") == true)
        try await m.restore(rec)
        #expect(FileManager.default.fileExists(atPath: plist.path))
    }

    @Test func restoreRefusesForeignBackupPaths() async throws {
        let sb = try Sandbox()
        let sysDir = sb.root.appendingPathComponent("Library/LaunchDaemons")
        try FileManager.default.createDirectory(at: sysDir, withIntermediateDirectories: true)
        let log = CommandLog()
        let m = LaunchItemManager(home: sb.home, uid: 501, systemDirs: [sb.root.appendingPathComponent("x").path, sysDir.path], executor: fakeAdmin(log))
        let evil = sb.root.appendingPathComponent("evil.plist")
        try Data("x".utf8).write(to: evil)
        let rec = TrashRecord(originalPath: sysDir.appendingPathComponent("a.plist").path, trashedPath: evil.path, size: 1, category: nil)
        await #expect(throws: LaunchItemError.self) { try await m.restore(rec) }
        #expect(await log.calls.isEmpty)
    }
}

@Suite struct WatcherTests {
    @Test func reportsNewFilesAfterTheFact() async throws {
        let sb = try Sandbox()
        let dir = sb.root.appendingPathComponent("watched")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let got = CommandLog()
        let w = FolderWatcher(paths: [dir.resolvingSymlinksInPath().path], latency: 0.3) { paths in Task { await got.add(paths) } }
        w.start()
        try await Task.sleep(nanoseconds: 500_000_000)
        try Data("x".utf8).write(to: dir.appendingPathComponent("nouveau.dmg"))
        var seen = false
        for _ in 0..<40 {
            try await Task.sleep(nanoseconds: 250_000_000)
            if await got.calls.flatMap({ $0 }).contains(where: { $0.hasSuffix("nouveau.dmg") }) { seen = true; break }
        }
        w.stop()
        #expect(seen)
    }
}
