import Testing
import Foundation
@testable import MacSpruceCore

@Suite struct AppsAnalysisTests {
    func tempHome() -> URL {
        let h = FileManager.default.temporaryDirectory.appendingPathComponent("PMHome-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: h, withIntermediateDirectories: true)
        return h
    }
    func put(_ home: URL, _ rel: String, bytes: Int = 4096) throws {
        let u = home.appendingPathComponent(rel)
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 1, count: bytes).write(to: u)
    }
    func app(_ id: String, used: Date?) -> InstalledApp {
        InstalledApp(url: URL(fileURLWithPath: "/Applications/\(id).app"), name: id, bundleID: id, version: "1.0", build: "1", size: 100,
                     lastUsed: used, isAppStore: false, feedURL: nil)
    }

    @Test func unusedKeepsOnlyOldKnownDates() {
        let old = Calendar.current.date(byAdding: .month, value: -8, to: Date())!
        let list = [app("a.b.old", used: old), app("a.b.new", used: Date()), app("a.b.unknown", used: nil)]
        #expect(UnusedApps.find(list).map(\.bundleID) == ["a.b.old"])
    }

    @Test func ignoreHidesUntilNewerVersion() {
        let d = UserDefaults(suiteName: "pm-test-\(UUID().uuidString)")!
        let i = IgnoredUpdates(defaults: d)
        i.ignore(bundleID: "com.x.app", version: "2.0")
        #expect(i.isIgnored(bundleID: "com.x.app", latest: "2.0"))
        #expect(!i.isIgnored(bundleID: "com.x.app", latest: "2.1"))
        i.restore(bundleID: "com.x.app")
        #expect(!i.isIgnored(bundleID: "com.x.app", latest: "2.0"))
    }

    @Test func orphansAreConservative() async throws {
        let home = tempHome(); defer { try? FileManager.default.removeItem(at: home) }
        try put(home, "Library/Caches/com.gone.tool/data")                       // orpheline
        try put(home, "Library/Preferences/com.gone.tool.plist")                 // orpheline
        try put(home, "Library/Caches/com.here.app/data")                        // app installée
        try put(home, "Library/Caches/com.here.app.helper/data")                 // assistant de l'app installée
        try put(home, "Library/Caches/com.here.other/data")                      // même éditeur qu'une app installée : ignorée
        try put(home, "Library/Caches/com.apple.Safari/data")                    // Apple
        try put(home, "Library/Caches/Spotify/data")                             // pas un identifiant
        try put(home, "Library/Containers/com.gone.sandbox/Data/doc")            // données : jamais présélectionnées
        let found = await OrphanFinder.find(installed: [app("com.here.app", used: nil)], home: home)
        let names = Set(found.map { $0.url.lastPathComponent })
        #expect(names == ["com.gone.tool", "com.gone.tool.plist", "com.gone.sandbox"])
        #expect(found.first { $0.url.lastPathComponent == "com.gone.sandbox" }?.isRecommended == false)
        #expect(found.first { $0.url.lastPathComponent == "com.gone.tool" }?.isRecommended == true)
        #expect(found.allSatisfy { $0.context == .uninstall })
    }

    @Test func installersFoundButNeverPreselected() async throws {
        let home = tempHome(); defer { try? FileManager.default.removeItem(at: home) }
        try put(home, "Downloads/App.dmg"); try put(home, "Downloads/sub/Tool.pkg"); try put(home, "Downloads/photo.jpg")
        try put(home, "Desktop/Disk.iso"); try put(home, "Documents/Old.dmg")
        let found = await InstallerFinder.find(home: home)
        #expect(Set(found.map { $0.url.lastPathComponent }) == ["App.dmg", "Tool.pkg", "Disk.iso"])
        #expect(found.allSatisfy { !$0.isRecommended && $0.context == .userFiles })
    }
}
