import Testing
import Foundation
@testable import MacSpruceCore

@Suite struct UniversalBinaryTests {
    @Test func thinsSyntheticUniversalApp() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("ub-\(UUID().uuidString)")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        let app = dir.appendingPathComponent("Demo.app")
        let macos = app.appendingPathComponent("Contents/MacOS")
        try fm.createDirectory(at: macos, withIntermediateDirectories: true)
        try """
        <?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd"><plist version="1.0"><dict>
        <key>CFBundleIdentifier</key><string>test.macspruce.demo</string><key>CFBundleExecutable</key><string>Demo</string><key>CFBundlePackageType</key><string>APPL</string></dict></plist>
        """.write(to: app.appendingPathComponent("Contents/Info.plist"), atomically: true, encoding: .utf8)
        let src = dir.appendingPathComponent("m.c")
        try "#include <stdio.h>\nchar pad[200000]={1};\nint main(){puts(\"hi\");return 0;}\n".write(to: src, atomically: true, encoding: .utf8)
        try UniversalBinary.run("/usr/bin/clang", ["-arch", "arm64", "-arch", "x86_64", src.path, "-o", macos.appendingPathComponent("Demo").path])
        try UniversalBinary.run("/usr/bin/codesign", ["--force", "--sign", "-", app.path])

        let s = try #require(UniversalBinary.slices(of: macos.appendingPathComponent("Demo")))
        #expect(s.count == 2)
        let found = try #require(UniversalBinary.analyze(app: app))
        #expect(found.savings > 100_000)
        #expect(found.blocker == nil)
        let gained = try UniversalBinary.thin(found, useTrash: false)
        #expect(gained > 0)
        let archs = try UniversalBinary.run("/usr/bin/lipo", ["-archs", macos.appendingPathComponent("Demo").path])
        #expect(!archs.contains("x86_64") && archs.contains("arm64"))
        try UniversalBinary.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path])
        #expect(UniversalBinary.analyze(app: app) == nil)
    }

    @Test func rejectsNonFat() {
        #expect(UniversalBinary.slices(of: URL(fileURLWithPath: "/etc/hosts")) == nil)
    }
}

@Suite struct DockerParseTests {
    @Test func parsesSystemDF() {
        let t = """
        {"Type":"Images","TotalCount":"5","Active":"2","Size":"1.2GB","Reclaimable":"800MB (66%)"}
        {"Type":"Build Cache","TotalCount":"10","Active":"0","Size":"3GB","Reclaimable":"3GB"}
        """
        let rows = DockerTool.parseDF(t)
        #expect(rows.count == 2 && rows[1].reclaimable == "3GB")
    }
}
