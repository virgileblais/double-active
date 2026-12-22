import CoreGraphics
import Foundation

// Inspect the same pixels that the player presents. No live devices or
// recording permissions are needed for these synthetic spectra.
@main
struct WaveformRenderingTests {
    struct Measurement {
        var energy = 0.0
        var center = 0.0
        var red = 0
        var green = 0

        init(_ image: CGImage) {
            let data = image.dataProvider!.data!
            let pixels = CFDataGetBytePtr(data)!
            for y in 0..<image.height {
                for x in 0..<image.width {
                    let p = pixels.advanced(by: y * image.bytesPerRow + x * 4)
                    let light = Double(p[3])
                    red += Int(p[2])
                    green += Int(p[1])
                    energy += light
                    center += light * (Double(x) + 0.5)
                }
            }
            center /= max(1, energy) * Double(image.width)
        }
    }

    @MainActor
    static func main() throws {
        let renderer = try WaveformRenderer()
        let count = WaveformFrame.bandCount
        let none = [Double](repeating: 0, count: count)
        var motion = WaveformMotion()
        let silence = motion.advance(SpectrumSnapshot(ambient: none, masking: none, outputFrames: 0))
        let empty = try renderer.capture(silence)
        precondition(Measurement(empty).energy == 0)

        for scale in [1, 2] {
            for index in 0..<count {
                var tone = none
                tone[index] = 0.008
                for room in [true, false] {
                    var track = WaveformMotion()
                    // Check several points in each turn. The center of light
                    // should remain in the band that the pointer identifies.
                    for mark in 0..<36 {
                        let frame = track.advance(SpectrumSnapshot(
                            ambient: room ? tone : none, masking: room ? none : tone,
                            outputFrames: UInt64(mark * 7200)
                        ))
                        if mark % 7 != 0 { continue }
                        let rendered = Measurement(try renderer.capture(frame, scale: scale))
                        precondition(rendered.energy > 0)
                        precondition(WaveformFrame.band(at: rendered.center) == index)
                        precondition(room ? rendered.green > rendered.red : rendered.red > rendered.green)
                    }
                }
            }
        }

        let focus = WaveformStyle(highContrast: true, differentiate: true, selection: 8)
        let normal = try renderer.capture(.resting)
        let highlighted = try renderer.capture(.resting, style: focus)
        precondition(!CFEqual(normal.dataProvider!.data, highlighted.dataProvider!.data))
        print("PASS: Metal rendered both signals at all 16 positions at 1× and 2×, silence and accessibility styling")
    }
}
