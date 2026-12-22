import AppKit

/// Print de área (como ⌃⌘⇧4), mas copiado como ARQUIVO em vez de imagem. O WhatsApp Web
/// no Safari parou de aceitar imagem colada (nov/2026), mas aceita arquivo colado.
enum Screenshot {
    private static let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Cafe/Prints", isDirectory: true)

    static func captureToClipboardAsFile() {
        let fm = FileManager.default
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        cleanOld()

        let stamp = DateFormatter()
        stamp.dateFormat = "yyyy-MM-dd 'às' HH.mm.ss"
        let file = folder.appendingPathComponent("Print \(stamp.string(from: Date())).png")

        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        task.arguments = ["-i", "-x", file.path] // -i: seleção interativa (Espaço = janela); -x: sem som
        task.terminationHandler = { _ in
            DispatchQueue.main.async {
                // Esc cancela e não cria o arquivo
                guard fm.fileExists(atPath: file.path) else { return }
                let pasteboard = NSPasteboard.general
                pasteboard.clearContents()
                pasteboard.writeObjects([file as NSURL])
            }
        }
        try? task.run()
    }

    /// Apaga prints com mais de um dia; o arquivo só precisa existir até ser colado.
    private static func cleanOld() {
        let fm = FileManager.default
        let limit = Date().addingTimeInterval(-24 * 3600)
        let files = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey])) ?? []
        for url in files {
            let created = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
            if created < limit { try? fm.removeItem(at: url) }
        }
    }
}
