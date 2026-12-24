// Desenha o ícone do app. Uso: icone <pasta .iconset> (compilado junto com KodamaIcon.swift)
import AppKit

@main enum Main {
    static func main() throws {
        let folder = URL(filePath: CommandLine.arguments[1])
        for size in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let pixels = size * scale, side = CGFloat(pixels)
                let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                           bytesPerRow: 0, bitsPerPixel: 0)!
                NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
                let tile = NSRect(x: side * 0.1, y: side * 0.1, width: side * 0.8, height: side * 0.8)
                NSColor(red: 0.063, green: 0.243, blue: 0.169, alpha: 1).setFill()
                NSBezierPath(roundedRect: tile, xRadius: side * 0.18, yRadius: side * 0.18).fill()
                NSColor(red: 0.965, green: 0.984, blue: 0.969, alpha: 1).setFill()
                KodamaIcon.shape(in: tile.insetBy(dx: side * 0.13, dy: side * 0.13)).fill()
                let name = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
                try rep.representation(using: .png, properties: [:])!.write(to: folder.appending(path: name))
            }
        }
    }
}
