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

@MainActor
private final class FakeMusic: MusicListener {
    var isListening = false
    var starts = 0
    var level = 0.0
    var hasHeardSound = false

    func start() { isListening = true; starts += 1 }
    func stop() { isListening = false }
}

/// Serialized because the tests share one defaults suite.
@MainActor
@Suite(.serialized) struct LightingControllerTests {
    private let light = FakeBacklight()
    private let keys = FakeKeys()
    private let music = FakeMusic()
    private let defaults: UserDefaults

    init() {
        let suite = "KeyGlowTests"
        defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
    }

    private func makeController(_ effect: Effect, intensity: Double = 1) -> LightingController {
        defaults.set(effect.rawValue, forKey: "effect")
        defaults.set(intensity, forKey: "intensity")
        return LightingController(backlight: light, keyPresses: keys, music: music, defaults: defaults)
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

        let relaunched = LightingController(backlight: light, keyPresses: keys, music: music, defaults: defaults)
        relaunched.shutDown()
        #expect(light.brightness == 0.2)
        #expect(light.isAutoBrightnessEnabled)
        withExtendedLifetime(crashed) {}
    }

    @Test func staysOffWhenRelaunchedOff() {
        makeController(.breathing).isOn = false
        light.writes = []
        let relaunched = LightingController(backlight: light, keyPresses: keys, music: music, defaults: defaults)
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

    @Test func musicSetsTheBrightness() {
        let controller = makeController(.music, intensity: 0.5)
        var seen: [Double] = []
        for level in [0, 0.4, 0.8, 1] {
            music.level = level
            controller.advance(by: 1.0 / 30)
            seen.append(light.brightness)
        }
        #expect(seen == seen.sorted())
        #expect(seen.first == 0)
        #expect(seen.last == 0.5)
        controller.shutDown()
    }

    /// Listening keeps the Mac awake, so it must never outlast its use.
    @Test func listensOnlyWhileTheMusicEffectIsShowing() {
        let controller = makeController(.breathing)
        #expect(!music.isListening)
        controller.effect = .music
        #expect(music.isListening)

        controller.setAsleep(true)
        #expect(!music.isListening)
        controller.setAsleep(false)
        #expect(music.isListening)

        controller.isOn = false
        #expect(!music.isListening)
        controller.isOn = true
        #expect(music.isListening)

        controller.shutDown()
        #expect(!music.isListening)
    }

    @Test func retriesListeningOnlyUntilMusicIsHeard() {
        let controller = makeController(.music)
        controller.retryListening()
        #expect(music.starts == 2)
        #expect(!controller.hasHeardMusic)

        music.hasHeardSound = true
        controller.advance(by: 1.0 / 30)
        #expect(controller.hasHeardMusic)
        controller.retryListening()
        #expect(music.starts == 2)

        controller.effect = .breathing
        controller.retryListening()
        #expect(!music.isListening)
        controller.shutDown()
    }
}
