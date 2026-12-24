#if DEBUG
import AppKit
import KodamaCore
import SwiftUI

/// Só em desenvolvimento: `Kodama --fotos <pasta>` desenha cada tela com dados de exemplo, sem tocar no Notion.
enum Demo {
    static var isActive: Bool { ["--fotos", "--previas", "--canvas"].contains { CommandLine.arguments.contains($0) } }

    /// Biblioteca de imagens de mentira, para nunca tocar na de verdade.
    static let pictures: URL = {
        if let index = CommandLine.arguments.firstIndex(of: "--biblioteca"), CommandLine.arguments.count > index + 1 {
            return URL(filePath: CommandLine.arguments[index + 1])
        }
        return FileManager.default.temporaryDirectory.appending(path: "kodama-demo-\(ProcessInfo.processInfo.processIdentifier)")
    }()

    static func apply(to model: AppModel) -> Bool {
        if let index = CommandLine.arguments.firstIndex(of: "--previas"), CommandLine.arguments.count > index + 1 {
            let folder = URL(filePath: CommandLine.arguments[index + 1])
            Task {
                let links = ["https://lucide.dev", "https://mobbin.com", "https://heropatterns.com", "https://dominio-que-nao-existe-kodama.com"]
                let shots = links.enumerated().map { i, link in
                    Task {
                        let start = Date.now
                        let image = await model.previews.load(Bookmark(id: link, name: link, description: "", tags: [], link: URL(string: link)!))
                        print("PREVIA \(link) \(image?.size ?? .zero) \(Date.now.timeIntervalSince(start))s")
                        try? image?.tiffRepresentation.flatMap(NSBitmapImageRep.init)?.representation(using: .png, properties: [:])?
                            .write(to: folder.appending(path: "previa-\(i).png"))
                    }
                }
                for shot in shots { await shot.value }
                model.loadDemo(library: library, tags: [])
                await (NSApp.delegate as? AppDelegate)?.demoHover(
                    Bookmark(id: "x", name: "Lucide", description: "", tags: [], link: URL(string: "https://lucide.dev")!))
                NSApp.terminate(nil)
            }
            return true
        }
        if let index = CommandLine.arguments.firstIndex(of: "--canvas"), CommandLine.arguments.count > index + 1 {
            // Salva as imagens da pasta na biblioteca de mentira e deixa o canvas no ar.
            let folder = URL(filePath: CommandLine.arguments[index + 1])
            model.pictures.start(usesCloud: false)
            Task {
                let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).sorted { $0.path < $1.path }
                for file in files { if let data = try? Data(contentsOf: file) { _ = try? await model.pictures.library.add(data) } }
                print("CANVAS \((try? await model.pictures.canvasAddress())?.absoluteString ?? "falhou")")
                fflush(stdout)
            }
            return true
        }
        guard let index = CommandLine.arguments.firstIndex(of: "--fotos"), CommandLine.arguments.count > index + 1 else { return false }
        let folder = URL(filePath: CommandLine.arguments[index + 1])
        Task {
            let reads = library.map { bookmark in Task { await PageReader().read(bookmark.link).icon } }
            for (index, read) in reads.enumerated() { library[index].icon = await read.value }
            for bookmark in library { print("ICONE \(bookmark.name)|\(bookmark.icon?.absoluteString ?? "-")") }
            shoot(AppModel(), "1-conectar", folder)
            model.loadDemo(library: library, tags: ["Tool", "Image", "Icon", "Pattern", "Inspiration", "Resource", "Color", "Mockup"])
            shoot(model, "2-vazio", folder)
            model.input = "site de referência"
            for link in library { await model.icons.load(link.icon) }
            for _ in 0..<60 where model.results.isEmpty { try? await Task.sleep(for: .milliseconds(250)) }
            try? await Task.sleep(for: .seconds(1))
            for _ in 0..<120 where model.isThinking { try? await Task.sleep(for: .milliseconds(250)) }
            shoot(model, "3-busca", folder)
            await model.previews.load(library[0], retake: true)
            shoot(PreviewView(bookmark: library[0], previews: model.previews), "9-previa", folder)
            model.showDemoRemoved(library[1])
            shoot(model, "10-excluido", folder)
            model.input = "receita de bolo"
            try? await Task.sleep(for: .seconds(1))
            shoot(model, "4-nada", folder)
            model.input = "https://lucide.dev"
            shoot(model, "5-lendo", folder)
            for _ in 0..<120 where model.suggestion == nil { try? await Task.sleep(for: .milliseconds(250)) }
            shoot(model, "6-salvar", folder)
            model.showDemoSaved(library[0])
            shoot(model, "7-salvo", folder)
            model.clear()
            model.showsSettings = true
            shoot(model, "8-ajustes", folder)
            model.pictures.showsCloudForm = true
            shoot(model, "11-nuvem", folder)
            model.showsSettings = false
            model.mode = .images
            shoot(model, "12-imagens-vazio", folder)
            model.pictures.start(usesCloud: false)
            try? await Task.sleep(for: .seconds(2))
            if !model.pictures.pictures.isEmpty {
                for picture in model.pictures.pictures { await model.pictures.loadThumbnail(picture) }
                model.pictures.showDemo(.saved(Array(model.pictures.pictures.prefix(3))))
                shoot(model, "13-imagens", folder)
                model.pictures.showDemo(.idle)
                model.input = "azul"
                try? await Task.sleep(for: .seconds(1))
                shoot(model, "14-busca-imagem", folder)
            }
            model.input = "https://x.com/alguem/status/123456"
            shoot(model, "15-link-imagem", folder)
            NSApp.terminate(nil)
        }
        return true
    }

    private static func shoot(_ model: AppModel, _ name: String, _ folder: URL) {
        shoot(PanelView(model: model, onResize: { _ in }, onClose: {}), name, folder)
    }

    private static func shoot(_ content: some View, _ name: String, _ folder: URL) {
        for scheme in [ColorScheme.light, .dark] {
            let view = NSHostingView(rootView: content
                .background(scheme == .dark ? Color(white: 0.16) : Color(white: 0.95))
                .environment(\.colorScheme, scheme))
            view.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            let window = NSWindow(contentRect: .init(x: -3000, y: 0, width: 484, height: 544), styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = view
            window.alphaValue = 0
            window.orderFront(nil)
            RunLoop.main.run(until: .now + 0.4)
            window.makeFirstResponder(nil)
            let size = view.bounds.size
            guard let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8,
                samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
            else { continue }
            rep.size = size
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?
                .write(to: folder.appending(path: "\(name)-\(scheme == .dark ? "escuro" : "claro").png"))
            window.close()
        }
    }

    private static var library = [
        ("Mobbin", "Telas e fluxos de apps web e mobile", "Reference", "mobbin.com"),
        ("Dark Design", "Galeria de sites com tema escuro", "Inspiration", "www.dark.design"),
        ("Footer Design", "Galeria de footers de sites", "Inspiration", "www.footer.design"),
        ("Rebrand Gallery", "Inspiração de identidade visual", "Inspiration", "rebrand.gallery"),
        ("iOS Icon Gallery", "Referência de ícones de apps iOS", "Reference", "www.iosicongallery.com"),
        ("Admire the Web", "Galeria de sites bem desenhados", "Inspiration", "www.admiretheweb.com"),
        ("Phosphor Icons", "Ícones arredondados, grátis", "Icon", "phosphoricons.com"),
    ].enumerated().map { index, item in
        Bookmark(id: "\(index)", name: item.0, description: item.1, tags: [item.2],
                 link: URL(string: "https://\(item.3)")!, notionURL: URL(string: "https://notion.so"))
    }
}
#endif
