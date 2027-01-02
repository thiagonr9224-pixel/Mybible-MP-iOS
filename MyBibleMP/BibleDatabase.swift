import Foundation
import SQLite3

struct BibleModule: Identifiable, Hashable {
    let id: String
    let fileURL: URL
    let title: String
    let language: String
    let hasStrongNumbers: Bool
    let bookCount: Int
    let verseCount: Int
}

struct BibleBook: Identifiable, Hashable {
    let bookNumber: Int
    let shortName: String
    let longName: String
    var id: Int { bookNumber }
}

struct BibleVerse: Identifiable, Hashable {
    let bookNumber: Int
    let chapter: Int
    let verse: Int
    let text: String
    var id: String { "\(bookNumber)-\(chapter)-\(verse)" }
}

struct BibleSearchResult: Identifiable {
    let book: BibleBook
    let chapter: Int
    let verse: Int
    let text: String
    var id: String { "\(book.bookNumber)-\(chapter)-\(verse)" }
}

enum BibleDatabaseError: LocalizedError {
    case cannotOpen(String)
    case invalidModule
    case queryFailed(String)

    var errorDescription: String? {
        switch self {
        case .cannotOpen(let message): return "Não foi possível abrir o módulo: \(message)"
        case .invalidModule: return "O arquivo selecionado não parece ser um módulo MyBible válido."
        case .queryFailed(let message): return "Erro ao consultar o módulo: \(message)"
        }
    }
}

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

final class SQLiteConnection {
    let handle: OpaquePointer

    init(url: URL) throws {
        var database: OpaquePointer?
        let result = sqlite3_open_v2(url.path, &database, SQLITE_OPEN_READONLY, nil)
        guard result == SQLITE_OK, let database else {
            let message = database.map { String(cString: sqlite3_errmsg($0)) } ?? "SQLite \(result)"
            if let database { sqlite3_close(database) }
            throw BibleDatabaseError.cannotOpen(message)
        }
        handle = database
    }

    deinit { sqlite3_close(handle) }

    func rows(sql: String, textParameters: [String] = [], row: (OpaquePointer) -> Void) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw BibleDatabaseError.queryFailed(String(cString: sqlite3_errmsg(handle)))
        }
        defer { sqlite3_finalize(statement) }
        for (index, value) in textParameters.enumerated() {
            sqlite3_bind_text(statement, Int32(index + 1), value, -1, sqliteTransient)
        }
        while sqlite3_step(statement) == SQLITE_ROW { row(statement) }
    }

    static func text(_ statement: OpaquePointer, _ index: Int32) -> String {
        sqlite3_column_text(statement, index).map { String(cString: $0) } ?? ""
    }

    func scalarInt(sql: String) throws -> Int {
        var result = 0
        try rows(sql: sql) { result = Int(sqlite3_column_int($0, 0)) }
        return result
    }
}

enum BibleDatabase {
    /// Identifica o tipo do módulo pelas tabelas que ele contém.
    static func inspect(_ url: URL) throws -> InspectedModule {
        let db = try SQLiteConnection(url: url)
        var tables: Set<String> = []
        try db.rows(sql: "SELECT name FROM sqlite_master WHERE type IN ('table', 'view')") {
            tables.insert(SQLiteConnection.text($0, 0).lowercased())
        }
        guard tables.contains("info") else { throw BibleDatabaseError.invalidModule }

        var values: [String: String] = [:]
        try db.rows(sql: "SELECT name, value FROM info") {
            values[SQLiteConnection.text($0, 0)] = SQLiteConnection.text($0, 1)
        }
        let title = values["description"] ?? url.deletingPathExtension().lastPathComponent
        let language = values["language"] ?? "—"

        if tables.contains("verses") && tables.contains("books") {
            return .bible(BibleModule(
                id: url.lastPathComponent,
                fileURL: url,
                title: title,
                language: language,
                hasStrongNumbers: (values["strong_numbers"] ?? "false").lowercased() == "true",
                bookCount: try db.scalarInt(sql: "SELECT COUNT(*) FROM books"),
                verseCount: try db.scalarInt(sql: "SELECT COUNT(*) FROM verses")
            ))
        }
        guard let kind = ModuleKind.allCases.first(where: { tables.contains($0.table) }) else {
            throw BibleDatabaseError.invalidModule
        }
        return .study(StudyModule(id: url.lastPathComponent, fileURL: url,
                                  kind: kind, title: title, language: language))
    }

    static func books(in module: BibleModule) throws -> [BibleBook] {
        let db = try SQLiteConnection(url: module.fileURL)
        var result: [BibleBook] = []
        try db.rows(sql: "SELECT book_number, short_name, long_name FROM books ORDER BY book_number") { statement in
            result.append(BibleBook(
                bookNumber: Int(sqlite3_column_int(statement, 0)),
                shortName: columnText(statement, 1),
                longName: columnText(statement, 2)
            ))
        }
        return result
    }

    static func chapterCount(module: BibleModule, bookNumber: Int) throws -> Int {
        let db = try SQLiteConnection(url: module.fileURL)
        var count = 0
        try db.rows(sql: "SELECT MAX(chapter) FROM verses WHERE book_number = \(bookNumber)") {
            count = Int(sqlite3_column_int($0, 0))
        }
        return max(count, 1)
    }

    static func verses(module: BibleModule, bookNumber: Int, chapter: Int) throws -> [BibleVerse] {
        let db = try SQLiteConnection(url: module.fileURL)
        var result: [BibleVerse] = []
        try db.rows(sql: "SELECT book_number, chapter, verse, text FROM verses WHERE book_number = \(bookNumber) AND chapter = \(chapter) ORDER BY verse") { statement in
            result.append(BibleVerse(
                bookNumber: Int(sqlite3_column_int(statement, 0)),
                chapter: Int(sqlite3_column_int(statement, 1)),
                verse: Int(sqlite3_column_int(statement, 2)),
                text: columnText(statement, 3)
            ))
        }
        return result
    }

    static func search(module: BibleModule, query: String) throws -> [BibleSearchResult] {
        let db = try SQLiteConnection(url: module.fileURL)
        let sql = """
        SELECT v.book_number, b.short_name, b.long_name, v.chapter, v.verse, v.text
        FROM verses v JOIN books b ON b.book_number = v.book_number
        WHERE v.text LIKE ? COLLATE NOCASE
        ORDER BY v.book_number, v.chapter, v.verse LIMIT 250
        """
        var result: [BibleSearchResult] = []
        try db.rows(sql: sql, textParameters: ["%\(query)%"]) { statement in
            let book = BibleBook(bookNumber: Int(sqlite3_column_int(statement, 0)),
                                 shortName: columnText(statement, 1),
                                 longName: columnText(statement, 2))
            result.append(BibleSearchResult(book: book,
                                            chapter: Int(sqlite3_column_int(statement, 3)),
                                            verse: Int(sqlite3_column_int(statement, 4)),
                                            text: columnText(statement, 5)))
        }
        return result
    }

    private static func columnText(_ statement: OpaquePointer, _ index: Int32) -> String {
        sqlite3_column_text(statement, index).map { String(cString: $0) } ?? ""
    }
}

enum BibleTextFormatter {
    static func plainText(_ raw: String) -> String {
        var value = raw.replacingOccurrences(of: "<S>[GHgh]?\\d+</S>", with: "", options: .regularExpression)
        value = value.replacingOccurrences(of: "<f>.*?</f>", with: "", options: .regularExpression)
        value = value.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        return value
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
    }
}
