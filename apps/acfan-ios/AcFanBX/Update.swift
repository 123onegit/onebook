import Foundation
import SwiftUI
import UIKit

// MARK: - 版本更新检查（读取官网下载页公布版本号，与 PC 版 src/main/update.js 同规则；只提示不自动更新）

func parseVersionParts(_ v: String) -> [Int] {
    var s = v.trimmingCharacters(in: .whitespacesAndNewlines)
    if s.hasPrefix("v") || s.hasPrefix("V") { s.removeFirst() }
    guard let range = s.range(of: "^\\d+(?:\\.\\d+){0,3}", options: .regularExpression) else { return [] }
    return s[range].split(separator: ".").map { Int($0) ?? 0 }
}

func compareVersions(_ a: String, _ b: String) -> Int {
    let pa = parseVersionParts(a)
    let pb = parseVersionParts(b)
    if pa.isEmpty || pb.isEmpty { return 0 }
    let len = max(pa.count, pb.count)
    for i in 0..<len {
        let x = i < pa.count ? pa[i] : 0
        let y = i < pb.count ? pb[i] : 0
        if x > y { return 1 }
        if x < y { return -1 }
    }
    return 0
}

/// 从官网页面 HTML 提取当前版本号：JSON-LD Version / softwareVersion → 「版本号 vX.Y.Z」→「安卓 vX.Y.Z」
func extractSiteVersion(_ html: String) -> String {
    if let m = Gooj.firstMatch("\"(?:software)?Version\"\\s*:\\s*\"v?(\\d+(?:\\.\\d+){1,3})\"", in: html), !m.isEmpty { return m }
    if let m = Gooj.firstMatch("版本号?\\s*[:：]?\\s*v(\\d+(?:\\.\\d+){1,3})", in: html), !m.isEmpty { return m }
    if let m = Gooj.firstMatch("安卓\\s*v(\\d+(?:\\.\\d+){1,3})", in: html), !m.isEmpty { return m }
    return ""
}

extension AppModel {

    /// 启动后 4.5 秒静默检查一次（不与首屏抢网络）；发现新版本弹一次「发现新版本」卡片
    func launchTasks() async {
        try? await Task.sleep(nanoseconds: 4_500_000_000)
        let r = await Self.performUpdateCheck(current: appVersion)
        prefs.updateInfo = r
        save()
        if r.ok, r.hasUpdate, r.latest != appVersion, r.latest != prefs.updateIgnored {
            updateDialog = UpdateDialog(latest: r.latest, current: appVersion)
        }
    }

    /// 先读下载页，没有版本号时回退官网页
    static func performUpdateCheck(current: String) async -> UpdateState {
        let at = nowMillis()
        do {
            let html = try await Gooj.fetchText(Gooj.updatePageURL)
            var latest = extractSiteVersion(html)
            if latest.isEmpty {
                let home = try await Gooj.fetchText(Gooj.siteURL)
                latest = extractSiteVersion(home)
            }
            if latest.isEmpty {
                return UpdateState(at: at, ok: false, latest: "", hasUpdate: false, error: "未能从官网获取版本号")
            }
            return UpdateState(at: at, ok: true, latest: latest, hasUpdate: compareVersions(latest, current) > 0, error: "")
        } catch {
            return UpdateState(at: at, ok: false, latest: "", hasUpdate: false, error: errText(error))
        }
    }

    /// 「我的 → 检查更新」手动触发
    @discardableResult
    func checkUpdateNow() async -> UpdateState {
        updateBusy = true
        let r = await Self.performUpdateCheck(current: appVersion)
        prefs.updateInfo = r
        save()
        if r.ok, r.hasUpdate, r.latest != appVersion, r.latest != prefs.updateIgnored {
            updateDialog = UpdateDialog(latest: r.latest, current: appVersion)
        }
        updateBusy = false
        return r
    }

    func ignoreUpdate(_ version: String) {
        prefs.updateIgnored = version
        save()
        updateDialog = nil
    }

    func openSite() {
        if let u = URL(string: Gooj.siteURL) { UIApplication.shared.open(u) }
    }
}
