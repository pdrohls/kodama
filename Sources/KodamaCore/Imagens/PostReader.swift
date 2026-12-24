import Foundation
import WebKit

/// Abre o post incorporado oficial do X, sem login, em uma página invisível, e anota o endereço das fotos.
@MainActor
enum PostReader {
    static func images(_ id: String) async -> [URL] {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 600, height: 1200), configuration: configuration)
        view.load(URLRequest(url: URL(string: "https://platform.twitter.com/embed/Tweet.html?id=\(id)")!))
        var last: [URL] = []
        var quiet = 0
        for _ in 0..<45 {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { break }
            let script = "JSON.stringify([document.body ? document.body.innerText.length : 0, [...document.images].map(i => i.src), [...document.querySelectorAll('video')].map(v => v.poster)])"
            guard let text = try? await view.evaluateJavaScript(script) as? String,
                  let answer = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [Any], answer.count == 3,
                  (answer[0] as? Int ?? 0) > 20 else { continue }
            let found = photos((answer[1] as? [String] ?? []) + (answer[2] as? [String] ?? []))
            // Espera a lista parar de crescer; sem foto nenhuma, dá mais tempo antes de desistir.
            quiet = found == last ? quiet + 1 : 0
            last = found
            if quiet >= (found.isEmpty ? 8 : 2) { break }
        }
        view.stopLoading()
        return last
    }

    /// Só as fotos do post, no tamanho original; o avatar de quem postou fica de fora.
    nonisolated static func photos(_ sources: [String]) -> [URL] {
        var result: [URL] = []
        for source in sources {
            guard var parts = URLComponents(string: source), parts.host == "pbs.twimg.com",
                  parts.path.contains(/^\/(media|amplify_video_thumb|ext_tw_video_thumb|tweet_video_thumb)\//) else { continue }
            var query = (parts.queryItems ?? []).filter { $0.name != "name" }
            query.append(URLQueryItem(name: "name", value: "orig"))
            parts.queryItems = query
            if let url = parts.url, !result.contains(url) { result.append(url) }
        }
        return result
    }
}
