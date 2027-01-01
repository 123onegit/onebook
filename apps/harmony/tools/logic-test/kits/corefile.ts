// @kit.CoreFileKit 模拟：内存文件系统
const files: Map<string, Uint8Array> = new Map();
const fds: Map<number, string> = new Map();
let nextFd = 1;

const enc = new TextEncoder();
const dec = new TextDecoder('utf-8');

export const fileIo: any = {
  OpenMode: { READ_ONLY: 0, WRITE_ONLY: 1, READ_WRITE: 2, CREATE: 64, TRUNC: 512 },
  accessSync: (p: string): boolean => files.has(p),
  openSync: (p: string, mode: number): { fd: number } => {
    const exists = files.has(p);
    const canWrite = (mode & 1) !== 0 || (mode & 2) !== 0;
    if (!exists) {
      if (canWrite || (mode & 64) !== 0) {
        files.set(p, new Uint8Array(0));
      }
    }
    const fd = nextFd++;
    fds.set(fd, p);
    return { fd };
  },
  readSync: (fd: number, buf: ArrayBuffer): number => {
    const p = fds.get(fd);
    const data = (p === undefined ? undefined : files.get(p)) ?? new Uint8Array(0);
    const view = new Uint8Array(buf);
    const n = Math.min(view.length, data.length);
    view.set(data.subarray(0, n));
    return n;
  },
  writeSync: (fd: number, data: string | ArrayBuffer): number => {
    const p = fds.get(fd);
    if (p === undefined) {
      return 0;
    }
    const bytes = typeof data === 'string' ? enc.encode(data) : new Uint8Array(data);
    files.set(p, bytes.slice());
    return bytes.length;
  },
  statSync: (p: string): { size: number } => ({ size: (files.get(p) ?? new Uint8Array(0)).length }),
  closeSync: (fd: number): void => {
    fds.delete(fd);
  }
};

export const __files: Map<string, Uint8Array> = files;
export function __readText(p: string): string {
  return dec.decode(files.get(p) ?? new Uint8Array(0));
}
