import Foundation

// MARK: - 规则上下文

struct EvalContext {
    var node: HNode?
    var json: Any?
    var document: HNode?
    var baseUrl: String
    var vars: [String: String]

    var rootNodes: [HNode] {
        if let n = node { return [n] }
        if let d = document { return [d] }
        return []
    }
}

// MARK: - JSONPath（轻量）

enum JsonPath {
    static func tokenize(_ path: String) -> [String] {
        var out: [String] = []
        var i = path.startIndex
        var sb = ""
        while i < path.endIndex {
            let c = path[i]
            if c == "." {
                if !sb.isEmpty { out.append(sb); sb = "" }
                let nxt = path.index(after: i)
                if nxt < path.endIndex && path[nxt] == "." {
                    out.append("..")
                    i = path.index(after: nxt)
                } else {
                    i = nxt
                }
            } else if c == "[" {
                if !sb.isEmpty { out.append(sb); sb = "" }
                if let end = path[i...].firstIndex(of: "]") {
                    out.append(String(path[i...end]))
                    i = path.index(after: end)
                } else {
                    i = path.index(after: i)
                }
            } else {
                sb.append(c)
                i = path.index(after: i)
            }
        }
        if !sb.isEmpty { out.append(sb) }
        return out
    }

    static func queryAll(_ root: Any, _ path: String) -> [Any] {
        var p = path.trimmingCharacters(in: .whitespacesAndNewlines)
        if p.hasPrefix("$") { p.removeFirst() }
        let tokens = tokenize(p)
        var current: [Any] = [root]
        var deep = false

        for t in tokens {
            if t == ".." { deep = true; continue }
            let deepMode = deep
            deep = false
            var next: [Any] = []

            if deepMode {
                let key = t.hasPrefix("[") ? t.trimmingCharacters(in: CharacterSet(charactersIn: "[]'\"")) : t
                func walk(_ n: Any, _ depth: Int) {
                    if depth > 12 { return }
                    if let arr = n as? [Any] {
                        if t == "[*]" || t == "*" || t == "[*].*" { next.append(contentsOf: arr) }
                        for it in arr { walk(it, depth + 1) }
                    } else if let d = n as? [String: Any] {
                        if t == "*" || t == "[*]" || t == "[*].*" { next.append(contentsOf: d.values) }
                        else if let v = d[key] { next.append(v) }
                        for (_, v) in d { walk(v, depth + 1) }
                    }
                }
                for node in current { walk(node, 0) }
                current = next
                continue
            }

            for node in current {
                if t == "[*]" || t == "[*].*" || t == "*" {
                    if let arr = node as? [Any] { next.append(contentsOf: arr) }
                    else if let d = node as? [String: Any] { next.append(contentsOf: d.values) }
                    continue
                }
                if t.hasPrefix("[") && t.hasSuffix("]") {
                    let inner = String(t.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
                    if let arr = node as? [Any] {
                        if inner.contains(":") {
                            let seg = inner.components(separatedBy: ":")
                            let len = arr.count
                            var start = Int(seg[0]) ?? 0
                            var end = seg.count > 1 ? (Int(seg[1]) ?? len) : len
                            if start < 0 { start += len }
                            if end < 0 { end += len }
                            start = max(0, min(len, start))
                            end = max(0, min(len, end))
                            if start < end { for i in start..<end { next.append(arr[i]) } }
                        } else if let idx = Int(inner) {
                            let i = idx < 0 ? arr.count + idx : idx
                            if i >= 0 && i < arr.count { next.append(arr[i]) }
                        }
                    } else if let d = node as? [String: Any] {
                        let key = inner.trimmingCharacters(in: CharacterSet(charactersIn: "'\""))
                        if let v = d[key] { next.append(v) }
                    }
                    continue
                }
                if let arr = node as? [Any] {
                    for item in arr {
                        if let d = item as? [String: Any], let v = d[t] { next.append(v) }
                    }
                } else if let d = node as? [String: Any], let v = d[t] {
                    next.append(v)
                }
            }
            current = next
        }
        return current
    }
}

// MARK: - Legado 规则求值

enum RuleEngine {
    static func applyVars(_ rule: String, _ vars: [String: String]) -> String {
        var r = rule
        for (k, v) in vars { r = r.replacingOccurrences(of: "{{\(k)}}", with: v) }
        return r
    }

    static func jsonString(_ v: Any) -> String {
        if v is NSNull { return "" }
        if let s = v as? String { return s }
        if let n = v as? NSNumber { return n.stringValue }
        return "\(v)"
    }

