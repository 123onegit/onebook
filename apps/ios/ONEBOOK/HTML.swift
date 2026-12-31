import Foundation

// MARK: - 轻量 HTML DOM

final class HNode {
    var tag: String              // 小写标签名；"#text" 文本；"#document" 文档根
    var attrs: [String: String]
    var children: [HNode]
    weak var parent: HNode?
    var text: String

    init(tag: String, attrs: [String: String] = [:], text: String = "", children: [HNode] = []) {
        self.tag = tag
        self.attrs = attrs
        self.children = children
        self.text = text
    }

    var isText: Bool { tag == "#text" }
    var isElement: Bool { !isText && !tag.hasPrefix("#") }
}

struct CSSSimple {
    var tag: String? = nil
    var id: String? = nil
    var classes: [String] = []
    var notClasses: [String] = []
    var attrs: [(String, String, String)] = []
    var firstChild: Bool = false
    var lastChild: Bool = false
    var textContains: String? = nil
}

enum HTMLParser {
    static let voidTags: Set<String> = ["area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "param", "source", "track", "wbr"]
    static let rawTags: Set<String> = ["script", "style", "textarea", "title"]
    static let blockTags: Set<String> = ["p", "div", "li", "ul", "ol", "h1", "h2", "h3", "h4", "h5", "h6", "tr", "table",
                                         "section", "article", "blockquote", "pre", "dd", "dt", "dl", "header", "footer",
                                         "nav", "aside", "main", "figure", "figcaption", "td", "th", "tbody", "thead", "tfoot"]

    // MARK: 解析

    static func parse(_ html: String) -> HNode {
        let root = HNode(tag: "#document")
        var stack: [HNode] = [root]
        let chars = Array(html)
        let n = chars.count
        var i = 0
        var textBuf = ""

        func flushText() {
            if textBuf.isEmpty { return }
            let t = decodeEntities(textBuf)
            textBuf = ""
            if t.isEmpty { return }
            let node = HNode(tag: "#text", text: t)
            node.parent = stack.last
            stack.last?.children.append(node)
        }

        while i < n {
            let c = chars[i]
            if c != "<" {
                textBuf.append(c)
                i += 1
                continue
            }
            // "<!"
            if i + 1 < n && chars[i + 1] == "!" {
                if i + 3 < n && chars[i + 2] == "-" && chars[i + 3] == "-" {
                    i += 4
                    while i + 2 < n && !(chars[i] == "-" && chars[i + 1] == "-" && chars[i + 2] == ">") { i += 1 }
                    i = min(n, i + 3)
                } else {
                    while i < n && chars[i] != ">" { i += 1 }
                    i = min(n, i + 1)
                }
                continue
            }
            // "<?"
            if i + 1 < n && chars[i + 1] == "?" {
                while i < n && chars[i] != ">" { i += 1 }
                i = min(n, i + 1)
                continue
            }
            // 闭合标签
            if i + 1 < n && chars[i + 1] == "/" {
                var j = i + 2
                var name = ""
                while j < n && chars[j] != ">" {
                    if chars[j].isWhitespace { if !name.isEmpty { break } } else { name.append(chars[j]) }
                    j += 1
                }
                while j < n && chars[j] != ">" { j += 1 }
                i = min(n, j + 1)
                flushText()
                let tag = name.lowercased()
                if let idx = stack.lastIndex(where: { $0.tag == tag }), idx > 0 {
                    stack.removeSubrange(idx..<stack.count)
                }
                continue
            }
            // 开始标签
            if i + 1 < n && chars[i + 1].isLetter {
                var j = i + 1
                var name = ""
                while j < n && !chars[j].isWhitespace && chars[j] != ">" && chars[j] != "/" {
                    name.append(chars[j])
                    j += 1
                }
                let tag = name.lowercased()
                var attrs: [String: String] = [:]
                var selfClose = false
                while j < n {
                    while j < n && chars[j].isWhitespace { j += 1 }
                    if j >= n { break }
                    if chars[j] == ">" { j += 1; break }
                    if chars[j] == "/" { selfClose = true; j += 1; continue }
                    var an = ""
                    while j < n && !chars[j].isWhitespace && chars[j] != "=" && chars[j] != ">" && chars[j] != "/" {
                        an.append(chars[j])
                        j += 1
                    }
                    while j < n && chars[j].isWhitespace { j += 1 }
                    var av = ""
                    if j < n && chars[j] == "=" {
                        j += 1
                        while j < n && chars[j].isWhitespace { j += 1 }
                        if j < n && (chars[j] == "\"" || chars[j] == "'") {
                            let q = chars[j]
                            j += 1
                            while j < n && chars[j] != q { av.append(chars[j]); j += 1 }
                            if j < n { j += 1 }
                        } else {
                            while j < n && !chars[j].isWhitespace && chars[j] != ">" { av.append(chars[j]); j += 1 }
                        }
                    }
                    if !an.isEmpty { attrs[an.lowercased()] = decodeEntities(av) }
                }
                flushText()
                i = j
                let node = HNode(tag: tag, attrs: attrs)
                node.parent = stack.last
                stack.last?.children.append(node)

                if !tag.isEmpty && rawTags.contains(tag) && !selfClose {
                    var raw = ""
                    var k = i
                    let closePat = Array("</" + tag)
                    while k < n {
                        if chars[k] == "<" && k + closePat.count <= n {
                            var matched = true
                            for (o, ch) in closePat.enumerated() {
                                if chars[k + o].lowercased() != String(ch) { matched = false; break }
                            }
                            if matched { break }
                        }
                        raw.append(chars[k])
                        k += 1
                    }
                    if !raw.isEmpty {
                        let decoded = (tag == "title" || tag == "textarea") ? decodeEntities(raw) : raw
                        let tn = HNode(tag: "#text", text: decoded)
                        tn.parent = node
                        node.children.append(tn)
                    }
                    while k < n && chars[k] != ">" { k += 1 }
                    i = min(n, k + 1)
                } else if !selfClose && !voidTags.contains(tag) && !tag.isEmpty {
                    stack.append(node)
                }
                continue
            }
            // 普通 "<"
            textBuf.append(c)
            i += 1
        }
        flushText()
        return root
    }

    // MARK: 实体

    static func decodeEntities(_ s: String) -> String {
        guard s.contains("&") else { return s }
        var out = ""
        var i = s.startIndex
        while i < s.endIndex {
            let c = s[i]
            if c == "&" {
                let after = s.index(after: i)
                if let semi = s[after...].prefix(12).firstIndex(of: ";") {
                    let ent = String(s[after..<semi])
                    if let rep = entityValue(ent) {
                        out += rep
                        i = s.index(after: semi)
                        continue
                    }
                }
            }
            out.append(c)
            i = s.index(after: i)
        }
        return out
    }

    static func entityValue(_ ent: String) -> String? {
        if ent.hasPrefix("#") {
            let body = String(ent.dropFirst())
            let v: UInt32?
            if body.hasPrefix("x") || body.hasPrefix("X") { v = UInt32(body.dropFirst(), radix: 16) }
            else { v = UInt32(body) }
            if let v = v, let sc = UnicodeScalar(v) { return String(Character(sc)) }
            return nil
        }
        let map: [String: String] = ["nbsp": " ", "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'",
                                     "ldquo": "“", "rdquo": "”", "lsquo": "‘", "rsquo": "’", "mdash": "—", "ndash": "–",
                                     "hellip": "…", "middot": "·", "copy": "©", "reg": "®", "times": "×", "divide": "÷",
                                     "emsp": " ", "ensp": " ", "thinsp": " ", "laquo": "«", "raquo": "»", "bull": "•",
                                     "deg": "°", "zwj": "", "zwnj": "", "shy": ""]
        return map[ent.lowercased()]
    }

    // MARK: 文本 / 序列化

    static func innerText(_ node: HNode) -> String {
        if node.isText { return node.text }
        var out = ""
        func walk(_ x: HNode) {
            if x.isText { out += x.text; return }
            let t = x.tag
            if t == "script" || t == "style" || t == "noscript" { return }
            if t == "br" { out += "\n"; return }
            let block = blockTags.contains(t)
            if block { out += "\n" }
            for c in x.children { walk(c) }
            if block { out += "\n" }
        }
        walk(node)
        return out
    }

    static func ownText(_ node: HNode) -> String {
        var out = ""
        for c in node.children {
            if c.isText { out += c.text }
            else if c.tag == "br" { out += "\n" }
        }
        return out
    }

    static func outerHTML(_ node: HNode) -> String {
        if node.isText { return node.text }
        if node.tag == "#document" { return node.children.map { outerHTML($0) }.joined() }
        var s = "<" + node.tag
        for (k, v) in node.attrs {
            s += " " + k + "=\"" + v.replacingOccurrences(of: "\"", with: "&quot;") + "\""
        }
        s += ">"
        if voidTags.contains(node.tag) { return s }
        for c in node.children { s += outerHTML(c) }
        s += "</" + node.tag + ">"
        return s
    }

    /// 合并空白、去掉空行
    static func cleanText(_ raw: String) -> String {
        if raw.isEmpty { return "" }
        let unified = raw.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\u{00A0}", with: " ")
            .replacingOccurrences(of: "\u{3000}", with: " ")
        var lines: [String] = []
        for line in unified.components(separatedBy: "\n") {
            let t = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.isEmpty { continue }
            lines.append(t)
        }
        return lines.joined(separator: "\n")
    }

    static func allElements(_ root: HNode) -> [HNode] {
        var out: [HNode] = []
        func walk(_ n: HNode) {
            for c in n.children {
                if c.isText { continue }
                out.append(c)
                walk(c)
            }
        }
        walk(root)
        return out
    }
}

// MARK: - CSS 选择器

enum CSS {
    static func isIdentChar(_ c: Character) -> Bool {
        if c.isLetter || c.isNumber { return true }
        return c == "-" || c == "_" || c == "!"
    }

