import Testing
@testable import KeyGlowCore

@Suite struct EffectTests {
    private let frame = 1.0 / 30

    @Test(arguments: Effect.allCases)
    func staysWithinRange(effect: Effect) {
        for step in 0..<30_000 {
            let level = effect.level(at: Double(step) * 0.01)
            #expect((0...1).contains(level))
        }
    }

    /// A visible jump between frames would look like a glitch. Blink and drum hits are meant to jump.
    @Test(arguments: Effect.allCases.filter { $0 != .blink && $0 != .music })
    func changesSmoothly(effect: Effect) {
        for step in 0..<3_000 {
            let time = Double(step) * frame
            #expect(abs(effect.level(at: time + frame) - effect.level(at: time)) < 0.35)
        }
    }

    @Test(arguments: Effect.allCases.filter(\.isAnimated))
    func isVisiblyAnimated(effect: Effect) {
        let levels = (0..<600).map { effect.level(at: Double($0) * frame) }
        #expect(levels.max()! - levels.min()! > 0.3)
    }

    @Test(arguments: Effect.allCases.filter { !$0.isTriggeredByKeys && !$0.followsMusic })
    @MainActor func staysBelowThreeFlashesPerSecondAtTopSpeed(effect: Effect) {
        let seconds = 60.0
        let speed = LightingController.speedRange.upperBound
        var flashes = 0
        var isBright = false
        for step in 0..<Int(seconds * 200) {
            let level = effect.level(at: Double(step) / 200 * speed)
            if !isBright, level > 0.55 { isBright = true; flashes += 1 }
            if isBright, level < 0.45 { isBright = false }
        }
        #expect(Double(flashes) / seconds < 3)
    }

    /// Typing at three or more keys per second must not turn into flashing, even at top speed.
    @Test @MainActor func fastTypingKeepsTheKeyPulseLit() {
        let longestGap = 1.0 / 3 * LightingController.speedRange.upperBound
        #expect(Effect.keyPulse.level(at: 0) == 1)
        #expect(Effect.keyPulse.level(at: longestGap) > 0.45)
        #expect(Effect.keyPulse.level(at: 60) == Effect.keyPulse.level(at: Effect.keyPulse.cycle))
    }
}
