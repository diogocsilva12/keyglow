import Foundation
import Observation

/// Converts perceived brightness to light output.
let perceptualGamma = 2.2

/// Owns the keyboard light while switched on, and hands it back to macOS when switched off.
@MainActor
@Observable
public final class LightingController {
    /// The top speed keeps every effect below three flashes per second, for photosensitive safety.
    public static let speedRange = 0.25...2.0

    public var isOn: Bool {
        didSet {
            guard isOn != oldValue else { return }
            defaults.set(isOn, forKey: Key.isOn)
            isOn ? takeControl() : releaseControl()
        }
    }

    public var effect: Effect {
        didSet {
            guard effect != oldValue else { return }
            defaults.set(effect.rawValue, forKey: Key.effect)
            hasHeardMusic = false
            restart()
        }
    }

    /// Peak brightness, 0...1.
    public var intensity: Double {
        didSet {
            guard intensity != oldValue else { return }
            defaults.set(intensity, forKey: Key.intensity)
            wake()
        }
    }

    public var speed: Double {
        didSet {
            defaults.set(speed, forKey: Key.speed)
            wake()
        }
    }

    /// The length of a focus session. Changing it starts a new one.
    public var focusMinutes: Double {
        didSet {
            guard focusMinutes != oldValue else { return }
            defaults.set(focusMinutes, forKey: Key.focusMinutes)
            restart()
        }
    }

    /// Whole seconds until the focus session is over, rounded up.
    public private(set) var focusSecondsLeft = 0

    /// Stops the focus session's clock, and holds the light where it is.
    public var isFocusPaused = false {
        didSet { wake() }
    }

    /// Seconds without using the keyboard or pointer until the light turns off, or nil to leave it on.
    public var idleLimit: Double? {
        didSet {
            defaults.set(idleLimit, forKey: Key.idleLimit)
            wake()
        }
    }

    public var dimsOnLowBattery: Bool {
        didSet {
            defaults.set(dimsOnLowBattery, forKey: Key.dimsOnLowBattery)
            wake()
        }
    }

    /// Keeps a faint glow in the effects that would otherwise go dark in between.
    public var staysFaintlyLit: Bool {
        didSet {
            defaults.set(staysFaintlyLit, forKey: Key.staysFaintlyLit)
            wake()
        }
    }

    /// False while the music effect has nothing to follow: either nothing is playing, or macOS
    /// has not allowed KeyGlow to hear it. The two look the same from here.
    public private(set) var hasHeardMusic = false

    private enum Key {
        static let isOn = "isOn"
        static let effect = "effect"
        static let intensity = "intensity"
        static let speed = "speed"
        static let focusMinutes = "focusMinutes"
        static let idleLimit = "idleLimit"
        static let dimsOnLowBattery = "dimsOnLowBattery"
        static let staysFaintlyLit = "staysFaintlyLit"
        static let savedBrightness = "savedBrightness"
        static let savedAutoBrightness = "savedAutoBrightness"
    }

    public static let focusRange = 5.0...90

    private static let frameTime = 1 / 30.0
    /// While nothing moves, this is often enough to notice typing.
    private static let watchTime = 0.1
    /// The share of the light output that is left on a low battery.
    private static let lowBatteryDimming = 0.25
    /// The perceived brightness that `staysFaintlyLit` keeps, which is that of Key Pulse at rest.
    private static let faintGlow = 0.2

    @ObservationIgnored private let backlight: any Backlight
    @ObservationIgnored private let keyPresses: any KeyPressDetector
    @ObservationIgnored private let music: any MusicListener
    @ObservationIgnored private let battery: any Battery
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var time = 0.0
    @ObservationIgnored private var secondsSinceUse = 0.0
    /// The share of the light output in use, 0...1. It moves gradually towards `dimmingGoal`.
    @ObservationIgnored private var dimming = 1.0
    @ObservationIgnored private var isAsleep = false
    @ObservationIgnored private var isListening = false
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var lastTick = 0.0
    @ObservationIgnored private var activity: (any NSObjectProtocol)?

