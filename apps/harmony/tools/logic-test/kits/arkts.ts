// @kit.ArkTS 模拟：util.TextDecoder / util.TextEncoder 用 Node(WHATWG) 实现
export const util: any = {
  TextDecoder: {
    create: (encoding: string = 'utf-8', options?: { fatal?: boolean; ignoreBOM?: boolean }) => {
      const dec = new TextDecoder(encoding, { fatal: options?.fatal === true, ignoreBOM: options?.ignoreBOM === true });
      return {
        decodeWithStream: (bytes: Uint8Array) => dec.decode(bytes)
      };
    }
  },
  TextEncoder: class {
    encodeInto(s: string): Uint8Array {
      return new TextEncoder().encode(s);
    }
  }
};
