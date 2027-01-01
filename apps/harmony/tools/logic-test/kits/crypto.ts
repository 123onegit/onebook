// @kit.CryptoArchitectureKit 模拟：WebCrypto 实现 SHA256 / HMAC-SHA256 / 随机数
function toBytes(input: Uint8Array | ArrayBuffer): Uint8Array {
  return input instanceof Uint8Array ? input : new Uint8Array(input);
}

function concat(chunks: Uint8Array[]): Uint8Array {
  let total = 0;
  for (const c of chunks) {
    total += c.length;
  }
  const out = new Uint8Array(total);
  let off = 0;
  for (const c of chunks) {
    out.set(c, off);
    off += c.length;
  }
  return out;
}

export namespace cryptoFramework {
  export interface DataBlob {
    data: Uint8Array;
  }

  export interface SymmetricKey {
    data: Uint8Array;
  }

  export interface Md {
    update(input: DataBlob): Promise<void>;
    digest(): Promise<DataBlob>;
  }

  export interface Mac {
    init(key: SymmetricKey): Promise<void>;
    update(input: DataBlob): Promise<void>;
    doFinal(): Promise<DataBlob>;
  }

  export interface Random {
    generateRandomSync(len: number): DataBlob;
  }

  export function createMd(alg: string): Md {
    const chunks: Uint8Array[] = [];
    return {
      update: async (input: DataBlob): Promise<void> => {
        chunks.push(toBytes(input.data));
      },
      digest: async (): Promise<DataBlob> => {
        const d = await crypto.subtle.digest('SHA-256', concat(chunks) as any);
        return { data: new Uint8Array(d) };
      }
    };
  }

  export function createMac(alg: string): Mac {
    let keyBytes: Uint8Array = new Uint8Array(0);
    const chunks: Uint8Array[] = [];
    return {
      init: async (key: SymmetricKey): Promise<void> => {
        keyBytes = toBytes(key.data);
      },
      update: async (input: DataBlob): Promise<void> => {
        chunks.push(toBytes(input.data));
      },
      doFinal: async (): Promise<DataBlob> => {
        const k = await crypto.subtle.importKey('raw', keyBytes as any, { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
        const sig = await crypto.subtle.sign('HMAC', k, concat(chunks) as any);
        return { data: new Uint8Array(sig) };
      }
    };
  }

  export function createRandom(): Random {
    return {
      generateRandomSync: (len: number): DataBlob => {
        const b = new Uint8Array(len);
        crypto.getRandomValues(b);
        return { data: b };
      }
    };
  }
}