    /// 对单个字段求值
    static func evalString(_ rawRule: String, _ ctx: EvalContext, clean: Bool = true) -> String {
        var rule = applyVars(rawRule.trimmingCharacters(in: .whitespacesAndNewlines), ctx.vars)
        if rule.isEmpty { return "" }
        if rule.hasPrefix("@js:") || rule.hasPrefix("<js>") || rule.contains("<js>") { return "" }

        var post: [String] = []
        if let rng = rule.range(of: "##") {
            let after = String(rule[rng.upperBound...])
            rule = String(rule[..<rng.lowerBound])
            post = after.components(separatedBy: "###")
        }

        var result = ""
        if rule.contains("||") {
            for alt in rule.components(separatedBy: "||") {
                let v = evalBase(alt.trimmingCharacters(in: .whitespacesAndNewlines), ctx)
                if !v.isEmpty { result = v; break }
            }
        } else if rule.contains("&&") {
            result = rule.components(separatedBy: "&&")
                .map { evalBase($0.trimmingCharacters(in: .whitespacesAndNewlines), ctx) }
                .filter { !$0.isEmpty }
                .joined(separator: "\n")
        } else {
            result = evalBase(rule, ctx)
        }

        for part in post where !part.isEmpty {
            let segs = part.components(separatedBy: "##")
            let pat = segs[0]
            let rep = segs.count > 1 ? segs[1] : ""
            if !pat.isEmpty {
                result = regexReplace(result, pat, rep)
            }
        }
        return clean ? HTMLParser.cleanText(result) : result
    }

    private static func evalBase(_ rule: String, _ ctx: EvalContext) -> String {
        let r = rule.trimmingCharacters(in: .whitespacesAndNewlines)
        if r.isEmpty { return "" }
        if r.hasPrefix("<js>") || r.hasPrefix("@js:") || r.hasPrefix("js:") { return "" }

        // JSONPath
        if r.hasPrefix("$") {
            guard let json = ctx.json else { return "" }
            var path = r
            var attr: String? = nil
            if let at = r.lastIndex(of: "@"), r.distance(from: r.startIndex, to: at) > 0 {
                let tail = String(r[r.index(after: at)...]).lowercased()
                if ["text", "html", "owntext", "all"].contains(tail) || !tail.contains(".") {
                    // 仅当 @ 之后不像路径时按属性处理（"@text" 等）
                    if !tail.contains("[") && !tail.contains("$") {
                        attr = tail
                        path = String(r[..<at])
                    }
                }
            }
            let vals = JsonPath.queryAll(json, path).map { jsonString($0) }
            if let a = attr, a != "text" && a != "ownText" && a != "html" && a != "all" {
                return ""
            }
            return vals.filter { !$0.isEmpty }.joined(separator: "\n")
        }

        if r.hasPrefix("//") {
            // XPath 子集暂不支持（按未命中处理）
            return ""
        }

        let parts = r.components(separatedBy: "@")
        var nodes: [HNode] = ctx.rootNodes
        if !parts[0].isEmpty {
            nodes = CSS.selectJSoup(parts[0], in: ctx.rootNodes)
        }
        if parts.count == 1 {
            return nodes.map { HTMLParser.innerText($0) }.joined(separator: "\n")
        }

        for p in parts.dropFirst() {
            let step = p.trimmingCharacters(in: .whitespacesAndNewlines)
            if step.isEmpty { continue }
            let low = step.lowercased()
            if low == "text" {
                return nodes.map { HTMLParser.innerText($0) }.joined(separator: "\n")
            }
            if low == "owntext" {
                return nodes.map { HTMLParser.ownText($0) }.joined(separator: "\n")
            }
            if low == "html" || low == "all" {
                return nodes.map { HTMLParser.outerHTML($0) }.joined(separator: "\n")
            }
            if low.hasPrefix("abs:") {
                let attr = String(step.dropFirst(4)).lowercased()
                for n in nodes {
                    if let v = n.attrs[attr], !v.isEmpty { return HTTP.resolve(v, base: ctx.baseUrl) }
                }
                return ""
            }
            let isSelectorStep = low == "children" || low == "tag" || low == "class" || low == "id" || low == "*"
                || step.hasPrefix("tag.") || step.hasPrefix("class.") || step.hasPrefix("id.")
                || step.hasPrefix("text.") || step.hasPrefix("[") || step.hasPrefix("#") || step.hasPrefix(".")
                || step.contains(" ")
            if isSelectorStep {
                nodes = CSS.selectJSoup(step, in: nodes)
                if nodes.isEmpty { return "" }
                continue
            }
            let attr = low
            for n in nodes {
                if let v = n.attrs[attr], !v.isEmpty { return v }
            }
            return ""
        }
        return nodes.map { HTMLParser.innerText($0) }.joined(separator: "\n")
    }

