import SwiftUI
import UniformTypeIdentifiers

/// Estado compartilhado da referência bíblica entre o leitor e o painel auxiliar.
@MainActor
final class BibleReferenceStore: ObservableObject {
    @Published private(set) var bookNumber: Int?
    @Published private(set) var bookName = ""
    @Published private(set) var chapter = 1
    @Published private(set) var verse: Int?

    func selectBook(number: Int, name: String) {
        bookNumber = number
        bookName = name
        chapter = 1
        verse = nil
    }

    func selectChapter(_ value: Int) {
        chapter = max(1, value)
        verse = nil
    }

    func selectVerse(_ value: Int) {
        verse = max(1, value)
    }

    var referenceText: String {
        guard !bookName.isEmpty else { return "Selecione uma passagem" }
        if let verse {
            return "\(bookName) \(chapter):\(verse)"
        }
        return "\(bookName) \(chapter)"
    }
}

struct MainTabView: View {
    @EnvironmentObject private var store: BibleLibraryStore
    @StateObject private var reference = BibleReferenceStore()

    var body: some View {
        TabView {
            LibraryView()
                .tabItem { Label("Bíblias", systemImage: "books.vertical") }
            ReaderView()
                .tabItem { Label("Leitura", systemImage: "book") }
            SearchView()
                .tabItem { Label("Pesquisa", systemImage: "magnifyingglass") }
            SavedItemsView()
                .tabItem { Label("Salvos", systemImage: "bookmark") }
            SettingsView()
                .tabItem { Label("Ajustes", systemImage: "gearshape") }
        }
        .tint(.primary)
        .environmentObject(reference)
        .alert("Aviso", isPresented: Binding(
            get: { store.errorMessage != nil },
            set: { if !$0 { store.errorMessage = nil } }
        )) {
            Button("OK") { store.errorMessage = nil }
        } message: {
            Text(store.errorMessage ?? "")
        }
    }
}

struct LibraryView: View {
    @EnvironmentObject private var store: BibleLibraryStore
    @State private var showingImporter = false

    var body: some View {
        NavigationStack {
            Group {
                if store.modules.isEmpty {
                    ContentUnavailableView {
                        Label("Sua biblioteca está vazia", systemImage: "books.vertical")
                    } description: {
                        Text("Importe um módulo MyBible (.SQLite3) para começar a leitura.")
                    } actions: {
                        Button("Importar módulo") { showingImporter = true }
                            .buttonStyle(.borderedProminent)
                    }
                } else {
                    List {
                        Section("Módulos instalados") {
                            ForEach(store.modules) { module in
                                Button {
                                    store.activeModuleID = module.id
                                } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: "book.closed.fill")
                                            .font(.title2)
                                            .foregroundStyle(.tint)
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(module.title)
                                                .font(.headline)
                                                .foregroundStyle(.primary)
                                            Text("\(module.language.uppercased()) · \(module.bookCount) livros · \(module.verseCount.formatted()) versículos")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                            if module.hasStrongNumbers {
                                                Label("Números de Strong", systemImage: "number")
                                                    .font(.caption2)
                                                    .foregroundStyle(.secondary)
                                            }
                                        }
                                        Spacer()
                                        if store.activeModuleID == module.id {
                                            Image(systemName: "checkmark.circle.fill")
                                                .foregroundStyle(.tint)
                                        }
                                    }
                                }
                                .swipeActions {
                                    Button(role: .destructive) {
                                        store.removeModule(module)
                                    } label: {
                                        Label("Remover", systemImage: "trash")
                                    }
                                }
                            }
                        }
                        Section {
                            Button {
                                showingImporter = true
                            } label: {
                                Label("Adicionar outro módulo", systemImage: "plus.circle")
                            }
                        }
                    }
                }
            }
            .navigationTitle("Biblioteca")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showingImporter = true } label: {
                        Image(systemName: "square.and.arrow.down")
                    }
                    .accessibilityLabel("Importar módulo")
                }
            }
            .fileImporter(
                isPresented: $showingImporter,
                allowedContentTypes: [.data],
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    if let url = urls.first {
                        store.importModule(from: url)
                    }
                case .failure(let error):
                    store.errorMessage = error.localizedDescription
                }
            }
            .overlay(alignment: .bottom) {
                if let message = store.statusMessage {
                    Text(message)
                        .font(.footnote)
                        .padding(10)
                        .background(.regularMaterial, in: Capsule())
                        .padding(.bottom, 8)
                        .onAppear {
                            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                                store.statusMessage = nil
                            }
                        }
                }
            }
        }
    }
}

struct ReaderView: View {
    @EnvironmentObject private var store: BibleLibraryStore
    @EnvironmentObject private var reference: BibleReferenceStore
    @State private var books: [BibleBook] = []
    @State private var selectedBookNumber: Int?
    @State private var chapter = 1
    @State private var verses: [BibleVerse] = []
    @State private var chapterCount = 1
    @State private var loadError: String?

