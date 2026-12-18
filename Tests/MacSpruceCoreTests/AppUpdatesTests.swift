import Foundation
import Testing
@testable import MacSpruceCore

@Suite("Mises à jour d'applications") struct AppUpdatesTests {
    func app(_ name: String, id: String, version: String, build: String? = nil, mas: Bool = false, feed: String? = nil) -> InstalledApp {
        InstalledApp(url: URL(fileURLWithPath: "/Applications/\(name).app"), name: name, bundleID: id, version: version, build: build,
                     size: 1, lastUsed: nil, isAppStore: mas, feedURL: feed.flatMap(URL.init(string:)))
    }

    @Test func versionComparison() {
        #expect(VersionCompare.isNewer("1.2.10", than: "1.2.9"))
        #expect(VersionCompare.isNewer("2.0", than: "1.99.9"))
        #expect(!VersionCompare.isNewer("1.0", than: "1.0.0"))
        #expect(!VersionCompare.isNewer("1.0", than: "1.1"))
    }

    @Test func appcastIgnoresBetaChannelAndReadsEnclosure() {
        let xml = """
        <rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel>
        <item><title>3.0 beta</title><sparkle:channel>beta</sparkle:channel><sparkle:shortVersionString>3.0b1</sparkle:shortVersionString><sparkle:version>300</sparkle:version></item>
        <item><title>2.5</title><sparkle:shortVersionString>2.5</sparkle:shortVersionString><sparkle:version>250</sparkle:version>
          <enclosure url="https://example.com/app-2.5.zip" length="1" type="application/zip"/></item>
        <item><enclosure url="https://example.com/app-2.4.zip" sparkle:version="240" sparkle:shortVersionString="2.4"/></item>
        </channel></rss>
        """
        let items = AppcastParser.parse(Data(xml.utf8))
        #expect(items.count == 2)
        #expect(items[0].shortVersion == "2.5" && items[0].downloadURL?.absoluteString == "https://example.com/app-2.5.zip")
        #expect(items[1].version == "240")
    }

    @Test func reportSeparatesUpdatesUpToDateAndUnknown() async {
        let apps = [
            app("Store", id: "com.vendor.store", version: "1.0", mas: true),
            app("StoreOK", id: "com.vendor.storeok", version: "2.0", mas: true),
            app("Spark", id: "com.vendor.spark", version: "1.0", build: "100", feed: "https://example.com/feed.xml"),
            app("Manual", id: "com.vendor.manual", version: "1.0"),
            app("Broken", id: "com.vendor.broken", version: "1.0", feed: "https://example.com/broken.xml")
        ]
        let fetch: AppUpdateChecker.Fetch = { url in
            let s = url.absoluteString
            if s.contains("itunes.apple.com") && s.contains("com.vendor.storeok") {
                return Data(#"{"results":[{"kind":"mac-software","version":"2.0","trackViewUrl":"https://apps.apple.com/x"}]}"#.utf8)
            }
            if s.contains("itunes.apple.com") {
                return Data(#"{"results":[{"kind":"mac-software","version":"1.5","trackViewUrl":"https://apps.apple.com/app/id1","releaseNotes":"Correctifs"}]}"#.utf8)
            }
            if s.hasSuffix("feed.xml") {
                return Data(#"<rss><channel><item><enclosure url="https://example.com/s.zip" sparkle:version="110" sparkle:shortVersionString="1.1"/></item></channel></rss>"#.utf8)
            }
            throw URLError(.cannotFindHost)
        }
        let r = await AppUpdateChecker.check(apps, country: "fr", fetch: fetch)
        #expect(r.updates.map(\.app.name) == ["Spark", "Store"])
        #expect(r.updates.first { $0.app.name == "Store" }?.latestVersion == "1.5")
        #expect(r.upToDate.map(\.name) == ["StoreOK"])
        #expect(r.unknown.map(\.name) == ["Manual"])
        #expect(r.failed.map(\.name) == ["Broken"])
        if case .sparkle(let u) = r.updates[0].source { #expect(u?.absoluteString == "https://example.com/s.zip") } else { Issue.record("source") }
    }

    @Test func iosOnlyListingIsNotTrusted() async {
        let a = app("AdBlock", id: "com.vendor.adblock", version: "13.2.2", mas: true)
        let fetch: AppUpdateChecker.Fetch = { _ in
            Data(#"{"results":[{"kind":"software","version":"13.2.3","trackViewUrl":"https://apps.apple.com/x"}]}"#.utf8)
        }
        let r = await AppUpdateChecker.check([a], country: "fr", fetch: fetch)
        #expect(r.updates.isEmpty)
        #expect(r.unknown.map(\.name) == ["AdBlock"])
    }
}
