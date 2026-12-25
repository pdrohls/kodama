import AppKit
import KodamaCore
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let model = AppModel()
    private var statusItem: NSStatusItem!
    private var panel: Panel!
    private var previewPanel: Panel!
    private var previewTask: Task<Void, Never>?
    private var closedAt = Date.distantPast
    private var glassSize = CGSize(width: PanelView.width, height: 60)

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = editMenu()

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = KodamaIcon.menuBar
        statusItem.button?.setAccessibilityLabel("Kodama")
        statusItem.button?.target = self
        statusItem.button?.action = #selector(toggle)
        statusItem.button?.sendAction(on: [.leftMouseDown])

        panel = Panel()
        panel.delegate = self
        panel.onEscape = { [weak self] in self?.escape() }
        let root = PanelView(model: model, onResize: { [weak self] in self?.resize(to: $0) }, onClose: { [weak self] in self?.close() })
        let host = NSHostingView(rootView: root)
        host.sizingOptions = []
        let drop = DropView()
        drop.onDrop = { [weak self] in self?.model.save($0) }
        host.autoresizingMask = [.width, .height]
        host.frame = drop.bounds
        drop.addSubview(host)
        panel.contentView = drop
        panel.onPaste = { [weak self] in
            guard let self, !model.showsSettings, let content = ImageContent(.general, acceptsLink: false) else { return false }
            model.save(content)
            return true
        }

        // Soltar uma imagem no ícone da barra de menus também salva.
        if let button = statusItem.button {
            let target = DropView(frame: button.bounds)
            target.autoresizingMask = [.width, .height]
            target.passesClicks = true
            target.onHover = { [weak button] in button?.highlight($0) }
            target.onDrop = { [weak self] in self?.model.save($0); self?.open(keepsStatus: true) }
            button.addSubview(target)
        }

        previewPanel = Panel()
        previewPanel.ignoresMouseEvents = true
        watchHover()

        #if DEBUG
        if Demo.isActive {
            // As simulações rodam invisíveis, para não aparecer um segundo Kodama na tela.
            panel.alphaValue = 0
            previewPanel.alphaValue = 0
            statusItem.button?.alphaValue = 0
            model.start()
            return
        }
        #endif
        model.onNeedsConnection = { [weak self] in self?.open() }
        model.start()
        // Abre direto na conexão com o R2: --conectar-r2 <endereço S3 ou ID da conta>
        if let index = CommandLine.arguments.firstIndex(of: "--conectar-r2") {
            model.pictures.cloudAddress = CommandLine.arguments.dropFirst(index + 1).first ?? ""
            model.pictures.showsCloudForm = true
            model.mode = .images
            model.showsSettings = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self.open() }
        } else if CommandLine.arguments.contains("--aberto") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self.open() }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        open()
        return false
    }

    @objc private func toggle() {
        // O clique no ícone já fecha o painel por perda de foco; não reabrir no mesmo clique.
        if panel.isVisible { close() } else if Date.now.timeIntervalSince(closedAt) > 0.25 { open() }
    }

    private func open(keepsStatus: Bool = false) {
        if !keepsStatus { model.panelOpened() }
        place()
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
        statusItem.button?.highlight(true)
    }

    private func close() {
        guard panel.isVisible else { return }
        closedAt = .now
        model.hovered = nil
        hidePreview()
        panel.orderOut(nil)
        statusItem.button?.highlight(false)
    }

    // MARK: Prévia

    #if DEBUG
    func demoHover(_ bookmark: Bookmark) async {
        open()
        model.hovered = bookmark
        try? await Task.sleep(for: .seconds(1))
        print("HOVER painel \(panel.isVisible) \(panel.frame) prévia \(previewPanel.isVisible) \(previewPanel.frame)")
        model.hovered = nil
        try? await Task.sleep(for: .milliseconds(300))
        print("SAIU painel \(panel.isVisible) prévia \(previewPanel.isVisible)")
    }
    #endif

    private func watchHover() {
        withObservationTracking { _ = model.hovered } onChange: { [weak self] in
            Task { @MainActor in
                self?.hoverChanged()
                self?.watchHover()
            }
        }
    }

    private func hoverChanged() {
        previewTask?.cancel()
        guard let bookmark = model.hovered, panel.isVisible else { return hidePreview() }
        let alreadyOpen = previewPanel.isVisible
        previewTask = Task {
            // Só aparece se o mouse parar no link, para não piscar ao passar por cima.
            if !alreadyOpen { try? await Task.sleep(for: .milliseconds(250)) }
            guard !Task.isCancelled, panel.isVisible else { return }
            let host = NSHostingView(rootView: PreviewView(bookmark: bookmark, previews: model.previews))
            host.sizingOptions = []
            previewPanel.contentView = host
            placePreview()
            previewPanel.orderFront(nil)
        }
    }

    private func hidePreview() {
        previewTask?.cancel()
        previewPanel.orderOut(nil)
    }

    /// Ao lado do painel, na altura do mouse; à esquerda se couber.
    private func placePreview() {
        guard let screen = panel.screen else { return }
        let margin = PanelView.margin, size = PreviewView.size, visible = screen.visibleFrame
        let glass = panel.frame.insetBy(dx: margin, dy: margin)
        let left = glass.minX - 12 - size.width
        let x = left >= visible.minX + 8 ? left : glass.maxX + 12
        let y = min(max(NSEvent.mouseLocation.y - size.height / 2, visible.minY + 8), glass.maxY - size.height)
        previewPanel.setFrame(NSRect(origin: .init(x: x, y: y), size: size).insetBy(dx: -margin, dy: -margin), display: true)
    }

    private func escape() {
        if model.input.isEmpty { close() } else { model.clear() }
    }

    func windowDidResignKey(_ notification: Notification) {
        // Ao conectar o R2, a pessoa vai e volta do navegador para copiar as chaves.
        if model.showsSettings, model.pictures.showsCloudForm { return }
        close()
    }

    private func resize(to size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        glassSize = size
        place()
    }

    /// Mantém o topo preso logo abaixo do ícone enquanto a altura muda.
    private func place() {
        let size = glassSize, margin = PanelView.margin
        guard let button = statusItem.button, let window = button.window, let screen = window.screen ?? .main else { return }
        let anchor = window.convertToScreen(button.convert(button.bounds, to: nil))
        let visible = screen.visibleFrame
        let x = min(max(anchor.midX - size.width / 2, visible.minX + 8), visible.maxX - size.width - 8)
        let glass = NSRect(x: x, y: anchor.minY - 6 - size.height, width: size.width, height: size.height)
        panel.setFrame(glass.insetBy(dx: -margin, dy: -margin), display: true)
    }

    /// Sem menu Editar, ⌘V, ⌘C e ⌘Z não funcionam em apps de barra de menus.
    private func editMenu() -> NSMenu {
        let main = NSMenu()
        let appItem = NSMenuItem(), editItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Encerrar Kodama", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        let edit = NSMenu(title: "Editar")
        edit.addItem(withTitle: "Desfazer", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Refazer", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(withTitle: "Recortar", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copiar", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Colar", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Selecionar tudo", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.items = [appItem, editItem]
        return main
    }
}

final class Panel: NSPanel {
    var onEscape: (() -> Void)?
    /// Devolve true quando havia uma imagem na área de transferência.
    var onPaste: (() -> Bool)?

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: PanelView.width, height: 60),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        // O vidro já tem a própria sombra; a da janela desenhava uma linha cinza em volta.
        hasShadow = false
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
    }

    override var canBecomeKey: Bool { true }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command, event.charactersIgnoringModifiers == "v", onPaste?() == true { return true }
        return super.performKeyEquivalent(with: event)
    }
    /// A margem transparente passa por cima da barra de menus; sem isto o macOS empurraria o painel para baixo.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    override func cancelOperation(_ sender: Any?) { onEscape?() }
}
