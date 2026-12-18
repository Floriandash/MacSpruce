import Testing
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
@testable import MacSpruceCore

@Suite struct ToolsTests {
    func tempHome() -> URL {
        let h = FileManager.default.temporaryDirectory.appendingPathComponent("PMTools-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: h, withIntermediateDirectories: true)
        return h
    }
    func put(_ home: URL, _ rel: String, _ data: Data) throws {
        let u = home.appendingPathComponent(rel)
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: u)
    }

    // MARK: Doublons

    @Test func duplicatesAreFoundByContentNotName() async throws {
        let home = tempHome(); defer { try? FileManager.default.removeItem(at: home) }
        let a = Data((0..<20_000).map { UInt8($0 % 251) })
        var b = a; b[19_999] ^= 0xFF                      // même taille, même début, dernier octet différent
        try put(home, "Docs/a.bin", a)
        try put(home, "Docs/copie de a.bin", a)
        try put(home, "Autre/encore.bin", a)
        try put(home, "Docs/presque.bin", b)
        try put(home, "Docs/petit.txt", Data("x".utf8))   // sous le seuil
        let groups = try await DuplicateFinder.find(in: home)
        #expect(groups.count == 1)
        #expect(groups[0].files.count == 3)
        #expect(groups[0].wastedBytes == 40_000)
        #expect(!groups[0].files.contains { $0.url.lastPathComponent == "presque.bin" })
    }

    @Test func hardLinksAreNotDuplicates() async throws {
        let home = tempHome(); defer { try? FileManager.default.removeItem(at: home) }
        let data = Data(repeating: 7, count: 5_000)
        try put(home, "a.bin", data)
        try FileManager.default.linkItem(at: home.appendingPathComponent("a.bin"), to: home.appendingPathComponent("lien.bin"))
        #expect(try await DuplicateFinder.find(in: home).isEmpty)
    }

    // MARK: Images similaires

