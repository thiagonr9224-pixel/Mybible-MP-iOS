import SwiftUI
import WebKit

/// Exibe o HTML de um módulo. Âncoras internas funcionam; links `B:` (referência
/// bíblica) e `S:` (Strong) chamam os callbacks; links externos são bloqueados.
struct ModuleHTMLView: UIViewRepresentable {
    let html: String
    var onBibleLink: ((BibleLinkTarget) -> Void)?
    var onStrongLink: ((StrongCode) -> Void)?

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        context.coordinator.onBibleLink = onBibleLink
        context.coordinator.onStrongLink = onStrongLink
        guard context.coordinator.loaded != html else { return }
        context.coordinator.loaded = html
        view.loadHTMLString(html, baseURL: nil)
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var loaded: String?
        var onBibleLink: ((BibleLinkTarget) -> Void)?
        var onStrongLink: ((StrongCode) -> Void)?

        func webView(_ webView: WKWebView,
                     decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard let url = navigationAction.request.url else {
                decisionHandler(.cancel)
                return
            }
            // "about:" = o próprio HTML; "#âncora" = navegação interna da página.
            if url.scheme == "about" || url.absoluteString.hasPrefix("#") {
                decisionHandler(.allow)
                return
            }
            let raw = url.absoluteString
            if let target = BibleLinkTarget.parse(raw) {
                decisionHandler(.cancel)
                onBibleLink?(target)
            } else if let code = StrongCode.parse(link: raw) {
                decisionHandler(.cancel)
                onStrongLink?(code)
            } else {
                decisionHandler(.cancel)
            }
        }
    }
}

struct CommentaryDetailView: View {
    let module: StudyModule
    let entry: CommentaryEntry
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var reference: BibleReferenceStore
    @EnvironmentObject private var themes: ThemeStore
    @State private var strongCode: StrongCode?

    var body: some View {
        NavigationStack {
            ModuleHTMLView(
                html: StudyDatabase.page(module: module, body: entry.html,
                                         fontSize: themes.studyFontSize, sepia: themes.isSepia),
                onBibleLink: { target in
                    dismiss()
                    reference.open(target)
                },
                onStrongLink: { strongCode = $0 }
            )
            .sheet(item: $strongCode) { StrongDetailView(code: $0) }
                .navigationTitle(entry.label)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Fechar") { dismiss() } }
                }
        }
    }
}

struct DictionaryView: View {
    let module: StudyModule
    @Environment(\.dismiss) private var dismiss
    @State private var topics: [DictionaryTopic] = []
    @State private var query = ""
    @State private var loadError: String?

    private var filtered: [DictionaryTopic] {
        let key = StudyDatabase.searchKey(query.trimmingCharacters(in: .whitespacesAndNewlines))
        return key.isEmpty ? topics : topics.filter { $0.searchKey.contains(key) }
    }

    var body: some View {
        NavigationStack {
            Group {
                if let loadError {
                    ContentUnavailableView("Erro no dicionário",
                                           systemImage: "exclamationmark.triangle",
                                           description: Text(loadError))
                } else {
                    List(filtered) { topic in
                        NavigationLink(topic.topic) {
                            DefinitionView(module: module, topic: topic)
                        }
                    }
                }
            }
            .navigationTitle(module.title)
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "Buscar tópico")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Fechar") { dismiss() } }
            }
            .onAppear {
                guard topics.isEmpty else { return }
                do { topics = try StudyDatabase.topics(module: module) }
                catch { loadError = error.localizedDescription }
            }
        }
    }
}

private struct DefinitionView: View {
    let module: StudyModule
    let topic: DictionaryTopic
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var reference: BibleReferenceStore
    @EnvironmentObject private var themes: ThemeStore
    @State private var html = ""
    @State private var strongCode: StrongCode?

    var body: some View {
        ModuleHTMLView(
            html: html,
            onBibleLink: { target in
                dismiss()
                reference.open(target)
            },
            onStrongLink: { strongCode = $0 }
        )
        .sheet(item: $strongCode) { StrongDetailView(code: $0) }
            .navigationTitle(topic.topic)
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                do {
                    let body = try StudyDatabase.definition(module: module, topicID: topic.id)
                    html = StudyDatabase.page(module: module, body: body,
                                              fontSize: themes.studyFontSize, sepia: themes.isSepia)
                } catch { html = error.localizedDescription }
            }
    }
}

struct DevotionalView: View {
    let module: StudyModule
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var reference: BibleReferenceStore
    @EnvironmentObject private var themes: ThemeStore
    @State private var strongCode: StrongCode?
    @State private var day = 1
    @State private var lastDay = 1
    @State private var html = ""

