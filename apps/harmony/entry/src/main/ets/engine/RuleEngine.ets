// Legado 规则求值（CSS / JSoup 选择器、JSONPath、URL 模板），从 iOS 版 RuleEngine.swift 迁移

import { HNode, HTMLParser } from './Html';
import { CSS } from './Css';
import { anyStr, jArr, jDict, jGet, jValues, JVal } from '../common/Json';
import { HttpUtil } from '../net/HttpUtil';
import { regexReplace } from '../common/Util';
import { BookSource } from '../model/Models';

// MARK: - 规则上下文

export class EvalContext {
  node: HNode | null = null;
  json: JVal = undefined;
  document: HNode | null = null;
  baseUrl: string = '';
  vars: Map<string, string> = new Map<string, string>();

  constructor(baseUrl: string, vars: Map<string, string>) {
    this.baseUrl = baseUrl;
    this.vars = vars;
  }

  rootNodes(): HNode[] {
    if (this.node !== null) {
      return [this.node];
    }
    if (this.document !== null) {
      return [this.document];
    }
    return [];
  }

  /** 列表项上下文（复制 document / baseUrl / vars，替换 node 与 json） */
  withItem(node: HNode | null, json: JVal): EvalContext {
    const c = new EvalContext(this.baseUrl, this.vars);
    c.document = this.document;
    c.node = node;
    c.json = json;
    return c;
  }
}

function trimChars(s: string, chars: string): string {
  let a = 0;
  let b = s.length;
  while (a < b && chars.indexOf(s.charAt(a)) >= 0) {
    a++;
  }
  while (b > a && chars.indexOf(s.charAt(b - 1)) >= 0) {
    b--;
  }
  return s.substring(a, b);
}

// MARK: - JSONPath（轻量）

export class JsonPath {
  static tokenize(path: string): string[] {
    const out: string[] = [];
    let i = 0;
    let sb = '';
    const n = path.length;
    while (i < n) {
      const c = path.charAt(i);
      if (c === '.') {
        if (sb.length > 0) {
          out.push(sb);
          sb = '';
        }
        const nxt = i + 1;
        if (nxt < n && path.charAt(nxt) === '.') {
          out.push('..');
          i = nxt + 1;
        } else {
          i = nxt;
        }
      } else if (c === '[') {
        if (sb.length > 0) {
          out.push(sb);
          sb = '';
        }
        const end = path.indexOf(']', i);
        if (end >= 0) {
          out.push(path.substring(i, end + 1));
          i = end + 1;
        } else {
          i++;
        }
      } else {
        sb += c;
        i++;
      }
    }
    if (sb.length > 0) {
      out.push(sb);
    }
    return out;
  }

  static queryAll(root: JVal, pathIn: string): JVal[] {
    let p = pathIn.trim();
    if (p.startsWith('$')) {
      p = p.substring(1);
    }
    const tokens = JsonPath.tokenize(p);
    let current: JVal[] = [root];
    let deep = false;

    for (let ti = 0; ti < tokens.length; ti++) {
      const t = tokens[ti];
      if (t === '..') {
        deep = true;
        continue;
      }
      const deepMode = deep;
      deep = false;
      let next: JVal[] = [];

      if (deepMode) {
        let key = t;
        if (t.startsWith('[')) {
          key = trimChars(t, '[]\'"');
        }
        const walk = (n: JVal, depth: number): void => {
          if (depth > 12) {
            return;
          }
          const arr = jArr(n);
          if (arr !== null) {
            if (t === '[*]' || t === '*' || t === '[*].*') {
              for (let i = 0; i < arr.length; i++) {
                next.push(arr[i]);
              }
            }
            for (let i = 0; i < arr.length; i++) {
              walk(arr[i], depth + 1);
            }
            return;
          }
          const d = jDict(n);
          if (d !== null) {
            const vs = jValues(d);
            if (t === '*' || t === '[*]' || t === '[*].*') {
              for (let i = 0; i < vs.length; i++) {
                next.push(vs[i]);
              }
            } else {
              const v = jGet(d, key);
              if (v !== undefined) {
                next.push(v);
              }
            }
            for (let i = 0; i < vs.length; i++) {
              walk(vs[i], depth + 1);
            }
          }
        };
        for (let i = 0; i < current.length; i++) {
          walk(current[i], 0);
        }
        current = next;
        continue;
      }

      for (let ci = 0; ci < current.length; ci++) {
        const node = current[ci];
        if (t === '[*]' || t === '[*].*' || t === '*') {
          const arr = jArr(node);
          if (arr !== null) {
            for (let i = 0; i < arr.length; i++) {
              next.push(arr[i]);
            }
            continue;
          }
          const d = jDict(node);
          if (d !== null) {
            const vs = jValues(d);
            for (let i = 0; i < vs.length; i++) {
              next.push(vs[i]);
            }
          }
          continue;
        }
        if (t.startsWith('[') && t.endsWith(']')) {
          const inner = t.substring(1, t.length - 1).trim();
          const arr = jArr(node);
          if (arr !== null) {
            if (inner.indexOf(':') >= 0) {
              const seg = inner.split(':');
              const len = arr.length;
              let start = seg[0].length > 0 ? Number(seg[0]) : 0;
              if (isNaN(start)) {
                start = 0;
              }
              let end = (seg.length > 1 && seg[1].length > 0) ? Number(seg[1]) : len;
              if (isNaN(end)) {
                end = len;
              }
              if (start < 0) {
                start += len;
              }
              if (end < 0) {
                end += len;
              }
              start = Math.max(0, Math.min(len, start));
              end = Math.max(0, Math.min(len, end));
              for (let i = start; i < end; i++) {
                next.push(arr[i]);
              }
            } else {
              const idx = Number(inner);
              if (inner.length > 0 && !isNaN(idx)) {
                const i = idx < 0 ? arr.length + idx : idx;
                if (i >= 0 && i < arr.length) {
                  next.push(arr[i]);
                }
              }
            }
          } else {
            const d = jDict(node);
            if (d !== null) {
              const key = trimChars(inner, '\'"');
              const v = jGet(d, key);
              if (v !== undefined) {
                next.push(v);
              }
            }
          }
          continue;
        }
        const arr = jArr(node);
        if (arr !== null) {
          for (let i = 0; i < arr.length; i++) {
            const d = jDict(arr[i]);
            if (d !== null) {
              const v = jGet(d, t);
              if (v !== undefined) {
                next.push(v);
              }
            }
          }
        } else {
          const d = jDict(node);
          if (d !== null) {
            const v = jGet(d, t);
            if (v !== undefined) {
              next.push(v);
            }
          }
        }
      }
      current = next;
    }
    return current;
  }
}

