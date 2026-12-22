import MetalKit
import SwiftUI

struct WaveformStyle {
    var highContrast = false
    var differentiate = false
    var selection: Int?
}

// The app presents the same render pass that the preview and pixel tests
// render offscreen. Only the two arrays of numeric cross sections reach Metal.
@MainActor
final class WaveformRenderer {
    enum Failure: Error { case noGPU, noEncoder }

    static let shared = try? WaveformRenderer()
    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState

    init() throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue()
        else { throw Failure.noGPU }
        self.device = device
        self.queue = queue
        let library = try device.makeLibrary(source: Self.material, options: nil)
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "sectionVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "ribbonLight")
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
    }

    func render(
        _ frame: WaveformFrame, style: WaveformStyle, into texture: MTLTexture, scale: CGFloat,
        drawable: CAMetalDrawable? = nil
    ) throws -> MTLCommandBuffer {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let command = queue.makeCommandBuffer(),
              let encoder = command.makeRenderCommandEncoder(descriptor: pass)
        else { throw Failure.noEncoder }
        encoder.setRenderPipelineState(pipeline)

        var dimensions = SIMD4<Float>(
            Float(texture.width), Float(texture.height), Float(WaveformFrame.segments), Float(scale)
        )
        let selection = style.selection.map(WaveformFrame.position) ?? -1
        var appearance = SIMD4<Float>(
            style.highContrast ? 1 : 0, style.differentiate ? 1 : 0, Float(selection), 0
        )
        let size = MemoryLayout<SIMD4<Float>>.stride
        encoder.setVertexBytes(&dimensions, length: size, index: 0)
        encoder.setFragmentBytes(&dimensions, length: size, index: 0)
        encoder.setFragmentBytes(&appearance, length: size, index: 1)
        for (index, sections) in [frame.ambient, frame.masking].enumerated() {
            // Remove full rotations together so multi-hour sessions keep
            // subpixel precision without a discontinuity between bands.
            let turn = (sections[0].angle / (2 * .pi)).rounded() * 2 * .pi
            let columns = sections.map {
                SIMD4<Float>(Float($0.radius), Float($0.trail), Float($0.angle - turn), Float($0.halfArc))
            }
            columns.withUnsafeBytes { bytes in
                encoder.setVertexBytes(bytes.baseAddress!, length: bytes.count, index: index + 1)
            }
        }
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 2 * (3 * WaveformFrame.segments + 1))
        encoder.endEncoding()
        if let drawable { command.present(drawable) }
        command.commit()
        return command
    }
}

struct MetalWaveform: NSViewRepresentable {
    let renderer: WaveformRenderer
    let frame: WaveformFrame
    let style: WaveformStyle

    func makeNSView(context: Context) -> Surface {
        let surface = Surface(frame: .zero, device: renderer.device)
        surface.renderer = renderer
        surface.colorPixelFormat = .bgra8Unorm
        surface.clearColor = MTLClearColorMake(0, 0, 0, 0)
        surface.layer?.isOpaque = false
        (surface.layer as? CAMetalLayer)?.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        // Driven solely by new frames from the view. No second display link.
        surface.isPaused = true
        surface.enableSetNeedsDisplay = true
        return surface
    }

    func updateNSView(_ surface: Surface, context: Context) {
        surface.waveform = frame
        surface.style = style
        surface.needsDisplay = true
    }

    final class Surface: MTKView {
        var renderer: WaveformRenderer?
        var waveform: WaveformFrame?
        var style = WaveformStyle()
        override var isOpaque: Bool { false }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func draw(_ dirtyRect: NSRect) {
            guard let renderer, let waveform, bounds.width > 0, let drawable = currentDrawable else { return }
            let texture = drawable.texture
            _ = try? renderer.render(
                waveform, style: style, into: texture, scale: CGFloat(texture.width) / bounds.width,
                drawable: drawable
            )
        }
    }
}
