import AppKit
import CoreGraphics

/// Um modo de vídeo de um monitor: pixels enviados pelo cabo, tamanho da interface e taxa.
struct DisplayMode {
    let mode: CGDisplayMode

    var pixelWidth: Int { mode.pixelWidth }
    var pixelHeight: Int { mode.pixelHeight }
    var width: Int { mode.width }
    var height: Int { mode.height }
    var hz: Int { Int(mode.refreshRate.rounded()) }
    /// Retina: a interface é desenhada em dobro (ex.: parece 1920×1080, sai 3840×2160).
    var isHiDPI: Bool { pixelWidth > width }

    /// Resolução física do monitor (no modo Retina, é o que de fato sai pelo cabo).
    var isNative: Bool { mode.ioFlags & 0x0200_0000 != 0 }  // kDisplayModeNativeFlag

    var ratio: String { Self.ratio(width, height) }

    /// "32:9 · 3840×1080 · 120 Hz", "16:9 · Retina 1920×1080 · 60 Hz" ou, se escalado,
    /// "16:9 · Retina 1680×945 · 60 Hz (escalado)". Retina mostra o tamanho em que a interface aparece.
    var title: String {
        guard isHiDPI else { return "\(ratio) · \(width)×\(height) · \(hz) Hz" }
        return "\(ratio) · Retina \(width)×\(height) · \(hz) Hz" + (isNative ? "" : " (escalado)")
    }

    func same(as other: DisplayMode) -> Bool {
        pixelWidth == other.pixelWidth && pixelHeight == other.pixelHeight
            && width == other.width && height == other.height && hz == other.hz
    }

    static func ratio(_ width: Int, _ height: Int) -> String {
        guard height > 0 else { return "?" }
        let value = Double(width) / Double(height)
        let known: [(String, Double)] = [("32:9", 32.0 / 9), ("21:9", 2.37), ("16:9", 16.0 / 9),
                                         ("16:10", 1.6), ("3:2", 1.5), ("4:3", 4.0 / 3), ("5:4", 1.25)]
        // 2560×1080 (2,37) e 3840×1600 (2,4) são vendidos como 21:9
        if let match = known.min(by: { abs($0.1 - value) < abs($1.1 - value) }), abs(match.1 - value) < 0.06 {
            return match.0
        }
        return String(format: "%.2f:1", value)
    }
}

/// Monitor externo conectado (o do notebook fica de fora).
struct ExternalDisplay {
    let id: CGDirectDisplayID
    let name: String

    var current: DisplayMode? {
        CGDisplayCopyDisplayMode(id).map(DisplayMode.init)
    }

    /// Todos os modos que o macOS aceita para a interface, sem repetidos.
    var modes: [DisplayMode] {
        let options = [kCGDisplayShowDuplicateLowResolutionModes: kCFBooleanTrue] as CFDictionary
        let all = (CGDisplayCopyAllDisplayModes(id, options) as? [CGDisplayMode] ?? [])
            .filter { $0.isUsableForDesktopGUI() }
            .map(DisplayMode.init)
        var unique: [DisplayMode] = []
        for mode in all where !unique.contains(where: { $0.same(as: mode) }) {
            unique.append(mode)
        }
        return unique
    }

    /// Atalhos: a resolução física em Retina (nítida, interface em tamanho normal) e, para cada
    /// formato conhecido que o monitor aceita em 1:1, a maior taxa disponível.
    var presets: [DisplayMode] {
        let modes = self.modes
        let flat = modes.filter { !$0.isHiDPI }
        let nativeModes = modes.filter(\.isNative)
        guard let panel = nativeModes.first ?? flat.max(by: { $0.width * $0.height < $1.width * $1.height })
        else { return [] }

        var result: [DisplayMode] = []
        // Resolução física: Retina com a interface na metade (ex.: 3840×2160 → parece 1920×1080)
        let retina = modes.filter {
            $0.pixelWidth == panel.pixelWidth && $0.pixelHeight == panel.pixelHeight && $0.width * 2 == $0.pixelWidth
        }
        if let best = (retina.isEmpty ? flat.filter { $0.width == panel.pixelWidth && $0.height == panel.pixelHeight }
                                      : retina).max(by: { $0.hz < $1.hz }) {
            result.append(best)
        }

        // Os outros só valem se trocam o formato (ultrawide) ou sobem a taxa
        let baseHz = result.first?.hz ?? 0
        for (w, h) in [(3840, 1080), (2560, 1080), (3840, 1600), (2560, 1440), (1920, 1080)] {
            guard w <= panel.pixelWidth, h <= panel.pixelHeight,
                  let best = flat.filter({ $0.width == w && $0.height == h }).max(by: { $0.hz < $1.hz }),
                  best.hz > baseHz || best.ratio != result.first?.ratio,
                  !result.contains(where: { $0.same(as: best) })
            else { continue }
            result.append(best)
        }
        return result
    }

    /// Lista completa sem os modos inúteis para trabalhar (interface minúscula ou taxa abaixo de 60 Hz),
    /// do maior espaço de tela para o menor.
    var menuModes: [DisplayMode] {
        modes.filter { $0.hz >= 59 && $0.width >= 1280 && $0.height >= 720 }
            .sorted { ($0.width * $0.height, $0.hz, $0.pixelWidth) > ($1.width * $1.height, $1.hz, $1.pixelWidth) }
    }

    /// Troca o modo e salva, como em Ajustes do Sistema › Monitores.
    func apply(_ mode: DisplayMode) -> Bool {
        var config: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success else { return false }
        guard CGConfigureDisplayWithDisplayMode(config, id, mode.mode, nil) == .success else {
            CGCancelDisplayConfiguration(config)
            return false
        }
        return CGCompleteDisplayConfiguration(config, .permanently) == .success
    }

    static var connected: [ExternalDisplay] {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &ids, &count) == .success else { return [] }

        return ids.prefix(Int(count))
            .filter { CGDisplayIsBuiltin($0) == 0 && CGDisplayIsActive($0) != 0 && CGDisplayMirrorsDisplay($0) == 0 }
            .map { ExternalDisplay(id: $0, name: name(of: $0)) }
    }

    private static func name(of id: CGDirectDisplayID) -> String {
        let screen = NSScreen.screens.first {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == id
        }
        return screen?.localizedName ?? "Monitor externo"
    }

    /// Lembrete do ajuste que a TV/monitor pode pedir para formatos ultrawide.
    static func hint(for mode: DisplayMode) -> String? {
        switch mode.ratio {
        case "32:9", "21:9": return "Se a imagem esticar, ajuste a proporção do monitor para \(mode.ratio) (na Samsung: Modo Jogo › Relação da tela)."
        default: return nil
        }
    }
}
