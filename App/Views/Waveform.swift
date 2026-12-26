import SwiftUI

struct Waveform: View, Animatable {
    static let height: CGFloat = 182
    nonisolated var frame: WaveformFrame
    var selection: Int?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    var differentiate = false

    nonisolated var animatableData: AnimatablePair<FrequencyRibbon, FrequencyRibbon> {
        get { .init(frame.ambient, frame.masking) }
        set { frame = WaveformFrame(ambient: newValue.first, masking: newValue.second) }
    }

    var body: some View {
        Canvas { context, size in
            if let selection, frame != .silent {
                let x = FrequencyRibbon.position(of: selection) * size.width
                let ink = (scheme == .dark ? Color.white : .black).opacity(0.42)
                let line = Path(CGRect(x: x - 0.5, y: 0, width: 1, height: size.height))
                context.fill(line, with: .linearGradient(
                    Gradient(colors: [.clear, ink, .clear]),
                    startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)
                ))
            }
            if scheme == .dark { context.blendMode = .plusLighter }
            drawRibbon(frame.ambient, first: true, size: size, context: context)
            drawRibbon(frame.masking, first: false, size: size, context: context)
        }
    }

    private func drawRibbon(
        _ ribbon: FrequencyRibbon, first: Bool, size: CGSize, context: GraphicsContext
    ) {
        guard ribbon.level > 0.001 else { return }
        let dark = scheme == .dark
        let colors = first
            ? [Color.cyan, dark ? Color(red: 0.25, green: 1, blue: 0.94) : Color.teal, Color.blue, Color.indigo]
            : [Color.indigo, Color.blue, dark ? Color(red: 0.82, green: 0.55, blue: 1) : .indigo, Color.purple]

        let spectrum = ribbon.spectrum
        let geometry = first ? RibbonGeometry.ambient : .masking
        let gradient = GraphicsContext.Shading.linearGradient(
            shading(colors, spectrum: spectrum, first: first),
            startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0)
        )
        let steps = RibbonGeometry.steps
        let strands = RibbonGeometry.strands
        var paths = [Path](repeating: Path(), count: strands)
        for i in 0...steps {
            let x = Double(i) / Double(steps)
            let response = geometry.response(at: i, spectrum: spectrum)
            for j in 0..<strands {
                let y = geometry.y(step: i, strand: j, response: response, level: ribbon.level)
                let point = CGPoint(x: size.width * x, y: size.height * y)
                if i == 0 {
                    paths[j].move(to: point)
                } else {
                    paths[j].addLine(to: point)
                }
            }
        }
        let highContrast = contrast == .increased
        let alpha = min(1, ribbon.level * 2)
        for (index, path) in paths.enumerated() {
            var line = context
            let rim = index == 0 || index == strands - 1
            line.opacity = alpha * (rim ? (highContrast ? 1 : 0.78) : (dark ? 0.28 : 0.20))
            line.stroke(path, with: gradient, lineWidth: rim ? (highContrast ? 2 : 1.35) : 0.65)
        }
        guard differentiate || selection != nil else { return }
        for i in 0..<FrequencyRibbon.count where differentiate || selection == i {
            let step = FrequencyRibbon.sample(of: i)
            let response = geometry.response(at: step, spectrum: spectrum)
            let y = geometry.y(step: step, strand: strands / 2, response: response, level: ribbon.level)
            let point = CGPoint(x: size.width * FrequencyRibbon.position(of: i), y: size.height * y)
            let radius: Double = selection == i ? 3.6 : 2.0
            let inset = CGRect(origin: point, size: .zero).insetBy(dx: -radius, dy: -radius)
            let mark = first ? Path(ellipseIn: inset) : Path(inset)
            context.fill(mark, with: .color(dark ? .white : .black))
        }
    }

    // Keep the original four colors. The light on each strand reads the
    // unsmoothed spatial distribution, including tones close together.
    private func shading(_ colors: [Color], spectrum: SIMD16<Double>, first: Bool) -> Gradient {
        let original = Gradient(colors: colors)
        guard spectrum != SIMD16(repeating: FrequencyRibbon.uniform) else { return original }
        let accent = first ? Color(red: 0.18, green: 1, blue: 0.99) : Color(red: 0.94, green: 0.58, blue: 1)
        let tint = scheme == .dark ? accent : (first ? Color.teal : .purple)
        let anchors = original.stops.map { Double($0.location) }
        let bands = (0..<FrequencyRibbon.count).map { FrequencyRibbon.position(of: $0) }
        let stops: [Gradient.Stop] = (anchors + bands).sorted().map { x in
            let p = x * Double(colors.count - 1)
            let i = min(colors.count - 2, Int(p))
            let base = colors[i].mix(with: colors[i + 1], by: p - Double(i), in: .device)
            let index = FrequencyRibbon.index(at: x)
            let j = min(FrequencyRibbon.count - 2, Int(index))
            let strength = spectrum[j] + (index - Double(j)) * (spectrum[j + 1] - spectrum[j])
            let brightness = min(1, strength / FrequencyRibbon.uniform)
            let emphasis = max(0, min(1, (strength - FrequencyRibbon.uniform) / 0.44))
            let color = base.mix(with: tint, by: emphasis * 0.92).opacity(0.36 + brightness * 0.64)
            return .init(color: color, location: x)
        }
        return Gradient(stops: stops)
    }
}
