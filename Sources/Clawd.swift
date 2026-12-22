import AppKit

// MARK: - Clawd: avisa quando uma sessão do Claude Code está te esperando
//
// Quem grava: extras/claude-espera.sh, copiado para ~/.claude/hooks (hooks do Claude Code em ~/.claude/settings.json)
// cria ~/.claude/state/esperando/<session_id>.json quando a sessão termina o turno, pede
// permissão ou faz pergunta, e apaga quando ela volta a trabalhar.
// Quem mostra: este arquivo. Some sozinho quando você abre a sessão no app Claude
// (lastFocusedAt do metadado do app passa a hora da espera) ou quando está olhando para ela.

struct ClaudeWait: Equatable {
    let file: URL
    let sessionId: String
    let kind: String
    let detail: String
    let title: String
    let since: Date

    var reason: String {
        switch kind {
        case "permissao": return "pede permissão" + (detail.isEmpty ? "" : " (\(detail))")
        case "pergunta": return "tem uma pergunta"
        case "erro": return "parou com erro"
        default: return "terminou e te espera"
        }
    }

    var age: String {
        let s = Int(Date().timeIntervalSince(since))
        if s < 60 { return "agora" }
        if s < 3600 { return "há \(s / 60) min" }
        return "há \(s / 3600) h \(s % 3600 / 60) min"
    }
}

