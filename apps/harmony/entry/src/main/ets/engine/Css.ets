// CSS 选择器（子集）+ Legado / JSoup 默认选择器语法

import { HNode, HTMLParser } from './Html';

export class AttrCond {
  name: string;
  op: string;
  value: string;

  constructor(name: string, op: string, value: string) {
    this.name = name;
    this.op = op;
    this.value = value;
  }
}

export class CSSSimple {
  tag: string | null = null;
  id: string | null = null;
  classes: string[] = [];
  notClasses: string[] = [];
  attrs: AttrCond[] = [];
  firstChild: boolean = false;
  lastChild: boolean = false;
  textContains: string | null = null;
}

export class CssPart {
  comb: string;
  simple: CSSSimple;

  constructor(comb: string, simple: CSSSimple) {
    this.comb = comb;
    this.simple = simple;
  }
}

export class CSS {
  static isIdentChar(c: string): boolean {
    const code = c.charCodeAt(0);
    const isLetter = (code >= 65 && code <= 90) || (code >= 97 && code <= 122) || code > 127;
    const isDigit = code >= 48 && code <= 57;
    if (isLetter || isDigit) {
      return true;
    }
    return c === '-' || c === '_' || c === '!';
  }

  static isSpace(c: string): boolean {
    return c === ' ' || c === '\n' || c === '\t' || c === '\r' || c === '\f';
  }

  static classList(n: HNode): string[] {
    const raw = n.attr('class');
    const out: string[] = [];
    const parts = raw.split(' ');
    for (let i = 0; i < parts.length; i++) {
      const p = parts[i].trim();
      if (p.length > 0) {
        out.push(p);
      }
    }
    return out;
  }

  static parseGroup(sel: string): CssPart[] {
    const out: CssPart[] = [];
    const chars: string[] = sel.split('');
    let i = 0;
    let comb = ' ';
    let cur = new CSSSimple();
    let has = false;

    const flush = (): void => {
      if (has) {
        out.push(new CssPart(out.length === 0 ? '' : comb, cur));
        cur = new CSSSimple();
        has = false;
        comb = ' ';
      }
    };

    while (i < chars.length) {
      const c = chars[i];
      if (c === '>') {
        flush();
        comb = '>';
        i++;
        continue;
      }
      if (CSS.isSpace(c)) {
        let j = i;
        while (j < chars.length && CSS.isSpace(chars[j])) {
          j++;
        }
        if (j < chars.length && chars[j] === '>') {
          i = j;
          continue;
        }
        flush();
        i = j;
        continue;
      }
      if (c === '#') {
        let v = '';
        i++;
        while (i < chars.length && CSS.isIdentChar(chars[i])) {
          v += chars[i];
          i++;
        }
        cur.id = v;
        has = true;
        continue;
      }
      if (c === '.') {
        let v = '';
        i++;
        while (i < chars.length && CSS.isIdentChar(chars[i])) {
          v += chars[i];
          i++;
        }
        cur.classes.push(v);
        has = true;
        continue;
      }
      if (c === '[') {
        let inner = '';
        i++;
        while (i < chars.length && chars[i] !== ']') {
          inner += chars[i];
          i++;
        }
        i++;
        const cleaned = inner.split('"').join('').split('\'').join('').trim();
        const r1 = cleaned.indexOf('*=');
        const r2 = cleaned.indexOf('^=');
        const r3 = cleaned.indexOf('$=');
        const r4 = cleaned.indexOf('=');
        if (r1 >= 0) {
          cur.attrs.push(new AttrCond(cleaned.substring(0, r1).trim(), '*=', cleaned.substring(r1 + 2).trim()));
        } else if (r2 >= 0) {
          cur.attrs.push(new AttrCond(cleaned.substring(0, r2).trim(), '^=', cleaned.substring(r2 + 2).trim()));
        } else if (r3 >= 0) {
          cur.attrs.push(new AttrCond(cleaned.substring(0, r3).trim(), '$=', cleaned.substring(r3 + 2).trim()));
        } else if (r4 >= 0) {
          cur.attrs.push(new AttrCond(cleaned.substring(0, r4).trim(), '=', cleaned.substring(r4 + 1).trim()));
        } else {
          cur.attrs.push(new AttrCond(cleaned, 'exist', ''));
        }
        has = true;
        continue;
      }
      if (c === ':') {
        let name = '';
        i++;
        while (i < chars.length && CSS.isIdentChar(chars[i])) {
          name += chars[i];
          i++;
        }
        let arg = '';
        if (i < chars.length && chars[i] === '(') {
          i++;
          while (i < chars.length && chars[i] !== ')') {
            arg += chars[i];
            i++;
          }
          if (i < chars.length) {
            i++;
          }
        }
        const lname = name.toLowerCase();
        if (lname === 'not' && arg.startsWith('.')) {
          cur.notClasses.push(arg.substring(1));
        } else if (lname === 'first-child') {
          cur.firstChild = true;
        } else if (lname === 'last-child') {
          cur.lastChild = true;
        }
        has = true;
        continue;
      }
      if (c === '*') {
        i++;
        has = true;
        continue;
      }
      if (CSS.isIdentChar(c)) {
        let v = '';
        while (i < chars.length && CSS.isIdentChar(chars[i])) {
          v += chars[i];
          i++;
        }
        cur.tag = v.toLowerCase();
        has = true;
        continue;
      }
      i++;
    }
    flush();
    return out;
  }

