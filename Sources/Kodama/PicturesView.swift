import AppKit
import KodamaCore
import SwiftUI

/// Alterna entre links e imagens, para um nunca aparecer no meio do outro.
struct ModeSwitch: View {
    @Bindable var model: AppModel

    var body: some View {
        HStack(spacing: 0) {
            button(.links, "link", "Links", "1")
            button(.images, "photo", "Imagens", "2")
        }
        .padding(2)
        .background(.primary.opacity(0.08), in: .capsule)
    }

    private func button(_ mode: AppModel.Mode, _ symbol: String, _ label: String, _ key: KeyEquivalent) -> some View {
        let selected = model.mode == mode
        return Button { model.mode = mode } label: {
            Image(systemName: symbol).type(.small, .semibold)
                .foregroundStyle(selected ? .primary : .secondary)
                .frame(width: 32, height: 24)
                .background(.primary.opacity(selected ? 0.12 : 0), in: .capsule)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .keyboardShortcut(key, modifiers: .command)
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help("\(label) (⌘\(String(key.character)))")
    }
}

struct PicturesView: View {
    var model: AppModel
    var onClose: () -> Void
    private var pictures: PictureModel { model.pictures }
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 4)
    /// O painel mostra as primeiras; para ver tudo, existe o canvas.
    private static let limit = 60

    var body: some View {
        let shown = pictures.shown
        VStack(spacing: 0) {
            Divider().padding(.horizontal, 20)
            if let link = model.pictureLink {
                HStack {
                    Text("Salvar as imagens deste link").type(.row).foregroundStyle(.secondary)
                    Spacer()
                    PillButton(title: "Salvar") { model.submit() }
                }
                .padding(20)
                .id(link)
            } else if shown.isEmpty {
                Text(pictures.results == nil ? "Arraste imagens para o ícone do Kodama, cole aqui com ⌘V ou cole o link de uma imagem ou de um post."
                     : "Nenhuma imagem parecida. Tente uma cor, um objeto ou um tema.")
                    .type(.row).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(20)
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 8) {
                        ForEach(shown.prefix(Self.limit)) { picture in
                            PictureCell(picture: picture, model: pictures) { pictures.openCanvas(showing: picture); onClose() }
                        }
                    }
                    .padding(.horizontal, 20).padding(.vertical, 16)
                }
                .frame(height: min(CGFloat((min(shown.count, Self.limit) + 3) / 4) * 97 + 24, 324))
            }
            status
            if !pictures.pictures.isEmpty, model.pictureLink == nil {
                Divider().padding(.horizontal, 20)
                HStack {
                    Text(count(shown.count)).type(.row).foregroundStyle(.secondary)
                    Spacer()
                    PillButton(title: "Abrir canvas") { pictures.openCanvas(); onClose() }
                        .keyboardShortcut(.return, modifiers: .command)
                }
                .frame(minHeight: 32)
                .padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 20)
            }
        }
    }

    private func count(_ number: Int) -> String {
        let text = number == 1 ? "1 imagem" : "\(number) imagens"
        return pictures.pending > 0 ? "\(text), IA lendo \(pictures.pending)" : text
    }

    @ViewBuilder private var status: some View {
        switch pictures.status {
        case .idle: EmptyView()
        case .working(let text): line { ProgressView().controlSize(.small); Text(text).type(.small).foregroundStyle(.secondary) }
        case .saved(let new):
            line {
                Notice(new.count == 1 ? "Imagem salva." : "\(new.count) imagens salvas\(new.allSatisfy { $0.group != nil } ? " como um conjunto" : "").",
                       symbol: "checkmark.circle.fill")
                Spacer(minLength: 0)
                if new.count > 1 {
                    let together = new.allSatisfy { $0.group != nil }
                    action(together ? "Separar" : "Agrupar") { pictures.group(new, together: !together) }
                }
            }
        case .grouped(let group):
            line {
                Notice("Elas agora são um conjunto.", symbol: "checkmark.circle.fill")
                Spacer(minLength: 0)
                action("Desfazer") { pictures.group(group, together: false) }
            }
        case .removed(let picture):
            line {
                Notice("A imagem foi para a lixeira por 30 dias.", symbol: "trash")
                Spacer(minLength: 0)
                action("Desfazer") { pictures.setDeleted(false, picture) }
            }
        case .failed(let message): line { Notice(message) }
        }
    }

    private func line(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(spacing: 0) {
            Divider().padding(.horizontal, 20)
            HStack(spacing: 12) { content() }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20).padding(.vertical, 16)
        }
    }

    private func action(_ title: String, _ perform: @escaping () -> Void) -> some View {
        Button(title, action: perform).buttonStyle(.plain).type(.small).foregroundStyle(Color.kodamaBlue)
    }
}

