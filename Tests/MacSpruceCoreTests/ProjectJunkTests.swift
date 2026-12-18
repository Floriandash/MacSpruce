import Testing
import Foundation
@testable import MacSpruceCore

@Suite struct ProjectJunkTests {
    private func makeProject(_ root: URL, _ name: String, manifest: String, folder: String, bytes: Int, ageDays: Int) throws {
        let fm = FileManager.default
        let p = root.appendingPathComponent(name)
        try fm.createDirectory(at: p.appendingPathComponent(folder), withIntermediateDirectories: true)
        try Data(count: bytes).write(to: p.appendingPathComponent(folder).appendingPathComponent("blob"))
        let m = p.appendingPathComponent(manifest)
        try Data("{}".utf8).write(to: m)
        let old = Date().addingTimeInterval(-Double(ageDays) * 86_400)
        try fm.setAttributes([.modificationDate: old], ofItemAtPath: m.path)
        try fm.setAttributes([.modificationDate: old], ofItemAtPath: p.path)
    }

    @Test func findsOnlyRealProjectsAndProtectsRecentOnes() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("pj-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try makeProject(root, "old", manifest: "package.json", folder: "node_modules", bytes: 2_000_000, ageDays: 90)
        try makeProject(root, "fresh", manifest: "package.json", folder: "node_modules", bytes: 2_000_000, ageDays: 2)
        try makeProject(root, "notaproject", manifest: "readme.txt", folder: "node_modules", bytes: 2_000_000, ageDays: 90)
        try makeProject(root, "rust", manifest: "Cargo.toml", folder: "target", bytes: 2_000_000, ageDays: 60)
        var s = ProjectJunkScanner(roots: [root]); s.minimumSize = 1_000_000
        let items = try await s.scan()
        #expect(Set(items.map { $0.url.deletingLastPathComponent().lastPathComponent }) == ["old", "fresh", "rust"])
        #expect(items.first { $0.url.path.contains("/old/") }?.isRecommended == true)
        #expect(items.first { $0.url.path.contains("/fresh/") }?.isRecommended == false)
        #expect(items.allSatisfy { $0.context == .userFiles && $0.category == .projectJunk })
    }
}

@Suite struct DirectoryWatcherTests {
    @Test func reportsNewAppBundleDirectories() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tw-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        final class Box: @unchecked Sendable { var paths: [String] = [] }
        let box = Box()
        let w = FolderWatcher(paths: [dir.path], latency: 0.3, includeDirectories: true) { box.paths += $0 }
        w.start()
        try await Task.sleep(nanoseconds: 500_000_000)
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("Foo.app/Contents"), withIntermediateDirectories: true)
        try await Task.sleep(nanoseconds: 1_500_000_000)
        w.stop()
        #expect(box.paths.contains { $0.hasSuffix("Foo.app") })
    }
}
