import Foundation

// A cross section of the ribbon is an arc around the horizontal frequency
// axis. The leading edge follows new energy. The back edge carries its trail.
struct RibbonSection {
    var radius: Double
    var trail: Double
    var angle: Double
    var halfArc: Double

    func height(at depth: Double) -> Double {
        let distance = radius + (trail - radius) * depth
        return distance * sin(angle + (2 * depth - 1) * halfArc)
    }

    func blended(with other: Self, by t: Double) -> Self {
        Self(
            radius: radius + (other.radius - radius) * t,
            trail: trail + (other.trail - trail) * t,
            angle: angle + (other.angle - angle) * t,
            halfArc: halfArc + (other.halfArc - halfArc) * t
        )
    }
}

struct WaveformFrame {
    let ambient: [RibbonSection]
    let masking: [RibbonSection]

    static let bandCount = Int(DABandCount)
    static let subdivisions = 8
    // Allow one extra half-octave on each side. This leaves room for a
    // complete fold at the lowest and highest measured frequencies.
    static let span = bandCount + 2
    static let segments = span * subdivisions

    static func position(of band: Int) -> Double {
        (Double(band) + 1.5) / Double(span)
    }

    static func band(at position: Double) -> Int {
        max(0, min(bandCount - 1, Int(min(1, max(0, position)) * Double(span)) - 1))
    }

    func blended(with next: Self, by amount: Double) -> Self {
        if amount >= 1 { return next }
        if amount <= 0 { return self }
        func blend(_ first: [RibbonSection], _ second: [RibbonSection]) -> [RibbonSection] {
            zip(first, second).map { $0.blended(with: $1, by: amount) }
        }
        return Self(ambient: blend(ambient, next.ambient), masking: blend(masking, next.masking))
    }

    // Paused artwork is deliberately still and has no frequency readout.
    static let resting: Self = {
        func strand(_ side: Double) -> [RibbonSection] {
            (0...segments).map { index in
                let x = Double(index) / Double(segments)
                let envelope = exp(-pow((x - 0.5) * 3.7, 2))
                let angle = (x - 0.5) * 3.6 * .pi
                let radius = 0.065 + 0.61 * envelope
                return RibbonSection(radius: radius, trail: radius, angle: side * angle, halfArc: 0.38)
            }
        }
        return Self(ambient: strand(-1), masking: strand(1))
    }()
}

// Integrate in rendered audio time. A suspended or stalled stream cannot
// drive a free-running animation. No microphone samples enter the view.
struct WaveformMotion {
    private var room = RibbonMotion(direction: -1)
    private var mix = RibbonMotion(direction: 1)
    private var lastFrame: UInt64?

    mutating func advance(_ input: SpectrumSnapshot, reduceMotion: Bool = false) -> WaveformFrame {
        let elapsed = lastFrame.map {
            Double(input.outputFrames - min(input.outputFrames, $0)) / MaskingSignal.rate
        }
        lastFrame = input.outputFrames
        return WaveformFrame(
            ambient: room.update(input.ambient, power: input.ambientPower, dt: elapsed, still: reduceMotion),
            masking: mix.update(input.masking, power: input.maskingPower, dt: elapsed, still: reduceMotion)
        )
    }
}

private struct RibbonMotion {
    let direction: Double
    private var front = [Double](repeating: 0, count: WaveformFrame.bandCount)
    private var back = [Double](repeating: 0, count: WaveformFrame.bandCount)
    private var phase = 0.0

    init(direction: Double) { self.direction = direction }

    // Smooth locally over neighboring half-octaves. Each band's response is
    // centered exactly at its hover position, including the two end bands.
    private struct Kernel {
        let response: [Double]
        let integral: [Double]
    }

    private static let kernels: [Kernel] = (0...WaveformFrame.segments).map { index in
        let center = Double(index) / Double(WaveformFrame.subdivisions) - 1.5
        let distance = (0..<WaveformFrame.bandCount).map { (center - Double($0)) / 0.79 }
        return Kernel(
            response: distance.map { exp(-0.5 * $0 * $0) },
            integral: distance.map { 0.5 * (1 + erf($0 / sqrt(2))) }
        )
    }

    mutating func update(_ shares: [Double], power: Double, dt: Double?, still: Bool) -> [RibbonSection] {
        let step = min(0.15, dt ?? 0)
        let snap = still || dt == nil || (dt ?? 0) > 0.75
        let lead = snap ? 1 : -expm1(-step / 0.12)
        let lag = snap ? 1 : -expm1(-step / 0.48)
        // Compress a wide input range without turning a tiny sound into a
        // full-height crest. The value is purely visual and has no SPL units.
        let activity = pow(min(1, log1p(power * 400_000) / log1p(2_000)), 0.65)
        var centroid = 0.0
        for i in shares.indices {
            centroid += WaveformFrame.position(of: i) * shares[i]
            front[i] += (shares[i] * activity * activity - front[i]) * lead
            back[i] += (front[i] - back[i]) * lag
        }
        if still {
            phase = 0
        } else {
            phase += step * activity * (0.44 + 0.78 * centroid)
        }

        let total = back.reduce(0, +)
        return Self.kernels.enumerated().map { index, kernel in
            var a = 0.0, b = 0.0, cumulative = 0.0
            for i in shares.indices {
                a += front[i] * kernel.response[i]
                b += back[i] * kernel.response[i]
                cumulative += back[i] * kernel.integral[i]
            }
            let x = Double(index) / Double(WaveformFrame.segments)
            let fraction = (cumulative + x * 0.04) / (total + 0.04)
            // A denser cluster of frequencies bends a larger portion of the
            // surface. Opposite winding separates the two sources at overlap.
            let bend = (1.83 * (x - 0.5) + 0.84 * (fraction - 0.5)) * Double.pi
            let angle = direction * (bend - 0.36) + phase - 0.46
            let halfArc = 0.48 + 0.33 * sqrt(max(a, b)) + 0.21 * cos(bend - phase * 0.7)
            return RibbonSection(
                radius: sqrt(a / (0.15 + a)), trail: sqrt(b / (0.15 + b)),
                angle: angle, halfArc: halfArc
            )
        }
    }
}
