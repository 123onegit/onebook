import AppKit
import UniformTypeIdentifiers

/// macOS 系统文件面板（备份导出 / 导入）
enum MacPanels {
    static func saveJSON(data: Data, suggestedName: String) -> Bool {
        let panel = NSSavePanel()
        panel.title = "导出备份"
        panel.nameFieldStringValue = suggestedName
        panel.allowedContentTypes = [UTType.json]
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url {
            return (try? data.write(to: url, options: .atomic)) != nil
        }
        return false
    }

    static func openJSON() -> Data? {
        let panel = NSOpenPanel()
        panel.title = "导入备份"
        panel.allowedContentTypes = [UTType.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        if panel.runModal() == .OK, let url = panel.url {
            return try? Data(contentsOf: url)
        }
        return nil
    }

    static func openExternal(_ urlString: String) {
        if let u = URL(string: urlString) {
            NSWorkspace.shared.open(u)
        }
    }
}
