import Foundation

/// Turns music into brightness as it plays: hits flare, quiet parts dim, and loud parts glow.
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
    /// How long a flare may keep climbing, in seconds.
    private static let attackTime = 0.06

    private static let hopsPerSecond = 100.0
    /// Seconds to fade from full to dark, so that a hit glows instead of flickering.
    private static let fadeTime = 0.45

    private var bands: [Band]
    private let samplesPerHop: Int
    private var samplesInHop = 0
    /// The recent extremes of the music. The light uses its full range between them, so a quiet
    /// or heavily compressed song moves it as much as a loud, dynamic one.
    private var high = 0.0
    private var low = 0.0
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
        samplesPerHop = Int(sampleRate / Self.hopsPerSecond)
    }

    /// Takes the next mono sample.
    mutating func process(_ sample: Double) {
        for index in bands.indices { bands[index].add(sample) }
        samplesInHop += 1
        guard samplesInHop == samplesPerHop else { return }
        samplesInHop = 0
        var loudness = 0.0
        for index in bands.indices { loudness += bands[index].finishHop(sampleCount: samplesPerHop) }
        move(towards: Self.dimmest + (1 - Self.dimmest) * stretched(loudness))
    }

    private mutating func stretched(_ loudness: Double) -> Double {
        high = max(loudness, high - 0.03 / Self.hopsPerSecond)
        low = min(loudness, low + 0.05 / Self.hopsPerSecond)
        return min(max((loudness - low) / max(high - low, 0.3), 0), 1)
    }

    private mutating func move(towards target: Double) {
        secondsSinceFlare += 1 / Self.hopsPerSecond
        guard target > level else {
            level = max(target, level - 1 / (Self.fadeTime * Self.hopsPerSecond))
            trough = min(trough, level)
            return
        }
        let troughOutput = pow(trough, perceptualGamma)
        let change = pow(target, perceptualGamma) - troughOutput
        let isClimbing = secondsSinceFlare < Self.attackTime
        let canFlare = secondsSinceFlare >= Self.shortestGapBetweenFlares && change >= Self.smallestFlare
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

/// Measures one frequency band's loudness compared with its own recent peak.
private struct Band {
    /// How far below its peak a band counts as silent, as a natural log of energy. About 20 dB.
    private static let range = 4.6

    private let weight: Double
    // Band-pass filter coefficients and state.
    private let gain, a1, a2: Double
    private var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0

    private var energy = 0.0
    private var smoothed = 0.0
    private var peak = Self.quietest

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

    /// Returns the band's weighted loudness, from zero when silent to `weight` at its recent peak.
    mutating func finishHop(sampleCount: Int) -> Double {
        smoothed += 0.5 * (energy / Double(sampleCount) - smoothed)
        energy = 0
        let loudness = log(smoothed + 1e-12)
        // The peak adapts slowly, so a quiet verse stays dimmer than the chorus before it.
        peak = max(loudness, peak - 0.1 / 100, Self.quietest)
        return weight * max(0, 1 - (peak - loudness) / Self.range)
    }

    /// The lowest peak, around -55 dB, so that background hiss does not count as music.
    private static let quietest = log(3e-6)
}
