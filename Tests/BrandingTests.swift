import AppKit

// Inspect the compiled resources without starting Double Active or its audio engines.
@main
struct BrandingTests {
    @MainActor
    static func main() throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let app = Bundle(url: URL(filePath: CommandLine.arguments[1]))!
        let control = Bundle(url: app.bundleURL.appending(path: "Contents/PlugIns/MaskingControl.appex"))!
        let logo = app.image(forResource: "DoubleActiveLogo")!
        let icon = app.image(forResource: "DoubleActiveIcon")!
        precondition(!logo.isTemplate && logo.size == NSSize(width: 1060, height: 700))
        precondition(!icon.isTemplate && icon.size == NSSize(width: 1024, height: 1024))
        precondition(app.image(forResource: "AppIcon") != nil)

        let symbol = control.image(forResource: "DoubleActiveControl")!
        let large = symbol.withSymbolConfiguration(.init(pointSize: 36, weight: .regular))!
        precondition(symbol.isTemplate && large.size.width > symbol.size.width)
        let source = try String(contentsOfFile: "Branding/Status Icons/Status Icon Active.svg", encoding: .utf8)
        let glyph = try String(
            contentsOfFile: "Control/Assets.xcassets/DoubleActiveControl.symbolset/DoubleActiveControl.svg",
            encoding: .utf8
        )
        precondition(paths(in: source) == paths(in: glyph) && !paths(in: source).isEmpty)

        for (source, destination) in [
            ("Logos", "DoubleActiveLogo.imageset"),
            ("App Icons", "DoubleActiveIcon.imageset")
        ] {
            let originals = URL(filePath: "Branding").appending(path: source)
            for url in try FileManager.default.contentsOfDirectory(at: originals, includingPropertiesForKeys: nil)
                where url.pathExtension == "svg" {
                let installed = "App/Assets.xcassets/\(destination)/\(url.lastPathComponent)"
                precondition(FileManager.default.contentsEqual(atPath: url.path, andPath: installed))
            }
        }
        precondition(FileManager.default.contentsEqual(
            atPath: "Branding/Logos/Logo.svg", andPath: "App/AppIcon.icon/Assets/Logo.svg"
        ))

        for scale in [1, 2] {
            for state in ["Active", "Paused"] {
                let image = app.image(forResource: "Status\(state)")!
                precondition(image.isTemplate && image.size == NSSize(width: 22, height: 18))
                let suffix = scale == 1 ? "" : "@2x"
                let path = "Branding/Status Icons/Status Icon \(state)\(suffix).png"
                let original = NSImage(contentsOfFile: path)!
                precondition(alpha(image, scale) == alpha(original, scale), "Mismatched mask for \(path)")
            }
        }
        print("PASS: app and logo vectors, Control Center symbol, active and paused menu bar masks at 1× and 2×")
    }

    static func paths(in svg: String) -> [String] {
        svg.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.hasPrefix("<path ") }
    }

    @MainActor
    static func alpha(_ image: NSImage, _ scale: Int) -> [UInt8] {
        let width = 22 * scale, height = 18 * scale
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 4 * width, bitsPerPixel: 32
        )!
        bitmap.size = NSSize(width: 22, height: 18)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)!
        image.draw(in: NSRect(origin: .zero, size: bitmap.size))
        NSGraphicsContext.restoreGraphicsState()
        let data = bitmap.bitmapData!
        return (0..<(width * height)).map { data[4 * $0 + 3] }
    }
}
