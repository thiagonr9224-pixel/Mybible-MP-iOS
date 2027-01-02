import SwiftUI
import CoreText

/// Subconjunto usado do formato .theme.json do MyBible. Campos ausentes são ignorados.
struct ThemeColor: Decodable {
    let dayColorString: String?
    let nightColorString: String?

    func color(_ scheme: ColorScheme) -> Color? {
        Color(myBibleHex: scheme == .dark ? nightColorString : dayColorString)
    }
}

struct ThemeTextStyle: Decodable {
    let dayAndNightColor: ThemeColor?
    let fontName: String?
    let textSize: Double?
    let isBold: Bool?
    let isItalic: Bool?
    let isUnderlined: Bool?
}

struct ThemeSurface: Decodable {
    let backgroundColor: ThemeColor?
    let foregroundColor: ThemeColor?
}

struct ThemeBibleText: Decodable {
    let backgroundColor: ThemeColor?
    let verseTextStyle: ThemeTextStyle?
    let verseNumberTextStyle: ThemeTextStyle?
    let wordsOfJesusTextStyle: ThemeTextStyle?
    let verseSpacing: Double?
    let linesSpacing: Double?
    let horizontalMargins: Double?
}

struct ThemeWindows: Decodable {
    let mainWindowControls: ThemeSurface?
    let interfacePanel: ThemeSurface?
}

struct AppTheme: Decodable {
    let bibleTextAppearance: ThemeBibleText
    let ancillaryWindowsAppearance: ThemeWindows?
}

extension Color {
    /// Aceita "#RRGGBB" e "#AARRGGBB" (formato Android).
    init?(myBibleHex: String?) {
        guard let raw = myBibleHex?.replacingOccurrences(of: "#", with: ""),
              raw.count == 6 || raw.count == 8,
              let value = UInt64(raw, radix: 16) else { return nil }
        let alpha = raw.count == 8 ? Double((value >> 24) & 0xFF) / 255 : 1
        self.init(.sRGB,
                  red: Double((value >> 16) & 0xFF) / 255,
                  green: Double((value >> 8) & 0xFF) / 255,
                  blue: Double(value & 0xFF) / 255,
                  opacity: alpha)
    }
}

enum AppearanceMode: String, CaseIterable, Identifiable {
    case automatic = "Automático"
    case day = "Dia"
    case night = "Noite"
    case sepia = "Sépia"
    var id: String { rawValue }
}

/// Família tipográfica escolhida pelo usuário (sobrepõe a do tema).
enum ReadingFont: String, CaseIterable, Identifiable {
    case theme = "Do tema"
    case system = "Padrão do iOS"
    case serif = "Serifada"
    case rounded = "Arredondada"
    case monospaced = "Monoespaçada"
    case tahoma = "Tahoma"
    var id: String { rawValue }
}

@MainActor
final class ThemeStore: ObservableObject {
    static let suffix = ".theme.json"

    @Published private(set) var names: [String] = []
    @Published private(set) var current: AppTheme?
    @Published var selectedName: String {
        didSet {
            UserDefaults.standard.set(selectedName, forKey: "themeName")
            loadCurrent()
        }
    }
    @Published var appearance: AppearanceMode {
        didSet { UserDefaults.standard.set(appearance.rawValue, forKey: "appearanceMode") }
    }
    @Published var textSizeAdjustment: Double {
        didSet { UserDefaults.standard.set(textSizeAdjustment, forKey: "textSizeAdjustment") }
    }
    @Published var readingFont: ReadingFont {
        didSet { UserDefaults.standard.set(readingFont.rawValue, forKey: "readingFont") }
    }
    /// Espaçamento extra entre linhas do versículo, em pontos.
    @Published var lineSpacingAdjustment: Double {
        didSet { UserDefaults.standard.set(lineSpacingAdjustment, forKey: "lineSpacingAdjustment") }
    }
    /// Espaçamento extra entre versículos, em pontos.
    @Published var verseSpacingAdjustment: Double {
        didSet { UserDefaults.standard.set(verseSpacingAdjustment, forKey: "verseSpacingAdjustment") }
    }
    /// Margem horizontal extra da leitura, em pontos.
    @Published var marginAdjustment: Double {
        didSet { UserDefaults.standard.set(marginAdjustment, forKey: "marginAdjustment") }
    }
    /// Sublinha as palavras com número de Strong para poder tocar nelas.
    @Published var showStrongLinks: Bool {
        didSet { UserDefaults.standard.set(showStrongLinks, forKey: "showStrongLinks") }
    }

