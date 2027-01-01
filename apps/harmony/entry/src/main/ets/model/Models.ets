// 数据模型（与 iOS / 桌面端保持一致）

import { anyDict, anyStr, anyStrOrArray, jDict, jGet, jHas, JVal } from '../common/Json';

// MARK: - 章节 / 书籍

export interface Chapter {
  index: number;
  title: string;
  url: string;
}

export interface BookMeta {
  title: string;
  author: string;
  cover: string;
  intro: string;
  kind: string;
  wordCount: string;
  lastChapter: string;
  bookUrl: string;
  sourceUrl: string;
  sourceName: string;
}

export function newBookMeta(): BookMeta {
  const m: BookMeta = {
    title: '',
    author: '',
    cover: '',
    intro: '',
    kind: '',
    wordCount: '',
    lastChapter: '',
    bookUrl: '',
    sourceUrl: '',
    sourceName: ''
  };
  return m;
}

export function metaId(m: BookMeta): string {
  return m.sourceUrl + '|' + m.bookUrl;
}

export interface Book {
  id: string;
  title: string;
  author: string;
  cover: string;
  intro: string;
  kind: string;
  wordCount: string;
  lastChapter: string;
  sourceUrl: string;
  sourceName: string;
  bookUrl: string;
  tocUrl: string;
  chapters: Chapter[];
  chapterIndex: number;
  charOffset: number;
  addedAt: number;
  updatedAt: number;
}

export function bookFrom(meta: BookMeta, chapters: Chapter[], tocUrl: string): Book {
  const now = Date.now() / 1000;
  const b: Book = {
    id: metaId(meta),
    title: meta.title,
    author: meta.author,
    cover: meta.cover,
    intro: meta.intro,
    kind: meta.kind,
    wordCount: meta.wordCount,
    lastChapter: meta.lastChapter,
    sourceUrl: meta.sourceUrl,
    sourceName: meta.sourceName,
    bookUrl: meta.bookUrl,
    tocUrl: tocUrl,
    chapters: chapters,
    chapterIndex: 0,
    charOffset: 0,
    addedAt: now,
    updatedAt: now
  };
  return b;
}

export function currentChapterTitle(b: Book): string {
  if (b.chapterIndex >= 0 && b.chapterIndex < b.chapters.length) {
    return b.chapters[b.chapterIndex].title;
  }
  return '';
}

/** 空书籍（给 @Prop 默认值用） */
export function emptyBook(): Book {
  const b: Book = {
    id: '',
    title: '',
    author: '',
    cover: '',
    intro: '',
    kind: '',
    wordCount: '',
    lastChapter: '',
    sourceUrl: '',
    sourceName: '',
    bookUrl: '',
    tocUrl: '',
    chapters: [],
    chapterIndex: 0,
    charOffset: 0,
    addedAt: 0,
    updatedAt: 0
  };
  return b;
}

export function emptyChapter(): Chapter {
  const c: Chapter = { index: 0, title: '', url: '' };
  return c;
}

/** 空书源（给 @Prop 默认值用） */
export function emptySource(): BookSource {
  const s: BookSource = {
    url: '',
    name: '',
    group: '',
    comment: '',
    enabled: false,
    enabledExplore: false,
    header: '',
    searchUrl: '',
    exploreUrl: '',
    ruleSearch: newSearchRule(),
    ruleExplore: newSearchRule(),
    ruleBookInfo: {
      initRule: '', name: '', author: '', kind: '', wordCount: '', lastChapter: '', intro: '', coverUrl: '', tocUrl: ''
    },
    ruleToc: { chapterList: '', chapterName: '', chapterUrl: '', nextTocUrl: '' },
    ruleContent: { content: '', title: '', nextContentUrl: '', sourceRegex: '', replaceRegex: '' },
    health: 'unknown',
    healthMsg: '',
    checkedAt: 0,
    addedAt: 0
  };
  return s;
}

// MARK: - 书源规则

export interface SearchRule {
  bookList: string;
  name: string;
  author: string;
  kind: string;
  wordCount: string;
  lastChapter: string;
  intro: string;
  coverUrl: string;
  bookUrl: string;
  checkKeyWord: string;
}

export function newSearchRule(): SearchRule {
  const r: SearchRule = {
    bookList: '',
    name: '',
    author: '',
    kind: '',
    wordCount: '',
    lastChapter: '',
    intro: '',
    coverUrl: '',
    bookUrl: '',
    checkKeyWord: ''
  };
  return r;
}

