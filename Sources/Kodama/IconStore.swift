import AppKit
import Observation

/// Favicons já baixados, com cópia em disco para aparecerem na hora.
@Observable
final class IconStore {
    private(set) var images: [URL: NSImage] = [:]
    @ObservationIgnored private var tried: Set<URL> = []
    @ObservationIgnored private let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.urlCache = URLCache(memoryCapacity: 4_000_000, diskCapacity: 60_000_000,
                                          directory: .cachesDirectory.appending(path: "Kodama/icones"))
        configuration.requestCachePolicy = .returnCacheDataElseLoad
        configuration.timeoutIntervalForRequest = 10
        return URLSession(configuration: configuration)
    }()

    func load(_ url: URL?) async {
        guard let url, images[url] == nil, tried.insert(url).inserted else { return }
        guard let (data, _) = try? await session.data(from: url) else {
            tried.remove(url)  // Pode ter sido só a internet; tenta de novo depois.
            return
        }
        if let image = NSImage(data: data), image.isValid { images[url] = image }
    }
}
