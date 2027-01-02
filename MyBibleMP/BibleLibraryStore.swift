import Foundation
import SwiftUI
import UniformTypeIdentifiers

@MainActor
struct SavedBibleVerse: Identifiable, Codable {
    let id: String
    let moduleTitle: String
    let bookName: String
    let chapter: Int
    let verse: Int
    let text: String
    // Opcionais para continuar lendo favoritos salvos por versões anteriores.
    var moduleID: String?
    var bookNumber: Int?

    /// Destino para reabrir o favorito no leitor (inclusive os antigos,
    /// cujo id já traz "módulo|livro-capítulo-versículo").
    var linkTarget: BibleLinkTarget? {
        if let bookNumber {
            return BibleLinkTarget(bookNumber: bookNumber, chapter: chapter, verse: verse)
        }
        let parts = id.split(separator: "|").last?.split(separator: "-") ?? []
        guard parts.count == 3, let book = Int(parts[0]) else { return nil }
        return BibleLinkTarget(bookNumber: book, chapter: chapter, verse: verse)
    }
}

final class BibleLibraryStore: ObservableObject {
    @Published private(set) var modules: [BibleModule] = []
    @Published private(set) var studyModules: [StudyModule] = []
    @Published private(set) var studySelection: [ModuleKind: String] = [:]
    @Published var activeModuleID: String? {
        didSet { UserDefaults.standard.set(activeModuleID, forKey: "activeBibleModuleID") }
    }
    @Published var statusMessage: String?
    @Published var errorMessage: String?
    @Published private(set) var favorites: [SavedBibleVerse] = []

    private let favoritesKey = "myBibleSavedVerses"

    init() {
        activeModuleID = UserDefaults.standard.string(forKey: "activeBibleModuleID")
        if let data = UserDefaults.standard.data(forKey: favoritesKey),
           let decoded = try? JSONDecoder().decode([SavedBibleVerse].self, from: data) {
            favorites = decoded
        }
        for kind in ModuleKind.allCases {
            studySelection[kind] = UserDefaults.standard.string(forKey: selectionKey(kind))
        }
        reloadModules()
    }

    func activeStudyModule(_ kind: ModuleKind) -> StudyModule? {
        let ofKind = studyModules.filter { $0.kind == kind }
        return ofKind.first { $0.id == studySelection[kind] } ?? ofKind.first
    }

    func selectStudyModule(_ module: StudyModule) {
        studySelection[module.kind] = module.id
        UserDefaults.standard.set(module.id, forKey: selectionKey(module.kind))
    }

    private func selectionKey(_ kind: ModuleKind) -> String {
        "activeStudyModuleID.\(kind.rawValue)"
    }

    var activeModule: BibleModule? {
        modules.first { $0.id == activeModuleID } ?? modules.first
    }

    func reloadModules() {
        let folder = modulesFolder
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        var bibles: [BibleModule] = []
        var others: [StudyModule] = []
        for url in urls where ["sqlite3", "sqlite", "db"].contains(url.pathExtension.lowercased()) {
            switch try? BibleDatabase.inspect(url) {
            case .bible(let module)?: bibles.append(module)
            case .study(let module)?: others.append(module)
            case nil: break
            }
        }
        modules = bibles.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        studyModules = others.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        if let activeModuleID, modules.contains(where: { $0.id == activeModuleID }) { return }
        self.activeModuleID = modules.first?.id
    }

    func importModule(from sourceURL: URL) {
        let didAccess = sourceURL.startAccessingSecurityScopedResource()
        defer { if didAccess { sourceURL.stopAccessingSecurityScopedResource() } }
        do {
            try install(from: sourceURL)
            statusMessage = "Módulo importado com sucesso."
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Valida, copia e seleciona um módulo. Usado pela importação e pela sincronização.
    func install(from sourceURL: URL) throws {
        let inspected = try BibleDatabase.inspect(sourceURL)
        var destination = modulesFolder.appendingPathComponent(sourceURL.lastPathComponent)
        var alreadyInstalled = false
        if FileManager.default.fileExists(atPath: destination.path) {
            if FileManager.default.contentsEqual(atPath: sourceURL.path, andPath: destination.path) {
                alreadyInstalled = true
            } else {
                let base = sourceURL.deletingPathExtension().lastPathComponent
                let ext = sourceURL.pathExtension
                destination = modulesFolder.appendingPathComponent("\(base)-\(UUID().uuidString.prefix(8)).\(ext)")
            }
        }
        if !alreadyInstalled {
            try FileManager.default.copyItem(at: sourceURL, to: destination)
        }
        reloadModules()
        // Seleciona o módulo que acabou de ser importado.
        let importedID = destination.lastPathComponent
        switch inspected {
        case .bible:
            activeModuleID = importedID
        case .study(let module):
            if let imported = studyModules.first(where: { $0.id == importedID && $0.kind == module.kind }) {
                selectStudyModule(imported)
            }
        }
    }

    func removeModule(_ module: BibleModule) {
        do {
            try FileManager.default.removeItem(at: module.fileURL)
            if activeModuleID == module.id { activeModuleID = nil }
            reloadModules()
            statusMessage = "Módulo removido da biblioteca."
        } catch { errorMessage = error.localizedDescription }
    }

    func removeStudyModule(_ module: StudyModule) {
        do {
            try FileManager.default.removeItem(at: module.fileURL)
            reloadModules()
            statusMessage = "Módulo removido da biblioteca."
        } catch { errorMessage = error.localizedDescription }
    }

    func isFavorite(_ verse: BibleVerse, module: BibleModule) -> Bool {
        favorites.contains { $0.id == favoriteKey(verse, module: module) }
    }

    func toggleFavorite(_ verse: BibleVerse, module: BibleModule, bookName: String) {
        let key = favoriteKey(verse, module: module)
        if favorites.contains(where: { $0.id == key }) {
            favorites.removeAll { $0.id == key }
        } else {
            favorites.append(SavedBibleVerse(id: key, moduleTitle: module.title,
                                             bookName: bookName, chapter: verse.chapter,
                                             verse: verse.verse, text: verse.text,
                                             moduleID: module.id, bookNumber: verse.bookNumber))
        }
        if let data = try? JSONEncoder().encode(favorites) {
            UserDefaults.standard.set(data, forKey: favoritesKey)
        }
    }

    /// Mescla favoritos vindos de um arquivo/sincronização importado.
    func mergeFavorites(_ incoming: [SavedBibleVerse]) {
        let known = Set(favorites.map(\.id))
        favorites += incoming.filter { !known.contains($0.id) }
        if let data = try? JSONEncoder().encode(favorites) {
            UserDefaults.standard.set(data, forKey: favoritesKey)
        }
    }

    func removeFavorite(_ favorite: SavedBibleVerse) {
        favorites.removeAll { $0.id == favorite.id }
        if let data = try? JSONEncoder().encode(favorites) {
            UserDefaults.standard.set(data, forKey: favoritesKey)
        }
    }

    private func favoriteKey(_ verse: BibleVerse, module: BibleModule) -> String {
        "\(module.id)|\(verse.id)"
    }

    private var modulesFolder: URL {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let folder = documents.appendingPathComponent("Modules", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }
}