    static func classList(_ n: HNode) -> [String] {
        (n.attrs["class"] ?? "").split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" }).map(String.init)
    }

    static func parseGroup(_ sel: String) -> [(comb: String, simple: CSSSimple)] {
        var out: [(comb: String, simple: CSSSimple)] = []
        let chars = Array(sel)
        var i = 0
        var comb = " "
        var cur = CSSSimple()
        var has = false

        func flush() {
            if has {
                out.append((out.isEmpty ? "" : comb, cur))
                cur = CSSSimple()
                has = false
                comb = " "
            }
        }

        while i < chars.count {
            let c = chars[i]
            if c == ">" {
                flush()
                comb = ">"
                i += 1
                continue
            }
            if c.isWhitespace {
                var j = i
                while j < chars.count && chars[j].isWhitespace { j += 1 }
                if j < chars.count && chars[j] == ">" { i = j; continue }
                flush()
                i = j
                continue
            }
            if c == "#" {
                var v = ""
                i += 1
                while i < chars.count && isIdentChar(chars[i]) { v.append(chars[i]); i += 1 }
                cur.id = v
                has = true
                continue
            }
            if c == "." {
                var v = ""
                i += 1
                while i < chars.count && isIdentChar(chars[i]) { v.append(chars[i]); i += 1 }
                cur.classes.append(v)
                has = true
                continue
            }
            if c == "[" {
                var inner = ""
                i += 1
                while i < chars.count && chars[i] != "]" { inner.append(chars[i]); i += 1 }
                i += 1
                let cleaned = inner.replacingOccurrences(of: "\"", with: "").replacingOccurrences(of: "'", with: "").trimmingCharacters(in: .whitespaces)
                if let r = cleaned.range(of: "*=") {
                    cur.attrs.append((String(cleaned[..<r.lowerBound]).trimmingCharacters(in: .whitespaces), "*=", String(cleaned[r.upperBound...]).trimmingCharacters(in: .whitespaces)))
                } else if let r = cleaned.range(of: "^=") {
                    cur.attrs.append((String(cleaned[..<r.lowerBound]).trimmingCharacters(in: .whitespaces), "^=", String(cleaned[r.upperBound...]).trimmingCharacters(in: .whitespaces)))
                } else if let r = cleaned.range(of: "$=") {
                    cur.attrs.append((String(cleaned[..<r.lowerBound]).trimmingCharacters(in: .whitespaces), "$=", String(cleaned[r.upperBound...]).trimmingCharacters(in: .whitespaces)))
                } else if let r = cleaned.range(of: "=") {
                    cur.attrs.append((String(cleaned[..<r.lowerBound]).trimmingCharacters(in: .whitespaces), "=", String(cleaned[r.upperBound...]).trimmingCharacters(in: .whitespaces)))
                } else {
                    cur.attrs.append((cleaned, "exist", ""))
                }
                has = true
                continue
            }
            if c == ":" {
                var name = ""
                i += 1
                while i < chars.count && isIdentChar(chars[i]) { name.append(chars[i]); i += 1 }
                var arg = ""
                if i < chars.count && chars[i] == "(" {
                    i += 1
                    while i < chars.count && chars[i] != ")" { arg.append(chars[i]); i += 1 }
                    if i < chars.count { i += 1 }
                }
                let lname = name.lowercased()
                if lname == "not" && arg.hasPrefix(".") { cur.notClasses.append(String(arg.dropFirst())) }
                else if lname == "first-child" { cur.firstChild = true }
                else if lname == "last-child" { cur.lastChild = true }
                has = true
                continue
            }
            if c == "*" {
                i += 1
                has = true
                continue
            }
            if isIdentChar(c) {
                var v = ""
                while i < chars.count && isIdentChar(chars[i]) { v.append(chars[i]); i += 1 }
                cur.tag = v.lowercased()
                has = true
                continue
            }
            i += 1
        }
        flush()
        return out
    }