    /// 列表规则求值（搜索结果 / 目录 / 发现页）
    static func evalList(_ rawRule: String, _ ctx: EvalContext) -> [EvalContext] {
        var rule = applyVars(rawRule.trimmingCharacters(in: .whitespacesAndNewlines), ctx.vars)
        if rule.isEmpty { return [] }
        if rule.hasPrefix("@js:") || rule.hasPrefix("<js>") { return [] }
        if let rng = rule.range(of: "##") { rule = String(rule[..<rng.lowerBound]) }
        var reverse = false
        if rule.hasPrefix("-") {
            reverse = true
            rule.removeFirst()
        }
        let t = rule.trimmingCharacters(in: .whitespacesAndNewlines)
        var out: [EvalContext] = []

        if t.hasPrefix("$") || t.hasPrefix("[") && t.contains("$") {
            if let json = ctx.json {
                let vals = JsonPath.queryAll(json, t)
                for v in vals {
                    var c = ctx
                    c.json = v
                    c.node = nil
                    out.append(c)
                }
            }
        } else {
            let parts = t.components(separatedBy: "@")
            var nodes: [HNode] = ctx.rootNodes
            if !parts[0].isEmpty { nodes = CSS.selectJSoup(parts[0], in: ctx.rootNodes) }
            var attrStep: String? = nil
            for p in parts.dropFirst() {
                let step = p.trimmingCharacters(in: .whitespacesAndNewlines)
                if step.isEmpty { continue }
                let low = step.lowercased()
                if low == "text" || low == "owntext" || low == "html" || low == "all" || low.hasPrefix("abs:") {
                    attrStep = low
                    break
                }
                nodes = CSS.selectJSoup(step, in: nodes)
                if nodes.isEmpty { break }
            }
            if let a = attrStep {
                for n in nodes {
                    var v = ""
                    if a == "text" { v = HTMLParser.innerText(n) }
                    else if a == "owntext" { v = HTMLParser.ownText(n) }
                    else if a == "html" || a == "all" { v = HTMLParser.outerHTML(n) }
                    else if a.hasPrefix("abs:") { v = n.attrs[String(a.dropFirst(4))] ?? "" }
                    let tn = HNode(tag: "#text", text: v)
                    var c = ctx
                    c.node = tn
                    c.json = nil
                    out.append(c)
                }
            } else {
                for n in nodes {
                    var c = ctx
                    c.node = n
                    c.json = nil
                    out.append(c)
                }
            }
        }
        return reverse ? Array(out.reversed()) : out
    }
}

// MARK: - URL 分析（Legado URL 格式）

struct AnalyzedURL {
    var url: String
    var method: String
    var body: Data?
    var charset: String
    var headers: [String: String]
}

enum URLAnalyzer {
    static func analyze(_ raw: String, source: BookSource, urlVars: [String: String], rawVars: [String: String]) -> AnalyzedURL? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { return nil }
        if let line = s.components(separatedBy: .newlines).map({ $0.trimmingCharacters(in: .whitespaces) }).first(where: { !$0.isEmpty }) {
            s = line
        }
        var opts: [String: Any] = [:]
        if let r = s.range(of: ",{") {
            let jsonText = String(s[r.lowerBound...].dropFirst())
            if let obj = try? JSONSerialization.jsonObject(with: Data(jsonText.utf8)), let d = obj as? [String: Any] {
                opts = d
                s = String(s[..<r.lowerBound])
            }
        }
        var url = RuleEngine.applyVars(s, urlVars)
        if url.hasPrefix("/") { url = HTTP.resolve(url, base: source.url) }
        let lower = url.lowercased()
        if !(lower.hasPrefix("http://") || lower.hasPrefix("https://")) { return nil }

        var method = anyStr(opts["method"]).uppercased()
        if method.isEmpty { method = "GET" }
        let charset = anyStr(opts["charset"])
        var headers = HTTP.parseHeaders(source.header)
        if let oh = opts["headers"] as? [String: Any] {
            for (k, v) in oh {
                var val = anyStr(v)
                if let r = val.firstIndex(of: "#") { val = String(val[..<r]) }
                val = val.trimmingCharacters(in: .whitespacesAndNewlines)
                if !val.isEmpty { headers[k] = val }
            }
        }
        var bodyData: Data? = nil
        let bodyStr = RuleEngine.applyVars(anyStr(opts["body"]), rawVars)
        if !bodyStr.isEmpty || method == "POST" {
            if method == "GET" { method = "POST" }
            bodyData = HTTP.encodeText(bodyStr, charset: charset)
            if headers.keys.first(where: { $0.lowercased() == "content-type" }) == nil {
                headers["Content-Type"] = charset.lowercased().contains("gb")
                    ? "application/x-www-form-urlencoded; charset=\(charset)"
                    : "application/x-www-form-urlencoded"
            }
        }
        return AnalyzedURL(url: url, method: method, body: bodyData, charset: charset, headers: headers)
    }
}
