import AppKit
import Carbon.HIToolbox
import ServiceManagement

// MARK: - Barra de menus

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let lidItem = NSMenuItem(title: "Não suspender ao fechar a tampa", action: #selector(toggleLid), keyEquivalent: "")
    private let loginItem = NSMenuItem(title: "Abrir ao iniciar sessão", action: #selector(toggleLogin), keyEquivalent: "")
    private let clipboardItem = NSMenuItem(title: "Área de transferência", action: nil, keyEquivalent: "")
    private let clipboard = ClipboardHistory(limit: 20)
    private var clipboardHotKey: HotKey?
    private let launcher = Launcher()
    private var launcherHotKey: HotKey?
    private var screenshotHotKey: HotKey?
    private let usageItem = NSMenuItem(title: "Consumo", action: nil, keyEquivalent: "")
    private let usageMenu = NSMenu()
    private let displayItem = NSMenuItem(title: "Monitor", action: nil, keyEquivalent: "")
    private let claudeWatcher = ClaudeWatcher()
    private let clawd = ClawdOverlay()
    private let clawdItem = NSMenuItem(title: "Clawd avisa quando o Claude te espera", action: #selector(toggleClawd),
                                       keyEquivalent: "")
    private var lastWaits: [ClaudeWait] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu()
        menu.delegate = self

        let searchItem = NSMenuItem(title: "Buscar…", action: #selector(showLauncher), keyEquivalent: " ")
        searchItem.keyEquivalentModifierMask = .option
        searchItem.target = self
        menu.addItem(searchItem)
        menu.addItem(.separator())

        lidItem.target = self
        menu.addItem(lidItem)
        menu.addItem(displayItem)

        menu.addItem(.separator())
        menu.addItem(clipboardItem)
        let emojiItem = NSMenuItem(title: "Emojis e símbolos…", action: #selector(showEmojiPicker), keyEquivalent: " ")
        emojiItem.keyEquivalentModifierMask = [.control, .command]
        emojiItem.target = self
        emojiItem.toolTip = "Atalho do macOS: Control + Command + Espaço (⌃⌘Espaço)"
        menu.addItem(emojiItem)
        let printItem = NSMenuItem(title: "Print copiado como arquivo", action: #selector(takePrint), keyEquivalent: "4")
        printItem.keyEquivalentModifierMask = .option
        printItem.target = self
        printItem.toolTip = "Seleciona uma área e copia como arquivo (cola no WhatsApp Web do Safari)"
        menu.addItem(printItem)
        usageMenu.delegate = self
        usageItem.submenu = usageMenu
        menu.addItem(usageItem)

        menu.addItem(.separator())
        clawdItem.target = self
        menu.addItem(clawdItem)
        let clawdTestItem = NSMenuItem(title: "Testar o Clawd", action: nil, keyEquivalent: "")
        let clawdTestMenu = NSMenu()
        for (index, preview) in ClawdOverlay.previews.enumerated() {
            let item = NSMenuItem(title: preview.title, action: #selector(previewClawd), keyEquivalent: "")
            item.target = self
            item.tag = index
            clawdTestMenu.addItem(item)
        }
        clawdTestItem.submenu = clawdTestMenu
        menu.addItem(clawdTestItem)
        let clawdResetItem = NSMenuItem(title: "Devolver o Clawd ao canto", action: #selector(resetClawd), keyEquivalent: "")
        clawdResetItem.target = self
        clawdResetItem.toolTip = "Arraste o Clawd ou o balão para mudar de lugar"
        menu.addItem(clawdResetItem)

        menu.addItem(.separator())
        loginItem.target = self
        menu.addItem(loginItem)
        let quitItem = NSMenuItem(title: "Sair", action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu

        clipboard.start()
        clipboardHotKey = HotKey(keyCode: kVK_ANSI_V, modifiers: controlKey | cmdKey, id: 1) { [weak self] in
            self?.showClipboardPopup()
        }

        launcher.commands = { [weak self] in self?.launcherCommands() ?? [] }
        launcherHotKey = HotKey(keyCode: kVK_Space, modifiers: optionKey, id: 2) { [weak self] in
            self?.launcher.toggle()
        }

        // ⌥4: print de área copiado como arquivo (cola no WhatsApp Web do Safari)
        screenshotHotKey = HotKey(keyCode: kVK_ANSI_4, modifiers: optionKey, id: 3) {
            Screenshot.captureToClipboardAsFile()
        }

        claudeWatcher.onChange = { [weak self] waits in
            self?.lastWaits = waits
            self?.clawd.update(waits)
        }
        claudeWatcher.start()

        refresh()
    }

    @objc private func toggleClawd() {
        ClawdOverlay.enabled.toggle()
        clawd.update(lastWaits)
        refresh()
    }

    @objc private func previewClawd(_ sender: NSMenuItem) {
        clawd.preview(sender.tag)
    }

    @objc private func resetClawd() {
        clawd.resetPosition()
    }

    /// O que o Café oferece na busca (⌥ Espaço), além de apps e projetos.
    private func launcherCommands() -> [LauncherItem] {
        let awake = Power.sleepDisabled
        let commands = [
            LauncherItem(id: "cafe:lid", title: "Não suspender ao fechar a tampa",
                         subtitle: awake ? "Café · ligado" : "Café · desligado",
                         icon: LauncherItem.symbol(awake ? "cup.and.saucer.fill" : "cup.and.saucer"),
                         keywords: ["tampa", "suspender", "acordado", "lid", "sleep"]) { [weak self] in
                self?.toggleLid()
            },
            LauncherItem(id: "cafe:clipboard", title: "Área de transferência", subtitle: "Café · ⌃⌘V",
                         icon: LauncherItem.symbol("doc.on.clipboard"),
                         keywords: ["clipboard", "historico", "copiados"]) { [weak self] in
                self?.showClipboardPopup()
            },
            LauncherItem(id: "cafe:print", title: "Print copiado como arquivo", subtitle: "Café · ⌥4",
                         icon: LauncherItem.symbol("camera.viewfinder"),
                         keywords: ["print", "screenshot", "captura", "tela", "whatsapp"]) {
                Screenshot.captureToClipboardAsFile()
            },
            LauncherItem(id: "cafe:emoji", title: "Emojis e símbolos", subtitle: "macOS · ⌃⌘Espaço",
                         icon: LauncherItem.symbol("face.smiling"),
                         keywords: ["emoji", "emojis", "simbolos", "caracteres", "carinhas"]) { [weak self] in
                self?.showEmojiPicker()
            },
            LauncherItem(id: "cafe:usage", title: "Consumo do Mac", subtitle: "Café · CPU, memória, energia",
                         icon: LauncherItem.symbol("gauge.with.dots.needle.67percent"),
                         keywords: ["cpu", "memoria", "ram", "energia", "bateria", "temperatura", "processos"]) { [weak self] in
                self?.showUsagePopup()
            },
            LauncherItem(id: "cafe:quit", title: "Sair do Café", subtitle: "Café",
                         icon: LauncherItem.symbol("power"), keywords: ["quit", "fechar"]) {
                NSApp.terminate(nil)
            },
        ]

        // Atalhos de resolução de cada monitor externo
        let displays = ExternalDisplay.connected.flatMap { display -> [LauncherItem] in
            let current = display.current
            return display.presets.map { mode in
                let isCurrent = current.map { mode.same(as: $0) } ?? false
                return LauncherItem(id: "cafe:display:\(display.id):\(mode.title)", title: "Monitor: \(mode.title)",
                                    subtitle: "Café · \(display.name)\(isCurrent ? " · atual" : "")",
                                    icon: LauncherItem.symbol("display"),
                                    keywords: ["monitor", "resolucao", "tela", "hz", "taxa", mode.ratio,
                                               "\(mode.hz)hz", display.name]) { [weak self] in
                    self?.applyDisplayMode(mode, on: display)
                }
            }
        }

        // Itens copiados também aparecem na busca; Enter copia de novo
        let copied = clipboard.items.enumerated().map { index, text in
            LauncherItem(id: "clip:\(index)", title: Self.preview(text), subtitle: "Copiado",
                         icon: LauncherItem.symbol("doc.on.doc"), keywords: [text]) { [weak self] in
                self?.clipboard.copy(text)
            }
        }
        return commands + displays + copied
    }

    // MARK: Monitor

    /// O que vai em cada item de modo do menu.
    private struct DisplayChoice {
        let display: ExternalDisplay
        let mode: DisplayMode
    }

    /// Submenu "Monitor": atalhos por monitor externo, todos os modos e os Ajustes. Some sem monitor.
    private func refreshDisplayMenu() {
        let displays = ExternalDisplay.connected
        displayItem.isHidden = displays.isEmpty
        guard !displays.isEmpty else {
            displayItem.submenu = nil
            return
        }

        if displays.count == 1, let current = displays[0].current {
            displayItem.title = "Monitor   \(current.width)×\(current.height) · \(current.hz) Hz"
        } else {
            displayItem.title = "Monitores"
        }

        let menu = NSMenu()
        for (index, display) in displays.enumerated() {
            if index > 0 { menu.addItem(.separator()) }
            menu.addItem(.sectionHeader(title: display.name))
            let current = display.current
            for mode in display.presets {
                menu.addItem(displayModeItem(mode, on: display, current: current))
            }

            let allItem = NSMenuItem(title: "Todas as resoluções", action: nil, keyEquivalent: "")
            let allMenu = NSMenu()
            for mode in display.menuModes {
                allMenu.addItem(displayModeItem(mode, on: display, current: current))
            }
            allItem.submenu = allMenu
            menu.addItem(allItem)
        }

        menu.addItem(.separator())
        let settingsItem = NSMenuItem(title: "Ajustes de Monitores…", action: #selector(openDisplaySettings),
                                      keyEquivalent: "")
        settingsItem.target = self
        menu.addItem(settingsItem)
        displayItem.submenu = menu
    }

    private func displayModeItem(_ mode: DisplayMode, on display: ExternalDisplay, current: DisplayMode?) -> NSMenuItem {
        let item = NSMenuItem(title: mode.title, action: #selector(displayModeClicked), keyEquivalent: "")
        item.target = self
        item.representedObject = DisplayChoice(display: display, mode: mode)
        item.state = current.map { mode.same(as: $0) } == true ? .on : .off
        item.toolTip = ExternalDisplay.hint(for: mode)
        return item
    }

    @objc private func displayModeClicked(_ sender: NSMenuItem) {
        guard let choice = sender.representedObject as? DisplayChoice else { return }
        applyDisplayMode(choice.mode, on: choice.display)
    }

    private func applyDisplayMode(_ mode: DisplayMode, on display: ExternalDisplay) {
        if !display.apply(mode) {
            showAlert("Não consegui mudar o monitor",
                      "\(display.name) recusou \(mode.title). Tente outro modo ou use os Ajustes de Monitores.")
        }
        refresh()
    }

    @objc private func openDisplaySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Displays-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func showLauncher() {
        launcher.show()
    }

    @objc private func takePrint() {
        Screenshot.captureToClipboardAsFile()
    }

    @objc private func showEmojiPicker() {
        NSApp.orderFrontCharacterPalette(nil)
    }

    func menuWillOpen(_ menu: NSMenu) {
        if menu === usageMenu {
            measureUsage(into: usageMenu)
        } else {
            refresh()
        }
    }

    // MARK: Consumo

    /// Mede em segundo plano (~1,5 s) e preenche o menu quando termina, mesmo com ele aberto.
    private func measureUsage(into menu: NSMenu) {
        menu.removeAllItems()
        let waiting = NSMenuItem(title: "Medindo…", action: nil, keyEquivalent: "")
        waiting.isEnabled = false
        menu.addItem(waiting)

        DispatchQueue.global(qos: .userInitiated).async {
            let apps = SystemMonitor.sample()
            let battery = SystemMonitor.batteryDescription
            DispatchQueue.main.async {
                self.fillUsage(menu, apps: apps, battery: battery)
            }
        }
    }

    private func fillUsage(_ menu: NSMenu, apps: [AppUsage], battery: String?) {
        menu.removeAllItems()
        var status = "Temperatura: \(SystemMonitor.thermalDescription)"
        if let battery {
            status += "   ·   Bateria \(battery)"
        }
        let statusItem = NSMenuItem(title: status, action: nil, keyEquivalent: "")
        statusItem.isEnabled = false
        menu.addItem(statusItem)

        let sections: [(title: String, value: (AppUsage) -> Double, label: (AppUsage) -> String)] = [
            ("Mais CPU", { $0.cpu }, { String(format: "%.0f%%", $0.cpu) }),
            ("Mais memória", { $0.memoryMB }, { Self.formatMemory($0.memoryMB) }),
            ("Mais energia", { $0.energy }, { String(format: "%.0f", $0.energy) }),
        ]
        for section in sections {
            menu.addItem(.separator())
            menu.addItem(.sectionHeader(title: section.title))
            for app in apps.sorted(by: { section.value($0) > section.value($1) }).prefix(5) {
                let item = NSMenuItem(title: "\(section.label(app))   \(app.name)",
                                      action: #selector(usageClicked), keyEquivalent: "")
                item.target = self
                item.representedObject = app.bundleURL
                let icon = app.icon.copy() as? NSImage
                icon?.size = NSSize(width: 16, height: 16)
                item.image = icon
                item.toolTip = app.bundleURL == nil ? "Processo do sistema" : "Clique para encerrar \(app.name)"
                menu.addItem(item)
            }
        }

        menu.addItem(.separator())
        let monitorItem = NSMenuItem(title: "Abrir Monitor de Atividade", action: #selector(openActivityMonitor),
                                     keyEquivalent: "")
        monitorItem.target = self
        menu.addItem(monitorItem)
    }

    private static func formatMemory(_ megabytes: Double) -> String {
        megabytes >= 1024 ? String(format: "%.1f GB", megabytes / 1024) : String(format: "%.0f MB", megabytes)
    }

    /// Abre o consumo onde está o mouse (pela busca).
    private func showUsagePopup() {
        let menu = NSMenu()
        measureUsage(into: menu)
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    /// Apps: pergunta e encerra (como ⌘Q). Processos do sistema: abre o Monitor de Atividade.
    @objc private func usageClicked(_ sender: NSMenuItem) {
        guard let bundleURL = sender.representedObject as? URL else {
            openActivityMonitor()
            return
        }
        let running = NSWorkspace.shared.runningApplications.filter { $0.bundleURL == bundleURL }
        guard let name = running.first?.localizedName else { return }

        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Encerrar \(name)?"
        alert.informativeText = "O app fecha normalmente, como no ⌘Q, e pode pedir para salvar o que estiver aberto."
        alert.addButton(withTitle: "Encerrar")
        alert.addButton(withTitle: "Cancelar")
        if alert.runModal() == .alertFirstButtonReturn {
            running.forEach { $0.terminate() }
        }
    }

    @objc private func openActivityMonitor() {
        NSWorkspace.shared.openApplication(
            at: URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"),
            configuration: .init())
    }

    /// Ao sair, volta ao padrão para o Mac não ficar acordado sem o ícone avisando.
    func applicationWillTerminate(_ notification: Notification) {
        if Power.sleepDisabled {
            Power.setSleepDisabled(false)
        }
    }

    private func refresh() {
        let awake = Power.sleepDisabled
        lidItem.state = awake ? .on : .off
        clawdItem.state = ClawdOverlay.enabled ? .on : .off
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
        clipboardItem.submenu = clipboardMenu()
        refreshDisplayMenu()
        usageItem.title = SystemMonitor.isHot ? "Consumo   🌡 quente" : "Consumo"

        let image = NSImage(systemSymbolName: awake ? "cup.and.saucer.fill" : "cup.and.saucer",
                            accessibilityDescription: "Café")
        image?.isTemplate = true
        statusItem.button?.image = image
        statusItem.button?.toolTip = awake ? "Café: não suspende ao fechar a tampa" : "Café"
    }

    /// Lista do histórico; os 9 primeiros têm atalho 1–9 quando o menu está aberto.
    private func clipboardMenu() -> NSMenu {
        let menu = NSMenu()
        if clipboard.items.isEmpty {
            let empty = NSMenuItem(title: "Nada copiado ainda", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
            return menu
        }

        for (index, text) in clipboard.items.enumerated() {
            let key = index < 9 ? String(index + 1) : ""
            let item = NSMenuItem(title: Self.preview(text), action: #selector(copyFromHistory), keyEquivalent: key)
            item.keyEquivalentModifierMask = []
            item.target = self
            item.representedObject = text
            item.toolTip = String(text.prefix(500))
            menu.addItem(item)
        }

        menu.addItem(.separator())
        let clearItem = NSMenuItem(title: "Limpar histórico", action: #selector(clearClipboard), keyEquivalent: "")
        clearItem.target = self
        menu.addItem(clearItem)
        return menu
    }

    private static func preview(_ text: String) -> String {
        let lines = text.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: .newlines)
        let line = lines.first ?? ""
        if line.count > 60 {
            return String(line.prefix(60)) + "…"
        }
        return lines.count > 1 ? line + " ⏎…" : line
    }

    /// Abre o histórico onde está o mouse (atalho ⌃⌘V).
    private func showClipboardPopup() {
        clipboardMenu().popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    @objc private func copyFromHistory(_ sender: NSMenuItem) {
        guard let text = sender.representedObject as? String else { return }
        clipboard.copy(text)
    }

    @objc private func clearClipboard() {
        clipboard.clear()
    }

    @objc private func toggleLid() {
        let target = !Power.sleepDisabled
        if !Power.hasPermission {
            guard askToInstallPermission() else {
                refresh()
                return
            }
            if let error = Power.installPermission() {
                showAlert("Não consegui instalar a permissão", error)
                refresh()
                return
            }
        }
        if !Power.setSleepDisabled(target) {
            showAlert("Não consegui mudar a suspensão",
                      "O comando pmset falhou. Tente de novo ou reinstale a permissão apagando \(Power.sudoersFile).")
        }
        refresh()
    }

    private func askToInstallPermission() -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Permitir que o Café controle a suspensão?"
        alert.informativeText = """
            Impedir a suspensão ao fechar a tampa exige privilégio de administrador. \
            O Café vai pedir tua senha uma única vez para liberar só os comandos \
            "pmset -a disablesleep 0/1", sem senha, em \(Power.sudoersFile).
            """
        alert.addButton(withTitle: "Permitir")
        alert.addButton(withTitle: "Cancelar")
        return alert.runModal() == .alertFirstButtonReturn
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            showAlert("Não consegui mudar o início automático", error.localizedDescription)
        }
        refresh()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    private func showAlert(_ title: String, _ message: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.runModal()
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
