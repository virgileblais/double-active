import SwiftUI

// Use the same sections when no Metal device or pipeline is available.
struct CanvasWaveform: View {
    let frame: WaveformFrame
    let style: WaveformStyle

    var body: some View {
        Canvas { context, size in
            context.blendMode = .plusLighter
            draw(frame.masking, ambient: false, size: size, context: context)
            draw(frame.ambient, ambient: true, size: size, context: context)
        }
    }

    private func draw(
        _ sections: [RibbonSection], ambient: Bool, size: CGSize, context: GraphicsContext
    ) {
        guard sections.contains(where: { max($0.radius, $0.trail) > 0.003 }) else { return }
        let n = sections.count - 1
        let mid = size.height * 0.5
        let span = size.height * 0.43
        let strands = 36
        let selection = style.selection.map(WaveformFrame.position)

        func points(_ depth: Double) -> [CGPoint] {
            sections.enumerated().map { i, section in
                CGPoint(x: size.width * Double(i) / Double(n), y: mid - section.height(at: depth) * span)
            }
        }

        func paint(_ depth: Double, highlight: Double = 0) -> GraphicsContext.Shading {
            let stops: [Gradient.Stop] = stride(from: 0, through: n, by: 4).map { i in
                let x = Double(i) / Double(n)
                let s = sections[i]
                let focus = selection.map { 0.72 + 0.6 * exp(-pow((x - $0) * 15, 2)) } ?? 1
                let amount = min(1, max(s.radius, s.trail) * 2.3 * focus)
                let surface = s.angle + (2 * depth - 1) * s.halfArc
                let specular = pow(abs(sin(surface)), 8)
                let hue = ambient
                    ? 0.495 + 0.09 * x + 0.052 * depth - 0.035 * sin(surface)
                    : 0.605 + 0.12 * x + 0.065 * depth - 0.032 * sin(surface)
                let color = Color(
                    hue: hue, saturation: 0.82 - highlight - specular * 0.24,
                    brightness: 0.87 + 0.13 * specular
                )
                return Gradient.Stop(color: color.opacity(amount), location: x)
            }
            return .linearGradient(
                Gradient(stops: stops), startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0)
            )
        }

        func append(_ line: [CGPoint], to path: inout Path) {
            for i in 1..<line.count {
                let a = line[i - 1], b = line[i]
                path.addQuadCurve(
                    to: CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2),
                    control: a
                )
            }
            path.addLine(to: line[n])
        }

        var paths = [Path]()
        var surfaces = [Path]()
        var prior = [CGPoint]()
        for i in 0...strands {
            let line = points(Double(i) / Double(strands))
            var path = Path()
            path.move(to: line[0])
            append(line, to: &path)
            paths.append(path)
            if i % 6 == 0 {
                if !prior.isEmpty {
                    path.addLine(to: prior[n])
                    append(Array(prior.reversed()), to: &path)
                    path.closeSubpath()
                    surfaces.append(path)
                }
                prior = line
            }
        }

        let material = paint(0.5)
        var glow = context
        glow.opacity = 0.2
        glow.addFilter(.blur(radius: 12))
        glow.drawLayer { layer in
            for surface in surfaces { layer.fill(surface, with: material) }
            for path in [paths[0], paths[strands]] {
                layer.stroke(path, with: material, lineWidth: 4)
            }
        }

        for (index, surface) in surfaces.enumerated() {
            var fill = context
            fill.opacity = [0.23, 0.14, 0.08, 0.045, 0.055, 0.11][index]
            fill.fill(surface, with: paint(Double(index) / 5))
        }
        let shades = (0...6).map { i in paint(Double(i) / 6) }
        for (index, path) in paths.enumerated() {
            let depth = Double(index) / Double(strands)
            let edge = index == 0 || index == strands
            var line = context
            line.opacity = edge ? (index == 0 ? 0.94 : 0.68) : 0.13 + 0.1 * pow(2 * depth - 1, 2)
            let width = edge ? (style.highContrast ? 2.1 : 1.0) : 0.48
            let ink = edge ? paint(depth, highlight: 0.25) : shades[Int((depth * 6).rounded())]
            line.stroke(path, with: ink, style: StrokeStyle(
                lineWidth: width,
                lineCap: .round,
                lineJoin: .round,
                dash: style.differentiate && !ambient && edge ? [7, 5] : []
            ))
        }
    }
}