    public init(backlight: any Backlight, keyPresses: any KeyPressDetector, music: any MusicListener,
                battery: any Battery, defaults: UserDefaults = .standard) {
        self.backlight = backlight
        self.keyPresses = keyPresses
        self.music = music
        self.battery = battery
        self.defaults = defaults
        isOn = defaults.object(forKey: Key.isOn) == nil || defaults.bool(forKey: Key.isOn)
        effect = defaults.string(forKey: Key.effect).flatMap(Effect.init) ?? .breathing
        intensity = defaults.object(forKey: Key.intensity) == nil
            ? 0.6 : min(max(defaults.double(forKey: Key.intensity), 0), 1)
        speed = defaults.object(forKey: Key.speed) == nil
            ? 1 : min(max(defaults.double(forKey: Key.speed), Self.speedRange.lowerBound), Self.speedRange.upperBound)
        focusMinutes = defaults.object(forKey: Key.focusMinutes) == nil
            ? 25 : min(max(defaults.double(forKey: Key.focusMinutes), Self.focusRange.lowerBound), Self.focusRange.upperBound)
        idleLimit = defaults.object(forKey: Key.idleLimit) as? Double
        dimsOnLowBattery = defaults.bool(forKey: Key.dimsOnLowBattery)
        staysFaintlyLit = defaults.bool(forKey: Key.staysFaintlyLit)

        battery.onChange = { [weak self] in self?.refresh() }
        if isOn {
            takeControl()
        } else if defaults.object(forKey: Key.savedBrightness) != nil {
            releaseControl()
        }
    }

    /// Call before the app quits so macOS gets its own settings back.
    public func shutDown() {
        if isOn { releaseControl() }
    }

    /// Stops driving the light while the Mac or its display sleeps, and resumes afterwards.
    public func setAsleep(_ asleep: Bool) {
        isAsleep = asleep
        wake()
    }

    public func panelDidOpen() {
        syncIntensityFromSystem()
        retryListening()
        wake()
    }

    /// Starts the effect from its beginning, which for a focus session is its full length.
    public func restart() {
        time = 0
        lastTick = Self.now
        updateFocusSecondsLeft()
        isFocusPaused = false
    }

    /// Picks up a brightness change made elsewhere, such as in Control Center.
    func syncIntensityFromSystem() {
        guard isOn, effect == .steady, dimming == 1 else { return }
        intensity = min(max(backlight.brightness, 0), 1)
    }

    /// Listens afresh if no music has been heard yet. Permission granted in System Settings
    /// may not reach a session that is already running.
    func retryListening() {
        guard isListening, !hasHeardMusic else { return }
        music.stop()
        music.start()
    }

    /// Moves the current effect forward and writes the resulting brightness.
    func advance(by seconds: Double) {
        let wasKeyPressed = (effect.isTriggeredByKeys || idleLimit != nil) && keyPresses.wasKeyPressed()
        if effect.isTriggeredByKeys, wasKeyPressed {
            time = 0
        } else if !effect.isTimer {
            time += seconds * speed
        } else if !isFocusPaused {
            time += seconds
        }
        updateFocusSecondsLeft()
        if isListening, !hasHeardMusic, music.hasHeardSound { hasHeardMusic = true }

        let wasIdle = isIdle
        let wasUsed = wasKeyPressed || idleLimit != nil && keyPresses.wasPointerUsed()
        secondsSinceUse = wasUsed ? 0 : secondsSinceUse + seconds
        if isIdle, !wasIdle {
            // Otherwise a change made with the brightness keys would be lost when the light returns.
            let elapsed = secondsSinceUse
            syncIntensityFromSystem()
            secondsSinceUse = elapsed
        }

        let lastDimming = dimming
        // Off within two seconds, and back at once.
        dimming = min(max(dimmingGoal, dimming - seconds / 2), dimming + seconds * 5)
        // A steady light is written only when it changes, so that the brightness keys keep working.
        if effect.isAnimated && dimming > 0 || dimming != lastDimming { writeFrame() }
        updateActivity()
    }

    private var isIdle: Bool { idleLimit.map { secondsSinceUse >= $0 } ?? false }