export interface BookInfoRule {
  initRule: string;
  name: string;
  author: string;
  kind: string;
  wordCount: string;
  lastChapter: string;
  intro: string;
  coverUrl: string;
  tocUrl: string;
}

export interface TocRule {
  chapterList: string;
  chapterName: string;
  chapterUrl: string;
  nextTocUrl: string;
}

export interface ContentRule {
  content: string;
  title: string;
  nextContentUrl: string;
  sourceRegex: string;
  replaceRegex: string;
}

export interface BookSource {
  url: string;
  name: string;
  group: string;
  comment: string;
  enabled: boolean;
  enabledExplore: boolean;
  header: string;
  searchUrl: string;
  exploreUrl: string;
  ruleSearch: SearchRule;
  ruleExplore: SearchRule;
  ruleBookInfo: BookInfoRule;
  ruleToc: TocRule;
  ruleContent: ContentRule;
  health: string;
  healthMsg: string;
  checkedAt: number;
  addedAt: number;
}

export interface ParsedSources {
  list: BookSource[];
}

function pickStr(d: Record<string, Object>, a: string, b: string): string {
  const va = anyStr(jGet(d, a)).trim();
  if (va.length > 0) {
    return va;
  }
  return anyStr(jGet(d, b)).trim();
}

function normSearch(raw: JVal): SearchRule {
  const x = anyDict(raw);
  const r: SearchRule = {
    bookList: pickStr(x, 'bookList', 'list'),
    name: anyStr(jGet(x, 'name')),
    author: anyStr(jGet(x, 'author')),
    kind: anyStr(jGet(x, 'kind')),
    wordCount: anyStr(jGet(x, 'wordCount')),
    lastChapter: anyStr(jGet(x, 'lastChapter')),
    intro: anyStr(jGet(x, 'intro')),
    coverUrl: pickStr(x, 'coverUrl', 'cover'),
    bookUrl: pickStr(x, 'bookUrl', 'detail'),
    checkKeyWord: anyStr(jGet(x, 'checkKeyWord'))
  };
  return r;
}

/** 解析单个 Legado 书源；不是书源结构时返回 null */
export function parseBookSource(input: JVal): BookSource | null {
  const o = jDict(input);
  if (o === null) {
    return null;
  }
  const looks = jHas(o, 'bookSourceUrl') || jHas(o, 'url') ||
    (jHas(o, 'bookSourceName') && (jHas(o, 'ruleSearch') || jHas(o, 'searchUrl'))) ||
    jHas(o, 'ruleToc') || jHas(o, 'bookSourceName');
  if (!looks) {
    return null;
  }
  const info = anyDict(jGet(o, 'ruleBookInfo'));
  const toc = anyDict(jGet(o, 'ruleToc'));
  const content = anyDict(jGet(o, 'ruleContent'));

  const rawUrl = anyStr(jGet(o, 'bookSourceUrl')).trim();
  let finalUrl = rawUrl.length > 0 ? rawUrl : anyStr(jGet(o, 'url')).trim();

  let name = anyStr(jGet(o, 'bookSourceName')).trim();
  if (name.length === 0) {
    name = anyStr(jGet(o, 'name')).trim();
  }
  const g1 = anyStrOrArray(jGet(o, 'bookSourceGroup'));
  const group = g1.length > 0 ? g1 : anyStrOrArray(jGet(o, 'group'));

  const cover1 = anyStr(jGet(info, 'coverUrl'));
  const tocList1 = anyStr(jGet(toc, 'chapterList'));
  const tocName1 = anyStr(jGet(toc, 'chapterName'));
  const tocUrl1 = anyStr(jGet(toc, 'chapterUrl'));
  const nextToc1 = anyStr(jGet(toc, 'nextTocUrl'));
  const nextContent1 = anyStr(jGet(content, 'nextContentUrl'));

  const src: BookSource = {
    url: finalUrl,
    name: name,
    group: group,
    comment: anyStr(jGet(o, 'bookSourceComment')),
    enabled: true,
    enabledExplore: false,
    header: anyStr(jGet(o, 'header')),
    searchUrl: anyStr(jGet(o, 'searchUrl')),
    exploreUrl: anyStr(jGet(o, 'exploreUrl')),
    ruleSearch: normSearch(jGet(o, 'ruleSearch')),
    ruleExplore: normSearch(jGet(o, 'ruleExplore')),
    ruleBookInfo: {
      initRule: anyStr(jGet(info, 'init')),
      name: anyStr(jGet(info, 'name')),
      author: anyStr(jGet(info, 'author')),
      kind: anyStr(jGet(info, 'kind')),
      wordCount: anyStr(jGet(info, 'wordCount')),
      lastChapter: anyStr(jGet(info, 'lastChapter')),
      intro: anyStr(jGet(info, 'intro')),
      coverUrl: cover1.length > 0 ? cover1 : anyStr(jGet(info, 'cover')),
      tocUrl: anyStr(jGet(info, 'tocUrl'))
    },
    ruleToc: {
      chapterList: tocList1.length > 0 ? tocList1 : anyStr(jGet(toc, 'list')),
      chapterName: tocName1.length > 0 ? tocName1 : anyStr(jGet(toc, 'name')),
      chapterUrl: tocUrl1.length > 0 ? tocUrl1 : anyStr(jGet(toc, 'url')),
      nextTocUrl: nextToc1.length > 0 ? nextToc1 : anyStr(jGet(toc, 'next'))
    },
    ruleContent: {
      content: anyStr(jGet(content, 'content')),
      title: anyStr(jGet(content, 'title')),
      nextContentUrl: nextContent1.length > 0 ? nextContent1 : anyStr(jGet(content, 'next')),
      sourceRegex: anyStr(jGet(content, 'sourceRegex')),
      replaceRegex: anyStr(jGet(content, 'replaceRegex'))
    },
    health: 'unknown',
    healthMsg: '',
    checkedAt: 0,
    addedAt: Date.now() / 1000
  };

  // enabled / enabledExplore 只在原 JSON 明确给出布尔值时才采用（默认与 iOS 一致：enabled=true，enabledExplore=false）
  const en = jGet(o, 'enabled');
  if (typeof en === 'boolean') {
    src.enabled = en as boolean;
  }
  const enEx = jGet(o, 'enabledExplore');
  if (typeof enEx === 'boolean') {
    src.enabledExplore = enEx as boolean;
  }
  if (finalUrl.length === 0) {
    return src;
  }
  return src;
}

