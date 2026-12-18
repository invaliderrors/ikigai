import Accelerate

/// How loud the music is in three bands, each 0 (silent, or below -50 dB) to 1 (full scale).
public struct MusicLevels: Sendable, Equatable {
    public var bass: Float
    public var mid: Float
    public var treble: Float

    public static let silent = MusicLevels(bass: 0, mid: 0, treble: 0)

    public init(bass: Float, mid: Float, treble: Float) {
        self.bass = bass
        self.mid = mid
        self.treble = treble
    }
}

/// Turns a stream of mono samples into band levels: a windowed FFT over the last 2048 samples (about 40 ms),
/// measured every 1024 new ones. Only levels come out; no audio is kept.
// @unchecked: the tap feeds it from one serial queue and nothing else touches it.
public final class MusicAnalyzer: @unchecked Sendable {
    static let size = 2048, hop = 1024
    let sampleRate: Double
    private var samples: [Float] = []
    private var sinceLast = 0
    private let window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: size, isHalfWindow: false)
    private let zeros = [Float](repeating: 0, count: size)
    private let dft: vDSP.DiscreteFourierTransform<Float>?

    public init(sampleRate: Double) {
        self.sampleRate = sampleRate
        dft = try? vDSP.DiscreteFourierTransform(count: Self.size, direction: .forward, transformType: .complexComplex, ofType: Float.self)
    }

    /// Adds samples; returns new levels once enough have arrived since the last measurement.
    public func feed(_ mono: [Float]) -> MusicLevels? {
        samples.append(contentsOf: mono)
        sinceLast += mono.count
        if samples.count > Self.size { samples.removeFirst(samples.count - Self.size) }
        guard samples.count == Self.size, sinceLast >= Self.hop else { return nil }
        sinceLast = 0
        return levels(of: samples)
    }

    func levels(of block: [Float]) -> MusicLevels {
        guard let dft else { return .silent }
        let (real, imaginary) = dft.transform(real: vDSP.multiply(block, window), imaginary: zeros)
        let power = vDSP.add(vDSP.square(real), vDSP.square(imaginary))
        func band(_ low: Double, _ high: Double) -> Float {
            let from = max(1, Int(low * Double(Self.size) / sampleRate))
            let to = max(from + 1, min(Self.size / 2, Int(high * Double(Self.size) / sampleRate)))
            // A Hann-windowed sine of amplitude A peaks at A·N/4, so this reads about A for a pure tone.
            let amplitude = sqrt(power[from..<to].reduce(0, +)) / Float(Self.size / 4)
            let decibels = 20 * log10(max(amplitude, 1e-6))
            return min(max((decibels + 50) / 50, 0), 1)
        }
        return MusicLevels(bass: band(20, 150), mid: band(150, 2000), treble: band(2000, 10000))
    }
}