    static func matches(_ node: HNode, _ s: CSSSimple) -> Bool {
        if !node.isElement { return false }
        if let t = s.tag, node.tag != t { return false }
        if let id = s.id, node.attrs["id"] != id { return false }
        if !s.classes.isEmpty || !s.notClasses.isEmpty {
            let cls = classList(node)
            for c in s.classes { if !cls.contains(c) { return false } }
            for c in s.notClasses { if cls.contains(c) { return false } }
        }
        for (name, op, val) in s.attrs {
            guard let av = node.attrs[name] else { return false }
            switch op {
            case "exist": break
            case "=": if av != val { return false }
            case "*=": if !av.contains(val) { return false }
            case "^=": if !av.hasPrefix(val) { return false }
            case "$=": if !av.hasSuffix(val) { return false }
            default: break
            }
        }
        if s.firstChild {
            guard let p = node.parent, let first = p.children.first(where: { $0.isElement }), first === node else { return false }
        }
        if s.lastChild {
            guard let p = node.parent, let last = p.children.last(where: { $0.isElement }), last === node else { return false }
        }
        if let tc = s.textContains {
            if !HTMLParser.innerText(node).contains(tc) { return false }
        }
        return true
    }

    static func matchChain(_ node: HNode, _ parts: [(comb: String, simple: CSSSimple)], _ idx: Int) -> Bool {
        if !matches(node, parts[idx].simple) { return false }
        if idx == 0 { return true }
        if parts[idx].comb == ">" {
            if let p = node.parent, p.isElement, matchChain(p, parts, idx - 1) { return true }
            return false
        }
        var p = node.parent
        while let cur = p, cur.isElement {
            if matchChain(cur, parts, idx - 1) { return true }
            p = cur.parent
        }
        return false
    }

