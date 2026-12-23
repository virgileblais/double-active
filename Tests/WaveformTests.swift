import SwiftUI

@main
struct WaveformTests {
    static let count = FrequencyRibbon.count
    static let none = [Double](repeating: 0, count: count)

    static func tone(_ band: Int, power: Double = 0.01) -> [Double] {
        var values = none
        values[band] = power
        return values
    }

    static func main() {
        precondition(count == Int(DABandCount))
        precondition(FrequencyRibbon.band(at: 0) == 0 && FrequencyRibbon.band(at: 1) == count - 1)
        let empty = SpectrumSnapshot(ambient: none, masking: none)
        precondition(WaveformFrame(empty) == .silent)
        let corrupt = [Double](repeating: .nan, count: count)
        precondition(WaveformFrame(SpectrumSnapshot(ambient: corrupt, masking: corrupt)) == .silent)

        for i in 0..<count {
            let opposite = count - 1 - i
            let signal = SpectrumSnapshot(ambient: tone(i), masking: tone(opposite))
            let loud = WaveformFrame(signal)
            let soft = WaveformFrame(SpectrumSnapshot(ambient: tone(i, power: 1e-6), masking: none))
            precondition(loud.ambient.level > soft.ambient.level * 2 && soft.masking == .zero)
            precondition(loud == WaveformFrame(signal))
            for (ribbon, band) in [(loud.ambient, i), (loud.masking, opposite)] {
                let x = FrequencyRibbon.position(of: band)
                precondition(FrequencyRibbon.band(at: x) == band)
                for step in 1...10 {
                    let scaled = ribbon.scaled(by: Double(step) / 10)
                    for strand in 0..<FrequencyRibbon.strands {
                        let values = scaled.heights(strand: strand)
                        precondition(values.firstIndex(of: values.max()!) == band)
                        precondition(values.allSatisfy { $0.isFinite && abs($0) < 1 })
                    }
                }
                precondition(ribbon.scaled(by: 0) == .zero)
                precondition((ribbon + .zero) - ribbon == .zero)
            }
        }

        // Vary two stationary sources independently. At the level crossing,
        // both extrema must stay on the original bands, with no traveling peak.
        var a = tone(3)
        var b = tone(12)
        a[12] = 0.0004
        b[3] = 0.0004
        let first = WaveformFrame(SpectrumSnapshot(ambient: a, masking: none)).ambient
        let second = WaveformFrame(SpectrumSnapshot(ambient: b, masking: none)).ambient
        for step in 0...64 {
            let blended = first + (second - first).scaled(by: Double(step) / 64)
            for index in 0..<FrequencyRibbon.strands {
                let h = blended.heights(strand: index)
                precondition(h[3] > h[2] && h[3] > h[4] && h[12] > h[11] && h[12] > h[13])
                checkCurve(h)
            }
        }

        let uneven = [0.02, 0.02, 0.1, 0.3, 0.05, 0.05, 0.02, 0.07, 0.0001, 0.0002, 0.0001, 0.005, 0.015, 0.02, 0.08, 0.09]
        let mix = WaveformFrame(SpectrumSnapshot(ambient: uneven, masking: uneven))
        for strand in 0..<FrequencyRibbon.strands {
            let heights = mix.ambient.heights(strand: strand)
            for i in 1..<count {
                let delta = uneven[i] - uneven[i - 1]
                let drawn = heights[i] - heights[i - 1]
                precondition(delta == 0 ? drawn == 0 : delta * drawn > 0)
            }
            checkCurve(heights)
        }
        print("PASS: fixed extrema on all 33 strands, two simultaneous tones, level changes, fade, silence and monotone curves")
    }

    static func checkCurve(_ heights: [Double]) {
        let curve = FrequencyCurve(heights)
        for i in 1..<curve.values.count {
            let start = curve.values[i - 1]
            let end = curve.values[i]
            let a = start + curve.slopes[i - 1] / 3
            let b = end - curve.slopes[i] / 3
            var previous = start
            for step in 1...32 {
                let t = Double(step) / 32
                let s = 1 - t
                let y = s*s*s*start + 3*s*s*t*a + 3*s*t*t*b + t*t*t*end
                precondition(y >= min(start, end) - 1e-12 && y <= max(start, end) + 1e-12)
                precondition((end - start) * (y - previous) >= -1e-12)
                previous = y
            }
        }
    }
}
