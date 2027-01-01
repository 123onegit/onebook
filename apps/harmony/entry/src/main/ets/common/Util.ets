// 纯文本 / 数值工具（ArkTS，无平台依赖）

export function clampValue(v: number, lo: number, hi: number): number {
  return Math.min(Math.max(v, lo), hi);
}

export function regexFirst(text: string, pattern: string, group: number = 1): string | null {
  try {
    const re = new RegExp(pattern);
    const m = re.exec(text);
    if (m === null) {
      return null;
    }
    if (group < m.length) {
      const v = m[group];
      return v === undefined ? null : v;
    }
    return null;
  } catch (e) {
    return null;
  }
}

export function regexReplace(text: string, pattern: string, replacement: string): string {
  try {
    const re = new RegExp(pattern, 'g');
    return text.replace(re, replacement);
  } catch (e) {
    return text;
  }
}

export function timeAgoText(ts: number): string {
  const now = Date.now() / 1000;
  const d = Math.max(0, now - ts);
  if (d < 60) {
    return '刚刚';
  }
  if (d < 3600) {
    return Math.floor(d / 60) + ' 分钟前';
  }
  if (d < 86400) {
    return Math.floor(d / 3600) + ' 小时前';
  }
  if (d < 86400 * 30) {
    return Math.floor(d / 86400) + ' 天前';
  }
  const dt = new Date(ts * 1000);
  const y = dt.getFullYear();
  const m = dt.getMonth() + 1;
  const day = dt.getDate();
  const mm = m < 10 ? '0' + m : '' + m;
  const dd = day < 10 ? '0' + day : '' + day;
  return y + '-' + mm + '-' + dd;
}

export function formatWordCount(raw: string): string {
  const t = raw.trim();
  if (t.length === 0) {
    return '';
  }
  if (t.indexOf('字') >= 0) {
    return t;
  }
  const n = Number(t);
  if (!isNaN(n) && t.length > 0) {
    if (n >= 10000) {
      return (n / 10000).toFixed(1) + ' 万字';
    }
    return Math.floor(n) + ' 字';
  }
  return t;
}

export function errorText(e: Object): string {
  if (e instanceof Error && e.message !== undefined && e.message !== '') {
    return e.message;
  }
  return String(e);
}

/** 按标点切成适合 TTS 的句子（与 iOS / 桌面端规则一致） */
export function splitTTS(text: string): string[] {
  const out: string[] = [];
  let buf = '';
  const enders = '。！？；…!?;';
  for (let i = 0; i < text.length; i++) {
    const ch = text.charAt(i);
    if (ch === '\n') {
      const t = buf.trim();
      if (t.length > 0) {
        out.push(t);
      }
      buf = '';
      continue;
    }
    buf += ch;
    if (enders.indexOf(ch) >= 0) {
      const t = buf.trim();
      if (t.length >= 2) {
        out.push(t);
        buf = '';
      }
    } else if (buf.length >= 120) {
      const t = buf.trim();
      if (t.length > 0) {
        out.push(t);
        buf = '';
      }
    }
  }
  const t = buf.trim();
  if (t.length > 0) {
    out.push(t);
  }
  return out;
}

/** 限制并发执行（最多 limit 个同时进行），保持结果顺序 */
export async function mapLimit<T, R>(items: T[], limit: number, task: (item: T) => Promise<R>): Promise<R[]> {
  const results: R[] = [];
  let next = 0;
  const workerCount = Math.min(Math.max(1, limit), Math.max(1, items.length));
  const workers: Promise<void>[] = [];
  for (let w = 0; w < workerCount; w++) {
    const worker: Promise<void> = (async (): Promise<void> => {
      while (next < items.length) {
        const idx = next;
        next++;
        results[idx] = await task(items[idx]);
      }
    })();
    workers.push(worker);
  }
  await Promise.all(workers);
  return results;
}

/** 给 Promise 加超时：超时返回 null（不取消底层任务） */
export async function withTimeout<T>(ms: number, p: Promise<T>): Promise<T | null> {
  let timer: number = -1;
  const timeout = new Promise<null>((resolve: (v: null) => void) => {
    timer = setTimeout(() => {
      resolve(null);
    }, ms);
  });
  try {
    const r = await Promise.race([p, timeout]);
    return r as T | null;
  } catch (e) {
    return null;
  } finally {
    clearTimeout(timer);
  }
}
