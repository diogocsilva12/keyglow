import Foundation

/// Sound is measured in hops of a hundredth of a second.
private let hopsPerSecond = 100.0

/// Turns music into brightness as it plays: hits flare, loud parts shine, and calm parts glow softly.
struct MusicFollower {
    /// The light never goes fully dark, so the keys stay readable in the pauses.
    static let dimmest = 0.15

    /// Perceived brightness, from `dimmest` to 1.
    private(set) var level = dimmest

    /// Any music stays below three flashes per second, for photosensitive safety. A flash is a
    /// change of at least a tenth of full light output, so changes smaller than that are free.
    static let shortestGapBetweenFlares = 0.34
    static let smallChange = 0.09
    /// The smallest change worth a flare. Without this, a faint sound just before a drum hit
    /// would use up the flare that the hit needs.
    private static let smallestFlare = 0.25
    /// After this many seconds without a flare, a smaller change is worth one too. Soft notes need it.
    private static let quietGap = 0.6
    /// How long a flare may keep climbing, in seconds.
    private static let attackTime = 0.06

    /// Seconds to fade from full to dark, so that a hit glows instead of flickering.
    private static let fadeTime = 0.45

    private var bands: [Band]
    private let samplesPerHop: Int
    private var samplesInHop = 0
    /// Where the music is within the song so far, which adapts slowly, and within the last few seconds.
    private var song = RecentRange(adaptation: (fall: 0.03, rise: 0.05))
    private var moment = RecentRange(adaptation: (fall: 0.1, rise: 0.3))
    /// The song's recent height, 0...1. It drops within a few seconds when the music turns calm.
    private var busyness = 0.0
    private var secondsSinceFlare = Double.infinity
    /// The lowest level since the last flare.
    private var trough = dimmest

    init(sampleRate: Double) {
        // Bass counts most, because that is where the kick drum is.
        bands = [
            Band(center: 75, weight: 0.45, sampleRate: sampleRate),
            Band(center: 300, weight: 0.2, sampleRate: sampleRate),
            Band(center: 1_200, weight: 0.2, sampleRate: sampleRate),
            Band(center: 5_000, weight: 0.15, sampleRate: sampleRate),
        ]
        samplesPerHop = Int(sampleRate / hopsPerSecond)
    }

    /// Takes the next mono sample.
    mutating func process(_ sample: Double) {
        for index in bands.indices { bands[index].add(sample) }
        samplesInHop += 1
        guard samplesInHop == samplesPerHop else { return }
        samplesInHop = 0
        var overall = 0.0
        var momentary = 0.0
        var presence = 0.0
        for index in bands.indices {
            let band = bands[index].finishHop(sampleCount: samplesPerHop)
            overall += band.overall
            momentary += band.momentary
            presence = max(presence, band.presence)
        }

        let height = song.position(of: overall)
        busyness = max(height, busyness - 0.4 / hopsPerSecond)
        // Next to a loud part, a calm one would be almost dark. So the calmer the song gets, the
        // more the light glows and follows the soft notes on their own scale.
        let calmGlow = presence * (1 - busyness * busyness) * (0.3 + 0.4 * moment.position(of: momentary))
        move(towards: Self.dimmest + (1 - Self.dimmest) * max(height, calmGlow))
    }

    private mutating func move(towards target: Double) {
        secondsSinceFlare += 1 / hopsPerSecond
        guard target > level else {
            level = max(target, level - 1 / (Self.fadeTime * hopsPerSecond))
            trough = min(trough, level)
            return
        }
        let troughOutput = pow(trough, perceptualGamma)
        let change = pow(target, perceptualGamma) - troughOutput
        let isClimbing = secondsSinceFlare < Self.attackTime
        let isWorthIt = change >= Self.smallestFlare || secondsSinceFlare >= Self.quietGap
        let canFlare = secondsSinceFlare >= Self.shortestGapBetweenFlares && isWorthIt
        if change <= Self.smallChange {
            level = target
        } else if isClimbing || canFlare {
            if !isClimbing { secondsSinceFlare = 0 }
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

    mutating func position(of value: Double) -> Double {
        high = max(value, high - adaptation.fall / hopsPerSecond)
        low = min(value, low + adaptation.rise / hopsPerSecond)
        return min(max((value - low) / max(high - low, 0.3), 0), 1)
    }
}

/// Measures one frequency band's loudness compared with its own recent peaks.
private struct Band {
    /// How far below its peak a band counts as silent, as a natural log of energy. About 20 dB.
    private static let range = 4.6

    private let weight: Double
    // Band-pass filter coefficients and state.
    private let gain, a1, a2: Double
    private var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0

    private var energy = 0.0
    private var smoothed = 0.0
    /// The loudest in a long while, and in the last few seconds.
    private var peak = Self.quietest
    private var recentPeak = Self.quietest

    init(center: Double, weight: Double, sampleRate: Double) {
        self.weight = weight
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

    /// Returns the band's loudness next to its long-term and recent peaks, both from zero to
    /// `weight`, and whether there is sound at all, from zero to one.
    mutating func finishHop(sampleCount: Int) -> (overall: Double, momentary: Double, presence: Double) {
        smoothed += 0.5 * (energy / Double(sampleCount) - smoothed)
        energy = 0
        let loudness = log(smoothed + 1e-12)
        // The long-term peak adapts slowly, so a quiet verse stays dimmer than the chorus before it.
        peak = max(loudness, peak - 0.1 / hopsPerSecond, Self.quietest)
        recentPeak = max(loudness, recentPeak - 1.5 / hopsPerSecond, Self.quietest)
        return (
            overall: weight * max(0, 1 - (peak - loudness) / Self.range),
            momentary: weight * max(0, 1 - (recentPeak - loudness) / Self.range),
            presence: min(max(1 - (Self.quietest - loudness) / Self.range, 0), 1)
        )
    }

    /// The lowest peak, around -55 dB, so that background hiss does not count as music.
    private static let quietest = log(3e-6)
}
