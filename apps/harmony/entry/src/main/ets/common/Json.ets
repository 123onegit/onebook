// 动态 JSON 访问工具：Legado 书源 / JSONPath 都是运行时结构，这里统一用 JVal 做安全取值

export type JVal = Object | null | undefined;

export function parseJson(text: string): JVal {
  try {
    return JSON.parse(text) as Object;
  } catch (e) {
    return undefined;
  }
}

export function jGet(obj: JVal, key: string): JVal {
  if (obj === null || obj === undefined) {
    return undefined;
  }
  if (typeof obj !== 'object') {
    return undefined;
  }
  if (Array.isArray(obj)) {
    return undefined;
  }
  const rec = obj as Record<string, Object>;
  return rec[key] as JVal;
}

export function jHas(obj: JVal, key: string): boolean {
  if (obj === null || obj === undefined || typeof obj !== 'object' || Array.isArray(obj)) {
    return false;
  }
  const rec = obj as Record<string, Object>;
  return Object.keys(rec).indexOf(key) >= 0;
}

export function jArr(v: JVal): Object[] | null {
  if (v === null || v === undefined) {
    return null;
  }
  if (Array.isArray(v)) {
    return v as Object[];
  }
  return null;
}

export function jDict(v: JVal): Record<string, Object> | null {
  if (v === null || v === undefined) {
    return null;
  }
  if (typeof v !== 'object' || Array.isArray(v)) {
    return null;
  }
  return v as Record<string, Object>;
}

export function jValues(obj: Record<string, Object>): Object[] {
  const keys = Object.keys(obj);
  const out: Object[] = [];
  for (let i = 0; i < keys.length; i++) {
    out.push(obj[keys[i]]);
  }
  return out;
}

export function anyStr(v: JVal): string {
  if (v === null || v === undefined) {
    return '';
  }
  const t = typeof v;
  if (t === 'string') {
    const s = v as string;
    return s === 'null' ? '' : s;
  }
  if (t === 'number' || t === 'boolean') {
    return String(v);
  }
  if (Array.isArray(v)) {
    return String(v);
  }
  return String(v);
}

export function anyStrOrArray(v: JVal): string {
  if (v === null || v === undefined) {
    return '';
  }
  const arr = jArr(v);
  if (arr !== null) {
    const parts: string[] = [];
    for (let i = 0; i < arr.length; i++) {
      const s = anyStr(arr[i]);
      if (s.length > 0) {
        parts.push(s);
      }
    }
    return parts.join(',');
  }
  if (typeof v === 'object') {
    return JSON.stringify(v);
  }
  return anyStr(v);
}

export function anyDict(v: JVal): Record<string, Object> {
  const d = jDict(v);
  if (d !== null) {
    return d;
  }
  return {};
}
