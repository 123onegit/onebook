// 官网朗读中转动态签名（HMAC-SHA256，与 Android / Windows / iOS / 服务端同一套协议）
// canonical = METHOD \n target(pathname+search) \n appId \n ts \n nonce \n sha256hex(body)

import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { util } from '@kit.ArkTS';

export const TTS_APP_ID: string = 'onebook';
export const TTS_APP_SECRET: string = 'ob-tts-7f3a9c2e5b1d4086a9e7c3f5d2b8401e';
export const TTS_HOST: string = 'https://onebookreader.click';

export function utf8Bytes(s: string): Uint8Array {
  return new util.TextEncoder().encodeInto(s);
}

export function toHex(bytes: Uint8Array): string {
  let out = '';
  for (let i = 0; i < bytes.length; i++) {
    const h = bytes[i].toString(16);
    out += h.length === 1 ? '0' + h : h;
  }
  return out;
}

export async function signHeaders(method: string, target: string, body: Uint8Array): Promise<Map<string, string>> {
  const ts = String(Math.floor(Date.now() / 1000));
  const rand = cryptoFramework.createRandom();
  const nonce = toHex(rand.generateRandomSync(16).data);

  const md = cryptoFramework.createMd('SHA256');
  await md.update({ data: body });
  const digest = await md.digest();
  const bodyHash = toHex(digest.data);

  const canonical = [method.toUpperCase(), target, TTS_APP_ID, ts, nonce, bodyHash].join('\n');

  const mac = cryptoFramework.createMac('SHA256');
  const key: cryptoFramework.SymmetricKey = { data: utf8Bytes(TTS_APP_SECRET) };
  await mac.init(key);
  await mac.update({ data: utf8Bytes(canonical) });
  const signBlob = await mac.doFinal();
  const sign = toHex(signBlob.data);

  const headers = new Map<string, string>();
  headers.set('X-OB-App', TTS_APP_ID);
  headers.set('X-OB-Ts', ts);
  headers.set('X-OB-Nonce', nonce);
  headers.set('X-OB-Sign', sign);
  return headers;
}