    private var dimmingGoal: Double {
        let overtime = time - focusMinutes * 60
        // The end of a focus session has to be seen, even by someone who is not using the Mac.
        if effect.isTimer, overtime >= 0, overtime < Effect.focusPulseTime { return 1 }
        if isIdle { return 0 }
        return dimsOnLowBattery && battery.isLow ? Self.lowBatteryDimming : 1
    }

    /// Changing something counts as use, so that the result can be seen.
    private func wake() {
        secondsSinceUse = 0
        refresh()
    }

    private func updateFocusSecondsLeft() {
        let seconds = max(0, Int((focusMinutes * 60 - time).rounded(.up)))
        if effect.isTimer, seconds != focusSecondsLeft { focusSecondsLeft = seconds }
    }

    private func takeControl() {
        // Settings still saved here mean the last run ended without restoring them. Keep those:
        // the current values are ours, not the user's.
        if defaults.object(forKey: Key.savedBrightness) == nil {
            defaults.set(backlight.brightness, forKey: Key.savedBrightness)
            defaults.set(backlight.isAutoBrightnessEnabled, forKey: Key.savedAutoBrightness)
        }
        backlight.setAutoBrightness(false)
        restart()
    }

    private func releaseControl() {
        setListening(false)
        stopTicking()
        backlight.setBrightness(defaults.double(forKey: Key.savedBrightness), persist: true)
        backlight.setAutoBrightness(defaults.bool(forKey: Key.savedAutoBrightness))
        defaults.removeObject(forKey: Key.savedBrightness)
        defaults.removeObject(forKey: Key.savedAutoBrightness)
    }

    /// Core Audio keeps the Mac awake while listening, so this stops whenever the light is not needed.
    private func setListening(_ shouldListen: Bool) {
        guard shouldListen != isListening else { return }
        isListening = shouldListen
        shouldListen ? music.start() : music.stop()
    }

    private func refresh() {
        updateActivity()
        if isOn, !isAsleep { writeFrame() }
    }

    /// Runs the timer only as often as the light needs it, and listens only while the light shows.
    private func updateActivity() {
        let isRunning = isOn && !isAsleep
        let isDark = dimming == 0 && dimmingGoal == 0
        setListening(isRunning && effect.followsMusic && !isDark)
        if isRunning, effect.isAnimated && !isDark || dimming != dimmingGoal {
            tick(every: Self.frameTime)
        } else if isRunning, idleLimit != nil {
            tick(every: Self.watchTime)
        } else {
            stopTicking()
        }
    }

    private func writeFrame() {
        // The hardware scale is linear in light output, but eyes are not. Squaring (roughly)
        // the curve makes fades look even. Intensity stays linear to match the macOS slider.
        let level = switch effect {
        case .music: music.level
        case .focus: Effect.focusLevel(at: time, length: focusMinutes * 60)
        case _ where staysFaintlyLit && effect.goesDark:
            Self.faintGlow + (1 - Self.faintGlow) * effect.level(at: time)
        default: effect.level(at: time)
        }
        backlight.setBrightness(intensity * dimming * pow(level, perceptualGamma), persist: false)
    }

    private func tick(every interval: Double) {
        guard timer?.timeInterval != interval else { return }
        if timer == nil {
            backlight.setIdleDimmingSuspended(true)
            // Without this, App Nap throttles the timer whenever the panel is closed.
            activity = ProcessInfo.processInfo.beginActivity(
                options: .userInitiatedAllowingIdleSystemSleep, reason: "Animating the keyboard light")
            // A focus session goes on while the display sleeps. Other effects just pause.
            if effect.isTimer, !isFocusPaused { time += Self.now - lastTick }
            lastTick = Self.now
        }
        timer?.invalidate()
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.timerFired() }
        }
        // Common modes keep the effect running while a slider is being dragged.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func timerFired() {
        let now = Self.now
        let elapsed = now - lastTick
        lastTick = now
        advance(by: elapsed)
    }

    /// In seconds. Unlike the system uptime, it goes on while the Mac sleeps.
    private static var now: Double { Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1_000_000_000 }

    private func stopTicking() {
        guard let timer else { return }
        timer.invalidate()
        self.timer = nil
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        backlight.setIdleDimmingSuspended(false)
    }
}
