import Foundation
import Testing
@testable import MacSpruceCore
import HelperKit

@Suite struct HelperWhitelistTests {
    @Test func allowsOnlyKnownCommands() {
        #expect(PrivilegedWhitelist.isAllowed(["/usr/sbin/purge"]))
        #expect(PrivilegedWhitelist.isAllowed(["/usr/bin/tmutil", "deletelocalsnapshots", "2026-12-18-161300"]))
        #expect(!PrivilegedWhitelist.isAllowed(["/usr/bin/tmutil", "deletelocalsnapshots", "2026-12-18-161300; rm -rf /"]))
        #expect(!PrivilegedWhitelist.isAllowed(["/usr/bin/tmutil", "deletelocalsnapshots", "/"]))
        #expect(!PrivilegedWhitelist.isAllowed(["/bin/rm", "-rf", "/"]))
        #expect(!PrivilegedWhitelist.isAllowed(["/usr/bin/mdutil", "-E", "/Users"]))
        #expect(!PrivilegedWhitelist.isAllowed([]))
    }
    @Test func splitsSnapshotChain() {
        let r = SystemCommand.splitSnapshotChain(["/bin/sh", "-c", "/usr/bin/tmutil deletelocalsnapshots 2026-12-18-161300 && /usr/bin/tmutil deletelocalsnapshots 2026-12-17-101010"])
        #expect(r?.count == 2)
        #expect(SystemCommand.splitSnapshotChain(["/bin/sh", "-c", "rm -rf / && /usr/bin/tmutil deletelocalsnapshots 2026-12-18-161300"]) == nil)
    }
}

@Suite struct ManagedToolsTests {
    @Test func picksRightAsset() {
        func a(_ n: String) -> ManagedTools.Release.Asset { .init(name: n, browser_download_url: URL(string: "https://x/\(n)")!) }
        let assets = [a("clamav-1.5.5.linux.x86_64.deb"), a("clamav-1.5.5.macos.universal.pkg.sig"), a("clamav-1.5.5.macos.universal.pkg")]
        #expect(ManagedTools.pickAsset(assets, suffix: ".macos.universal.pkg")?.name == "clamav-1.5.5.macos.universal.pkg")
        #expect(ManagedTools.pickAsset(assets, suffix: "-arm64.pkg") == nil)
    }
}
