import AppKit

// MARK: - Humor e pose

/// O que o Clawd está sentindo, conforme o motivo da espera.
enum ClawdMood: CaseIterable {
    case permissao, pergunta, erro, terminou   // em ordem de urgência

    init(kind: String) {
        switch kind {
        case "permissao": self = .permissao
        case "pergunta": self = .pergunta
        case "erro": self = .erro
        default: self = .terminou
        }
    }

    var color: NSColor {
        switch self {
        case .permissao: return NSColor(srgbRed: 0.95, green: 0.68, blue: 0.20, alpha: 1)
        case .pergunta: return NSColor(srgbRed: 0.36, green: 0.62, blue: 0.95, alpha: 1)
        case .erro: return NSColor(srgbRed: 0.90, green: 0.33, blue: 0.33, alpha: 1)
        case .terminou: return NSColor(srgbRed: 0.36, green: 0.75, blue: 0.48, alpha: 1)
        }
    }
}

/// O que ele está fazendo agora.
enum ClawdAction {
    case walking, falling, landing, dragged, idle, sleeping
}

/// Um quadro do Clawd. Medidas em "pixels" do desenho (1 = `ClawdView.px` pontos).
struct ClawdPose: Equatable {
    enum Eyes { case open, closed, happy, dizzy, wide }
    enum Symbol: Equatable {
        case none, question, exclaim
        case sparkles(CGFloat), sweat(CGFloat), zzz(CGFloat)   // andamento, de 0 a 1
    }

    var dx: CGFloat = 0
    var jump: CGFloat = 0
    var tilt: CGFloat = 0          // graus
    var squash: CGFloat = 0        // > 0 achata, < 0 estica
    var leftArm: CGFloat = 0       // 0 = para o lado, 2 = para cima
    var rightArm: CGFloat = 0
    var legs: [CGFloat] = [2, 2, 2, 2]   // comprimento de cada perna
    var legSwing: CGFloat = 0
    var eyes = Eyes.open
    var look: CGFloat = 0          // -1 esquerda, 1 direita
    var symbol = Symbol.none
    var onGround = true

    private static let step1: [CGFloat] = [2, 1, 2, 1]
    private static let step2: [CGFloat] = [1, 2, 1, 2]

    /// Pose em `t` segundos desde que a ação começou. Função pura, para dar para testar sem janela.
    static func at(_ t: Double, action: ClawdAction, mood: ClawdMood) -> ClawdPose {
        var p = ClawdPose()
        switch action {
        case .walking:
            let step = Int(t * 9) % 2 == 0
            p.legs = step ? step1 : step2
            p.jump = step ? 0.4 : 0
            p.tilt = step ? 2 : -2

        case .falling:
            p.eyes = .wide
            (p.leftArm, p.rightArm) = (2, 2)
            p.legSwing = wave(t, 5) * 0.5
            p.squash = -0.06
            p.onGround = false

        case .landing:
            // Achata, estica de volta e assenta
            p.squash = 0.28 * CGFloat(exp(-7 * t) * cos(16 * t))
            p.eyes = t < 0.18 ? .closed : .open

        case .dragged:
            // Pendurado pela mão, esperneando
            p.eyes = .wide
            (p.leftArm, p.rightArm) = (2, 2)
            p.legSwing = wave(t, 3) * 0.7
            p.tilt = wave(t, 1.5) * 5
            p.squash = -0.08
            p.onGround = false

        case .sleeping:
            p.eyes = .closed
            p.squash = 0.07 + wave(t, 0.3) * 0.035
            p.symbol = .zzz(snap(CGFloat((t / 3).truncatingRemainder(dividingBy: 1)), 1 / 24))

        case .idle:
            idle(&p, t, mood)
        }
        // Passos visíveis: sem isso a respiração mudaria a pose (e redesenharia) em todo quadro
        p.squash = snap(p.squash, 0.01)
        p.tilt = snap(p.tilt, 0.5)
        return p
    }

