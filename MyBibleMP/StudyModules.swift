import Foundation
import SQLite3

/// Tipos de módulo MyBible reconhecidos pelas tabelas existentes no arquivo.
enum ModuleKind: String, CaseIterable, Identifiable {
    case commentary, dictionary, devotional

    var id: String { rawValue }

    var title: String {
        switch self {
        case .commentary: return "Comentários"
        case .dictionary: return "Dicionários"
        case .devotional: return "Devocionais"
        }
    }

    var symbol: String {
        switch self {
        case .commentary: return "text.book.closed"
        case .dictionary: return "character.book.closed"
        case .devotional: return "text.alignleft"
        }
    }

    var table: String {
        switch self {
        case .commentary: return "commentaries"
        case .dictionary: return "dictionary"
        case .devotional: return "devotions"
        }
    }
}

struct StudyModule: Identifiable, Hashable {
    let id: String
    let fileURL: URL
    let kind: ModuleKind
    let title: String
    let language: String
}

enum InspectedModule {
    case bible(BibleModule)
    case study(StudyModule)
}

struct CommentaryEntry: Identifiable {
    let id: Int
    let chapterFrom: Int
    let verseFrom: Int
    let chapterTo: Int
    let verseTo: Int
    let html: String

    var label: String {
        if chapterFrom == 0 { return "Introdução ao livro" }
        var text = verseFrom > 0 ? "\(chapterFrom):\(verseFrom)" : "Capítulo \(chapterFrom)"
        if chapterTo > chapterFrom {
            text += verseTo > 0 ? "–\(chapterTo):\(verseTo)" : " (até o cap. \(chapterTo))"
        } else if verseTo > verseFrom {
            text += "–\(verseTo)"
        }
        return text
    }

    var preview: String {
        let spaced = html.prefix(600).replacingOccurrences(of: "</p>", with: " ")
        return BibleTextFormatter.plainText(spaced)
    }
}

struct DictionaryTopic: Identifiable {
    let id: Int
    let topic: String
    let searchKey: String
}

enum StudyDatabase {
    static func comments(module: StudyModule, bookNumber: Int, chapter: Int) throws -> [CommentaryEntry] {
        let db = try SQLiteConnection(url: module.fileURL)
        // A introdução do livro (capítulo 0) aparece junto com o capítulo 1.
        let first = chapter == 1 ? 0 : chapter
        let sql = """
        SELECT rowid, chapter_number_from, verse_number_from, chapter_number_to, verse_number_to, text
        FROM commentaries
        WHERE book_number = \(bookNumber)
          AND chapter_number_from <= \(chapter)
          AND MAX(COALESCE(chapter_number_to, 0), chapter_number_from) >= \(first)
        ORDER BY chapter_number_from, verse_number_from, rowid
        """
        var result: [CommentaryEntry] = []
        try db.rows(sql: sql) { s in
            result.append(CommentaryEntry(
                id: Int(sqlite3_column_int64(s, 0)),
                chapterFrom: Int(sqlite3_column_int(s, 1)),
                verseFrom: Int(sqlite3_column_int(s, 2)),
                chapterTo: Int(sqlite3_column_int(s, 3)),
                verseTo: Int(sqlite3_column_int(s, 4)),
                html: SQLiteConnection.text(s, 5)
            ))
        }
        return result
    }

    static func topics(module: StudyModule) throws -> [DictionaryTopic] {
        let db = try SQLiteConnection(url: module.fileURL)
        var result: [DictionaryTopic] = []
        try db.rows(sql: "SELECT rowid, topic FROM dictionary ORDER BY rowid") { s in
            let topic = SQLiteConnection.text(s, 1)
            result.append(DictionaryTopic(id: Int(sqlite3_column_int64(s, 0)),
                                          topic: topic,
                                          searchKey: searchKey(topic)))
        }
        return result
    }