private struct PictureCell: View {
    let picture: Picture
    var model: PictureModel
    var action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Color.primary.opacity(0.08)
                .aspectRatio(1, contentMode: .fit)
                .overlay { if let image = model.thumbnails[picture.id] { Image(nsImage: image).resizable().interpolation(.high).scaledToFill() } }
                .overlay { Color.black.opacity(hovering ? 0.12 : 0) }
                .overlay(alignment: .topTrailing) {
                    if picture.favorite { Image(systemName: "heart.fill").type(.small).foregroundStyle(.white).shadow(radius: 3).padding(8) }
                }
                .clipShape(.rect(cornerRadius: 12))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(picture.title.isEmpty ? "Abrir no canvas" : picture.title)
        .accessibilityLabel(picture.title.isEmpty ? "Imagem sem título" : picture.title)
        .onDrag { NSItemProvider(contentsOf: model.library.imageURL(picture)) ?? NSItemProvider() }
        .contextMenu {
            Button("Copiar imagem") { model.copy(picture) }
            Button(picture.favorite ? "Tirar das favoritas" : "Favoritar") { model.toggleFavorite(picture) }
            Divider()
            Button("Excluir", systemImage: "trash", role: .destructive) { model.setDeleted(true, picture) }
        }
        .task(id: picture.id) { await model.loadThumbnail(picture) }
    }
}

/// Ajustes da cópia das imagens no Cloudflare R2.
struct CloudSettings: View {
    @Bindable var model: PictureModel
    @State private var bucket = "kodama-imagens"
    @State private var key = ""
    @State private var secret = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SettingsRow("Cópia das imagens", detail) {
                if model.cloud == .syncing || model.cloud == .checking {
                    ProgressView().controlSize(.small)
                } else if model.hasCloud {
                    link("Desconectar") { model.disconnectCloud() }
                } else {
                    link(model.showsCloudForm ? "Cancelar" : "Conectar R2") { model.showsCloudForm.toggle() }
                }
            }
            if model.showsCloudForm, !model.hasCloud {
                VStack(spacing: 8) {
                    field(paste: $model.cloudAddress) { TextField("Endereço", text: $model.cloudAddress, prompt: Text("Endereço S3 ou ID da conta")) }
                    field { TextField("Bucket", text: $bucket, prompt: Text("Nome do bucket")) }
                    field(paste: $key) { SecureField("Access Key ID", text: $key, prompt: Text("Access Key ID")) }
                    field(paste: $secret) { SecureField("Secret Access Key", text: $secret, prompt: Text("Secret Access Key")) }
                }
                HStack {
                    SwiftUI.Link("Criar chaves na Cloudflare", destination: URL(string: "https://dash.cloudflare.com/?to=/:account/r2/api-tokens")!).type(.row)
                    Spacer()
                    PillButton(title: "Conectar") { model.connectCloud(account: model.cloudAddress, bucket: bucket, key: key, secret: secret) }
                        .disabled(model.cloudAddress.isEmpty || bucket.isEmpty || key.isEmpty || secret.isEmpty || model.cloud == .checking)
                }
            }
        }
        .onChange(of: model.hasCloud) { key = ""; secret = "" }
    }

    private var detail: String {
        switch model.cloud {
        case .off: "As imagens estão só neste Mac. Conecte o R2 para levar para outro."
        case .checking: "Conferindo as chaves"
        case .syncing: "Sincronizando com o R2"
        case .ready(let report, _): "Em dia com o R2. \(Int64(report.used).formatted(.byteCount(style: .file))) usados neste bucket."
        case .failed(let message): message
        }
    }

    private func field(paste: Binding<String>? = nil, @ViewBuilder _ content: () -> some View) -> some View {
        HStack(spacing: 8) {
            content().textFieldStyle(.plain).type(.row)
            if let paste, paste.wrappedValue.isEmpty {
                link("Colar") { paste.wrappedValue = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
            }
        }
            .padding(.horizontal, 12).frame(height: 36)
            .background(.primary.opacity(0.08), in: .rect(cornerRadius: 11))
    }

    private func link(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(title, action: action).buttonStyle(.plain).type(.row).foregroundStyle(Color.kodamaBlue)
    }
}
