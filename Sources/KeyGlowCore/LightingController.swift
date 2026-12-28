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
            time = 0
            refresh()
        }
    }

    /// Peak brightness, 0...1.
    public var intensity: Double {
        didSet {
            guard intensity != oldValue else { return }
            defaults.set(intensity, forKey: Key.intensity)
            refresh()
        }
    }

    public var speed: Double {
        didSet { defaults.set(speed, forKey: Key.speed) }
    }

    /// False while the music effect has nothing to follow: either nothing is playing, or macOS
    /// has not allowed KeyGlow to hear it. The two look the same from here.
    public private(set) var hasHeardMusic = false

    private enum Key {
        static let isOn = "isOn"
        static let effect = "effect"
        static let intensity = "intensity"
        static let speed = "speed"
        static let savedBrightness = "savedBrightness"
        static let savedAutoBrightness = "savedAutoBrightness"
    }

    private static let framesPerSecond = 30.0

    @ObservationIgnored private let backlight: any Backlight
    @ObservationIgnored private let keyPresses: any KeyPressDetector
    @ObservationIgnored private let music: any MusicListener
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var time = 0.0
    @ObservationIgnored private var isAsleep = false
    @ObservationIgnored private var isListening = false
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var lastFrame = 0.0
    @ObservationIgnored private var activity: (any NSObjectProtocol)?

    public init(backlight: any Backlight, keyPresses: any KeyPressDetector, music: any MusicListener,
                defaults: UserDefaults = .standard) {
        self.backlight = backlight
        self.keyPresses = keyPresses
        self.music = music
        self.defaults = defaults
        isOn = defaults.object(forKey: Key.isOn) == nil || defaults.bool(forKey: Key.isOn)
        effect = defaults.string(forKey: Key.effect).flatMap(Effect.init) ?? .breathing
        intensity = defaults.object(forKey: Key.intensity) == nil
            ? 0.6 : min(max(defaults.double(forKey: Key.intensity), 0), 1)
        speed = defaults.object(forKey: Key.speed) == nil
            ? 1 : min(max(defaults.double(forKey: Key.speed), Self.speedRange.lowerBound), Self.speedRange.upperBound)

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
        refresh()
    }

    /// Picks up a brightness change made elsewhere, such as in Control Center.
    public func syncIntensityFromSystem() {
        guard isOn, effect == .steady else { return }
        intensity = min(max(backlight.brightness, 0), 1)
    }

    /// Listens afresh if no music has been heard yet. Permission granted in System Settings
    /// may not reach a session that is already running.
    public func retryListening() {
        guard isListening, !hasHeardMusic else { return }
        music.stop()
        music.start()
    }

    /// Moves the current effect forward and writes the resulting brightness.
    func advance(by seconds: Double) {
        if effect.isTriggeredByKeys, keyPresses.wasKeyPressed() {
            time = 0
        } else {
            time += seconds * speed
        }
        if isListening, !hasHeardMusic, music.hasHeardSound { hasHeardMusic = true }
        writeFrame()
    }

    private func takeControl() {
        // Settings still saved here mean the last run ended without restoring them. Keep those:
        // the current values are ours, not the user's.
        if defaults.object(forKey: Key.savedBrightness) == nil {
            defaults.set(backlight.brightness, forKey: Key.savedBrightness)
            defaults.set(backlight.isAutoBrightnessEnabled, forKey: Key.savedAutoBrightness)
        }
        backlight.setAutoBrightness(false)
        refresh()
    }

    private func releaseControl() {
        setListening(false)
        stopAnimating()
        backlight.setBrightness(defaults.double(forKey: Key.savedBrightness), persist: true)
        backlight.setAutoBrightness(defaults.bool(forKey: Key.savedAutoBrightness))
        defaults.removeObject(forKey: Key.savedBrightness)
        defaults.removeObject(forKey: Key.savedAutoBrightness)
    }

    /// Core Audio keeps the Mac awake while listening, so this stops whenever the light is not needed.
    private func setListening(_ shouldListen: Bool) {
        guard shouldListen != isListening else { return }
        isListening = shouldListen
        hasHeardMusic = false
        shouldListen ? music.start() : music.stop()
    }

    private func refresh() {
        setListening(isOn && !isAsleep && effect.followsMusic)
        guard isOn, !isAsleep else { return stopAnimating() }
        writeFrame()
        effect.isAnimated ? startAnimating() : stopAnimating()
    }

    private func writeFrame() {
        // The hardware scale is linear in light output, but eyes are not. Squaring (roughly)
        // the curve makes fades look even. Intensity stays linear to match the macOS slider.
        let level = effect.followsMusic ? music.level : effect.level(at: time)
        backlight.setBrightness(intensity * pow(level, perceptualGamma), persist: false)
    }

    private func startAnimating() {
        guard timer == nil else { return }
        backlight.setIdleDimmingSuspended(true)
        // Without this, App Nap throttles the timer whenever the panel is closed.
        activity = ProcessInfo.processInfo.beginActivity(
            options: .userInitiatedAllowingIdleSystemSleep, reason: "Animating the keyboard light")
        lastFrame = ProcessInfo.processInfo.systemUptime
        let timer = Timer(timeInterval: 1 / Self.framesPerSecond, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.timerFired() }
        }
        // Common modes keep the effect running while a slider is being dragged.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func timerFired() {
        let now = ProcessInfo.processInfo.systemUptime
        advance(by: now - lastFrame)
        lastFrame = now
    }

    private func stopAnimating() {
        guard let timer else { return }
        timer.invalidate()
        self.timer = nil
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        backlight.setIdleDimmingSuspended(false)
    }
}
