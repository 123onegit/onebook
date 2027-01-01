import SwiftUI

struct MacMineView: View {
    @EnvironmentObject var app: AppModel

    @State private var checking = false
    @State private var updateInfo: UpdateInfo? = nil
    @State private var showUpdateAlert = false
    @State private var infoMsg = ""
    @State private var showInfoAlert = false

    var body: some View {
        ZStack {
            Palette.bg.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("我的")
                        .font(.system(size: 24, weight: .bold))
                        .foregroundColor(Palette.text)
                        .padding(.top, 4)

                    sectionCard("内容") { contentRow }
                    sectionCard("阅读与朗读") { readingSettings }
                    sectionCard("备份与恢复") { backupButtons }
                    sectionCard("关于与更新") { aboutRows }
                }
                .padding(.horizontal, 24)
                .padding(.top, 18)
                .padding(.bottom, 28)
                .frame(maxWidth: 820, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .appAlert(isPresented: $showUpdateAlert, title: "发现新版本", message: updateMessage(), buttons: [
            AppAlertButton(title: "稍后", role: .cancel),
            AppAlertButton(title: "前往官网下载", role: .primary) { openUpdatePage() }
        ])
        .appAlert(isPresented: $showInfoAlert, title: "提示", message: infoMsg, buttons: [
            AppAlertButton(title: "好", role: .primary)
        ])
    }

    // MARK: - 卡片

    private func sectionCard<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(Palette.text)
            VStack(alignment: .leading, spacing: 12) {
                content()
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Palette.line, lineWidth: 0.6))
        }
    }

    private var contentRow: some View {
        Button {
            NotificationCenter.default.post(name: Notification.Name("onebook.mac.openSources"), object: nil)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "square.stack.3d.up.fill").foregroundColor(Palette.brand)
                Text("书源管理").font(.system(size: 14)).foregroundColor(Palette.text)
                Spacer()
                Text("\(app.sources.count) 个").font(.system(size: 13)).foregroundColor(Palette.faint)
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundColor(Palette.faint)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var readingSettings: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("默认字号")
                    .font(.system(size: 14))
                    .frame(width: 84, alignment: .leading)
                Slider(value: Binding(get: { app.settings.fontSize }, set: { app.settings.fontSize = $0.rounded(); app.saveSettings() }), in: 13...30, step: 1)
                Text("\(Int(app.settings.fontSize))")
                    .font(.system(size: 13))
                    .foregroundColor(Palette.sub)
                    .frame(width: 28, alignment: .trailing)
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
                .font(.system(size: 13))
        }
    }

    private var backupButtons: some View {
        HStack(spacing: 12) {
            Button {
                exportBackup()
            } label: {
                Label("导出备份（JSON）", systemImage: "square.and.arrow.up")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(Palette.brand)
                    .padding(.horizontal, 16)
                    .frame(height: 38)
                    .background(Palette.brand.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)

            Button {
                importBackup()
            } label: {
                Label("导入备份", systemImage: "square.and.arrow.down")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(Palette.text)
                    .padding(.horizontal, 16)
                    .frame(height: 38)
                    .background(Color(hex: 0xF1F4F8), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
        }
    }

    private var aboutRows: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button {
                    checkUpdate()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.triangle.2.circlepath").foregroundColor(Palette.brand)
                        Text("检查更新").font(.system(size: 14)).foregroundColor(Palette.text)
                        if checking { ProgressView().scaleEffect(0.7) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(checking)
                Spacer()
                Text("当前版本 v\(app.appVersion)（\(app.buildNumber)）")
                    .font(.system(size: 13))
                    .foregroundColor(Palette.sub)
            }

            HStack(spacing: 16) {
                Link(destination: URL(string: "https://onebookreader.click")!) {
                    Label("访问官网", systemImage: "globe").font(.system(size: 13))
                }
                Link(destination: URL(string: "https://github.com/123onegit/onebook")!) {
                    Label("开源仓库", systemImage: "chevron.left.forwardslash.chevron.right").font(.system(size: 13))
                }
                Spacer()
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("ONEBOOK · 一书阅读器")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(Palette.text)
                Text("现代化简约电子书阅读器 · 丰富的插件功能。无账号、无广告、无遥测。安装包不内置任何书源。")
                    .font(.system(size: 12))
                    .foregroundColor(Palette.sub)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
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
        guard let u = app.makeBackupFile(), let d = try? Data(contentsOf: u) else {
            infoMsg = "导出失败，请重试"
            showInfoAlert = true
            return
        }
        if MacPanels.saveJSON(data: d, suggestedName: u.lastPathComponent) {
            app.showToast("已导出备份")
        }
    }

    private func importBackup() {
        guard let d = MacPanels.openJSON() else { return }
        infoMsg = app.importBackup(data: d)
        showInfoAlert = true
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
        lines.append("请前往官网下载页选择 macOS 版安装包（.dmg / .zip）覆盖安装。")
        return lines.joined(separator: "\n")
    }

    private func openUpdatePage() {
        if let u = updateInfo?.page, !u.isEmpty {
            MacPanels.openExternal(u)
        } else {
            MacPanels.openExternal("https://onebookreader.click/download.html")
        }
    }
}