    private var selectedBook: BibleBook? {
        books.first { $0.bookNumber == selectedBookNumber }
    }

    var body: some View {
        NavigationStack {
            Group {
                if let module = store.activeModule {
                    VStack(spacing: 0) {
                        navigationControls(module: module)

                        if let loadError {
                            ContentUnavailableView(
                                "Erro ao abrir capítulo",
                                systemImage: "exclamationmark.triangle",
                                description: Text(loadError)
                            )
                        } else if verses.isEmpty {
                            ContentUnavailableView(
                                "Capítulo vazio",
                                systemImage: "book",
                                description: Text("Selecione outro livro ou capítulo.")
                            )
                        } else {
                            ScrollView {
                                VStack(alignment: .leading, spacing: 15) {
                                    ForEach(verses) { verse in
                                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                                            Text("\(verse.verse)")
                                                .font(.caption.weight(.bold))
                                                .foregroundStyle(.secondary)
                                                .frame(minWidth: 22, alignment: .trailing)

                                            Text(displayText(verse.text))
                                                .font(.system(size: 18))
                                                .textSelection(.enabled)

                                            Spacer(minLength: 0)

                                            Button {
                                                store.toggleFavorite(
                                                    verse,
                                                    module: module,
                                                    bookName: selectedBook?.shortName ?? ""
                                                )
                                            } label: {
                                                Image(systemName: store.isFavorite(verse, module: module) ? "bookmark.fill" : "bookmark")
                                                    .font(.caption)
                                                    .foregroundStyle(.tint)
                                            }
                                            .buttonStyle(.plain)
                                        }
                                        .contentShape(Rectangle())
                                        .onTapGesture {
                                            reference.selectVerse(verse.verse)
                                        }
                                    }
                                }
                                .padding()
                            }
                        }

                        Divider()
                        AuxiliaryPanelView()
                    }
                    .onAppear { loadBooks(for: module) }
                    .onChange(of: store.activeModuleID) { _, _ in
                        if let module = store.activeModule {
                            loadBooks(for: module)
                        }
                    }
                    .navigationTitle(selectedBook.map { "\($0.shortName) \(chapter)" } ?? "Leitura")
                    .navigationBarTitleDisplayMode(.inline)
                } else {
                    ContentUnavailableView(
                        "Nenhuma Bíblia selecionada",
                        systemImage: "book",
                        description: Text("Importe um módulo na aba Biblioteca.")
                    )
                }
            }
        }
    }

    @ViewBuilder
    private func navigationControls(module: BibleModule) -> some View {
        HStack(spacing: 10) {
            Menu {
                ForEach(books) { book in
                    Button(book.longName) {
                        selectedBookNumber = book.bookNumber
                        chapter = 1
                        reference.selectBook(number: book.bookNumber, name: book.shortName)
                        loadChapter(module)
                    }
                }
            } label: {
                Label(selectedBook?.shortName ?? "Livro", systemImage: "chevron.down")
                    .font(.headline)
                    .lineLimit(1)
            }

            Spacer()

            Button { changeChapter(-1, module) } label: {
                Image(systemName: "chevron.left")
            }
            .disabled(chapter <= 1)

            Text("\(chapter) / \(chapterCount)")
                .font(.subheadline.monospacedDigit())

            Button { changeChapter(1, module) } label: {
                Image(systemName: "chevron.right")
            }
            .disabled(chapter >= chapterCount)
        }
        .buttonStyle(.bordered)
        .padding(.horizontal)
        .padding(.vertical, 10)
        .background(.bar)
    }

    private func loadBooks(for module: BibleModule) {
        do {
            books = try BibleDatabase.books(in: module)
            if !books.contains(where: { $0.bookNumber == selectedBookNumber }) {
                selectedBookNumber = books.first?.bookNumber
            }
            chapter = 1
            if let selectedBook {
                reference.selectBook(number: selectedBook.bookNumber, name: selectedBook.shortName)
            }
            loadChapter(module)
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func loadChapter(_ module: BibleModule) {
        guard let selectedBookNumber else { return }
        do {
            chapterCount = try BibleDatabase.chapterCount(
                module: module,
                bookNumber: selectedBookNumber
            )
            chapter = min(max(chapter, 1), chapterCount)
            reference.selectChapter(chapter)
            verses = try BibleDatabase.verses(
                module: module,
                bookNumber: selectedBookNumber,
                chapter: chapter
            )
            loadError = nil
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func changeChapter(_ delta: Int, _ module: BibleModule) {
        chapter = min(max(chapter + delta, 1), chapterCount)
        loadChapter(module)
    }

    private func displayText(_ raw: String) -> String {
        BibleTextFormatter.plainText(raw)
    }
}

private enum AuxiliaryContent: String, CaseIterable, Identifiable {
    case comments = "Comentários"
    case dictionaries = "Dicionários"
    case devotionals = "Devocionais"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .comments: return "text.book.closed"
        case .dictionaries: return "character.book.closed"
        case .devotionals: return "text.alignleft"
        }
    }

    var explanation: String {
        switch self {
        case .comments:
            return "O suporte para importar e consultar comentários será integrado nesta etapa."
        case .dictionaries:
            return "O suporte para importar e consultar dicionários será integrado nesta etapa."
        case .devotionals:
            return "O suporte para importar e consultar devocionais será integrado nesta etapa."
        }
    }
}

private struct AuxiliaryPanelView: View {
    @EnvironmentObject private var reference: BibleReferenceStore
    @State private var selection: AuxiliaryContent = .comments
    @State private var isExpanded = true

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Painel de estudo")
                    .font(.headline)
                Spacer()
                Button {
                    withAnimation(.snappy) {
                        isExpanded.toggle()
                    }
                } label: {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.up")
                        .font(.subheadline.weight(.semibold))
                }
                .accessibilityLabel(isExpanded ? "Recolher painel" : "Expandir painel")
            }

            if isExpanded {
                Picker("Conteúdo auxiliar", selection: $selection) {
                    ForEach(AuxiliaryContent.allCases) { item in
                        Text(item.rawValue).tag(item)
                    }
                }
                .pickerStyle(.segmented)

                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: selection.symbol)
                        .font(.title3)
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(reference.referenceText)
                            .font(.subheadline.weight(.semibold))
                        Text(selection.explanation)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
        .background(.bar)
    }
}

