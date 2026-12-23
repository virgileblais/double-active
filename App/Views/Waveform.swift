import SwiftUI

// The two original cyan and violet ribbons, drawn from the input and
// synthesized output meters on the exact same horizontal frequency scale.
struct Waveform: View, Animatable {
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
            if let selection {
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
        let gradient = GraphicsContext.Shading.linearGradient(
            Gradient(colors: colors), startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0)
        )
        let direction: Double = first ? 1 : -1
        let strands = FrequencyRibbon.strands
        let highContrast = contrast == .increased
        let alpha = min(1, ribbon.level * 2)
        for index in 0..<strands {
            let curve = FrequencyCurve(ribbon.heights(strand: index))
            let path = curve.path(in: size, direction: direction)
            var line = context
            let rim = index == 0 || index == strands - 1
            line.opacity = alpha * (rim ? (highContrast ? 1 : 0.82) : (dark ? 0.24 : 0.20))
            line.stroke(path, with: gradient, lineWidth: rim ? (highContrast ? 2 : 1.35) : 0.65)
        }
        guard differentiate || selection != nil else { return }
        let centers = ribbon.heights(strand: strands / 2)
        for i in centers.indices where differentiate || selection == i {
            let point = CGPoint(
                x: size.width * FrequencyRibbon.position(of: i),
                y: size.height * (0.5 - direction * 0.46 * centers[i])
            )
            let radius: Double = selection == i ? 3.6 : 2.0
            let inset = CGRect(origin: point, size: .zero).insetBy(dx: -radius, dy: -radius)
            let mark = first ? Path(ellipseIn: inset) : Path(inset)
            context.fill(mark, with: .color(dark ? .white : .black))
        }
    }
}
