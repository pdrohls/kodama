import KodamaCore
import SwiftUI

extension Color {
    static let kodamaBlue = Color(red: 0, green: 113 / 255, blue: 227 / 255)
}

/// Só três tamanhos de texto em todo o app, com o espaço entre letras definido no Figma.
enum TypeStyle {
    case field, row, small

    var size: CGFloat {
        switch self {
        case .field: 17
        case .row: 14
        case .small: 12
        }
    }

    var tracking: CGFloat {
        switch self {
        case .field: -0.1
        case .row: -0.4
        case .small: -0.2
        }
    }
}

extension View {
    func type(_ style: TypeStyle, _ weight: Font.Weight = .regular) -> some View {
        font(.system(size: style.size, weight: weight)).tracking(style.tracking)
    }
}

struct PanelView: View {
    static let width: CGFloat = 420
    /// Espaço transparente em volta, para a sombra do vidro não ser cortada pela janela.
    static let margin: CGFloat = 32
    @Bindable var model: AppModel
    var onResize: (CGSize) -> Void
    var onClose: () -> Void

    var body: some View {
        content
            .frame(width: Self.width)
            .fixedSize(horizontal: false, vertical: true)
            .modifier(GlassPanel())
            .onGeometryChange(for: CGSize.self) { $0.size } action: { onResize($0) }
            .padding(Self.margin)
            .frame(maxHeight: .infinity, alignment: .top)
            .tint(.kodamaBlue)
    }

    @ViewBuilder private var content: some View {
        if !model.isConnected, model.mode == .links {
            ConnectView(model: model)
        } else if model.showsSettings {
            SettingsView(model: model)
        } else {
            VStack(spacing: 0) {
                InputBar(model: model)
                if model.mode == .images {
                    PicturesView(model: model, onClose: onClose)
                } else if case .failed(let message) = model.connection {
                    Divider().padding(.horizontal, 20)
                    Notice(message).padding(20)
                }
                if model.mode == .images {
                    EmptyView()
                } else if case .saved(let bookmark) = model.saving {
                    Divider().padding(.horizontal, 20)
                    SavedView(bookmark: bookmark, onClose: onClose)
                } else if model.link != nil {
                    Divider().padding(.horizontal, 20)
                    SaveForm(model: model)
                } else if model.hasSearched {
                    Divider().padding(.horizontal, 20)
                    ResultsView(model: model, onClose: onClose)
                }
                RemovalNotice(model: model)
            }
        }
    }
}

private struct InputBar: View {
    @Bindable var model: AppModel
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 12) {
            ModeSwitch(model: model)
            TextField(model.mode == .links ? "Cole um link ou busque" : "Cole ou busque uma imagem", text: $model.input)
                .textFieldStyle(.plain)
                .type(.field)
                .focused($focused)
                .onSubmit { model.submit() }
            if model.isThinking {
                ProgressView().controlSize(.small)
            } else if !model.input.isEmpty {
                IconButton("xmark.circle.fill", label: "Limpar") { model.clear(); focused = true }
            } else {
                IconButton("gearshape", label: "Ajustes") { model.showsSettings = true }
            }
        }
        .padding(.horizontal, 20)
        .frame(height: 60)
        .onAppear { focused = true }
        .onChange(of: model.focusRequest) { focused = true }
    }
}

private struct SaveForm: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let duplicate = model.duplicate {
                HStack(spacing: 8) {
                    Notice("Você já salvou este link como “\(duplicate.name)”.", symbol: "bookmark.fill")
                    Spacer(minLength: 0)
                    if let url = duplicate.notionURL { Link("Ver", destination: url).type(.small) }
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                TextField("Título", text: $model.title, prompt: Text(model.suggestion?.name ?? "Título automático"))
                    .type(.row, .semibold)
                    .onSubmit { model.save() }
                TextField("Descrição", text: $model.note,
                          prompt: Text(prompt), axis: .vertical)
                    .type(.row)
                    .lineLimit(1...4)
                    .onSubmit { model.save() }
            }
            .textFieldStyle(.plain)
            .disabled(model.saving == .saving)

            HStack(spacing: 8) {
                if let suggestion = model.suggestion {
                    ForEach(suggestion.tags, id: \.self) { tag in
                        let removed = model.removedTags.contains(tag)
                        Button { model.toggle(tag: tag) } label: {
                            Text(tag)
                                .type(.small)
                                .strikethrough(removed)
                                .padding(.horizontal, 10).frame(height: 24)
                                .background(.primary.opacity(0.08), in: .capsule)
                                .opacity(removed ? 0.42 : 1)
                        }
                        .buttonStyle(.plain)
                        .help(removed ? "Colocar de volta" : "Tirar esta tag")
                    }
                } else {
                    ProgressView().controlSize(.small)
                    Text("Lendo a página").type(.small).foregroundStyle(.secondary)
                }
                Spacer()
                PillButton(title: model.saving == .saving ? "Salvando…" : "Salvar") { model.save() }
                    .disabled(model.saving == .saving)
            }
            if case .failed(let message) = model.saving { Notice(message) }
        }
        .padding(20)
    }

    private var prompt: String {
        guard let suggestion = model.suggestion else { return "Anote algo para lembrar, se quiser" }
        return suggestion.description.isEmpty ? "Anote algo para lembrar" : suggestion.description
    }
}