    /// Ignora acentos e maiúsculas (o LIKE do SQLite não faz isso em português).
    static func searchKey(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    static func definition(module: StudyModule, topicID: Int) throws -> String {
        let db = try SQLiteConnection(url: module.fileURL)
        var result = ""
        try db.rows(sql: "SELECT definition FROM dictionary WHERE rowid = \(topicID)") {
            result = SQLiteConnection.text($0, 0)
        }
        return result
    }

    static func lastDay(module: StudyModule) throws -> Int {
        let db = try SQLiteConnection(url: module.fileURL)
        return max(try db.scalarInt(sql: "SELECT MAX(day) FROM devotions"), 1)
    }

    static func devotion(module: StudyModule, day: Int) throws -> String {
        let db = try SQLiteConnection(url: module.fileURL)
        var parts: [String] = []
        try db.rows(sql: "SELECT devotion FROM devotions WHERE day = \(day)") {
            parts.append(SQLiteConnection.text($0, 0))
        }
        return parts.joined(separator: "<hr>")
    }

    /// Número do dia para hoje. Devocionais com 366 entradas reservam o dia 60 para 29/02.
    static func today(lastDay: Int, date: Date = Date()) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        var parts = calendar.dateComponents([.year, .month, .day], from: date)
        if lastDay >= 366 { parts.year = 2000 }
        let reference = calendar.date(from: parts) ?? date
        let day = calendar.ordinality(of: .day, in: .year, for: reference) ?? 1
        return min(day, lastDay)
    }

    /// Procura um verbete Strong (ex.: "G3056", "H430" ou só o número)
    /// nos módulos de dicionário importados. Devolve o módulo e o HTML.
    static func strongEntry(modules: [StudyModule], code: String) -> (module: StudyModule, html: String)? {
        let normalized = code.uppercased().trimmingCharacters(in: .whitespaces)
        let digits = normalized.filter(\.isNumber)
        var candidates = [normalized, digits]
        if normalized.first?.isNumber == true {
            candidates += ["G\(digits)", "H\(digits)"]
        }
        var seen = Set<String>()
        candidates = candidates.filter { seen.insert($0).inserted }
        for module in modules where module.kind == .dictionary {
            guard let db = try? SQLiteConnection(url: module.fileURL) else { continue }
            for candidate in candidates where !candidate.isEmpty {
                var found: String?
                // Verbete exato ("G3056") ou com complemento ("G3056 - λόγος").
                try? db.rows(sql: """
                    SELECT definition FROM dictionary
                    WHERE UPPER(TRIM(topic)) = ?
                       OR UPPER(TRIM(topic)) LIKE ? OR UPPER(TRIM(topic)) LIKE ?
                       OR UPPER(TRIM(topic)) LIKE ?
                    LIMIT 1
                    """,
                             textParameters: [candidate, candidate + " %",
                                              candidate + ":%", candidate + "-%"]) {
                    found = SQLiteConnection.text($0, 0)
                }
                if let found, !found.isEmpty {
                    return (module, found)
                }
            }
        }
        return nil
    }

    /// Monta a página HTML com o estilo e as imagens embutidas do módulo.
    static func page(module: StudyModule, body: String,
                     fontSize: Double = 17, sepia: Bool = false) -> String {
        var style = ""
        var content = body
        if let db = try? SQLiteConnection(url: module.fileURL) {
            try? db.rows(sql: "SELECT value FROM info WHERE name = 'html_style'") {
                style = SQLiteConnection.text($0, 0)
            }
            // Cores simbólicas do MyBible (@green, @adjust(...)) não existem em CSS.
            style = style.replacingOccurrences(of: ":\\s*@(adjust\\([^)]*\\)|[A-Za-z]+)",
                                               with: ":inherit",
                                               options: .regularExpression)

            if let regex = try? NSRegularExpression(pattern: "<!--\\s*INCLUDE\\((.*?)\\)\\s*-->") {
                let source = body as NSString
                let matches = regex.matches(in: body, range: NSRange(location: 0, length: source.length))
                for match in matches {
                    let marker = source.substring(with: match.range)
                    let name = source.substring(with: match.range(at: 1))
                    try? db.rows(sql: "SELECT fragment FROM content_fragments WHERE id = ?",
                                 textParameters: [name]) {
                        content = content.replacingOccurrences(of: marker, with: SQLiteConnection.text($0, 0))
                    }
                }
            }
        }
        return """
        <!DOCTYPE html>
        <html><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <style>
        body { font: -apple-system-body; font-size: \(Int(fontSize))px;
               color: \(sepia ? "#3b2f1e" : "#111");
               background: \(sepia ? "#f4ecd8" : "#fff"); margin: 14px; }
        a { color: #0a5cad; }
        img, table { max-width: 100%; height: auto; }
        \(style)
        </style></head><body>\(content)</body></html>
        """
    }
}
