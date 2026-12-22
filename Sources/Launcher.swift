import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Algo que aparece na busca: um app, um projeto, um comando do Café ou um item copiado.
struct LauncherItem: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let icon: NSImage
    var keywords: [String] = []
    let action: () -> Void

    static func symbol(_ name: String) -> NSImage {
        let image = NSImage(systemSymbolName: name, accessibilityDescription: nil) ?? NSImage()
        image.isTemplate = true
        return image
    }
}

// MARK: - Busca

/// Pontuação e ordenação, sem UI, para dar para testar isolado.
enum LauncherSearch {
    static func normalize(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    /// Quanto maior, melhor. nil = não combina.
    static func score(query: String, text: String) -> Int? {
        let q = normalize(query)
        let t = normalize(text)
        guard !q.isEmpty else { return nil }

        if t == q { return 1000 }
        if t.hasPrefix(q) { return 900 - min(t.count, 100) }

        let words = t.split { !$0.isLetter && !$0.isNumber }
        if words.contains(where: { $0.hasPrefix(q) }) { return 700 }
        if String(words.compactMap(\.first)).hasPrefix(q) { return 600 } // "vsc" → Visual Studio Code
        if t.contains(q) { return 500 }

        // Letras na ordem, com buracos ("sfri" → Safari). Só em textos curtos, senão tudo combina.
        guard t.count <= 60 else { return nil }
        var gaps = 0
        var index = t.startIndex
        for char in q {
            guard let found = t[index...].firstIndex(of: char) else { return nil }
            gaps += t.distance(from: index, to: found)
            index = t.index(after: found)
        }
        return max(100, 300 - gaps * 5)
    }

    /// Sem busca, mostra os mais usados. Com busca, ordena pela pontuação + bônus de uso.
    static func rank(_ items: [LauncherItem], query: String, usage: [String: Int]) -> [LauncherItem] {
        let q = query.trimmingCharacters(in: .whitespaces)
        if q.isEmpty {
            return Array(items
                .filter { usage[$0.id, default: 0] > 0 }
                .sorted { usage[$0.id, default: 0] > usage[$1.id, default: 0] }
                .prefix(8))
        }

        let scored: [(item: LauncherItem, score: Int)] = items.compactMap { item in
            guard let best = ([item.title] + item.keywords).compactMap({ score(query: q, text: $0) }).max()
            else { return nil }
            return (item, best + min(usage[item.id, default: 0] * 15, 150))
        }
        return Array(scored
            .sorted { $0.score != $1.score ? $0.score > $1.score : $0.item.title < $1.item.title }
            .prefix(30)
            .map(\.item))
    }
}

// MARK: - Fontes

enum AppCatalog {
    private static let folders = [
        "/Applications",
        "/Applications/Utilities",
        "/System/Applications",
        "/System/Applications/Utilities",
        NSHomeDirectory() + "/Applications",
    ]
    private static let extras = ["/System/Library/CoreServices/Finder.app"]
    private static var iconCache: [String: NSImage] = [:]

    static func items() -> [LauncherItem] {
        let fileManager = FileManager.default
        var paths = extras
        for folder in folders {
            let names = (try? fileManager.contentsOfDirectory(atPath: folder)) ?? []
            paths += names.filter { $0.hasSuffix(".app") }.map { "\(folder)/\($0)" }
        }

        var seen = Set<String>()
        return paths.compactMap { path in
            // Nome traduzido ("Ajustes do Sistema"); o nome do arquivo vira palavra-chave ("System Settings")
            let title = fileManager.displayName(atPath: path).replacingOccurrences(of: ".app", with: "")
            let fileName = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
            guard seen.insert(title).inserted else { return nil }
            return LauncherItem(id: "app:\(path)", title: title, subtitle: "Aplicativo", icon: icon(path),
                                keywords: fileName == title ? [] : [fileName]) {
                NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: .init())
            }
        }
    }

    static func icon(_ path: String) -> NSImage {
        if let cached = iconCache[path] { return cached }
        let image = NSWorkspace.shared.icon(forFile: path)
        image.size = NSSize(width: 32, height: 32)
        iconCache[path] = image
        return image
    }
}

/// Pastas de ~/Documents/Desenvolvimento, abertas no VS Code.
enum ProjectCatalog {
    static let root = NSHomeDirectory() + "/Documents/Desenvolvimento"

    static func items() -> [LauncherItem] {
        guard let vscode = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.microsoft.VSCode")
        else { return [] }
        let fileManager = FileManager.default
        let names = (try? fileManager.contentsOfDirectory(atPath: root)) ?? []

        return names.sorted().compactMap { name in
            let path = "\(root)/\(name)"
            var isDirectory: ObjCBool = false
            guard !name.hasPrefix("."), fileManager.fileExists(atPath: path, isDirectory: &isDirectory),
                  isDirectory.boolValue
            else { return nil }
            return LauncherItem(id: "project:\(path)", title: name, subtitle: "Projeto · VS Code",
                                icon: AppCatalog.icon(vscode.path), keywords: ["projeto"]) {
                NSWorkspace.shared.open([URL(fileURLWithPath: path)], withApplicationAt: vscode,
                                        configuration: .init())
            }
        }
    }
}

// MARK: - Estado

final class LauncherModel: ObservableObject {
    @Published var query = "" {
        didSet { update() }
    }
    @Published private(set) var results: [LauncherItem] = []
    @Published var selection = 0

