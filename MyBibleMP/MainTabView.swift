import SwiftUI
import UniformTypeIdentifiers

/// Estado compartilhado da referência bíblica entre o leitor e o painel auxiliar.
@MainActor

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
                if store.modules.isEmpty && store.studyModules.isEmpty {
                    ContentUnavailableView {
                        Label("Sua biblioteca está vazia", systemImage: "books.vertical")
                    } description: {
                        Text("Importe um módulo MyBible (.SQLite3) para começar a leitura.")
                    } actions: {
                        Button("Importar módulo") { showingImporter = true }
                            .buttonStyle(ProminentActionButtonStyle())
                    }
                } else {
                    List {
                        Section("Bíblias") {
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
                        ForEach(ModuleKind.allCases) { kind in
                            let items = store.studyModules.filter { $0.kind == kind }
                            if !items.isEmpty {
                                Section(kind.title) {
                                    ForEach(items) { module in
                                        Button {
                                            store.selectStudyModule(module)
                                        } label: {
                                            HStack {
                                                Label(module.title, systemImage: kind.symbol)
                                                    .foregroundStyle(.primary)
                                                Spacer()
                                                if store.activeStudyModule(kind)?.id == module.id {
                                                    Image(systemName: "checkmark.circle.fill")
                                                        .foregroundStyle(.tint)
                                                }
                                            }
                                        }
                                        .swipeActions {
                                            Button(role: .destructive) {
                                                store.removeStudyModule(module)
                                            } label: {
                                                Label("Remover", systemImage: "trash")
                                            }
                                        }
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
    @EnvironmentObject private var themes: ThemeStore
    @Environment(\.colorScheme) private var colorScheme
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
                                VStack(alignment: .leading,
                                       spacing: themes.current?.bibleTextAppearance.verseSpacing.map { 8 + $0 } ?? 15) {
                                    ForEach(verses) { verse in
                                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                                            Text("\(verse.verse)")
                                                .font(numberFont)
                                                .foregroundStyle(numberColor)
                                                .frame(minWidth: 22, alignment: .trailing)

                                            Text(themes.verseText(verse.text, scheme: colorScheme))
                                                .font(themes.font(themes.current?.bibleTextAppearance.verseTextStyle,
                                                                  fallbackSize: 15))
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
                            .background(themes.background(colorScheme))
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
        .themedSurface(themes.current?.ancillaryWindowsAppearance?.mainWindowControls)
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

    private var numberFont: Font {
        guard let style = themes.current?.bibleTextAppearance.verseNumberTextStyle else {
            return .caption.weight(.bold)
        }
        return themes.font(style, fallbackSize: 11)
    }

    private var numberColor: Color {
        themes.current?.bibleTextAppearance.verseNumberTextStyle?
            .dayAndNightColor?.color(colorScheme) ?? .secondary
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


private struct ThemedSurface: ViewModifier {
    let surface: ThemeSurface?
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let foreground = surface?.foregroundColor?.color(colorScheme)
        let background = surface?.backgroundColor?.color(colorScheme)
        content
            .foregroundStyle(foreground ?? .primary)
            .background(background.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.bar))
    }
}

extension View {
    func themedSurface(_ surface: ThemeSurface?) -> some View {
        modifier(ThemedSurface(surface: surface))
    }
}
