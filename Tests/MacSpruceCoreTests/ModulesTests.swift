import Foundation
import Testing
@testable import MacSpruceCore

extension Sandbox {
    func makeApp(_ name: String, id: String, in dir: URL? = nil) throws -> URL {
        let apps = dir ?? home.appendingPathComponent("Applications")
        let app = apps.appendingPathComponent("\(name).app")
        let contents = app.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
        let plist: [String: Any] = ["CFBundleIdentifier": id, "CFBundleName": name, "CFBundleShortVersionString": "1.2", "CFBundlePackageType": "APPL"]
        try (plist as NSDictionary).write(to: contents.appendingPathComponent("Info.plist"))
        try Data(repeating: 1, count: 20_000).write(to: contents.appendingPathComponent("MacOS/bin"))
        return app
    }
}

@Suite("Applications") struct ApplicationsTests {
    @Test func scanExcludesAppleAndFindsLeftovers() async throws {
        let sb = try Sandbox()
        _ = try sb.makeApp("FooApp", id: "com.vendor.fooapp")
        _ = try sb.makeApp("Safari", id: "com.apple.Safari")
        let apps = try await AppScanner.scan(directories: [sb.home.appendingPathComponent("Applications")], excluding: nil)
        #expect(apps.map(\.name) == ["FooApp"])
        #expect(apps[0].version == "1.2" && apps[0].size > 0)

        let lib = sb.home.appendingPathComponent("Library")
        for d in ["Preferences/com.vendor.fooapp.plist", "Caches/com.vendor.fooapp/x", "Application Support/FooApp/y",
                  "Caches/com.vendor.other/z", "Application Support/Autre/w", "Group Containers/ABC.com.vendor.fooapp/v"] {
            let u = lib.appendingPathComponent(d)
            try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("x".utf8).write(to: u)
        }
        let found = await LeftoverFinder.find(for: apps[0], home: sb.home)
        let names = Set(found.map { $0.url.lastPathComponent })
        #expect(names == ["com.vendor.fooapp.plist", "com.vendor.fooapp", "FooApp", "ABC.com.vendor.fooapp"])
        #expect(found.first { $0.url.lastPathComponent == "FooApp" }?.isRecommended == false)
        #expect(found.allSatisfy { $0.context == .uninstall })
    }

    @Test func uninstallPolicyIsStrict() throws {
        let sb = try Sandbox()
        let policy = sb.policy
        let app = try sb.makeApp("FooApp", id: "com.vendor.fooapp")
        let apple = try sb.makeApp("Mail", id: "com.apple.mail")
        let lib = sb.home.appendingPathComponent("Library")
        let pref = lib.appendingPathComponent("Preferences/com.vendor.fooapp.plist")
        try FileManager.default.createDirectory(at: pref.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: pref)
        let nested = lib.appendingPathComponent("Caches/a/b")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        let otherLib = lib.appendingPathComponent("Safari/History.db")
        try FileManager.default.createDirectory(at: otherLib.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: otherLib)
        let doc = sb.home.appendingPathComponent("Documents/a.txt")
        try Data("x".utf8).write(to: doc)

        #expect(throws: Never.self) { try policy.validate(app, context: .uninstall) }
        #expect(throws: Never.self) { try policy.validate(pref, context: .uninstall) }
        #expect(throws: SafetyViolation.self) { try policy.validate(apple, context: .uninstall) }
        #expect(throws: SafetyViolation.self) { try policy.validate(nested, context: .uninstall) }
        #expect(throws: SafetyViolation.self) { try policy.validate(otherLib, context: .uninstall) }
        #expect(throws: SafetyViolation.self) { try policy.validate(doc, context: .uninstall) }
        #expect(throws: SafetyViolation.self) { try policy.validate(lib.appendingPathComponent("Preferences"), context: .uninstall) }
    }

    @Test func uninstallMovesAppAndRecordsForRestore() throws {
        let sb = try Sandbox()
        let app = try sb.makeApp("FooApp", id: "com.vendor.fooapp")
        let trash = sb.trash
        let svc = TrashService(policy: sb.policy, mover: { url in
            let dest = trash.appendingPathComponent(url.lastPathComponent)
            try FileManager.default.moveItem(at: url, to: dest); return dest
        })
        let item = CleanableItem(url: app, size: 1, category: .applications, reason: "", lastModified: nil, isRecommended: true, context: .uninstall)
        let r = svc.moveToTrash([item])
        #expect(r.failures.isEmpty && r.succeeded.count == 1)
        #expect(!FileManager.default.fileExists(atPath: app.path))
        try TrashService.restore(r.succeeded[0])
        #expect(FileManager.default.fileExists(atPath: app.path))
    }
}

