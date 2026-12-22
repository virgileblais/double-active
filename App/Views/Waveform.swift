import SwiftUI

struct Soundscape: View {
    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.068, green: 0.103, blue: 0.205),
                         Color(red: 0.033, green: 0.063, blue: 0.140)],
                startPoint: .top, endPoint: .bottom
            )
            RadialGradient(
                colors: [Color.cyan.opacity(0.23), .clear],
                center: UnitPoint(x: 0.13, y: 0.44), startRadius: 0, endRadius: 280
            )
            RadialGradient(
                colors: [Color(red: 0.53, green: 0.30, blue: 1).opacity(0.32), .clear],
                center: UnitPoint(x: 0.87, y: 0.46), startRadius: 0, endRadius: 270
            )
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

// Two families of curves share one horizontal frequency axis. The coefficients
// of the synthesis filters gently displace the ribbons while audio is playing.
struct Waveform: View {
    var signal: MaskingSignal?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 24, paused: signal == nil || reduceMotion)) { timeline in
            let time = signal == nil || reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate
            let spectrum = signal?.spectrum ?? []
            Canvas { context, size in
                context.blendMode = .plusLighter
                for layer in 0...1 {
                    drawRibbon(layer, size: size, time: time, spectrum: spectrum, context: context)
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func drawRibbon(
        _ layer: Int, size: CGSize, time: Double, spectrum: [Double], context: GraphicsContext
    ) {
        let first = layer == 0
        let colors = first
            ? [Color.cyan, Color(red: 0.25, green: 1, blue: 0.94), Color.blue, Color.indigo]
            : [Color.indigo, Color.blue, Color(red: 0.82, green: 0.55, blue: 1), Color.purple]
        let gradient = GraphicsContext.Shading.linearGradient(
            Gradient(colors: colors), startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0)
        )
        let direction: Double = first ? 1 : -1
        let phase = time * (first ? 0.67 : 0.51)
        let steps = 140
        let strands = 33
        var paths = [Path](repeating: Path(), count: strands)
        for i in 0...steps {
            let x = Double(i) / Double(steps)
            let position = x * Double(max(0, spectrum.count - 1))
            let bin = Int(position)
            let fraction = position - Double(bin)
            var weight = 0.23
            if !spectrum.isEmpty {
                weight = spectrum[bin] * (1 - fraction)
                    + spectrum[min(bin + 1, spectrum.count - 1)] * fraction
            }
            let u = first ? x : 1 - x
            let envelope = exp(-pow((u - 0.39) / 0.34, 2))
            let swell = (0.31 + (weight - 0.23) * 0.40) * envelope
            let sweep = 0.32 * sin(phase) + 0.16 * sin(1.67 * phase)
            let angle = (u - 0.045) * 3.15 * .pi + sweep
            let twist = 1.25 * cos(5.7 * u + 0.75 * sin(phase)) + 0.35
            let ripple = 0.023 * sin(23 * u - phase)
            for j in 0..<strands {
                let depth = Double(j) / Double(strands - 1) - 0.5
                let offset = angle + depth * twist * 2
                let y = 0.5 + swell * cos(offset) + ripple
                    + depth * (0.09 + 0.12 * sin(8 * u + phase)) * direction
                let point = CGPoint(x: size.width * x, y: size.height * y)
                if i == 0 {
                    paths[j].move(to: point)
                } else {
                    paths[j].addLine(to: point)
                }
            }
        }
        for (index, path) in paths.enumerated() {
            var line = context
            let rim = index == 0 || index == strands - 1
            line.opacity = rim ? 0.78 : 0.28
            line.stroke(path, with: gradient, lineWidth: rim ? 1.35 : 0.65)
        }
    }
}

struct SpectrumView: View {
    let signal: MaskingSignal
    @State private var highlighted: Int?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { _ in
            let gains = signal.spectrum
            let total = max(0.0001, gains.reduce(0) { $0 + $1 * $1 })
            let highest = max(0.01, gains.max() ?? 0)
            let selected = highlighted ?? gains.firstIndex(of: highest) ?? 0
            VStack(alignment: .leading, spacing: 12) {
                Text("Masking Mix").font(.headline)
                HStack(alignment: .bottom, spacing: 0) {
                    ForEach(gains.indices, id: \.self) { index in
                        let gain = gains[index]
                        Capsule()
                            .fill(Color(hue: 0.51 + Double(index) * 0.015, saturation: 0.6, brightness: 0.95))
                            .frame(width: 11, height: max(4, gain * 84 / highest))
                            .opacity(highlighted == nil || selected == index ? 1 : 0.45)
                            .frame(width: 16, height: 86, alignment: .bottom)
                            .contentShape(Rectangle())
                            .onHover { inside in
                                if inside { highlighted = index }
                                else if highlighted == index { highlighted = nil }
                            }
                            .accessibilityElement()
                            .accessibilityLabel(frequency(index))
                            .accessibilityValue((gain * gain / total).formatted(.percent))
                    }
                }
                HStack {
                    Text("63 Hz")
                    Spacer()
                    Text("1 kHz")
                    Spacer()
                    Text("11 kHz")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                Divider()
                HStack {
                    Text(highlighted == nil ? "Strongest band" : "Selected band")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(frequency(selected))
                    Text(gains[selected] * gains[selected] / total, format: .percent.precision(.fractionLength(0)))
                        .fontWeight(.medium)
                }
                .monospacedDigit()
            }
            .frame(width: 256)
            .padding(20)
        }
    }

    private func frequency(_ index: Int) -> String {
        "\(Int(DABandHz(Int32(index)).rounded())) Hz"
    }
}