    /// 在 roots 的后代中查找（不包含 roots 自身）
    static func query(_ selector: String, in roots: [HNode]) -> [HNode] {
        let groups: [[(comb: String, simple: CSSSimple)]] = selector.components(separatedBy: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .map { parseGroup($0) }
            .filter { !$0.isEmpty }
        if groups.isEmpty { return [] }
        var result: [HNode] = []
        var seen = Set<ObjectIdentifier>()
        func walk(_ n: HNode) {
            for c in n.children {
                if c.isText { continue }
                var ok = false
                for g in groups {
                    if matchChain(c, g, g.count - 1) { ok = true; break }
                }
                if ok {
                    let oid = ObjectIdentifier(c)
                    if !seen.contains(oid) {
                        seen.insert(oid)
                        result.append(c)
                    }
                }
                walk(c)
            }
        }
        for r in roots { walk(r) }
        return result
    }

    /// 节点自身是否匹配选择器
    static func matchesSelector(_ node: HNode, _ selector: String) -> Bool {
        for part in selector.components(separatedBy: ",") {
            let g = parseGroup(part.trimmingCharacters(in: .whitespacesAndNewlines))
            if !g.isEmpty && matchChain(node, g, g.count - 1) { return true }
        }
        return false
    }

    static func directChildren(_ bases: [HNode], matching css: String) -> [HNode] {
        var out: [HNode] = []
        for b in bases {
            for c in b.children where c.isElement {
                if matchesSelector(c, css) { out.append(c) }
            }
        }
        return out
    }

    /// 兼容 Legado / JSoup 默认选择器语法（class.x / tag.x / id.x / text.x / children / 原生 CSS）
    static func selectJSoup(_ selector: String, in roots: [HNode]) -> [HNode] {
        let tokens = selector.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\t", with: " ")
            .split(separator: " ").map(String.init)
        if tokens.isEmpty { return [] }
        var current: [HNode] = roots
        var first = true
        var childMode = false
        for tok in tokens {
            if tok == ">" { childMode = true; continue }
            if first {
                current = applyToken(tok, to: current, descendants: true)
                first = false
            } else {
                current = applyToken(tok, to: current, descendants: !childMode)
            }
            childMode = false
            if current.isEmpty { return [] }
        }
        return first ? [] : current
    }

    private static func applyToken(_ tok: String, to bases: [HNode], descendants: Bool) -> [HNode] {
        if tok == "children" {
            return bases.flatMap { $0.children.filter { $0.isElement } }
        }
        if tok.hasPrefix("text.") {
            let t = String(tok.dropFirst(5))
            var pool: [HNode] = []
            if descendants { for b in bases { pool.append(contentsOf: HTMLParser.allElements(b)) } }
            else { for b in bases { pool.append(contentsOf: b.children.filter { $0.isElement }) } }
            return pool.filter { HTMLParser.innerText($0).contains(t) }
        }
        if tok.hasPrefix("text:") {
            let t = String(tok.dropFirst(5))
            var pool: [HNode] = []
            if descendants { for b in bases { pool.append(contentsOf: HTMLParser.allElements(b)) } }
            else { for b in bases { pool.append(contentsOf: b.children.filter { $0.isElement }) } }
            return pool.filter { HTMLParser.innerText($0).contains(t) }
        }

        var kind = ""
        var rest = tok
        for p in ["class.", "tag.", "id."] {
            if tok.hasPrefix(p) {
                kind = String(p.dropLast())
                rest = String(tok.dropFirst(p.count))
                break
            }
        }
        var index: Int? = nil
        if kind == "class" || kind == "tag" || kind == "id" {
            let segs = rest.components(separatedBy: ".").filter { !$0.isEmpty }
            if segs.count > 1, let n = Int(segs[segs.count - 1]) {
                index = n
                rest = segs.dropLast().joined(separator: ".")
            }
        }
        var css = ""
        switch kind {
        case "class":
            let parts = rest.components(separatedBy: ".").filter { !$0.isEmpty }
            if parts.isEmpty { return [] }
            css = parts.map { "." + $0 }.joined()
        case "tag":
            css = rest
        case "id":
            css = "#" + rest
        default:
            css = tok
        }

        var found: [HNode] = []
        var seen = Set<ObjectIdentifier>()
        if descendants {
            let list = CSS.query(css, in: bases)
            for el in list {
                let oid = ObjectIdentifier(el)
                if !seen.contains(oid) { seen.insert(oid); found.append(el) }
            }
        } else {
            let list = CSS.directChildren(bases, matching: css)
            for el in list {
                let oid = ObjectIdentifier(el)
                if !seen.contains(oid) { seen.insert(oid); found.append(el) }
            }
        }
        if let idx = index {
            if idx >= 0 { return idx < found.count ? [found[idx]] : [] }
            let k = found.count + idx
            return (k >= 0 && k < found.count) ? [found[k]] : []
        }
        return found
    }
}
