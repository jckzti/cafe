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

    /// O que interessa do metadado que o app Claude guarda de cada sessão.
    private struct SessionMeta {
        let modified: Date
        let cliSessionId: String?
        let title: String
        let archived: Bool
        let focusedAt: Double   // segundos
    }

    private var metaCache: [URL: SessionMeta] = [:]

    /// Metadado por sessão do Claude Code. São centenas de arquivos e dezenas de MB, e isto roda
    /// a cada segundo: só relê os que mudaram.
    private func sessionMeta() -> [String: SessionMeta] {
        guard let walker = FileManager.default.enumerator(at: Self.sessionsDir,
                                                          includingPropertiesForKeys: [.contentModificationDateKey])
        else { return [:] }
        var fresh: [URL: SessionMeta] = [:]
        for case let url as URL in walker where url.lastPathComponent.hasPrefix("local_") && url.pathExtension == "json" {
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?
                .contentModificationDate ?? .distantPast
            if let cached = metaCache[url], cached.modified == modified {
                fresh[url] = cached
            } else if let meta = autoreleasepool(invoking: { Self.json(url) }) {
                fresh[url] = SessionMeta(modified: modified, cliSessionId: meta["cliSessionId"] as? String,
                                         title: meta["title"] as? String ?? "",
                                         archived: meta["isArchived"] as? Bool ?? false,
                                         focusedAt: (meta["lastFocusedAt"] as? Double ?? 0) / 1000)
            } else {
                fresh[url] = metaCache[url]   // pego no meio de uma gravação: tenta de novo depois
            }
        }
        metaCache = fresh
        return Dictionary(fresh.values.compactMap { meta in meta.cliSessionId.map { ($0, meta) } },
                          uniquingKeysWith: { $0.focusedAt >= $1.focusedAt ? $0 : $1 })
    }

    private func scan() {
        let fm = FileManager.default
        let files = ((try? fm.contentsOfDirectory(at: Self.stateDir, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "json" }
        var waits: [ClaudeWait] = []

        if !files.isEmpty {
            let metas = sessionMeta()
            let claudeInFront = NSWorkspace.shared.frontmostApplication?.bundleIdentifier == Self.claudeBundleId
            // Sessão aberta no app agora = a focada por último.
            let openSession = metas.max { $0.value.focusedAt < $1.value.focusedAt }?.key

            for file in files {
                guard let entry = Self.json(file), let sid = entry["session_id"] as? String,
                      let ts = entry["ts"] as? Double else {
                    try? fm.removeItem(at: file)
                    continue
                }
                let since = Date(timeIntervalSince1970: ts)
                let meta = metas[sid]
                let seen = meta.map { $0.focusedAt >= ts } ?? false
                let looking = claudeInFront && openSession == sid
                let archived = meta?.archived ?? false
                if seen || looking || archived || Date().timeIntervalSince(since) > Self.maxAge {
                    try? fm.removeItem(at: file)
                    continue
                }
                var title = entry["titulo"] as? String ?? ""
                if let fresh = meta?.title, !fresh.isEmpty { title = fresh }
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
}

// MARK: - Balão

/// Balão com o texto, um rabinho apontando para o Clawd e um × para dispensar.
final class BubbleView: DraggableView {
    var text = NSAttributedString() { didSet { needsDisplay = true } }
    var color = ClawdView.orange { didSet { needsDisplay = true } }
    /// O balão está à esquerda do Clawd (o rabinho sai pela direita).
    var onLeft = true { didSet { needsDisplay = true } }
    var tailY: CGFloat = 0 { didSet { if tailY != oldValue { needsDisplay = true } } }
    var onClose: (() -> Void)?
    var onOpen: (() -> Void)?

    static let margin: CGFloat = 12   // espaço transparente para a sombra
    private static let pad: CGFloat = 13
    private static let tail: CGFloat = 9
    private static let closeWidth: CGFloat = 20
    private static let maxTextWidth: CGFloat = 300

    override init(frame: NSRect) {
        super.init(frame: frame)
        onClick = { [weak self] p in
            guard let self else { return }
            closeRect.insetBy(dx: -5, dy: -5).contains(p) ? onClose?() : onOpen?()
        }
    }

    required init?(coder: NSCoder) { fatalError("só por código") }

    private var box: NSRect {
        var r = bounds.insetBy(dx: Self.margin, dy: Self.margin)
        r.size.width -= Self.tail
        if !onLeft { r.origin.x += Self.tail }
        return r
    }

    var closeRect: NSRect { NSRect(x: box.maxX - 25, y: box.minY + 9, width: 16, height: 16) }

    static func size(for text: NSAttributedString) -> NSSize {
        let r = text.boundingRect(with: NSSize(width: maxTextWidth, height: 400),
                                  options: [.usesLineFragmentOrigin, .usesFontLeading])
        return NSSize(width: ceil(r.width) + (pad + margin) * 2 + closeWidth + tail,
                      height: ceil(r.height) + (pad + margin) * 2)
    }

    override func draw(_ dirtyRect: NSRect) {
        let box = self.box
        let path = NSBezierPath(roundedRect: box, xRadius: 14, yRadius: 14)
        let y = min(max(tailY, box.minY + 22), box.maxY - 22)
        let base = onLeft ? box.maxX - 1 : box.minX + 1
        let tip = onLeft ? box.maxX + Self.tail : box.minX - Self.tail
        let tail = NSBezierPath()
        tail.move(to: NSPoint(x: base, y: y - 8))
        tail.line(to: NSPoint(x: tip, y: y))
        tail.line(to: NSPoint(x: base, y: y + 8))

        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
        shadow.shadowBlurRadius = 9
        shadow.shadowOffset = NSSize(width: 0, height: -2)
        shadow.set()
        NSColor.windowBackgroundColor.setFill()
        path.fill()
        NSGraphicsContext.restoreGraphicsState()

        color.setStroke()
        path.lineWidth = 2
        path.stroke()
        NSColor.windowBackgroundColor.setFill()
        tail.fill()   // cobre a borda onde o rabinho encosta
        tail.lineWidth = 2
        tail.lineJoinStyle = .round
        tail.stroke()

        text.draw(with: NSRect(x: box.minX + Self.pad, y: box.minY + Self.pad,
                               width: box.width - Self.pad * 2 - Self.closeWidth, height: box.height - Self.pad * 2),
                  options: [.usesLineFragmentOrigin, .usesFontLeading])

        NSColor.secondaryLabelColor.withAlphaComponent(0.16).setFill()
        NSBezierPath(ovalIn: closeRect).fill()
        let x = NSBezierPath()
        let c = closeRect.insetBy(dx: 5, dy: 5)
        x.move(to: NSPoint(x: c.minX, y: c.minY)); x.line(to: NSPoint(x: c.maxX, y: c.maxY))
        x.move(to: NSPoint(x: c.maxX, y: c.minY)); x.line(to: NSPoint(x: c.minX, y: c.maxY))
        x.lineWidth = 1.5
        x.lineCapStyle = .round
        NSColor.secondaryLabelColor.setStroke()
        x.stroke()
    }
}

// MARK: - Onde ficam o Clawd e o balão

/// Conta de posição, sem janela, para dar para testar isolada. Coordenadas de tela (y para cima).
enum ClawdLayout {
    /// Mantém o Clawd inteiro dentro da área útil. `feet` é o ponto entre os pés.
    static func clamp(_ feet: NSPoint, in area: NSRect) -> NSPoint {
        let c = ClawdView.size
        // A folga transparente dos lados pode sair da tela; o desenho, não
        let half = c.width / 2 - ClawdView.sideGap + 6
        return NSPoint(x: min(max(feet.x, area.minX + half), area.maxX - half),
                       y: min(max(feet.y, area.minY), area.maxY - c.height))
    }

    /// Balão ao lado do Clawd. Só troca de lado quando não cabe, para não ficar pulando no arrasto.
    static func place(feet: NSPoint, bubble: NSSize, preferLeft: Bool, in area: NSRect)
        -> (clawd: NSRect, bubble: NSRect, onLeft: Bool) {
        let c = ClawdView.size
        let clawd = NSRect(x: feet.x - c.width / 2, y: feet.y, width: c.width, height: c.height)
        let inset = ClawdView.sideGap + BubbleView.margin - 4
        let leftX = clawd.minX + inset - bubble.width
        let rightX = clawd.maxX - inset
        let fitsLeft = leftX + BubbleView.margin >= area.minX
        let fitsRight = rightX + bubble.width - BubbleView.margin <= area.maxX
        let onLeft = fitsLeft == fitsRight ? (fitsLeft ? preferLeft : feet.x > area.midX) : fitsLeft

        let center = feet.y + 5 * ClawdView.px
        let low = area.minY - BubbleView.margin + 6
        let high = area.maxY - bubble.height + BubbleView.margin - 6
        let y = max(low, min(center - bubble.height / 2, high))
        return (clawd, NSRect(origin: NSPoint(x: onLeft ? leftX : rightX, y: y), size: bubble), onLeft)
    }
}

// MARK: - Janela

final class ClawdOverlay {
    private let panel: NSPanel
    private let clawd = ClawdView()
    private let bubble = BubbleView()
    private var timer: Timer?
    private var visible = false
    private var dismissed: [String: Date] = [:]   // sessão → espera dispensada com o ×
    private var shown: [ClaudeWait] = []

    private var action = ClawdAction.idle
    private var actionStart = Date()
    private var feet = NSPoint.zero               // entre os pés, em coordenadas de tela
    private var area = NSRect.zero                // área útil da tela onde ele está
    private var preferLeft = true
    private var entry = NSPoint.zero              // de onde vem, em relação ao lugar final
    private var lastText = Date.distantPast

    private static let sleepAfter: TimeInterval = 10 * 60
    private static let positionKey = "clawdPosition"

    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "clawdEnabled") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "clawdEnabled") }
    }

    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    init() {
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false   // o balão e o Clawd desenham a própria sombra
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.contentView = NSView()
        panel.contentView?.wantsLayer = true
        panel.contentView?.addSubview(bubble)
        panel.contentView?.addSubview(clawd)

        clawd.onClick = { [weak self] _ in self?.openClaude() }
        bubble.onOpen = { [weak self] in self?.openClaude() }
        bubble.onClose = { [weak self] in self?.dismiss() }
        for view in [clawd, bubble] as [DraggableView] {
            view.onDragStart = { [weak self] in self?.dragStart() }
            view.onDrag = { [weak self] in self?.drag(by: $0) }
            view.onDragEnd = { [weak self] in self?.dragEnd() }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            guard let self, self.visible else { return }
            self.goToSavedPosition()
            self.layout()
        }
    }

    func update(_ waits: [ClaudeWait]) {
        dismissed = dismissed.filter { sid, since in waits.contains { $0.sessionId == sid && $0.since == since } }
        let pending = waits.filter { dismissed[$0.sessionId] != $0.since }
        guard Self.enabled, !pending.isEmpty else {
            shown = []
            return hide()
        }
        show(pending)
    }

    private func show(_ waits: [ClaudeWait]) {
        let news = waits.contains { w in !shown.contains { $0.sessionId == w.sessionId && $0.since == w.since } }
        shown = waits
        refreshText()
        if !visible {
            enter()
        } else {
            layout()
            // Espera nova: repete o gesto, mas sem interromper entrada nem arrasto
            if news, action == .idle || action == .sleeping { start(.idle) }
        }
    }

    // MARK: Texto

    /// A espera mais urgente manda na cor e no gesto.
    private var mood: ClawdMood {
        let moods = shown.map { ClawdMood(kind: $0.kind) }
        return ClawdMood.allCases.first { moods.contains($0) } ?? .terminou
    }

    private func refreshText() {
        lastText = Date()
        bubble.text = Self.message(shown)
        bubble.color = mood.color
        clawd.mood = mood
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
                var dot = normal
                dot[.foregroundColor] = ClawdMood(kind: w.kind).color
                s.append(NSAttributedString(string: "\n● ", attributes: dot))
                s.append(NSAttributedString(string: "\(short(w.title)) — \(w.reason)", attributes: normal))
            }
            if waits.count > 4 {
                s.append(NSAttributedString(string: "\n…e mais \(waits.count - 4)", attributes: normal))
            }
        }
        return s
    }

    // MARK: Posição

    /// Guardada como fração da área útil, para valer em qualquer monitor.
    private func goToSavedPosition() {
        area = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? .zero
        if let saved = UserDefaults.standard.array(forKey: Self.positionKey) as? [Double], saved.count == 2 {
            feet = NSPoint(x: area.minX + area.width * saved[0], y: area.minY + area.height * saved[1])
        } else {
            feet = NSPoint(x: area.maxX - 60, y: area.minY + 14)
        }
        feet = ClawdLayout.clamp(feet, in: area)
        preferLeft = feet.x > area.midX
    }

    func resetPosition() {
        UserDefaults.standard.removeObject(forKey: Self.positionKey)
        guard visible else { return }
        goToSavedPosition()
        layout()
        start(.landing)
    }

    private func layout() {
        let place = ClawdLayout.place(feet: feet, bubble: BubbleView.size(for: bubble.text),
                                      preferLeft: preferLeft, in: area)
        preferLeft = place.onLeft
        let frame = place.clawd.union(place.bubble).integral
        clawd.frame = place.clawd.offsetBy(dx: -frame.minX, dy: -frame.minY)
        bubble.frame = place.bubble.offsetBy(dx: -frame.minX, dy: -frame.minY)
        bubble.onLeft = place.onLeft
        bubble.tailY = place.bubble.maxY - (feet.y + 5 * ClawdView.px)
        panel.setFrame(frame.offsetBy(dx: entry.x, dy: entry.y), display: true)
    }

    // MARK: Arrastar

    private func dragStart() {
        entry = .zero
        showBubble()
        start(.dragged)
    }

    private func drag(by delta: NSPoint) {
        guard visible else { return }
        let mouse = DraggableView.mouse()
        if let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) {
            area = screen.visibleFrame
        }
        feet.x += delta.x
        feet.y += delta.y
        layout()
    }

    private func dragEnd() {
        guard visible else { return }
        feet = ClawdLayout.clamp(feet, in: area)
        if area.width > 0, area.height > 0 {
            UserDefaults.standard.set([Double((feet.x - area.minX) / area.width),
                                       Double((feet.y - area.minY) / area.height)], forKey: Self.positionKey)
        }
        layout()
        start(.landing)
    }

    // MARK: Animação

    private func start(_ new: ClawdAction) {
        action = new
        actionStart = Date()
        tick()
    }

    /// Entra andando se estiver perto de uma lateral; senão, cai de paraquedas (sem paraquedas).
    private func enter() {
        visible = true
        goToSavedPosition()
        let toRight = area.maxX - feet.x, toLeft = feet.x - area.minX
        let walks = min(toRight, toLeft) < 260
        if reduceMotion {
            entry = .zero
        } else if walks {
            entry = NSPoint(x: toRight < toLeft ? toRight + 80 : -(toLeft + 80), y: 0)
        } else {
            entry = NSPoint(x: 0, y: 160)
        }
        enterFrom = entry
        bubble.alphaValue = 0
        layout()
        NSAnimationContext.runAnimationGroup { $0.duration = 0; panel.animator().alphaValue = 1 }
        panel.orderFrontRegardless()

        timer?.invalidate()
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in self?.tick() }
        timer.tolerance = 0.01
        RunLoop.main.add(timer, forMode: .common)   // continua com um menu aberto
        self.timer = timer
        start(reduceMotion ? .idle : walks ? .walking : .falling)
        if reduceMotion { showBubble() }
    }

    private var enterFrom = NSPoint.zero

    private func showBubble() {
        guard bubble.alphaValue < 1 else { return }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            bubble.animator().alphaValue = 1
        }
    }

    private func tick() {
        let t = Date().timeIntervalSince(actionStart)
        switch action {
        case .walking:
            let k = min(1, t / 1.1)
            entry.x = (enterFrom.x * (1 - k)).rounded()
            layout()
            if k >= 1 { arrive() }
        case .falling:
            let k = min(1, t / 0.45)
            entry.y = (enterFrom.y * (1 - k * k)).rounded()
            layout()
            if k >= 1 { arrive() }
        case .landing:
            if t > 0.6 { start(.idle) }
        case .idle:
            // Esperando faz tempo: dorme, mas o aviso continua lá
            if let newest = shown.map(\.since).max(), Date().timeIntervalSince(newest) > Self.sleepAfter, t > 4 {
                start(.sleeping)
            }
        case .dragged, .sleeping: break
        }

        if reduceMotion, action != .dragged {
            clawd.pose = action == .sleeping ? .at(0, action: .sleeping, mood: mood) : ClawdPose()
        } else {
            clawd.pose = .at(Date().timeIntervalSince(actionStart), action: action, mood: mood)
        }

        if Date().timeIntervalSince(lastText) > 5 {   // atualiza o "há X min"
            refreshText()
            layout()
        }
    }

    private func arrive() {
        entry = .zero
        layout()
        showBubble()
        start(action == .falling ? .landing : .idle)
    }

    private func hide() {
        guard visible else { return }
        visible = false
        timer?.invalidate()
        timer = nil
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
    static let previews: [(title: String, kind: String, age: TimeInterval)] = [
        ("Terminou", "terminou", 0), ("Pede permissão", "permissao", 0), ("Tem uma pergunta", "pergunta", 0),
        ("Parou com erro", "erro", 0), ("Dormindo (espera longa)", "terminou", 11 * 60),
    ]

    func preview(_ index: Int) {
        let p = Self.previews[index]
        show([ClaudeWait(file: URL(fileURLWithPath: "/dev/null"), sessionId: "preview", kind: p.kind,
                         detail: "", title: "Teste do Clawd", since: Date().addingTimeInterval(-p.age))])
    }
}
