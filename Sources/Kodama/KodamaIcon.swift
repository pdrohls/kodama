import AppKit

/// Um kodama em forma de marcador de página: o corte embaixo vira os pés, um olho é maior que o outro.
enum KodamaIcon {
    static let menuBar: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            NSColor.black.setFill()
            shape(in: rect.insetBy(dx: 0.5, dy: 0.5)).fill()
            return true
        }
        image.isTemplate = true
        return image
    }()

    /// Desenhado numa grade de 100 × 100 com a origem no alto, como em design/logo.svg.
    static func shape(in rect: NSRect) -> NSBezierPath {
        let path = NSBezierPath()
        func p(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: x, y: y) }
        path.move(to: p(48, 4))
        path.curve(to: p(88, 43), controlPoint1: p(73, 3), controlPoint2: p(88, 20))
        path.curve(to: p(83, 87), controlPoint1: p(88, 58), controlPoint2: p(84, 70))
        path.curve(to: p(68, 92), controlPoint1: p(82.5, 96), controlPoint2: p(75, 98))
        path.line(to: p(55, 81))
        path.curve(to: p(45, 81), controlPoint1: p(51, 77.5), controlPoint2: p(49, 77.5))
        path.line(to: p(32, 92))
        path.curve(to: p(17, 87), controlPoint1: p(25, 98), controlPoint2: p(17.5, 96))
        path.curve(to: p(12, 44), controlPoint1: p(16, 70), controlPoint2: p(12, 59))
        path.curve(to: p(48, 4), controlPoint1: p(12, 20), controlPoint2: p(25, 5))
        path.close()
        for (x, y, w, h) in [(36, 41, 11, 12), (69, 36, 7.5, 9), (55, 62, 5.5, 5)] as [(CGFloat, CGFloat, CGFloat, CGFloat)] {
            path.appendOval(in: NSRect(x: x - w, y: y - h, width: 2 * w, height: 2 * h))
        }
        path.windingRule = .evenOdd

        var transform = AffineTransform(translationByX: rect.minX, byY: rect.maxY)
        transform.scale(x: rect.width / 100, y: -rect.height / 100)
        transform.translate(x: 50, y: 50)
        transform.rotate(byDegrees: -6)
        transform.translate(x: -50, y: -50)
        path.transform(using: transform)
        return path
    }
}
