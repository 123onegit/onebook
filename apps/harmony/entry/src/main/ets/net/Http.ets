// 网络请求（HarmonyOS NetworkKit 封装）：二进制优先返回，文本自行解 GBK / UTF-8

import { http } from '@kit.NetworkKit';
import { util } from '@kit.ArkTS';
import { HttpResult, HttpUtil, TextResult } from './HttpUtil';

export class HttpError extends Error {
  constructor(message: string) {
    super(message);
    this.name = 'HttpError';
  }
}

export class Http {
  private static decoderReady: boolean = false;

  static ensureDecoder(): void {
    if (Http.decoderReady) {
      return;
    }
    Http.decoderReady = true;
    HttpUtil.charsetDecoder = (bytes: Uint8Array, charset: string): string | null => {
      let name = charset.trim().toLowerCase();
      if (name === 'gb2312' || name === 'gbk' || name === 'gb' || name === 'gb18030') {
        name = 'gb18030';
      } else if (name === 'utf8') {
        name = 'utf-8';
      } else if (name === 'big5-hkscs') {
        name = 'big5';
      }
      try {
        const dec = util.TextDecoder.create(name, { fatal: true });
        return dec.decodeWithStream(bytes, { stream: false });
      } catch (e) {
        return null;
      }
    };
  }

  static async send(url: string, method: string = 'GET', headers: Map<string, string> | null = null,
    body: Uint8Array | null = null, timeout: number = 15): Promise<HttpResult> {
    Http.ensureDecoder();
    const u = HttpUtil.makeURL(url);
    if (u === null) {
      throw new HttpError('地址无效');
    }
    const headerRec: Record<string, string> = {
      'User-Agent': HttpUtil.defaultUA,
      'Accept': 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
      'Accept-Language': 'zh-CN,zh;q=0.9'
    };
    if (headers !== null) {
      headers.forEach((v: string, k: string) => {
        headerRec[k] = v;
      });
    }
    const ms = Math.max(1000, Math.floor(timeout * 1000));
    let opts: http.HttpRequestOptions = {
      method: method.toUpperCase() === 'POST' ? http.RequestMethod.POST : http.RequestMethod.GET,
      header: headerRec,
      expectDataType: http.HttpDataType.ARRAY_BUFFER,
      connectTimeout: ms,
      readTimeout: ms + 5000,
      usingCache: false
    };
    if (body !== null && body.length > 0) {
      const ab = new ArrayBuffer(body.length);
      new Uint8Array(ab).set(body);
      opts.extraData = ab;
    }
    const req = http.createHttp();
    try {
      const resp = await req.request(u, opts);
      let code = 0;
      if (typeof resp.responseCode === 'number') {
        code = resp.responseCode as number;
      }
      let ct = '';
      if (resp.header !== null && resp.header !== undefined) {
        const rec = resp.header as Record<string, Object>;
        const keys = Object.keys(rec);
        for (let i = 0; i < keys.length; i++) {
          if (keys[i].toLowerCase() === 'content-type') {
            ct = String(rec[keys[i]]);
            break;
          }
        }
      }
      if (code === 0 || code >= 400) {
        throw new HttpError('HTTP ' + code);
      }
      let data: ArrayBuffer;
      if (resp.result instanceof ArrayBuffer) {
        data = resp.result as ArrayBuffer;
      } else if (typeof resp.result === 'string') {
        const s = resp.result as string;
        const bytes = HttpUtil.encodeText(s);
        const ab = new ArrayBuffer(bytes.length);
        new Uint8Array(ab).set(bytes);
        data = ab;
      } else {
        data = new ArrayBuffer(0);
      }
      const res: HttpResult = { data: data, status: code, url: u, contentType: ct };
      return res;
    } catch (e) {
      if (e instanceof HttpError) {
        throw e;
      }
      throw new HttpError('网络请求失败');
    } finally {
      req.destroy();
    }
  }

  static async text(url: string, headers: Map<string, string> | null = null, method: string = 'GET',
    body: Uint8Array | null = null, timeout: number = 15, charsetHint: string = ''): Promise<TextResult> {
    const r = await Http.send(url, method, headers, body, timeout);
    const bytes = new Uint8Array(r.data);
    const text = HttpUtil.decode(bytes, r.contentType, charsetHint);
    const res: TextResult = { text: text, url: r.url, contentType: r.contentType };
    return res;
  }

  static async binary(url: string, headers: Map<string, string> | null = null, timeout: number = 15): Promise<HttpResult> {
    return Http.send(url, 'GET', headers, null, timeout);
  }
}