  static matches(node: HNode, s: CSSSimple): boolean {
    if (!node.isElement()) {
      return false;
    }
    if (s.tag !== null && node.tag !== s.tag) {
      return false;
    }
    if (s.id !== null && node.attr('id') !== s.id) {
      return false;
    }
    if (s.classes.length > 0 || s.notClasses.length > 0) {
      const cls = CSS.classList(node);
      for (let i = 0; i < s.classes.length; i++) {
        if (cls.indexOf(s.classes[i]) < 0) {
          return false;
        }
      }
      for (let i = 0; i < s.notClasses.length; i++) {
        if (cls.indexOf(s.notClasses[i]) >= 0) {
          return false;
        }
      }
    }
    for (let i = 0; i < s.attrs.length; i++) {
      const cond = s.attrs[i];
      const av = node.attrs.get(cond.name);
      if (av === undefined) {
        return false;
      }
      if (cond.op === '=') {
        if (av !== cond.value) {
          return false;
        }
      } else if (cond.op === '*=') {
        if (av.indexOf(cond.value) < 0) {
          return false;
        }
      } else if (cond.op === '^=') {
        if (!av.startsWith(cond.value)) {
          return false;
        }
      } else if (cond.op === '$=') {
        if (!av.endsWith(cond.value)) {
          return false;
        }
      }
    }
    if (s.firstChild) {
      const p = node.parent;
      if (p === null) {
        return false;
      }
      const els = HTMLParser.childElements(p);
      if (els.length === 0 || els[0] !== node) {
        return false;
      }
    }
    if (s.lastChild) {
      const p = node.parent;
      if (p === null) {
        return false;
      }
      const els = HTMLParser.childElements(p);
      if (els.length === 0 || els[els.length - 1] !== node) {
        return false;
      }
    }
    if (s.textContains !== null) {
      if (HTMLParser.innerText(node).indexOf(s.textContains) < 0) {
        return false;
      }
    }
    return true;
  }

  static matchChain(node: HNode, parts: CssPart[], idx: number): boolean {
    if (!CSS.matches(node, parts[idx].simple)) {
      return false;
    }
    if (idx === 0) {
      return true;
    }
    if (parts[idx].comb === '>') {
      const p = node.parent;
      if (p !== null && p.isElement() && CSS.matchChain(p, parts, idx - 1)) {
        return true;
      }
      return false;
    }
    let p: HNode | null = node.parent;
    while (p !== null && p.isElement()) {
      if (CSS.matchChain(p, parts, idx - 1)) {
        return true;
      }
      p = p.parent;
    }
    return false;
  }

  /** 在 roots 的后代中查找（不包含 roots 自身） */
  static query(selector: string, roots: HNode[]): HNode[] {
    const groups: CssPart[][] = [];
    const rawGroups = selector.split(',');
    for (let i = 0; i < rawGroups.length; i++) {
      const g = rawGroups[i].trim();
      if (g.length === 0) {
        continue;
      }
      const parts = CSS.parseGroup(g);
      if (parts.length > 0) {
        groups.push(parts);
      }
    }
    if (groups.length === 0) {
      return [];
    }
    const result: HNode[] = [];
    const seen = new Set<HNode>();
    const walk = (n: HNode): void => {
      for (let i = 0; i < n.children.length; i++) {
        const c = n.children[i];
        if (c.isText()) {
          continue;
        }
        let ok = false;
        for (let gi = 0; gi < groups.length; gi++) {
          const g = groups[gi];
          if (CSS.matchChain(c, g, g.length - 1)) {
            ok = true;
            break;
          }
        }
        if (ok && !seen.has(c)) {
          seen.add(c);
          result.push(c);
        }
        walk(c);
      }
    };
    for (let i = 0; i < roots.length; i++) {
      walk(roots[i]);
    }
    return result;
  }

  /** 节点自身是否匹配选择器 */
  static matchesSelector(node: HNode, selector: string): boolean {
    const rawGroups = selector.split(',');
    for (let i = 0; i < rawGroups.length; i++) {
      const g = CSS.parseGroup(rawGroups[i].trim());
      if (g.length > 0 && CSS.matchChain(node, g, g.length - 1)) {
        return true;
      }
    }
    return false;
  }

