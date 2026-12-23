import SwiftUI

struct LiveWaveform: View {
    let signal: MaskingSignal?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate
    @Environment(\.scenePhase) private var scene
    @State private var selection: Int?
    @State private var hoverOrigin: CGPoint?
    @State private var snapshot: SpectrumSnapshot?
    @State private var frame = WaveformFrame.silent
    @State private var subscribed: MaskingSignal?

    private struct Subscription: Equatable {
        var id: ObjectIdentifier?
        var reduceMotion: Bool
    }

    var body: some View {
        let active = scene == .background ? nil : signal
        GeometryReader { geometry in
            Waveform(frame: frame, selection: selection, differentiate: differentiate)
                .overlay(alignment: .top) {
                    if let selection, let snapshot, active != nil {
                        WaveformReadout(snapshot: snapshot, selection: selection, differentiate: differentiate)
                            .allowsHitTesting(false)
                            .offset(y: -20)
                    }
                }
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let point):
                        guard active != nil, frame != .silent else { return }
                        // Play can reveal the spectrum under a stationary
                        // pointer. Only show the readout after actual motion.
                        guard let origin = hoverOrigin else { hoverOrigin = point; return }
                        guard selection != nil || hypot(point.x - origin.x, point.y - origin.y) >= 2 else { return }
                        let band = FrequencyRibbon.band(at: point.x / max(1, geometry.size.width))
                        if selection != band { selection = band }
                    case .ended:
                        selection = nil
                        hoverOrigin = nil
                    }
                }
                .accessibilityRepresentation {
                    if let snapshot, active != nil {
                        ForEach(0..<FrequencyRibbon.count, id: \.self) { index in
                            Text(frequency(index))
                                .accessibilityValue(
                                    "Ambient \(share(snapshot.ambient[index])), masking \(share(snapshot.masking[index]))"
                                )
                        }
                    }
                }
        }
        .allowsHitTesting(active != nil)
        .task(id: Subscription(id: active.map(ObjectIdentifier.init), reduceMotion: reduceMotion)) {
            subscribe(to: active)
            guard let active else {
                selection = nil
                hoverOrigin = nil
                snapshot = nil
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.40)) { frame = .silent }
                return
            }
            // The filter banks publish every 50 ms. No display clock runs
            // while paused. Identical measurements cannot move the drawing.
            while !Task.isCancelled {
                let reading = active.snapshot
                let next = WaveformFrame(reading)
                if next != frame {
                    snapshot = reading
                    withAnimation(reduceMotion ? nil : .linear(duration: 0.10)) { frame = next }
                }
                do { try await Task.sleep(for: .milliseconds(reduceMotion ? 500 : 100)) }
                catch { return }
            }
        }
        .onDisappear { subscribe(to: nil) }
    }

    private func subscribe(to next: MaskingSignal?) {
        guard next !== subscribed else { return }
        subscribed?.setMetering(false)
        subscribed = next
        next?.setMetering(true)
    }
}

struct WaveformReadout: View {
    let snapshot: SpectrumSnapshot
    let selection: Int
    let differentiate: Bool

    var body: some View {
        HStack(spacing: 15) {
            Text(frequency(selection)).fontWeight(.semibold).frame(width: 66)
            key("Ambient", "circle.fill", .cyan, snapshot.ambient[selection])
            key("Mix", differentiate ? "square.fill" : "circle.fill", .purple, snapshot.masking[selection])
        }
        .font(.callout.monospacedDigit())
        .lineLimit(1)
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .glassEffect(.regular, in: .capsule)
        .accessibilityHidden(true)
    }

    private func key(_ title: String, _ symbol: String, _ color: Color, _ value: Double) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).font(.system(size: 8)).foregroundStyle(color)
            Text(title).foregroundStyle(.secondary)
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
