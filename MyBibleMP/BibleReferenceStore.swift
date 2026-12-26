import SwiftUI

/// Referência bíblica compartilhada entre o leitor e os painéis de estudo.
@MainActor
final class BibleReferenceStore: ObservableObject {
    @Published private(set) var bookNumber: Int?
    @Published private(set) var bookName: String = ""
    @Published private(set) var chapter: Int = 1
    @Published private(set) var verse: Int?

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

    var referenceText: String {
        guard !bookName.isEmpty else { return "Nenhuma referência selecionada" }
        if let verse {
            return "\(bookName) \(chapter):\(verse)"
        }
        return "\(bookName) \(chapter)"
    }
}