// MARK: - Legado 规则求值

export class RuleEngine {
  static applyVars(rule: string, vars: Map<string, string>): string {
    let r = rule;
    const keys = Array.from(vars.keys());
    for (let i = 0; i < keys.length; i++) {
      const k = keys[i];
      const v = vars.get(k);
      if (v !== undefined) {
        r = r.split('{{' + k + '}}').join(v);
      }
    }
    return r;
  }

  static jsonString(v: JVal): string {
    if (v === null || v === undefined) {
      return '';
    }
    if (typeof v === 'string') {
      return v as string;
    }
    if (typeof v === 'number' || typeof v === 'boolean') {
      return String(v);
    }
    return String(v);
  }

  /** 对单个字段求值 */
  static evalString(rawRule: string, ctx: EvalContext, clean: boolean = true): string {
    let rule = RuleEngine.applyVars(rawRule.trim(), ctx.vars);
    if (rule.length === 0) {
      return '';
    }
    if (rule.startsWith('@js:') || rule.startsWith('<js>') || rule.indexOf('<js>') >= 0) {
      return '';
    }

    let post: string[] = [];
    const rng = rule.indexOf('##');
    if (rng >= 0) {
      const after = rule.substring(rng + 2);
      rule = rule.substring(0, rng);
      post = after.split('###');
    }

    let result = '';
    if (rule.indexOf('||') >= 0) {
      const alts = rule.split('||');
      for (let i = 0; i < alts.length; i++) {
        const v = RuleEngine.evalBase(alts[i].trim(), ctx);
        if (v.length > 0) {
          result = v;
          break;
        }
      }
    } else if (rule.indexOf('&&') >= 0) {
      const parts = rule.split('&&');
      const vals: string[] = [];
      for (let i = 0; i < parts.length; i++) {
        const v = RuleEngine.evalBase(parts[i].trim(), ctx);
        if (v.length > 0) {
          vals.push(v);
        }
      }
      result = vals.join('\n');
    } else {
      result = RuleEngine.evalBase(rule, ctx);
    }

    for (let i = 0; i < post.length; i++) {
      const part = post[i];
      if (part.length === 0) {
        continue;
      }
      const segs = part.split('##');
      const pat = segs.length > 0 ? segs[0] : '';
      const rep = segs.length > 1 ? segs[1] : '';
      if (pat.length > 0) {
        result = regexReplace(result, pat, rep);
      }
    }
    return clean ? HTMLParser.cleanText(result) : result;
  }

  private static joinTexts(nodes: HNode[]): string {
    const vals: string[] = [];
    for (let i = 0; i < nodes.length; i++) {
      vals.push(HTMLParser.innerText(nodes[i]));
    }
    return vals.join('\n');
  }

