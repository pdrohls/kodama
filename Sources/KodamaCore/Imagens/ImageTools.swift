import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

/// Tudo o que se lê ou se faz direto nos pixels, sem modelo de linguagem.
enum ImageTools {
    struct Prepared: Sendable { var data: Data; var ext: String; var width: Int; var height: Int }

    /// Formatos que qualquer navegador abre; o resto é convertido.
    private static let web: [String: String] = ["public.jpeg": "jpg", "public.png": "png", "com.compuserve.gif": "gif", "org.webmproject.webp": "webp"]
    static let heavy = 2_500_000

    /// Guarda o original. Só converte o que o navegador não abre e reduz o que é pesado demais.
    static func prepare(_ data: Data) -> Prepared? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0,
              let type = CGImageSourceGetType(source) as String?,
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = info[kCGImagePropertyPixelWidth] as? Int, let h = info[kCGImagePropertyPixelHeight] as? Int, w > 0, h > 0
        else { return nil }
        let turned = (info[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
        let animated = CGImageSourceGetCount(source) > 1 && (type.contains("gif") || type.contains("webp") || type.contains("png"))
        let alpha = info[kCGImagePropertyHasAlpha] as? Bool ?? false
        let original = web[type].map { Prepared(data: data, ext: $0, width: turned ? h : w, height: turned ? w : h) }
        if let original, animated || data.count <= heavy { return original }

        let side = max(w, h)
        guard let image = scaled(source, to: min(side, 4000)) else { return original }
        let transparent = alpha && hasTransparency(image)
        guard let output = encode(image, transparent ? .png : .jpeg, quality: 0.88) else { return original }
        if let original, output.count >= data.count { return original }
        return Prepared(data: output, ext: transparent ? "png" : "jpg", width: image.width, height: image.height)
    }

    static func thumbnail(_ data: Data, side: Int) -> (data: Data, ext: String)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), let image = scaled(source, to: side) else { return nil }
        let transparent = hasTransparency(image)
        return encode(image, transparent ? .png : .jpeg, quality: 0.82).map { ($0, transparent ? "png" : "jpg") }
    }

    /// Versão pequena para o modelo olhar.
    static func forModel(_ data: Data) -> Data? {
        CGImageSourceCreateWithData(data as CFData, nil).flatMap { scaled($0, to: 768) }.flatMap { encode($0, .jpeg, quality: 0.85) }
    }

    private static func scaled(_ source: CGImageSource, to side: Int) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: side,
        ] as CFDictionary)
    }

    private static func encode(_ image: CGImage, _ type: UTType, quality: Double) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    private static func pixels(_ image: CGImage, side: Int) -> [UInt8]? {
        var bytes = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        return drawn ? bytes : nil
    }

    private static func hasTransparency(_ image: CGImage) -> Bool {
        guard ![.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo), let bytes = pixels(image, side: 48) else { return false }
        return stride(from: 3, to: bytes.count, by: 4).contains { bytes[$0] < 250 }
    }

    // MARK: Cores

    static let colorNames = ["Vermelho", "Laranja", "Amarelo", "Verde", "Azul", "Roxo", "Rosa", "Marrom", "Bege", "Preto", "Cinza", "Branco"]

    static func colorName(_ r: Double, _ g: Double, _ b: Double) -> String {
        let high = max(r, g, b), low = min(r, g, b), delta = high - low
        let saturation = high == 0 ? 0 : delta / high
        if high < 0.16 { return "Preto" }
        if saturation < 0.1 || (saturation < 0.18 && high < 0.3) { return high > 0.9 ? "Branco" : high < 0.22 ? "Preto" : "Cinza" }
        var hue = high == r ? (g - b) / delta : high == g ? 2 + (b - r) / delta : 4 + (r - g) / delta
        hue = (hue * 60 + 360).truncatingRemainder(dividingBy: 360)
        if (18..<65).contains(hue), saturation < 0.36, high > 0.62 { return "Bege" }
        if (8..<48).contains(hue), high < 0.62 { return "Marrom" }
        if (hue < 14 || hue >= 345), saturation < 0.5, high > 0.7 { return "Rosa" }
        switch hue {
        case ..<12, 345...: return "Vermelho"
        case ..<42: return "Laranja"
        case ..<68: return "Amarelo"
        case ..<168: return "Verde"
        case ..<243: return "Azul"
        case ..<308: return "Roxo"
        default: return "Rosa"
        }
    }

    /// Cores que ocupam boa parte da imagem. As vivas pesam mais: um logo azul em fundo branco é azul.
    static func colors(of data: Data) -> [String] {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), let image = scaled(source, to: 96),
              let bytes = pixels(image, side: 64) else { return [] }
        var count: [String: Double] = [:]
        var total = 0.0
        for i in stride(from: 0, to: bytes.count, by: 4) where bytes[i + 3] > 127 {
            let alpha = Double(bytes[i + 3])
            count[colorName(Double(bytes[i]) / alpha, Double(bytes[i + 1]) / alpha, Double(bytes[i + 2]) / alpha), default: 0] += 1
            total += 1
        }
        guard total > 0 else { return [] }
        let neutral: Set = ["Preto", "Cinza", "Branco", "Bege"]
        return count.map { (name: $0.key, share: $0.value / total, weight: $0.value / total * (neutral.contains($0.key) ? 1 : 2.4)) }
            .filter { $0.share >= (neutral.contains($0.name) ? 0.15 : 0.08) }
            .sorted { ($0.weight, $1.name) > ($1.weight, $0.name) }
            .prefix(3).map(\.name)
    }

    // MARK: Semelhança

    /// Vetor que resume a aparência, feito pelo Vision do próprio macOS.
    static func featurePrint(_ data: Data) -> [Float]? {
        let request = VNGenerateImageFeaturePrintRequest()
        guard (try? VNImageRequestHandler(data: data).perform([request])) != nil,
              let print = request.results?.first, print.elementType == .float else { return nil }
        var vector = [Float](repeating: 0, count: print.elementCount)
        guard print.data.count == vector.count * MemoryLayout<Float>.size else { return nil }
        _ = vector.withUnsafeMutableBytes { print.data.copyBytes(to: $0) }
        let norm = vector.reduce(0) { $0 + $1 * $1 }.squareRoot()
        return norm > 0 ? vector.map { $0 / norm } : nil
    }

    static func sha256(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
    static func md5(_ data: Data) -> String { Insecure.MD5.hash(data: data).map { String(format: "%02x", $0) }.joined() }
}
