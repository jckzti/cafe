import AppKit

/// Liga/desliga o "não suspender" via `pmset disablesleep`, o único jeito de impedir
/// a suspensão ao fechar a tampa sem monitor externo. Precisa de root, então roda com
/// `sudo -n` usando uma regra do sudoers que libera só esses dois comandos.
enum Power {
    static let pmset = "/usr/bin/pmset"
    static let sudoersFile = "/etc/sudoers.d/cafe-pmset"

    static var sleepDisabled: Bool {
        Shell.run(pmset, ["-g"]).output
            .split(separator: "\n")
            .contains { line in
                let parts = line.split(whereSeparator: \.isWhitespace)
                return parts.first == "SleepDisabled" && parts.last == "1"
            }
    }

    static var hasPermission: Bool {
        FileManager.default.fileExists(atPath: sudoersFile)
    }

    @discardableResult
    static func setSleepDisabled(_ disabled: Bool) -> Bool {
        Shell.run("/usr/bin/sudo", ["-n", pmset, "-a", "disablesleep", disabled ? "1" : "0"]).status == 0
    }

    /// Instala a regra do sudoers. O macOS mostra o pedido de senha de administrador.
    /// Retorna nil se deu certo, ou a mensagem de erro.
    static func installPermission() -> String? {
        let user = NSUserName()
        let rule = "\(user) ALL=(root) NOPASSWD: \(pmset) -a disablesleep 0, \(pmset) -a disablesleep 1"
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("cafe-pmset").path
        let shell = [
            "printf '%s\\n' '\(rule)' > '\(tmp)'",
            "/usr/sbin/visudo -cf '\(tmp)'",
            "/usr/bin/install -m 0440 -o root -g wheel '\(tmp)' '\(sudoersFile)'",
            "rm -f '\(tmp)'",
        ].joined(separator: " && ")
        let source = "do shell script \"\(shell.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\""))\" with administrator privileges"

        var error: NSDictionary?
        NSAppleScript(source: source)?.executeAndReturnError(&error)
        if let error {
            // -128: o usuário cancelou o pedido de senha
            if error[NSAppleScript.errorNumber] as? Int == -128 { return "Cancelado." }
            return error[NSAppleScript.errorMessage] as? String ?? "Erro desconhecido."
        }
        return hasPermission ? nil : "A regra não foi criada em \(sudoersFile)."
    }
}
