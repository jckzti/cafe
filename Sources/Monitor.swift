import AppKit
import Darwin

/// Consumo somado por app (um app e todos os processos auxiliares dele) ou por serviço do sistema.
struct AppUsage {
    let name: String
    let bundleURL: URL?
    var cpu: Double
    var memoryMB: Double
    var energy: Double

    var icon: NSImage {
        if let bundleURL {
            return AppCatalog.icon(bundleURL.path)
        }
        return LauncherItem.symbol("gearshape")
    }
}

enum SystemMonitor {
    /// Duas amostras do `top` com 1 s de intervalo (a primeira não tem %CPU confiável).
    /// Demora ~1,5 s: chamar fora da main thread.
    static func sample() -> [AppUsage] {
        let output = Shell.run("/usr/bin/top", ["-l", "2", "-s", "1", "-n", "500",
                                                "-stats", "pid,cpu,mem,power,command"]).output
        return group(parse(output))
    }

    struct ProcessSample {
        let pid: Int32
        let cpu: Double
        let memoryMB: Double
        let energy: Double
        let command: String
    }

    /// Lê só a segunda amostra (depois do segundo cabeçalho "PID").
    static func parse(_ output: String) -> [ProcessSample] {
        var headers = 0
        var samples: [ProcessSample] = []
        for line in output.split(separator: "\n") {
            if line.hasPrefix("PID") {
                headers += 1
                continue
            }
            guard headers == 2 else { continue }
            let fields = line.split(separator: " ", maxSplits: 4, omittingEmptySubsequences: true)
            guard fields.count == 5, let pid = Int32(fields[0]), let cpu = Double(fields[1]),
                  let energy = Double(fields[3])
            else { continue }
            let command = fields[4].trimmingCharacters(in: .whitespaces)
            guard command != "top" else { continue }
            samples.append(ProcessSample(pid: pid, cpu: cpu, memoryMB: memoryMB(fields[2]),
                                         energy: energy, command: command))
        }
        return samples
    }

    /// "366M-", "5104K+", "1G", "12B" → MB
    static func memoryMB(_ text: Substring) -> Double {
        let clean = text.trimmingCharacters(in: CharacterSet(charactersIn: "+-"))
        guard let unit = clean.last, let value = Double(clean.dropLast()) else { return 0 }
        switch unit {
        case "B": return value / 1_048_576
        case "K": return value / 1024
        case "M": return value
        case "G": return value * 1024
        default: return 0
        }
    }

    static func group(_ samples: [ProcessSample]) -> [AppUsage] {
        var groups: [String: AppUsage] = [:]
        for sample in samples {
            let path = executablePath(sample.pid)
            let bundle = owningApp(path)
            let name = bundle.map { FileManager.default.displayName(atPath: $0.path)
                .replacingOccurrences(of: ".app", with: "") }
                ?? friendlyName(path.map { ($0 as NSString).lastPathComponent } ?? sample.command)
            let key = bundle?.path ?? name
            var usage = groups[key] ?? AppUsage(name: name, bundleURL: bundle, cpu: 0, memoryMB: 0, energy: 0)
            usage.cpu += sample.cpu
            usage.memoryMB += sample.memoryMB
            usage.energy += sample.energy
            groups[key] = usage
        }
        return Array(groups.values)
    }

    private static func executablePath(_ pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return String(cString: buffer)
    }

    /// O primeiro ".app" do caminho é o app dono: os "Claude Helper" somam no Claude.
    private static func owningApp(_ path: String?) -> URL? {
        guard let path, let range = path.range(of: ".app/") else { return nil }
        let bundlePath = String(path[..<range.upperBound].dropLast())
        // Apps de sistema escondidos (ex.: dentro de CoreServices) ficam pelo nome do processo
        guard !bundlePath.hasPrefix("/System/Library/") || bundlePath.hasSuffix("Finder.app") else { return nil }
        return URL(fileURLWithPath: bundlePath)
    }

    /// Nomes de processos do sistema que aparecem muito, em português.
    static func friendlyName(_ process: String) -> String {
        if process.hasPrefix("com.apple.WebKit") { return "Páginas web (WebKit)" }
        switch process {
        case "WindowServer": return "WindowServer (desenho da tela)"
        case "kernel_task": return "Sistema (kernel)"
        case "photolibraryd", "photoanalysisd", "mediaanalysisd": return "Fotos (análise da biblioteca)"
        case "mds", "mds_stores", "mdworker", "mdworker_shared", "corespotlightd", "mdbulkimport":
            return "Spotlight (indexação)"
        case "backupd": return "Time Machine"
        case "softwareupdated": return "Atualização do macOS"
        case "bird", "cloudd", "nsurlsessiond": return "iCloud e downloads"
        case "coreaudiod": return "Áudio"
        default: return process
        }
    }

    static var thermalDescription: String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return "normal"
        case .fair: return "morno"
        case .serious: return "quente (desempenho reduzido)"
        case .critical: return "muito quente"
        @unknown default: return "?"
        }
    }

    static var isHot: Bool {
        ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
    }

    /// "44% · na bateria · 4:06 restantes", a partir do `pmset -g batt`.
    static var batteryDescription: String? {
        let output = Shell.run("/usr/bin/pmset", ["-g", "batt"]).output
        guard let line = output.split(separator: "\n").first(where: { $0.contains("%") }),
              let tab = line.firstIndex(of: "\t")
        else { return nil }
        let parts = line[line.index(after: tab)...].split(separator: ";").map {
            $0.trimmingCharacters(in: .whitespaces)
        }
        guard parts.count >= 2 else { return nil }

        let state: String
        switch parts[1] {
        case "discharging": state = "na bateria"
        case "charging": state = "carregando"
        case "charged": state = "carregada"
        default: state = "na tomada"
        }
        var text = "\(parts[0]) · \(state)"
        if parts.count >= 3, let time = parts[2].split(separator: " ").first, time.contains(":"), time != "0:00" {
            text += " · \(time) \(parts[1] == "charging" ? "para carregar" : "restantes")"
        }
        return text
    }
}
