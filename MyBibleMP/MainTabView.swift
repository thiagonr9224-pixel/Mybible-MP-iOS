import SwiftUI
import UniformTypeIdentifiers

/// Estado compartilhado da referência bíblica entre o leitor e o painel auxiliar.
@MainActor

struct MainTabView: View {
    @EnvironmentObject private var store: BibleLibraryStore
    @StateObject private var reference = BibleReferenceStore()
    @State private var selectedTab = 1

    var body: some View {
        TabView(selection: $selectedTab) {
            LibraryView()
                .tabItem { Label("Bíblias", systemImage: "books.vertical") }
                .tag(0)
            ReaderView()
                .tabItem { Label("Leitura", systemImage: "book") }
                .tag(1)
            SearchView()
                .tabItem { Label("Pesquisa", systemImage: "magnifyingglass") }
                .tag(2)
            SavedItemsView()
                .tabItem { Label("Salvos", systemImage: "bookmark") }
                .tag(3)
            SettingsView()
                .tabItem { Label("Ajustes", systemImage: "gearshape") }
                .tag(4)
        }
        .onChange(of: reference.navigationCount) { _, _ in
            // Link B:, busca, nota, destaque ou histórico: abre na Leitura.
            selectedTab = 1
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
    @EnvironmentObject private var userData: UserDataStore
    @Environment(\.colorScheme) private var colorScheme
    @State private var books: [BibleBook] = []
    @State private var selectedBookNumber: Int?
    @State private var chapter = 1
    @State private var verses: [BibleVerse] = []
    @State private var chapterCount = 1
    @State private var loadError: String?
    @State private var strongCode: StrongCode?
    @State private var noteVerse: BibleVerse?
    @State private var scrollTarget: Int?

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
                            ScrollViewReader { proxy in
                                ScrollView {
                                    VStack(alignment: .leading, spacing: themes.verseSpacing) {
                                        ForEach(verses) { verse in
                                            verseRow(verse, module: module)
                                                .id(verse.verse)
                                        }
                                    }
                                    .padding(.horizontal, themes.horizontalMargin)
                                    .padding(.vertical)
                                }
                                .background(themes.background(colorScheme))
                                .onChange(of: scrollTarget) { _, target in
                                    guard let target else { return }
                                    withAnimation {
                                        proxy.scrollTo(target, anchor: .center)
                                    }
                                    scrollTarget = nil
                                }
                            }
                        }

                        Divider()
                        AuxiliaryPanelView()
                    }
                    .onAppear {
                        if books.isEmpty { loadBooks(for: module) }
                        handlePendingNavigation(module)
                    }
                    .onChange(of: store.activeModuleID) { _, _ in
                        if let module = store.activeModule {
                            loadBooks(for: module)
                            handlePendingNavigation(module)
                        }
                    }
                    .onChange(of: reference.navigationCount) { _, _ in
                        handlePendingNavigation(module)
                    }
                    .sheet(item: $strongCode) { StrongDetailView(code: $0) }
                    .sheet(item: $noteVerse) { verse in
                        NoteEditorView(module: module, bookName: selectedBook?.shortName ?? "",
                                       verse: verse)
                    }
                    .environment(\.openURL, OpenURLAction { url in
                        // Palavra com Strong tocada no texto do versículo.
                        if let code = StrongCode.parse(link: url.absoluteString,
                                                       bookNumber: selectedBookNumber) {
                            strongCode = code
                            return .handled
                        }
                        return .discarded
                    })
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
    private func verseRow(_ verse: BibleVerse, module: BibleModule) -> some View {
        let key = VerseKey(moduleID: module.id, bookNumber: verse.bookNumber,
                           chapter: verse.chapter, verse: verse.verse)
        let highlight = userData.highlight(for: key)
        let hasNote = userData.note(for: key) != nil
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("\(verse.verse)")
                .font(numberFont)
                .foregroundStyle(numberColor)
                .frame(minWidth: 22, alignment: .trailing)

            Text(themes.verseText(verse.text, scheme: colorScheme))
                .lineSpacing(themes.lineSpacing)
                .textSelection(.enabled)

            Spacer(minLength: 0)

            if hasNote {
                Button { noteVerse = verse } label: {
                    Image(systemName: "note.text")
                        .font(.caption)
                        .foregroundStyle(.tint)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Ver nota do versículo \(verse.verse)")
            }

            Button {
                store.toggleFavorite(verse, module: module,
                                     bookName: selectedBook?.shortName ?? "")
            } label: {
                Image(systemName: store.isFavorite(verse, module: module) ? "bookmark.fill" : "bookmark")
                    .font(.caption)
                    .foregroundStyle(.tint)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(highlight.map { $0.color.color.opacity(0.35) } ?? Color.clear,
                    in: RoundedRectangle(cornerRadius: 6))
        .overlay {
            if reference.bookNumber == verse.bookNumber,
               reference.chapter == verse.chapter,
               reference.verse == verse.verse {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(Color.accentColor.opacity(0.6), lineWidth: 1)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            reference.selectVerse(verse.verse)
        }
        .contextMenu {
            Button {
                noteVerse = verse
            } label: {
                Label(hasNote ? "Editar nota" : "Adicionar nota", systemImage: "note.text")
            }
            Menu {
                ForEach(HighlightColor.allCases) { color in
                    Button {
                        userData.setHighlight(key: key, moduleTitle: module.title,
                                              bookName: selectedBook?.shortName ?? "",
                                              verseText: verse.text, color: color)
                    } label: {
                        Label(color.rawValue,
                              systemImage: highlight?.color == color ? "checkmark.circle.fill" : "circle.fill")
                    }
                }
                if highlight != nil {
                    Button(role: .destructive) {
                        userData.setHighlight(key: key, moduleTitle: module.title,
                                              bookName: selectedBook?.shortName ?? "",
                                              verseText: verse.text, color: nil)
                    } label: {
                        Label("Remover destaque", systemImage: "eraser")
                    }
                }
            } label: {
                Label("Destacar", systemImage: "highlighter")
            }
            Button {
                store.toggleFavorite(verse, module: module,
                                     bookName: selectedBook?.shortName ?? "")
            } label: {
                Label(store.isFavorite(verse, module: module) ? "Desfavoritar" : "Favoritar",
                      systemImage: "bookmark")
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

    /// Abre o destino pedido por um link B:, busca, nota, destaque ou histórico.
    private func handlePendingNavigation(_ module: BibleModule) {
        guard let target = reference.pendingNavigation else { return }
        if books.isEmpty {
            books = (try? BibleDatabase.books(in: module)) ?? []
        }
        guard let book = books.first(where: { $0.bookNumber == target.bookNumber }) else {
            reference.consumeNavigation()
            store.errorMessage = "Este livro não existe no módulo ativo (\(module.title))."
            return
        }
        selectedBookNumber = book.bookNumber
        chapter = target.chapter
        loadChapter(module, verse: target.verse)
        reference.consumeNavigation()
        if let verse = target.verse {
            // Espera o capítulo renderizar antes de rolar até o versículo.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                scrollTarget = verse
            }
        }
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

    private func loadChapter(_ module: BibleModule, verse: Int? = nil) {
        guard let selectedBookNumber, let book = selectedBook else { return }
        do {
            chapterCount = try BibleDatabase.chapterCount(
                module: module,
                bookNumber: selectedBookNumber
            )
            chapter = min(max(chapter, 1), chapterCount)
            reference.select(bookNumber: book.bookNumber, name: book.shortName,
                             chapter: chapter, verse: verse)
            verses = try BibleDatabase.verses(
                module: module,
                bookNumber: selectedBookNumber,
                chapter: chapter
            )
            loadError = nil
            userData.recordVisit(module: module, book: book, chapter: chapter, verse: verse)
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

/// Editor de nota de um versículo.
struct NoteEditorView: View {
    let module: BibleModule
    let bookName: String
    let verse: BibleVerse
    @EnvironmentObject private var userData: UserDataStore
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    private var key: VerseKey {
        VerseKey(moduleID: module.id, bookNumber: verse.bookNumber,
                 chapter: verse.chapter, verse: verse.verse)
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                Text("\(bookName) \(verse.chapter):\(verse.verse)")
                    .font(.headline)
                Text(BibleTextFormatter.plainText(verse.text))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                TextEditor(text: $text)
                    .frame(minHeight: 160)
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.quaternary))
                Spacer()
            }
            .padding()
            .navigationTitle("Nota")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancelar") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Salvar") {
                        userData.saveNote(key: key, moduleTitle: module.title,
                                          bookName: bookName, text: text)
                        dismiss()
                    }
                }
                if userData.note(for: key) != nil {
                    ToolbarItem(placement: .bottomBar) {
                        Button("Excluir nota", role: .destructive) {
                            userData.deleteNote(key: key)
                            dismiss()
                        }
                    }
                }
            }
            .onAppear {
                text = userData.note(for: key)?.text ?? ""
            }
        }
    }
}

struct SearchView: View {
    @EnvironmentObject private var store: BibleLibraryStore
    @EnvironmentObject private var reference: BibleReferenceStore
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
                        Button {
                            reference.open(bookNumber: result.book.bookNumber,
                                           chapter: result.chapter, verse: result.verse)
                        } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("\(result.book.shortName) \(result.chapter):\(result.verse)")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tint)
                            Text(BibleTextFormatter.plainText(result.text))
                                .font(.body)
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(.leading)
                        }
                        .padding(.vertical, 3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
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
    @EnvironmentObject private var reference: BibleReferenceStore
    @EnvironmentObject private var userData: UserDataStore

    private var isEmpty: Bool {
        store.favorites.isEmpty && userData.notes.isEmpty
            && userData.highlights.isEmpty && userData.history.isEmpty
    }

    var body: some View {
        NavigationStack {
            Group {
                if isEmpty {
                    ContentUnavailableView(
                        "Nada salvo ainda",
                        systemImage: "bookmark",
                        description: Text("Durante a leitura, toque no marcador para favoritar e segure um versículo para adicionar nota ou destaque.")
                    )
                } else {
                    List {
                        if !store.favorites.isEmpty {
                            Section("Favoritos") {
                                ForEach(store.favorites) { favorite in
                                    Button {
                                        if let target = favorite.linkTarget {
                                            reference.open(target)
                                        }
                                    } label: {
                                        savedRow(title: "\(favorite.bookName) \(favorite.chapter):\(favorite.verse)",
                                                 text: BibleTextFormatter.plainText(favorite.text),
                                                 detail: favorite.moduleTitle)
                                    }
                                    .buttonStyle(.plain)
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

                        if !userData.notes.isEmpty {
                            Section("Notas") {
                                ForEach(userData.notes) { note in
                                    Button {
                                        reference.open(bookNumber: note.key.bookNumber,
                                                       chapter: note.key.chapter,
                                                       verse: note.key.verse)
                                    } label: {
                                        savedRow(title: "\(note.bookName) \(note.key.chapter):\(note.key.verse)",
                                                 text: note.text,
                                                 detail: note.moduleTitle)
                                    }
                                    .buttonStyle(.plain)
                                    .swipeActions {
                                        Button(role: .destructive) {
                                            userData.deleteNote(key: note.key)
                                        } label: {
                                            Label("Excluir", systemImage: "trash")
                                        }
                                    }
                                }
                            }
                        }

                        if !userData.highlights.isEmpty {
                            Section("Destaques") {
                                ForEach(userData.highlights) { highlight in
                                    Button {
                                        reference.open(bookNumber: highlight.key.bookNumber,
                                                       chapter: highlight.key.chapter,
                                                       verse: highlight.key.verse)
                                    } label: {
                                        HStack(spacing: 10) {
                                            Circle()
                                                .fill(highlight.color.color)
                                                .frame(width: 12, height: 12)
                                            savedRow(title: "\(highlight.bookName) \(highlight.key.chapter):\(highlight.key.verse)",
                                                     text: BibleTextFormatter.plainText(highlight.verseText),
                                                     detail: highlight.moduleTitle)
                                        }
                                    }
                                    .buttonStyle(.plain)
                                    .swipeActions {
                                        Button(role: .destructive) {
                                            userData.setHighlight(key: highlight.key,
                                                                  moduleTitle: highlight.moduleTitle,
                                                                  bookName: highlight.bookName,
                                                                  verseText: highlight.verseText,
                                                                  color: nil)
                                        } label: {
                                            Label("Remover", systemImage: "trash")
                                        }
                                    }
                                }
                            }
                        }

                        if !userData.history.isEmpty {
                            Section {
                                ForEach(userData.history) { entry in
                                    Button {
                                        reference.open(bookNumber: entry.bookNumber,
                                                       chapter: entry.chapter,
                                                       verse: entry.verse)
                                    } label: {
                                        savedRow(title: entry.verse.map {
                                                     "\(entry.bookName) \(entry.chapter):\($0)"
                                                 } ?? "\(entry.bookName) \(entry.chapter)",
                                                 text: entry.moduleTitle,
                                                 detail: entry.visitedAt.formatted(date: .abbreviated,
                                                                                   time: .shortened))
                                    }
                                    .buttonStyle(.plain)
                                }
                            } header: {
                                HStack {
                                    Text("Histórico de leitura")
                                    Spacer()
                                    Button("Limpar") { userData.clearHistory() }
                                        .font(.caption)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Salvos")
        }
    }

    private func savedRow(title: String, text: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tint)
            Text(text)
                .foregroundStyle(.primary)
                .multilineTextAlignment(.leading)
            Text(detail)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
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
