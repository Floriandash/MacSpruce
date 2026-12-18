import Testing
import Foundation
@testable import MacSpruceCore

@Suite struct SpeedTestTests {
    @Test func parsesNetworkQualityJSON() {
        let r = SpeedTest.parse(Data(#"{"dl_throughput":93000000,"ul_throughput":12000000,"responsiveness":1}"#.utf8))
        #expect(r == SpeedTest.Result(down: 93_000_000, up: 12_000_000))
        #expect(SpeedTest.parse(Data("x".utf8)) == nil)
        #expect(SpeedTest.format(93_000_000) == "93 Mb/s")
    }
}
