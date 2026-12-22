import SwiftUI

struct Waveform: View {
    let frame: WaveformFrame
    var selection: Int?
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let style = WaveformStyle(
            highContrast: contrast == .increased, differentiate: differentiate, selection: selection
        )
        if let renderer = WaveformRenderer.shared {
            MetalWaveform(renderer: renderer, frame: frame, style: style)
        } else {
            CanvasWaveform(frame: frame, style: style)
        }
    }
}

struct LiveWaveform: View {
    let signal: MaskingSignal
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate
    @Environment(\.scenePhase) private var scene
    @State private var selection: Int?
    @State private var reading: Reading?

    // The filter banks publish every 50 ms. Interpolate the two most recent
    // shapes for the display without polling the audio thread on every draw.
    private struct Reading {
        let snapshot: SpectrumSnapshot
        let previous: WaveformFrame
        let current: WaveformFrame
        let date: Date
    }

    var body: some View {
        let suspended = scene == .background
        GeometryReader { geometry in
            if let reading {
                let fps = WaveformRenderer.shared == nil ? 30.0 : 60.0
                TimelineView(.animation(minimumInterval: 1 / fps, paused: reduceMotion || suspended)) { clock in
                    let t = reduceMotion ? 1 : clock.date.timeIntervalSince(reading.date) / 0.05
                    Waveform(frame: reading.previous.blended(with: reading.current, by: t), selection: selection)
                }
                .frame(width: geometry.size.width, height: geometry.size.height)
                .overlay {
                    if let selection {
                        WaveformReadout(snapshot: reading.snapshot, selection: selection, differentiate: differentiate)
                            .allowsHitTesting(false)
                    }
                }
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let point):
                        let band = WaveformFrame.band(at: point.x / max(1, geometry.size.width))
                        if selection != band { selection = band }
                    case .ended: selection = nil
                    }
                }
                .accessibilityRepresentation {
                    ForEach(0..<WaveformFrame.bandCount, id: \.self) { index in
                        Text(frequency(index))
                            .accessibilityValue(
                                "Ambient \(share(reading.snapshot.ambient[index])), masking \(share(reading.snapshot.masking[index]))"
                            )
                    }
                }
            }
        }
        .onChange(of: suspended, initial: true) { _, hidden in
            signal.setMetering(!hidden)
            if hidden { selection = nil }
        }
        .onDisappear { signal.setMetering(false) }
        .task(id: suspended ? nil : reduceMotion) {
            guard !suspended else { return }
            var motion = WaveformMotion()
            var previous: WaveformFrame?
            while !Task.isCancelled {
                let snapshot = signal.snapshot
                let next = motion.advance(snapshot, reduceMotion: reduceMotion)
                reading = Reading(snapshot: snapshot, previous: previous ?? next, current: next, date: .now)
                previous = next
                try? await Task.sleep(for: .milliseconds(reduceMotion ? 500 : 50))
            }
        }
    }
}

struct WaveformReadout: View {
    let snapshot: SpectrumSnapshot
    let selection: Int
    let differentiate: Bool

    var body: some View {
        GeometryReader { geometry in
            Rectangle()
                .fill(.linearGradient(colors: [.clear, .white.opacity(0.35), .clear], startPoint: .top, endPoint: .bottom))
                .frame(width: 1)
                .position(x: geometry.size.width * WaveformFrame.position(of: selection), y: geometry.size.height / 2)
        }
        .overlay(alignment: .top) {
            HStack(spacing: 15) {
                Text(frequency(selection))
                    .fontWeight(.semibold)
                    .frame(width: 64)
                key("Ambient", "circle.fill", Color(red: 0.20, green: 0.95, blue: 1), snapshot.ambient[selection])
                key("Masking", differentiate ? "diamond.fill" : "circle.fill",
                    Color(red: 0.82, green: 0.62, blue: 1), snapshot.masking[selection])
            }
            .font(.callout.monospacedDigit())
            .lineLimit(1)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .foregroundStyle(.white)
            .background(.black.opacity(0.32), in: .capsule)
            .glassEffect(.regular, in: .capsule)
            .offset(y: -12)
        }
    }

    private func key(_ title: String, _ symbol: String, _ color: Color, _ value: Double) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).font(.system(size: 8)).foregroundStyle(color)
            Text(title).foregroundStyle(.white.opacity(0.84))
            Text(share(value)).frame(width: 37, alignment: .trailing)
        }
    }
}

private func share(_ fraction: Double) -> String {
    fraction > 0 && fraction < 0.005 ? "<1%" : fraction.formatted(.percent.precision(.fractionLength(0)))
}

private func frequency(_ index: Int) -> String {
    "\(Int(DABandHz(Int32(index)).rounded())) Hz"
}
