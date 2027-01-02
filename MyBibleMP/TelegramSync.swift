import Foundation
import Security
import SwiftUI

/// Guarda o token do bot no Keychain.
private enum TokenKeychain {
    private static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "app.rebuild.mybiblemp.telegram",
        kSecAttrAccount as String: "botToken"
    ]

    static func load() -> String? {
        var request = query
        request[kSecReturnData as String] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func save(_ token: String?) {
        SecItemDelete(query as CFDictionary)
        guard let token else { return }
        var item = query
        item[kSecValueData as String] = Data(token.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        SecItemAdd(item as CFDictionary, nil)
    }
}

struct RemoteFile: Codable, Identifiable {
    let id: String
    let name: String
    let size: Int
}

private struct TGResponse<T: Decodable>: Decodable {
    let ok: Bool
    let result: T?
    let description: String?
}
private struct TGUpdate: Decodable {
    let update_id: Int
    let message: TGMessage?
}
private struct TGMessage: Decodable {
    let from: TGUser?
    let chat: TGChat
    let text: String?
    let document: TGDocument?
}
private struct TGUser: Decodable { let id: Int64 }
private struct TGChat: Decodable { let type: String }
private struct TGDocument: Decodable {
    let file_id: String
    let file_name: String?
    let file_size: Int?
}
private struct TGFile: Decodable { let file_path: String? }

private struct TelegramError: LocalizedError {
    let errorDescription: String?
}

@MainActor
final class TelegramSync: ObservableObject {
    /// Limite de download da Bot API pública.
    private static let maxSize = 20 * 1024 * 1024
    private let defaults = UserDefaults.standard

    @Published private(set) var isConfigured = false
    @Published private(set) var isPaired = false
    @Published private(set) var isSyncing = false
    @Published private(set) var pairingCode = ""
    @Published private(set) var log: [String] = []

    init() {
        isConfigured = TokenKeychain.load() != nil
        isPaired = defaults.object(forKey: "tgOwner") != nil
        pairingCode = defaults.string(forKey: "tgCode") ?? ""
    }

    func connect(token: String) {
        disconnect()
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.range(of: "^\\d+:[A-Za-z0-9_-]+$", options: .regularExpression) != nil else {
            log = ["Formato de token inválido."]
            return
        }
        TokenKeychain.save(trimmed)
        pairingCode = String(Int.random(in: 100_000...999_999))
        defaults.set(pairingCode, forKey: "tgCode")
        isConfigured = TokenKeychain.load() != nil
        if !isConfigured { log = ["Não foi possível salvar o token no Keychain."] }
    }

    func disconnect() {
        TokenKeychain.save(nil)
        for key in ["tgOwner", "tgCode", "tgOffset", "tgPending"] { defaults.removeObject(forKey: key) }
        isConfigured = false
        isPaired = false
        pairingCode = ""
        log = []
    }

    private var pending: [RemoteFile] {
        get {
            defaults.data(forKey: "tgPending")
                .flatMap { try? JSONDecoder().decode([RemoteFile].self, from: $0) } ?? []
        }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: "tgPending") }
    }

    func sync(library: BibleLibraryStore, themes: ThemeStore, userData: UserDataStore) async {
        guard !isSyncing, let token = TokenKeychain.load() else { return }
        isSyncing = true
        log = []
        defer { isSyncing = false }
        do {
            try await fetchUpdates(token: token)
            guard isPaired else {
                log.append("Envie /start \(pairingCode) ao seu bot e sincronize de novo.")
                return
            }
            if pending.isEmpty { log.append("Nenhum arquivo novo.") }
            for file in pending {
                await download(file, token: token, library: library, themes: themes, userData: userData)
            }
        } catch {
            log.append(error.localizedDescription)
        }
    }

    private func call<T: Decodable>(_ method: String, token: String,
                                    query: [URLQueryItem]) async throws -> T {
        var components = URLComponents(string: "https://api.telegram.org/bot\(token)/\(method)")!
        components.queryItems = query
        let (data, _) = try await URLSession.shared.data(from: components.url!)
        let response = try JSONDecoder().decode(TGResponse<T>.self, from: data)
        guard response.ok, let result = response.result else {
            throw TelegramError(errorDescription: "Telegram: \(response.description ?? "erro desconhecido")")
        }
        return result
    }

    private func fetchUpdates(token: String) async throws {
        while true {
            let updates: [TGUpdate] = try await call("getUpdates", token: token, query: [
                URLQueryItem(name: "offset", value: String(defaults.integer(forKey: "tgOffset"))),
                URLQueryItem(name: "limit", value: "100")
            ])
            guard let last = updates.last else { return }
            var queue = pending
            for message in updates.compactMap(\.message) {
                guard message.chat.type == "private", let sender = message.from?.id else { continue }
                let owner = (defaults.object(forKey: "tgOwner") as? NSNumber)?.int64Value
                if owner == nil {
                    // Só quem conhece o código exibido no app fica autorizado.
                    if message.text == "/start \(pairingCode)" {
                        defaults.set(NSNumber(value: sender), forKey: "tgOwner")
                        isPaired = true
                        log.append("Bot pareado com a sua conta.")
                    }
                } else if sender == owner, let document = message.document {
                    let name = ((document.file_name ?? "arquivo") as NSString).lastPathComponent
                    queue.append(RemoteFile(id: document.file_id, name: name,
                                            size: document.file_size ?? 0))
                }
            }
            // Salva a fila antes de confirmar as mensagens ao Telegram.
            pending = queue
            defaults.set(last.update_id + 1, forKey: "tgOffset")
        }
    }

    private func download(_ file: RemoteFile, token: String,
                          library: BibleLibraryStore, themes: ThemeStore,
                          userData: UserDataStore) async {
        let lower = file.name.lowercased()
        let isTheme = lower.hasSuffix(".json")
        let isModule = [".sqlite3", ".sqlite", ".db"].contains { lower.hasSuffix($0) }
        guard isTheme || isModule else {
            finish(file, message: "\(file.name): tipo não suportado (envie descompactado).")
            return
        }
        guard file.size <= Self.maxSize else {
            finish(file, message: "\(file.name): maior que 20 MB. Importe pelo app Arquivos.")
            return
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let local = folder.appendingPathComponent(file.name)
        do {
            let info: TGFile = try await call("getFile", token: token,
                                              query: [URLQueryItem(name: "file_id", value: file.id)])
            guard let path = info.file_path,
                  let url = URL(string: "https://api.telegram.org/file/bot\(token)/\(path)") else {
                throw TelegramError(errorDescription: "Telegram não liberou o download.")
            }
            let (temporary, response) = try await URLSession.shared.download(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                throw TelegramError(errorDescription: "Falha no download.")
            }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: temporary, to: local)
        } catch {
            // Continua na fila para a próxima sincronização.
            log.append("\(file.name): \(error.localizedDescription)")
            return
        }
        do {
            if isTheme, let data = try? Data(contentsOf: local), UserDataStore.isUserData(data) {
                // Arquivo de notas/destaques/histórico/favoritos exportado pelo app.
                let favorites = try userData.importData(data)
                library.mergeFavorites(favorites)
                finish(file, message: "\(file.name): dados sincronizados.")
                return
            }
            if isTheme {
                try themes.install(from: local)
            } else {
                try library.install(from: local)
            }
            finish(file, message: "\(file.name): importado.")
        } catch {
            finish(file, message: "\(file.name): arquivo inválido.")
        }
    }

    private func finish(_ file: RemoteFile, message: String) {
        pending = pending.filter { $0.id != file.id }
        log.append(message)
    }
}