    private static func snap(_ v: CGFloat, _ step: CGFloat) -> CGFloat { (v / step).rounded() * step }

    /// Parado: primeiro o gesto do humor, depois respira, olha em volta e, de tempos em tempos,
    /// faz uma gracinha diferente. O gesto volta a cada 12 s, para chamar atenção sem encher.
    private static func idle(_ p: inout ClawdPose, _ t: Double, _ mood: ClawdMood) {
        let cycle = Int(t / 12)
        let c = t - Double(cycle) * 12

        p.squash = wave(t, 0.45) * 0.015
        if (c.truncatingRemainder(dividingBy: 3.4)) > 3.25 { p.eyes = .closed }
        if (4.0..<4.9).contains(c) { p.look = -1 }
        if (4.9..<5.8).contains(c) { p.look = 1 }

        switch mood {
        case .terminou where c < 1.8:   // três pulinhos de comemoração
            let hop = (c / 0.6).truncatingRemainder(dividingBy: 1)
            p.jump = CGFloat(sin(hop * .pi)) * 2.6
            p.squash = hop < 0.12 || hop > 0.9 ? 0.12 : -0.05
            (p.leftArm, p.rightArm) = (2, 2)
            p.eyes = .happy
            p.symbol = .sparkles(CGFloat(c / 1.8))
            p.onGround = p.jump < 0.1
        case .permissao:
            p.symbol = .exclaim
            if c < 2.2 {   // acena com o braço
                p.rightArm = Int(c * 7) % 2 == 0 ? 2 : 1
                p.jump = Int(c * 7) % 2 == 0 ? 0.4 : 0
                p.eyes = .open
            }
        case .pergunta:
            p.symbol = .question
            if c < 2.6 {   // inclina a cabeça para um lado e para o outro
                p.tilt = wave(c, 0.77) * 7
                p.look = p.tilt > 0 ? 1 : -1
            }
        case .erro:
            p.eyes = .dizzy
            if c < 0.9 { p.dx = Int(c * 18) % 2 == 0 ? 0.5 : -0.5 }   // treme
            p.squash += 0.04
            p.symbol = .sweat(snap(CGFloat((t / 1.6).truncatingRemainder(dividingBy: 1)), 1 / 14))
        default: break
        }

        guard mood != .erro, (7.5..<9.5).contains(c) else { return }
        let g = c - 7.5
        switch cycle % 3 {
        case 0:   // dancinha
            let beat = Int(g * 5) % 2 == 0
            p.dx = beat ? -0.8 : 0.8
            (p.leftArm, p.rightArm) = beat ? (2, 0) : (0, 2)
            p.legs = beat ? step1 : step2
            p.eyes = .happy
        case 1:   // espreguiça
            let reach = CGFloat(sin(g / 2 * .pi))
            p.squash = -0.16 * reach
            (p.leftArm, p.rightArm) = (2 * reach, 2 * reach)
            p.eyes = .closed
        default:  // passinhos no lugar, olhando em volta
            p.legs = Int(g * 7) % 2 == 0 ? step1 : step2
            p.look = g < 1 ? -1 : 1
        }
    }

    private static func wave(_ t: Double, _ hz: Double) -> CGFloat { CGFloat(sin(t * hz * 2 * .pi)) }
}

// MARK: - Desenho

/// View que diferencia clique de arrasto. Usa a posição do mouse na tela, porque a janela
/// anda junto e a posição dentro dela não muda.
class DraggableView: NSView {
    var onClick: ((NSPoint) -> Void)?
    var onDragStart: (() -> Void)?
    var onDrag: ((NSPoint) -> Void)?   // quanto andou desde o último evento
    var onDragEnd: (() -> Void)?

