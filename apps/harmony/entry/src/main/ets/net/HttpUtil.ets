// HTTP 纯逻辑工具（URL 编解码 / 相对地址解析 / header 解析 / 字符集解码），不依赖平台 kit，
// 便于在 Node 侧做逻辑回归测试。真正的网络请求在 Http.ets。

export interface HttpResult {
  data: ArrayBuffer;
  status: number;
  url: string;
  contentType: string;
}

export interface TextResult {
  text: string;
  url: string;
  contentType: string;
}

/** 字符集解码器钩子：由 Http.ets 注入 util.TextDecoder 实现；解不出来返回 null */
export type CharsetDecoder = (bytes: Uint8Array, charset: string) => string | null;

export class HttpUtil {
  static defaultUA: string = 'Mozilla/5.0 (Linux; Android 13; Pixel 7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36';
  static charsetDecoder: CharsetDecoder | null = null;

  /** percent-encode（RFC3986 非保留字符之外全部编码） */
  static encode(s: string): string {
    return encodeURIComponent(s).replace(/[!'()*]/g, (c: string): string => {
      return '%' + c.charCodeAt(0).toString(16).toUpperCase();
    });
  }

  /** 解析相对地址（与 iOS / 桌面端一致） */
  static resolve(raw: string, base: string): string {
    const u = raw.trim();
    if (u.length === 0) {
      return '';
    }
    const low = u.toLowerCase();
    if (low.startsWith('http://') || low.startsWith('https://')) {
      return u;
    }
    if (u.startsWith('//')) {
      const scheme = base.toLowerCase().startsWith('https') ? 'https:' : 'http:';
      return scheme + u;
    }
    if (base.length === 0) {
      return u;
    }
    const b = base.trim();
    const schemeIdx = b.indexOf('://');
    if (schemeIdx < 0) {
      return u;
    }
    const scheme = b.substring(0, schemeIdx);
    const rest = b.substring(schemeIdx + 3);
    let hostEnd = rest.indexOf('/');
    if (hostEnd < 0) {
      hostEnd = rest.length;
    }
    const origin = scheme + '://' + rest.substring(0, hostEnd);
    if (u.startsWith('/')) {
      return origin + u;
    }
    if (u.startsWith('?')) {
      let pathOnly = rest.substring(hostEnd);
      const q = pathOnly.indexOf('?');
      if (q >= 0) {
        pathOnly = pathOnly.substring(0, q);
      }
      const h = pathOnly.indexOf('#');
      if (h >= 0) {
        pathOnly = pathOnly.substring(0, h);
      }
      return origin + pathOnly + u;
    }
    if (u.startsWith('#')) {
      let baseNoHash = b;
      const h = baseNoHash.indexOf('#');
      if (h >= 0) {
        baseNoHash = baseNoHash.substring(0, h);
      }
      return baseNoHash + u;
    }
    // 相对路径
    let basePath = rest.substring(hostEnd);
    const q = basePath.indexOf('?');
    if (q >= 0) {
      basePath = basePath.substring(0, q);
    }
    const h2 = basePath.indexOf('#');
    if (h2 >= 0) {
      basePath = basePath.substring(0, h2);
    }
    if (basePath.length === 0) {
      basePath = '/';
    }
    const slash = basePath.lastIndexOf('/');
    const dir = slash >= 0 ? basePath.substring(0, slash + 1) : '/';
    const combined = dir + u;
    return origin + HttpUtil.normalizePath(combined);
  }

  private static normalizePath(path: string): string {
    let p = path;
    let suffix = '';
    const q = p.indexOf('?');
    if (q >= 0) {
      suffix = p.substring(q);
      p = p.substring(0, q);
    }
    const segs = p.split('/');
    const out: string[] = [];
    for (let i = 0; i < segs.length; i++) {
      const s = segs[i];
      if (s === '.') {
        continue;
      }
      if (s === '..') {
        if (out.length > 1) {
          out.pop();
        }
        continue;
      }
      out.push(s);
    }
    let res = out.join('/');
    if (res.length === 0 || res.charAt(0) !== '/') {
      res = '/' + res;
    }
    return res + suffix;
  }

  /** 校验并规整 URL；只接受 http(s) 绝对地址 */
  static makeURL(raw: string): string | null {
    let s = raw.trim();
    if (s.length === 0) {
      return null;
    }
    s = s.split(' ').join('%20');
    const low = s.toLowerCase();
    if (low.startsWith('http://')) {
      return s.length > 7 ? s : null;
    }
    if (low.startsWith('https://')) {
      return s.length > 8 ? s : null;
    }
    return null;
  }

  /** 解析书源 header 字段（JSON 对象字符串），去掉值里的注释/噪声字符 */
  static parseHeaders(raw: string): Map<string, string> {
    const out = new Map<string, string>();
    const t = raw.trim();
    if (t.length === 0 || t.charAt(0) !== '{') {
      return out;
    }
    try {
      const obj = JSON.parse(t) as Object;
      if (obj === null || typeof obj !== 'object' || Array.isArray(obj)) {
        return out;
      }
      const rec = obj as Record<string, Object>;
      const keys = Object.keys(rec);
      for (let i = 0; i < keys.length; i++) {
        const k = keys[i].trim();
        if (k.length === 0) {
          continue;
        }
        let val = String(rec[keys[i]]);
        const hash = val.indexOf('#');
        if (hash >= 0) {
          val = val.substring(0, hash);
        }
        val = val.trim();
        if (val.length > 0) {
          out.set(k, val);
        }
      }
    } catch (e) {
      return out;
    }
    return out;
  }

