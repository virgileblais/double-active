import SwiftUI

struct SpectrumView: View {
    let signal: MaskingSignal
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        LiveSpectrum(signal: signal, reduceMotion: reduceMotion, differentiate: differentiate, contrast: contrast)
    }
}

struct LiveSpectrum: View {
    let signal: MaskingSignal
    let reduceMotion: Bool
    let differentiate: Bool
    let contrast: ColorSchemeContrast
    @State var selection: Int? = nil

    private let ambient = Color(red: 0.29, green: 0.96, blue: 0.97)
    private let masking = Color(red: 0.82, green: 0.62, blue: 1)
    private let last = Int(DABandCount) - 1
    private let inset: CGFloat = 8
    private let ticks = [(0, "63 Hz"), (4, "250 Hz"), (8, "1 kHz"), (12, "4 kHz"), (15, "11 kHz")]

    var body: some View {
        TimelineView(.periodic(from: .now, by: reduceMotion ? 1 : 0.05)) { _ in
            let snapshot = signal.snapshot
            VStack(spacing: 0) {
                legend(snapshot)
                    .frame(height: 26)
                GeometryReader { geometry in
                    Canvas { context, size in
                        draw(snapshot, context: context, size: size)
                    }
                    .contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let point):
                            let x = (point.x - inset) / max(1, geometry.size.width - 2 * inset)
                            let band = min(last, max(0, Int((x * CGFloat(last)).rounded())))
                            if selection != band { selection = band }
                        case .ended: selection = nil
                        }
                    }
                }
                .padding(.top, 8)
                .padding(.bottom, 9)
                axis
                    .padding(.horizontal, inset)
                    .frame(height: 18)
            }
            .padding(.horizontal, 36)
            .accessibilityRepresentation {
                ForEach(0...last, id: \.self) { index in
                    Text(frequency(index))
                        .accessibilityValue(
                            "Ambient \(share(snapshot.ambient[index])), masking \(share(snapshot.masking[index]))"
                        )
                }
            }
        }
        .onAppear { signal.setMetering(true) }
        .onDisappear { signal.setMetering(false) }
    }

    private func legend(_ snapshot: SpectrumSnapshot) -> some View {
        HStack(spacing: 22) {
            if let selection {
                Text(frequency(selection))
                    .fontWeight(.semibold)
            }
            key("Ambient", color: ambient, values: snapshot.ambient)
            key("Masking", color: masking, values: snapshot.masking)
        }
        .font(.callout.monospacedDigit())
        .help("Hover over a frequency to compare its share of ambient and masking sound.")
    }

    private func key(_ title: String, color: Color, values: [Double]) -> some View {
        HStack(spacing: 6) {
            if differentiate && color == masking {
                Image(systemName: "diamond.fill").font(.system(size: 9)).foregroundStyle(color)
            } else {
                Circle().fill(color).frame(width: 7, height: 7)
            }
            Text(title).foregroundStyle(.secondary)
            if let selection {
                Text(share(values[selection]))
                    .frame(minWidth: 36, alignment: .trailing)
            }
        }
    }

    private func share(_ fraction: Double) -> String {
        fraction > 0 && fraction < 0.005 ? "<1%" : fraction.formatted(.percent.precision(.fractionLength(0)))
    }

    private func frequency(_ index: Int) -> String {
        "\(Int(DABandHz(Int32(index)).rounded())) Hz"
    }

    private var axis: some View {
        GeometryReader { geometry in
            ForEach(ticks, id: \.0) { index, title in
                Text(title)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize()
                    .position(x: geometry.size.width * CGFloat(index) / CGFloat(last), y: 9)
            }
        }
    }

    private func draw(_ snapshot: SpectrumSnapshot, context: GraphicsContext, size: CGSize) {
        let height = size.height - 8
        let stride = (size.width - 2 * inset) / CGFloat(last)
        var grid = Path()
        for i in 0...last {
            let x = inset + stride * CGFloat(i)
            grid.move(to: CGPoint(x: x, y: 5))
            grid.addLine(to: CGPoint(x: x, y: height))
        }
        context.stroke(grid, with: .color(.white.opacity(0.15)),
                       style: StrokeStyle(lineWidth: 1, dash: [1, 5]))
        var baseline = Path()
        baseline.move(to: CGPoint(x: inset, y: height))
        baseline.addLine(to: CGPoint(x: size.width - inset, y: height))
        context.stroke(baseline, with: .color(.white.opacity(0.22)), lineWidth: 1)

        if let selection {
            let x = inset + CGFloat(selection) * stride
            var rule = Path()
            rule.move(to: CGPoint(x: x, y: 0))
            rule.addLine(to: CGPoint(x: x, y: height))
            context.stroke(rule, with: .color(.white.opacity(0.55)), lineWidth: 1)
        }
        trace(snapshot.masking, color: masking, in: context, size: size)
        trace(snapshot.ambient, color: ambient, in: context, size: size)
    }

    private func trace(_ values: [Double], color: Color, in context: GraphicsContext, size: CGSize) {
        guard values.contains(where: { $0 > 0 }) else { return }
        let height = size.height - 8
        let stride = (size.width - 2 * inset) / CGFloat(last)
        let points = values.enumerated().map { index, share in
            // Log-frequency centers are evenly spaced. Show a 30 dB range
            // relative to the total measured power of this trace.
            let level = 1 + log10(max(0.001, share)) / 3
            return CGPoint(x: inset + CGFloat(index) * stride, y: height - (height - 6) * level)
        }
        var path = Path()
        path.move(to: points[0])
        // Limit tangents to prevent new peaks between measured bands.
        func tangent(_ i: Int) -> CGFloat {
            guard i > 0 && i < last else { return 0 }
            let a = points[i].y - points[i - 1].y
            let b = points[i + 1].y - points[i].y
            return a * b > 0 ? 2 * a * b / (a + b) : 0
        }
        for i in 1...last {
            let a = points[i - 1], b = points[i]
            path.addCurve(
                to: b,
                control1: CGPoint(x: a.x + stride / 3, y: a.y + tangent(i - 1) / 3),
                control2: CGPoint(x: b.x - stride / 3, y: b.y - tangent(i) / 3)
            )
        }

        var fill = path
        fill.addLine(to: CGPoint(x: size.width - inset, y: height))
        fill.addLine(to: CGPoint(x: inset, y: height))
        fill.closeSubpath()
        context.fill(fill, with: .linearGradient(
            Gradient(colors: [color.opacity(0.42), color.opacity(0.03)]),
            startPoint: .zero, endPoint: CGPoint(x: 0, y: height)
        ))
        var line = context
        line.addFilter(.shadow(color: color.opacity(0.7), radius: 5))
        let stroke = StrokeStyle(
            lineWidth: contrast == .increased ? 3 : 2.25,
            lineCap: .round,
            dash: differentiate && color == masking ? [6, 5] : []
        )
        line.stroke(path, with: .color(color), style: stroke)

        if let selection {
            let point = points[selection]
            var dot = Path(ellipseIn: CGRect(x: point.x - 4.5, y: point.y - 4.5, width: 9, height: 9))
            if differentiate && color == masking {
                dot = Path { path in
                    path.move(to: CGPoint(x: point.x, y: point.y - 6))
                    path.addLine(to: CGPoint(x: point.x + 6, y: point.y))
                    path.addLine(to: CGPoint(x: point.x, y: point.y + 6))
                    path.addLine(to: CGPoint(x: point.x - 6, y: point.y))
                    path.closeSubpath()
                }
            }
            context.fill(dot, with: .color(color))
            context.stroke(dot, with: .color(.white), lineWidth: 1.5)
        }
    }
}