struct SearchView: View {
    @EnvironmentObject private var store: BibleLibraryStore
    @State private var query = ""
    @State private var results: [BibleSearchResult] = []
    @State private var searchError: String?

    var body: some View {
        NavigationStack {
            Group {
                if store.activeModule == nil {
                    ContentUnavailableView(
                        "Nenhum módulo instalado",
                        systemImage: "magnifyingglass",
                        description: Text("Importe uma Bíblia para pesquisar.")
                    )
                } else if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    ContentUnavailableView(
                        "Pesquisar na Bíblia",
                        systemImage: "magnifyingglass",
                        description: Text("Digite uma palavra ou expressão.")
                    )
                } else if let searchError {
                    ContentUnavailableView(
                        "Falha na pesquisa",
                        systemImage: "exclamationmark.triangle",
                        description: Text(searchError)
                    )
                } else if results.isEmpty {
                    ContentUnavailableView(
                        "Nenhum resultado",
                        systemImage: "text.magnifyingglass",
                        description: Text("Não foram encontrados versículos para essa busca.")
                    )
                } else {
                    List(results) { result in
                        VStack(alignment: .leading, spacing: 5) {
                            Text("\(result.book.shortName) \(result.chapter):\(result.verse)")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tint)
                            Text(BibleTextFormatter.plainText(result.text))
                                .font(.body)
                        }
                        .padding(.vertical, 3)
                    }
                }
            }
            .navigationTitle("Pesquisa")
            .searchable(text: $query, prompt: "Palavra ou expressão")
            .onChange(of: query) { _, newValue in
                runSearch(newValue)
            }
            .onChange(of: store.activeModuleID) { _, _ in
                runSearch(query)
            }
        }
    }

    private func runSearch(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2, let module = store.activeModule else {
            results = []
            return
        }
        do {
            results = try BibleDatabase.search(module: module, query: trimmed)
            searchError = nil
        } catch {
            searchError = error.localizedDescription
        }
    }
}

struct SavedItemsView: View {
    @EnvironmentObject private var store: BibleLibraryStore

    var body: some View {
        NavigationStack {
            Group {
                if store.favorites.isEmpty {
                    ContentUnavailableView(
                        "Nada salvo ainda",
                        systemImage: "bookmark",
                        description: Text("Toque no marcador ao lado de um versículo durante a leitura para adicioná-lo aqui.")
                    )
                } else {
                    List {
                        ForEach(store.favorites) { favorite in
                            VStack(alignment: .leading, spacing: 6) {
                                Text("\(favorite.bookName) \(favorite.chapter):\(favorite.verse)")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.tint)
                                Text(BibleTextFormatter.plainText(favorite.text))
                                Text(favorite.moduleTitle)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 4)
                            .swipeActions {
                                Button(role: .destructive) {
                                    store.removeFavorite(favorite)
                                } label: {
                                    Label("Remover", systemImage: "trash")
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Salvos")
        }
    }
}

struct SettingsView: View {
    var body: some View {
        NavigationStack {
            List {
                Section("Aplicativo") {
                    LabeledContent("Projeto", value: "MyBible MP iOS")
                    LabeledContent("Versão", value: "0.2.0 — importação e leitura")
                }
                Section("Recursos") {
                    Label("Importação de módulos SQLite", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Label("Leitura por livro e capítulo", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Label("Pesquisa textual", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Label("Favoritar versículos", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Label("Notas, destaques e Strong interativo", systemImage: "clock")
                }
            }
            .navigationTitle("Ajustes")
        }
    }
}