    var body: some View {
        NavigationStack {
            ModuleHTMLView(
                html: html,
                onBibleLink: { target in
                    dismiss()
                    reference.open(target)
                },
                onStrongLink: { strongCode = $0 }
            )
            .sheet(item: $strongCode) { StrongDetailView(code: $0) }
                .navigationTitle("Dia \(day)")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Fechar") { dismiss() } }
                    ToolbarItemGroup(placement: .bottomBar) {
                        Button { show(day - 1) } label: { Image(systemName: "chevron.left") }
                            .disabled(day <= 1)
                        Spacer()
                        Button("Hoje") { show(StudyDatabase.today(lastDay: lastDay)) }
                        Spacer()
                        Button { show(day + 1) } label: { Image(systemName: "chevron.right") }
                            .disabled(day >= lastDay)
                    }
                }
                .onAppear {
                    lastDay = (try? StudyDatabase.lastDay(module: module)) ?? 1
                    show(StudyDatabase.today(lastDay: lastDay))
                }
        }
    }

    private func show(_ newDay: Int) {
        day = newDay
        do {
            let body = try StudyDatabase.devotion(module: module, day: newDay)
            html = StudyDatabase.page(module: module,
                                      body: body.isEmpty ? "Sem texto para este dia." : body,
                                      fontSize: themes.studyFontSize, sepia: themes.isSepia)
        } catch { html = error.localizedDescription }
    }
}

private enum StudySheet: Identifiable {
    case comment(StudyModule, CommentaryEntry)
    case dictionary(StudyModule)
    case devotional(StudyModule)

    var id: String {
        switch self {
        case .comment(let module, let entry): return "c-\(module.id)-\(entry.id)"
        case .dictionary(let module): return "d-\(module.id)"
        case .devotional(let module): return "v-\(module.id)"
        }
    }
}

struct AuxiliaryPanelView: View {
    @EnvironmentObject private var store: BibleLibraryStore
    @EnvironmentObject private var reference: BibleReferenceStore
    @EnvironmentObject private var themes: ThemeStore
    @State private var selection: ModuleKind = .commentary
    @State private var isExpanded = true
    @State private var comments: [CommentaryEntry] = []
    @State private var commentError: String?
    @State private var sheet: StudySheet?

    private var module: StudyModule? { store.activeStudyModule(selection) }

    private var commentKey: String {
        "\(store.activeStudyModule(.commentary)?.id ?? "")|\(reference.bookNumber ?? 0)|\(reference.chapter)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Painel de estudo")
                    .font(.headline)
                Spacer()
                Button {
                    withAnimation(.snappy) { isExpanded.toggle() }
                } label: {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.up")
                        .font(.subheadline.weight(.semibold))
                }
                .accessibilityLabel(isExpanded ? "Recolher painel" : "Expandir painel")
            }

            if isExpanded {
                Picker("Conteúdo auxiliar", selection: $selection) {
                    ForEach(ModuleKind.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)

                if let module {
                    moduleMenu(current: module)
                    content(module)
                } else {
                    Label("Importe um módulo deste tipo na aba Bíblias.", systemImage: selection.symbol)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
        .themedSurface(themes.current?.ancillaryWindowsAppearance?.interfacePanel)
        .onChange(of: commentKey, initial: true) { _, _ in loadComments() }
        .sheet(item: $sheet) { item in
            switch item {
            case .comment(let module, let entry): CommentaryDetailView(module: module, entry: entry)
            case .dictionary(let module): DictionaryView(module: module)
            case .devotional(let module): DevotionalView(module: module)
            }
        }
    }

    private func moduleMenu(current: StudyModule) -> some View {
        Menu {
            ForEach(store.studyModules.filter { $0.kind == selection }) { item in
                Button(item.title) { store.selectStudyModule(item) }
            }
        } label: {
            Label(current.title, systemImage: "chevron.up.chevron.down")
                .font(.caption)
                .lineLimit(1)
        }
    }

    @ViewBuilder
    private func content(_ module: StudyModule) -> some View {
        switch selection {
        case .commentary:
            if let commentError {
                Text(commentError).font(.caption).foregroundStyle(.red)
            } else if comments.isEmpty {
                Text("Sem comentários para \(reference.referenceText).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(comments) { entry in
                            Button { sheet = .comment(module, entry) } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(entry.label).font(.caption.weight(.semibold))
                                    Text(entry.preview)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(maxHeight: 150)
            }
        case .dictionary:
            Button("Abrir dicionário") { sheet = .dictionary(module) }
                .buttonStyle(ProminentActionButtonStyle())
        case .devotional:
            Button("Ler devocional de hoje") { sheet = .devotional(module) }
                .buttonStyle(ProminentActionButtonStyle())
        }
    }

    private func loadComments() {
        commentError = nil
        guard let module = store.activeStudyModule(.commentary), let book = reference.bookNumber else {
            comments = []
            return
        }
        do {
            comments = try StudyDatabase.comments(module: module, bookNumber: book, chapter: reference.chapter)
        } catch {
            comments = []
            commentError = error.localizedDescription
        }
    }
}
