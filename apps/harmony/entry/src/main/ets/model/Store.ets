// 全局本地存储（书架 / 书源 / 设置 / 书城缓存 / 备份）+ 极简状态总线

import { fileIo as fs } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { HttpUtil } from '../net/HttpUtil';
import { Http } from '../net/Http';
import {
  AppSettings,
  BackupFile,
  Book,
  BookMeta,
  BookSource,
  Chapter,
  createSettings,
  metaId,
  normalizeSettings,
  parseBookSource,
  StoreCacheEntry,
  UpdateInfo
} from './Models';
import { CheckResult, SourceEngine } from '../engine/SourceEngine';
import { anyStr, jArr, jDict, jGet, JVal, parseJson } from '../common/Json';
import { errorText, mapLimit } from '../common/Util';
import { bookFrom } from './Models';

export type StoreListener = () => void;

function hostOf(url: string): string {
  const idx = url.indexOf('://');
  if (idx < 0) {
    return '';
  }
  const rest = url.substring(idx + 3);
  const slash = rest.indexOf('/');
  return slash >= 0 ? rest.substring(0, slash) : rest;
}

export class Store {
  private static inst: Store | null = null;

  static get(): Store {
    if (Store.inst === null) {
      Store.inst = new Store();
    }
    return Store.inst;
  }

  readonly appVersion: string = '0.3.5';
  readonly buildNumber: string = '9';

  books: Book[] = [];
  sources: BookSource[] = [];
  settings: AppSettings = createSettings();

  private cacheMap: Record<string, StoreCacheEntry> = {};
  private dir: string = '';
  private ready: boolean = false;
  private listeners: StoreListener[] = [];
  private toastTimer: number = -1;

  // 导航状态（Index 监听并渲染覆盖层）
  readerBookId: string = '';
  detailMeta: BookMeta | null = null;
  showSources: boolean = false;

  init(filesDir: string): void {
    if (this.ready) {
      return;
    }
    this.dir = filesDir;
    this.ready = true;
    this.loadAll();
  }

  // MARK: - 监听

  addListener(fn: StoreListener): void {
    this.listeners.push(fn);
  }

  removeListener(fn: StoreListener): void {
    const i = this.listeners.indexOf(fn);
    if (i >= 0) {
      this.listeners.splice(i, 1);
    }
  }

  emit(): void {
    const copy = this.listeners.slice();
    for (let i = 0; i < copy.length; i++) {
      try {
        copy[i]();
      } catch (e) {
        // 单个监听器异常不影响其它监听器
      }
    }
  }

  // MARK: - 持久化

  private readText(name: string): string {
    try {
      const p = this.dir + '/' + name;
      if (!fs.accessSync(p)) {
        return '';
      }
      const f = fs.openSync(p, fs.OpenMode.READ_ONLY);
      const stat = fs.statSync(p);
      const size = stat.size;
      if (size <= 0) {
        fs.closeSync(f.fd);
        return '';
      }
      const buf = new ArrayBuffer(size);
      const len = fs.readSync(f.fd, buf);
      fs.closeSync(f.fd);
      const dec = util.TextDecoder.create('utf-8', { ignoreBOM: true });
      return dec.decodeWithStream(new Uint8Array(buf, 0, len), { stream: false });
    } catch (e) {
      return '';
    }
  }

