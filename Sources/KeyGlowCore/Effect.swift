import Foundation

/// A lighting effect, defined as a curve of perceived brightness over time.
///
/// The built-in keyboard has a single light zone, so every effect varies the whole
/// keyboard over time. None of them can vary individual keys.
public enum Effect: String, CaseIterable, Identifiable, Sendable {
    case steady, breathing, wave, heartbeat, candle, blink
    case keyPulse = "key pulse"

    public var id: Self { self }
    public var isAnimated: Bool { self != .steady }
    /// Restarts from time zero on every key press, instead of repeating by itself.
    public var isTriggeredByKeys: Bool { self == .keyPulse }

    /// Seconds in one cycle at normal speed. For non-repeating effects, a representative span.
    public var cycle: Double {
        switch self {
        case .steady: 1
        case .breathing: 4
        case .wave: 3.2
        case .heartbeat: 1.4
        case .candle: 6
        case .blink: 1
        case .keyPulse: 1.2
        }
    }

    /// Perceived brightness in 0...1 at `time` seconds into the effect.
    public func level(at time: Double) -> Double {
        let phase = (time / cycle) - (time / cycle).rounded(.down)
        switch self {
        case .steady:
            return 1
        case .breathing:
            return 0.5 - 0.5 * cos(2 * .pi * phase)
        case .wave:
            // Quick rise, slow retreat. Successive crests differ in height, like a real swell.
            let crest = 0.8 + 0.2 * sin(2 * .pi * time / (cycle * 5))
            let shape = phase < 0.3 ? smoothstep(phase / 0.3) : smoothstep((1 - phase) / 0.7)
            return 0.08 + 0.92 * crest * shape
        case .heartbeat:
            return min(1, 0.06 + 0.94 * bump(phase, center: 0.15, width: 0.055)
                + 0.6 * bump(phase, center: 0.38, width: 0.07))
        case .candle:
            // Sines with unrelated periods never visibly repeat.
            let flicker = 0.5 * sin(time * 2.3) + 0.3 * sin(time * 5.9 + 1.3) + 0.2 * sin(time * 13.7 + 4.1)
            return 0.72 + 0.28 * flicker
        case .blink:
            return phase < 0.5 ? 1 : 0
        case .keyPulse:
            // Full brightness on the press, then a fade to a dim glow. The fade is slow enough
            // that fast typing keeps the light up instead of making it flash.
            return 0.2 + 0.8 * (1 - smoothstep(min(time / cycle, 1)))
        }
    }
}

private func smoothstep(_ x: Double) -> Double {
    x * x * (3 - 2 * x)
}

private func bump(_ x: Double, center: Double, width: Double) -> Double {
    let offset = (x - center) / width
    return exp(-offset * offset)
}
