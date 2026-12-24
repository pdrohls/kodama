import Accelerate
import Foundation
import NaturalLanguage

/// Transforma texto em vetor de significado, usando o modelo multilíngue que já vem no macOS.
public actor Embedder {
    private let model = NLContextualEmbedding(language: .portuguese)
    private var loaded = false
    private var cache: [String: [Float]] = [:]

    public init() {}

    func vector(_ text: String) -> [Float]? {
        if let hit = cache[text] { return hit }
        guard let model, model.hasAvailableAssets else {
            if let model { model.requestAssets { _, _ in } }
            return nil
        }
        if !loaded {
            guard (try? model.load()) != nil else { return nil }
            loaded = true
        }
        guard let result = try? model.embeddingResult(for: text, language: nil) else { return nil }
        var sum = [Double](repeating: 0, count: model.dimension)
        var count = 0.0
        result.enumerateTokenVectors(in: text.startIndex..<text.endIndex) { vector, _ in
            sum = vDSP.add(sum, vector)
            count += 1
            return true
        }
        guard count > 0 else { return nil }
        let mean = vDSP.doubleToFloat(vDSP.divide(sum, count))
        cache[text] = mean
        return mean
    }

    /// Semelhança entre um texto e cada item, descontada a média do conjunto (que é comum a tudo e só atrapalha).
    func similarities(_ text: String, to items: [String]) -> [Double] {
        guard let query = vector(text) else { return items.map { _ in 0 } }
        let vectors = items.map { vector($0) }
        let valid = vectors.compactMap(\.self)
        guard !valid.isEmpty else { return items.map { _ in 0 } }
        var mean = [Float](repeating: 0, count: query.count)
        for vector in valid { mean = vDSP.add(mean, vector) }
        mean = vDSP.divide(mean, Float(valid.count))
        let centered = vDSP.subtract(query, mean)
        return vectors.map { vector in
            guard let vector else { return 0 }
            let other = vDSP.subtract(vector, mean)
            let norm = (vDSP.sumOfSquares(centered) * vDSP.sumOfSquares(other)).squareRoot()
            return norm > 0 ? Double(vDSP.dot(centered, other) / norm) : 0
        }
    }
}
