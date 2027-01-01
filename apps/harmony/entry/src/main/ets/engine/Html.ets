// 轻量 HTML DOM + 解析器（从 iOS 版 HTMLParser 逐行迁移）

export class HNode {
  tag: string;
  attrs: Map<string, string>;
  children: HNode[];
  parent: HNode | null;
  text: string;

  constructor(tag: string) {
    this.tag = tag;
    this.attrs = new Map<string, string>();
    this.children = [];
    this.parent = null;
    this.text = '';
  }

  /** 纯文本节点（#text） */
  isText(): boolean {
    return this.tag === '#text';
  }

  /** 元素节点（非文本且非 #document） */
  isElement(): boolean {
    return this.tag !== '#text' && this.tag.charAt(0) !== '#';
  }

  attr(name: string): string {
    const v = this.attrs.get(name);
    return v === undefined ? '' : v;
  }
}

export class HTMLParser {
  private static VOID_TAGS: string[] = ['area', 'base', 'br', 'col', 'embed', 'hr', 'img', 'input', 'link', 'meta', 'param', 'source', 'track', 'wbr'];
  private static RAW_TAGS: string[] = ['script', 'style', 'textarea', 'title'];
  private static BLOCK_TAGS: string[] = ['p', 'div', 'li', 'ul', 'ol', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'tr', 'table',
    'section', 'article', 'blockquote', 'pre', 'dd', 'dt', 'dl', 'header', 'footer',
    'nav', 'aside', 'main', 'figure', 'figcaption', 'td', 'th', 'tbody', 'thead', 'tfoot'];

  private static isWs(ch: string): boolean {
    return ch === ' ' || ch === '\n' || ch === '\t' || ch === '\r' || ch === '\f';
  }

  private static isLetter(ch: string): boolean {
    const c = ch.charCodeAt(0);
    return (c >= 65 && c <= 90) || (c >= 97 && c <= 122);
  }

  private static isVoid(tag: string): boolean {
    return HTMLParser.VOID_TAGS.indexOf(tag) >= 0;
  }

  static isBlock(tag: string): boolean {
    return HTMLParser.BLOCK_TAGS.indexOf(tag) >= 0;
  }

  // MARK: 解析