    static let threshold: CGFloat = 4
    /// Trocável nos testes, para simular o arrasto sem mexer no mouse de verdade.
    static var mouse: () -> NSPoint = { NSEvent.mouseLocation }
    private var start = NSPoint.zero
    private var last = NSPoint.zero
    private var dragging = false

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        start = Self.mouse()
        last = start
        dragging = false
    }

    override func mouseDragged(with event: NSEvent) {
        let now = Self.mouse()
        if !dragging {
            guard hypot(now.x - start.x, now.y - start.y) >= Self.threshold else { return }
            dragging = true
            onDragStart?()
        }
        onDrag?(NSPoint(x: now.x - last.x, y: now.y - last.y))
        last = now
    }

    override func mouseUp(with event: NSEvent) {
        if dragging {
            dragging = false
            onDragEnd?()
        } else {
            onClick?(convert(event.locationInWindow, from: nil))
        }
    }
}

final class ClawdView: DraggableView {
    static let orange = NSColor(srgbRed: 0.85, green: 0.47, blue: 0.34, alpha: 1)
    private static let light = NSColor(srgbRed: 0.91, green: 0.56, blue: 0.43, alpha: 1)
    private static let dark = NSColor(srgbRed: 0.72, green: 0.37, blue: 0.26, alpha: 1)
    static let px: CGFloat = 7
    /// Corpo 14×8 mais a folga para pulo, símbolo e inclinação.
    static let size = NSSize(width: 20 * px, height: 15 * px)
    /// Do lado do desenho até o braço: folga transparente que o balão pode invadir.
    static let sideGap: CGFloat = 3 * px
    private static let ground: CGFloat = 6

    var pose = ClawdPose() {
        didSet { if pose != oldValue { needsDisplay = true } }
    }
    var mood = ClawdMood.terminou {
        didSet { if mood != oldValue { needsDisplay = true } }
    }

    override func draw(_ dirtyRect: NSRect) {
        let feet = NSPoint(x: bounds.midX, y: bounds.maxY - Self.ground)
        if pose.onGround || pose.jump > 0 { drawShadow(feet) }

        NSGraphicsContext.saveGraphicsState()
        let transform = NSAffineTransform()
        transform.translateX(by: feet.x + pose.dx * Self.px, yBy: feet.y - pose.jump * Self.px)
        transform.rotate(byDegrees: pose.tilt)
        transform.scaleX(by: 1 + pose.squash * 0.6, yBy: 1 - pose.squash)
        transform.concat()
        drawBody()
        NSGraphicsContext.restoreGraphicsState()

        drawSymbol(feet)
    }

    /// Retângulo em pixels do desenho; origem entre os pés, y para baixo.
    private func fill(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ color: NSColor) {
        color.setFill()
        NSRect(x: x * Self.px, y: y * Self.px, width: w * Self.px, height: h * Self.px).fill()
    }

    private func drawShadow(_ feet: NSPoint) {
        let shrink = max(0.5, 1 - pose.jump * 0.13)
        let w = 11 * Self.px * shrink, h: CGFloat = 7
        NSColor.black.withAlphaComponent(0.22 * shrink).setFill()
        NSBezierPath(ovalIn: NSRect(x: feet.x + pose.dx * Self.px - w / 2, y: feet.y - h / 2 + 1,
                                    width: w, height: h)).fill()
    }

    private func drawBody() {
        for (x, length) in zip([-4, -2, 1, 3] as [CGFloat], pose.legs) {
            fill(x + pose.legSwing, -2.2, 1, length + 0.2, Self.dark)
        }
        // Braços: descem do ombro (0) até acima da cabeça (2)
        fill(-7, -6 - pose.leftArm * 1.5, 2.1, 2 + pose.leftArm * 0.8, Self.orange)
        fill(4.9, -6 - pose.rightArm * 1.5, 2.1, 2 + pose.rightArm * 0.8, Self.orange)

        fill(-5, -8, 10, 6, Self.orange)
        fill(-5, -8, 10, 0.5, Self.light)
        fill(-5, -2.6, 10, 0.6, Self.dark)

        for x in [-3, 2] as [CGFloat] { drawEye(x + pose.look) }
    }

