import Foundation
import SwiftUI

/// Cores disponíveis para destacar versículos.
enum HighlightColor: String, Codable, CaseIterable, Identifiable {
    case yellow = "Amarelo"
    case green = "Verde"
    case blue = "Azul"
    case pink = "Rosa"
    case orange = "Laranja"

    var id: String { rawValue }

    var color: Color {
        switch self {
        case .yellow: return .yellow
        case .green: return .green
        case .blue: return .blue
        case .pink: return .pink
        case .orange: return .orange
        }
    }
}

/// Identifica um versículo dentro de um módulo importado.
struct VerseKey: Codable, Hashable {
    let moduleID: String
    let bookNumber: Int
    let chapter: Int
    let verse: Int

    var storageKey: String { "\(moduleID)|\(bookNumber)-\(chapter)-\(verse)" }
}

struct VerseNote: Identifiable, Codable {
    let key: VerseKey
    let moduleTitle: String
    let bookName: String
    var text: String
    var updatedAt: Date
    var id: String { key.storageKey }
}

struct VerseHighlight: Identifiable, Codable {
    let key: VerseKey
    let moduleTitle: String
    let bookName: String
    let verseText: String
    var color: HighlightColor
    var updatedAt: Date
    var id: String { key.storageKey }
}

struct HistoryEntry: Identifiable, Codable {
    let id: UUID
    let moduleID: String
    let moduleTitle: String
    let bookNumber: Int
    let bookName: String
    let chapter: Int
    let verse: Int?
    let visitedAt: Date
}

/// Pacote exportável/importável (arquivo JSON ou sincronização pelo Telegram).
struct UserDataExport: Codable {
    var version: Int = 1
    var exportedAt: Date = Date()
    var notes: [VerseNote] = []
    var highlights: [VerseHighlight] = []
    var history: [HistoryEntry] = []
    var favorites: [SavedBibleVerse] = []
}

/// Notas, destaques e histórico de leitura, persistidos localmente em JSON.
@MainActor
final class UserDataStore: ObservableObject {
    @Published private(set) var notes: [VerseNote] = []
    @Published private(set) var highlights: [VerseHighlight] = []
    @Published private(set) var history: [HistoryEntry] = []

    private static let maxHistory = 100

    private var fileURL: URL {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return documents.appendingPathComponent("user-data.json")
    }

    init() {
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? Self.decoder.decode(UserDataExport.self, from: data) {
            notes = decoded.notes
            highlights = decoded.highlights
            history = decoded.history
        }
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    private func persist() {
        let snapshot = UserDataExport(notes: notes, highlights: highlights, history: history)
        if let data = try? Self.encoder.encode(snapshot) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    // MARK: - Notas

    func note(for key: VerseKey) -> VerseNote? {
        notes.first { $0.key == key }
    }

    func saveNote(key: VerseKey, moduleTitle: String, bookName: String, text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            deleteNote(key: key)
            return
        }
        if let index = notes.firstIndex(where: { $0.key == key }) {
            notes[index].text = trimmed
            notes[index].updatedAt = Date()
        } else {
            notes.append(VerseNote(key: key, moduleTitle: moduleTitle, bookName: bookName,
                                   text: trimmed, updatedAt: Date()))
        }
        notes.sort { $0.updatedAt > $1.updatedAt }
        persist()
    }

    func deleteNote(key: VerseKey) {
        notes.removeAll { $0.key == key }
        persist()
    }

    // MARK: - Destaques

    func highlight(for key: VerseKey) -> VerseHighlight? {
        highlights.first { $0.key == key }
    }

    func setHighlight(key: VerseKey, moduleTitle: String, bookName: String,
                      verseText: String, color: HighlightColor?) {
        guard let color else {
            highlights.removeAll { $0.key == key }
            persist()
            return
        }
        if let index = highlights.firstIndex(where: { $0.key == key }) {
            highlights[index].color = color
            highlights[index].updatedAt = Date()
        } else {
            highlights.append(VerseHighlight(key: key, moduleTitle: moduleTitle,
                                             bookName: bookName, verseText: verseText,
                                             color: color, updatedAt: Date()))
        }
        highlights.sort { $0.updatedAt > $1.updatedAt }
        persist()
    }

    // MARK: - Histórico

    func recordVisit(module: BibleModule, book: BibleBook, chapter: Int, verse: Int? = nil) {
        if let last = history.first,
           last.moduleID == module.id, last.bookNumber == book.bookNumber,
           last.chapter == chapter, last.verse == verse {
            return
        }
        history.insert(HistoryEntry(id: UUID(), moduleID: module.id, moduleTitle: module.title,
                                    bookNumber: book.bookNumber, bookName: book.shortName,
                                    chapter: chapter, verse: verse, visitedAt: Date()), at: 0)
        if history.count > Self.maxHistory {
            history = Array(history.prefix(Self.maxHistory))
        }
        persist()
    }

    func clearHistory() {
        history = []
        persist()
    }

    // MARK: - Exportar / importar / sincronizar

    func exportData(favorites: [SavedBibleVerse]) throws -> Data {
        let snapshot = UserDataExport(exportedAt: Date(), notes: notes, highlights: highlights,
                                      history: history, favorites: favorites)
        return try Self.encoder.encode(snapshot)
    }

    /// Mescla um pacote importado: em conflito, vence o registro mais recente.
    /// Devolve os favoritos do pacote para a biblioteca mesclar também.
    @discardableResult
    func importData(_ data: Data) throws -> [SavedBibleVerse] {
        guard Self.isUserData(data) else {
            throw DecodingError.dataCorrupted(
                DecodingError.Context(codingPath: [], debugDescription: "Arquivo de dados inválido."))
        }
        let incoming = try Self.decoder.decode(UserDataExport.self, from: data)
        for note in incoming.notes {
            if let index = notes.firstIndex(where: { $0.key == note.key }) {
                if note.updatedAt > notes[index].updatedAt { notes[index] = note }
            } else {
                notes.append(note)
            }
        }
        for highlight in incoming.highlights {
            if let index = highlights.firstIndex(where: { $0.key == highlight.key }) {
                if highlight.updatedAt > highlights[index].updatedAt { highlights[index] = highlight }
            } else {
                highlights.append(highlight)
            }
        }
        let knownHistory = Set(history.map(\.id))
        history += incoming.history.filter { !knownHistory.contains($0.id) }
        history.sort { $0.visitedAt > $1.visitedAt }
        history = Array(history.prefix(Self.maxHistory))
        notes.sort { $0.updatedAt > $1.updatedAt }
        highlights.sort { $0.updatedAt > $1.updatedAt }
        persist()
        return incoming.favorites
    }

    /// Reconhece um arquivo de dados do usuário (e não um tema .theme.json,
    /// que também é JSON): exige as chaves próprias do pacote exportado.
    static func isUserData(_ data: Data) -> Bool {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return false }
        let keys: Set<String> = ["notes", "highlights", "history", "favorites"]
        return object["version"] != nil && !keys.isDisjoint(with: object.keys)
            && (try? decoder.decode(UserDataExport.self, from: data)) != nil
    }
}