    private var files: [String: URL] = [:]

    init() {
        let defaults = UserDefaults.standard
        selectedName = defaults.string(forKey: "themeName") ?? ""
        appearance = AppearanceMode(rawValue: defaults.string(forKey: "appearanceMode") ?? "") ?? .automatic
        textSizeAdjustment = defaults.object(forKey: "textSizeAdjustment") as? Double ?? 3
        readingFont = ReadingFont(rawValue: defaults.string(forKey: "readingFont") ?? "") ?? .theme
        lineSpacingAdjustment = defaults.object(forKey: "lineSpacingAdjustment") as? Double ?? 4
        verseSpacingAdjustment = defaults.object(forKey: "verseSpacingAdjustment") as? Double ?? 0
        marginAdjustment = defaults.object(forKey: "marginAdjustment") as? Double ?? 0
        showStrongLinks = defaults.object(forKey: "showStrongLinks") as? Bool ?? true
        for font in Bundle.main.urls(forResourcesWithExtension: "ttf", subdirectory: nil) ?? [] {
            CTFontManagerRegisterFontsForURL(font as CFURL, .process, nil)
        }
        reload()
    }

    var preferredScheme: ColorScheme? {
        switch appearance {
        case .automatic: return nil
        case .day, .sepia: return .light
        case .night: return .dark
        }
    }

