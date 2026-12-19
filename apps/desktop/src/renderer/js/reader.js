/* 阅读器：上下滚动 / 左右滑动 / 覆盖 / 无动画，四套主题，排版设置，目录，书签，划线想法，书内搜索，自动阅读，朗读，下载全书，切换书源 */
(function () {
  const App = window.App;
  const esc = App.esc;

  const THEMES = {
    WHITE: { key: 'WHITE', label: '白', bg: '#FFFFFF', text: '#191919', text2: '#8A857C', chrome: '#F7F5F1', chromeText: '#191919', icon: '#5C5A55', dark: false, swatch: '#FFFFFF' },
    GREEN: { key: 'GREEN', label: '绿', bg: '#E8F0E4', text: '#26301F', text2: '#7B8B72', chrome: '#DFEBDA', chromeText: '#26301F', icon: '#4E5B46', dark: false, swatch: '#E8F0E4' },
    YELLOW: { key: 'YELLOW', label: '黄', bg: '#F4EDD0', text: '#2B2620', text2: '#8A8170', chrome: '#F7F3E4', chromeText: '#2B2620', icon: '#6B6250', dark: false, swatch: '#F4EDD0' },
    BLACK: { key: 'BLACK', label: '黑', bg: '#1A1A1A', text: '#D8D4CC', text2: '#8C8880', chrome: '#242424', chromeText: '#D8D4CC', icon: '#B9B4AB', dark: true, swatch: '#1A1A1A' },
  };
  const MODES = [['scroll', '上下滚动'], ['slide', '左右滑动'], ['cover', '覆盖'], ['none', '无动画']];
  const FONTS = [['system', '系统'], ['serif', '思源宋体'], ['hei', '思源黑体']];
  const clamp = (v, a, b) => Math.max(a, Math.min(b, v));
  const RATE_MIN = 0.25; const RATE_MAX = 3;

  const R = {
    open: false, bookId: '', book: null, toc: [], chapterIdx: 0, chapter: null, annotations: [], bindings: [],
    prefs: {}, mode: 'scroll', theme: 'WHITE', lastDayTheme: 'WHITE', bars: true, sheet: null,
    page: 0, paged: { colW: 760, colH: 600, colTop: 64, gap: 56, step: 816, pageCount: 1, paraPages: [] },
    origin: null, loadSeq: 0, progressTimer: null,
    auto: { on: false, timer: null }, tts: { on: false, playing: false, paused: false, paraIdx: -1, utter: null },
    selection: null, search: { query: '', results: null, searching: false, scope: 'chapter', note: '' },
    lightOpen: false, pluginEnabled: {}, voices: [], prefetched: new Set(), wheelAcc: 0, lastWheelAt: 0, closed: false,
    hintTimer: null, toastTimer: null, resizeTimer: null, downloading: false, switchBusy: false,
  };
  let els = {};
  const P = (key, def) => { const v = R.prefs[key]; return v === undefined || v === null ? def : v; };

  // ===================== DOM =====================
  const TEMPLATE = `
  <div class="reader" id="rd-reader">
    <div class="rd-content" id="rd-content">
      <div class="rd-scroll" id="rd-scroll"><article class="rd-article" id="rd-scroll-article"></article></div>
      <div class="rd-paged" id="rd-paged"><div class="rd-columns" id="rd-columns"></div></div>
    </div>
    <div class="rd-dimmer" id="rd-dimmer"></div>
    <header class="rd-top" id="rd-top">
      <button class="icon-btn" data-act="back" title="返回书架 (Esc)">${App.ic('back', 22)}</button>
      <div class="rd-title" id="rd-title"></div>
      <button class="icon-btn" data-act="toc" title="目录">${App.ic('toc', 21)}</button>
      <button class="icon-btn" data-act="search-book" title="书内搜索">${App.ic('search', 21)}</button>
      <button class="icon-btn" id="rd-btn-download" data-act="download" title="下载全书" style="display:none">${App.ic('download', 21)}</button>
    </header>
    <div class="rd-status" id="rd-status"><div id="rd-status-spin"></div><div class="rd-status-text" id="rd-status-text"></div><div class="rd-status-actions" id="rd-status-actions"></div></div>
    <div class="rd-toast" id="rd-toast"></div>
    <div class="rd-hint" id="rd-hint"></div>
    <div class="rd-auto-ind" id="rd-auto-ind"><span class="dot"></span><span>自动阅读中 · 点击停止</span></div>
    <button class="rd-original" id="rd-original" data-act="original" title="返回原进度">原<br>进度</button>
    <button class="rd-fab" id="rd-fab" data-act="speak" title="听这一章">${App.ic('volume', 22)}</button>
    <div class="rd-bottom" id="rd-bottom">
      <div class="rd-tts-panel" id="rd-tts-panel">
        <div class="rd-tts-head">${App.ic('volume', 14)}<span id="rd-tts-label">朗读中 · A 档</span><button class="stop" data-act="tts-stop">停止</button></div>
        <div class="rd-tts-text" id="rd-tts-text"></div>
        <div class="rd-tts-controls">
          <button class="rd-tts-btn" data-act="tts-prev">上段</button>
          <button class="rd-tts-btn main" data-act="tts-toggle" id="rd-tts-toggle">暂停</button>
          <button class="rd-tts-btn" data-act="tts-next">下段</button>
          <label class="rd-tts-auto"><input type="checkbox" id="rd-tts-auto"> 自动翻页</label>
          <div class="rd-tts-rate"><span>语速</span><input type="range" class="rd-range" id="rd-tts-rate" min="0.25" max="3" step="0.25"><b id="rd-tts-rate-val">1×</b></div>
        </div>
      </div>
      <div class="rd-bottom-bar">
        <button class="rd-tool" data-act="toc">${App.ic('toc', 21)}<span class="rd-tool-label">目录</span></button>
        <button class="rd-tool" data-act="bookmarks">${App.ic('bookmark_o', 21)}<span class="rd-tool-label">书签</span></button>
        <button class="rd-tool" data-act="auto-read" id="rd-tool-auto">${App.ic('play', 21)}<span class="rd-tool-label">自动阅读</span></button>
        <button class="rd-tool" data-act="light" id="rd-tool-light">${App.ic('sun_line', 21)}<span class="rd-tool-label">亮度</span></button>
        <button class="rd-tool" data-act="more">${App.ic('more', 21)}<span class="rd-tool-label">更多</span></button>
      </div>
    </div>
    <div class="rd-light-pop" id="rd-light-pop"></div>
    <div class="rd-sheet-mask" id="rd-sheet-mask"></div>
    <aside class="rd-sheet left" id="rd-toc-panel"></aside>
    <aside class="rd-sheet" id="rd-sheet"></aside>
    <div class="rd-selection" id="rd-selection"></div>
  </div>`;

  function buildDom() {
    const rootEl = document.getElementById('reader-root');
    rootEl.innerHTML = TEMPLATE;
    rootEl.classList.add('open');
    els = {
      root: rootEl,
      reader: App.$('#rd-reader', rootEl),
      content: App.$('#rd-content', rootEl),
      scroll: App.$('#rd-scroll', rootEl),
      scrollArticle: App.$('#rd-scroll-article', rootEl),
      paged: App.$('#rd-paged', rootEl),
      columns: App.$('#rd-columns', rootEl),
      dimmer: App.$('#rd-dimmer', rootEl),
      title: App.$('#rd-title', rootEl),
      status: App.$('#rd-status', rootEl), statusSpin: App.$('#rd-status-spin', rootEl),
      statusText: App.$('#rd-status-text', rootEl), statusActions: App.$('#rd-status-actions', rootEl),
      toast: App.$('#rd-toast', rootEl), hint: App.$('#rd-hint', rootEl), autoInd: App.$('#rd-auto-ind', rootEl),
      original: App.$('#rd-original', rootEl), fab: App.$('#rd-fab', rootEl), bottom: App.$('#rd-bottom', rootEl),
      ttsLabel: App.$('#rd-tts-label', rootEl), ttsText: App.$('#rd-tts-text', rootEl), ttsToggle: App.$('#rd-tts-toggle', rootEl),
      ttsAuto: App.$('#rd-tts-auto', rootEl), ttsRate: App.$('#rd-tts-rate', rootEl), ttsRateVal: App.$('#rd-tts-rate-val', rootEl),
      light: App.$('#rd-light-pop', rootEl), mask: App.$('#rd-sheet-mask', rootEl), tocPanel: App.$('#rd-toc-panel', rootEl), sheet: App.$('#rd-sheet', rootEl),
      selection: App.$('#rd-selection', rootEl), btnDownload: App.$('#rd-btn-download', rootEl),
      toolAuto: App.$('#rd-tool-auto', rootEl), toolLight: App.$('#rd-tool-light', rootEl),
    };
  }

  // ===================== 打开 / 关闭 =====================
  async function open(bookId, opts = {}) {
    if (R.open) close(true);
    await App.refreshPrefs();
    let data;
    try { data = await App.api('reader.open', bookId); }
    catch (e) { App.toast((e && e.message) || '打开失败', 'error'); return; }
    if (!data) { App.toast('书籍不存在', 'error'); return; }
    Object.assign(R, {
      open: true, bookId, book: data.book, toc: data.toc, bindings: data.bindings || [], annotations: data.annotations || [],
      prefs: Object.assign({}, App.state.prefs), origin: null, sheet: null, lightOpen: false, auto: { on: false, timer: null },
      tts: { on: false, playing: false, paused: false, paraIdx: -1, utter: null }, selection: null, closed: false,
      prefetched: new Set(), wheelAcc: 0, loadSeq: 0, chapter: null, downloading: false,
      search: { query: '', results: null, searching: false, scope: 'chapter', note: '' },
    });
    R.theme = THEMES[P('theme', 'WHITE')] ? P('theme', 'WHITE') : 'WHITE';
    R.lastDayTheme = R.theme !== 'BLACK' ? R.theme : 'WHITE';
    R.mode = ['scroll', 'slide', 'cover', 'none'].includes(P('pageMode', 'scroll')) ? P('pageMode', 'scroll') : 'scroll';
    try { R.pluginEnabled = Object.fromEntries((await App.api('plugins.list')).map(p => [p.id, p.enabled])); } catch (_) { R.pluginEnabled = {}; }
    if (R.pluginEnabled['tts'] === undefined) R.pluginEnabled['tts'] = true;
    if (R.pluginEnabled['download'] === undefined) R.pluginEnabled['download'] = true;
    document.body.classList.add('reading');
    document.getElementById('reader-root').classList.add('open');
    buildDom();
    bindReaderEvents();
    R.bars = true; els.reader.classList.remove('bars-hidden');
    els.title.textContent = R.book.title;
    els.btnDownload.style.display = R.book.type === 'source' ? '' : 'none';
    els.ttsAuto.checked = !!P('ttsAutoPage', true);
    els.ttsRate.value = P('ttsRate', 1); els.ttsRateVal.textContent = App.fmtRate(P('ttsRate', 1));
    applyPrefsToDom();
    updateAutoUi();
    updateFabIcon();
    showHint();

    let targetIdx = data.chapterIdx || 0;
    let charOffset = (data.progress && data.progress.charOffset) || 0;
    const jump = !!opts.chapterUid;
    if (opts.chapterUid) {
      const i = R.toc.findIndex(c => c.uid === opts.chapterUid);
      if (i >= 0) targetIdx = i;
      charOffset = opts.charOffset || 0;
    }
    if (jump) {
      R.origin = {
        chapterUid: data.progress.chapterUid || (R.toc[data.chapterIdx] && R.toc[data.chapterIdx].uid),
        idx: data.chapterIdx || 0, charOffset: (data.progress && data.progress.charOffset) || 0,
      };
      if (R.origin.chapterUid === (R.toc[targetIdx] && R.toc[targetIdx].uid) && Math.abs(charOffset - R.origin.charOffset) < 4) R.origin = null;
    }
    refreshOriginButton();
    await loadChapter(targetIdx, { charOffset, initial: true });
  }

  function close(silent) {
    if (!R.open) return;
    R.closed = true;
    stopTts(true);
    toggleAutoRead(false, true);
    clearTimeout(R.auto.timer); clearTimeout(R.progressTimer); clearTimeout(R.hintTimer); clearTimeout(R.toastTimer); clearTimeout(R.resizeTimer);
    if (R.chapter) saveProgressNow();
    try { window.speechSynthesis && window.speechSynthesis.cancel(); } catch (_) { /* ignore */ }
    document.body.classList.remove('reading');
    const rootEl = document.getElementById('reader-root');
    rootEl.classList.remove('open'); rootEl.innerHTML = '';
    R.open = false; R.chapter = null; R.sheet = null;
    els = {};
    if (!silent) App.refresh();
  }

  // ===================== 偏好 → DOM =====================
  function applyPrefsToDom() {
    if (!els.reader) return;
    const t = THEMES[R.theme] || THEMES.WHITE;
    const r = els.reader;
    r.style.setProperty('--rd-bg', t.bg); r.style.setProperty('--rd-text', t.text); r.style.setProperty('--rd-text2', t.text2);
    r.style.setProperty('--rd-chrome', t.chrome); r.style.setProperty('--rd-chrome-text', t.chromeText); r.style.setProperty('--rd-icon', t.icon);
    r.style.setProperty('--rd-font', P('fontSizeSp', 22) + 'px');
    r.style.setProperty('--rd-line', String(P('lineSpacing', 1.8)));
    r.style.setProperty('--rd-para', P('paraSpacing', 0.6) + 'em');
    r.style.setProperty('--rd-margin', P('marginDp', 24) + 'px');
    document.body.classList.toggle('rd-dark', !!t.dark);
    const fam = P('fontFamily', 'system');
    r.classList.toggle('font-serif', fam === 'serif'); r.classList.toggle('font-hei', fam === 'hei');
    const paged = R.mode !== 'scroll';
    r.classList.toggle('mode-paged', paged); r.classList.toggle('mode-scroll', !paged);
    r.classList.toggle('mode-slide', R.mode === 'slide'); r.classList.toggle('mode-cover', R.mode === 'cover'); r.classList.toggle('mode-none', R.mode === 'none');
    const brightness = clamp(Number(P('brightness', 100)) || 100, 20, 100);
    els.dimmer.style.opacity = String(Math.max(0, (100 - brightness) / 100) * 0.62);
    const lightLabel = els.toolLight.querySelector('.rd-tool-label');
    if (lightLabel) lightLabel.textContent = t.key === 'BLACK' ? '日间模式' : '亮度';
    const lightIc = els.toolLight.querySelector('.ic');
    if (lightIc) lightIc.outerHTML = t.dark ? App.ic('moon', 21) : App.ic('sun_line', 21);
  }

  function layoutPaged() {
    const vw = window.innerWidth, vh = window.innerHeight;
    const margin = P('marginDp', 24);
    const gap = 56;
    const colW = Math.round(Math.max(300, Math.min(760, vw - 2 * Math.max(48, margin * 1.4))));
    const colTop = 66, colBottom = 66;
    const colH = Math.max(180, vh - colTop - colBottom);
    const left = Math.round((vw - colW) / 2);
    const r = els.reader;
    r.style.setProperty('--rd-col-w', colW + 'px'); r.style.setProperty('--rd-col-h', colH + 'px');
    r.style.setProperty('--rd-col-top', colTop + 'px'); r.style.setProperty('--rd-col-left', left + 'px'); r.style.setProperty('--rd-gap', gap + 'px');
    R.paged = { colW, colH, colTop, left, gap, step: colW + gap, pageCount: 1, paraPages: [] };
    if (R.mode === 'scroll' || !R.chapter) return;
    const c = els.columns;
    void c.offsetWidth;
    const sw = c.scrollWidth;
    R.paged.pageCount = Math.max(1, Math.round((sw + gap) / (colW + gap)));
    const cRect = c.getBoundingClientRect();
    const pEls = Array.from(c.querySelectorAll('.rd-p'));
    R.paged.paraPages = pEls.map(el => {
      const rect = el.getBoundingClientRect();
      const x = rect.left - cRect.left;
      return clamp(Math.floor((x + 10) / (colW + gap)), 0, R.paged.pageCount - 1);
    });
  }

  // ===================== 章节渲染 =====================
  function buildParagraphs(text) {
    let raw = String(text == null ? '' : text).replace(/\r\n?/g, '\n').split('\n').map(s => s.replace(/^[\s\u3000]+|[\s\u3000]+$/g, '')).filter(Boolean);
    if (!raw.length) raw = ['（本章正文为空）'];
    const starts = []; let off = 0;
    for (const p of raw) { starts.push(off); off += p.length + 1; }
    return { list: raw, starts, total: off };
  }

  function paraIndexAt(off) {
    const starts = R.chapter.paras.starts;
    let lo = 0, hi = starts.length - 1, ans = 0;
    while (lo <= hi) { const mid = (lo + hi) >> 1; if (starts[mid] <= off) { ans = mid; lo = mid + 1; } else hi = mid - 1; }
    return ans;
  }

  function paraHtml(i) {
    const text = R.chapter.paras.list[i];
    if (!P('showAnnotations', true)) return esc(text);
    const start = R.chapter.paras.starts[i]; const end = start + text.length;
    const anns = R.annotations.filter(a => a.chapterUid === R.chapter.uid && a.type !== 'bookmark' && a.endOff > a.startOff && a.endOff > start && a.startOff < end);
    if (!anns.length) return esc(text);
    const marks = new Array(text.length).fill(null);
    for (const a of anns) {
      const s = Math.max(a.startOff, start) - start; const e = Math.min(a.endOff, end) - start;
      for (let k = s; k < e; k++) {
        const cur = marks[k];
        if (!cur) marks[k] = (a.type === 'note' || a.type === 'underline') ? 'note' : 'highlight';
        else if (a.type === 'note') marks[k] = 'note';
      }
    }
    let html = ''; let cur = null; let buf = '';
    const flush = () => { if (!buf) return; html += cur ? `<mark class="rd-hl ${cur === 'note' ? 'note' : ''}">${esc(buf)}</mark>` : esc(buf); buf = ''; };
    for (let k = 0; k < text.length; k++) {
      const t = marks[k];
      if (t !== cur) { flush(); cur = t; }
      buf += text[k];
    }
    flush();
    return html;
  }

  function paint() {
    applyPrefsToDom();
    if (!R.chapter) { els.scrollArticle.innerHTML = ''; els.columns.innerHTML = ''; return; }
    const titleHtml = `<h1 class="rd-ch-title">${esc(R.chapter.title)}</h1>`;
    const paras = R.chapter.paras.list.map((_, i) => `<p class="rd-p" data-i="${i}">${paraHtml(i)}</p>`).join('');
    const end = `<div class="rd-ch-end"><button data-ch-anchor="prev">上一章</button><span>本章完 · 继续下滑进入下一章</span><button data-ch-anchor="next">下一章</button></div>`;
    els.scrollArticle.innerHTML = titleHtml + paras + end;
    els.columns.innerHTML = titleHtml + paras;
    layoutPaged();
    if (R.mode !== 'scroll') goToPage(clamp(R.page, 0, R.paged.pageCount - 1), false);
    highlightTtsPara();
    highlightAutoPara();
  }

  function repaintKeepOffset() {
    if (!R.chapter) { paint(); return; }
    const off = currentOffset();
    paint();
    restoreToOffset(off);
  }

  // ===================== 进度：偏移 ↔ 位置 =====================
  function scrollOffset() {
    const sc = els.scroll; const lineY = sc.scrollTop + 96;
    const pEls = els.scrollArticle.querySelectorAll('.rd-p');
    if (!pEls.length) return 0;
    const scRect = sc.getBoundingClientRect();
    let idx = -1; let top = 0; let h = 0;
    for (let i = 0; i < pEls.length; i++) {
      const rect = pEls[i].getBoundingClientRect();
      const t = rect.top - scRect.top + sc.scrollTop;
      if (t <= lineY) { idx = i; top = t; h = rect.height; } else break;
    }
    if (idx < 0) return 0;
    const len = R.chapter.paras.list[idx].length;
    const ratio = h > 0 ? clamp((lineY - top) / h, 0, 1) : 0;
    return R.chapter.paras.starts[idx] + Math.floor(ratio * len);
  }

  function scrollToOffset(off) {
    const sc = els.scroll;
    const i = paraIndexAt(off);
    const el = els.scrollArticle.querySelector(`.rd-p[data-i="${i}"]`);
    if (!el) { sc.scrollTop = 0; return; }
    const scRect = sc.getBoundingClientRect();
    const elTop = el.getBoundingClientRect().top - scRect.top + sc.scrollTop;
    const len = R.chapter.paras.list[i].length || 1;
    const ratio = clamp((off - R.chapter.paras.starts[i]) / len, 0, 1);
    const y = elTop + ratio * el.offsetHeight;
    sc.scrollTop = Math.max(0, y - 92);
  }

  function offsetForPage(page) {
    const pages = R.paged.paraPages;
    if (!pages.length) return 0;
    let idx = -1;
    for (let i = 0; i < pages.length; i++) { if (pages[i] <= page) idx = i; else break; }
    if (idx < 0) return 0;
    const startPage = pages[idx];
    const nextStart = (idx + 1 < pages.length) ? pages[idx + 1] : R.paged.pageCount;
    let frac = 0;
    if (page > startPage) {
      const span = Math.max(1, nextStart - startPage);
      frac = clamp((page - startPage) / span, 0, 1);
    }
    const len = R.chapter.paras.list[idx].length;
    return R.chapter.paras.starts[idx] + Math.floor(frac * len);
  }

  function pageOfOffset(off) {
    if (R.mode === 'scroll' || !R.chapter) return 0;
    const i = paraIndexAt(off);
    const el = els.columns.querySelector(`.rd-p[data-i="${i}"]`);
    if (!el) return 0;
    const local = clamp(off - R.chapter.paras.starts[i], 0, R.chapter.paras.list[i].length);
    let x = null;
    try {
      const walker = document.createTreeWalker(el, NodeFilter.SHOW_TEXT);
      let remain = local; let node = null; let nodeOff = 0;
      while ((node = walker.nextNode())) {
        const len = node.textContent.length;
        if (remain <= len) { nodeOff = remain; break; }
        remain -= len; node = null;
      }
      if (node) {
        const range = document.createRange();
        range.setStart(node, nodeOff); range.collapse(true);
        const rect = range.getBoundingClientRect();
        if (rect && (rect.width > 0 || rect.height > 0)) x = rect.left;
      }
    } catch (_) { x = null; }
    if (x == null) {
      const rects = el.getClientRects();
      x = rects.length ? rects[0].left : el.getBoundingClientRect().left;
    }
    const cRect = els.columns.getBoundingClientRect();
    const page = Math.floor((x - cRect.left + 14) / R.paged.step);
    return clamp(page, 0, R.paged.pageCount - 1);
  }

  function restoreToOffset(off) {
    if (!R.chapter) return;
    off = clamp(off, 0, R.chapter.paras.total);
    if (R.mode === 'scroll') scrollToOffset(off);
    else goToPage(pageOfOffset(off), false);
  }

  function goToPage(p, animate) {
    if (!R.paged) return;
    const max = Math.max(0, R.paged.pageCount - 1);
    const target = clamp(p, 0, max);
    const prev = R.page;
    R.page = target;
    const c = els.columns;
    if (!animate || R.mode === 'none') {
      const old = c.style.transition; c.style.transition = 'none';
      c.style.transform = `translateX(${-target * R.paged.step}px)`;
      void c.offsetWidth;
      c.style.transition = old;
    } else {
      c.style.transform = `translateX(${-target * R.paged.step}px)`;
    }
    if (R.mode === 'cover' && animate && target > prev) {
      els.paged.classList.add('turning-next');
      setTimeout(() => { if (els.paged) els.paged.classList.remove('turning-next'); }, 320);
    }
    saveProgressSoon();
  }

  function currentOffset() {
    if (!R.chapter) return 0;
    if (R.mode === 'scroll') return scrollOffset();
    return offsetForPage(R.page);
  }

  function currentProgress() {
    const off = currentOffset();
    const total = Math.max(1, R.chapter ? R.chapter.paras.total : 1);
    const frac = clamp(off / total, 0, 1);
    const percent = clamp((R.chapterIdx + frac) / Math.max(1, R.toc.length), 0, 1);
    return { chapterUid: R.chapter ? R.chapter.uid : 'ch_0', charOffset: off, percent };
  }

  function saveProgressSoon() {
    if (!R.open || !R.chapter) return;
    clearTimeout(R.progressTimer);
    R.progressTimer = setTimeout(saveProgressNow, 450);
  }
  async function saveProgressNow() {
    if (!R.bookId || !R.chapter) return;
    try {
      const p = currentProgress();
      R.progress = p;
      await App.api('reader.progress', R.bookId, p);
    } catch (_) { /* ignore */ }
  }

  // ===================== 加载章节 =====================
  async function loadChapter(idx, opts = {}) {
    if (!R.toc.length) { showStatus('empty', '这本书还没有目录'); return; }
    idx = clamp(idx, 0, R.toc.length - 1);
    const seq = ++R.loadSeq;
    const ch = R.toc[idx];
    hideSelection();
    if (R.tts.on && R.tts.playing && !opts.ttsContinue) stopSpeakingOnly();
    const immediate = !!opts.initial || !R.chapter;
    const timer = setTimeout(() => { if (seq === R.loadSeq) showStatus('loading', `正在加载「${ch.title}」…`); }, immediate ? 0 : 160);
    try {
      const res = await App.api('reader.chapter', R.bookId, ch.uid);
      if (seq !== R.loadSeq || R.closed) return;
      clearTimeout(timer);
      R.chapterIdx = idx;
      R.chapter = { uid: ch.uid, title: res.title || ch.title, text: res.text, paras: buildParagraphs(res.text) };
      R.page = 0; R.progress = null;
      hideStatus();
      els.title.textContent = R.book.title + (R.toc.length > 1 ? ` · ${idx + 1}/${R.toc.length}` : '');
      paint();
      if (opts.bottom) {
        if (R.mode === 'scroll') requestAnimationFrame(() => { if (els.scroll) els.scroll.scrollTop = els.scroll.scrollHeight; });
        else goToPage(R.paged.pageCount - 1, false);
      } else if (opts.fraction != null) restoreToOffset(Math.floor(opts.fraction * R.chapter.paras.total));
      else restoreToOffset(opts.charOffset || 0);
      onChapterShown(opts, res);
      saveProgressSoon();
    } catch (e) {
      if (seq !== R.loadSeq || R.closed) return;
      clearTimeout(timer);
      R.chapterIdx = idx; R.chapter = null;
      els.scrollArticle.innerHTML = ''; els.columns.innerHTML = '';
      showStatus('error', (e && e.message) || '章节加载失败', idx);
    }
  }

  let chapterSwitchTimer = null;
  function onChapterShown(opts, res) {
    if (!opts.initial || R.toc.length > 1) {
      clearTimeout(chapterSwitchTimer);
      showRdToast(`${R.chapterIdx + 1}/${R.toc.length} · ${R.chapter.title}`, 1500);
    }
    updateTtsPanel();
    if (R.tts.on) {
      R.tts.paraIdx = 0; R.tts.paused = false;
      highlightTtsPara(); updateTtsPanel();
      if (R.tts.playing || opts.ttsContinue) { R.tts.playing = true; speakPara(0); }
    }
    if (R.auto.on) { clearTimeout(R.auto.timer); R.auto.timer = setTimeout(autoTick, 1500); }
    if (R.sheet === 'toc') renderTocSheet();
    if (R.sheet === 'settings') { const pg = App.$('#rd-set-progress', els.sheet); if (pg) pg.textContent = progressSummary(); }
    if (R.sheet === 'bookmarks') renderBookmarksSheet();
    const next = R.toc[R.chapterIdx + 1];
    if (next && R.book.type === 'source' && !res.cached && !R.prefetched.has(next.uid)) {
      R.prefetched.add(next.uid);
      setTimeout(() => { if (R.open && !R.closed) App.api('reader.chapter', R.bookId, next.uid).catch(() => {}); }, 2400);
    }
  }

  function progressSummary() {
    const p = currentProgress();
    return `全书 ${Math.round(p.percent * 100)}% · 第 ${R.chapterIdx + 1}/${R.toc.length} 章`;
  }

  function prevChapter() {
    if (R.chapterIdx <= 0) { showRdToast('已是第一章'); return; }
    loadChapter(R.chapterIdx - 1, { bottom: true });
  }
  function nextChapter() {
    if (R.chapterIdx >= R.toc.length - 1) { showRdToast('已是最后一章'); return; }
    loadChapter(R.chapterIdx + 1, { charOffset: 0 });
  }

  // ===================== 状态 / 提示 =====================
  function showStatus(kind, text) {
    if (!els.status) return;
    els.status.classList.add('show');
    els.statusSpin.innerHTML = kind === 'loading' ? '<div class="spinner"></div>' : '';
    els.statusText.textContent = text || '';
    if (kind === 'error') {
      els.statusActions.innerHTML = `<button class="btn primary sm" data-act="retry-chapter">重试</button>${R.book && R.book.type === 'source' ? '<button class="btn sm" data-act="status-download">下载全书</button><button class="btn sm" data-act="status-switch">切换书源</button>' : ''}<button class="btn sm" data-act="status-back">返回书架</button>`;
    } else els.statusActions.innerHTML = '';
  }
  function hideStatus() { if (els.status) els.status.classList.remove('show'); }

  function showRdToast(text, ms = 1600) {
    if (!els.toast) return;
    els.toast.textContent = text;
    els.toast.classList.add('show');
    clearTimeout(R.toastTimer);
    R.toastTimer = setTimeout(() => { if (els.toast) els.toast.classList.remove('show'); }, ms);
  }

  function showHint() {
    if (!els.hint) return;
    els.hint.textContent = R.mode === 'scroll' ? '上下滚动阅读 · 点击中央唤出菜单 · 选中文字划线 / 写想法' : '点击左右两侧翻页 · 点击中央唤出菜单 · 选中文字划线 / 写想法';
    els.hint.classList.add('show');
    clearTimeout(R.hintTimer);
    R.hintTimer = setTimeout(() => { if (els.hint) els.hint.classList.remove('show'); }, 4500);
  }

  // ===================== 顶栏 / 底栏 / 面板 =====================
  function setBars(v) {
    R.bars = v;
    if (!els.reader) return;
    els.reader.classList.toggle('bars-hidden', !v);
    if (!v) closeLight();
  }
  function toggleBars() {
    if (R.sheet) { closeSheet(); return; }
    if (R.lightOpen) { closeLight(); return; }
    setBars(!R.bars);
  }

  function openSheet(name) {
    closeLight(); hideSelection();
    if (R.sheet === name) { closeSheet(); return; }
    R.sheet = name;
    els.mask.classList.add('show');
    els.sheet.classList.remove('open'); els.tocPanel.classList.remove('open');
    if (name === 'toc') { renderTocSheet(); els.tocPanel.classList.add('open'); }
    else { renderSheet(); els.sheet.classList.add('open'); }
  }
  function closeSheet() {
    if (!R.sheet) return;
    R.sheet = null;
    els.mask.classList.remove('show');
    els.sheet.classList.remove('open'); els.tocPanel.classList.remove('open');
    if (R.search.searching) R.search.searching = false;
  }
  function renderSheet() {
    if (R.sheet === 'settings') renderSettingsSheet();
    else if (R.sheet === 'bookmarks') renderBookmarksSheet();
    else if (R.sheet === 'auto') renderAutoSheet();
    else if (R.sheet === 'search') renderSearchSheet();
    else if (R.sheet === 'switch') renderSwitchSheet();
  }

  function sheetHead(title, opts = {}) {
    return `<div class="rd-sheet-head">
      <button class="icon-btn" data-act="${opts.back ? 'sheet-back' : 'sheet-close'}">${App.ic(opts.back ? 'back' : 'close', 21)}</button>
      <div class="rd-sheet-title">${esc(title)}</div>
      ${opts.right || '<span style="width:36px"></span>'}
    </div>`;
  }

  // ---------- 目录 ----------
  function renderTocSheet() {
    const cur = R.chapterIdx;
    els.tocPanel.innerHTML = `${sheetHead('目录', { right: R.book && R.book.type === 'source' ? '<button class="txt-btn" data-act="toc-refresh">刷新</button>' : '' })}
      <div class="rd-sh-sub">共 ${R.toc.length} 章 · 当前第 ${cur + 1} 章</div>
      <div class="rd-sheet-body" id="rd-toc-body">
        ${R.toc.map((c, i) => `<div class="rd-toc-item ${i === cur ? 'on' : ''}" data-toc="${i}"><span class="rd-toc-idx">${i + 1}</span><span class="rd-toc-name">${esc(c.title)}</span></div>`).join('')}
      </div>`;
    requestAnimationFrame(() => {
      const on = els.tocPanel && els.tocPanel.querySelector('.rd-toc-item.on');
      if (on && on.scrollIntoView) on.scrollIntoView({ block: 'center' });
    });
  }

  // ---------- 设置 ----------
  function renderSettingsSheet() {
    const isSource = R.book && R.book.type === 'source';
    const fontSize = Number(P('fontSizeSp', 22)), line = Number(P('lineSpacing', 1.8)), para = Number(P('paraSpacing', 0.6)), margin = Number(P('marginDp', 24));
    const p = currentProgress();
    const pct = Math.round(p.percent * 100);
    const autoRate = Number(P('autoReadRate', 1.0));
    const t = THEMES[R.theme] || THEMES.WHITE;
    const activeSourceName = (R.bindings.find(b => b.sourceId === (R.book && R.book.origin)) || {}).sourceName || (R.book && R.book.sourceName) || '';
    els.sheet.innerHTML = `${sheetHead('阅读设置', { right: '<button class="txt-btn" data-act="sheet-close">完成</button>' })}
      <div class="rd-sheet-body">
        <div class="rd-group">
          <div class="rd-group-title">进度 <span class="grow"></span><span class="val" id="rd-set-progress">全书 ${pct}% · 第 ${R.chapterIdx + 1}/${R.toc.length} 章</span></div>
          <div class="rd-srow">
            <button class="txt-btn" data-act="prev-ch" style="color:var(--label);font-size:12px;padding:6px 8px">上一章</button>
            <input type="range" class="rd-range" data-r="progress" min="0" max="1000" step="1" value="${Math.round(p.percent * 1000)}">
            <button class="txt-btn" data-act="next-ch" style="color:var(--label);font-size:12px;padding:6px 8px">下一章</button>
          </div>
        </div>
        ${isSource ? `<div class="rd-group">
          <div class="rd-row-link" data-act="open-switch"><div class="row-main"><div class="row-title">切换书源</div><div class="row-sub">当前书源：${esc(activeSourceName || '书源')} · 切换后自动同步阅读进度</div></div><span class="row-arrow">${App.ic('chevron', 20)}</span></div>
          <div class="rd-row-link" data-act="download"><div class="row-main"><div class="row-title">下载全书</div><div class="row-sub">保存为 TXT 到本地文件夹 · 离线可读</div></div><span class="row-arrow">${App.ic('chevron', 20)}</span></div>
        </div>` : ''}
        <div class="rd-group">
          <div class="rd-group-title">字体大小 <span class="grow"></span><span class="val" id="rd-font-val">${fontSize}px</span></div>
          <div class="rd-srow">
            <button class="icon-btn" data-act="font-minus" title="减小字号">A－</button>
            <input type="range" class="rd-range" data-r="fontSizeSp" data-live="1" min="14" max="30" step="1" value="${fontSize}">
            <button class="icon-btn" data-act="font-plus" title="增大字号">A＋</button>
          </div>
        </div>
        <div class="rd-group">
          <div class="rd-group-title">字体</div>
          <div class="rd-chips">${FONTS.map(([k, l]) => `<button class="chip ${P('fontFamily', 'system') === k ? 'on' : ''}" data-font="${k}">${l}</button>`).join('')}</div>
        </div>
        <div class="rd-group">
          <div class="rd-group-title">行距 <span class="grow"></span><span class="val" id="rd-line-val">${line.toFixed(1)}</span></div>
          <div class="rd-srow"><input type="range" class="rd-range" data-r="lineSpacing" data-live="1" min="1.2" max="2.4" step="0.1" value="${line}"></div>
        </div>
        <div class="rd-group">
          <div class="rd-group-title">段距 <span class="grow"></span><span class="val" id="rd-para-val">${para.toFixed(1)}em</span></div>
          <div class="rd-srow"><input type="range" class="rd-range" data-r="paraSpacing" data-live="1" min="0" max="1.6" step="0.1" value="${para}"></div>
        </div>
        <div class="rd-group">
          <div class="rd-group-title">页边距 <span class="grow"></span><span class="val" id="rd-margin-val">${margin}px</span></div>
          <div class="rd-srow"><input type="range" class="rd-range" data-r="marginDp" data-live="1" min="12" max="48" step="2" value="${margin}"></div>
        </div>
        <div class="rd-group">
          <div class="rd-group-title">背景主题与亮度 <span class="grow"></span><span class="val">${t.label}</span></div>
          <div class="rd-swatches">${Object.values(THEMES).map(th => `<button class="rd-swatch ${R.theme === th.key ? 'on' : ''} ${th.dark ? 'dark' : ''}" data-theme="${th.key}" style="background:${th.swatch}" title="${th.label}">${th.key === 'WHITE' ? '' : th.label}</button>`).join('')}</div>
          <div class="rd-srow" style="margin-top:12px"><span class="rd-srow-label">亮度</span><input type="range" class="rd-range" data-r="brightness" data-live="1" min="20" max="100" step="5" value="${clamp(Number(P('brightness', 100)), 20, 100)}"><span class="val" id="rd-bright-val">${clamp(Number(P('brightness', 100)), 20, 100)}%</span></div>
          <div class="field-hint" style="margin-top:8px">亮度与背景主题也可在底部「亮度」面板快捷调节</div>
        </div>
        <div class="rd-group">
          <div class="rd-group-title">翻页方式 <span class="muted" style="font-weight:400;font-size:11.5px">默认上下滚动</span></div>
          <div class="rd-chips">${MODES.map(([k, l]) => `<button class="chip ${R.mode === k ? 'on' : ''}" data-mode="${k}">${l}</button>`).join('')}</div>
          <label class="rd-switch-row" style="margin-top:12px"><span class="grow">左手模式 · 点击左侧翻到下一页</span><button class="switch ${P('tapLeftForward', false) ? 'on' : ''}" data-sw="tapLeftForward"></button></label>
        </div>
        <div class="rd-group">
          <div class="rd-group-title">自动阅读与阅读辅助</div>
          <label class="rd-switch-row"><span class="grow">自动阅读（逐屏向下滚动）</span><button class="switch ${R.auto.on ? 'on' : ''}" data-sw="autoRead"></button></label>
          <div class="rd-srow" style="margin-top:10px"><span class="rd-srow-label">语速</span><input type="range" class="rd-range" data-r="autoReadRate" min="0.25" max="3" step="0.25" value="${autoRate}"><span class="val" id="rd-ars-val">${App.fmtRate(autoRate)}</span></div>
          <label class="rd-switch-row" style="margin-top:12px"><span class="grow">显示划线与想法标注</span><button class="switch ${P('showAnnotations', true) ? 'on' : ''}" data-sw="showAnnotations"></button></label>
          <div class="rd-row-link" data-act="open-search" style="margin-top:4px"><div class="row-main"><div class="row-title">书内搜索</div><div class="row-sub">在当前章节中查找关键词并跳转，也可搜索全书</div></div><span class="row-arrow">${App.ic('chevron', 20)}</span></div>
        </div>
        <div class="rd-group">
          <div class="rd-group-title">朗读引擎 <span class="muted" style="font-weight:400;font-size:11.5px">情感化朗读</span></div>
          <div class="rd-row-link" data-act="open-tts"><div class="row-main"><div class="row-title">朗读引擎设置</div><div class="row-sub">A 系统离线 / B 自建 / C BYOK 云 · 情绪与语速参数</div></div><span class="row-arrow">${App.ic('chevron', 20)}</span></div>
        </div>
        <div class="rd-foot-note">改设置即时重排 · 进度按字符锚定（改字号回到同一句话）· 朗读首声 ≤300ms</div>
      </div>`;
    fillRangeFills(els.sheet);
  }

  function fillRangeFills(scope) {
    (scope || els.root).querySelectorAll('input[type=range].rd-range').forEach(inp => {
      const min = Number(inp.min || 0), max = Number(inp.max || 100);
      const v = Number(inp.value || 0);
      inp.style.setProperty('--fill', clamp((v - min) / (max - min) * 100, 0, 100) + '%');
    });
  }

  // ---------- 书签 ----------
  function renderBookmarksSheet() {
    const list = R.annotations.filter(a => a.type === 'bookmark').sort((a, b) => (b.createdAt || 0) - (a.createdAt || 0));
    els.sheet.innerHTML = `${sheetHead('书签', { right: '<button class="txt-btn" data-act="bookmark-add">添加当前页</button>' })}
      <div class="rd-sh-sub">共 ${list.length} 个书签</div>
      <div class="rd-sheet-body">
        ${list.length ? list.map(bm => {
          const ch = R.toc.find(c => c.uid === bm.chapterUid);
          return `<div class="rd-bm-item" data-bm="${bm.id}">
            <div class="rd-bm-main"><div class="rd-bm-title">${esc(ch ? ch.title : bm.chapterUid)}</div><div class="rd-bm-text">${esc(bm.content || '（书签）')}</div><div class="rd-bm-time">${App.fmtTime(bm.createdAt)}</div></div>
            <button class="icon-btn sm danger" data-bm-del="${bm.id}" title="删除书签">${App.ic('delete', 16)}</button>
          </div>`;
        }).join('') : `<div class="empty-state" style="padding:44px 10px"><div class="empty-ic">${App.ic('bookmark_o', 28)}</div><div class="empty-title" style="font-size:15px">还没有书签</div><div class="empty-sub">点击右上角「添加当前页」可收藏当前阅读位置</div></div>`}
      </div>`;
  }

  // ---------- 自动阅读面板 ----------
  function renderAutoSheet() {
    const rate = Number(P('autoReadRate', 1.0));
    els.sheet.innerHTML = `${sheetHead('自动阅读', { right: '<span style="width:36px"></span>' })}
      <div class="rd-sheet-body">
        <div class="rd-sh-sub">按屏幕自动向下滚动，解放双手</div>
        <div class="rd-group">
          <div class="rd-srow"><span style="font-size:11.5px;color:var(--label)">0.25×</span><input type="range" class="rd-range" data-r="autoReadRate" min="0.25" max="3" step="0.25" value="${rate}"><span style="font-size:11.5px;color:var(--label)">3×</span></div>
          <div class="center mt8" style="color:var(--brand);font-size:12.5px;font-weight:700" id="rd-auto-rate-val">当前 ${App.fmtRate(rate)}</div>
        </div>
        <button class="btn primary lg" style="width:100%;height:44px" data-act="auto-toggle">${R.auto.on ? '停止自动阅读' : '开启自动阅读'}</button>
        <div class="field-hint center" style="margin-top:12px">1× 约每 6 秒滚动一屏；速度可随时调整。阅读到章末会自动进入下一章。</div>
      </div>`;
    fillRangeFills(els.sheet);
  }

  // ---------- 书内搜索 ----------
  function renderSearchSheet() {
    const s = R.search;
    let body = '';
    if (s.searching) body = `<div class="loading-line"><div class="spinner"></div>${s.scope === 'book' ? '正在搜索全书…' : '正在搜索本章…'}</div>`;
    else if (s.results) {
      body = s.results.length ? `
        <div class="muted" style="font-size:12px;margin:0 2px 10px">${esc(s.note || `找到 ${s.results.length} 处`)}</div>
        ${s.results.map((h, i) => `<div class="rd-search-hit" data-hit="${i}">
          <div class="rd-search-hit-title"><span class="ellipsis">${esc(h.chapterTitle)}</span><span class="muted" style="font-weight:400">${h.offset} 字</span></div>
          <div class="rd-search-hit-text">${highlightKeyword(h.snippet, s.query)}</div>
        </div>`).join('')}`
        : `<div class="empty-state" style="padding:36px 10px"><div class="empty-ic">${App.ic('search', 26)}</div><div class="empty-title" style="font-size:15px">没有找到相关内容</div><div class="empty-sub">${esc(s.note || '换个关键词试试')}</div><div class="empty-actions"><button class="btn sm ghost" data-act="search-all">搜索全书</button></div></div>`;
    } else {
      body = `<div class="empty-state" style="padding:36px 10px"><div class="empty-ic">${App.ic('search', 26)}</div><div class="empty-title" style="font-size:15px">书内搜索</div><div class="empty-sub">先在当前章节中查找关键词；如果没找到，可继续搜索全书（书源书籍只检索已缓存章节）</div></div>`;
    }
    els.sheet.innerHTML = `${sheetHead('书内搜索', { back: true, right: s.scope === 'book' ? '' : '<button class="txt-btn" data-act="search-all">搜索全书</button>' })}
      <div class="rd-sheet-body">
        <div class="rd-search-bar"><input class="input" id="rd-search-input" placeholder="输入要查找的关键词" value="${esc(s.query)}" autocomplete="off" spellcheck="false"><button class="btn primary sm" data-act="search-run">搜索</button></div>
        <div id="rd-search-body">${body}</div>
      </div>`;
    const inp = App.$('#rd-search-input', els.sheet);
    if (inp) { inp.addEventListener('keydown', (e) => { if (e.key === 'Enter') runSearch(s.scope === 'book'); }); setTimeout(() => inp.focus(), 60); }
  }
  function highlightKeyword(text, kw) {
    const t = String(text || ''); const k = String(kw || '').trim();
    if (!k) return esc(t);
    const low = t.toLowerCase(); const kl = k.toLowerCase();
    let out = ''; let i = 0;
    while (i < t.length) {
      const j = low.indexOf(kl, i);
      if (j < 0) { out += esc(t.slice(i)); break; }
      out += esc(t.slice(i, j)) + '<mark>' + esc(t.slice(j, j + k.length)) + '</mark>';
      i = j + k.length;
    }
    return out;
  }

  // ---------- 切换书源 ----------
  function renderSwitchSheet() {
    const list = R.bindings || [];
    els.sheet.innerHTML = `${sheetHead('切换书源', { back: true, right: '' })}
      <div class="rd-sheet-body">
        <div class="rd-sh-sub">切换后自动拉取新书源目录，并按章节标题 / 百分比同步阅读进度</div>
        ${list.length ? list.map(b => {
          const active = b.sourceId === (R.book && R.book.origin);
          return `<div class="rd-row-link" data-switch="${esc(b.sourceId)}" style="background:#fff;border-radius:14px;padding:12px 14px;margin-bottom:9px;${active ? 'box-shadow:0 0 0 2px var(--brand-tint) inset;' : ''}">
            <div class="row-icon ${active ? 'brand' : ''}">${App.ic('sources', 18)}</div>
            <div class="row-main"><div class="row-title">${esc(b.sourceName || b.sourceId)} ${active ? '<span class="badge">当前</span>' : ''}</div><div class="row-sub">${esc(b.bookUrl || '')}</div></div>
            ${b.exists === false ? '<span class="badge danger">书源已删除</span>' : (active ? '' : `<span class="row-arrow">${App.ic('chevron', 20)}</span>`)}
          </div>`;
        }).join('') : '<div class="empty-sub" style="text-align:center;padding:20px">暂无其他书源绑定。可在书城搜索同名书籍，在详情页「切换 / 绑定当前书源」补充绑定。</div>'}
      </div>`;
  }

  // ---------- 亮度面板 ----------
  function renderLightPop() {
    const b = clamp(Number(P('brightness', 100)), 20, 100);
    const t = THEMES[R.theme] || THEMES.WHITE;
    els.light.innerHTML = `
      <div class="rd-light-row">${App.ic('sun_line', 18)}<input type="range" class="rd-range" data-r="brightness" data-live="1" min="20" max="100" step="5" value="${b}"><span class="val" id="rd-light-val">${b}%</span></div>
      <div class="rd-light-label">背景<span>${t.label}${t.dark ? ' · 夜间' : ''}</span></div>
      <div class="rd-swatches">${Object.values(THEMES).map(th => `<button class="rd-swatch ${R.theme === th.key ? 'on' : ''} ${th.dark ? 'dark' : ''}" data-theme="${th.key}" style="background:${th.swatch}">${th.key === 'WHITE' ? '' : th.label}</button>`).join('')}</div>
      <div class="field-hint" style="margin-top:12px">点底部「${t.dark ? '日间模式' : '亮度'}」按钮可一键切换夜间 / 日间</div>`;
    fillRangeFills(els.light);
  }
  function toggleLight() { if (R.lightOpen) closeLight(); else { closeSheet(); R.lightOpen = true; renderLightPop(); els.light.classList.add('open'); } }
  function closeLight() { R.lightOpen = false; if (els.light) els.light.classList.remove('open'); }

  // ===================== 偏好变更 =====================
  function setPref(patch) { Object.assign(R.prefs, patch); App.setPrefs(patch).catch(() => {}); }

  function setTheme(themeKey) {
    if (!THEMES[themeKey]) return;
    R.theme = themeKey;
    if (themeKey !== 'BLACK') R.lastDayTheme = themeKey;
    setPref({ theme: themeKey });
    applyPrefsToDom();
    if (R.lightOpen) renderLightPop();
    if (R.sheet === 'settings') renderSettingsSheet();
  }
  function setMode(modeKey) {
    if (R.mode === modeKey) return;
    const off = currentOffset();
    R.mode = modeKey;
    setPref({ pageMode: modeKey });
    closeLight(); hideSelection();
    applyPrefsToDom();
    layoutPaged();
    restoreToOffset(off);
    if (R.sheet === 'settings') renderSettingsSheet();
  }
  function changeFontSize(delta) {
    const v = clamp(Number(P('fontSizeSp', 22)) + delta, 14, 30);
    const off = R.chapter ? currentOffset() : 0;
    R.prefs.fontSizeSp = v;
    setPref({ fontSizeSp: v });
    applyPrefsToDom(); layoutPaged(); if (R.chapter) restoreToOffset(off);
    if (R.sheet === 'settings') {
      const val = App.$('#rd-font-val', els.sheet); if (val) val.textContent = v + 'px';
      const inp = els.sheet.querySelector('[data-r="fontSizeSp"]'); if (inp) { inp.value = v; fillRangeFills(els.sheet); }
    }
  }

  function onRangeInput(inp) {
    const key = inp.dataset.r; const val = Number(inp.value);
    fillRangeFills(inp.parentElement);
    const setTxt = (sel, txt) => { const el = App.$(sel, els.sheet) || App.$(sel, els.light); if (el) el.textContent = txt; };
    if (key === 'fontSizeSp') setTxt('#rd-font-val', val + 'px');
    if (key === 'lineSpacing') setTxt('#rd-line-val', val.toFixed(1));
    if (key === 'paraSpacing') setTxt('#rd-para-val', val.toFixed(1) + 'em');
    if (key === 'marginDp') setTxt('#rd-margin-val', val + 'px');
    if (key === 'brightness') setTxt('#rd-bright-val', val + '%'), setTxt('#rd-light-val', val + '%');
    if (key === 'autoReadRate') { setTxt('#rd-ars-val', App.fmtRate(val)); setTxt('#rd-auto-rate-val', '当前 ' + App.fmtRate(val)); }
    if (key === 'progress') {
      const p = val / 1000; const g = p * R.toc.length; const ci = Math.min(R.toc.length - 1, Math.floor(g));
      setTxt('#rd-set-progress', `全书 ${Math.round(p * 100)}% · 第 ${ci + 1}/${R.toc.length} 章`);
    }
    if (inp.dataset.live === '1' && ['fontSizeSp', 'lineSpacing', 'paraSpacing', 'marginDp', 'brightness'].includes(key)) {
      const off = R.chapter ? currentOffset() : 0;
      R.prefs[key] = val;
      if (key === 'marginDp') { R.prefs.marginDp = val; }
      applyPrefsToDom(); layoutPaged(); if (R.chapter) restoreToOffset(off);
    }
  }

  function onRangeChange(inp) {
    const key = inp.dataset.r; const val = Number(inp.value);
    if (key === 'progress') { jumpBookPercent(val / 1000); return; }
    if (key === 'ttsRate') {
      setPref({ ttsRate: val }); els.ttsRateVal.textContent = App.fmtRate(val); fillRangeFills(els.bottom);
      if (R.tts.on && R.tts.paraIdx >= 0 && R.tts.playing) speakPara(R.tts.paraIdx);
      return;
    }
    if (key === 'autoReadRate') {
      setPref({ autoReadRate: val });
      if (R.auto.on) { clearTimeout(R.auto.timer); R.auto.timer = setTimeout(autoTick, Math.max(900, 6000 / clamp(val, RATE_MIN, RATE_MAX))); }
      return;
    }
    if (['fontSizeSp', 'lineSpacing', 'paraSpacing', 'marginDp', 'brightness'].includes(key)) {
      R.prefs[key] = val;
      if (key === 'marginDp') R.prefs.marginDp = val;
      setPref({ [key]: val });
      const off = R.chapter ? currentOffset() : 0;
      applyPrefsToDom(); layoutPaged(); if (R.chapter) restoreToOffset(off);
    }
  }

  function jumpBookPercent(p) {
    if (!R.chapter || !R.toc.length) return;
    const g = clamp(p, 0, 1) * R.toc.length;
    const idx = Math.min(R.toc.length - 1, Math.floor(g));
    const frac = clamp(g - idx, 0, 1);
    recordOrigin();
    if (idx === R.chapterIdx) { restoreToOffset(Math.floor(frac * R.chapter.paras.total)); toastInReader('已跳转到全书 ' + Math.round(p * 100) + '%'); }
    else loadChapter(idx, { fraction: frac });
    const el = App.$('#rd-set-progress', els.sheet);
    if (el) el.textContent = progressSummary();
  }

  // ===================== 原进度 =====================
  function recordOrigin() {
    if (R.origin || !R.chapter) return;
    R.origin = { chapterUid: R.chapter.uid, idx: R.chapterIdx, charOffset: currentOffset() };
    refreshOriginButton();
  }
  function refreshOriginButton() { if (els.original) els.original.classList.toggle('show', !!R.origin); }
  function returnToOrigin() {
    const o = R.origin; if (!o) return;
    R.origin = null; refreshOriginButton(); hideSelection();
    toastInReader('已返回原进度');
    if (R.chapter && o.chapterUid === R.chapter.uid) restoreToOffset(o.charOffset);
    else loadChapter(clamp(o.idx, 0, R.toc.length - 1), { charOffset: o.charOffset });
  }
  function toastInReader(text) { showRdToast(text, 1400); }

  function jumpToc(idx) {
    if (idx === R.chapterIdx) { recordOrigin(); restoreToOffset(0); closeSheet(); setBars(false); return; }
    recordOrigin();
    closeSheet(); setBars(false);
    loadChapter(idx, { charOffset: 0 });
  }

  // ===================== 书签 / 标注 =====================
  async function addBookmarkHere() {
    if (!R.chapter) return;
    const off = currentOffset();
    const dup = R.annotations.some(a => a.type === 'bookmark' && a.chapterUid === R.chapter.uid && Math.abs(a.startOff - off) <= 2);
    if (dup) { App.toast('当前页已有书签'); return; }
    const i = paraIndexAt(off); const p = R.chapter.paras.list[i] || ''; const local = clamp(off - R.chapter.paras.starts[i], 0, p.length);
    const excerpt = p.slice(Math.max(0, local - 6), Math.min(p.length, local + 48)).trim() || R.chapter.title;
    try {
      const row = await App.api('reader.addAnnotation', { bookId: R.bookId, chapterUid: R.chapter.uid, startOff: off, endOff: off, type: 'bookmark', color: 'amber', content: excerpt });
      R.annotations.push(row);
      App.toast('已添加书签');
      if (R.sheet === 'bookmarks') renderBookmarksSheet();
    } catch (e) { App.toast('添加书签失败：' + ((e && e.message) || e), 'error'); }
  }
  async function deleteAnnotation(id) {
    try {
      await App.api('reader.deleteAnnotation', id);
      R.annotations = R.annotations.filter(a => a.id !== id);
      if (R.sheet === 'bookmarks') renderBookmarksSheet();
      repaintKeepOffset();
      App.toast('已删除');
    } catch (e) { App.toast('删除失败：' + ((e && e.message) || e), 'error'); }
  }

  // ---------- 选句气泡 ----------
  function hideSelection() { R.selection = null; if (els.selection) els.selection.classList.remove('show'); }

  function nodePara(node, container) {
    let n = node && node.nodeType === 3 ? node.parentElement : node;
    while (n && n !== container) { if (n.classList && n.classList.contains('rd-p')) return n; n = n.parentElement; }
    return null;
  }

  function onMouseUp(e) {
    if (!R.open || !R.chapter) return;
    if (e.target.closest && e.target.closest('#rd-selection')) return;
    if (e.target.closest && e.target.closest('.rd-sheet, .rd-top, .rd-bottom, .rd-light-pop, .rd-dl-mask')) return;
    setTimeout(() => {
      if (!R.open || !R.chapter) return;
      const sel = window.getSelection();
      if (!sel || sel.isCollapsed || !sel.rangeCount) { hideSelection(); return; }
      const text = sel.toString();
      if (!text || !text.trim()) { hideSelection(); return; }
      const range = sel.getRangeAt(0);
      const container = R.mode === 'scroll' ? els.scrollArticle : els.columns;
      const startP = nodePara(range.startContainer, container);
      if (!startP) { hideSelection(); return; }
      const startIdx = Number(startP.dataset.i);
      const endP = nodePara(range.endContainer, container) || startP;
      const endIdx = Number(endP.dataset.i);
      const pre = document.createRange();
      pre.selectNodeContents(startP); pre.setEnd(range.startContainer, range.startOffset);
      const startLocal = pre.toString().length;
      const pre2 = document.createRange();
      pre2.selectNodeContents(endP); pre2.setEnd(range.endContainer, range.endOffset);
      const endLocal = pre2.toString().length;
      const startOff = R.chapter.paras.starts[startIdx] + startLocal;
      const endOff = R.chapter.paras.starts[endIdx] + endLocal;
      if (endOff <= startOff) { hideSelection(); return; }
      R.selection = { startOff, endOff, text: text.trim(), paraIdx: startIdx, chapterUid: R.chapter.uid };
      const rect = range.getBoundingClientRect();
      if (!rect || (rect.width === 0 && rect.height === 0)) { hideSelection(); return; }
      const menu = els.selection;
      menu.innerHTML = `
        <button data-sel="copy">${App.ic('copy', 18)}<span>复制</span></button>
        <button data-sel="highlight">${App.ic('edit', 18)}<span>划线</span></button>
        <button data-sel="note">${App.ic('quote', 18)}<span>写想法</span></button>
        <button data-sel="speak">${App.ic('volume', 18)}<span>从这句读</span></button>
        <button data-sel="share">${App.ic('share', 18)}<span>分享</span></button>`;
      menu.classList.add('show');
      const mw = menu.offsetWidth, mh = menu.offsetHeight;
      const x = clamp(rect.left + rect.width / 2 - mw / 2, 12, window.innerWidth - mw - 12);
      let y = rect.top - mh - 10; if (y < 12) y = rect.bottom + 10;
      menu.style.left = x + 'px'; menu.style.top = y + 'px';
    }, 0);
  }

  function clearNativeSelection() { try { window.getSelection().removeAllRanges(); } catch (_) { /* ignore */ } }

  async function selAction(kind) {
    const s = R.selection; if (!s) return;
    if (kind === 'copy') { await App.api('app.clipboardWrite', s.text); App.toast('已复制'); hideSelection(); clearNativeSelection(); return; }
    if (kind === 'share') { await App.api('app.clipboardWrite', `《${R.book.title}》摘录：\n“${s.text}”`); App.toast('摘录已复制，可粘贴分享'); hideSelection(); clearNativeSelection(); return; }
    if (kind === 'speak') {
      hideSelection(); clearNativeSelection();
      if (!R.pluginEnabled['tts']) { App.toast('「有声朗读引擎」插件未启用，可在 我的 → 插件 中开启', 'error'); return; }
      if (!window.speechSynthesis) { App.toast('当前环境不支持系统语音合成', 'error'); return; }
      loadVoices();
      if (!R.tts.on) { R.tts.on = true; els.reader.classList.add('tts-on'); setBars(true); updateFabIcon(); }
      R.tts.paused = false; R.tts.playing = true;
      speakPara(s.paraIdx);
      return;
    }
    if (kind === 'highlight') {
      hideSelection(); clearNativeSelection();
      try {
        if (R.annotations.some(a => a.chapterUid === s.chapterUid && a.startOff === s.startOff && a.endOff === s.endOff && a.type !== 'bookmark')) { App.toast('这段文字已划线'); return; }
        const row = await App.api('reader.addAnnotation', { bookId: R.bookId, chapterUid: s.chapterUid, startOff: s.startOff, endOff: s.endOff, type: 'highlight', color: 'amber', content: s.text });
        R.annotations.push(row);
        repaintKeepOffset();
        App.toast('已划线');
      } catch (e) { App.toast('划线失败：' + ((e && e.message) || e), 'error'); }
      return;
    }
    if (kind === 'note') {
      hideSelection();
      const thought = await App.prompt({ title: '写想法', label: `“${s.text.slice(0, 80)}${s.text.length > 80 ? '…' : ''}”`, placeholder: '写下你的想法…', multiline: true, okText: '保存想法' });
      clearNativeSelection();
      if (thought === null) return;
      try {
        const row = await App.api('reader.addAnnotation', { bookId: R.bookId, chapterUid: s.chapterUid, startOff: s.startOff, endOff: s.endOff, type: 'note', color: 'amber', content: s.text, thought: String(thought || '').trim() });
        R.annotations.push(row);
        repaintKeepOffset();
        App.toast('想法已保存');
      } catch (e) { App.toast('保存失败：' + ((e && e.message) || e), 'error'); }
    }
  }

  // ===================== 章节切换交互（滚轮 / 键盘 / 点击） =====================
  function turnPaged(dir) {
    if (!R.chapter) return;
    if (dir > 0) { if (R.page + 1 < R.paged.pageCount) goToPage(R.page + 1, true); else nextChapter(); }
    else { if (R.page > 0) goToPage(R.page - 1, true); else prevChapter(); }
  }

  function onContentClick(e) {
    if (e.button !== 0) return;
    if (R.selection) { return; }
    const sel = window.getSelection();
    if (sel && !sel.isCollapsed && sel.toString().trim()) return;
    if (R.mode !== 'scroll') {
      const vw = window.innerWidth; const x = e.clientX;
      const leftZone = x < vw * 0.28;
      const rightZone = x > vw * 0.72;
      const leftDir = P('tapLeftForward', false) ? 1 : -1;
      if (leftZone) { turnPaged(leftDir); return; }
      if (rightZone) { turnPaged(-leftDir); return; }
    }
    toggleBars();
  }

  function onWheel(e) {
    if (!R.open || R.sheet) return;
    if (R.lightOpen) { closeLight(); return; }
    const now = Date.now();
    if (R.mode !== 'scroll') {
      e.preventDefault();
      R.wheelAcc += e.deltaY;
      if (now - R.lastWheelAt < 140) return;
      if (Math.abs(R.wheelAcc) > 30) { R.lastWheelAt = now; const d = R.wheelAcc > 0 ? 1 : -1; R.wheelAcc = 0; turnPaged(d); }
      return;
    }
    const sc = els.scroll;
    const atBottom = sc.scrollTop + sc.clientHeight >= sc.scrollHeight - 2;
    const atTop = sc.scrollTop <= 0;
    if (e.deltaY > 0 && atBottom) {
      e.preventDefault();
      if (now - R.lastWheelAt < 550) return;
      R.wheelAcc += e.deltaY;
      if (R.wheelAcc > 44) { R.wheelAcc = 0; R.lastWheelAt = now; nextChapter(); }
    } else if (e.deltaY < 0 && atTop) {
      e.preventDefault();
      if (now - R.lastWheelAt < 550) return;
      R.wheelAcc += e.deltaY;
      if (R.wheelAcc < -44) { R.wheelAcc = 0; R.lastWheelAt = now; prevChapter(); }
    } else R.wheelAcc = 0;
  }

  function onKeyDown(e) {
    if (!R.open) return;
    const tag = (e.target && e.target.tagName) || '';
    if (tag === 'INPUT' || tag === 'TEXTAREA') return;
    if (document.querySelector('.modal-mask')) return;
    const key = e.key;
    if (key === 'Escape') {
      e.preventDefault();
      if (R.sheet) { closeSheet(); return; }
      if (R.lightOpen) { closeLight(); return; }
      if (R.selection) { hideSelection(); clearNativeSelection(); return; }
      if (R.auto.on) { toggleAutoRead(false); return; }
      close(); return;
    }
    if (R.sheet) {
      if (R.sheet === 'settings' || R.sheet === 'search') return;
    }
    if (e.ctrlKey || e.altKey || e.metaKey) return;
    const pageForward = key === 'ArrowRight' || key === 'PageDown' || key === ' ';
    const pageBack = key === 'ArrowLeft' || key === 'PageUp';
    if (pageForward || pageBack) {
      e.preventDefault();
      const dir = pageForward ? 1 : -1;
      if (R.mode === 'scroll') {
        const sc = els.scroll; const step = sc.clientHeight * 0.86;
        if (dir > 0) { if (sc.scrollTop + sc.clientHeight >= sc.scrollHeight - 6) nextChapter(); else sc.scrollBy({ top: step, behavior: 'smooth' }); }
        else { if (sc.scrollTop <= 2) prevChapter(); else sc.scrollBy({ top: -step, behavior: 'smooth' }); }
      } else turnPaged(dir);
      return;
    }
    if (key === 'ArrowDown' || key === 'ArrowUp') {
      e.preventDefault();
      const dir = key === 'ArrowDown' ? 1 : -1;
      if (R.mode === 'scroll') {
        const sc = els.scroll;
        if (dir > 0 && sc.scrollTop + sc.clientHeight >= sc.scrollHeight - 2) nextChapter();
        else if (dir < 0 && sc.scrollTop <= 0) prevChapter();
        else sc.scrollBy({ top: dir * 110, behavior: 'smooth' });
      } else turnPaged(dir);
      return;
    }
    if (key === 'Home') { e.preventDefault(); recordOrigin(); restoreToOffset(0); }
    if (key === 'End') { e.preventDefault(); if (R.chapter) { recordOrigin(); restoreToOffset(R.chapter.paras.total); } }
  }

  // ===================== 自动阅读 =====================
  function toggleAutoRead(force, silent) {
    const on = force === undefined ? !R.auto.on : !!force;
    if (on === R.auto.on) return;
    R.auto.on = on;
    clearTimeout(R.auto.timer);
    if (!silent) setPref({ autoRead: on });
    if (els.autoInd) els.autoInd.classList.toggle('show', on);
    updateAutoUi();
    if (on) {
      if (els.hint) els.hint.classList.remove('show');
      R.auto.timer = setTimeout(autoTick, 900);
      if (!silent) App.toast('自动阅读已开启');
    } else {
      highlightAutoPara();
      if (!silent) App.toast('自动阅读已停止');
    }
    if (R.sheet === 'auto') renderAutoSheet();
    if (R.sheet === 'settings') { const sw = els.sheet.querySelector('[data-sw="autoRead"]'); if (sw) App.setSwitch(sw, on); }
  }
  function updateAutoUi() {
    if (!els.toolAuto) return;
    els.toolAuto.classList.toggle('on', R.auto.on);
    els.toolAuto.innerHTML = `${App.ic(R.auto.on ? 'pause' : 'play', 21)}<span class="rd-tool-label">${R.auto.on ? '停止阅读' : '自动阅读'}</span>`;
  }
  function autoTick() {
    if (!R.auto.on || R.closed) return;
    if (R.tts.on || R.sheet || R.lightOpen || !R.chapter) { R.auto.timer = setTimeout(autoTick, 1600); return; }
    stepAuto();
  }
  async function stepAuto() {
    const interval = Math.max(800, 6000 / clamp(Number(P('autoReadRate', 1)) || 1, RATE_MIN, RATE_MAX));
    if (!R.chapter) { R.auto.timer = setTimeout(autoTick, interval); return; }
    highlightAutoPara();
    if (R.mode === 'scroll') {
      const sc = els.scroll;
      if (sc.scrollTop + sc.clientHeight >= sc.scrollHeight - 24) {
        if (R.chapterIdx < R.toc.length - 1) { await loadChapter(R.chapterIdx + 1, { charOffset: 0 }); return; }
        toggleAutoRead(false); App.toast('已读到全书末尾'); return;
      }
      sc.scrollBy({ top: sc.clientHeight * 0.82, behavior: 'smooth' });
      R.auto.timer = setTimeout(autoTick, interval);
    } else {
      if (R.page + 1 < R.paged.pageCount) { goToPage(R.page + 1, true); R.auto.timer = setTimeout(autoTick, interval); }
      else if (R.chapterIdx < R.toc.length - 1) { await loadChapter(R.chapterIdx + 1, { charOffset: 0 }); return; }
      else { toggleAutoRead(false); App.toast('已读到全书末尾'); }
    }
  }
  function highlightAutoPara() {
    if (!els.root) return;
    els.root.querySelectorAll('.rd-p.rd-auto-hl').forEach(p => p.classList.remove('rd-auto-hl'));
    if (!R.auto.on || !R.chapter) return;
    try {
      const i = paraIndexAt(R.mode === 'scroll' ? scrollOffset() : offsetForPage(R.page));
      const el = els.scrollArticle.querySelector(`.rd-p[data-i="${i}"]`);
      if (el) el.classList.add('rd-auto-hl');
    } catch (_) { /* ignore */ }
  }

  // ===================== 朗读（A 档系统离线 TTS） =====================
  function loadVoices() { try { R.voices = window.speechSynthesis ? window.speechSynthesis.getVoices() : []; } catch (_) { R.voices = []; } }
  function pickVoice() {
    const want = String(P('ttsVoice', '') || '').trim();
    if (want) { const v = R.voices.find(x => x.name === want || x.voiceURI === want); if (v) return v; }
    const zh = R.voices.filter(v => /^zh/i.test(v.lang || ''));
    return zh.find(v => /zh[-_]CN/i.test(v.lang || '')) || zh[0] || null;
  }
  function updateFabIcon() {
    if (!els.fab) return;
    els.fab.innerHTML = App.ic(R.tts.on ? 'pause' : 'volume', 22);
    els.fab.title = R.tts.on ? '停止朗读' : '听这一章';
  }
  function updateTtsPanel() {
    if (!els.ttsText) return;
    const p = R.chapter ? R.chapter.paras.list[R.tts.paraIdx] : '';
    els.ttsText.textContent = R.tts.on ? (p || '') : '';
    els.ttsToggle.textContent = R.tts.paused ? '继续' : '暂停';
    els.ttsAuto.checked = !!P('ttsAutoPage', true);
    els.ttsRate.value = P('ttsRate', 1); els.ttsRateVal.textContent = App.fmtRate(P('ttsRate', 1));
    els.ttsLabel.textContent = `朗读中 · ${P('ttsTier', 'A')} 档${R.tts.paused ? ' · 已暂停' : ''}`;
    fillRangeFills(els.bottom);
  }
  function highlightTtsPara() {
    if (!els.root) return;
    els.root.querySelectorAll('.rd-p.rd-tts-hl').forEach(p => p.classList.remove('rd-tts-hl'));
    if (!R.tts.on || !R.chapter || R.tts.paraIdx < 0) return;
    const a = els.scrollArticle.querySelector(`.rd-p[data-i="${R.tts.paraIdx}"]`);
    const b = els.columns.querySelector(`.rd-p[data-i="${R.tts.paraIdx}"]`);
    if (a) a.classList.add('rd-tts-hl');
    if (b) b.classList.add('rd-tts-hl');
  }
  function scrollToPara(i) {
    if (!R.chapter) return;
    if (R.mode === 'scroll') {
      const el = els.scrollArticle.querySelector(`.rd-p[data-i="${i}"]`);
      if (el && el.scrollIntoView) el.scrollIntoView({ behavior: 'smooth', block: 'center' });
    } else {
      const pg = R.paged.paraPages[i];
      if (pg !== undefined && pg !== R.page) goToPage(pg, true);
    }
  }
  function speakPara(i) {
    if (!R.tts.on || !R.chapter) return;
    const paras = R.chapter.paras.list;
    if (i < 0 || i >= paras.length) return;
    if (!window.speechSynthesis) { App.toast('系统不支持语音合成（TTS）', 'error'); stopTts(); return; }
    try { window.speechSynthesis.cancel(); } catch (_) { /* ignore */ }
    const text = paras[i];
    R.tts.paraIdx = i; R.tts.paused = false;
    const utter = new SpeechSynthesisUtterance(text);
    utter.lang = 'zh-CN';
    utter.rate = clamp(Number(P('ttsRate', 1)) || 1, RATE_MIN, RATE_MAX);
    utter.pitch = 1.0;
    const v = pickVoice();
    if (v) { utter.voice = v; utter.lang = v.lang || 'zh-CN'; }
    utter.onstart = () => { if (R.tts.utter !== utter) return; R.tts.playing = true; updateTtsPanel(); };
    utter.onend = () => {
      if (!R.tts.on || R.tts.utter !== utter || R.closed) return;
      if (R.tts.paraIdx + 1 < paras.length) speakPara(R.tts.paraIdx + 1);
      else onTtsChapterEnd();
    };
    utter.onerror = (ev) => {
      if (!R.tts.on || R.tts.utter !== utter || R.closed) return;
      const err = (ev && ev.error) || '';
      if (err === 'interrupted' || err === 'canceled') return;
      R.tts.playing = false; updateTtsPanel();
      App.toast('朗读失败：' + (err || '系统语音引擎异常'), 'error');
      stopTts();
    };
    R.tts.utter = utter;
    R.tts.playing = true;
    highlightTtsPara(); scrollToPara(i); updateTtsPanel();
    try { window.speechSynthesis.speak(utter); } catch (e) { App.toast('朗读失败：' + ((e && e.message) || e), 'error'); stopTts(); }
  }
  function stopSpeakingOnly() {
    try { window.speechSynthesis && window.speechSynthesis.cancel(); } catch (_) { /* ignore */ }
    R.tts.utter = null; R.tts.playing = false; R.tts.paused = false;
  }
  function onTtsChapterEnd() {
    if (!R.tts.on) return;
    if (P('ttsAutoPage', true) && R.chapterIdx < R.toc.length - 1) {
      loadChapter(R.chapterIdx + 1, { charOffset: 0, ttsContinue: true });
    } else {
      const last = R.chapterIdx >= R.toc.length - 1;
      stopTts();
      App.toast(last ? '全书已朗读完' : '本章已读完（可在朗读面板开启「自动翻页」）');
    }
  }
  function toggleTtsForChapter() {
    if (R.tts.on) { stopTts(); return; }
    if (!R.pluginEnabled['tts']) { App.toast('「有声朗读引擎」插件未启用，可在 我的 → 插件 中开启', 'error'); return; }
    if (!window.speechSynthesis) { App.toast('当前环境不支持系统语音合成', 'error'); return; }
    if (!R.chapter) return;
    loadVoices();
    const voices = R.voices || [];
    R.tts.on = true; R.tts.playing = true; R.tts.paused = false;
    R.tts.paraIdx = paraIndexAt(currentOffset());
    els.reader.classList.add('tts-on');
    setBars(true);
    if (!voices.some(v => /^zh/i.test(v.lang || ''))) App.toast('未检测到中文语音包，将使用系统默认语音');
    updateFabIcon(); updateTtsPanel(); highlightTtsPara(); scrollToPara(R.tts.paraIdx);
    speakPara(R.tts.paraIdx);
  }
  function stopTts(silent) {
    if (!R.tts) return;
    if (!R.tts.on && !R.tts.playing) { if (els.reader) els.reader.classList.remove('tts-on'); return; }
    R.tts.on = false; R.tts.playing = false; R.tts.paused = false; R.tts.paraIdx = -1; R.tts.utter = null;
    try { window.speechSynthesis && window.speechSynthesis.cancel(); } catch (_) { /* ignore */ }
    if (els.reader) els.reader.classList.remove('tts-on');
    if (els.root) els.root.querySelectorAll('.rd-p.rd-tts-hl').forEach(p => p.classList.remove('rd-tts-hl'));
    updateFabIcon(); if (!silent) updateTtsPanel();
  }
  function ttsStep(delta) {
    if (!R.tts.on || !R.chapter) return;
    const next = clamp(R.tts.paraIdx + delta, 0, R.chapter.paras.list.length - 1);
    speakPara(next);
  }
  function ttsTogglePause() {
    if (!R.tts.on || !window.speechSynthesis) return;
    if (R.tts.paused) { R.tts.paused = false; try { window.speechSynthesis.resume(); } catch (_) { /* ignore */ } }
    else { R.tts.paused = true; try { window.speechSynthesis.pause(); } catch (_) { /* ignore */ } }
    updateTtsPanel();
  }

  // ===================== 书内搜索 =====================
  async function runSearch(wholeBook) {
    const inp = App.$('#rd-search-input', els.sheet);
    if (inp) R.search.query = inp.value.trim();
    const q = R.search.query;
    if (!q) { App.toast('请输入要查找的关键词'); return; }
    const scope = wholeBook ? 'book' : 'chapter';
    R.search.scope = scope; R.search.searching = true; R.search.results = null; R.search.note = '';
    renderSearchSheet();
    const kl = q.toLowerCase();
    const findInChapter = (text, uid, title, idx) => {
      const out = []; const low = text.toLowerCase(); let from = 0; let count = 0;
      while (count < 60) {
        const j = low.indexOf(kl, from); if (j < 0) break;
        const s = Math.max(0, j - 24); const e = Math.min(text.length, j + q.length + 36);
        out.push({ chapterUid: uid, chapterIdx: idx, chapterTitle: title, offset: j, snippet: text.slice(s, e).replace(/\n+/g, ' ') });
        from = j + kl.length; count++;
      }
      return out;
    };
    try {
      if (scope === 'chapter') {
        const hits = R.chapter ? findInChapter(R.chapter.paras.list.join('\n'), R.chapter.uid, R.chapter.title, R.chapterIdx) : [];
        R.search.results = hits; R.search.note = hits.length ? `本章找到 ${hits.length} 处` : '当前章节没有找到该关键词';
        R.search.searching = false; if (R.sheet === 'search') renderSearchSheet(); return;
      }
      const all = [];
      let searched = 0; let skipped = 0;
      const queue = R.toc.map((c, i) => ({ c, i }));
      if (R.book.type === 'source') {
        const cached = new Set(R.toc.filter(c => c.cached).map(c => c.uid));
        if (R.chapter) cached.add(R.chapter.uid);
        const wanted = queue.filter(x => cached.has(x.c.uid));
        skipped = queue.length - wanted.length;
        queue.length = 0; queue.push(...wanted);
      }
      const worker = async () => {
        while (queue.length) {
          if (R.closed || !R.search.searching || R.sheet !== 'search') return;
          const { c, i } = queue.shift();
          try {
            let text;
            if (R.chapter && c.uid === R.chapter.uid) text = R.chapter.paras.list.join('\n');
            else { const res = await App.api('reader.chapter', R.bookId, c.uid); text = res.text; }
            searched++;
            const hits = findInChapter(text, c.uid, c.title, i);
            if (hits.length) all.push(...hits);
          } catch (_) { skipped++; }
        }
      };
      await Promise.all([worker(), worker(), worker(), worker()]);
      all.sort((a, b) => a.chapterIdx - b.chapterIdx || a.offset - b.offset);
      R.search.results = all.slice(0, 400);
      R.search.note = all.length ? `全书找到 ${all.length} 处（检索 ${searched} 章${skipped ? `，${skipped} 章未缓存已跳过` : ''}）` : `没有找到相关内容（检索 ${searched} 章${skipped ? `，${skipped} 章未缓存已跳过` : ''}）`;
    } catch (e) { R.search.results = []; R.search.note = '搜索失败：' + ((e && e.message) || e); }
    R.search.searching = false;
    if (R.open && R.sheet === 'search') renderSearchSheet();
  }

  function jumpToSearchHit(h) {
    recordOrigin(); closeSheet(); hideSelection();
    if (R.chapter && h.chapterUid === R.chapter.uid) restoreToOffset(h.offset);
    else loadChapter(h.chapterIdx, { charOffset: h.offset });
  }

  // ===================== 下载全书 =====================
  async function startDownload() {
    if (!R.book || R.book.type !== 'source') { App.toast('本地书籍已在本机，无需下载'); return; }
    if (!R.pluginEnabled['download']) { App.toast('「离线下载」插件未启用，可在 我的 → 插件 中开启', 'error'); return; }
    if (R.downloading) { App.toast('正在下载中…'); return; }
    closeSheet(); closeLight();
    R.downloading = true;
    const mask = App.h(`<div class="rd-dl-mask"><div class="rd-dl-card">
      <div class="rd-dl-title">下载全书</div>
      <div class="rd-dl-desc" id="rd-dl-desc">请选择保存位置…</div>
      <div class="progress" id="rd-dl-prog" style="display:none"><i id="rd-dl-fill" style="width:0%"></i></div>
      <div class="rd-dl-actions" id="rd-dl-actions"><button class="btn sm" data-dl="cancel">取消下载</button></div>
    </div></div>`);
    els.root.appendChild(mask);
    const desc = App.$('#rd-dl-desc', mask), prog = App.$('#rd-dl-prog', mask), fill = App.$('#rd-dl-fill', mask), actions = App.$('#rd-dl-actions', mask);
    let cancelRequested = false; let finished = false;
    actions.addEventListener('click', async (e) => {
      const b = e.target.closest('[data-dl]'); if (!b) return;
      const a = b.dataset.dl;
      if (a === 'cancel' && !cancelRequested) { cancelRequested = true; desc.textContent = '正在取消…'; b.disabled = true; try { await App.api('reader.cancelDownload', R.bookId); } catch (_) { /* ignore */ } }
      else if (a === 'close' && finished) { mask.remove(); }
      else if (a === 'reveal' && R.lastDownloadPath) { App.api('app.revealFile', R.lastDownloadPath); }
    });
    const un = window.api.on('download:progress', (p) => {
      if (!R.open || p.bookId !== R.bookId || finished) return;
      if (prog.style.display === 'none') prog.style.display = '';
      const pct = p.total ? Math.round(p.done / p.total * 100) : 0;
      fill.style.width = pct + '%';
      desc.textContent = `正在下载：${p.done}/${p.total} 章` + (p.cached ? ` · 命中缓存 ${p.cached} 章` : '') + (p.failed ? ` · 失败 ${p.failed} 章` : '') + ` · ${App.humanSize(p.bytes)}`;
    });
    let res;
    try { res = await App.api('reader.download', R.bookId); }
    catch (e) { res = { ok: false, message: (e && e.message) || '下载失败' }; }
    un && un();
    R.downloading = false; finished = true;
    if (!R.open || !document.body.contains(mask)) return;
    if (res.cancelled) { mask.remove(); App.toast('已取消下载'); return; }
    if (!res.ok) {
      desc.textContent = res.message || '下载失败'; prog.style.display = 'none';
      actions.innerHTML = '<button class="btn sm primary" data-dl="close">关闭</button>';
      return;
    }
    R.lastDownloadPath = res.path;
    const newCount = Math.max(0, (res.total || 0) - (res.cached || 0) - (res.failed || 0));
    desc.textContent = `下载完成：共 ${res.total} 章 · 新下载 ${newCount} 章 · 命中缓存 ${res.cached} 章${res.failed ? ` · 失败 ${res.failed} 章` : ''} · ${App.humanSize(res.bytes)}`;
    fill.style.width = '100%';
    const pathEl = document.createElement('div'); pathEl.className = 'rd-dl-path'; pathEl.textContent = res.path;
    mask.querySelector('.rd-dl-card').insertBefore(pathEl, prog);
    actions.innerHTML = '<button class="btn sm" data-dl="reveal">打开所在文件夹</button><button class="btn sm primary" data-dl="close">完成</button>';
    if (res.failed) App.toast(`有 ${res.failed} 章下载失败，可在阅读器中重试后再下载`);
  }

  // ===================== 切换书源 / 刷新目录 =====================
  async function switchSourceTo(sourceId) {
    if (R.switchBusy) return;
    if (R.book && R.book.origin === sourceId) return;
    R.switchBusy = true;
    try {
      App.toast('正在切换书源并同步目录…');
      const res = await App.api('sources.switch', R.bookId, sourceId);
      const data = await App.api('reader.open', R.bookId);
      R.book = data.book; R.toc = data.toc; R.bindings = data.bindings || [];
      R.origin = null; refreshOriginButton();
      els.btnDownload.style.display = R.book.type === 'source' ? '' : 'none';
      if (R.sheet === 'switch') renderSwitchSheet();
      if (R.sheet === 'settings') renderSettingsSheet();
      App.toast(`已切换到「${res.sourceName}」· ${res.tocCount} 章`);
      await loadChapter(clamp(res.chapterIdx, 0, R.toc.length - 1), { charOffset: 0 });
    } catch (e) { App.toast((e && e.message) || '切换失败', 'error'); }
    finally { R.switchBusy = false; }
  }

  async function refreshToc() {
    try {
      App.toast('正在刷新目录…');
      const res = await App.api('reader.refreshToc', R.bookId);
      const data = await App.api('reader.open', R.bookId);
      R.toc = data.toc; R.book = data.book; R.bindings = data.bindings || [];
      renderTocSheet();
      App.toast(`目录已更新 · ${res.count} 章`);
    } catch (e) { App.toast((e && e.message) || '刷新目录失败', 'error'); }
  }

  function jumpToAnnotation(a) {
    recordOrigin(); closeSheet(); hideSelection();
    if (R.chapter && a.chapterUid === R.chapter.uid) restoreToOffset(a.startOff);
    else { const idx = R.toc.findIndex(c => c.uid === a.chapterUid); if (idx >= 0) loadChapter(idx, { charOffset: a.startOff }); else App.toast('找不到所在章节'); }
  }

  // ===================== 事件 =====================
  function toggleSw(sw) {
    const key = sw.dataset.sw;
    if (key === 'autoRead') { toggleAutoRead(); return; }
    const next = !sw.classList.contains('on');
    App.setSwitch(sw, next);
    setPref({ [key]: next });
    if (key === 'showAnnotations') repaintKeepOffset();
  }

  async function handleAct(act, btn) {
    switch (act) {
      case 'back': close(); break;
      case 'toc': openSheet('toc'); break;
      case 'search-book': openSheet('search'); break;
      case 'download': case 'status-download': startDownload(); break;
      case 'bookmarks': openSheet('bookmarks'); break;
      case 'auto-read': toggleAutoRead(); break;
      case 'light': toggleLight(); break;
      case 'more': openSheet('settings'); break;
      case 'speak': toggleTtsForChapter(); break;
      case 'original': returnToOrigin(); break;
      case 'sheet-close': closeSheet(); break;
      case 'sheet-back':
        if (R.sheet === 'switch' || R.sheet === 'search') openSheet('settings');
        else closeSheet();
        break;
      case 'toc-refresh': refreshToc(); break;
      case 'bookmark-add': addBookmarkHere(); break;
      case 'prev-ch': recordOrigin(); prevChapter(); break;
      case 'next-ch': recordOrigin(); nextChapter(); break;
      case 'open-switch': openSheet('switch'); break;
      case 'open-search': openSheet('search'); break;
      case 'open-tts': close(true); App.show('tts', { from: 'mine' }); break;
      case 'font-minus': changeFontSize(-1); break;
      case 'font-plus': changeFontSize(1); break;
      case 'retry-chapter': loadChapter(R.chapterIdx, { charOffset: 0 }); break;
      case 'status-switch': openSheet('switch'); break;
      case 'status-back': close(); break;
      case 'search-run': runSearch(R.search.scope === 'book'); break;
      case 'search-all': { const inp = App.$('#rd-search-input', els.sheet); if (inp) R.search.query = inp.value.trim(); if (!R.search.query) { App.toast('请输入要查找的关键词'); break; } runSearch(true); break; }
      case 'auto-toggle': toggleAutoRead(); break;
      case 'tts-stop': stopTts(); break;
      case 'tts-prev': ttsStep(-1); break;
      case 'tts-next': ttsStep(1); break;
      case 'tts-toggle': ttsTogglePause(); break;
      default: break;
    }
  }

  function onRootClick(e) {
    if (!R.open) return;
    const selBtn = e.target.closest('#rd-selection [data-sel]');
    if (selBtn) { e.preventDefault(); e.stopPropagation(); selAction(selBtn.dataset.sel); return; }
    const themeBtn = e.target.closest('[data-theme]');
    if (themeBtn) { setTheme(themeBtn.dataset.theme); return; }
    const modeBtn = e.target.closest('[data-mode]');
    if (modeBtn) { setMode(modeBtn.dataset.mode); return; }
    const fontBtn = e.target.closest('[data-font]');
    if (fontBtn) { setPref({ fontFamily: fontBtn.dataset.font }); applyPrefsToDom(); if (R.sheet === 'settings') renderSettingsSheet(); return; }
    const sw = e.target.closest('[data-sw]');
    if (sw) { toggleSw(sw); return; }
    const toc = e.target.closest('[data-toc]');
    if (toc) { jumpToc(Number(toc.dataset.toc)); return; }
    const bmDel = e.target.closest('[data-bm-del]');
    if (bmDel) { e.stopPropagation(); deleteAnnotation(Number(bmDel.dataset.bmDel)); return; }
    const bm = e.target.closest('[data-bm]');
    if (bm) { const a = R.annotations.find(x => x.id === Number(bm.dataset.bm)); if (a) jumpToAnnotation(a); return; }
    const hit = e.target.closest('[data-hit]');
    if (hit) { const h = R.search.results && R.search.results[Number(hit.dataset.hit)]; if (h) jumpToSearchHit(h); return; }
    const switchBtn = e.target.closest('[data-switch]');
    if (switchBtn) { switchSourceTo(switchBtn.dataset.switch); return; }
    const chAnchor = e.target.closest('[data-ch-anchor]');
    if (chAnchor) { if (chAnchor.dataset.chAnchor === 'prev') prevChapter(); else nextChapter(); return; }
    const actBtn = e.target.closest('[data-act]');
    if (actBtn) { handleAct(actBtn.dataset.act, actBtn); return; }
    if (e.target.closest('.rd-content')) { onContentClick(e); return; }
    if (R.lightOpen && !e.target.closest('#rd-light-pop')) closeLight();
  }

  function onRootInput(e) {
    const t = e.target;
    if (!t || !t.matches) return;
    if (t === els.ttsRate) {
      els.ttsRateVal.textContent = App.fmtRate(Number(t.value)); fillRangeFills(els.bottom); return;
    }
    if (t.matches('input[type=range].rd-range')) onRangeInput(t);
  }
  function onRootChange(e) {
    const t = e.target;
    if (!t || !t.matches) return;
    if (t === els.ttsAuto) { const on = !!t.checked; setPref({ ttsAutoPage: on }); App.toast(on ? '已开启自动翻页' : '已关闭自动翻页'); return; }
    if (t === els.ttsRate) { onRangeChange({ dataset: { r: 'ttsRate' }, value: t.value }); return; }
    if (t.matches('input[type=range].rd-range')) onRangeChange(t);
  }

  function bindReaderEvents() {
    els.root.addEventListener('click', onRootClick);
    els.root.addEventListener('input', onRootInput);
    els.root.addEventListener('change', onRootChange);
    els.root.addEventListener('mousedown', (e) => { if (e.target.closest && e.target.closest('#rd-selection')) e.preventDefault(); });
    els.root.addEventListener('mouseup', onMouseUp);
    els.root.addEventListener('wheel', onWheel, { passive: false });
    els.root.addEventListener('contextmenu', (e) => { if (e.target.closest('.rd-p')) e.preventDefault(); });
    els.mask.addEventListener('click', closeSheet);
    els.autoInd.addEventListener('click', () => toggleAutoRead(false));
    els.scroll.addEventListener('scroll', () => { if (R.open && R.mode === 'scroll' && !R.closed) saveProgressSoon(); }, { passive: true });
    // 触摸 / 鼠标拖动滚动时隐藏选句气泡
    els.scroll.addEventListener('wheel', () => { if (R.selection) hideSelection(); }, { passive: true });
  }

  // ===================== 全局事件（只绑定一次） =====================
  document.addEventListener('keydown', onKeyDown);
  window.addEventListener('mouseup', (e) => {
    if (!R.open) return;
    if (e.target && e.target.closest && e.target.closest('#rd-selection')) return;
    setTimeout(() => { const sel = window.getSelection(); if (!sel || sel.isCollapsed) hideSelection(); }, 0);
  });
  window.addEventListener('resize', () => {
    if (!R.open || !R.chapter || !els.reader) return;
    clearTimeout(R.resizeTimer);
    R.resizeTimer = setTimeout(() => {
      if (!R.open || !R.chapter) return;
      const off = currentOffset();
      applyPrefsToDom(); layoutPaged(); restoreToOffset(off);
    }, 120);
  });
  if (window.speechSynthesis) {
    loadVoices();
    try { window.speechSynthesis.addEventListener('voiceschanged', loadVoices); } catch (_) { window.speechSynthesis.onvoiceschanged = loadVoices; }
  }

  App.reader = {
    open, close, isOpen: () => R.open,
    _state: R,
  };
})();
