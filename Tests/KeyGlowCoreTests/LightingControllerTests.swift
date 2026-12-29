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

    var isPointerUsed = false
    func wasPointerUsed() -> Bool {
        defer { isPointerUsed = false }
        return isPointerUsed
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

@MainActor
private final class FakeBattery: Battery {
    var isLow = false { didSet { onChange?() } }
    var onChange: (() -> Void)?
}

/// Serialized because the tests share one defaults suite.
@MainActor
@Suite(.serialized) struct LightingControllerTests {
    private let light = FakeBacklight()
    private let keys = FakeKeys()
    private let music = FakeMusic()
    private let battery = FakeBattery()
    private let defaults: UserDefaults

    init() {
        let suite = "KeyGlowTests"
        defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
    }

    private func makeController(_ effect: Effect, intensity: Double = 1) -> LightingController {
        defaults.set(effect.rawValue, forKey: "effect")
        defaults.set(intensity, forKey: "intensity")
        return LightingController(backlight: light, keyPresses: keys, music: music,
                           battery: battery, defaults: defaults)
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

        let relaunched = LightingController(backlight: light, keyPresses: keys, music: music,
                           battery: battery, defaults: defaults)
        relaunched.shutDown()
        #expect(light.brightness == 0.2)
        #expect(light.isAutoBrightnessEnabled)
        withExtendedLifetime(crashed) {}
    }

    @Test func staysOffWhenRelaunchedOff() {
        makeController(.breathing).isOn = false
        light.writes = []
        let relaunched = LightingController(backlight: light, keyPresses: keys, music: music,
                           battery: battery, defaults: defaults)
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

    private func run(_ controller: LightingController, seconds: Double) {
        for _ in 0..<Int((seconds * 30).rounded()) { controller.advance(by: 1.0 / 30) }
    }

    @Test(arguments: [Effect.steady, .candle, .keyPulse, .music])
    func turnsOffWithoutTypingUntilTheNextKeyPress(effect: Effect) {
        music.level = 0.8
        let controller = makeController(effect)
        controller.idleLimit = 60
        run(controller, seconds: 59)
        #expect(light.brightness > 0)
        run(controller, seconds: 4)
        #expect(light.brightness == 0)
        run(controller, seconds: 600)
        #expect(light.brightness == 0)

        keys.isPressed = true
        run(controller, seconds: 0.5)
        #expect(light.brightness > 0.02)
        controller.shutDown()
    }

    @Test(arguments: Effect.allCases)
    func usingThePointerTurnsTheLightBackOn(effect: Effect) {
        music.level = 0.8
        let controller = makeController(effect)
        controller.idleLimit = 60
        run(controller, seconds: 70)
        #expect(light.brightness == 0)

        light.writes = []
        keys.isPointerUsed = true
        run(controller, seconds: 2)
        #expect(light.writes.max()! > 0.02)
        controller.shutDown()
    }

    @Test func usingThePointerKeepsTheLightOn() {
        let controller = makeController(.steady)
        controller.idleLimit = 10
        for _ in 0..<10 {
            run(controller, seconds: 8)
            keys.isPointerUsed = true
        }
        #expect(light.brightness == 1)
        controller.shutDown()
    }

    @Test func thePointerDoesNotSetOffKeyPulse() {
        let controller = makeController(.keyPulse)
        controller.idleLimit = 60
        run(controller, seconds: 5)
        let glow = light.brightness
        keys.isPointerUsed = true
        run(controller, seconds: 0.2)
        #expect(light.brightness == glow)
        keys.isPressed = true
        run(controller, seconds: 0.1)
        #expect(light.brightness > glow)
        controller.shutDown()
    }

    @Test func typingKeepsTheLightOn() {
        let controller = makeController(.steady)
        controller.idleLimit = 10
        for _ in 0..<10 {
            run(controller, seconds: 8)
            keys.isPressed = true
        }
        #expect(light.brightness == 1)
        controller.shutDown()
    }

    @Test func staysOnWithoutAnIdleLimit() {
        let controller = makeController(.steady)
        run(controller, seconds: 3_600)
        #expect(light.brightness == 1)
        #expect(!light.isIdleDimmingSuspended)
        controller.shutDown()
    }

    /// Changing a setting with the trackpad has to show, even though nobody is typing.
    @Test func changingASettingTurnsTheLightBackOn() {
        let controller = makeController(.steady)
        controller.idleLimit = 10
        run(controller, seconds: 20)
        #expect(light.brightness == 0)
        controller.intensity = 0.5
        run(controller, seconds: 1)
        #expect(light.brightness == 0.5)

        run(controller, seconds: 20)
        #expect(light.brightness == 0)
        controller.idleLimit = nil
        run(controller, seconds: 60)
        #expect(light.brightness == 0.5)
        controller.shutDown()
    }

    /// Core Audio keeps the Mac awake while listening, so a dark keyboard must not listen.
    @Test func stopsListeningWhileTheLightIsOff() {
        let controller = makeController(.music)
        controller.idleLimit = 10
        run(controller, seconds: 5)
        #expect(music.isListening)
        run(controller, seconds: 10)
        #expect(!music.isListening)
        keys.isPressed = true
        run(controller, seconds: 0.1)
        #expect(music.isListening)
        controller.shutDown()
    }

    @Test func brightnessKeysKeepWorkingWithAnIdleLimit() {
        let controller = makeController(.steady, intensity: 0.5)
        controller.idleLimit = 10
        run(controller, seconds: 1)
        light.brightness = 0.8
        run(controller, seconds: 5)
        #expect(light.brightness == 0.8)

        run(controller, seconds: 10)
        #expect(light.brightness == 0)
        // Opening the panel now must not take the dark keyboard for a chosen brightness.
        controller.panelDidOpen()
        run(controller, seconds: 1)
        #expect(light.brightness == 0.8)
        controller.shutDown()
    }

    @Test func dimsOnALowBatteryOnlyIfAsked() {
        let controller = makeController(.steady)
        battery.isLow = true
        run(controller, seconds: 3)
        #expect(light.brightness == 1)

        controller.dimsOnLowBattery = true
        run(controller, seconds: 3)
        #expect(light.brightness == 0.25)
        controller.panelDidOpen()
        #expect(controller.intensity == 1)

        battery.isLow = false
        run(controller, seconds: 3)
        #expect(light.brightness == 1)
        controller.shutDown()
    }

    @Test func focusFadesThenPulsesThenRests() {
        let controller = makeController(.focus)
        controller.focusMinutes = 5
        controller.speed = 2
        #expect(light.brightness == 1)
        #expect(controller.focusSecondsLeft == 300)

        light.writes = []
        run(controller, seconds: 299)
        #expect(light.writes == light.writes.sorted(by: >))
        #expect(light.brightness < 0.1)
        #expect((1...2).contains(controller.focusSecondsLeft))

        light.writes = []
        run(controller, seconds: 30)
        #expect(light.writes.max()! > 0.95)
        #expect(controller.focusSecondsLeft == 0)

        run(controller, seconds: 5)
        light.writes = []
        run(controller, seconds: 60)
        #expect(Set(light.writes).count == 1)

        controller.restart()
        #expect(light.brightness == 1)
        #expect(controller.focusSecondsLeft == 300)
        controller.shutDown()
    }

    @Test func theEndOfAFocusSessionShowsWithoutTypingOnALowBattery() {
        let controller = makeController(.focus)
        controller.focusMinutes = 5
        controller.idleLimit = 10
        controller.dimsOnLowBattery = true
        battery.isLow = true
        run(controller, seconds: 298)
        #expect(light.brightness == 0)

        light.writes = []
        run(controller, seconds: 20)
        #expect(light.writes.max()! > 0.95)
        run(controller, seconds: 20)
        #expect(light.brightness == 0)
        controller.shutDown()
    }

    @Test func focusGoesOnWhileTheDisplaySleeps() {
        let controller = makeController(.focus)
        controller.focusMinutes = 5
        controller.setAsleep(true)
        Thread.sleep(forTimeInterval: 0.2)
        controller.setAsleep(false)
        // A fifth of a second into a fade that takes five minutes.
        #expect(light.brightness < pow(1 - 0.7 * 0.19 / 300, 2.2))
        #expect(light.brightness > 0.99)
        controller.shutDown()
    }

    @Test func pausingHoldsTheFocusSession() {
        let controller = makeController(.focus)
        controller.focusMinutes = 5
        run(controller, seconds: 100)
        let secondsLeft = controller.focusSecondsLeft
        let brightness = light.brightness

        controller.isFocusPaused = true
        run(controller, seconds: 1_000)
        controller.setAsleep(true)
        Thread.sleep(forTimeInterval: 0.05)
        controller.setAsleep(false)
        #expect(controller.focusSecondsLeft == secondsLeft)
        #expect(light.brightness == brightness)

        controller.isFocusPaused = false
        run(controller, seconds: 50)
        #expect(abs(controller.focusSecondsLeft - (secondsLeft - 50)) <= 1)
        #expect(light.brightness < brightness)

        controller.isFocusPaused = true
        controller.restart()
        #expect(!controller.isFocusPaused)
        #expect(controller.focusSecondsLeft == 300)
        controller.shutDown()
    }

    @Test(arguments: Effect.allCases)
    func neverGoesFullyDarkIfAsked(effect: Effect) {
        music.level = 0.15
        let controller = makeController(effect)
        controller.staysFaintlyLit = true
        light.writes = []
        run(controller, seconds: 20)
        // Steady is written only when it changes. The music level is made up, and set above.
        #expect((light.writes.min() ?? light.brightness) > (effect.followsMusic ? 0.01 : 0.028))
        if effect.goesDark { #expect(light.writes.max()! > 0.8) }

        controller.idleLimit = 10
        run(controller, seconds: 13)
        #expect(light.brightness == 0)
        controller.shutDown()
    }

    @Test(arguments: Effect.allCases.filter(\.goesDark))
    func goesDarkUnlessAsked(effect: Effect) {
        let controller = makeController(effect)
        #expect(!controller.staysFaintlyLit)
        light.writes = []
        run(controller, seconds: 20)
        #expect(light.writes.min()! < 0.01)
        controller.shutDown()
    }

    @Test func intensityZeroStaysOffEvenWithTheFaintGlow() {
        let controller = makeController(.breathing, intensity: 0)
        controller.staysFaintlyLit = true
        light.writes = []
        run(controller, seconds: 5)
        #expect(light.writes.allSatisfy { $0 == 0 })
        controller.shutDown()
    }

    @Test func remembersTheNewSettings() {
        let controller = makeController(.steady)
        #expect(controller.idleLimit == nil)
        #expect(!controller.dimsOnLowBattery)
        #expect(!controller.staysFaintlyLit)
        #expect(controller.focusMinutes == 25)
        controller.idleLimit = 300
        controller.dimsOnLowBattery = true
        controller.staysFaintlyLit = true
        controller.focusMinutes = 45
        controller.shutDown()

        let relaunched = makeController(.steady)
        #expect(relaunched.idleLimit == 300)
        #expect(relaunched.dimsOnLowBattery)
        #expect(relaunched.staysFaintlyLit)
        #expect(relaunched.focusMinutes == 45)
        relaunched.idleLimit = nil
        relaunched.shutDown()
        #expect(makeController(.steady).idleLimit == nil)
    }
}
