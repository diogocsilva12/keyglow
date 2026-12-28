import Foundation

/// Sound is measured in hops of a hundredth of a second.
private let hopsPerSecond = 100.0

/// Turns music into brightness as it plays: hits flare, loud parts shine, and calm parts glow softly.
/// Everything is judged next to what the song did recently, so it suits any style and volume.
struct MusicFollower {
    /// The light never goes fully dark, so the keys stay readable in the pauses.
    static let dimmest = 0.15

    /// Perceived brightness, from `dimmest` to 1.
    private(set) var level = dimmest

    /// Any music stays below three flashes per second, for photosensitive safety. A flash is a
    /// change of at least a tenth of full light output, so changes smaller than that are free.
    static let shortestGapBetweenFlares = 0.34
    static let smallChange = 0.09
    private static let smallestFlare = 0.1
    /// A change must also be this large next to the song's recent flares. Without this, a faint
    /// sound just before a drum hit would use up the flare that the hit needs.
    private static let worthwhileShare = 0.6
    /// How long a flare may keep climbing, in seconds. It holds its peak until then.
    private static let attackTime = 0.06

    /// Seconds to fade from full to dark, so that a hit glows instead of flickering.
    private static let fadeTime = 0.4
    /// The brightness of a loud part, of which only a new hit reaches the rest.
    private static let sustained = 0.9

    private var bands: [Band]
    private let samplesPerHop: Int
    private var samplesInHop = 0
    /// Where the music is within the song so far, which adapts slowly, and within the last few seconds.
    private var song = RecentRange(adaptation: (fall: 0.02, rise: 0.01))
    private var moment = RecentRange(adaptation: (fall: 0.1, rise: 0.3))
    private var strongestHit = smallestHit
    /// The song's recent height, 0...1. It drops within a few seconds when the music turns calm.
    private var busyness = 0.0

    private var secondsSinceFlare = Double.infinity
    private var strongestFlare = 0.0
    /// The lowest level since the last flare.
    private var trough = dimmest

    /// Keeps a faint waver in a held note from counting as a hit.
    private static let smallestHit = 0.03

    init(sampleRate: Double) {
        // Bass, low mids, voice and cymbals count the same: a drum beat is mostly bass, but a
        // violin or an acoustic guitar has none.
        bands = [75, 300, 1_200, 5_000].map { Band(center: $0, sampleRate: sampleRate) }
        samplesPerHop = Int(sampleRate / hopsPerSecond)
    }

    /// Takes the next mono sample.
    mutating func process(_ sample: Double) {
        for index in bands.indices { bands[index].add(sample) }
        samplesInHop += 1
        guard samplesInHop == samplesPerHop else { return }
        samplesInHop = 0
        for index in bands.indices { bands[index].finishHop(sampleCount: samplesPerHop) }
        follow()
    }

    private mutating func follow() {
        let presence = bands.map(\.presence).max()!
        let height = presence * song.position(of: average(\.overall))
        busyness = max(height, busyness - 0.4 / hopsPerSecond)

        let rise = average(\.rise)
        strongestHit = max(rise, strongestHit * (1 - 0.2 / hopsPerSecond), Self.smallestHit)
        let shine = height * (Self.sustained + (1 - Self.sustained) * rise / strongestHit)

        // Next to a loud part, a calm one would be almost dark. So the calmer the song gets, the
        // more the light glows and follows the soft notes on their own scale.
        let calmGlow = presence * (1 - busyness * busyness)
            * (0.2 + 0.4 * moment.position(of: average(\.momentary)))
        move(towards: Self.dimmest + (1 - Self.dimmest) * max(shine, calmGlow))
    }

    private func average(_ measure: KeyPath<Band, Double>) -> Double {
        bands.reduce(0) { $0 + $1[keyPath: measure] } / Double(bands.count)
    }

