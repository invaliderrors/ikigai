import Foundation
import Testing
@testable import IkigaiAudio

struct MusicAnalyzerTests {
    func tone(_ hertz: Double, amplitude: Float = 0.5, count: Int = 4096) -> [Float] {
        (0..<count).map { amplitude * Float(sin(2 * .pi * hertz * Double($0) / 48000)) }
    }

    @Test func aLowToneIsBassAndAHighOneIsTreble() throws {
        let low = try #require(MusicAnalyzer(sampleRate: 48000).feed(tone(80)))
        #expect(low.bass > 0.8)
        #expect(low.treble < 0.1)
        #expect(low.mid < low.bass)
        let high = try #require(MusicAnalyzer(sampleRate: 48000).feed(tone(5000)))
        #expect(high.treble > 0.8)
        #expect(high.bass < 0.1)
    }

    @Test func silenceIsSilentAndQuieterIsLower() throws {
        #expect(try #require(MusicAnalyzer(sampleRate: 48000).feed([Float](repeating: 0, count: 4096))) == .silent)
        let loud = try #require(MusicAnalyzer(sampleRate: 48000).feed(tone(80, amplitude: 0.5)))
        let quiet = try #require(MusicAnalyzer(sampleRate: 48000).feed(tone(80, amplitude: 0.05)))
        #expect(quiet.bass < loud.bass - 0.3)  // 20 dB quieter
    }

    @Test func itMeasuresEveryHopOnceItHasAFullWindow() {
        let analyzer = MusicAnalyzer(sampleRate: 48000)
        #expect(analyzer.feed(tone(80, count: 1024)) == nil)  // not a full window yet
        #expect(analyzer.feed(tone(80, count: 1024)) != nil)
        #expect(analyzer.feed(tone(80, count: 512)) == nil)   // half a hop since the last
        #expect(analyzer.feed(tone(80, count: 512)) != nil)
    }
}
