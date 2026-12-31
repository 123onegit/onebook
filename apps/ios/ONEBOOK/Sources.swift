import Foundation

enum SourceError: LocalizedError {
    case message(String)

    var errorDescription: String? {
        switch self {
        case .message(let m): return m
        }
    }
}

struct Channel: Identifiable, Hashable {
    var name: String
    var url: String
    var id: String { name + "|" + url }
}

func withTimeout<T: Sendable>(_ seconds: TimeInterval, _ op: @escaping @Sendable () async throws -> T) async -> T? {
    await withTaskGroup(of: T?.self) { group in
        group.addTask { try? await op() }
        group.addTask {
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            return nil
        }
        let first = await group.next() ?? nil
        group.cancelAll()
        return first
    }
}

enum SourceEngine {

    // MARK: - 编码 / 解析工具

    /// 按书源字符集对搜索词做 URL 编码
    static func encodeKey(_ key: String, charset: String) -> String {
        let data: Data = charset.lowercased().contains("gb") ? HTTP.encodeText(key, charset: charset) : Data(key.utf8)
        var out = ""
        for b in data {
            if (b >= 0x30 && b <= 0x39) || (b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A) || b == 0x2D || b == 0x2E || b == 0x5F || b == 0x7E {
                out.append(Character(UnicodeScalar(b)))
            } else {
                out += String(format: "%%%02X", Int(b))
            }
        }
        return out
    }

    static func charsetOf(_ raw: String) -> String {
        regexFirst(raw, "\"charset\"\\s*:\\s*\"([^\"]+)\"") ?? ""
    }