  /** 从 Content-Type / hint / 页面头部嗅探字符集 */
  static charsetOf(contentType: string, hint: string, headAscii: string): string {
    let charset = '';
    if (contentType.length > 0) {
      const lowerCt = contentType.toLowerCase();
      const idx = lowerCt.indexOf('charset=');
      if (idx >= 0) {
        let tail = contentType.substring(idx + 8);
        const semi = tail.indexOf(';');
        if (semi >= 0) {
          tail = tail.substring(0, semi);
        }
        tail = tail.trim();
        if (tail.length >= 2 && (tail.charAt(0) === '"' || tail.charAt(0) === '\'')) {
          tail = tail.substring(1, tail.length - 1);
        }
        charset = tail.trim();
      }
    }
    if (charset.length === 0) {
      charset = hint;
    }
    if (charset.length === 0) {
      const low = headAscii.toLowerCase();
      const i1 = low.indexOf('charset=');
      if (i1 >= 0) {
        let rest = low.substring(i1 + 8);
        while (rest.length > 0 && (rest.charAt(0) === ' ' || rest.charAt(0) === '"' || rest.charAt(0) === '\'')) {
          rest = rest.substring(1);
        }
        let end = 0;
        while (end < rest.length) {
          const c = rest.charAt(end);
          const ok = (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c === '_' || c === '-' || c === '.';
          if (!ok) {
            break;
          }
          end++;
        }
        charset = rest.substring(0, end);
      }
    }
    return charset;
  }

  static decodeAs(bytes: Uint8Array, charset: string): string | null {
    const dec = HttpUtil.charsetDecoder;
    if (dec === null) {
      return null;
    }
    try {
      return dec(bytes, charset);
    } catch (e) {
      return null;
    }
  }

  static decode(bytes: Uint8Array, contentType: string, hint: string = ''): string {
    let head = '';
    const hn = Math.min(bytes.length, 4096);
    for (let i = 0; i < hn; i++) {
      head += String.fromCharCode(bytes[i]);
    }
    const csFull = HttpUtil.charsetOf(contentType, hint, head).trim().toLowerCase();
    const utf8First = (): string => {
      const s = HttpUtil.decodeAs(bytes, 'utf-8');
      if (s !== null) {
        return s;
      }
      const g = HttpUtil.decodeAs(bytes, 'gb18030');
      if (g !== null) {
        return g;
      }
      const s2 = HttpUtil.decodeAs(bytes, 'utf-8');
      return s2 === null ? '' : s2;
    };
    if (csFull.length === 0 || csFull === 'utf-8' || csFull === 'utf8') {
      return utf8First();
    }
    if (csFull.indexOf('gb') >= 0) {
      const g = HttpUtil.decodeAs(bytes, 'gb18030');
      if (g !== null) {
        return g;
      }
      return utf8First();
    }
    if (csFull.indexOf('big5') >= 0) {
      const b = HttpUtil.decodeAs(bytes, 'big5');
      if (b !== null) {
        return b;
      }
      return utf8First();
    }
    const s = HttpUtil.decodeAs(bytes, csFull);
    if (s !== null) {
      return s;
    }
    return utf8First();
  }

  /** 文本按 UTF-8 编码为字节（鸿蒙端不做 GBK 表单编码，POST body 统一 UTF-8） */
  static encodeText(s: string): Uint8Array {
    const out = new Uint8Array(s.length * 3);
    let p = 0;
    for (let i = 0; i < s.length; i++) {
      let code = s.charCodeAt(i);
      if (code >= 0xD800 && code <= 0xDBFF && i + 1 < s.length) {
        const next = s.charCodeAt(i + 1);
        if (next >= 0xDC00 && next <= 0xDFFF) {
          code = 0x10000 + ((code - 0xD800) << 10) + (next - 0xDC00);
          i++;
        }
      }
      if (code < 0x80) {
        out[p] = code;
        p += 1;
      } else if (code < 0x800) {
        out[p] = 0xC0 | (code >> 6);
        out[p + 1] = 0x80 | (code & 0x3F);
        p += 2;
      } else if (code < 0x10000) {
        out[p] = 0xE0 | (code >> 12);
        out[p + 1] = 0x80 | ((code >> 6) & 0x3F);
        out[p + 2] = 0x80 | (code & 0x3F);
        p += 3;
      } else {
        out[p] = 0xF0 | (code >> 18);
        out[p + 1] = 0x80 | ((code >> 12) & 0x3F);
        out[p + 2] = 0x80 | ((code >> 6) & 0x3F);
        out[p + 3] = 0x80 | (code & 0x3F);
        p += 4;
      }
    }
    return out.slice(0, p);
  }
}
