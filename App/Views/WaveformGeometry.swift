import SwiftUI

// One ordinate per half octave. Only the ordinates and overall level are
// animatable. There is no phase, clock, or mutable horizontal coordinate.
struct FrequencyRibbon: VectorArithmetic {
    static let count = SIMD16<Double>.scalarCount
    static let strands = 33
    static let zero = Self(level: 0, ordinates: .zero)

    var level: Double
    private var ordinates: SIMD16<Double>

    private init(level: Double, ordinates: SIMD16<Double>) {
        self.level = level
        self.ordinates = ordinates
    }

    init(shares: [Double], power: Double) {
        precondition(shares.count == Self.count)
        // Compress overall power to keep quiet rooms legible. Equal energy
        // per band sits at the center. A stronger band always rises on the
        // ambient trace and falls on the reflected output trace.
        let level = min(1, pow(max(0, power) / 0.0005, 0.18))
        // Draw amplitude, not power. In particular, bands just above
        // the noise floor should not crowd together in a deep, flat shelf.
        let amplitude = SIMD16<Double>(shares).squareRoot()
        let uniform = 1 / sqrt(Double(Self.count))
        let contrast = (amplitude - uniform) / (0.465 * amplitude + 0.40)
        self.init(level: level, ordinates: level * contrast)
    }

    static func position(of band: Int) -> Double {
        Double(band + 1) / Double(count + 1)
    }

    static func band(at x: Double) -> Int {
        let knot = (max(0, min(1, x)) * Double(count + 1)).rounded()
        return max(0, min(count - 1, Int(knot) - 1))
    }

    // The original 33 lines fold across each other as energy changes.
    // Both slopes (0.8 ± 1.12 * depth) stay positive even on the rims,
    // so every strand has its local extrema at the same measured bands.
    func heights(strand: Int) -> [Double] {
        let depth = Double(strand) / Double(Self.strands - 1) - 0.5
        return (0..<Self.count).map { index in
            let value = ordinates[index]
            return 0.8 * value + depth * (0.50 * level - 1.12 * abs(value))
        }
    }

    static func + (lhs: Self, rhs: Self) -> Self {
        Self(level: lhs.level + rhs.level, ordinates: lhs.ordinates + rhs.ordinates)
    }

    static func - (lhs: Self, rhs: Self) -> Self {
        Self(level: lhs.level - rhs.level, ordinates: lhs.ordinates - rhs.ordinates)
    }

    mutating func scale(by rhs: Double) {
        level *= rhs
        ordinates *= rhs
    }

    var magnitudeSquared: Double { level * level + (ordinates * ordinates).sum() }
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

// Shape-preserving cubic Hermite interpolation on the evenly spaced log
// scale. At each peak, trough or plateau the tangent is exactly horizontal.
// Between neighboring bands the cubic stays inside their measured range.
struct FrequencyCurve {
    let values: [Double]
    let slopes: [Double]

    init(_ heights: [Double]) {
        let values = [0.0] + heights + [0.0]
        self.values = values
        slopes = values.indices.map { i in
            guard i > 0, i + 1 < values.count else { return 0 }
            let left = values[i] - values[i - 1]
            let right = values[i + 1] - values[i]
            return left * right > 0 ? 2 * left * right / (left + right) : 0
        }
    }

    func path(in size: CGSize, direction: Double) -> Path {
        let dx = size.width / Double(values.count - 1)
        let middle = size.height / 2
        let scale = direction * size.height * 0.46
        return Path { path in
            path.move(to: CGPoint(x: 0, y: middle))
            for i in 1..<values.count {
                let x = Double(i) * dx
                path.addCurve(
                    to: CGPoint(x: x, y: middle - values[i] * scale),
                    control1: CGPoint(x: x - 2 * dx / 3, y: middle - (values[i-1] + slopes[i-1] / 3) * scale),
                    control2: CGPoint(x: x - dx / 3, y: middle - (values[i] - slopes[i] / 3) * scale)
                )
            }
        }
    }
}