  static parse(html: string): HNode {
    const root = new HNode('#document');
    const stack: HNode[] = [root];
    const n = html.length;
    let i = 0;
    let textBuf = '';

    const flushText = (): void => {
      if (textBuf.length === 0) {
        return;
      }
      const t = HTMLParser.decodeEntities(textBuf);
      textBuf = '';
      if (t.length === 0) {
        return;
      }
      const node = new HNode('#text');
      node.text = t;
      const parent = stack[stack.length - 1];
      node.parent = parent;
      parent.children.push(node);
    };

    while (i < n) {
      const c = html.charAt(i);
      if (c !== '<') {
        textBuf += c;
        i++;
        continue;
      }
      const c1 = i + 1 < n ? html.charAt(i + 1) : '';
      // "<!"
      if (c1 === '!') {
        if (i + 3 < n && html.charAt(i + 2) === '-' && html.charAt(i + 3) === '-') {
          i += 4;
          while (i + 2 < n && !(html.charAt(i) === '-' && html.charAt(i + 1) === '-' && html.charAt(i + 2) === '>')) {
            i++;
          }
          i = Math.min(n, i + 3);
        } else {
          while (i < n && html.charAt(i) !== '>') {
            i++;
          }
          i = Math.min(n, i + 1);
        }
        continue;
      }
      // "<?"
      if (c1 === '?') {
        while (i < n && html.charAt(i) !== '>') {
          i++;
        }
        i = Math.min(n, i + 1);
        continue;
      }
      // 闭合标签
      if (c1 === '/') {
        let j = i + 2;
        let name = '';
        while (j < n && html.charAt(j) !== '>') {
          const ch = html.charAt(j);
          if (HTMLParser.isWs(ch)) {
            if (name.length > 0) {
              break;
            }
          } else {
            name += ch;
          }
          j++;
        }
        while (j < n && html.charAt(j) !== '>') {
          j++;
        }
        i = Math.min(n, j + 1);
        flushText();
        const tag = name.toLowerCase();
        let idx = -1;
        for (let k = stack.length - 1; k >= 0; k--) {
          if (stack[k].tag === tag) {
            idx = k;
            break;
          }
        }
        if (idx > 0) {
          stack.splice(idx, stack.length - idx);
        }
        continue;
      }
      // 开始标签
      if (c1 !== '' && HTMLParser.isLetter(c1)) {
        let j = i + 1;
        let name = '';
        while (j < n) {
          const ch = html.charAt(j);
          if (HTMLParser.isWs(ch) || ch === '>' || ch === '/') {
            break;
          }
          name += ch;
          j++;
        }
        const tag = name.toLowerCase();
        const attrs = new Map<string, string>();
        let selfClose = false;
        while (j < n) {
          while (j < n && HTMLParser.isWs(html.charAt(j))) {
            j++;
          }
          if (j >= n) {
            break;
          }
          const ch = html.charAt(j);
          if (ch === '>') {
            j++;
            break;
          }
          if (ch === '/') {
            selfClose = true;
            j++;
            continue;
          }
          let an = '';
          while (j < n) {
            const a = html.charAt(j);
            if (HTMLParser.isWs(a) || a === '=' || a === '>' || a === '/') {
              break;
            }
            an += a;
            j++;
          }
          while (j < n && HTMLParser.isWs(html.charAt(j))) {
            j++;
          }
          let av = '';
          let hasValue = false;
          if (j < n && html.charAt(j) === '=') {
            hasValue = true;
            j++;
            while (j < n && HTMLParser.isWs(html.charAt(j))) {
              j++;
            }
            if (j < n && (html.charAt(j) === '"' || html.charAt(j) === '\'')) {
              const q = html.charAt(j);
              j++;
              const start = j;
              while (j < n && html.charAt(j) !== q) {
                j++;
              }
              av = html.substring(start, j);
              if (j < n) {
                j++;
              }
            } else {
              const start = j;
              while (j < n) {
                const a = html.charAt(j);
                if (HTMLParser.isWs(a) || a === '>') {
                  break;
                }
                j++;
              }
              av = html.substring(start, j);
            }
          }
          if (an.length === 0 && !hasValue) {
            // 防御：异常字符避免死循环
            j++;
            continue;
          }
          if (an.length > 0) {
            attrs.set(an.toLowerCase(), HTMLParser.decodeEntities(av));
          }
        }
        flushText();
        i = j;
        const node = new HNode(tag);
        node.attrs = attrs;
        const parent = stack[stack.length - 1];
        node.parent = parent;
        parent.children.push(node);

        if (tag.length > 0 && HTMLParser.RAW_TAGS.indexOf(tag) >= 0 && !selfClose) {
          let k = i;
          const closeTag = '</' + tag;
          const rawStart = k;
          while (k < n) {
            if (html.charAt(k) === '<' && k + closeTag.length <= n) {
              let matched = true;
              for (let o = 0; o < closeTag.length; o++) {
                if (html.charAt(k + o).toLowerCase() !== closeTag.charAt(o)) {
                  matched = false;
                  break;
                }
              }
              if (matched) {
                break;
              }
            }
            k++;
          }
          const raw = html.substring(rawStart, k);
          if (raw.length > 0) {
            const decoded = (tag === 'title' || tag === 'textarea') ? HTMLParser.decodeEntities(raw) : raw;
            const tn = new HNode('#text');
            tn.text = decoded;
            tn.parent = node;
            node.children.push(tn);
          }
          while (k < n && html.charAt(k) !== '>') {
            k++;
          }
          i = Math.min(n, k + 1);
        } else if (!selfClose && !HTMLParser.isVoid(tag) && tag.length > 0) {
          stack.push(node);
        }
        continue;
      }
      // 普通 "<"
      textBuf += c;
      i++;
    }
    flushText();
    return root;
  }

  // MARK: 实体

  static decodeEntities(s: string): string {
    if (s.indexOf('&') < 0) {
      return s;
    }
    let out = '';
    let i = 0;
    const n = s.length;
    while (i < n) {
      const c = s.charAt(i);
      if (c === '&') {
        const semi = s.indexOf(';', i + 1);
        if (semi > i && semi - i <= 13) {
          const ent = s.substring(i + 1, semi);
          const rep = HTMLParser.entityValue(ent);
          if (rep !== null) {
            out += rep;
            i = semi + 1;
            continue;
          }
        }
      }
      out += c;
      i++;
    }
    return out;
  }

