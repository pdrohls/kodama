import KodamaCore
import SwiftUI

/// Primeira abertura: ligar o Kodama ao Notion.
struct ConnectView: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Conecte seu Notion").type(.field, .semibold)
                Text("Você só faz isso uma vez.").type(.row).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 12) {
                step(1, "Crie uma conexão interna chamada Kodama.")
                step(2, "Na aba de acesso dela, libere a página da sua base de links.")
                step(3, "Copie a chave secreta e cole aqui.")
            }
            SecureField("Chave", text: $model.tokenDraft, prompt: Text("ntn_…"))
                .textFieldStyle(.plain).type(.row)
                .padding(.horizontal, 12).frame(height: 36)
                .background(.primary.opacity(0.08), in: .rect(cornerRadius: 11))
                .onSubmit { model.connect() }
            if case .failed(let message) = model.connection { Notice(message) }
            Button("Usar só para imagens por enquanto") { model.mode = .images }
                .buttonStyle(.plain).type(.small).foregroundStyle(.secondary)
            HStack {
                Link("Abrir conexões do Notion", destination: URL(string: "https://www.notion.so/profile/integrations")!)
                    .type(.row)
                Spacer()
                PillButton(title: model.connection == .connecting ? "Conectando…" : "Conectar") { model.connect() }
                    .disabled(model.tokenDraft.isEmpty || model.connection == .connecting)
            }
        }
        .padding(24)
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(number)").type(.row, .semibold).foregroundStyle(.secondary).frame(width: 12)
            Text(text).type(.row).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct SettingsView: View {
    var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                Text("Ajustes").type(.field, .semibold)
                Spacer()
                IconButton("xmark.circle.fill", label: "Fechar ajustes") { model.showsSettings = false }
            }
            if model.isConnected {
                row("Notion", "\(model.library.count) links na sua base") {
                    Button("Desconectar") { model.disconnect() }.buttonStyle(.plain).type(.row).foregroundStyle(Color.kodamaBlue)
                }
            }
            row("Ícones dos sites", iconText) {
                if case .running = model.iconUpdate {
                    ProgressView().controlSize(.small)
                } else if missingIcons > 0 {
                    Button("Buscar os que faltam") { model.findMissingIcons() }.buttonStyle(.plain).type(.row).foregroundStyle(Color.kodamaBlue)
                }
            }
            row("Prévias dos sites", previewText) {
                if case .running = model.previewUpdate {
                    ProgressView().controlSize(.small)
                } else if model.library.contains(where: { $0.cover == nil }) {
                    Button("Guardar as que faltam") { model.savePreviews() }.buttonStyle(.plain).type(.row).foregroundStyle(Color.kodamaBlue)
                }
            }
            row("Imagens", "\(model.pictures.pictures.count) guardadas em \(model.pictures.library.folder.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))") {
                Button("Mostrar") { NSWorkspace.shared.open(model.pictures.library.folder) }.buttonStyle(.plain).type(.row).foregroundStyle(Color.kodamaBlue)
            }
            CloudSettings(model: model.pictures)
            row("IA local", aiText) {
                if model.localModel == nil {
                    SwiftUI.Link("Como ativar", destination: URL(string: "https://github.com/pdrohls/kodama#ia-local")!).type(.row)
                }
            }
            row("Abrir ao iniciar o Mac", nil) {
                Toggle("Abrir ao iniciar o Mac", isOn: Binding(get: { model.opensAtLogin }, set: { model.setOpensAtLogin($0) }))
                    .labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
            Divider()
            Button("Encerrar Kodama") { NSApp.terminate(nil) }.buttonStyle(.plain).type(.row).foregroundStyle(.secondary)
        }
        .padding(24)
    }

    private var missingIcons: Int { model.library.count { $0.icon == nil } }

    private var iconText: String {
        switch model.iconUpdate {
        case .idle: missingIcons == 0 ? "Todos os links têm ícone." : "\(missingIcons) de \(model.library.count) links sem ícone. Os outros não mudam."
        case .running(let done, let total): "\(done) de \(total). Pode fechar o painel."
        case .finished(let updated, 0): "\(updated) ícones encontrados. Todos os links têm ícone."
        case .finished(let updated, let missing): "\(updated) ícones encontrados. \(missing) sites saíram do ar, bloqueiam a leitura ou não têm ícone."
        case .failed(let message): message
        }
    }

    private var previewText: String {
        switch model.previewUpdate {
        case .idle: "Guarda um print de cada site como capa no Notion. Capas que já existem não mudam."
        case .running(let done, let total): "\(done) de \(total). Pode fechar o painel, mas não encerre o Kodama."
        case .finished(let updated, 0): "\(updated) links com capa no Notion."
        case .finished(let updated, let missing): "\(updated) links com capa no Notion. \(missing) ficaram sem, porque o site não abriu ou o envio falhou."
        case .failed(let message): message
        }
    }

    private var aiText: String {
        switch model.localModel {
        case .ollama(let name): "Modelo aberto \(name), rodando neste Mac."
        case .apple: "Modelo da Apple, rodando neste Mac."
        case nil: "Nenhum modelo encontrado. Título e descrição vêm do próprio site, e as tags, dos seus links parecidos."
        }
    }

    private func row(_ title: String, _ detail: String?, @ViewBuilder trailing: () -> some View) -> some View {
        SettingsRow(title, detail, trailing: trailing)
    }
}

struct SettingsRow<Trailing: View>: View {
    let title: String
    let detail: String?
    let trailing: Trailing

    init(_ title: String, _ detail: String?, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.detail = detail
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).type(.row, .semibold)
                if let detail {
                    Text(detail).type(.small).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            trailing
        }
    }
}
