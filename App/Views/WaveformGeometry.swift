import SwiftUI

// Interpolate the amplitude of each measured band, never a horizontal offset.
// Premultiplying by level lets a fade to silence keep the last spectral shape.
struct FrequencyRibbon: VectorArithmetic {
    static let count = SIMD16<Double>.scalarCount
    static let uniform = 1 / sqrt(Double(count))
    static let zero = Self(level: 0, amplitudes: .zero)

    var level: Double
    private var amplitudes: SIMD16<Double>

    private init(level: Double, amplitudes: SIMD16<Double>) {
        self.level = level
        self.amplitudes = amplitudes
    }

    init(shares: [Double], power: Double) {
        precondition(shares.count == Self.count)
        // Compress power so quiet rooms stay legible while changes up
        // to a tenth of full-scale RMS still change the drawing's height.
        let level = min(1, pow(max(0, power) / 0.01, 0.10))
        self.init(level: level, amplitudes: level * SIMD16<Double>(shares).squareRoot())
    }

    var spectrum: SIMD16<Double> {
        level > 0 ? amplitudes / level : .zero
    }

    // Place the 16 half-octaves on exact vertices of the original 140-step
    // drawing. The spare steps belong to the open ends of the ribbons.
    static let spacing = RibbonGeometry.steps / (count + 1)
    private static let margin = (RibbonGeometry.steps - (count - 1) * spacing) / 2

    static func sample(of band: Int) -> Int {
        margin + band * spacing
    }

    static func position(of band: Int) -> Double {
        Double(sample(of: band)) / Double(RibbonGeometry.steps)
    }

    static func index(at x: Double) -> Double {
        let step = x * Double(RibbonGeometry.steps)
        return max(0, min(Double(count - 1), (step - Double(margin)) / Double(spacing)))
    }

    static func band(at x: Double) -> Int { Int(index(at: x).rounded()) }

    static func + (lhs: Self, rhs: Self) -> Self {
        Self(level: lhs.level + rhs.level, amplitudes: lhs.amplitudes + rhs.amplitudes)
    }

    static func - (lhs: Self, rhs: Self) -> Self {
        Self(level: lhs.level - rhs.level, amplitudes: lhs.amplitudes - rhs.amplitudes)
    }

    mutating func scale(by rhs: Double) {
        level *= rhs
        amplitudes *= rhs
    }

    var magnitudeSquared: Double { level * level + (amplitudes * amplitudes).sum() }
}

struct WaveformFrame: Equatable {
    static let silent = Self(ambient: .zero, masking: .zero)
    var ambient: FrequencyRibbon
    var masking: FrequencyRibbon

    init(ambient: FrequencyRibbon, masking: FrequencyRibbon) {
        self.ambient = ambient
        self.masking = masking
    }

    init(_ input: SpectrumSnapshot) {
        ambient = FrequencyRibbon(shares: input.ambient, power: input.ambientPower)
        masking = FrequencyRibbon(shares: input.masking, power: input.maskingPower)
    }
}

struct RibbonGeometry {
    static let steps = 140
    static let strands = 33
    static let ambient = Self(first: true)
    static let masking = Self(first: false)
    private static let depths = (0..<strands).map { Double($0) / Double(strands - 1) - 0.5 }

    let direction: Double
    private let folds: [[Double]]

    // The 1.0.0 drawing at its original resting phase. Cache the exact
    // perspective, twist and ripple once. Only the audio can move the lines.
    private init(first: Bool) {
        let direction: Double = first ? 1 : -1
        self.direction = direction
        folds = (0...Self.steps).map { i in
            let x = Double(i) / Double(Self.steps)
            let u = first ? x : 1 - x
            let envelope = exp(-pow((u - 0.39) / 0.34, 2))
            let swell = 0.31 * envelope
            let angle = (u - 0.045) * 3.15 * .pi
            let twist = 1.25 * cos(5.7 * u) + 0.35
            let ripple = 0.023 * sin(23 * u)
            return Self.depths.map { depth in
                let offset = angle + depth * twist * 2
                return swell * cos(offset) + ripple
                    + depth * (0.09 + 0.12 * sin(8 * u)) * direction
            }
        }
    }

    // A raised cosine gives each band a broad, smooth shoulder and zero
    // slope at its center. Mirroring the second fold never mirrors the audio.
    private static let radiusInBands = 3
    private static let windows: [[(band: Int, weight: Double)]] = (0...steps).map { step in
        let radius = radiusInBands * FrequencyRibbon.spacing
        return (0..<FrequencyRibbon.count).compactMap { band in
            let distance = abs(step - FrequencyRibbon.sample(of: band))
            guard distance < radius else { return nil }
            return (band, 0.5 + 0.5 * cos(.pi * Double(distance) / Double(radius)))
        }
    }

    struct Response {
        let original: Double
        let lift: Double
        let spread: Double
    }

    func response(at step: Int, spectrum: SIMD16<Double>) -> Response {
        let even = FrequencyRibbon.uniform
        var weight = 0.0
        var lift = 0.0
        var loss = 0.0
        for (band, window) in Self.windows[step] {
            let amplitude = spectrum[band]
            let excess = amplitude - even
            loss += window * max(0, -excess)

            // A quiet, isolated tone also deserves a crest, even when
            // another, much louder source takes most of the total power.
            let left = band > 0 ? spectrum[band - 1] : 0
            let right = band + 1 < FrequencyRibbon.count ? spectrum[band + 1] : 0
            let prominence = max(0, amplitude - max(left, right)) / 0.18
            let focus = min(1, max(excess / 0.32, prominence * prominence))
            guard focus > 0 else { continue }
            // Convert a 0...1 blend to a weight against the base fold.
            // This keeps overlapping bands independent of iteration order.
            let influence = window * focus
            let reach = direction * (0.175 + 0.16 * amplitude)
            if influence == 1 { return Response(original: 0, lift: reach, spread: 0.12 * direction) }
            let pull = influence / (1 - influence)
            weight += pull
            lift += pull * reach
        }
        let scale = 1 / (1 + weight)
        // The fold goes to zero quadratically near a measured crest.
        // Its local tilt cannot pull the rim across a neighboring frequency.
        return Response(
            original: (1 - loss / Double(Self.radiusInBands)) * scale * scale * (2 - scale),
            lift: lift * scale,
            spread: 0.12 * direction * weight * scale
        )
    }

    func y(step: Int, strand: Int, response: Response, level: Double) -> Double {
        let fold = folds[step][strand] * response.original
        return 0.5 + level * (fold - response.lift + Self.depths[strand] * response.spread)
    }
}