    private mutating func move(towards target: Double) {
        secondsSinceFlare += 1 / hopsPerSecond
        strongestFlare *= 1 - 0.25 / hopsPerSecond
        let isClimbing = secondsSinceFlare < Self.attackTime
        guard target > level else {
            // Fading and climbing again within one hit would be a second flash.
            guard !isClimbing else { return }
            level = max(target, level - 1 / (Self.fadeTime * hopsPerSecond))
            trough = min(trough, level)
            return
        }
        let troughOutput = pow(trough, perceptualGamma)
        let change = pow(target, perceptualGamma) - troughOutput
        let isWorthwhile = change >= max(Self.smallestFlare, Self.worthwhileShare * strongestFlare)
        if change <= Self.smallChange {
            level = target
        } else if isClimbing || (secondsSinceFlare >= Self.shortestGapBetweenFlares && isWorthwhile) {
            if !isClimbing { secondsSinceFlare = 0 }
            strongestFlare = max(strongestFlare, change)
            level = target
            trough = target
        } else {
            level = max(level, pow(troughOutput + Self.smallChange, 1 / perceptualGamma))
        }
    }
}

/// Places a value between the recent extremes. The light can then use its full range, so a quiet
/// or heavily compressed song moves it as much as a loud, dynamic one.
private struct RecentRange {
    /// How far each extreme moves back per second.
    let adaptation: (fall: Double, rise: Double)
    private var high = 0.0
    private var low = 0.0

    init(adaptation: (fall: Double, rise: Double)) { self.adaptation = adaptation }

    /// Steady sound counts as high, so that music without quiet gaps stays bright.
    mutating func position(of value: Double) -> Double {
        high = max(value, high - adaptation.fall / hopsPerSecond)
        low = min(value, low + adaptation.rise / hopsPerSecond)
        return max(0, 1 - (high - value) / max(high - low, 0.3))
    }
}

/// Measures one frequency band's loudness compared with its own recent peaks.
private struct Band {
    /// Loudness next to the long-term and recent peaks, from zero when silent to one at the peak.
    private(set) var overall = 0.0
    private(set) var momentary = 0.0
    /// How much `overall` grew within the last few hops.
    private(set) var rise = 0.0
    /// Whether there is sound at all, from zero to one.
    private(set) var presence = 0.0

    /// How far below its peak a band counts as silent, as a natural log of energy. About 24 dB.
    private static let range = 5.5
    /// The lowest peak, around -55 dB, so that background hiss does not count as music.
    private static let quietest = log(3e-6)

    // Band-pass filter coefficients and state.
    private let gain, a1, a2: Double
    private var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0

    private var energy = 0.0
    private var smoothed = 0.0
    /// The loudest in a long while, and in the last few seconds.
    private var peak = Self.quietest
    private var recentPeak = Self.quietest
    private var secondsBelowPeak = 0.0
    private var lastHops = [0.0, 0, 0, 0]

    init(center: Double, sampleRate: Double) {
        let angle = 2 * Double.pi * center / sampleRate
        let alpha = sin(angle) / 1.4
        gain = alpha / (1 + alpha)
        a1 = -2 * cos(angle) / (1 + alpha)
        a2 = (1 - alpha) / (1 + alpha)
    }

    mutating func add(_ x: Double) {
        let y = gain * (x - x2) - a1 * y1 - a2 * y2
        (x2, x1, y2, y1) = (x1, x, y1, y)
        energy += y * y
    }

    mutating func finishHop(sampleCount: Int) {
        smoothed += 0.5 * (energy / Double(sampleCount) - smoothed)
        energy = 0
        let loudness = log(smoothed + 1e-12)

        // The long-term peak adapts slowly, so a quiet verse stays dimmer than the chorus before it.
        // After a while it hurries, because by then a quieter song is probably playing.
        secondsBelowPeak = loudness > peak - 1 ? 0 : secondsBelowPeak + 1 / hopsPerSecond
        peak = max(loudness, peak - (secondsBelowPeak > 20 ? 0.5 : 0.05) / hopsPerSecond, Self.quietest)
        recentPeak = max(loudness, recentPeak - 1.5 / hopsPerSecond, Self.quietest)

        overall = max(0, 1 - (peak - loudness) / Self.range)
        momentary = max(0, 1 - (recentPeak - loudness) / Self.range)
        presence = min(max(1 - (Self.quietest - loudness) / Self.range, 0), 1)
        rise = max(0, overall - lastHops.min()!)
        lastHops.removeFirst()
        lastHops.append(overall)
    }
}