  private writeText(name: string, content: string): void {
    try {
      const p = this.dir + '/' + name;
      const f = fs.openSync(p, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      fs.writeSync(f.fd, content);
      fs.closeSync(f.fd);
    } catch (e) {
      // 忽略写入失败
    }
  }

  private loadAll(): void {
    const t1 = this.readText('library.json');
    if (t1.length > 0) {
      try {
        const v = JSON.parse(t1) as Book[];
        if (Array.isArray(v)) {
          this.books = v;
        }
      } catch (e) {
        // 损坏文件忽略
      }
    }
    const t2 = this.readText('sources.json');
    if (t2.length > 0) {
      try {
        const v = JSON.parse(t2) as BookSource[];
        if (Array.isArray(v)) {
          this.sources = v;
        }
      } catch (e) {
      }
    }
    const t3 = this.readText('settings.json');
    if (t3.length > 0) {
      this.settings = normalizeSettings(parseJson(t3), createSettings());
    }
    const t4 = this.readText('cache.json');
    if (t4.length > 0) {
      const d = jDict(parseJson(t4));
      if (d !== null) {
        this.cacheMap = d as Record<string, StoreCacheEntry>;
      }
    }
  }

  saveBooks(): void {
    this.writeText('library.json', JSON.stringify(this.books));
    this.emit();
  }

  saveSources(): void {
    this.writeText('sources.json', JSON.stringify(this.sources));
    this.emit();
  }

  saveSettings(): void {
    this.writeText('settings.json', JSON.stringify(this.settings));
    this.emit();
  }

  private saveCache(): void {
    this.writeText('cache.json', JSON.stringify(this.cacheMap));
  }

  // MARK: - 提示

  showToast(msg: string): void {
    AppStorage.setOrCreate('toastMsg', msg);
    if (this.toastTimer >= 0) {
      clearTimeout(this.toastTimer);
    }
    this.toastTimer = setTimeout(() => {
      AppStorage.setOrCreate('toastMsg', '');
      this.toastTimer = -1;
    }, 2400);
  }

  // MARK: - 导航

  openReader(bookId: string): void {
    this.readerBookId = bookId;
    this.emit();
  }

  closeReader(): void {
    if (this.readerBookId.length === 0) {
      return;
    }
    this.readerBookId = '';
    this.emit();
  }

  openDetail(meta: BookMeta): void {
    this.detailMeta = meta;
    this.emit();
  }

  closeDetail(): void {
    if (this.detailMeta === null) {
      return;
    }
    this.detailMeta = null;
    this.emit();
  }

  openSources(): void {
    this.detailMeta = null;
    this.showSources = true;
    this.emit();
  }

  closeSources(): void {
    if (!this.showSources) {
      return;
    }
    this.showSources = false;
    this.emit();
  }

  // MARK: - 书架

  book(id: string): Book | null {
    for (let i = 0; i < this.books.length; i++) {
      if (this.books[i].id === id) {
        return this.books[i];
      }
    }
    return null;
  }

  addToShelf(meta: BookMeta, chapters: Chapter[] = [], tocUrl: string = ''): Book {
    const id = metaId(meta);
    for (let i = 0; i < this.books.length; i++) {
      if (this.books[i].id === id) {
        if (chapters.length > 0) {
          this.books[i].chapters = chapters;
          if (tocUrl.length > 0) {
            this.books[i].tocUrl = tocUrl;
          }
          this.books[i].updatedAt = Date.now() / 1000;
          this.saveBooks();
        }
        return this.books[i];
      }
    }
    const b = bookFrom(meta, chapters, tocUrl);
    this.books.unshift(b);
    this.saveBooks();
    return b;
  }

  removeBook(id: string): void {
    const kept: Book[] = [];
    for (let i = 0; i < this.books.length; i++) {
      if (this.books[i].id !== id) {
        kept.push(this.books[i]);
      }
    }
    this.books = kept;
    this.saveBooks();
  }

  updateProgress(bookId: string, chapterIndex: number, charOffset: number): void {
    for (let i = 0; i < this.books.length; i++) {
      if (this.books[i].id === bookId) {
        if (this.books[i].chapterIndex === chapterIndex && this.books[i].charOffset === charOffset) {
          return;
        }
        this.books[i].chapterIndex = chapterIndex;
        this.books[i].charOffset = charOffset;
        this.books[i].updatedAt = Date.now() / 1000;
        this.saveBooks();
        return;
      }
    }
  }

  updateChapters(bookId: string, chapters: Chapter[], tocUrl: string): void {
    for (let i = 0; i < this.books.length; i++) {
      if (this.books[i].id === bookId) {
        this.books[i].chapters = chapters;
        if (tocUrl.length > 0) {
          this.books[i].tocUrl = tocUrl;
        }
        this.books[i].updatedAt = Date.now() / 1000;
        this.saveBooks();
        return;
      }
    }
  }

  // MARK: - 书源

  setSourceEnabled(url: string, on: boolean): void {
    for (let i = 0; i < this.sources.length; i++) {
      if (this.sources[i].url === url) {
        this.sources[i].enabled = on;
        this.saveSources();
        return;
      }
    }
  }

  removeSource(url: string): void {
    const kept: BookSource[] = [];
    for (let i = 0; i < this.sources.length; i++) {
      if (this.sources[i].url !== url) {
        kept.push(this.sources[i]);
      }
    }
    this.sources = kept;
    this.saveSources();
  }

  cleanFailedSources(): number {
    const before = this.sources.length;
    const kept: BookSource[] = [];
    for (let i = 0; i < this.sources.length; i++) {
      if (this.sources[i].health !== 'fail') {
        kept.push(this.sources[i]);
      }
    }
    const n = before - kept.length;
    if (n > 0) {
      this.sources = kept;
      this.saveSources();
    }
    return n;
  }

  setHealth(url: string, ok: boolean, msg: string): void {
    for (let i = 0; i < this.sources.length; i++) {
      if (this.sources[i].url === url) {
        this.sources[i].health = ok ? 'ok' : 'fail';
        this.sources[i].healthMsg = msg;
        this.sources[i].checkedAt = Date.now() / 1000;
        this.saveSources();
        return;
      }
    }
  }

  addSources(list: BookSource[], name: string = '', note: string = ''): number {
    let added = 0;
    for (let i = 0; i < list.length; i++) {
      const s = list[i];
      if (list.length === 1) {
        if (name.length > 0) {
          s.name = name;
        }
        if (note.length > 0) {
          s.comment = note;
        }
      }
      if (s.name.length === 0) {
        const host = hostOf(s.url);
        s.name = host.length > 0 ? host : '未命名书源';
      }
      let found = -1;
      for (let k = 0; k < this.sources.length; k++) {
        if (this.sources[k].url === s.url) {
          found = k;
          break;
        }
      }
      if (found >= 0) {
        s.enabled = this.sources[found].enabled;
        s.health = this.sources[found].health;
        s.healthMsg = this.sources[found].healthMsg;
        s.checkedAt = this.sources[found].checkedAt;
        s.addedAt = this.sources[found].addedAt;
        this.sources[found] = s;
      } else {
        this.sources.push(s);
        added += 1;
      }
    }
    this.saveSources();
    return added;
  }

  async importSources(input: string, name: string, note: string): Promise<string> {
    let text = input.trim();
    if (text.length === 0) {
      return '请填写书源地址或粘贴书源 JSON';
    }
    if (!(text.startsWith('{') || text.startsWith('['))) {
      const u = HttpUtil.makeURL(text);
      if (u === null) {
        return '书源地址需以 http(s):// 开头，或直接粘贴书源 JSON';
      }
      try {
        const res = await Http.text(u, null, 'GET', null, 20, '');
        text = res.text.trim();
      } catch (e) {
        return '下载书源失败：' + errorText(e);
      }
    }
    const obj = parseJson(text);
    if (obj === undefined) {
      return '书源内容不是有效的 JSON';
    }
    const parsed: BookSource[] = [];
    const arr = jArr(obj);
    if (arr !== null) {
      for (let i = 0; i < arr.length; i++) {
        const s = parseBookSource(arr[i]);
        if (s !== null && s.url.length > 0) {
          parsed.push(s);
        }
      }
    } else {
      const s = parseBookSource(obj);
      if (s !== null && s.url.length > 0) {
        parsed.push(s);
      }
    }
    if (parsed.length === 0) {
      return '没有识别到可用的书源（需要 Legado 格式 JSON）';
    }
    const added = this.addSources(parsed, name, note);
    const urls: string[] = [];
    for (let i = 0; i < parsed.length; i++) {
      urls.push(parsed[i].url);
    }
    this.startChecks(urls);
    if (added > 0) {
      return '已添加 ' + added + ' 个书源，正在检测…';
    }
    return '已更新 ' + parsed.length + ' 个书源，正在检测…';
  }

  startChecks(urls: string[] | null): void {
    const targets: BookSource[] = [];
    for (let i = 0; i < this.sources.length; i++) {
      const s = this.sources[i];
      if (urls === null || urls.indexOf(s.url) >= 0) {
        targets.push(s);
      }
    }
    if (targets.length === 0) {
      return;
    }
    for (let t = 0; t < targets.length; t++) {
      for (let i = 0; i < this.sources.length; i++) {
        if (this.sources[i].url === targets[t].url) {
          this.sources[i].health = 'checking';
          this.sources[i].healthMsg = '检测中…';
        }
      }
    }
    this.saveSources();
    // 后台并发检测（最多 3 个同时），结果逐个回写
    mapLimit<BookSource, CheckResult>(targets, 3, async (s: BookSource): Promise<CheckResult> => {
      const r = await SourceEngine.deepCheck(s);
      this.setHealth(s.url, r.ok, r.msg);
      return r;
    }).catch(() => {
      // 忽略
    });
  }

  // MARK: - 书城缓存

  storeKey(sourceUrl: string, channel: string): string {
    return sourceUrl + '|' + channel;
  }

  cacheGet(key: string): StoreCacheEntry | null {
    const e = this.cacheMap[key];
    return e === undefined ? null : e;
  }

  cacheSet(key: string, books: BookMeta[]): void {
    const entry: StoreCacheEntry = { books: books, at: Date.now() / 1000 };
    this.cacheMap[key] = entry;
    this.saveCache();
  }

  // MARK: - 备份

  makeBackupJSON(): string {
    const bf: BackupFile = {
      app: 'ONEBOOK',
      version: this.appVersion,
      exportedAt: Date.now() / 1000,
      books: this.books,
      sources: this.sources,
      settings: this.settings
    };
    return JSON.stringify(bf, null, 2);
  }

  importBackupText(text: string): string {
    const parsed: JVal = parseJson(text);
    const d = jDict(parsed);
    if (d === null) {
      return '备份文件格式不正确';
    }
    const booksArr = jArr(jGet(d, 'books'));
    const srcArr = jArr(jGet(d, 'sources'));
    if (booksArr === null || srcArr === null) {
      return '备份文件格式不正确';
    }
    const bfBooks = booksArr as Book[];
    const bfSources = srcArr as BookSource[];
    let newBooks = 0;
    for (let i = 0; i < bfBooks.length; i++) {
      const b = bfBooks[i];
      let found = -1;
      for (let k = 0; k < this.books.length; k++) {
        if (this.books[k].id === b.id) {
          found = k;
          break;
        }
      }
      if (found >= 0) {
        if (b.updatedAt > this.books[found].updatedAt) {
          this.books[found] = b;
        }
      } else {
        this.books.push(b);
        newBooks += 1;
      }
    }
    let newSources = 0;
    for (let i = 0; i < bfSources.length; i++) {
      const s = bfSources[i];
      let found = -1;
      for (let k = 0; k < this.sources.length; k++) {
        if (this.sources[k].url === s.url) {
          found = k;
          break;
        }
      }
      if (found >= 0) {
        if (this.sources[found].health === 'unknown') {
          this.sources[found] = s;
        }
      } else {
        this.sources.push(s);
        newSources += 1;
      }
    }
    this.saveBooks();
    this.saveSources();
    return '已恢复：新增 ' + newBooks + ' 本书、' + newSources + ' 个书源（设置未覆盖）';
  }

  /** 把备份 JSON 写入应用文件目录，返回文件完整路径（鸿蒙 P0 不做系统分享，路径可在文件管理中查看/复制） */
  exportBackupFile(): string {
    const d = new Date();
    const p2 = (n: number): string => {
      return n < 10 ? '0' + n : '' + n;
    };
    const name = 'onebook-backup-' + d.getFullYear() + p2(d.getMonth() + 1) + p2(d.getDate()) + '-' + p2(d.getHours()) + p2(d.getMinutes()) + '.json';
    this.writeText(name, this.makeBackupJSON());
    return this.dir + '/' + name;
  }

  // MARK: - 检查更新

  async checkUpdate(): Promise<UpdateInfo | null> {
    try {
      const res = await Http.send('https://onebookreader.click/update.json', 'GET', null, null, 10);
      const text = HttpUtil.decode(new Uint8Array(res.data), res.contentType, '');
      const d = jDict(parseJson(text));
      if (d === null) {
        return null;
      }
      const latest = anyStr(jGet(d, 'latest'));
      if (latest.length === 0) {
        return null;
      }
      const info: UpdateInfo = { latest: latest };
      const ra = jGet(d, 'releasedAt');
      if (typeof ra === 'string') {
        info.releasedAt = ra as string;
      }
      const pg = jGet(d, 'page');
      if (typeof pg === 'string') {
        info.page = pg as string;
      }
      const notesArr = jArr(jGet(d, 'notes'));
      if (notesArr !== null) {
        const notes: string[] = [];
        for (let i = 0; i < notesArr.length; i++) {
          notes.push(String(notesArr[i]));
        }
        info.notes = notes;
      }
      return info;
    } catch (e) {
      return null;
    }
  }
}
