import Foundation
import Testing
@testable import MacSpruceCore

@Suite struct ProtectionSettingsTests {
    @Test func quickModeIsSmallerThanDeepAndSkipsMail() throws {
        let sb = try Sandbox()
        for d in ["Downloads", "Desktop", "Documents", "Library/Mail", "Library/Application Support", "Projects"] {
            try FileManager.default.createDirectory(at: sb.home.appendingPathComponent(d), withIntermediateDirectories: true)
        }
        var s = ProtectionSettings()
        s.mode = .quick
        let quick = ScanPlanner.plan(s, home: sb.home, cores: 8)
        s.mode = .deep
        let deep = ScanPlanner.plan(s, home: sb.home, cores: 8)
        let q = quick.paths.map(\.lastPathComponent)
        #expect(q.contains("Downloads") && !q.contains("Mail") && !q.contains("Documents"))
        let d = deep.paths.map(\.lastPathComponent)
        #expect(d.contains("Projects") && d.contains("Application Support") && d.contains("Mail"))
        #expect(quick.options.maxFileSizeMB < deep.options.maxFileSizeMB)
        #expect(quick.options.workers >= 1 && quick.options.workers <= 5)
    }

    @Test func exclusionsAndOptionsBecomeArguments() throws {
        let sb = try Sandbox()
        var s = ProtectionSettings()
        s.scanDiskImages = false
        s.scanArchives = false
        s.exclusions = ["/Users/x/Mon Dossier (1)"]
        let o = ScanPlanner.plan(s, home: sb.home, cores: 4).options
        #expect(o.excludeFileRegexes.contains("\\.dmg$"))
        #expect(!o.scanArchives)
        #expect(o.excludeDirRegexes.contains { $0.hasPrefix("^") && $0.contains("Mon Dossier") })
    }

    @Test func settingsRoundTrip() {
        let d = UserDefaults(suiteName: "puremac-test-\(UUID().uuidString)")!
        var s = ProtectionSettings()
        s.mode = .deep
        s.exclusions = ["/tmp/a"]
        s.save(d)
        #expect(ProtectionSettings.load(d) == s)
    }
}
