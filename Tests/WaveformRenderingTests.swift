import AVFoundation
import SwiftUI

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
                    if y == 0 || y == image.height - 1 {
                        precondition(light == 0, "Glow was clipped at the edge of the player")
                    }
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
    static func main() async throws {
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

        let normal = try renderer.capture(.resting)
        for style in [WaveformStyle(highContrast: true), .init(differentiate: true), .init(selection: 8)] {
            let styled = try renderer.capture(.resting, style: style)
            precondition(!CFEqual(normal.dataProvider!.data, styled.dataProvider!.data))
        }
        print("PASS: Metal rendered both signals at all 16 positions at 1× and 2×, silence and accessibility styling")
        try await checkPlayer()
    }

    // Exercise the complete path from PCM through both filter banks to the
    // actual SwiftUI/MetalKit view, with an offscreen, active scene.
    @MainActor
    private static func checkPlayer() async throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let signal = try MaskingSignal()
        let view = LiveWaveform(signal: signal).frame(width: 484, height: 210)
        let host = NSHostingView(rootView: view.environment(\.scenePhase, .active))
        let window = NSWindow(
            contentRect: CGRect(origin: .zero, size: host.fittingSize),
            styleMask: .borderless, backing: .buffered, defer: false
        )
        window.contentView = host
        window.display()

        func surface(_ view: NSView) -> MetalWaveform.Surface? {
            if let layer = view as? MetalWaveform.Surface { return layer }
            for child in view.subviews {
                if let layer = surface(child) { return layer }
            }
            return nil
        }

        let format = AVAudioFormat(standardFormatWithSampleRate: MaskingSignal.rate, channels: 2)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4800)!
        buffer.frameLength = buffer.frameCapacity
        var silent = ObjCBool(false)
        func feed(_ hz: Double) {
            let input = (0..<4800).map { Float(0.06 * sin(Double($0) * 2 * .pi * hz / MaskingSignal.rate)) }
            input.withUnsafeBufferPointer {
                signal.analyze($0.baseAddress!, frames: 4800, sampleRate: MaskingSignal.rate)
            }
            let status = signal.render(frames: 4800, output: buffer.mutableAudioBufferList, silent: &silent)
            precondition(status == noErr)
        }

        for target in [2, 12, 8] {
            let hz = Double(DABandHz(Int32(target)))
            var arrived = false
            for _ in 0..<50 {
                feed(hz)
                try await Task.sleep(for: .milliseconds(30))
                window.displayIfNeeded()
                guard let frame = surface(host)?.waveform,
                      frame.masking.contains(where: { $0.radius > 0 }),
                      let peak = frame.ambient.indices.max(by: { frame.ambient[$0].radius < frame.ambient[$1].radius })
                else { continue }
                let band = WaveformFrame.band(at: Double(peak) / Double(WaveformFrame.segments))
                if band == target && frame.ambient[peak].radius > 0.7 {
                    arrived = true
                    break
                }
            }
            precondition(arrived, "Live waveform did not track \(hz) Hz")
        }
        host.rootView = view.environment(\.scenePhase, .background)
        window.display()
        for _ in 0..<25 {
            try await Task.sleep(for: .milliseconds(30))
            feed(1000)
            if signal.snapshot.maskingPower == 0 { break }
        }
        precondition(signal.snapshot.maskingPower == 0)
        print("PASS: live Metal view tracked 125 Hz → 4 kHz → 1 kHz and suspended metering in the background")
    }
}
