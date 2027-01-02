import SwiftUI

/// Código de Strong identificado numa palavra do versículo ou num link `S:`.
struct StrongCode: Identifiable, Equatable {
    /// Como aparece no módulo: "3056", "G3056" ou "H430".
    let raw: String
    /// Livro onde a palavra foi tocada (ajuda a deduzir grego/hebraico).
    let bookNumber: Int?

    var id: String { raw }

    var digits: String { raw.filter(\.isNumber) }

    /// "G" (grego, Novo Testamento) ou "H" (hebraico, Antigo Testamento).
    var prefix: String {
        if let first = raw.uppercased().first, first == "G" || first == "H" {
            return String(first)
        }
        // Numeração MyBible: o Novo Testamento começa em Mateus = 470.
        return (bookNumber ?? 470) >= 470 ? "G" : "H"
    }

    var displayCode: String { "\(prefix)\(digits)" }

    var languageName: String {
        prefix == "G" ? "grego (Novo Testamento)" : "hebraico (Antigo Testamento)"
    }

    /// Aceita "S:G14" (link de módulo de estudo) e "strong://G14" (leitor).
    static func parse(link raw: String, bookNumber: Int? = nil) -> StrongCode? {
        let decoded = (raw.removingPercentEncoding ?? raw)
        let body: String
        if decoded.uppercased().hasPrefix("S:") {
            body = String(decoded.dropFirst(2))
        } else if decoded.lowercased().hasPrefix("strong://") {
            body = String(decoded.dropFirst("strong://".count))
        } else {
            return nil
        }
        let code = body.trimmingCharacters(in: .whitespaces).uppercased()
        guard code.range(of: "^[GH]?[0-9]+$", options: .regularExpression) != nil else {
            return nil
        }
        return StrongCode(raw: code, bookNumber: bookNumber)
    }
}

/// Detalhe de uma palavra com número de Strong: consulta os dicionários
/// importados e, se não houver verbete, explica o código.
struct StrongDetailView: View {
    let code: StrongCode
    @EnvironmentObject private var store: BibleLibraryStore
    @EnvironmentObject private var reference: BibleReferenceStore
    @EnvironmentObject private var themes: ThemeStore
    @Environment(\.dismiss) private var dismiss
    @State private var entry: (module: StudyModule, html: String)?

    var body: some View {
        NavigationStack {
            Group {
                if let entry {
                    ModuleHTMLView(
                        html: StudyDatabase.page(module: entry.module, body: entry.html,
                                                 fontSize: themes.studyFontSize,
                                                 sepia: themes.isSepia),
                        onBibleLink: { target in
                            dismiss()
                            reference.open(target)
                        },
                        onStrongLink: { _ in }
                    )
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Strong \(code.displayCode)")
                                .font(.title2.weight(.bold))
                            Text("Esta palavra está ligada ao verbete \(code.digits) do dicionário de Strong, do \(code.languageName).")
                            Text("Nenhum dicionário importado traz esse verbete. Importe um módulo de dicionário Strong (por exemplo, um léxico grego/hebraico em formato MyBible) na aba Bíblias e toque na palavra de novo para ver a definição aqui.")
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                    }
                }
            }
            .navigationTitle("Strong \(code.displayCode)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Fechar") { dismiss() } }
            }
            .onAppear {
                if entry == nil {
                    entry = StudyDatabase.strongEntry(modules: store.studyModules,
                                                      code: code.displayCode)
                        ?? StudyDatabase.strongEntry(modules: store.studyModules,
                                                     code: code.raw)
                }
            }
        }
    }
}