    private func drawEye(_ x: CGFloat) {
        let ink = NSColor(white: 0.08, alpha: 1)
        switch pose.eyes {
        case .open:
            fill(x, -7, 1, 2, ink)
            fill(x + 0.55, -6.8, 0.3, 0.4, .white)
        case .wide:
            fill(x - 0.25, -7.2, 1.5, 2.2, ink)
            fill(x + 0.6, -6.9, 0.45, 0.6, .white)
        case .closed:
            fill(x - 0.3, -5.6, 1.6, 0.5, ink)
        case .happy:   // ^
            fill(x - 0.5, -6, 0.7, 0.8, ink)
            fill(x + 0.15, -6.7, 0.7, 0.8, ink)
            fill(x + 0.8, -6, 0.7, 0.8, ink)
        case .dizzy:   // ×
            for i in 0..<3 {
                let o = CGFloat(i) * 0.6
                fill(x - 0.4 + o, -7 + o, 0.6, 0.6, ink)
                fill(x + 0.8 - o, -7 + o, 0.6, 0.6, ink)
            }
        }
    }

    // MARK: Símbolos

    private static let glyphs: [String: [String]] = [
        "?": [" ### ", "#   #", "   # ", "  #  ", "     ", "  #  "],
        "!": ["##", "##", "##", "##", "  ", "##"],
        "z": ["####", "  # ", " #  ", "####"],
        "*": [" # ", "###", " # "],
        "'": [" # ", "###", "###"],
    ]

    /// Símbolo em pixels menores, com contorno escuro para aparecer em qualquer fundo.
    private func glyph(_ name: String, at p: NSPoint, px: CGFloat, color: NSColor, alpha: CGFloat = 1) {
        let rows = Self.glyphs[name] ?? []
        for (grow, c) in [(CGFloat(1.5), NSColor.black.withAlphaComponent(0.55 * alpha)),
                          (0, color.withAlphaComponent(alpha))] {
            // Um caminho só: retângulos sobrepostos não escurecem o contorno
            let path = NSBezierPath()
            path.windingRule = .nonZero
            for (y, row) in rows.enumerated() {
                for (x, ch) in row.enumerated() where ch != " " {
                    path.appendRect(NSRect(x: p.x + CGFloat(x) * px, y: p.y + CGFloat(y) * px, width: px, height: px)
                        .insetBy(dx: -grow, dy: -grow))
                }
            }
            c.setFill()
            path.fill()
        }
    }

    private func drawSymbol(_ feet: NSPoint) {
        let top = feet.y - 8 * Self.px
        switch pose.symbol {
        case .none: break
        case .question:
            glyph("?", at: NSPoint(x: feet.x - 10 + pose.tilt, y: top - 34), px: 4, color: mood.color)
        case .exclaim:
            glyph("!", at: NSPoint(x: feet.x - 4, y: top - 32 - pose.jump * Self.px * 1.5), px: 4, color: mood.color)
        case .sparkles(let k):
            for (x, y, delay) in [(-58, 18, 0.0), (48, 6, 0.15), (-34, -16, 0.3), (30, -22, 0.45)] as [(CGFloat, CGFloat, CGFloat)] {
                let life = ((k * 2 + delay).truncatingRemainder(dividingBy: 1))
                glyph("*", at: NSPoint(x: feet.x + x, y: top + y - life * 8), px: 3,
                      color: NSColor(srgbRed: 1, green: 0.85, blue: 0.35, alpha: 1), alpha: sin(life * .pi))
            }
        case .sweat(let k):
            glyph("'", at: NSPoint(x: feet.x + 38, y: top - 8 + k * 22), px: 3,
                  color: NSColor(srgbRed: 0.45, green: 0.75, blue: 1, alpha: 1), alpha: min(1, (1 - k) * 2))
        case .zzz(let k):
            for i in 0..<3 {
                let life = (k + CGFloat(i) / 3).truncatingRemainder(dividingBy: 1)
                glyph("z", at: NSPoint(x: feet.x + 20 + life * 34, y: top - 2 - life * 38), px: 1.6 + life * 1.2,
                      color: .white, alpha: sin(life * .pi))
            }
        }
    }
}