final class ClaudeWatcher {
    static let stateDir = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".claude/state/esperando")
    static let sessionsDir = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Claude/claude-code-sessions")
    static let claudeBundleId = "com.anthropic.claudefordesktop"
    static let maxAge: TimeInterval = 12 * 3600

    var onChange: (([ClaudeWait]) -> Void)?
    private var timer: Timer?
    private var current: [ClaudeWait] = []

    func start() {
        try? FileManager.default.createDirectory(at: Self.stateDir, withIntermediateDirectories: true)
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.scan() }
        scan()
    }

    private static func json(_ url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    /// Metadado do app Claude para cada sessão do Claude Code (cliSessionId → arquivo lido).
    private static func sessionMeta() -> [String: [String: Any]] {
        var result: [String: [String: Any]] = [:]
        guard let walker = FileManager.default.enumerator(at: sessionsDir, includingPropertiesForKeys: nil) else {
            return result
        }
        for case let url as URL in walker where url.lastPathComponent.hasPrefix("local_") && url.pathExtension == "json" {
            if let meta = json(url), let cli = meta["cliSessionId"] as? String {
                result[cli] = meta
            }
        }
        return result
    }

    private func scan() {
        let fm = FileManager.default
        let files = ((try? fm.contentsOfDirectory(at: Self.stateDir, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "json" }
        var waits: [ClaudeWait] = []

        if !files.isEmpty {
            let metas = Self.sessionMeta()
            let claudeInFront = NSWorkspace.shared.frontmostApplication?.bundleIdentifier == Self.claudeBundleId
            // Sessão aberta no app agora = a focada por último.
            let openSession = metas.max { focus($0.value) < focus($1.value) }?.key

            for file in files {
                guard let entry = Self.json(file), let sid = entry["session_id"] as? String,
                      let ts = entry["ts"] as? Double else {
                    try? fm.removeItem(at: file)
                    continue
                }
                let since = Date(timeIntervalSince1970: ts)
                let meta = metas[sid]
                let seen = meta.map { focus($0) >= ts } ?? false
                let looking = claudeInFront && openSession == sid
                let archived = meta?["isArchived"] as? Bool ?? false
                if seen || looking || archived || Date().timeIntervalSince(since) > Self.maxAge {
                    try? fm.removeItem(at: file)
                    continue
                }
                var title = entry["titulo"] as? String ?? ""
                if let fresh = meta?["title"] as? String, !fresh.isEmpty { title = fresh }
                if title.isEmpty { title = URL(fileURLWithPath: entry["cwd"] as? String ?? "").lastPathComponent }
                waits.append(ClaudeWait(file: file, sessionId: sid, kind: entry["tipo"] as? String ?? "",
                                        detail: entry["detalhe"] as? String ?? "", title: title, since: since))
            }
        }

        waits.sort { $0.since < $1.since }
        if waits != current {
            current = waits
            onChange?(waits)
        }
    }

    /// lastFocusedAt do app vem em milissegundos.
    private func focus(_ meta: [String: Any]) -> Double {
        (meta["lastFocusedAt"] as? Double ?? 0) / 1000
    }
}

// MARK: - O bonequinho

class ClawdView: NSView {
    static let orange = NSColor(srgbRed: 0.85, green: 0.47, blue: 0.34, alpha: 1)
    static let px: CGFloat = 7
    // # corpo, o olho; duas posições de perna para andar.
    static let body = [
        "  ##########  ",
        "  ##o####o##  ",
        "####o####o####",
        "##############",
        "  ##########  ",
        "  ##########  ",
    ]
    static let legs = [["   # #  # #   ", "   # #  # #   "],
                       ["  #  #  #  #  ", "  #  #  #  #  "]]
    static var size: NSSize { NSSize(width: CGFloat(body[0].count) * px, height: CGFloat(body.count + 2) * px) }

    var step = 0
    var blinking = false

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let rows = Self.body + Self.legs[step % 2]
        for (y, row) in rows.enumerated() {
            for (x, ch) in row.enumerated() where ch != " " {
                let isEye = ch == "o" && !(blinking && y == 1)
                (isEye ? NSColor.black : Self.orange).setFill()
                NSRect(x: CGFloat(x) * Self.px, y: CGFloat(y) * Self.px, width: Self.px, height: Self.px).fill()
            }
        }
    }
}

/// Balão com o texto e um × para dispensar.
final class BubbleView: NSView {
    var text = NSAttributedString()
    var onClose: (() -> Void)?
    var onOpen: (() -> Void)?
    static let pad: CGFloat = 12
    static let maxTextWidth: CGFloat = 300

    override var isFlipped: Bool { true }

    var closeRect: NSRect { NSRect(x: bounds.maxX - 22, y: 6, width: 16, height: 16) }

    static func size(for text: NSAttributedString) -> NSSize {
        let r = text.boundingRect(with: NSSize(width: maxTextWidth, height: 400),
                                  options: [.usesLineFragmentOrigin, .usesFontLeading])
        return NSSize(width: ceil(r.width) + pad * 2 + 14, height: ceil(r.height) + pad * 2)
    }

    override func draw(_ dirtyRect: NSRect) {
        let box = bounds.insetBy(dx: 1, dy: 1)
        let path = NSBezierPath(roundedRect: box, xRadius: 12, yRadius: 12)
        NSColor.windowBackgroundColor.setFill()
        path.fill()
        ClawdView.orange.setStroke()
        path.lineWidth = 2
        path.stroke()
        text.draw(with: NSRect(x: Self.pad, y: Self.pad, width: bounds.width - Self.pad * 2 - 14,
                               height: bounds.height - Self.pad * 2),
                  options: [.usesLineFragmentOrigin, .usesFontLeading])
        let x = NSAttributedString(string: "×", attributes: [
            .font: NSFont.systemFont(ofSize: 15, weight: .medium), .foregroundColor: NSColor.secondaryLabelColor])
        x.draw(at: NSPoint(x: closeRect.minX + 3, y: closeRect.minY - 2))
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        closeRect.insetBy(dx: -4, dy: -4).contains(p) ? onClose?() : onOpen?()
    }
}

final class ClickableClawd: ClawdView {
    var onOpen: (() -> Void)?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { onOpen?() }
}

// MARK: - Janela no canto da tela

final class ClawdOverlay {
    private let panel: NSPanel
    private let clawd = ClickableClawd()
    private let bubble = BubbleView()
    private var animation: Timer?
    private var tick = 0
    private var visible = false
    private var dismissed: [String: Date] = [:]   // sessão → espera dispensada com o ×
    private var shown: [ClaudeWait] = []

    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "clawdEnabled") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "clawdEnabled") }
    }

    init() {
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.contentView = NSView()
        panel.contentView?.addSubview(bubble)
        panel.contentView?.addSubview(clawd)
        clawd.onOpen = { [weak self] in self?.openClaude() }
        bubble.onOpen = { [weak self] in self?.openClaude() }
        bubble.onClose = { [weak self] in self?.dismiss() }
    }

    func update(_ waits: [ClaudeWait]) {
        dismissed = dismissed.filter { sid, since in waits.contains { $0.sessionId == sid && $0.since == since } }
        let pending = waits.filter { dismissed[$0.sessionId] != $0.since }
        shown = pending
        guard Self.enabled, !pending.isEmpty else { return hide() }
        layout(text: Self.message(pending))
        if !visible { enter() }
    }

    private static func message(_ waits: [ClaudeWait]) -> NSAttributedString {
        let bold: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13, weight: .semibold),
                                                   .foregroundColor: NSColor.labelColor]
        let normal: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12),
                                                     .foregroundColor: NSColor.secondaryLabelColor]
        let s = NSMutableAttributedString()
        func short(_ t: String) -> String { t.count > 42 ? String(t.prefix(42)) + "…" : t }
        if waits.count == 1, let w = waits.first {
            s.append(NSAttributedString(string: short(w.title) + "\n", attributes: bold))
            s.append(NSAttributedString(string: "\(w.reason) · \(w.age)", attributes: normal))
        } else {
            s.append(NSAttributedString(string: "\(waits.count) sessões te esperando", attributes: bold))
            for w in waits.prefix(4) {
                s.append(NSAttributedString(string: "\n• \(short(w.title)) — \(w.reason)", attributes: normal))
            }
            if waits.count > 4 {
                s.append(NSAttributedString(string: "\n…e mais \(waits.count - 4)", attributes: normal))
            }
        }
        return s
    }

    private func layout(text: NSAttributedString) {
        bubble.text = text
        let b = BubbleView.size(for: text)
        let c = ClawdView.size
        let gap: CGFloat = 8, bob: CGFloat = 6
        let size = NSSize(width: b.width + gap + c.width, height: max(b.height, c.height) + bob)
        bubble.frame = NSRect(x: 0, y: size.height - b.height, width: b.width, height: b.height)
        clawd.frame = NSRect(x: b.width + gap, y: size.height - c.height - bob, width: c.width, height: c.height)
        bubble.needsDisplay = true
        panel.setContentSize(size)
        panel.contentView?.frame = NSRect(origin: .zero, size: size)
        if visible { panel.setFrameOrigin(restingOrigin(size)) }
    }

    private func restingOrigin(_ size: NSSize) -> NSPoint {
        let area = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        return NSPoint(x: area.maxX - size.width - 16, y: area.minY + 16)
    }

    /// Entra andando pela direita.
    private func enter() {
        visible = true
        let size = panel.frame.size
        let end = restingOrigin(size)
        panel.setFrameOrigin(NSPoint(x: end.x + size.width + 40, y: end.y))
        panel.alphaValue = 1
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.9
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrameOrigin(end)
        }
        tick = 0
        animation?.invalidate()
        animation = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in self?.animate() }
    }

    private func animate() {
        tick += 1
        // Anda ao entrar, depois só balança de vez em quando e pisca.
        if tick < 7 || tick % 40 < 4 { clawd.step += 1 }
        clawd.blinking = tick % 25 == 0
        let up: CGFloat = (tick / 3) % 2 == 0 ? 0 : 3
        var f = clawd.frame
        f.origin.y = panel.frame.height - ClawdView.size.height - 3 - up
        clawd.frame = f
        clawd.needsDisplay = true
        if tick % 20 == 0 { layout(text: Self.message(shown)) }   // atualiza o "há X min"
    }

    private func hide() {
        guard visible else { return }
        visible = false
        animation?.invalidate()
        animation = nil
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.25
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            guard let self, !self.visible else { return }
            self.panel.orderOut(nil)
        })
    }

    private func dismiss() {
        for w in shown { dismissed[w.sessionId] = w.since }
        hide()
    }

    private func openClaude() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: ClaudeWatcher.claudeBundleId) {
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
        }
        dismiss()
    }

    /// Para testar sem depender de uma sessão real.
    func preview() {
        let w = ClaudeWait(file: URL(fileURLWithPath: "/dev/null"), sessionId: "preview", kind: "terminou",
                           detail: "", title: "Teste do Clawd", since: Date())
        shown = [w]
        layout(text: Self.message([w]))
        if !visible { enter() }
    }
}
