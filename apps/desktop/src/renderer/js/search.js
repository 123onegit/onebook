/* 多源并发搜索（流式结果 + 同名同作者合并） */
(function () {
  const App = window.App;
  const Pages = App.pages = App.pages || {};

  const norm = (s) => String(s || '').toLowerCase().replace(/[^\p{L}\p{N}]/gu, '');

  function mergeResults(list) {
    // list: [{book, sourceId, sourceName, ms}] → 合并同名同作者（作者缺失时按同名兜底）
    const groups = [];
    for (const item of list) {
      const b = item.book;
      const nn = norm(b.name); const na = norm(b.author);
      let g = groups.find(x => x.nn === nn && (x.na === na || !x.na || !na));
      if (!g) { g = { nn, na, name: b.name, author: b.author || '', kind: b.kind || '', lastChapter: b.lastChapter || '', intro: b.intro || '', coverUrl: b.coverUrl || '', wordCount: b.wordCount || '', candidates: [] }; groups.push(g); }
      if (!g.author && b.author) g.author = b.author;
      if (!g.kind && b.kind) g.kind = b.kind;
      if (!g.intro && b.intro) g.intro = b.intro;
      if (!g.coverUrl && b.coverUrl) g.coverUrl = b.coverUrl;
      if ((b.lastChapter || '').length > (g.lastChapter || '').length) g.lastChapter = b.lastChapter;
      g.candidates.push({ ...b, sourceId: item.sourceId, sourceName: item.sourceName, ms: item.ms });
    }
    return groups;
  }

  Pages.search = {
    nav: 'shelf',
    async render(el, params) {
      const fixedSourceId = params.sourceId || '';
      const root = document.createElement('div');
      root.innerHTML = `
        <div class="page-head">
          <button class="icon-btn head-back" data-act="back">${App.ic('back', 22)}</button>
          <div class="page-head-main"><div class="page-title">搜索书籍</div><div class="page-sub">${fixedSourceId ? `限定书源：${App.esc(params.sourceName || fixedSourceId)}` : '已启用的书源并发检索，结果按书名 + 作者合并'}</div></div>
        </div>
        <div class="search-bar">
          ${App.ic('search', 19)}
          <input id="search-input" type="text" placeholder="输入书名或作者" autocomplete="off" spellcheck="false">
          <button class="btn primary" id="btn-go">搜索</button>
        </div>
        <div class="search-status" id="search-status"></div>
        <div id="search-failed"></div>
        <div id="search-results"></div>`;
      el.appendChild(root);
      const input = App.$('#search-input', root);
      const statusEl = App.$('#search-status', root);
      const failedEl = App.$('#search-failed', root);
      const resultsEl = App.$('#search-results', root);

      let jobId = null; let state = { running: false, total: 0, done: 0, failed: [], items: [], finished: false };

      function emptyState(html) { resultsEl.innerHTML = `<div class="empty-state">${html}</div>`; }
      function initialEmpty() {
        emptyState(`<div class="empty-ic">${App.ic('search', 30)}</div>
          <div class="empty-title">多源搜索</div>
          <div class="empty-sub">输入书名或作者，已启用的书源将并发检索（单源 8–15 秒超时）</div>`);
      }

      async function checkSources() {
        if (fixedSourceId) return true;
        const list = await App.api('sources.list');
        const enabled = list.filter(s => s.enabled && s.pluginEnabled);
        if (!enabled.length) {
          resultsEl.innerHTML = `<div class="empty-state"><div class="empty-ic">${App.ic('sources', 30)}</div>
            <div class="empty-title">还没有启用的书源</div><div class="empty-sub">先导入书源（开源阅读书源 JSON），并确保书源处于启用状态</div>
            <div class="empty-actions"><button class="btn primary" data-act="go-manage">书源管理</button></div></div>`;
          return false;
        }
        return true;
      }

      function drawStatus() {
        if (!state.started) { statusEl.innerHTML = ''; return; }
        if (!state.finished) {
          statusEl.innerHTML = `<div class="spinner"></div><span>已启用 ${state.total} 个书源 · 并发检索中… 已有 ${state.done}/${state.total} 个返回${state.items.length ? ' · 命中 ' + state.items.length + ' 条' : ''}</span>`;
        } else {
          const groups = mergeResults(state.items).length;
          statusEl.innerHTML = `<span>搜索完成 · 命中 ${state.items.length} 条 / 合并为 ${groups} 本${state.failed.length ? ` · ${state.failed.length} 个书源失败` : ''}</span>`;
        }
      }

      function drawFailed() {
        if (!state.failed.length) { failedEl.innerHTML = ''; return; }
        failedEl.innerHTML = `<div class="failed-line"><span>失败书源：</span>${state.failed.map(f => `<button class="chip plain failed-chip" data-fail="${App.esc(f.sourceName)}" title="${App.esc(f.message || '')}">${App.esc(f.sourceName)} · ${App.esc((f.message || '').slice(0, 16))}</button>`).join('')}</div>`;
      }

      function drawResults() {
        drawStatus(); drawFailed();
        if (!state.started) return;
        const groups = mergeResults(state.items);
        if (state.finished && !groups.length) {
          if (state.failed.length === state.total && state.total > 0) {
            emptyState(`<div class="empty-ic">${App.ic('info', 28)}</div><div class="empty-title">全部书源搜索失败</div><div class="empty-sub">可点击上方失败书源查看原因，或更换 / 修复书源后重试</div>`);
          } else {
            emptyState(`<div class="empty-ic">${App.ic('search', 28)}</div><div class="empty-title">没有找到相关书籍</div><div class="empty-sub">换个书名或作者关键词试试</div>`);
          }
          return;
        }
        groups.sort((a, b) => b.candidates.length - a.candidates.length);
        resultsEl.innerHTML = groups.map((g, gi) => `
          <div class="result-card" data-g="${gi}">
            <div class="result-cover cover-wrap">${App.coverHtml({ title: g.name, coverColor: '#4A6C87' }, { fontSize: g.name.length <= 4 ? 15 : 12 })}</div>
            <div class="result-main">
              <div class="result-name"><span>${App.esc(g.name)}</span>${g.candidates.length > 1 ? `<span class="badge">合并 ${g.candidates.length} 个书源</span>` : ''}</div>
              <div class="result-author">${App.esc(g.author || '佚名')}${g.kind ? ' · ' + App.esc(g.kind) : ''}${g.wordCount ? ' · ' + App.esc(g.wordCount) : ''}</div>
              ${g.intro ? `<div class="result-intro clamp2">${App.esc(g.intro)}</div>` : ''}
              <div class="result-foot">${g.candidates.slice(0, 6).map(c => `<span class="badge source">${App.esc(c.sourceName)}</span>`).join('')}${g.lastChapter ? `<span class="muted" style="font-size:11.5px;margin-left:4px">最新：${App.esc(g.lastChapter)}</span>` : ''}</div>
            </div>
          </div>`).join('');
        // 异步加载封面（取第一个成功源）
        resultsEl.querySelectorAll('.result-card').forEach(card => {
          const g = groups[Number(card.dataset.g)];
          const c = g && g.candidates.find(x => x.coverUrl);
          if (!c) return;
          const wrap = card.querySelector('.cover-wrap');
          App.api('covers.get', c.coverUrl, c.bookUrl).then(data => {
            if (!data) return;
            const img = document.createElement('img'); img.className = 'cover-img'; img.src = data; img.onerror = () => img.remove(); wrap.appendChild(img);
          }).catch(() => {});
        });
        resultsEl.__groups = groups;
      }

      const offEvent = window.api.on('search:event', (ev) => {
        if (!jobId || ev.jobId !== jobId) return;
        if (ev.type === 'started') { state.total = ev.total; state.started = true; drawResults(); }
        else if (ev.type === 'result') {
          state.done++; state.started = true;
          for (const b of ev.books || []) state.items.push({ book: b, sourceId: ev.sourceId, sourceName: ev.sourceName, ms: ev.ms });
          drawResults();
        } else if (ev.type === 'failed') { state.done++; state.started = true; state.failed.push(ev); drawResults(); }
        else if (ev.type === 'done') { state.finished = true; drawResults(); }
      });
      el.__cleanup = () => offEvent && offEvent();

      async function doSearch() {
        const q = input.value.trim();
        if (!q) { input.focus(); return; }
        if (!(await checkSources())) return;
        if (jobId) App.api('search.cancel', jobId).catch(() => {});
        state = { running: true, total: 0, done: 0, failed: [], items: [], finished: false, started: false };
        resultsEl.innerHTML = ''; resultsEl.__groups = [];
        input.value = q;
        try {
          const res = await App.api('search.start', { query: q, sourceId: fixedSourceId });
          jobId = res.jobId;
          if (!res.total) { state.finished = true; state.started = true; drawResults(); return; }
        } catch (e) { App.toast(e.message || '搜索失败', 'error'); }
      }

      root.addEventListener('click', (e) => {
        const btn = e.target.closest('[data-act]');
        if (btn) {
          if (btn.dataset.act === 'back') App.back(params.from === 'store' ? 'store' : 'shelf', params.from === 'store' ? {} : {});
          else if (btn.dataset.act === 'go-manage') App.show('store', { tab: 'manage' });
          else if (btn.dataset.act === 'back') App.back();
          return;
        }
        const fail = e.target.closest('[data-fail]');
        if (fail) { const f = state.failed.find(x => x.sourceName === fail.dataset.fail); if (f) App.alert(f.sourceName, f.message || '搜索失败'); return; }
        const card = e.target.closest('.result-card');
        if (card) {
          const g = resultsEl.__groups && resultsEl.__groups[Number(card.dataset.g)];
          if (!g) return;
          const c = g.candidates[0];
          App.show('bookdetail', {
            sourceId: c.sourceId, bookUrl: c.bookUrl, fallback: c, candidates: g.candidates,
            from: 'search', backParams: params,
          });
        }
      });
      App.$('#btn-go', root).addEventListener('click', doSearch);
      input.addEventListener('keydown', (e) => { if (e.key === 'Enter') doSearch(); });
      setTimeout(() => input.focus(), 30);
      const hasSources = await checkSources();
      if (hasSources) initialEmpty();
    },
  };
})();
