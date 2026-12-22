import CoreGraphics
import Foundation
import Metal

extension WaveformRenderer {
    enum CaptureError: Error { case allocation, render, image }

    // Call only from the preview and pixel tests. The live player presents
    // its drawable directly and never waits on a GPU readback.
    func capture(_ frame: WaveformFrame, style: WaveformStyle = .init(), scale: Int = 2) throws -> CGImage {
        let width = 484 * scale, height = 210 * scale
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false
        )
        descriptor.usage = .renderTarget
        descriptor.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: descriptor) else { throw CaptureError.allocation }
        let command = try render(frame, style: style, into: texture, scale: CGFloat(scale))
        command.waitUntilCompleted()
        guard command.status == .completed else { throw command.error ?? CaptureError.render }

        let stride = width * 4
        var data = Data(count: stride * height)
        data.withUnsafeMutableBytes { buffer in
            texture.getBytes(
                buffer.baseAddress!, bytesPerRow: stride,
                from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0
            )
        }
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let provider = CGDataProvider(data: data as CFData),
              let image = CGImage(
                width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                bytesPerRow: stride, space: colorSpace,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue)
                    .union(.byteOrder32Little),
                provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
              )
        else { throw CaptureError.image }
        return image
    }
}
