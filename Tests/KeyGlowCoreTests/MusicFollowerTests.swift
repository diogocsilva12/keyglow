import Foundation
import Testing
@testable import KeyGlowCore

@Suite struct MusicFollowerTests {
    /// Lower than real audio, to keep the tests quick.
    private let sampleRate = 16_000.0
    private let framesPerSecond = 100

    /// The light level for each hundredth of a second of `sound`.
    private func levels(for sound: [Double]) -> [Double] {
        var follower = MusicFollower(sampleRate: sampleRate)
        return sound.indices.compactMap { index in
            follower.process(sound[index])
            return (index + 1) % (Int(sampleRate) / framesPerSecond) == 0 ? follower.level : nil
        }
    }

    /// Kick drums at the given times and strengths, over a quiet chord.
    private func drums(_ hits: [(time: Double, strength: Double)], seconds: Double, volume: Double = 1) -> [Double] {
        var sound = (0..<Int(seconds * sampleRate)).map { index in
            0.03 * sin(2 * .pi * 330 * Double(index) / sampleRate)
        }
        for hit in hits {
            let start = Int(hit.time * sampleRate)
            for index in start..<min(start + Int(0.4 * sampleRate), sound.count) {
                let age = Double(index - start) / sampleRate
                sound[index] += hit.strength * sin(2 * .pi * 70 * age) * exp(-age / 0.08)
            }
        }
        return sound.map { $0 * volume }
    }

    private func brightest(_ levels: [Double], after time: Double) -> Double {
        let start = Int(time * Double(framesPerSecond))
        return levels[start..<(start + 8)].max()!
    }

    @Test(arguments: [1, 0.05])
    func flaresOnEachHitAndFadesBetween(volume: Double) {
        // Deliberately uneven, because the light must follow the music and not a steady pulse.
        let times = [1.0, 1.7, 3.1, 3.6, 5.4, 6.0, 7.9]
        let found = levels(for: drums(times.map { ($0, 0.8) }, seconds: 9, volume: volume))
        for time in times.dropFirst() {
            #expect(brightest(found, after: time) > 0.85)
            #expect(found[Int(time * 100) - 2] < 0.45)
        }
        // More than a second after a hit, only the soft glow of the chord is left.
        #expect(found[480] < 0.4)
    }

    @Test func strongerHitsAreBrighter() {
        let hits = (1...10).map { (time: Double($0), strength: $0.isMultiple(of: 2) ? 0.8 : 0.2) }
        let found = levels(for: drums(hits, seconds: 12))
        for hit in hits.dropFirst(2) {
            let level = brightest(found, after: hit.time)
            #expect(hit.strength > 0.5 ? level > 0.85 : level < 0.75 && level > 0.2)
        }
    }

    /// Counts a flash wherever light output climbs a tenth above its lowest point since the last one.
    @Test(arguments: [2.5, 4, 6, 9, 14])
    func staysBelowThreeFlashesPerSecond(hitsPerSecond: Double) {
        let hits = stride(from: 0.5, to: 12, by: 1 / hitsPerSecond).map { (time: $0, strength: 0.8) }
        let output = levels(for: drums(hits, seconds: 12)).map { pow($0, 2.2) }
        var flashes: [Int] = []
        var lowest = output[0]
        for index in output.indices {
            if output[index] < output[max(index - 1, 0)] { lowest = min(lowest, output[index]) }
            guard output[index] - lowest >= 0.1 else { continue }
            // The rest of the same climb is part of the same flash.
            if index - (flashes.last ?? -100) > 6 { flashes.append(index) }
            lowest = output[index]
        }
        #expect(flashes.count > 5)
        for (earlier, later) in zip(flashes, flashes.dropFirst()) {
            #expect(Double(later - earlier) / Double(framesPerSecond) > 0.3)
        }
        #expect(Double(flashes.count) / 11.5 < 3)
    }

    /// Soft notes after a loud part used to leave the light almost dark.
    @Test func calmPartsKeepGlowingAndMoving() {
        let loud = drums(stride(from: 0.25, to: 10, by: 0.5).map { ($0, 0.8) }, seconds: 10)
        var calm = [Double](repeating: 0, count: Int(10 * sampleRate))
        for index in calm.indices {
            let time = Double(index) / sampleRate
            let sinceNote = time.truncatingRemainder(dividingBy: 1.25)
            calm[index] = 0.05 * sin(2 * .pi * 330 * time) * min(sinceNote / 0.01, 1) * exp(-sinceNote / 0.5)
        }
        let output = levels(for: loud + calm).map { pow($0, 2.2) }
        let average = { (part: ArraySlice<Double>) in part.reduce(0, +) / Double(part.count) }

        // One second in, once the last loud hit has faded.
        let calmOutput = output[1100...]
        #expect(average(calmOutput) > 0.12)
        #expect(calmOutput.max()! - calmOutput.min()! > 0.1)
        #expect(calmOutput.max()! < output[500..<1000].max()!)
    }

    @Test func dimsWhenTheMusicStops() {
        let song = drums(stride(from: 0.5, to: 6, by: 0.5).map { ($0, 0.8) }, seconds: 6)
        let found = levels(for: song + [Double](repeating: 0, count: Int(3 * sampleRate)))
        #expect(found[700...].allSatisfy { $0 == MusicFollower.dimmest })
    }
}
