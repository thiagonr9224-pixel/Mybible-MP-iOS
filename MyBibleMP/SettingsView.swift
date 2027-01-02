import SwiftUI
import UniformTypeIdentifiers

/// Documento JSON para exportar notas, destaques, histórico e favoritos.
struct UserDataDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }

    var data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct SettingsView: View {
    @EnvironmentObject private var library: BibleLibraryStore
    @EnvironmentObject private var themes: ThemeStore
    @EnvironmentObject private var telegram: TelegramSync
    @EnvironmentObject private var userData: UserDataStore
    @State private var token = ""
    @State private var showingThemeImporter = false
    @State private var themeError: String?
    @State private var showingDataExporter = false
    @State private var showingDataImporter = false
    @State private var dataMessage: String?

    private var appVersion: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "—"
        let build = info?["CFBundleVersion"] as? String ?? "—"
        return "\(version) (\(build))"
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Tema") {
                    Picker("Tema", selection: $themes.selectedName) {
                        Text("Padrão do iOS").tag("")
                        ForEach(themes.names, id: \.self) { Text($0).tag($0) }
                    }
                    Picker("Aparência", selection: $themes.appearance) {
                        ForEach(AppearanceMode.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Button("Importar tema (.theme.json)") { showingThemeImporter = true }
                    if let themeError {
                        Text(themeError).font(.caption).foregroundStyle(.red)
                    }
                }

                Section("Tipografia da leitura") {
                    Picker("Fonte", selection: $themes.readingFont) {
                        ForEach(ReadingFont.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Stepper("Ajuste do texto: \(Int(themes.textSizeAdjustment))",
                            value: $themes.textSizeAdjustment, in: -2...14)
                    Stepper("Espaço entre linhas: \(Int(themes.lineSpacingAdjustment))",
                            value: $themes.lineSpacingAdjustment, in: 0...16)
                    Stepper("Espaço entre versículos: \(Int(themes.verseSpacingAdjustment))",
                            value: $themes.verseSpacingAdjustment, in: -6...24)
                    Stepper("Margem lateral extra: \(Int(themes.marginAdjustment))",
                            value: $themes.marginAdjustment, in: 0...40)
                    Toggle("Palavras Strong tocáveis", isOn: $themes.showStrongLinks)
                    Text("No princípio, Deus criou os céus e a terra.")
                        .font(themes.font(themes.current?.bibleTextAppearance.verseTextStyle,
                                          fallbackSize: 15))
                        .lineSpacing(themes.lineSpacing)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(themes.background(.light),
                                    in: RoundedRectangle(cornerRadius: 8))
                }

                Section("Meus dados") {
                    LabeledContent("Notas", value: "\(userData.notes.count)")
                    LabeledContent("Destaques", value: "\(userData.highlights.count)")
                    LabeledContent("Favoritos", value: "\(library.favorites.count)")
                    LabeledContent("Histórico", value: "\(userData.history.count) leituras")
                    Button("Exportar dados (JSON)") { showingDataExporter = true }
                    Button("Importar dados (JSON)") { showingDataImporter = true }
                    if let dataMessage {
                        Text(dataMessage).font(.caption).foregroundStyle(.secondary)
                    }
                    Text("O arquivo exportado pode ser enviado ao seu bot do Telegram para sincronizar outro aparelho: na sincronização, ele é reconhecido e mesclado (vence o registro mais recente).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("Sincronizar pelo Telegram") {
                    if telegram.isConfigured {
                        if !telegram.isPaired {
                            Text("Envie ao seu bot a mensagem abaixo e toque em Sincronizar.")
                                .font(.caption)
                            Text("/start \(telegram.pairingCode)")
                                .font(.body.monospaced())
                                .textSelection(.enabled)
                        }
                        Button(telegram.isSyncing ? "Sincronizando…" : "Sincronizar") {
                            Task {
                                await telegram.sync(library: library, themes: themes,
                                                    userData: userData)
                            }
                        }
                        .disabled(telegram.isSyncing)
                        Button("Desconectar", role: .destructive) { telegram.disconnect() }
                            .disabled(telegram.isSyncing)
                    } else {
                        SecureField("Token do bot (@BotFather)", text: $token)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button("Conectar") {
                            telegram.connect(token: token)
                            token = ""
                        }
                        .disabled(token.isEmpty)
                    }
                    ForEach(Array(telegram.log.enumerated()), id: \.offset) { _, line in
                        Text(line).font(.caption).foregroundStyle(.secondary)
                    }
                }

                Section("Aplicativo") {
                    LabeledContent("Nome", value: "Spirit's Sword")
                    LabeledContent("Versão", value: appVersion)
                }
            }
            .navigationTitle("Ajustes")
            .fileImporter(isPresented: $showingThemeImporter,
                          allowedContentTypes: [.json, .data]) { result in
                do {
                    let url = try result.get()
                    let didAccess = url.startAccessingSecurityScopedResource()
                    defer { if didAccess { url.stopAccessingSecurityScopedResource() } }
                    try themes.install(from: url)
                    themeError = nil
                } catch {
                    themeError = "Não foi possível importar este tema."
                }
            }
            .fileExporter(isPresented: $showingDataExporter,
                          document: UserDataDocument(
                            data: (try? userData.exportData(favorites: library.favorites)) ?? Data()),
                          contentType: .json,
                          defaultFilename: "spirits-sword-dados.json") { result in
                switch result {
                case .success:
                    dataMessage = "Dados exportados."
                case .failure:
                    dataMessage = "Não foi possível exportar os dados."
                }
            }
            .fileImporter(isPresented: $showingDataImporter,
                          allowedContentTypes: [.json, .data]) { result in
                do {
                    let url = try result.get()
                    let didAccess = url.startAccessingSecurityScopedResource()
                    defer { if didAccess { url.stopAccessingSecurityScopedResource() } }
                    let favorites = try userData.importData(Data(contentsOf: url))
                    library.mergeFavorites(favorites)
                    dataMessage = "Dados importados e mesclados."
                } catch {
                    dataMessage = "Arquivo de dados inválido."
                }
            }
        }
    }
}
