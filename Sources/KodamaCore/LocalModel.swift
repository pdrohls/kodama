import Foundation
import FoundationModels

/// Um modelo que roda neste Mac: um modelo aberto pelo Ollama ou, na falta dele, o da Apple.
public enum LocalModel: Sendable, Equatable {
    case ollama(String)
    case apple

    /// Cada campo da resposta, para o modelo devolver dados e não texto solto.
    struct Field: Sendable {
        enum Kind: Sendable { case text, choices([String], min: Int, max: Int) }
        var name: String
        var description: String
        var kind: Kind
    }

    enum Failure: Error { case badAnswer }

    private static let server = URL(string: "http://127.0.0.1:11434/api")!
    /// O que o README recomenda; qualquer outro modelo de texto instalado também serve.
    static let preferred = ["gemma4", "gemma3", "qwen3"]

    public static func find() async -> LocalModel? {
        if let name = await installedOllamaModel() { return .ollama(name) }
        return SystemLanguageModel.default.isAvailable ? .apple : nil
    }

    private static func installedOllamaModel() async -> String? {
        struct Answer: Decodable { struct Model: Decodable { var name: String }; var models: [Model] }
        let request = URLRequest(url: server.appending(path: "tags"), timeoutInterval: 2)
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let answer = try? JSONDecoder().decode(Answer.self, from: data) else { return nil }
        return choose(from: answer.models.map(\.name))
    }

    static func choose(from names: [String]) -> String? {
        // Modelos de "embedding" não escrevem, e os "cloud" rodam fora do Mac.
        let usable = names.filter { !$0.contains("embed") && !$0.contains("cloud") }
        return preferred.lazy.compactMap { family in usable.first { $0.hasPrefix(family) } }.first ?? usable.first
    }

    func answer(_ prompt: String, image: Data? = nil, instructions: String, fields: [Field], temperature: Double) async throws -> [String: [String]] {
        switch self {
        case .ollama(let name): try await askOllama(name, prompt, image, instructions, fields, temperature)
        case .apple:
            // O modelo da Apple não lê imagens por aqui.
            if image != nil { throw Failure.badAnswer } else { try await askApple(prompt, instructions, fields, temperature) }
        }
    }

    private func askOllama(_ model: String, _ prompt: String, _ image: Data?, _ instructions: String, _ fields: [Field], _ temperature: Double) async throws -> [String: [String]] {
        var request = URLRequest(url: Self.server.appending(path: "chat"), timeoutInterval: 90)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var question: [String: Any] = ["role": "user", "content": prompt]
        if let image { question["images"] = [image.base64EncodedString()] }
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": model, "stream": false, "think": false, "keep_alive": "5m",
            "options": ["temperature": temperature, "num_ctx": 8192, "num_predict": 700],
            "format": Self.jsonSchema(fields),
            "messages": [["role": "system", "content": instructions], question],
        ])
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let content = (json["message"] as? [String: Any])?["content"] as? String else { throw Failure.badAnswer }
        return try Self.parse(content, fields)
    }

    static func jsonSchema(_ fields: [Field]) -> [String: Any] {
        var properties: [String: Any] = [:]
        for field in fields {
            properties[field.name] = switch field.kind {
            case .text: ["type": "string", "description": field.description] as [String: Any]
            case .choices(let options, let min, let max):
                ["type": "array", "description": field.description, "minItems": min, "maxItems": max,
                 "items": ["type": "string", "enum": options]] as [String: Any]
            }
        }
        return ["type": "object", "properties": properties, "required": fields.map(\.name)]
    }

    static func parse(_ content: String, _ fields: [Field]) throws -> [String: [String]] {
        guard let json = try JSONSerialization.jsonObject(with: Data(content.utf8)) as? [String: Any] else { throw Failure.badAnswer }
        var result: [String: [String]] = [:]
        for field in fields {
            switch field.kind {
            case .text:
                guard let text = json[field.name] as? String else { throw Failure.badAnswer }
                result[field.name] = [Text.clean(text)]
            case .choices(let options, _, let max):
                var chosen: [String] = []
                for item in json[field.name] as? [String] ?? [] where options.contains(item) && !chosen.contains(item) { chosen.append(item) }
                result[field.name] = Array(chosen.prefix(max))
            }
        }
        return result
    }

    private func askApple(_ prompt: String, _ instructions: String, _ fields: [Field], _ temperature: Double) async throws -> [String: [String]] {
        let properties = fields.map { field in
            let schema: DynamicGenerationSchema = switch field.kind {
            case .text: .init(type: String.self)
            case .choices(let options, let min, let max):
                .init(arrayOf: .init(name: field.name + "Opcao", anyOf: options), minimumElements: min, maximumElements: max)
            }
            return DynamicGenerationSchema.Property(name: field.name, description: field.description, schema: schema)
        }
        let schema = try GenerationSchema(root: .init(name: "Resposta", properties: properties), dependencies: [])
        let content = try await LanguageModelSession(instructions: instructions)
            .respond(to: prompt, schema: schema, options: GenerationOptions(temperature: temperature)).content
        return try Self.parse(content.jsonString, fields)
    }
}
