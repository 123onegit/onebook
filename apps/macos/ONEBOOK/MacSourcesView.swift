import SwiftUI

struct MacSourcesView: View {
    @EnvironmentObject var app: AppModel
    @State private var showAdd = false

    var body: some View {
        ZStack {
            Palette.bg.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 0) {
                header
                if app.sources.isEmpty {
                    EmptyStateView(icon: "square.stack.3d.up",
                                   title: "还没有书源",
                                   message: "添加 Legado 格式书源：填写书源地址（单个书源 JSON 或订阅链接）或直接粘贴 JSON。安装包不内置任何书源。",
                                   actionTitle: "添加书源",
                                   action: { showAdd = true })
                } else {
                    ScrollView {
                        LazyVStack(spacing: 10) {
                            ForEach(app.sources) { s in
                                sourceRow(s)
                            }
                        }
                        .padding(.horizontal, 24)
                        .padding(.top, 4)
                        .padding(.bottom, 20)
                    }
                    footerBar
                }
            }

            if showAdd {
                Color.black.opacity(0.34)
                    .ignoresSafeArea()
                    .onTapGesture { showAdd = false }
                AddSourcePanel(onClose: { showAdd = false })
            }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text("书源管理")
                .font(.system(size: 24, weight: .bold))
                .foregroundColor(Palette.text)
            Text("共 \(app.sources.count) 个 · 已启用 \(app.sources.filter { $0.enabled }.count) 个")
                .font(.system(size: 12))
                .foregroundColor(Palette.faint)
            Spacer()
            Button {
                showAdd = true
            } label: {
                Label("添加书源", systemImage: "plus")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 14)
                    .frame(height: 34)
                    .background(Palette.brand, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 24)
        .padding(.top, 18)
        .padding(.bottom, 12)
    }

    private var footerBar: some View {
        VStack(spacing: 8) {
            Divider().overlay(Palette.line)
            HStack(spacing: 12) {
                Text("开启的书源越多，书城与搜索越慢；检测失败的书源会标红，可一键清理。")
                    .font(.system(size: 12))
                    .foregroundColor(Palette.faint)
                Spacer()
                Button {
                    app.startChecks(nil)
                    app.showToast("已开始检测全部书源…")
                } label: {
                    Label("全部检测", systemImage: "checkmark.shield")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(Palette.brand)
                        .padding(.horizontal, 14)
                        .frame(height: 34)
                        .background(Palette.brand.opacity(0.1), in: Capsule())
                }
                .buttonStyle(.plain)
                Button {
                    let n = app.cleanFailedSources()
                    app.showToast(n > 0 ? "已清理 \(n) 个失效书源" : "没有失效书源")
                } label: {
                    Label("清理失效", systemImage: "trash")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(Palette.danger)
                        .padding(.horizontal, 14)
                        .frame(height: 34)
                        .background(Palette.danger.opacity(0.1), in: Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 12)
            .padding(.top, 6)
        }
        .background(Color(hex: 0xF7F8FA))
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
                Button {
                    app.startChecks([s.url])
                    app.showToast("已开始检测「\(s.name)」…")
                } label: {
                    Image(systemName: "checkmark.shield")
                        .font(.system(size: 13))
                        .foregroundColor(Palette.brand)
                        .frame(width: 30, height: 30)
                        .background(Palette.brandSoft, in: Circle())
                }
                .buttonStyle(.plain)
                .help("检测该源")

                Toggle("", isOn: Binding(get: { s.enabled }, set: { app.setSourceEnabled(s.url, $0) }))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .tint(Palette.brand)

                Button {
                    app.removeSource(s.url)
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 13))
                        .foregroundColor(Palette.danger)
                        .frame(width: 30, height: 30)
                        .background(Palette.danger.opacity(0.1), in: Circle())
                }
                .buttonStyle(.plain)
                .help("删除该书源")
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
                Spacer(minLength: 0)
            }
        }
        .padding(14)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Palette.line, lineWidth: 0.6))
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

struct AddSourcePanel: View {
    @EnvironmentObject var app: AppModel
    let onClose: () -> Void

    @State private var address = ""
    @State private var name = ""
    @State private var note = ""
    @State private var busy = false
    @State private var message: String? = nil
    @State private var ok = false

    private var canSubmit: Bool {
        !busy && !address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("添加书源")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(Palette.text)
                Spacer()
                Button {
                    onClose()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Palette.sub)
                        .frame(width: 28, height: 28)
                        .background(Color(hex: 0xF1F4F8), in: Circle())
                }
                .buttonStyle(.plain)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("地址（必填）")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(Palette.faint)
                TextEditor(text: $address)
                    .font(.system(size: 13))
                    .frame(height: 130)
                    .padding(6)
                    .background(Palette.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Palette.line, lineWidth: 0.8))
                Text("可以填单个书源 JSON 的网址、订阅链接（JSON 数组），或直接把 Legado 书源 JSON 粘贴进来。")
                    .font(.system(size: 11))
                    .foregroundColor(Palette.faint)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("名称（选填）")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(Palette.faint)
                TextField("仅单个书源生效", text: $name)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .padding(.horizontal, 10)
                    .frame(height: 36)
                    .background(Palette.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Palette.line, lineWidth: 0.8))
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("备注（选填）")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(Palette.faint)
                TextField("例如：备用、速度快", text: $note)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .padding(.horizontal, 10)
                    .frame(height: 36)
                    .background(Palette.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Palette.line, lineWidth: 0.8))
            }

            if let m = message {
                Text(m)
                    .font(.system(size: 13))
                    .foregroundColor(ok ? Palette.ok : Palette.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 10) {
                Button {
                    onClose()
                } label: {
                    Text("取消")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(Color(hex: 0x3A4A5A))
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(Color(hex: 0xF1F4F8), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)

                Button {
                    submit()
                } label: {
                    HStack(spacing: 6) {
                        if busy { ProgressView().tint(.white).scaleEffect(0.75) }
                        Text(busy ? "正在导入…" : "添加并检测")
                            .font(.system(size: 15, weight: .semibold))
                    }
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .background(canSubmit ? Palette.brand : Palette.faint, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(!canSubmit)
            }
            .padding(.top, 4)
        }
        .padding(22)
        .frame(width: 560)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Palette.card))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Palette.line, lineWidth: 0.6))
        .shadow(color: Color.black.opacity(0.22), radius: 30, x: 0, y: 12)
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
                onClose()
            }
        }
    }
}