// MARK: - 设置

export interface AppSettings {
  fontSize: number;
  lineSpacing: number;
  themeIndex: number;
  fontFamily: number;
  ttsEngine: string;
  ttsVoice: string;
  ttsRate: number;
  ttsAutoNext: boolean;
}

export function createSettings(): AppSettings {
  const s: AppSettings = {
    fontSize: 19,
    lineSpacing: 8,
    themeIndex: 0,
    fontFamily: 0,
    ttsEngine: 'edge',
    ttsVoice: '晓晓 温柔',
    ttsRate: 1.0,
    ttsAutoNext: true
  };
  return s;
}

/** 从已解析的 JSON 里合并设置（缺字段用默认值） */
export function normalizeSettings(v: JVal, base: AppSettings): AppSettings {
  const d = jDict(v);
  if (d === null) {
    return base;
  }
  const out: AppSettings = {
    fontSize: base.fontSize,
    lineSpacing: base.lineSpacing,
    themeIndex: base.themeIndex,
    fontFamily: base.fontFamily,
    ttsEngine: base.ttsEngine,
    ttsVoice: base.ttsVoice,
    ttsRate: base.ttsRate,
    ttsAutoNext: base.ttsAutoNext
  };
  const fs = jGet(d, 'fontSize');
  if (typeof fs === 'number') {
    out.fontSize = fs as number;
  }
  const ls = jGet(d, 'lineSpacing');
  if (typeof ls === 'number') {
    out.lineSpacing = ls as number;
  }
  const ti = jGet(d, 'themeIndex');
  if (typeof ti === 'number') {
    out.themeIndex = ti as number;
  }
  const ff = jGet(d, 'fontFamily');
  if (typeof ff === 'number') {
    out.fontFamily = ff as number;
  }
  const te = jGet(d, 'ttsEngine');
  if (typeof te === 'string') {
    out.ttsEngine = te as string;
  }
  const tv = jGet(d, 'ttsVoice');
  if (typeof tv === 'string') {
    out.ttsVoice = tv as string;
  }
  const tr = jGet(d, 'ttsRate');
  if (typeof tr === 'number') {
    out.ttsRate = tr as number;
  }
  const ta = jGet(d, 'ttsAutoNext');
  if (typeof ta === 'boolean') {
    out.ttsAutoNext = ta as boolean;
  }
  return out;
}

// MARK: - 缓存 / 备份 / 更新

export interface StoreCacheEntry {
  books: BookMeta[];
  at: number;
}

export interface BackupFile {
  app: string;
  version: string;
  exportedAt: number;
  books: Book[];
  sources: BookSource[];
  settings: AppSettings;
}

export interface UpdateInfo {
  latest: string;
  releasedAt?: string;
  page?: string;
  notes?: string[];
}
