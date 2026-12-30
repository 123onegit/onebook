import SwiftUI

struct SourcesView: View {
    @EnvironmentObject var app: AppModel
    @State private var showAdd = false

    var body: some View {
        ZStack {
            Palette.bg.ignoresSafeArea()
            if app.sources.isEmpty {
                EmptyStateView(icon: "square.stack.3d.up",
                               title: "还没有书源",
                               message: "添加 Legado 格式书源：填写书源地址（单个书源 JSON 或订阅链接）或直接粘贴 JSON。安装包不内置任何书源。",
                               actionTitle: "添加书源") { showAdd = true }
            } else {
                List {
                    Section {
                        ForEach(app.sources) { s in
                            sourceRow(s)
                        }
                    } header: {
                        Text("共 \(app.sources.count) 个书源 · 已启用 \(app.sources.filter { $0.enabled }.count) 个")
                    } footer: {
                        Text("开启的书源越多，书城与搜索越慢；检测失败的书源会标红，可一键清理。")
                    }
                }
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
            }
        }
        .navigationTitle("书源管理")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showAdd = true } label: { Image(systemName: "plus") }
                    .accessibilityLabel("添加书源")
            }
        }
        .safeAreaInset(edge: .bottom) {
            if !app.sources.isEmpty {
                HStack(spacing: 12) {
                    Button {
                        app.startChecks(nil)
                        app.showToast("已开始检测全部书源…")
                    } label: {
                        Label("全部检测", systemImage: "checkmark.shield")
                    }
                    .buttonStyle(PrimaryButtonStyle(filled: false))

                    Button {
                        let n = app.cleanFailedSources()
                        app.showToast(n > 0 ? "已清理 \(n) 个失效书源" : "没有失效书源")
                    } label: {
                        Label("清理失效", systemImage: "trash")
                    }
                    .buttonStyle(PrimaryButtonStyle(color: Palette.danger, filled: false))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(.ultraThinMaterial)
            }
        }
        .sheet(isPresented: $showAdd) {
            AddSourceSheet()
        }
    }

    private func sourceRow(_ s: BookSource) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(s.name)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(Palette.text)
                    .lineLimit(1)
                healthBadge(s)
                Spacer(minLength: 4)
                Toggle("", isOn: Binding(get: { s.enabled }, set: { app.setSourceEnabled(s.url, $0) }))
                    .labelsHidden()
                    .tint(Palette.brand)
            }
            Text(s.url)
                .font(.system(size: 11))
                .foregroundColor(Palette.faint)
                .lineLimit(1)
            HStack(spacing: 6) {
                if !s.group.isEmpty { TagChip(text: s.group, color: Palette.sub) }
                if !s.comment.isEmpty {
                    Text(s.comment).font(.system(size: 11)).foregroundColor(Palette.sub).lineLimit(1)
                }
                if s.health == "fail" {
                    Text(s.healthMsg).font(.system(size: 11)).foregroundColor(Palette.danger).lineLimit(1)
                } else if s.health == "ok" && !s.healthMsg.isEmpty {
                    Text(s.healthMsg).font(.system(size: 11)).foregroundColor(Palette.ok).lineLimit(1)
                }
            }
        }
        .padding(.vertical, 4)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                app.removeSource(s.url)
            } label: {
                Label("删除", systemImage: "trash")
            }
            Button {
                app.startChecks([s.url])
            } label: {
                Label("检测", systemImage: "checkmark.shield")
            }
            .tint(Palette.brand)
        }
    }

    @ViewBuilder
    private func healthBadge(_ s: BookSource) -> some View {
        switch s.health {
        case "ok":
            TagChip(text: "正常", color: Palette.ok)
        case "fail":
            TagChip(text: "失败", color: Palette.danger)
        case "checking":
            HStack(spacing: 4) {
                ProgressView().scaleEffect(0.6)
                Text("检测中").font(.system(size: 11)).foregroundColor(Palette.sub)
            }
        default:
            TagChip(text: "未检测", color: Palette.faint)
        }
    }
}

struct AddSourceSheet: View {
    @EnvironmentObject var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var name = ""
    @State private var note = ""
    @State private var busy = false
    @State private var message: String? = nil
    @State private var ok = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("书源地址 / 粘贴书源 JSON（必填）", text: $address, axis: .vertical)
                        .lineLimit(4...10)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)
                        .font(.system(size: 14))
                } header: {
                    Text("地址")
                } footer: {
                    Text("可以填单个书源 JSON 的网址、订阅链接（JSON 数组），或直接把 Legado 书源 JSON 粘贴进来。")
                }
                Section("名称（选填）") {
                    TextField("仅单个书源生效", text: $name)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)
                }
                Section("备注（选填）") {
                    TextField("例如：备用、速度快", text: $note)
                }
                if let m = message {
                    Section {
                        Text(m).font(.system(size: 13)).foregroundColor(ok ? Palette.ok : Palette.danger)
                    }
                }
                Section {
                    Button {
                        submit()
                    } label: {
                        HStack {
                            Spacer()
                            if busy { ProgressView().tint(.white) }
                            Text(busy ? "正在导入…" : "添加并检测")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(.white)
                            Spacer()
                        }
                    }
                    .listRowBackground((busy || address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) ? Palette.faint : Palette.brand)
                    .disabled(busy || address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .navigationTitle("添加书源")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
            }
        }
    }

    private func submit() {
        busy = true
        message = nil
        let addr = address
        let nm = name
        let nt = note
        Task {
            let msg = await app.importSources(input: addr, name: nm, note: nt)
            busy = false
            ok = msg.contains("已添加") || msg.contains("已更新")
            message = msg
            if ok {
                app.showToast(msg)
                try? await Task.sleep(nanoseconds: 600_000_000)
                dismiss()
            }
        }
    }
}
