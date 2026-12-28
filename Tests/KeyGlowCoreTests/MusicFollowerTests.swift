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
            #expect(found[Int(time * 100) - 2] < 0.5)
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

    /// The moments when light output climbs by a tenth after having dropped by a tenth.
    private func flashes(in levels: [Double]) -> [Int] {
        var found: [Int] = []
        var extreme = levels[0]
        var isUp = false
        for (index, output) in levels.map({ pow($0, 2.2) }).enumerated() {
            extreme = isUp ? max(extreme, output) : min(extreme, output)
            guard abs(output - extreme) >= 0.0999 else { continue }
            isUp.toggle()
            extreme = output
            if isUp { found.append(index) }
        }
        return found
    }

    @Test(arguments: [2.5, 4, 6, 9, 14, 25])
    func staysBelowThreeFlashesPerSecond(hitsPerSecond: Double) {
        // Uneven strengths, so that the light turns around at many different heights.
        let hits = stride(from: 0.5, to: 12, by: 1 / hitsPerSecond).enumerated().map { index, time in
            (time: time, strength: [0.8, 0.3, 0.6, 0.15, 0.8][index % 5])
        }
        let found = flashes(in: levels(for: drums(hits, seconds: 12)))
        #expect(found.count > 5)
        for (earlier, later) in zip(found, found.dropFirst()) {
            #expect(Double(later - earlier) / Double(framesPerSecond) >= 0.33)
        }
    }

    /// The light used to dip and climb again within a single hit that has two peaks, like a clap.
    @Test func hitsWithTwoPeaksFlashOnce() {
        let hits = stride(from: 1.0, to: 8, by: 1)
        var sound = [Double](repeating: 0, count: Int(9 * sampleRate))
        for start in hits.flatMap({ [$0, $0 + 0.05] }).map({ Int($0 * sampleRate) }) {
            for index in start..<start + Int(0.01 * sampleRate) {
                sound[index] = 0.5 * sin(2 * .pi * 1_200 * Double(index) / sampleRate)
            }
        }
        #expect(flashes(in: levels(for: sound)).count == 7)
    }

    /// Small sounds used to use up the flash limit, so that the drum hit after them stayed dark.
    @Test func strongHitsWinOverTheSoundsBeforeThem() {
        let times = stride(from: 1.0, to: 12, by: 1.2)
        let found = levels(for: drums(times.flatMap { [($0 - 0.25, 0.25), ($0, 0.8)] }, seconds: 13))
        for time in times.dropFirst(2) { #expect(brightest(found, after: time) > 0.85) }
    }

    /// Music without quiet gaps, such as metal, used to leave the light almost dark after a while.
    @Test func denseMusicStaysBright() {
        let snare = drums(stride(from: 0.5, to: 40, by: 0.7).map { ($0, 0.4) }, seconds: 40)
        let sound = snare.indices.map { index in
            let time = Double(index) / sampleRate
            return snare[index] + 0.3 * [75, 300, 1_200, 5_000].reduce(0) { $0 + sin(2 * .pi * $1 * time) }
        }
        #expect(levels(for: sound)[1000...].allSatisfy { $0 > 0.5 })
    }

    /// Bass must not count more than the rest, or it would hide the melody above it.
    @Test func followsAMelodyOverASteadyBass() {
        let times = [1.0, 1.7, 3.1, 3.6, 5.4, 6.0, 7.9]
        var sound = (0..<Int(9 * sampleRate)).map { 0.3 * sin(2 * .pi * 75 * Double($0) / sampleRate) }
        for time in times {
            let start = Int(time * sampleRate)
            for index in start..<min(start + Int(sampleRate), sound.count) {
                let age = Double(index - start) / sampleRate
                sound[index] += 0.2 * sin(2 * .pi * 1_200 * age) * exp(-age / 0.15)
            }
        }
        let output = levels(for: sound).map { pow($0, 2.2) }
        for time in times.dropFirst(2) {
            #expect(brightest(output, after: time) - output[Int(time * 100) - 2] > 0.25)
        }
    }

    @Test func adaptsToAQuieterSong() {
        let times = stride(from: 0.5, to: 40, by: 0.8)
        let loud = drums(times.map { ($0, 0.8) }, seconds: 40)
        let found = levels(for: loud + loud.map { $0 * 0.2 })
        // Half a minute into the quieter song, its hits are as bright as the louder song's were.
        for time in times.filter({ $0 > 32 }) { #expect(brightest(found, after: 40 + time) > 0.85) }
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
