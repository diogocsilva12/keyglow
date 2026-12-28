import Foundation
import Testing
@testable import KeyGlowCore

@MainActor
private final class FakeBacklight: Backlight {
    var brightness = 0.2
    var isAutoBrightnessEnabled = true
    var isIdleDimmingSuspended = false
    var writes: [Double] = []

    func setBrightness(_ value: Double, persist: Bool) {
        brightness = value
        writes.append(value)
    }
    func setAutoBrightness(_ enabled: Bool) { isAutoBrightnessEnabled = enabled }
    func setIdleDimmingSuspended(_ suspended: Bool) { isIdleDimmingSuspended = suspended }
}

@MainActor
private final class FakeKeys: KeyPressDetector {
    var isPressed = false
    func wasKeyPressed() -> Bool {
        defer { isPressed = false }
        return isPressed
    }
}

/// Serialized because the tests share one defaults suite.
@MainActor
@Suite(.serialized) struct LightingControllerTests {
    private let light = FakeBacklight()
    private let keys = FakeKeys()
    private let defaults: UserDefaults

    init() {
        let suite = "KeyGlowTests"
        defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
    }

    private func makeController(_ effect: Effect, intensity: Double = 1) -> LightingController {
        defaults.set(effect.rawValue, forKey: "effect")
        defaults.set(intensity, forKey: "intensity")
        return LightingController(backlight: light, keyPresses: keys, defaults: defaults)
    }

    @Test func takesOverAndHandsBack() {
        let controller = makeController(.steady, intensity: 0.5)
        #expect(light.brightness == 0.5)
        #expect(!light.isAutoBrightnessEnabled)

        controller.isOn = false
        #expect(light.brightness == 0.2)
        #expect(light.isAutoBrightnessEnabled)
    }

    @Test func leavesAutoBrightnessOffIfItWasOff() {
        light.isAutoBrightnessEnabled = false
        let controller = makeController(.breathing)
        controller.shutDown()
        #expect(!light.isAutoBrightnessEnabled)
    }

    @Test func restoresOriginalSettingsAfterACrash() {
        let crashed = makeController(.steady, intensity: 0.9)
        #expect(light.brightness == 0.9)

        let relaunched = LightingController(backlight: light, keyPresses: keys, defaults: defaults)
        relaunched.shutDown()
        #expect(light.brightness == 0.2)
        #expect(light.isAutoBrightnessEnabled)
        withExtendedLifetime(crashed) {}
    }

    @Test func staysOffWhenRelaunchedOff() {
        makeController(.breathing).isOn = false
        light.writes = []
        let relaunched = LightingController(backlight: light, keyPresses: keys, defaults: defaults)
        #expect(!relaunched.isOn)
        #expect(light.writes.isEmpty)
    }

    @Test func intensityCapsThePeak() {
        let controller = makeController(.breathing, intensity: 0.4)
        for _ in 0..<120 { controller.advance(by: 1.0 / 30) }
        #expect(light.writes.max()! <= 0.4)
        #expect(light.writes.max()! > 0.39)
        controller.shutDown()
    }

    @Test func changingSpeedDoesNotJump() {
        let controller = makeController(.breathing)
        controller.advance(by: 1)
        let before = light.brightness
        controller.speed = 2
        controller.advance(by: 0)
        #expect(light.brightness == before)
        controller.shutDown()
    }

    @Test func suspendsIdleDimmingOnlyWhileAnimating() {
        let controller = makeController(.breathing)
        #expect(light.isIdleDimmingSuspended)
        controller.effect = .steady
        #expect(!light.isIdleDimmingSuspended)
        controller.shutDown()
    }

    @Test func pausesDuringSleepAndResumes() {
        let controller = makeController(.breathing)
        controller.setAsleep(true)
        #expect(!light.isIdleDimmingSuspended)
        light.writes = []
        controller.intensity = 0.3
        #expect(light.writes.isEmpty)

        controller.setAsleep(false)
        #expect(light.isIdleDimmingSuspended)
        #expect(!light.writes.isEmpty)
        controller.shutDown()
    }

    @Test func picksUpOutsideChangesOnlyWhenSteady() {
        let controller = makeController(.steady, intensity: 0.5)
        light.brightness = 0.8
        controller.syncIntensityFromSystem()
        #expect(controller.intensity == 0.8)

        controller.effect = .breathing
        controller.syncIntensityFromSystem()
        #expect(controller.intensity == 0.8)
        controller.shutDown()
    }

    @Test func keyPressRestartsTheKeyPulse() {
        let controller = makeController(.keyPulse)
        for _ in 0..<60 { controller.advance(by: 1.0 / 30) }
        let resting = light.brightness
        #expect(resting < 0.05)

        keys.isPressed = true
        controller.advance(by: 1.0 / 30)
        #expect(light.brightness == 1)

        for _ in 0..<60 { controller.advance(by: 1.0 / 30) }
        #expect(light.brightness == resting)
        controller.shutDown()
    }

    @Test func otherEffectsIgnoreKeyPresses() {
        let controller = makeController(.breathing)
        controller.advance(by: 1)
        let before = light.brightness
        keys.isPressed = true
        controller.advance(by: 0)
        #expect(light.brightness == before)
        controller.shutDown()
    }
}