    var onRun: (LauncherItem) -> Void = { _ in }
    private var items: [LauncherItem] = []
    private static let usageKey = "launcherUsage"
    private var usage = UserDefaults.standard.dictionary(forKey: usageKey) as? [String: Int] ?? [:]

    func reset(items: [LauncherItem]) {
        self.items = items
        query = ""
    }

    func move(_ delta: Int) {
        guard !results.isEmpty else { return }
        selection = (selection + delta + results.count) % results.count
    }

    func runSelected() {
        guard results.indices.contains(selection) else { return }
        let item = results[selection]
        // Itens copiados mudam o tempo todo; não entram no ranking de uso
        if !item.id.hasPrefix("clip:") {
            usage[item.id, default: 0] += 1
            UserDefaults.standard.set(usage, forKey: Self.usageKey)
        }
        onRun(item)
    }

    private func update() {
        results = LauncherSearch.rank(items, query: query, usage: usage)
        selection = 0
    }
}

// MARK: - Interface

struct LauncherView: View {
    @ObservedObject var model: LauncherModel
    @FocusState private var focused: Bool

    static let accent = Color(red: 0.851, green: 0.467, blue: 0.341) // #d97757, o laranja do tema Claude
    private static let rowHeight: CGFloat = 46

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField("Buscar apps, projetos e comandos…", text: $model.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 22))
                    .focused($focused)
                Image(systemName: "cup.and.saucer.fill")
                    .foregroundStyle(Self.accent)
            }
            .padding(.horizontal, 18)
            .frame(height: 58)

            if !model.results.isEmpty {
                Divider()
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 2) {
                            ForEach(Array(model.results.enumerated()), id: \.element.id) { index, item in
                                LauncherRow(item: item, selected: index == model.selection)
                                    .id(item.id)
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        model.selection = index
                                        model.runSelected()
                                    }
                            }
                        }
                        .padding(6)
                    }
                    .frame(height: min(CGFloat(model.results.count) * Self.rowHeight + 12, 8 * Self.rowHeight + 12))
                    .onChange(of: model.selection) { _, selection in
                        if model.results.indices.contains(selection) {
                            proxy.scrollTo(model.results[selection].id)
                        }
                    }
                }
            }
        }
        .frame(width: 640)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.primary.opacity(0.08)))
        .shadow(color: .black.opacity(0.35), radius: 24, y: 10)
        .padding(30) // espaço para a sombra dentro da janela transparente
        .frame(maxHeight: .infinity, alignment: .top)
        .onAppear {
            DispatchQueue.main.async { focused = true }
        }
    }
}

struct LauncherRow: View {
    let item: LauncherItem
    let selected: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(nsImage: item.icon)
                .renderingMode(item.icon.isTemplate ? .template : .original)
                .resizable()
                .scaledToFit()
                .padding(item.icon.isTemplate ? 4 : 0)
                .frame(width: 28, height: 28)
            Text(item.title)
                .font(.system(size: 15))
                .lineLimit(1)
            Spacer()
            Text(item.subtitle)
                .font(.system(size: 12))
                .foregroundStyle(selected ? Color.white.opacity(0.85) : Color.secondary)
        }
        .foregroundStyle(selected ? Color.white : Color.primary)
        .padding(.horizontal, 12)
        .frame(height: 44)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(selected ? LauncherView.accent : Color.clear))
    }
}

// MARK: - Janela

/// Painel que recebe teclado sem ativar o Café, igual ao Spotlight: o app da frente continua na frente.
final class LauncherPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

final class Launcher: NSObject, NSWindowDelegate {
    /// Comandos do próprio Café, montados na hora para refletir o estado atual.
    var commands: () -> [LauncherItem] = { [] }

    private let panel = LauncherPanel(contentRect: NSRect(x: 0, y: 0, width: 700, height: 560),
                                      styleMask: [.borderless, .nonactivatingPanel],
                                      backing: .buffered, defer: true)
    private let model = LauncherModel()
    private var keyMonitor: Any?

    override init() {
        super.init()
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.delegate = self
        model.onRun = { [weak self] item in
            self?.hide()
            item.action()
        }
    }

    func toggle() {
        panel.isVisible ? hide() : show()
    }

    func show() {
        model.reset(items: commands() + ProjectCatalog.items() + AppCatalog.items())
        // View nova a cada abertura para o campo de busca ganhar o foco de novo
        panel.contentView = NSHostingView(rootView: LauncherView(model: model))

        let mouseScreen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }
        if let frame = (mouseScreen ?? NSScreen.main)?.visibleFrame {
            let size = panel.frame.size
            let top = frame.maxY - frame.height * 0.18 + 30 // caixa a ~18% do topo; 30 = margem da sombra
            panel.setFrameOrigin(NSPoint(x: frame.midX - size.width / 2, y: top - size.height))
        }

        panel.makeKeyAndOrderFront(nil)
        if keyMonitor == nil {
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                self?.handleKey(event) ?? event
            }
        }
    }

    func hide() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
        }
        keyMonitor = nil
        panel.orderOut(nil)
    }

    func windowDidResignKey(_ notification: Notification) {
        hide()
    }

    private func handleKey(_ event: NSEvent) -> NSEvent? {
        guard panel.isKeyWindow else { return event }
        switch Int(event.keyCode) {
        case kVK_DownArrow:
            model.move(1)
        case kVK_UpArrow:
            model.move(-1)
        case kVK_Escape:
            hide()
        case kVK_Return, kVK_ANSI_KeypadEnter:
            model.runSelected()
        default:
            return event
        }
        return nil
    }
}
