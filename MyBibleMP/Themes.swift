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

    private var files: [String: URL] = [:]

    init() {
        let defaults = UserDefaults.standard
        selectedName = defaults.string(forKey: "themeName") ?? ""
        appearance = AppearanceMode(rawValue: defaults.string(forKey: "appearanceMode") ?? "") ?? .automatic
        textSizeAdjustment = defaults.object(forKey: "textSizeAdjustment") as? Double ?? 3
        for font in Bundle.main.urls(forResourcesWithExtension: "ttf", subdirectory: nil) ?? [] {
            CTFontManagerRegisterFontsForURL(font as CFURL, .process, nil)
        }
        reload()
    }

    var preferredScheme: ColorScheme? {
        switch appearance {
        case .automatic: return nil
        case .day: return .light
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

    func background(_ scheme: ColorScheme) -> Color {
        current?.bibleTextAppearance.backgroundColor?.color(scheme) ?? Color(.systemBackground)
    }

    func font(_ style: ThemeTextStyle?, fallbackSize: Double) -> Font {
        let size = (style?.textSize ?? fallbackSize) + textSizeAdjustment
        let name = style?.fontName ?? ""
        var font: Font
        if name == "Tahoma" {
            font = .custom("Tahoma", size: size)
        } else if name.contains("Mono") {
            font = .system(size: size, design: .monospaced)
        } else if name.contains("Serif") && !name.contains("Sans Serif") {
            font = .system(size: size, design: .serif)
        } else {
            font = .system(size: size)
        }
        if style?.isBold == true { font = font.bold() }
        if style?.isItalic == true { font = font.italic() }
        return font
    }

    /// Texto do versículo, colorindo as palavras de Jesus (marcação <J>...</J>).
    func verseText(_ raw: String, scheme: ColorScheme) -> AttributedString {
        let bible = current?.bibleTextAppearance
        var result = AttributedString()
        var isJesus = false
        let marked = raw.replacingOccurrences(of: "<J>", with: "\u{1}J")
            .replacingOccurrences(of: "</J>", with: "\u{1}N")
        for (index, piece) in marked.components(separatedBy: "\u{1}").enumerated() {
            var text = piece
            if index > 0 {
                isJesus = piece.hasPrefix("J")
                text = String(piece.dropFirst())
            }
            var part = AttributedString(BibleTextFormatter.plainText(text))
            let style = isJesus ? bible?.wordsOfJesusTextStyle : bible?.verseTextStyle
            if current != nil {
                part.font = font(style, fallbackSize: 15)
                part.foregroundColor = style?.dayAndNightColor?.color(scheme) ?? Color.primary
                if style?.isUnderlined == true { part.underlineStyle = Text.LineStyle.single }
            }
            result.append(part)
        }
        return result
    }
}