private struct SavedView: View {
    let bookmark: Bookmark
    var onClose: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "checkmark.circle.fill").type(.field).foregroundStyle(Color.kodamaBlue).frame(width: 20)
            VStack(alignment: .leading, spacing: 4) {
                Text("Salvo: \(bookmark.name)").type(.row, .semibold)
                if !bookmark.description.isEmpty {
                    Text(bookmark.description).type(.small).lineLimit(4).fixedSize(horizontal: false, vertical: true)
                }
                if !bookmark.tags.isEmpty {
                    Text(bookmark.tags.joined(separator: ", ")).type(.small).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            if let url = bookmark.notionURL {
                Button("Abrir no Notion") { NSWorkspace.shared.open(url); onClose() }
                    .buttonStyle(.plain).type(.small).foregroundStyle(Color.kodamaBlue)
            }
        }
        .padding(20)
    }
}

private struct RemovalNotice: View {
    var model: AppModel

    var body: some View {
        switch model.removal {
        case .idle: EmptyView()
        case .removed(let bookmark):
            Divider().padding(.horizontal, 20)
            HStack(spacing: 12) {
                Notice("“\(bookmark.name)” foi para a lixeira do Notion.", symbol: "trash")
                Spacer(minLength: 0)
                Button("Desfazer") { model.undoRemoval() }
                    .buttonStyle(.plain).type(.small).foregroundStyle(Color.kodamaBlue)
            }
            .padding(.horizontal, 20).padding(.vertical, 16)
        case .failed(let message):
            Divider().padding(.horizontal, 20)
            Notice(message).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.vertical, 16)
        }
    }
}

private struct ResultsView: View {
    var model: AppModel
    var onClose: () -> Void

    var body: some View {
        if model.results.isEmpty {
            Text(model.isThinking ? "Procurando" : "Nada parecido nos seus bookmarks. Tente outras palavras.")
                .type(.row).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
        } else {
            VStack(spacing: 0) {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(model.results) { bookmark in
                            ResultRow(bookmark: bookmark, model: model) { model.open(bookmark); onClose() }
                        }
                    }
                    .padding(8)
                }
                .frame(height: min(CGFloat(model.results.count) * 52 + 16, 328))
                Divider().padding(.horizontal, 20)
                HStack {
                    Text(model.results.count == 1 ? "1 link" : "\(model.results.count) links")
                        .type(.row).foregroundStyle(.secondary)
                    Spacer()
                    if model.results.count > 1 {
                        PillButton(title: model.results.count > AppModel.openLimit
                                   ? "Abrir os \(AppModel.openLimit) primeiros" : "Abrir todos") { model.openAll(); onClose() }
                            .keyboardShortcut(.return, modifiers: .command)
                    }
                }
                .frame(minHeight: 32)
                .padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 20)
            }
        }
    }
}

private struct ResultRow: View {
    let bookmark: Bookmark
    var model: AppModel
    var action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                SiteIcon(bookmark: bookmark, icons: model.icons)
                VStack(alignment: .leading, spacing: 2) {
                    Text(bookmark.name).type(.row, .semibold).lineLimit(1)
                    Text(bookmark.description.isEmpty ? (bookmark.link.host() ?? "") : bookmark.description)
                        .type(.small).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right").type(.small).foregroundStyle(.secondary).opacity(hovering ? 1 : 0)
            }
            .padding(.horizontal, 12).frame(height: 52)
            .background(.primary.opacity(hovering ? 0.08 : 0), in: .rect(cornerRadius: 20))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Tirar print de novo") { model.retakePreview(bookmark) }
            if let url = bookmark.notionURL { Button("Abrir no Notion") { NSWorkspace.shared.open(url) } }
            Divider()
            Button("Excluir", systemImage: "trash", role: .destructive) { model.remove(bookmark) }
        }
        .onHover { inside in
            hovering = inside
            if inside { model.hovered = bookmark } else if model.hovered?.id == bookmark.id { model.hovered = nil }
        }
    }
}

// MARK: Peças

/// Favicon do site; a inicial aparece enquanto carrega ou se não houver um.
struct SiteIcon: View {
    let bookmark: Bookmark
    var icons: IconStore

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8).fill(.primary.opacity(0.08))
            if let url = bookmark.icon, let image = icons.images[url] {
                Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
                    .frame(width: 20, height: 20).clipShape(.rect(cornerRadius: 4))
            } else {
                Text(bookmark.name.prefix(1).uppercased()).type(.row, .semibold).foregroundStyle(.secondary)
            }
        }
        .frame(width: 32, height: 32)
        .task(id: bookmark.icon) { await icons.load(bookmark.icon) }
        .accessibilityHidden(true)
    }
}

struct PillButton: View {
    let title: String
    var action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Text(title).type(.row).foregroundStyle(.white)
                .padding(.horizontal, 16).frame(height: 32)
                .background(Color.kodamaBlue, in: .capsule)
                .opacity(isEnabled ? 1 : 0.42)
        }
        .buttonStyle(.plain)
    }
}

struct IconButton: View {
    let symbol: String
    let label: String
    var action: () -> Void

    init(_ symbol: String, label: String, action: @escaping () -> Void) {
        self.symbol = symbol
        self.label = label
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).type(.row).foregroundStyle(.secondary).frame(width: 28, height: 28).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .help(label)
    }
}

struct Notice: View {
    let message: String
    let symbol: String
    init(_ message: String, symbol: String = "exclamationmark.circle") {
        self.message = message
        self.symbol = symbol
    }
    var body: some View {
        Label(message, systemImage: symbol).type(.small).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

struct GlassPanel: ViewModifier {
    func body(content: Content) -> some View {
        #if DEBUG
        if CommandLine.arguments.contains("--sem-vidro") { content } else { glass(content) }
        #else
        glass(content)
        #endif
    }
    private func glass(_ content: Content) -> some View { content.glassEffect(.regular, in: .rect(cornerRadius: 28)) }
}