  private static joinOwn(nodes: HNode[]): string {
    const vals: string[] = [];
    for (let i = 0; i < nodes.length; i++) {
      vals.push(HTMLParser.ownText(nodes[i]));
    }
    return vals.join('\n');
  }

  private static joinHTML(nodes: HNode[]): string {
    const vals: string[] = [];
    for (let i = 0; i < nodes.length; i++) {
      vals.push(HTMLParser.outerHTML(nodes[i]));
    }
    return vals.join('\n');
  }

  private static evalBase(ruleIn: string, ctx: EvalContext): string {
    const r = ruleIn.trim();
    if (r.length === 0) {
      return '';
    }
    if (r.startsWith('<js>') || r.startsWith('@js:') || r.startsWith('js:')) {
      return '';
    }

    // JSONPath
    if (r.startsWith('$')) {
      if (ctx.json === null || ctx.json === undefined) {
        return '';
      }
      let path = r;
      let attr: string | null = null;
      const at = r.lastIndexOf('@');
      if (at > 0) {
        const tail = r.substring(at + 1).toLowerCase();
        const named = tail === 'text' || tail === 'html' || tail === 'owntext' || tail === 'all';
        if ((named || tail.indexOf('.') < 0) && tail.indexOf('[') < 0 && tail.indexOf('$') < 0) {
          attr = tail;
          path = r.substring(0, at);
        }
      }
      const rawVals = JsonPath.queryAll(ctx.json, path);
      if (attr !== null && attr !== 'text' && attr !== 'owntext' && attr !== 'html' && attr !== 'all') {
        return '';
      }
      const vals: string[] = [];
      for (let i = 0; i < rawVals.length; i++) {
        const s = RuleEngine.jsonString(rawVals[i]);
        if (s.length > 0) {
          vals.push(s);
        }
      }
      return vals.join('\n');
    }

    if (r.startsWith('//')) {
      // XPath 子集暂不支持（按未命中处理）
      return '';
    }

    const parts = r.split('@');
    let nodes: HNode[] = ctx.rootNodes();
    if (parts[0].length > 0) {
      nodes = CSS.selectJSoup(parts[0], ctx.rootNodes());
    }
    if (parts.length === 1) {
      return RuleEngine.joinTexts(nodes);
    }

    for (let pi = 1; pi < parts.length; pi++) {
      const step = parts[pi].trim();
      if (step.length === 0) {
        continue;
      }
      const low = step.toLowerCase();
      if (low === 'text') {
        return RuleEngine.joinTexts(nodes);
      }
      if (low === 'owntext') {
        return RuleEngine.joinOwn(nodes);
      }
      if (low === 'html' || low === 'all') {
        return RuleEngine.joinHTML(nodes);
      }
      if (low.startsWith('abs:')) {
        const attrName = step.substring(4).toLowerCase();
        for (let i = 0; i < nodes.length; i++) {
          const v = nodes[i].attr(attrName);
          if (v.length > 0) {
            return HttpUtil.resolve(v, ctx.baseUrl);
          }
        }
        return '';
      }
      const isSelectorStep = low === 'children' || low === 'tag' || low === 'class' || low === 'id' || low === '*' ||
        step.startsWith('tag.') || step.startsWith('class.') || step.startsWith('id.') ||
        step.startsWith('text.') || step.startsWith('[') || step.startsWith('#') || step.startsWith('.') ||
        step.indexOf(' ') >= 0;
      if (isSelectorStep) {
        nodes = CSS.selectJSoup(step, nodes);
        if (nodes.length === 0) {
          return '';
        }
        continue;
      }
      const attrName = low;
      for (let i = 0; i < nodes.length; i++) {
        const v = nodes[i].attr(attrName);
        if (v.length > 0) {
          return v;
        }
      }
      return '';
    }
    return RuleEngine.joinTexts(nodes);
  }

