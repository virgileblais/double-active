import AVFoundation
import SwiftUI

// Inspect the actual extrema of the player drawing, not the center of
// brightness. A wave drifting sideways can still have a stationary centroid.
@main
struct WaveformRenderingTests {
    struct Trace {
        var alpha: [UInt8]
        let width: Int
        let height: Int

        init(_ image: CGImage) {
            width = image.width
            height = image.height
            let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                    bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            let bytes = context.data!.assumingMemoryBound(to: UInt8.self)
            alpha = (0..<(width * height)).map { bytes[4 * $0 + 3] }
        }

        var empty: Bool { !alpha.contains { $0 > 0 } }

        func checkPeak(_ band: Int, top: Bool) {
            let first = alpha.firstIndex(where: { $0 > 8 })!
            let last = alpha.lastIndex(where: { $0 > 8 })!
            precondition(first >= width && last < alpha.count - width, "Clipped waveform at a vertical edge")
            let row = (top ? first : last) / width
            let ink = (0..<width).filter { alpha[row * width + $0] > 8 }
            let peak = (Double(ink.first! + ink.last!) + 1) / (2 * Double(width))
            let error = abs(peak - FrequencyRibbon.position(of: band)) * Double(width)
            precondition(error <= 2.5, "Band \(band) peak displaced by \(error) pixels")
            precondition(FrequencyRibbon.band(at: peak) == band)
        }
    }

    @MainActor
    static func capture(_ frame: WaveformFrame, scale: Int = 2, marks: Bool = false) -> Trace {
        let view = Waveform(frame: frame, differentiate: marks)
            .frame(width: 484, height: Waveform.height)
            .environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: view)
        renderer.scale = CGFloat(scale)
        return Trace(renderer.cgImage!)
    }

    @MainActor
    static func main() async throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        precondition(capture(.silent).empty)
        let none = [Double](repeating: 0, count: FrequencyRibbon.count)
        for scale in [1, 2] {
            for i in none.indices {
                for power in [0.00001, 0.008] {
                    var tone = none
                    tone[i] = power
                    for room in [true, false] {
                        let snapshot = SpectrumSnapshot(ambient: room ? tone : none, masking: room ? none : tone)
                        let frame = WaveformFrame(snapshot)
                        capture(frame, scale: scale).checkPeak(i, top: room)
                        let fading = WaveformFrame(
                            ambient: frame.ambient.scaled(by: 0.5), masking: frame.masking.scaled(by: 0.5)
                        )
                        capture(fading, scale: scale).checkPeak(i, top: room)
                    }
                }
            }
        }
        let steady = WaveformFrame(SpectrumSnapshot(ambient: [0.03] + none.dropFirst(), masking: none))
        let first = capture(steady)
        try await Task.sleep(for: .milliseconds(180))
        precondition(first.alpha == capture(steady).alpha)
        precondition(first.alpha != capture(steady, marks: true).alpha)
        print("PASS: all 16 visible peaks and troughs fixed at 1× and 2×, level changes, pause fade, identical frames and accessibility marks")
        try await checkPlayer()
    }

    // Drive both meters with synthetic PCM, then exercise the live view's
    // subscription in an offscreen window without touching a real microphone.
    @MainActor
    private static func checkPlayer() async throws {
        let signal = try MaskingSignal()
        let view = LiveWaveform(signal: signal).frame(width: 484, height: Waveform.height)
        let host = NSHostingView(rootView: view.environment(\.scenePhase, .active))
        let window = NSWindow(
            contentRect: CGRect(origin: .zero, size: host.fittingSize),
            styleMask: .borderless, backing: .buffered, defer: false
        )
        window.contentView = host
        window.display()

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
            for _ in 0..<32 {
                feed(hz)
                try await Task.sleep(for: .milliseconds(8))
                window.displayIfNeeded()
            }
            let snapshot = signal.snapshot
            precondition(snapshot.maskingPower > 0, "Live view did not start metering")
            precondition(snapshot.ambient[target] == snapshot.ambient.max()!)
            let trace = WaveformFrame(ambient: WaveformFrame(snapshot).ambient, masking: .zero)
            capture(trace).checkPeak(target, top: true)
        }
        host.rootView = view.environment(\.scenePhase, .background)
        window.display()
        for _ in 0..<25 {
            try await Task.sleep(for: .milliseconds(30))
            feed(1000)
            if signal.snapshot.maskingPower == 0 { break }
        }
        precondition(signal.snapshot.maskingPower == 0)
        print("PASS: PCM → 125 Hz, 4 kHz and 1 kHz at fixed centers, metering suspended in the background")
    }
}
