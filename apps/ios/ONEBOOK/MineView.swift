import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct MineView: View {
    @EnvironmentObject var app: AppModel

    @State private var backupURL: URL? = nil
    @State private var showShare = false
    @State private var showImporter = false
    @State private var checking = false
    @State private var updateInfo: UpdateInfo? = nil
    @State private var showUpdateAlert = false
    @State private var infoMsg: String = ""
    @State private var showInfoAlert = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink {
                        SourcesView()
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "square.stack.3d.up.fill").foregroundColor(Palette.brand)
                            Text("书源管理")
                            Spacer()
                            Text("\(app.sources.count) 个").foregroundColor(Palette.faint)
                        }
                    }
                } header: {
                    Text("内容")
                }

                Section("阅读与朗读") {
                    HStack {
                        Text("默认字号").font(.system(size: 14)).frame(width: 76, alignment: .leading)
                        Slider(value: Binding(get: { app.settings.fontSize }, set: { app.settings.fontSize = $0.rounded(); app.saveSettings() }), in: 13...30, step: 1)
                        Text("\(Int(app.settings.fontSize))").font(.system(size: 13)).foregroundColor(Palette.sub).frame(width: 26, alignment: .trailing)
                    }
                    Picker("朗读引擎", selection: Binding(get: { app.settings.ttsEngine }, set: { setEngine($0) })) {
                        Text("mili 离线朗读（内置·离线）").tag("mili")
                        Text("微软 Edge 朗读（在线）").tag("edge")
                        Text("思必驰 AI 朗读（在线）").tag("sibichi")
                        Text("系统离线朗读").tag("system")
                    }
                    if app.settings.ttsEngine != "system" {
                        Picker("朗读音色", selection: Binding(get: { app.settings.ttsVoice }, set: { app.settings.ttsVoice = $0; app.saveSettings() })) {
                            ForEach(TTSVoices.voices(engine: app.settings.ttsEngine)) { v in
                                Text("\(v.name) · \(v.group)").tag(v.name)
                            }
                        }
                    }
                    Toggle("读完本章自动续读下一章", isOn: Binding(get: { app.settings.ttsAutoNext }, set: { app.settings.ttsAutoNext = $0; app.saveSettings() }))
                }

                Section("备份与恢复") {
                    Button {
                        exportBackup()
                    } label: {
                        Label("导出备份（JSON）", systemImage: "square.and.arrow.up")
                    }
                    Button {
                        showImporter = true
                    } label: {
                        Label("导入备份", systemImage: "square.and.arrow.down")
                    }
                }

                Section("关于与更新") {
                    Button {
                        checkUpdate()
                    } label: {
                        HStack {
                            Label("检查更新", systemImage: "arrow.triangle.2.circlepath")
                            Spacer()
                            if checking { ProgressView() }
                        }
                    }
                    .disabled(checking)
                    HStack {
                        Text("当前版本")
                        Spacer()
                        Text("v\(app.appVersion)（\(app.buildNumber)）").foregroundColor(Palette.sub)
                    }
                    Link(destination: URL(string: "https://onebookreader.click")!) {
                        Label("访问官网", systemImage: "globe")
                    }
                    Link(destination: URL(string: "https://github.com/123onegit/onebook")!) {
                        Label("开源仓库", systemImage: "chevron.left.forwardslash.chevron.right")
                    }
                }

                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("ONEBOOK · 一书阅读器").font(.system(size: 15, weight: .semibold))
                        Text("现代化简约电子书阅读器 · 丰富的插件功能。无账号、无广告、无遥测。iOS 版为个人自签版本，不会上架 App Store。")
                            .font(.system(size: 12))
                            .foregroundColor(Palette.sub)
                            .lineSpacing(3)
                    }
                    .padding(.vertical, 4)
                }
            }
            .navigationTitle("我的")
            .sheet(isPresented: $showShare) {
                if let u = backupURL {
                    ActivityView(items: [u])
                }
            }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.json, .item]) { res in
                handleImport(res)
            }
            .appAlert(isPresented: $showUpdateAlert, title: "发现新版本", message: updateMessage(), buttons: [
                AppAlertButton(title: "稍后", role: .cancel),
                AppAlertButton(title: "前往官网下载", role: .primary) { openUpdatePage() }
            ])
            .appAlert(isPresented: $showInfoAlert, title: "提示", message: infoMsg, buttons: [
                AppAlertButton(title: "好", role: .primary)
            ])
        }
    }

    // MARK: - 逻辑

    private func setEngine(_ e: String) {
        app.settings.ttsEngine = e
        if e != "system" {
            let list = TTSVoices.voices(engine: e)
            if !list.contains(where: { $0.name == app.settings.ttsVoice }) {
                app.settings.ttsVoice = TTSVoices.defaultVoiceName(e)
            }
        }
        app.saveSettings()
    }

    private func exportBackup() {
        if let u = app.makeBackupFile() {
            backupURL = u
            showShare = true
        } else {
            infoMsg = "导出失败，请重试"
            showInfoAlert = true
        }
    }

    private func handleImport(_ res: Result<URL, Error>) {
        switch res {
        case .success(let url):
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            if let d = try? Data(contentsOf: url) {
                infoMsg = app.importBackup(data: d)
            } else {
                infoMsg = "无法读取备份文件"
            }
            showInfoAlert = true
        case .failure(let e):
            infoMsg = "导入失败：\(e.localizedDescription)"
            showInfoAlert = true
        }
    }

    private func checkUpdate() {
        checking = true
        Task {
            let info = await app.checkUpdate()
            checking = false
            guard let info = info else {
                infoMsg = "检查更新失败，请检查网络后重试"
                showInfoAlert = true
                return
            }
            if compareVersion(info.latest, app.appVersion) > 0 {
                updateInfo = info
                showUpdateAlert = true
            } else {
                infoMsg = "当前已是最新版本 v\(app.appVersion)"
                showInfoAlert = true
            }
        }
    }

    private func compareVersion(_ a: String, _ b: String) -> Int {
        let pa = a.split(separator: ".").map { Int($0) ?? 0 }
        let pb = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(pa.count, pb.count) {
            let x = i < pa.count ? pa[i] : 0
            let y = i < pb.count ? pb[i] : 0
            if x != y { return x > y ? 1 : -1 }
        }
        return 0
    }

    private func updateMessage() -> String {
        guard let info = updateInfo else { return "" }
        var lines: [String] = ["最新版本：v\(info.latest)"]
        if let d = info.releasedAt { lines.append("发布日期：\(d)") }
        if let n = info.notes { lines.append(contentsOf: n.prefix(4)) }
        lines.append("iOS 版请重新下载自签安装包，在手机上用自己 Apple ID 重新签名安装。")
        return lines.joined(separator: "\n")
    }

    private func openUpdatePage() {
        if let u = updateInfo?.page, let url = URL(string: u) {
            UIApplication.shared.open(url)
        } else if let url = URL(string: "https://onebookreader.click/download.html") {
            UIApplication.shared.open(url)
        }
    }
}

struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