  /** 列表规则求值（搜索结果 / 目录 / 发现页） */
  static evalList(rawRule: string, ctx: EvalContext): EvalContext[] {
    let rule = RuleEngine.applyVars(rawRule.trim(), ctx.vars);
    if (rule.length === 0) {
      return [];
    }
    if (rule.startsWith('@js:') || rule.startsWith('<js>')) {
      return [];
    }
    const rng = rule.indexOf('##');
    if (rng >= 0) {
      rule = rule.substring(0, rng);
    }
    let reverse = false;
    if (rule.startsWith('-')) {
      reverse = true;
      rule = rule.substring(1);
    }
    const t = rule.trim();
    const out: EvalContext[] = [];

    if (t.startsWith('$') || (t.startsWith('[') && t.indexOf('$') >= 0)) {
      if (ctx.json !== null && ctx.json !== undefined) {
        const vals = JsonPath.queryAll(ctx.json, t);
        for (let i = 0; i < vals.length; i++) {
          out.push(ctx.withItem(null, vals[i]));
        }
      }
    } else {
      const parts = t.split('@');
      let nodes: HNode[] = ctx.rootNodes();
      if (parts[0].length > 0) {
        nodes = CSS.selectJSoup(parts[0], ctx.rootNodes());
      }
      let attrStep: string | null = null;
      for (let pi = 1; pi < parts.length; pi++) {
        const step = parts[pi].trim();
        if (step.length === 0) {
          continue;
        }
        const low = step.toLowerCase();
        if (low === 'text' || low === 'owntext' || low === 'html' || low === 'all' || low.startsWith('abs:')) {
          attrStep = low;
          break;
        }
        nodes = CSS.selectJSoup(step, nodes);
        if (nodes.length === 0) {
          break;
        }
      }
      if (attrStep !== null) {
        for (let i = 0; i < nodes.length; i++) {
          const n = nodes[i];
          let v = '';
          if (attrStep === 'text') {
            v = HTMLParser.innerText(n);
          } else if (attrStep === 'owntext') {
            v = HTMLParser.ownText(n);
          } else if (attrStep === 'html' || attrStep === 'all') {
            v = HTMLParser.outerHTML(n);
          } else if (attrStep.startsWith('abs:')) {
            v = n.attr(attrStep.substring(4));
          }
          const tn = new HNode('#text');
          tn.text = v;
          out.push(ctx.withItem(tn, undefined));
        }
      } else {
        for (let i = 0; i < nodes.length; i++) {
          out.push(ctx.withItem(nodes[i], undefined));
        }
      }
    }
    if (reverse) {
      out.reverse();
    }
    return out;
  }
}

// MARK: - URL 分析（Legado URL 格式）

export class AnalyzedURL {
  url: string = '';
  method: string = 'GET';
  body: Uint8Array | null = null;
  charset: string = '';
  headers: Map<string, string> = new Map<string, string>();
}

export class URLAnalyzer {
  static analyze(raw: string, source: BookSource, urlVars: Map<string, string>, rawVars: Map<string, string>): AnalyzedURL | null {
    let s = raw.trim();
    if (s.length === 0) {
      return null;
    }
    // 只取第一行非空内容
    const lines = s.split('\n');
    for (let i = 0; i < lines.length; i++) {
      const line = lines[i].trim();
      if (line.length > 0) {
        s = line;
        break;
      }
    }
    let optsJson: JVal = undefined;
    const r = s.indexOf(',{');
    if (r >= 0) {
      const jsonText = s.substring(r + 1);
      s = s.substring(0, r);
      try {
        optsJson = JSON.parse(jsonText) as Object;
      } catch (e) {
        optsJson = undefined;
      }
    }
    const opts = jDict(optsJson);
    let url = RuleEngine.applyVars(s, urlVars);
    if (url.startsWith('/')) {
      url = HttpUtil.resolve(url, source.url);
    }
    const lower = url.toLowerCase();
    if (!(lower.startsWith('http://') || lower.startsWith('https://'))) {
      return null;
    }

    let method = '';
    let charset = '';
    let headers = HttpUtil.parseHeaders(source.header);
    let bodyStr = '';
    if (opts !== null) {
      method = anyStr(jGet(opts, 'method')).toUpperCase();
      charset = anyStr(jGet(opts, 'charset'));
      const oh = jDict(jGet(opts, 'headers'));
      if (oh !== null) {
        const keys = Object.keys(oh);
        for (let i = 0; i < keys.length; i++) {
          let val = anyStr(oh[keys[i]]);
          const hash = val.indexOf('#');
          if (hash >= 0) {
            val = val.substring(0, hash);
          }
          val = val.trim();
          if (val.length > 0) {
            headers.set(keys[i], val);
          }
        }
      }
      bodyStr = RuleEngine.applyVars(anyStr(jGet(opts, 'body')), rawVars);
    }
    if (method.length === 0) {
      method = 'GET';
    }
    const a = new AnalyzedURL();
    a.url = url;
    a.charset = charset;
    a.headers = headers;
    if (bodyStr.length > 0 || method === 'POST') {
      if (method === 'GET') {
        method = 'POST';
      }
      a.body = HttpUtil.encodeText(bodyStr);
      let hasCt = false;
      headers.forEach((v: string, k: string) => {
        if (k.toLowerCase() === 'content-type') {
          hasCt = true;
        }
      });
      if (!hasCt) {
        headers.set('Content-Type', charset.toLowerCase().indexOf('gb') >= 0
          ? 'application/x-www-form-urlencoded; charset=' + charset
          : 'application/x-www-form-urlencoded');
      }
    }
    a.method = method;
    return a;
  }
}
