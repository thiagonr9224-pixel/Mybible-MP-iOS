import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var library: BibleLibraryStore
    @EnvironmentObject private var themes: ThemeStore
    @EnvironmentObject private var telegram: TelegramSync
    @State private var token = ""
    @State private var showingThemeImporter = false
    @State private var themeError: String?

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
                    Stepper("Ajuste do texto: \(Int(themes.textSizeAdjustment))",
                            value: $themes.textSizeAdjustment, in: -2...14)
                    Button("Importar tema (.theme.json)") { showingThemeImporter = true }
                    if let themeError {
                        Text(themeError).font(.caption).foregroundStyle(.red)
                    }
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
                            Task { await telegram.sync(library: library, themes: themes) }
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
        }
    }
}