    func png(_ size: Int, horizontal: Bool, to url: URL) throws {
        let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                           colors: [CGColor(red: 0, green: 0, blue: 0, alpha: 1), CGColor(red: 1, green: 1, blue: 1, alpha: 1)] as CFArray, locations: nil)!
        ctx.drawLinearGradient(g, start: horizontal ? .zero : CGPoint(x: size, y: 0), end: horizontal ? CGPoint(x: size, y: 0) : .zero, options: [])
        let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
        #expect(CGImageDestinationFinalize(dest))
    }

    @Test func similarImagesGroupedDifferentOnesNot() async throws {
        let home = tempHome(); defer { try? FileManager.default.removeItem(at: home) }
        try FileManager.default.createDirectory(at: home.appendingPathComponent("P"), withIntermediateDirectories: true)
        try png(400, horizontal: true, to: home.appendingPathComponent("P/grande.png"))
        try png(200, horizontal: true, to: home.appendingPathComponent("P/petite.png"))
        try png(400, horizontal: false, to: home.appendingPathComponent("P/autre.png"))
        let groups = try await SimilarImageFinder.find(in: home)
        #expect(groups.count == 1)
        #expect(groups[0].images.map { $0.url.lastPathComponent } == ["grande.png", "petite.png"])   // la plus définie d'abord
    }

    // MARK: Confidentialité

    @Test func privacyOnlyKnownFilesAndPolicyAgrees() throws {
        let home = tempHome(); defer { try? FileManager.default.removeItem(at: home) }
        try put(home, "Library/Application Support/Google/Chrome/Default/History", Data(repeating: 1, count: 4096))
        try put(home, "Library/Application Support/Google/Chrome/Default/Cookies", Data(repeating: 1, count: 4096))
        try put(home, "Library/Application Support/Google/Chrome/Default/Bookmarks", Data(repeating: 1, count: 4096))   // jamais
        try put(home, "Library/Application Support/Google/Chrome/Default/Login Data", Data(repeating: 1, count: 4096))  // jamais
        try put(home, "Library/Application Support/Firefox/Profiles/x.default/places.sqlite", Data(repeating: 1, count: 4096)) // jamais
        try put(home, "Library/Application Support/Firefox/Profiles/x.default/cookies.sqlite", Data(repeating: 1, count: 4096))
        let items = PrivacyScanner.scan(home: home)
        #expect(Set(items.map { $0.url.lastPathComponent }) == ["History", "Cookies", "cookies.sqlite"])

        let policy = SafetyPolicy.standard(home: home)
        for i in items { #expect((try? policy.validate(i.url, context: .privacy)) != nil) }
        let bookmarks = home.appendingPathComponent("Library/Application Support/Google/Chrome/Default/Bookmarks")
        #expect((try? policy.validate(bookmarks, context: .privacy)) == nil)
        let login = home.appendingPathComponent("Library/Application Support/Google/Chrome/Default/Login Data")
        #expect((try? policy.validate(login, context: .privacy)) == nil)
        #expect((try? policy.validate(home.appendingPathComponent("Library/Keychains"), context: .privacy)) == nil)
    }

    // MARK: Mail

    @Test func mailAttachmentsAndPolicy() async throws {
        let home = tempHome(); defer { try? FileManager.default.removeItem(at: home) }
        try put(home, "Library/Containers/com.apple.mail/Data/Library/Mail Downloads/ABC/facture.pdf", Data(repeating: 1, count: 9000))
        try put(home, "Library/Mail/V10/AAA/INBOX.mbox/Data/1/Attachments/12/2/photo.jpg", Data(repeating: 1, count: 9000))
        try put(home, "Library/Mail/V10/AAA/INBOX.mbox/Data/1/Messages/12.emlx", Data(repeating: 1, count: 9000))   // message : jamais
        let items = await MailAttachmentScanner.scan(home: home)
        #expect(Set(items.map { $0.url.lastPathComponent }) == ["facture.pdf", "photo.jpg"])
        let policy = SafetyPolicy.standard(home: home)
        for i in items { #expect((try? policy.validate(i.url, context: .mailAttachments)) != nil) }
        let msg = home.appendingPathComponent("Library/Mail/V10/AAA/INBOX.mbox/Data/1/Messages/12.emlx")
        #expect((try? policy.validate(msg, context: .mailAttachments)) == nil)
        // Les contextes ordinaires continuent de refuser Mail.
        #expect((try? policy.validate(items[0].url, context: .userFiles)) == nil)
    }

    // MARK: Time Machine

    @Test func snapshotDatesParsedAndValidated() async {
        let out = "Snapshot dates for all disks:\n2026-12-17-120000\n2026-12-16-093012\n"
        #expect(TimeMachineSnapshots.parse(out) == ["2026-12-17-120000", "2026-12-16-093012"])
        #expect(TimeMachineSnapshots.isValid("2026-12-17-120000"))
        #expect(!TimeMachineSnapshots.isValid("2026-12-17; rm -rf /"))
        let r = await TimeMachineSnapshots.delete("x; reboot", executor: { _, _ in CommandResult(status: 0, output: "") })
        #expect(r.status == -1)
        let seen = Locked<[[String]]>([])
        _ = await TimeMachineSnapshots.delete("2026-12-17-120000", executor: { argv, admin in seen.mutate { $0.append(argv + [admin ? "admin" : "user"]) }; return CommandResult(status: 0, output: "") })
        #expect(seen.value == [["/usr/bin/tmutil", "deletelocalsnapshots", "2026-12-17-120000", "admin"]])
    }
}

@Suite struct SnapshotBatchTests {
    @Test func batchIsOneAdminCallAndRejectsBadDates() async {
        let seen = Locked<[[String]]>([])
        let ex: CommandExecutor = { argv, admin in seen.mutate { $0.append(argv + [admin ? "admin" : "user"]) }; return CommandResult(status: 0, output: "") }
        _ = await TimeMachineSnapshots.deleteMany(["2026-12-17-120000", "2026-12-16-093012"], executor: ex)
        #expect(seen.value.count == 1 && seen.value[0].last == "admin")
        #expect(seen.value[0][2] == "/usr/bin/tmutil deletelocalsnapshots 2026-12-17-120000 && /usr/bin/tmutil deletelocalsnapshots 2026-12-16-093012")
        let bad = await TimeMachineSnapshots.deleteMany(["2026-12-17-120000", "x; reboot"], executor: ex)
        #expect(bad.status == -1 && seen.value.count == 1)
    }
}