@Suite("Télescope") struct TelescopeTests {
    @Test func childrenSizesAreSortedAndSymlinksSkipped() async throws {
        let sb = try Sandbox()
        let d = sb.home.appendingPathComponent("Data")
        try FileManager.default.createDirectory(at: d.appendingPathComponent("big"), withIntermediateDirectories: true)
        try Data(repeating: 1, count: 300_000).write(to: d.appendingPathComponent("big/f"))
        try Data(repeating: 1, count: 5_000).write(to: d.appendingPathComponent("small"))
        try FileManager.default.createSymbolicLink(at: d.appendingPathComponent("link"), withDestinationURL: d.appendingPathComponent("big"))
        let nodes = try await DiskScanner.children(of: d)
        #expect(nodes.map(\.name) == ["big", "small"])
        #expect(nodes[0].isDirectory && nodes[0].size > nodes[1].size)
    }

    @Test func treemapFillsRectProportionally() {
        let rect = CGRect(x: 0, y: 0, width: 400, height: 200)
        let values: [Double] = [50, 25, 15, 10, 0]
        let rects = Treemap.layout(values, in: rect)
        let area = rects.reduce(0) { $0 + $1.width * $1.height }
        #expect(abs(area - 80_000) < 1)
        for (i, r) in rects.enumerated() where values[i] > 0 {
            #expect(rect.insetBy(dx: -0.01, dy: -0.01).contains(r))
            #expect(abs(r.width * r.height - CGFloat(values[i] / 100 * 80_000)) < 1)
        }
        #expect(rects[4] == .zero)
    }
}

@Suite("Nettoyage cloud") struct CloudTests {
    @Test func onlyDownloadedAndUploadedLargeFilesAreListed() async throws {
        let sb = try Sandbox()
        let root = CloudScanner.iCloudRoot(home: sb.home)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for (n, kb) in [("synced.mov", 3000), ("notuploaded.mov", 3000), ("cloudonly.mov", 3000), ("tiny.txt", 1)] {
            try Data(repeating: 1, count: kb * 1000).write(to: root.appendingPathComponent(n))
        }
        let meta: @Sendable (URL) -> CloudMeta? = { u in
            switch u.lastPathComponent {
            case "notuploaded.mov": CloudMeta(isUbiquitous: true, downloaded: true, uploaded: false)
            case "cloudonly.mov": CloudMeta(isUbiquitous: true, downloaded: false, uploaded: true)
            default: CloudMeta(isUbiquitous: true, downloaded: true, uploaded: true)
            }
        }
        let files = try await CloudScanner.downloadedICloudFiles(home: sb.home, meta: meta)
        #expect(files.map(\.name) == ["synced.mov"])
    }

    @Test func evictorRefusesUnsyncedAndForeignFiles() throws {
        let sb = try Sandbox()
        let root = CloudScanner.iCloudRoot(home: sb.home)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let ok = root.appendingPathComponent("a.mov"), bad = root.appendingPathComponent("b.mov")
        let outside = sb.home.appendingPathComponent("Documents/c.mov")
        for u in [ok, bad, outside] { try Data("x".utf8).write(to: u) }
        let log = Locked<[String]>([])
        let ev = CloudEvictor(home: sb.home, meta: { u in CloudMeta(isUbiquitous: true, downloaded: true, uploaded: u.lastPathComponent != "b.mov") },
                              evict: { u in log.mutate { $0.append(u.lastPathComponent) } })
        let r = ev.evict([CloudFile(url: ok, size: 1, lastModified: nil), CloudFile(url: bad, size: 1, lastModified: nil),
                          CloudFile(url: outside, size: 1, lastModified: nil)])
        #expect(r.evicted.map(\.name) == ["a.mov"] && r.failures.count == 2)
        #expect(log.value == ["a.mov"])
    }
}

final class Locked<T>: @unchecked Sendable {
    private let l = NSLock(); private var v: T
    init(_ v: T) { self.v = v }
    var value: T { l.lock(); defer { l.unlock() }; return v }
    func mutate(_ f: (inout T) -> Void) { l.lock(); f(&v); l.unlock() }
}

@Suite struct ICloudQuotaTests {
    @Test func parsesBrctlOutput() {
        #expect(ICloudQuota.parse("67357278647 bytes of quota remaining in personal account\n") == 67357278647)
        #expect(ICloudQuota.parse("erreur") == nil)
    }
}
