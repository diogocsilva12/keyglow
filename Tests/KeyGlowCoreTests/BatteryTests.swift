import IOKit.ps
import Testing
@testable import KeyGlowCore

@MainActor
@Suite struct BatteryTests {
    private func isLow(_ charge: Int, state: String = kIOPSBatteryPowerValue, type: String = kIOPSInternalBatteryType) -> Bool {
        SystemBattery.isLow([
            kIOPSTypeKey: type, kIOPSPowerSourceStateKey: state,
            kIOPSCurrentCapacityKey: charge, kIOPSMaxCapacityKey: 100,
        ])
    }

    @Test func isLowOnlyWhenNearlyEmptyAndUnplugged() {
        #expect(isLow(20))
        #expect(isLow(3))
        #expect(!isLow(21))
        #expect(!isLow(3, state: kIOPSACPowerValue))
        #expect(!isLow(3, type: kIOPSUPSType))
        #expect(!SystemBattery.isLow([:]))
    }
}