  static entityValue(ent: string): string | null {
    if (ent.length === 0) {
      return null;
    }
    if (ent.charAt(0) === '#') {
      const body = ent.substring(1);
      let v = NaN;
      if (body.length > 0 && (body.charAt(0) === 'x' || body.charAt(0) === 'X')) {
        v = parseInt(body.substring(1), 16);
      } else {
        v = parseInt(body, 10);
      }
      if (isNaN(v) || v < 0 || v > 0x10FFFF) {
        return null;
      }
      try {
        return String.fromCodePoint(v);
      } catch (e) {
        return null;
      }
    }
    const map: Map<string, string> = HTMLParser.entityMap();
    const r = map.get(ent.toLowerCase());
    return r === undefined ? null : r;
  }

  private static entityMap(): Map<string, string> {
    const m = new Map<string, string>();
    m.set('nbsp', ' ');
    m.set('amp', '&');
    m.set('lt', '<');
    m.set('gt', '>');
    m.set('quot', '"');
    m.set('apos', '\'');
    m.set('ldquo', '\u201C');
    m.set('rdquo', '\u201D');
    m.set('lsquo', '\u2018');
    m.set('rsquo', '\u2019');
    m.set('mdash', '\u2014');
    m.set('ndash', '\u2013');
    m.set('hellip', '\u2026');
    m.set('middot', '\u00B7');
    m.set('copy', '\u00A9');
    m.set('reg', '\u00AE');
    m.set('times', '\u00D7');
    m.set('divide', '\u00F7');
    m.set('emsp', ' ');
    m.set('ensp', ' ');
    m.set('thinsp', ' ');
    m.set('laquo', '\u00AB');
    m.set('raquo', '\u00BB');
    m.set('bull', '\u2022');
    m.set('deg', '\u00B0');
    m.set('zwj', '');
    m.set('zwnj', '');
    m.set('shy', '');
    return m;
  }

  // MARK: 文本 / 序列化

  static innerText(node: HNode): string {
    if (node.isText()) {
      return node.text;
    }
    let out = '';
    const walk = (x: HNode): void => {
      if (x.isText()) {
        out += x.text;
        return;
      }
      const t = x.tag;
      if (t === 'script' || t === 'style' || t === 'noscript') {
        return;
      }
      if (t === 'br') {
        out += '\n';
        return;
      }
      const block = HTMLParser.isBlock(t);
      if (block) {
        out += '\n';
      }
      for (let i = 0; i < x.children.length; i++) {
        walk(x.children[i]);
      }
      if (block) {
        out += '\n';
      }
    };
    walk(node);
    return out;
  }

  static ownText(node: HNode): string {
    let out = '';
    for (let i = 0; i < node.children.length; i++) {
      const c = node.children[i];
      if (c.isText()) {
        out += c.text;
      } else if (c.tag === 'br') {
        out += '\n';
      }
    }
    return out;
  }

  static outerHTML(node: HNode): string {
    if (node.isText()) {
      return node.text;
    }
    if (node.tag === '#document') {
      let all = '';
      for (let i = 0; i < node.children.length; i++) {
        all += HTMLParser.outerHTML(node.children[i]);
      }
      return all;
    }
    let s = '<' + node.tag;
    node.attrs.forEach((v: string, k: string) => {
      s += ' ' + k + '="' + v.split('"').join('&quot;') + '"';
    });
    s += '>';
    if (HTMLParser.isVoid(node.tag)) {
      return s;
    }
    for (let i = 0; i < node.children.length; i++) {
      s += HTMLParser.outerHTML(node.children[i]);
    }
    s += '</' + node.tag + '>';
    return s;
  }

  /** 合并空白、去掉空行 */
  static cleanText(raw: string): string {
    if (raw.length === 0) {
      return '';
    }
    const unified = raw.split('\r\n').join('\n').split('\r').join('\n')
      .split('\u00A0').join(' ').split('\u3000').join(' ');
    const lines: string[] = [];
    const parts = unified.split('\n');
    for (let i = 0; i < parts.length; i++) {
      const t = parts[i].trim();
      if (t.length === 0) {
        continue;
      }
      lines.push(t);
    }
    return lines.join('\n');
  }

  /** 所有后代元素（不含 root 自身） */
  static allElements(root: HNode): HNode[] {
    const out: HNode[] = [];
    const walk = (n: HNode): void => {
      for (let i = 0; i < n.children.length; i++) {
        const c = n.children[i];
        if (c.isText()) {
          continue;
        }
        out.push(c);
        walk(c);
      }
    };
    walk(root);
    return out;
  }

  static childElements(node: HNode): HNode[] {
    const out: HNode[] = [];
    for (let i = 0; i < node.children.length; i++) {
      const c = node.children[i];
      if (c.isElement()) {
        out.push(c);
      }
    }
    return out;
  }
}
