import SwiftUI

@main
struct WaveformTests {
    static let count = FrequencyRibbon.count
    static let none = [Double](repeating: 0, count: count)
    static let geometries = [RibbonGeometry.ambient, .masking]

    static func tone(_ band: Int, power: Double = 0.01) -> [Double] {
        var values = none
        values[band] = power
        return values
    }

    static func main() {
        precondition(count == Int(DABandCount))
        precondition(FrequencyRibbon.band(at: 0) == 0 && FrequencyRibbon.band(at: 1) == count - 1)
        precondition(WaveformFrame(SpectrumSnapshot(ambient: none, masking: none)) == .silent)
        let corrupt = [Double](repeating: .nan, count: count)
        precondition(WaveformFrame(SpectrumSnapshot(ambient: corrupt, masking: corrupt)) == .silent)
        checkOriginalDrawing()
        checkTones()
        checkSimultaneousTones()
        checkLocalChanges()
        print("PASS: 1.0.0 folds, 33 strands, fixed frequencies, simultaneous tones, local response, fade and silence")
    }

    static func checkOriginalDrawing() {
        // Normalized y coordinates from 2ef4dd7 at phase zero. Preserve the
        // two open ends, the twist of each rim and the original crossings.
        precondition(RibbonGeometry.steps == 140 && RibbonGeometry.strands == 33)
        let original: [(Int, [Double], [Double])] = [
            (0,   [0.4170005573, 0.5750542619, 0.5786163455], [0.5823945054, 0.4681408760, 0.3743041377]),
            (21,  [0.5788277483, 0.5885142866, 0.4816769554], [0.6089637085, 0.5092539869, 0.4109909476]),
            (49,  [0.1519806374, 0.2191420441, 0.2944949055], [0.6661803057, 0.6810357019, 0.6167299422]),
            (70,  [0.6464521328, 0.4217457506, 0.2363208961], [0.6456358334, 0.4217457506, 0.2371371955]),
            (91,  [0.6821948644, 0.6810357019, 0.6007153835], [0.2821792154, 0.2191420441, 0.1642963275]),
            (119, [0.4596701064, 0.5092539869, 0.5602845497], [0.7806724386, 0.5885142866, 0.2798322651]),
            (140, [0.3736715158, 0.4681408760, 0.5830271273], [0.5070005573, 0.5750542619, 0.4886163455])
        ]
        let flat = FrequencyRibbon(shares: Array(repeating: 1 / Double(count), count: count), power: 0.01)
        for (step, cyan, violet) in original {
            for (geometry, values) in zip(geometries, [cyan, violet]) {
                let response = geometry.response(at: step, spectrum: flat.spectrum)
                for (strand, expected) in zip([0, 16, 32], values) {
                    let y = geometry.y(step: step, strand: strand, response: response, level: flat.level)
                    precondition(abs(y - expected) < 1e-9)
                }
            }
        }
    }

    static func checkTones() {
        for i in 0..<count {
            let opposite = count - 1 - i
            let signal = SpectrumSnapshot(ambient: tone(i), masking: tone(opposite))
            let loud = WaveformFrame(signal)
            let soft = WaveformFrame(SpectrumSnapshot(ambient: tone(i, power: 1e-6), masking: none))
            precondition(loud.ambient.level > soft.ambient.level * 2 && soft.masking == .zero)
            precondition(loud == WaveformFrame(signal))
            for (geometry, ribbon, band) in [(RibbonGeometry.ambient, loud.ambient, i), (.masking, loud.masking, opposite)] {
                let center = FrequencyRibbon.sample(of: band)
                let x = FrequencyRibbon.position(of: band)
                precondition(FrequencyRibbon.band(at: x) == band)
                precondition(abs(FrequencyRibbon.index(at: x) - Double(band)) < 1e-12)
                for step in 1...10 {
                    let scaled = ribbon.scaled(by: Double(step) / 10)
                    let spectrum = scaled.spectrum
                    let responses = (0...RibbonGeometry.steps).map { geometry.response(at: $0, spectrum: spectrum) }
                    for strand in 0..<RibbonGeometry.strands {
                        let ys = responses.indices.map {
                            geometry.y(step: $0, strand: strand, response: responses[$0], level: scaled.level)
                        }
                        precondition(ys.allSatisfy { $0.isFinite && $0 > 0 && $0 < 1 })
                        let peak = geometry.direction > 0 ? ys.min()! : ys.max()!
                        precondition(ys.firstIndex(of: peak) == center)
                    }
                }
                precondition(ribbon.scaled(by: 0) == .zero)
                precondition((ribbon + .zero) - ribbon == .zero)
            }
        }
    }

    static func checkSimultaneousTones() {
        // Swap the strengths of a loud and a quiet tone. Both must keep a
        // distinct extremum, even across the level crossing or one octave apart.
        for (low, high) in [(3, 12), (5, 7), (0, 15)] {
            var a = tone(low)
            var b = tone(high)
            a[high] = 0.0004
            b[low] = 0.0004
            let first = WaveformFrame(SpectrumSnapshot(ambient: a, masking: none)).ambient
            let second = WaveformFrame(SpectrumSnapshot(ambient: b, masking: none)).ambient
            for step in 0...64 {
                let blended = first + (second - first).scaled(by: Double(step) / 64)
                for geometry in geometries {
                    for band in [low, high] {
                        let center = FrequencyRibbon.sample(of: band)
                        let samples = [center - 1, center, center + 1]
                        let responses = samples.map { geometry.response(at: $0, spectrum: blended.spectrum) }
                        for strand in 0..<RibbonGeometry.strands {
                            let ys = samples.indices.map {
                                geometry.y(step: samples[$0], strand: strand, response: responses[$0],
                                           level: blended.level) * geometry.direction
                            }
                            precondition(ys[1] < ys[0] && ys[1] < ys[2], "Wandering peak at \(band)")
                        }
                    }
                }
            }
        }
    }

    static func checkLocalChanges() {
        let base = SIMD16<Double>(repeating: 0.25)
        var louder = base
        louder[8] = 0.7
        for geometry in geometries {
            let center = FrequencyRibbon.sample(of: 8)
            for step in 0...RibbonGeometry.steps {
                let before = geometry.response(at: step, spectrum: base)
                let after = geometry.response(at: step, spectrum: louder)
                for strand in 0..<RibbonGeometry.strands {
                    let a = geometry.y(step: step, strand: strand, response: before, level: 1)
                    let b = geometry.y(step: step, strand: strand, response: after, level: 1)
                    if step == center { precondition((a - b) * geometry.direction > 0) }
                    if abs(step - center) >= 3 * FrequencyRibbon.spacing { precondition(a == b) }
                }
            }
        }
    }
}
