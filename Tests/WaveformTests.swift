import Foundation

@main
struct WaveformTests {
    static func snapshot(_ ambient: Int?, _ masking: Int?, power: Double = 0.01, at frames: UInt64 = 0) -> SpectrumSnapshot {
        func tone(_ band: Int?) -> [Double] {
            (0..<WaveformFrame.bandCount).map { $0 == band ? power : 0 }
        }
        return SpectrumSnapshot(ambient: tone(ambient), masking: tone(masking), outputFrames: frames)
    }

    static func main() {
        let bands = WaveformFrame.bandCount
        for band in 0..<bands {
            var state = WaveformMotion()
            let mirrored = bands - 1 - band
            let shape = state.advance(snapshot(band, mirrored))
            for (ribbon, selected) in [(shape.ambient, band), (shape.masking, mirrored)] {
                let strongest = ribbon.indices.max { ribbon[$0].radius < ribbon[$1].radius }!
                let x = Double(strongest) / Double(WaveformFrame.segments)
                precondition(WaveformFrame.position(of: selected) == x)
                precondition(WaveformFrame.band(at: x) == selected)
                for section in ribbon {
                    for d in 0...32 {
                        let height = section.height(at: Double(d) / 32)
                        precondition(height.isFinite && abs(height) < 1)
                    }
                }
            }
        }
        precondition(WaveformFrame.band(at: 0) == 0 && WaveformFrame.band(at: 1) == bands - 1)

        var motion = WaveformMotion()
        let silent = motion.advance(snapshot(nil, nil))
        precondition((silent.ambient + silent.masking).allSatisfy { $0.radius == 0 && $0.trail == 0 })
        let quiet = motion.advance(snapshot(8, nil, power: 1e-6, at: 48000))
        let strong = motion.advance(snapshot(8, nil, at: 96000))
        let center = WaveformFrame.segments / 2
        precondition(strong.ambient[center].radius > 2 * quiet.ambient[center].radius)
        let still = motion.advance(snapshot(8, nil, at: 96000))
        precondition(still.ambient.map(\.angle) == strong.ambient.map(\.angle))
        let moved = motion.advance(snapshot(8, nil, at: 98400))
        precondition(moved.ambient.map(\.angle) != still.ambient.map(\.angle))
        precondition(moved.masking.allSatisfy { $0.radius == 0 })
        let half = still.blended(with: moved, by: 0.5)
        for index in still.ambient.indices {
            let start = still.ambient[index].angle
            let end = moved.ambient[index].angle
            precondition(abs(half.ambient[index].angle - (start + end) / 2) < 1e-10)
        }
        precondition(still.blended(with: moved, by: -1).ambient.map(\.angle) == still.ambient.map(\.angle))
        precondition(still.blended(with: moved, by: 2).ambient.map(\.angle) == moved.ambient.map(\.angle))
        let faded = motion.advance(snapshot(nil, nil, at: 100800))
        precondition(faded.ambient[center].radius < faded.ambient[center].trail)

        let a = motion.advance(snapshot(5, 9, at: 144000), reduceMotion: true)
        let b = motion.advance(snapshot(5, 9, at: 192000), reduceMotion: true)
        precondition(a.ambient.map(\.angle) == b.ambient.map(\.angle))
        let c = motion.advance(snapshot(11, 9, at: 240000), reduceMotion: true)
        precondition(a.ambient.map(\.radius) != c.ambient.map(\.radius))
        precondition(a.masking.map(\.radius) == c.masking.map(\.radius))
        print("PASS: two independent ribbons, 16 frequency centers, silence, level, trails, audio clock and Reduce Motion")
    }
}