    private var folder: URL {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let folder = documents.appendingPathComponent("Themes", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// Temas embutidos no app e temas importados (os importados têm prioridade).
    func reload() {
        let bundled = Bundle.main.urls(forResourcesWithExtension: "json", subdirectory: nil) ?? []
        let imported = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        files = [:]
        for url in bundled + imported where url.lastPathComponent.lowercased().hasSuffix(Self.suffix) {
            files[String(url.lastPathComponent.dropLast(Self.suffix.count))] = url
        }
        names = files.keys.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        loadCurrent()
    }

    private func loadCurrent() {
        current = files[selectedName].flatMap { try? Self.decode($0) }
    }

    private static func decode(_ url: URL) throws -> AppTheme {
        try JSONDecoder().decode(AppTheme.self, from: Data(contentsOf: url))
    }

    /// Valida, copia e seleciona um tema.
    func install(from url: URL) throws {
        _ = try Self.decode(url)
        var name = url.lastPathComponent
        if name.lowercased().hasSuffix(Self.suffix) {
            name = String(name.dropLast(Self.suffix.count))
        } else {
            name = url.deletingPathExtension().lastPathComponent
        }
        let destination = folder.appendingPathComponent(name + Self.suffix)
        if FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.removeItem(at: destination)
        }
        try FileManager.default.copyItem(at: url, to: destination)
        reload()
        selectedName = name
    }

    // MARK: - Aplicação do tema

    var isSepia: Bool { appearance == .sepia }

    func background(_ scheme: ColorScheme) -> Color {
        if isSepia { return Color(.sRGB, red: 0.957, green: 0.925, blue: 0.847, opacity: 1) }
        return current?.bibleTextAppearance.backgroundColor?.color(scheme) ?? Color(.systemBackground)
    }

    /// Tamanho usado nos textos de comentários/dicionários/devocionais.
    var studyFontSize: Double { 15 + textSizeAdjustment }

    /// Espaçamento entre linhas: o tema traz um multiplicador (~1,0).
    var lineSpacing: Double {
        let multiplier = current?.bibleTextAppearance.linesSpacing ?? 1
        return max(0, (multiplier - 1) * 20) + lineSpacingAdjustment
    }

    var verseSpacing: Double {
        8 + (current?.bibleTextAppearance.verseSpacing ?? 7) + verseSpacingAdjustment
    }

    var horizontalMargin: Double {
        16 + (current?.bibleTextAppearance.horizontalMargins ?? 0) + marginAdjustment
    }

    func font(_ style: ThemeTextStyle?, fallbackSize: Double) -> Font {
        let size = (style?.textSize ?? fallbackSize) + textSizeAdjustment
        let name = style?.fontName ?? ""
        var font: Font
        switch readingFont {
        case .system: font = .system(size: size)
        case .serif: font = .system(size: size, design: .serif)
        case .rounded: font = .system(size: size, design: .rounded)
        case .monospaced: font = .system(size: size, design: .monospaced)
        case .tahoma: font = .custom("Tahoma", size: size)
        case .theme:
            font = themeFont(name: name, size: size)
        }
        if style?.isBold == true { font = font.bold() }
        if style?.isItalic == true { font = font.italic() }
        return font
    }

    private func themeFont(name: String, size: Double) -> Font {
        if name == "Tahoma" {
            return .custom("Tahoma", size: size)
        } else if name.contains("Mono") {
            return .system(size: size, design: .monospaced)
        } else if name.contains("Serif") && !name.contains("Sans Serif") {
            return .system(size: size, design: .serif)
        } else {
            return .system(size: size)
        }
    }

    /// Texto do versículo: colore as palavras de Jesus (<J>...</J>), remove
    /// notas de rodapé (<f>...</f>) e transforma a palavra anterior a cada
    /// marcador <S>número</S> num link tocável `strong://...` (o número em
    /// si não aparece no texto corrido).
    func verseText(_ raw: String, scheme: ColorScheme) -> AttributedString {
        let bible = current?.bibleTextAppearance
        var result = AttributedString()
        var isJesus = false
        var isFootnote = false
        var strongCode: String?

        func appendText(_ text: String) {
            guard !text.isEmpty, !isFootnote, strongCode == nil else { return }
            var part = AttributedString(BibleTextFormatter.plainText(text))
            let style = isJesus ? bible?.wordsOfJesusTextStyle : bible?.verseTextStyle
            part.font = font(style, fallbackSize: 15)
            if isSepia {
                part.foregroundColor = isJesus
                    ? Color(.sRGB, red: 0.55, green: 0.13, blue: 0.05, opacity: 1)
                    : Color(.sRGB, red: 0.23, green: 0.18, blue: 0.12, opacity: 1)
            } else if current != nil {
                part.foregroundColor = style?.dayAndNightColor?.color(scheme) ?? Color.primary
            }
            if style?.isUnderlined == true { part.underlineStyle = Text.LineStyle.single }
            result.append(part)
        }

        func markStrongWord(code: String) {
            guard showStrongLinks,
                  code.range(of: "^[GHgh]?[0-9]+$", options: .regularExpression) != nil,
                  let url = URL(string: "strong://\(code.uppercased())") else { return }
            // A palavra ligada ao número é a última palavra já escrita.
            let plain = String(result.characters)
            guard let match = plain.range(of: "[\\p{L}\\p{N}'-]+(?=[^\\p{L}\\p{N}'-]*$)",
                                          options: .regularExpression) else { return }
            let startOffset = plain.distance(from: plain.startIndex, to: match.lowerBound)
            let endOffset = plain.distance(from: plain.startIndex, to: match.upperBound)
            let start = result.index(result.startIndex, offsetByCharacters: startOffset)
            let end = result.index(result.startIndex, offsetByCharacters: endOffset)
            result[start..<end].link = url
            result[start..<end].underlineStyle = Text.LineStyle(pattern: .dot, color: nil)
        }

        let nsRaw = raw as NSString
        let tagPattern = "<[^>]+>"
        guard let regex = try? NSRegularExpression(pattern: tagPattern) else {
            appendText(raw)
            return result
        }
        var cursor = 0
        for match in regex.matches(in: raw, range: NSRange(location: 0, length: nsRaw.length)) {
            if match.range.location > cursor {
                let text = nsRaw.substring(with: NSRange(location: cursor,
                                                         length: match.range.location - cursor))
                if strongCode != nil {
                    strongCode = text.trimmingCharacters(in: .whitespaces)
                } else {
                    appendText(text)
                }
            }
            let tag = nsRaw.substring(with: match.range)
                .trimmingCharacters(in: CharacterSet(charactersIn: "<>"))
                .trimmingCharacters(in: .whitespaces)
                .lowercased()
            switch tag {
            case "j": isJesus = true
            case "/j": isJesus = false
            case "f": isFootnote = true
            case "/f": isFootnote = false
            case "s": strongCode = ""
            case "/s":
                if let code = strongCode, !code.isEmpty { markStrongWord(code: code) }
                strongCode = nil
            case "br", "br/", "p", "/p": appendText(" ")
            default: break
            }
            cursor = match.range.location + match.range.length
        }
        if cursor < nsRaw.length {
            appendText(nsRaw.substring(from: cursor))
        }
        return result
    }
}
