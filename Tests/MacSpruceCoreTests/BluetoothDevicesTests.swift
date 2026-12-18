import Testing
import Foundation
@testable import MacSpruceCore

@Suite struct BluetoothDevicesTests {
    @Test func parsesConnectedDevicesAndBattery() {
        let json = """
        {"SPBluetoothDataType":[{"device_connected":[
          {"AirPods Pro":{"device_batteryLevelLeft":"86%","device_batteryLevelRight":"90%"}},
          {"Magic Mouse":{"device_address":"AA"}}],
          "device_not_connected":[{"Old":{}}]}]}
        """
        let d = BluetoothDevices.parse(Data(json.utf8))
        #expect(d.map(\.name) == ["AirPods Pro", "Magic Mouse"])
        #expect(d[0].battery == 86)
        #expect(d[1].battery == nil)
        #expect(BluetoothDevices.parse(Data("x".utf8)).isEmpty)
    }
}