    static func parseJSONIfAny(_ text: String) -> Any? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.hasPrefix("{") || t.hasPrefix("[") else { return nil }
        return try? JSONSerialization.jsonObject(with: Data(t.utf8), options: [.fragmentsAllowed])
    }

    static func dedupe(_ list: [BookMeta]) -> [BookMeta] {
        var seen = Set<String>()
        var out: [BookMeta] = []
        for m in list {
            let k = m.title.lowercased() + "|" + m.author.lowercased() + "|" + m.sourceUrl
            if seen.contains(k) { continue }
            seen.insert(k)
            out.append(m)
        }
        return out
    }

    // MARK: - 列表解析

    static func parseBooks(rule: SearchRule, html: String, url: String, json: Any?, vars: [String: String], source: BookSource) -> [BookMeta] {
        let doc = HTMLParser.parse(html)
        let ctx = EvalContext(node: nil, json: json, document: doc, baseUrl: url, vars: vars)
        let items = RuleEngine.evalList(rule.bookList, ctx)
        var out: [BookMeta] = []
        for it in items {
            let title = RuleEngine.evalString(rule.name, it)
            if title.isEmpty { continue }
            var meta = BookMeta()
            meta.title = title
            meta.author = RuleEngine.evalString(rule.author, it)
            meta.kind = RuleEngine.evalString(rule.kind, it)
            meta.wordCount = RuleEngine.evalString(rule.wordCount, it)
            meta.lastChapter = RuleEngine.evalString(rule.lastChapter, it)
            meta.intro = RuleEngine.evalString(rule.intro, it)
            let cover = RuleEngine.evalString(rule.coverUrl, it)
            meta.cover = HTTP.resolve(cover, base: it.baseUrl)
            let bu = RuleEngine.evalString(rule.bookUrl, it)
            meta.bookUrl = HTTP.resolve(bu, base: it.baseUrl)
            meta.sourceUrl = source.url
            meta.sourceName = source.name
            out.append(meta)
        }
        return out
    }

    // MARK: - 搜索

    static func fetchSearchPage(source: BookSource, key: String, page: Int, rawURL: String? = nil) async throws -> (html: String, url: String, json: Any?) {
        let raw = rawURL ?? source.searchUrl
        guard !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw SourceError.message("该源没有搜索地址") }
        let cs = charsetOf(raw)
        let encKey = encodeKey(key, charset: cs)
        let urlVars = ["key": encKey, "searchKey": encKey, "page": "\(page)", "searchPage": "\(page)"]
        let rawVars = ["key": key, "searchKey": key, "page": "\(page)", "searchPage": "\(page)"]
        guard let a = URLAnalyzer.analyze(raw, source: source, urlVars: urlVars, rawVars: rawVars) else {
            throw SourceError.message("搜索地址无效")
        }
        let res = try await HTTP.text(a.url, headers: a.headers, method: a.method, body: a.body, timeout: 12, charsetHint: a.charset)
        return (res.text, res.url, parseJSONIfAny(res.text))
    }

    static func search(source: BookSource, key: String, page: Int = 1) async throws -> [BookMeta] {
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k.isEmpty else { return [] }
        guard !source.searchUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw SourceError.message("该源没有搜索地址") }
        let (html, url, json) = try await fetchSearchPage(source: source, key: k, page: page)
        let vars = ["searchKey": k, "key": k, "page": "\(page)", "searchPage": "\(page)"]
        var list = parseBooks(rule: source.ruleSearch, html: html, url: url, json: json, vars: vars, source: source)
        let ck = source.ruleSearch.checkKeyWord.trimmingCharacters(in: .whitespacesAndNewlines)
        if !ck.isEmpty && !list.isEmpty {
            let filtered = list.filter { ($0.title + " " + $0.author).lowercased().contains(ck.lowercased()) || ($0.title + " " + $0.author).lowercased().contains(k.lowercased()) }
            if !filtered.isEmpty { list = filtered }
        }
        return dedupe(list)
    }

    static func searchAll(_ sources: [BookSource], key: String) async -> (results: [BookMeta], failed: Int) {
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if k.isEmpty { return ([], 0) }
        let list = sources.filter { $0.enabled && !$0.searchUrl.trimmingCharacters(in: .whitespaces).isEmpty }
        if list.isEmpty { return ([], 0) }
        var results: [BookMeta] = []
        var failed = 0
        await withTaskGroup(of: [BookMeta]?.self) { group in
            for s in list {
                group.addTask {
                    await withTimeout(14) { try await search(source: s, key: k) }
                }
            }
            for await r in group {
                if let r = r { results.append(contentsOf: r) } else { failed += 1 }
            }
        }
        return (dedupe(results), failed)
    }

    // MARK: - 发现页（书城）

    static func exploreChannels(_ s: BookSource) -> [Channel] {
        var out: [Channel] = []
        let raw = s.exploreUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.isEmpty {
            if !s.searchUrl.isEmpty {
                let k = s.ruleExplore.checkKeyWord.isEmpty ? (s.ruleSearch.checkKeyWord.isEmpty ? "我的" : s.ruleSearch.checkKeyWord) : s.ruleExplore.checkKeyWord
                out.append(Channel(name: "热门", url: "__search__:" + k))
            }
            return out
        }
        if raw.hasPrefix("[") {
            if let arr = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [[String: Any]] {
                for d in arr {
                    let n = anyStr(d["title"]).isEmpty ? anyStr(d["name"]) : anyStr(d["title"])
                    let u = anyStr(d["url"])
                    if !u.isEmpty { out.append(Channel(name: n.isEmpty ? "栏目" : n, url: u)) }
                }
            }
            return out
        }
        for line in raw.components(separatedBy: .newlines) {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.isEmpty { continue }
            if let r = t.range(of: "::") {
                let n = String(t[..<r.lowerBound]).trimmingCharacters(in: .whitespaces)
                let u = String(t[r.upperBound...]).trimmingCharacters(in: .whitespaces)
                if !u.isEmpty { out.append(Channel(name: n.isEmpty ? "栏目" : n, url: u)) }
            } else if let comma = t.firstIndex(of: ","), !t.contains("://") || t.hasPrefix("http") == false {
                let n = String(t[..<comma]).trimmingCharacters(in: .whitespaces)
                let u = String(t[t.index(after: comma)...]).trimmingCharacters(in: .whitespaces)
                if !n.isEmpty && (u.hasPrefix("/") || u.hasPrefix("http")) { out.append(Channel(name: n, url: u)) }
            }
        }
        if out.isEmpty && !s.searchUrl.isEmpty {
            out.append(Channel(name: "热门", url: "__search__:我的"))
        }
        return out
    }

    static func explore(source: BookSource, channel: Channel, page: Int) async throws -> [BookMeta] {
        if channel.url.hasPrefix("__search__:") {
            let k = String(channel.url.dropFirst("__search__:".count))
            let rule = source.ruleExplore.bookList.isEmpty ? source.ruleSearch : source.ruleExplore
            let (html, url, json) = try await fetchSearchPage(source: source, key: k, page: page)
            let vars = ["searchKey": k, "key": k, "page": "\(page)", "searchPage": "\(page)"]
            return dedupe(parseBooks(rule: rule, html: html, url: url, json: json, vars: vars, source: source))
        }
        let rawVars = ["page": "\(page)", "searchPage": "\(page)", "searchKey": source.ruleExplore.checkKeyWord, "key": source.ruleExplore.checkKeyWord]
        var urlVars: [String: String] = [:]
        for (k, v) in rawVars { urlVars[k] = HTTP.encode(v) }
        guard let a = URLAnalyzer.analyze(channel.url, source: source, urlVars: urlVars, rawVars: rawVars) else {
            throw SourceError.message("栏目地址无效")
        }
        let res = try await HTTP.text(a.url, headers: a.headers, method: a.method, body: a.body, timeout: 12, charsetHint: a.charset)
        let rule = source.ruleExplore.bookList.isEmpty ? source.ruleSearch : source.ruleExplore
        let list = parseBooks(rule: rule, html: res.text, url: res.url, json: parseJSONIfAny(res.text), vars: rawVars, source: source)
        return dedupe(list)
    }

    // MARK: - 详情 / 目录 / 正文

    static func bookInfo(source: BookSource, bookUrl: String) async -> BookMeta? {
        let headers = HTTP.parseHeaders(source.header)
        guard let res = try? await HTTP.text(bookUrl, headers: headers) else { return nil }
        let doc = HTMLParser.parse(res.text)
        let ctx = EvalContext(node: nil, json: nil, document: doc, baseUrl: res.url, vars: ["bookUrl": res.url])
        let info = source.ruleBookInfo
        var meta = BookMeta()
        meta.bookUrl = res.url
        meta.sourceUrl = source.url
        meta.sourceName = source.name
        meta.title = RuleEngine.evalString(info.name, ctx)
        meta.author = RuleEngine.evalString(info.author, ctx)
        meta.kind = RuleEngine.evalString(info.kind, ctx)
        meta.wordCount = RuleEngine.evalString(info.wordCount, ctx)
        meta.lastChapter = RuleEngine.evalString(info.lastChapter, ctx)
        meta.intro = RuleEngine.evalString(info.intro, ctx)
        let cover = RuleEngine.evalString(info.coverUrl, ctx)
        meta.cover = HTTP.resolve(cover, base: res.url)
        if meta.title.isEmpty && meta.author.isEmpty && meta.intro.isEmpty { return nil }
        return meta
    }

    static func parseToc(source: BookSource, html: String, url: String, bookUrl: String) -> [Chapter] {
        let doc = HTMLParser.parse(html)
        let ctx = EvalContext(node: nil, json: nil, document: doc, baseUrl: url, vars: ["bookUrl": bookUrl])
        let items = RuleEngine.evalList(source.ruleToc.chapterList, ctx)
        var out: [Chapter] = []
        var seen = Set<String>()
        for it in items {
            let name = RuleEngine.evalString(source.ruleToc.chapterName, it)
            let u = RuleEngine.evalString(source.ruleToc.chapterUrl, it)
            if name.isEmpty && u.isEmpty { continue }
            let full = HTTP.resolve(u, base: it.baseUrl)
            let key = name + "|" + full
            if seen.contains(key) { continue }
            seen.insert(key)
            out.append(Chapter(index: out.count, title: name.isEmpty ? "第 \(out.count + 1) 章" : name, url: full))
        }
        return out
    }

    static func toc(source: BookSource, bookUrl: String, note: String = "") async throws -> (chapters: [Chapter], tocUrl: String) {
        let headers = HTTP.parseHeaders(source.header)
        var finalTocUrl = ""
        var detailHTML = ""
        var detailURL = bookUrl
        let info = source.ruleBookInfo
        let cl = source.ruleToc.chapterList.trimmingCharacters(in: .whitespacesAndNewlines)

        // 1) 目录与详情同页或需要从详情页取目录地址
        let detailRes = try? await HTTP.text(bookUrl, headers: headers)
        if let r = detailRes {
            detailHTML = r.text
            detailURL = r.url
            let doc = HTMLParser.parse(r.text)
            let ctx = EvalContext(node: nil, json: nil, document: doc, baseUrl: r.url, vars: ["bookUrl": r.url])
            if info.tocUrl.trimmingCharacters(in: .whitespaces).isEmpty == false {
                let tu = RuleEngine.evalString(info.tocUrl, ctx, clean: false).trimmingCharacters(in: .whitespacesAndNewlines)
                if tu.lowercased().hasPrefix("http") || tu.hasPrefix("/") {
                    finalTocUrl = HTTP.resolve(tu, base: r.url)
                }
            }
            if finalTocUrl.isEmpty {
                let chapters = parseToc(source: source, html: r.text, url: r.url, bookUrl: bookUrl)
                if !chapters.isEmpty { return (chapters, r.url) }
                // chapterList 直接写成了目录地址
                if !cl.isEmpty && !cl.contains("@") && !cl.contains(" ") && (cl.lowercased().hasPrefix("http") || cl.hasPrefix("/")) {
                    finalTocUrl = HTTP.resolve(cl, base: r.url)
                }
            }
        }
        if finalTocUrl.isEmpty { finalTocUrl = bookUrl }

        // 2) 拉目录页
        guard let res = try? await HTTP.text(finalTocUrl, headers: headers) else {
            throw SourceError.message("目录加载失败：网络请求失败")
        }
        var chapters = parseToc(source: source, html: res.text, url: res.url, bookUrl: bookUrl)
        if chapters.isEmpty && finalTocUrl != detailURL && !detailHTML.isEmpty {
            let c2 = parseToc(source: source, html: detailHTML, url: detailURL, bookUrl: bookUrl)
            if !c2.isEmpty { chapters = c2 }
        }
        if chapters.isEmpty {
            throw SourceError.message("目录为空：书源规则不兼容（可能含 JS 规则）或站点已改版")
        }
        return (chapters, res.url.isEmpty ? finalTocUrl : res.url)
    }

    static func polishContent(_ raw: String) -> String {
        var text = HTMLParser.cleanText(raw)
        // 去掉常见的站点水印行
        let junk = ["请记住本书", "请记住本站", "最新章节", "手机版阅读网址", "笔趣阁", "本章未完", "点击下一页继续阅读", "加入书签", "投推荐票"]
        let lines = text.components(separatedBy: "\n")
        var kept: [String] = []
        for line in lines {
            let t = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.isEmpty { continue }
            if t.count <= 28 && junk.contains(where: { t.contains($0) }) { continue }
            kept.append(t)
        }
        text = kept.joined(separator: "\n")
        return text
    }

    static func content(source: BookSource, chapter: Chapter, bookUrl: String) async throws -> String {
        let url = chapter.url
        guard !url.isEmpty else { throw SourceError.message("章节地址为空") }
        let headers = HTTP.parseHeaders(source.header)
        let res: (text: String, url: String, contentType: String)
        do { res = try await HTTP.text(url, headers: headers) }
        catch { throw SourceError.message("正文加载失败：\(error.localizedDescription)") }
        let doc = HTMLParser.parse(res.text)
        let ctx = EvalContext(node: nil, json: nil, document: doc, baseUrl: res.url, vars: ["bookUrl": bookUrl, "chapterUrl": url, "title": chapter.title])
        var text = RuleEngine.evalString(source.ruleContent.content, ctx)
        if text.isEmpty {
            throw SourceError.message("正文为空：书源规则不兼容（可能含 JS 规则）或站点已改版")
        }
        // 正文分页：只追一页
        let nextRule = source.ruleContent.nextContentUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        if !nextRule.isEmpty {
            let nextRaw = RuleEngine.evalString(nextRule, ctx).trimmingCharacters(in: .whitespacesAndNewlines)
            let nextURL = HTTP.resolve(nextRaw, base: res.url)
            if !nextURL.isEmpty && nextURL != res.url, let r2 = try? await HTTP.text(nextURL, headers: headers) {
                let doc2 = HTMLParser.parse(r2.text)
                let ctx2 = EvalContext(node: nil, json: nil, document: doc2, baseUrl: r2.url, vars: ctx.vars)
                let more = RuleEngine.evalString(source.ruleContent.content, ctx2)
                if !more.isEmpty { text += "\n" + more }
            }
        }
        // 源自定义替换规则（Legado：##正则##替换，批量用 ### 分隔）
        let rr = source.ruleContent.replaceRegex.trimmingCharacters(in: .whitespacesAndNewlines)
        if !rr.isEmpty {
            var rest = rr
            if rest.hasPrefix("##") { rest.removeFirst(2) }
            for part in rest.components(separatedBy: "###") where !part.isEmpty {
                let segs = part.components(separatedBy: "##")
                if !segs[0].isEmpty {
                    text = regexReplace(text, segs[0], segs.count > 1 ? segs[1] : "")
                }
            }
        }
        return polishContent(text)
    }

    // MARK: - 深度检测

    static func deepCheck(_ s: BookSource) async -> (ok: Bool, msg: String) {
        var picked: BookMeta? = nil
        let channels = exploreChannels(s)
        let hasExplore = s.enabledExplore && !s.exploreUrl.trimmingCharacters(in: .whitespaces).isEmpty
        if hasExplore, let ch = channels.first {
            if let list = await withTimeout(14, { try await explore(source: s, channel: ch, page: 1) }), let first = list.first {
                picked = first
            }
        }
        if picked == nil && !s.searchUrl.trimmingCharacters(in: .whitespaces).isEmpty {
            let key = s.ruleSearch.checkKeyWord.isEmpty ? "我的" : s.ruleSearch.checkKeyWord
            if let list = await withTimeout(14, { try await search(source: s, key: key) }), let first = list.first {
                picked = first
            }
        }
        guard let book = picked else { return (false, "搜索/发现页没有结果") }
        guard let tocRes = await withTimeout(16, { try await toc(source: s, bookUrl: book.bookUrl) }) else {
            return (false, "目录加载失败或超时")
        }
        guard let firstChapter = tocRes.chapters.first else { return (false, "目录为空") }
        guard let body = await withTimeout(16, { try await content(source: s, chapter: firstChapter, bookUrl: book.bookUrl) }), body.count >= 20 else {
            return (false, "正文加载失败或为空")
        }
        return (true, "正常 · 目录 \(tocRes.chapters.count) 章")
    }
}
