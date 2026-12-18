import Testing
import Foundation
@testable import MacSpruceCore

@Suite struct ClamDaemonTests {
    @Test func configurationUsesPrivateSocketAndOptions() {
        let c = ClamDaemon.configuration(database: URL(fileURLWithPath: "/tmp/db"), scanArchives: false, threads: 4)
        #expect(c.contains("DatabaseDirectory /tmp/db"))
        #expect(c.contains("LocalSocket ") && c.contains("clamd.sock"))
        #expect(c.contains("ScanArchive no") && c.contains("MaxThreads 4"))
        #expect(c.contains("Foreground yes"))
    }

    @Test func installationWithoutDaemonFallsBack() async {
        let inst = ClamAVInstallation(clamscan: URL(fileURLWithPath: "/usr/bin/true"), freshclam: nil, version: "x")
        let ok = await ClamDaemon.shared.ensure(inst, database: URL(fileURLWithPath: "/tmp"), scanArchives: true)
        #expect(ok == false)
    }
}