  static directChildren(bases: HNode[], css: string): HNode[] {
    const out: HNode[] = [];
    for (let i = 0; i < bases.length; i++) {
      const kids = bases[i].children;
      for (let k = 0; k < kids.length; k++) {
        if (kids[k].isElement() && CSS.matchesSelector(kids[k], css)) {
          out.push(kids[k]);
        }
      }
    }
    return out;
  }

  /** 兼容 Legado / JSoup 默认选择器语法（class.x / tag.x / id.x / text.x / children / 原生 CSS） */
  static selectJSoup(selector: string, roots: HNode[]): HNode[] {
    const normalized = selector.trim().split('\n').join(' ').split('\t').join(' ');
    const rawTokens = normalized.split(' ');
    const tokens: string[] = [];
    for (let i = 0; i < rawTokens.length; i++) {
      if (rawTokens[i].length > 0) {
        tokens.push(rawTokens[i]);
      }
    }
    if (tokens.length === 0) {
      return [];
    }
    let current: HNode[] = roots;
    let first = true;
    let childMode = false;
    for (let ti = 0; ti < tokens.length; ti++) {
      const tok = tokens[ti];
      if (tok === '>') {
        childMode = true;
        continue;
      }
      if (first) {
        current = CSS.applyToken(tok, current, true);
        first = false;
      } else {
        current = CSS.applyToken(tok, current, !childMode);
      }
      childMode = false;
      if (current.length === 0) {
        return [];
      }
    }
    return first ? [] : current;
  }

  private static applyToken(tok: string, bases: HNode[], descendants: boolean): HNode[] {
    if (tok === 'children') {
      const out: HNode[] = [];
      for (let i = 0; i < bases.length; i++) {
        const els = HTMLParser.childElements(bases[i]);
        for (let k = 0; k < els.length; k++) {
          out.push(els[k]);
        }
      }
      return out;
    }
    if (tok.startsWith('text.') || tok.startsWith('text:')) {
      const t = tok.substring(5);
      const pool: HNode[] = [];
      for (let i = 0; i < bases.length; i++) {
        if (descendants) {
          const all = HTMLParser.allElements(bases[i]);
          for (let k = 0; k < all.length; k++) {
            pool.push(all[k]);
          }
        } else {
          const els = HTMLParser.childElements(bases[i]);
          for (let k = 0; k < els.length; k++) {
            pool.push(els[k]);
          }
        }
      }
      const out: HNode[] = [];
      for (let i = 0; i < pool.length; i++) {
        if (HTMLParser.innerText(pool[i]).indexOf(t) >= 0) {
          out.push(pool[i]);
        }
      }
      return out;
    }

    let kind = '';
    let rest = tok;
    const prefixes: string[] = ['class.', 'tag.', 'id.'];
    for (let i = 0; i < prefixes.length; i++) {
      if (tok.startsWith(prefixes[i])) {
        kind = prefixes[i].substring(0, prefixes[i].length - 1);
        rest = tok.substring(prefixes[i].length);
        break;
      }
    }
    let index: number | null = null;
    if (kind === 'class' || kind === 'tag' || kind === 'id') {
      const segsAll = rest.split('.');
      const segs: string[] = [];
      for (let i = 0; i < segsAll.length; i++) {
        if (segsAll[i].length > 0) {
          segs.push(segsAll[i]);
        }
      }
      if (segs.length > 1) {
        const last = segs[segs.length - 1];
        const n = Number(last);
        if (!isNaN(n) && /^-?\d+$/.test(last)) {
          index = n;
          rest = segs.slice(0, segs.length - 1).join('.');
        }
      }
    }
    let css = '';
    if (kind === 'class') {
      const partsRaw = rest.split('.');
      const parts: string[] = [];
      for (let i = 0; i < partsRaw.length; i++) {
        if (partsRaw[i].length > 0) {
          parts.push('.' + partsRaw[i]);
        }
      }
      if (parts.length === 0) {
        return [];
      }
      css = parts.join('');
    } else if (kind === 'tag') {
      css = rest;
    } else if (kind === 'id') {
      css = '#' + rest;
    } else {
      css = tok;
    }

    const found: HNode[] = [];
    const seen = new Set<HNode>();
    if (descendants) {
      const list = CSS.query(css, bases);
      for (let i = 0; i < list.length; i++) {
        if (!seen.has(list[i])) {
          seen.add(list[i]);
          found.push(list[i]);
        }
      }
    } else {
      const list = CSS.directChildren(bases, css);
      for (let i = 0; i < list.length; i++) {
        if (!seen.has(list[i])) {
          seen.add(list[i]);
          found.push(list[i]);
        }
      }
    }
    if (index !== null) {
      const idx = index;
      if (idx >= 0) {
        return idx < found.length ? [found[idx]] : [];
      }
      const k = found.length + idx;
      return (k >= 0 && k < found.length) ? [found[k]] : [];
    }
    return found;
  }
}
