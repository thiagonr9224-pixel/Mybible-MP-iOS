import SwiftUI

/// Destino de um link bíblico `B:` dos módulos de estudo.
/// Formatos encontrados nos módulos MyBible: `B:470 1:1`, `B:10 1.1`,
/// `B:10 2.0` (versículo 0 = capítulo inteiro), `B:230 51` (só capítulo)
/// e intervalos como `B:10 1.1-2` / `B:490 4:1-4:13` (abre no início).
struct BibleLinkTarget: Equatable {
    let bookNumber: Int
    let chapter: Int
    let verse: Int?

    init(bookNumber: Int, chapter: Int, verse: Int?) {
        self.bookNumber = bookNumber
        self.chapter = max(1, chapter)
        self.verse = verse.flatMap { $0 > 0 ? $0 : nil }
    }

    static func parse(_ raw: String) -> BibleLinkTarget? {
        // O WKWebView entrega o espaço codificado: "B:10%201.1".
        let decoded = raw.removingPercentEncoding ?? raw
        guard decoded.uppercased().hasPrefix("B:") else { return nil }
        let body = decoded.dropFirst(2).trimmingCharacters(in: .whitespaces)
        let parts = body.split(separator: " ", maxSplits: 1)
        guard let book = Int(parts.first ?? "") else { return nil }
        guard parts.count > 1 else {
            return BibleLinkTarget(bookNumber: book, chapter: 1, verse: nil)
        }
        // Ignora o fim do intervalo ("1.1-2", "4:1-4:13", "25.0-2.40.0").
        let start = parts[1].split(separator: "-").first ?? ""
        let numbers = start.split(whereSeparator: { $0 == ":" || $0 == "." })
            .compactMap { Int($0) }
        guard let chapter = numbers.first else { return nil }
        return BibleLinkTarget(bookNumber: book, chapter: chapter,
                               verse: numbers.count > 1 ? numbers[1] : nil)
    }
}

/// Referência bíblica compartilhada entre o leitor e os painéis de estudo.
@MainActor
final class BibleReferenceStore: ObservableObject {
    @Published private(set) var bookNumber: Int?
    @Published private(set) var bookName: String = ""
    @Published private(set) var chapter: Int = 1
    @Published private(set) var verse: Int?
    /// Pedido de navegação vindo de um link `B:`, busca, nota, histórico etc.
    @Published private(set) var pendingNavigation: BibleLinkTarget?
    /// Incrementa a cada pedido, mesmo se o destino for o mesmo do anterior.
    @Published private(set) var navigationCount = 0

    func selectBook(number: Int, name: String) {
        bookNumber = number
        bookName = name
        chapter = 1
        verse = nil
    }

    func selectChapter(_ chapter: Int) {
        self.chapter = max(1, chapter)
        verse = nil
    }

    func selectVerse(_ verse: Int) {
        self.verse = max(1, verse)
    }

    func select(bookNumber: Int, name: String, chapter: Int, verse: Int?) {
        self.bookNumber = bookNumber
        bookName = name
        self.chapter = max(1, chapter)
        self.verse = verse
    }

    /// Pede para abrir o destino no leitor (a aba Leitura é ativada junto).
    func open(_ target: BibleLinkTarget) {
        pendingNavigation = target
        navigationCount += 1
    }

    func open(bookNumber: Int, chapter: Int, verse: Int?) {
        open(BibleLinkTarget(bookNumber: bookNumber, chapter: chapter, verse: verse))
    }

    @discardableResult
    func open(link raw: String) -> Bool {
        guard let target = BibleLinkTarget.parse(raw) else { return false }
        open(target)
        return true
    }

    func consumeNavigation() {
        pendingNavigation = nil
    }

    var referenceText: String {
        guard !bookName.isEmpty else { return "Nenhuma referência selecionada" }
        if let verse {
            return "\(bookName) \(chapter):\(verse)"
        }
        return "\(bookName) \(chapter)"
    }
}
