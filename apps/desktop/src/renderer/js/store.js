/* 书城（发现页）+ 书源管理 + 书源编辑 / 三段测试 */
(function () {
  const App = window.App;
  const Pages = App.pages = App.pages || {};

  const HEALTH = {
    ok: { label: '可用', cls: 'ok' }, slow: { label: '偏慢', cls: 'slow' },
    failed: { label: '失败', cls: 'failed' }, unknown: { label: '待检测', cls: 'unknown' },
  };

  async function importSourceDialog() {
    try {
      const res = await App.api('sources.importDialog');
      if (res.cancelled) return;
      const lines = [];
      let any = false;
      for (const o of res.outcomes) {
        if (o.kind === 'plugin') {
          any = any || o.ok;
          lines.push(`${o.fileName}：${o.ok ? `已安装扩展插件「${o.pluginName}」· ${o.message}` : '失败 · ' + (o.message || '')}`);
        } else if (o.kind === 'structured') {
          const oc = o.outcome;
          any = any || oc.addedSources + oc.updatedSources > 0;
          lines.push(`${o.fileName}：${oc.fatal ? oc.fatal : `书源 新增 ${oc.addedSources} / 更新 ${oc.updatedSources} / 跳过 ${oc.skippedSources}；书籍 新增 ${oc.addedBooks} / 已在书架 ${oc.existingBooks} / 跳过 ${oc.skippedBooks}`}`);
          if (oc.messages && oc.messages.length) lines.push('  · ' + oc.messages.slice(0, 4).join('\n  · '));
          if (oc.warnings) lines.push(`  · ${oc.warnings} 处规则提示（不阻断导入，可到书源编辑页测试修正）`);
          if (oc.newSourceIds && oc.newSourceIds.length) App.api('sources.probe', oc.newSourceIds).catch(() => {});
        } else {
          lines.push(`${o.fileName}：${o.message || '导入失败'}`);
        }
      }
      await App.modal({ title: any ? '导入完成' : '未导入任何内容', bodyHtml: `<div class="modal-text">${lines.map(App.esc).join('<br>')}</div>`, width: 540 });
      App.EventBus.emit('data:changed');
      App.refresh();
    } catch (e) { App.toast('导入失败：' + ((e && e.message) || e), 'error'); }
  }

  Pages.store = {
    nav: 'store',
    async render(el, params) {
      let tab = params.tab === 'manage' ? 'manage' : 'store';
      const root = document.createElement('div');
      root.innerHTML = `
        <div class="page-head">
          <div class="page-head-main"><div class="page-title" id="store-title"></div><div class="page-sub" id="store-sub"></div></div>
          <div class="page-actions">
            <button class="icon-btn" data-act="search" title="多源搜索">${App.ic('search', 21)}</button>
            <button class="icon-btn" data-act="import-source" title="导入书源">${App.ic('upload', 21)}</button>
            <button class="icon-btn" data-act="add-source" title="手动新建书源">${App.ic('add', 22)}</button>
          </div>
        </div>
        <div class="seg" style="max-width:320px;margin-bottom:14px" id="store-seg">
          <button class="seg-item" data-tab="store">书城</button>
          <button class="seg-item" data-tab="manage">书源管理</button>
        </div>
        <div id="store-body"></div>`;
      el.appendChild(root);
      const body = App.$('#store-body', root);
      const titleEl = App.$('#store-title', root);
      const subEl = App.$('#store-sub', root);

      let sources = [];
      let storeSources = [];
      let storeState = { srcId: '', cat: '推荐', page: 1, loading: false, books: [], okSources: [], failed: [], queried: 0, loaded: false, error: '' };

      async function loadSources() {
        sources = await App.api('sources.list');
        subEl.textContent = `共 ${sources.length} 个 · 启用 ${sources.filter(s => s.enabled).length} 个`;
      }

      function updateHead() { titleEl.textContent = tab === 'store' ? '书城' : '书源管理'; }

      // ---------- 书城 ----------
      function categoriesForState() {
        if (storeState.srcId) {
          const s = storeSources.find(x => x.id === storeState.srcId);
          return s ? s.categories.map(c => c.title) : [];
        }
        const out = [];
        for (const s of storeSources) for (const c of s.categories) if (!out.includes(c.title)) out.push(c.title);
        return out;
      }

      async function renderStore() {
        body.innerHTML = `<div class="loading-line"><div class="spinner"></div>加载书城…</div>`;
        try { storeSources = await App.api('store.sources'); }
        catch (e) { storeSources = []; }
        storeState = { srcId: '', cat: '推荐', page: 1, loading: false, books: [], okSources: [], failed: [], queried: 0, loaded: false, error: '' };
        drawStoreFrame();
        await loadStore(true);
      }

      function drawStoreFrame() {
        const cats = categoriesForState();
        body.innerHTML = `
          <div class="store-toolbar">
            <div class="chip-row scroll" id="src-chips">
              <button class="chip ${storeState.srcId === '' ? 'on' : ''}" data-src="">全部书源</button>
              ${storeSources.map(s => `<button class="chip ${storeState.srcId === s.id ? 'on' : ''}" data-src="${App.esc(s.id)}">${App.esc(s.name)}</button>`).join('')}
            </div>
            <div class="chip-row scroll" id="cat-chips">
              ${['推荐', ...cats.filter(c => c !== '推荐')].map(c => `<button class="chip ${storeState.cat === c ? 'on' : ''}" data-cat="${App.esc(c)}">${App.esc(c)}</button>`).join('')}
            </div>
          </div>
          <div class="store-status"><span id="store-status">${storeSources.length ? '正在加载…' : ''}</span><button class="link" data-act="more-page" id="btn-more-page" style="display:none">换一批</button></div>
          <div id="store-grid"></div>`;
        drawStoreGrid();
        if (!storeSources.length) {
          App.$('#store-grid', body).innerHTML = `<div class="empty-state">
            <div class="empty-ic">${App.ic('sources', 30)}</div>
            <div class="empty-title">书城暂无内容</div>
            <div class="empty-sub">还没有可用的书源发现页。\n先导入书源，或在书源管理中启用带发现页（exploreUrl）的书源。</div>
            <div class="empty-actions"><button class="btn primary" data-act="import-source">导入书源</button><button class="btn" data-act="search">搜索书籍</button><button class="btn ghost" data-act="go-manage">书源管理</button></div>
          </div>`;
        }
      }

      function drawStoreGrid() {
        const grid = App.$('#store-grid', body);
        const status_ = App.$('#store-status', body);
        const moreBtn = App.$('#btn-more-page', body);
        if (!grid) return;
        if (storeState.loading && !storeState.books.length) {
          grid.innerHTML = `<div class="store-grid">${Array.from({ length: 12 }).map(() => `<div><div class="store-skel"></div><div class="store-name">&nbsp;</div></div>`).join('')}</div>`;
          if (status_) status_.textContent = '正在加载…';
          return;
        }
        if (storeState.error) {
          grid.innerHTML = `<div class="empty-state"><div class="empty-ic">${App.ic('info', 28)}</div><div class="empty-title">书城加载失败</div><div class="empty-sub">${App.esc(storeState.error)}</div><div class="empty-actions"><button class="btn primary" data-act="reload-store">重新加载</button></div></div>`;
          return;
        }
        if (!storeState.books.length) {
          if (storeState.loaded && storeSources.length) {
            grid.innerHTML = `<div class="empty-state"><div class="empty-ic">${App.ic('sources', 28)}</div><div class="empty-title">这个栏目暂时没有书籍</div><div class="empty-sub">${storeState.failed.length ? `${storeState.failed.length} 个书源加载失败，可点状态栏查看原因` : '换个栏目或来源书源试试'}</div><div class="empty-actions"><button class="btn primary" data-act="reload-store">重新加载</button>${storeState.failed.length ? `<button class="btn" data-act="show-failures">查看失败原因</button>` : ''}</div></div>`;
          } else grid.innerHTML = '';
        } else {
          grid.innerHTML = `<div class="store-grid">${storeState.books.map((b, i) => `
            <div class="store-card" data-idx="${i}">
              <div class="cover-wrap">${App.coverHtml({ title: b.name, coverColor: '#4A6C87' }, { fontSize: b.name.length <= 4 ? 16 : 13 })}<span class="badge">${App.esc(b.sourceName || '书源')}</span></div>
              <div class="store-name clamp2">${App.esc(b.name)}</div>
              <div class="store-author ellipsis">${App.esc(b.author || '佚名')}</div>
            </div>`).join('')}</div>`;
          // 异步加载远程封面
          grid.querySelectorAll('.store-card').forEach(card => {
            const b = storeState.books[Number(card.dataset.idx)];
            if (b && b.coverUrl) hydrateCover(card.querySelector('.cover-wrap'), b.coverUrl, b.bookUrl || b.sourceId);
          });
        }
        if (status_) {
          if (storeState.loading) status_.textContent = '正在加载…';
          else if (storeState.books.length) status_.textContent = `汇聚 ${storeState.okSources.length} 个书源 · ${storeState.cat} · ${storeState.books.length} 本`;
          else status_.textContent = storeState.loaded ? `汇聚 0 个书源 · ${storeState.cat}` : '';
        }
        if (moreBtn) moreBtn.style.display = storeState.books.length ? '' : 'none';
      }

      async function hydrateCover(wrap, url, referer) {
        try {
          const data = await App.api('covers.get', url, referer && /^https?:/.test(referer) ? referer : undefined);
          if (!data) return;
          const img = document.createElement('img');
          img.className = 'cover-img'; img.src = data; img.alt = '';
          img.onerror = () => img.remove();
          wrap.appendChild(img);
        } catch (_) { /* 占位封面保持 */ }
      }

      async function loadStore(reset) {
        if (storeState.loading) return;
        if (!storeSources.length) { storeState.loaded = true; drawStoreGrid(); return; }
        if (reset) { storeState.page = 1; storeState.books = []; storeState.error = ''; }
        storeState.loading = true; storeState.loaded = false;
        drawStoreGrid();
        try {
          const catTitle = storeState.cat === '推荐' ? '' : storeState.cat;
          const res = await App.api('store.load', { sourceId: storeState.srcId, categoryTitle: catTitle, page: storeState.page });
          if (reset) { storeState.books = res.books; storeState.okSources = res.okSources; storeState.failed = res.failed; storeState.queried = res.sourcesQueried; }
          else {
            const seen = new Set(storeState.books.map(b => b.name + '|' + b.sourceId));
            for (const b of res.books) if (!seen.has(b.name + '|' + b.sourceId)) { seen.add(b.name + '|' + b.sourceId); storeState.books.push(b); }
            storeState.okSources = Array.from(new Set([...storeState.okSources, ...res.okSources]));
            storeState.failed = res.failed; storeState.queried = res.sourcesQueried;
          }
        } catch (e) { storeState.error = (e && e.message) || '加载失败'; }
        storeState.loading = false; storeState.loaded = true;
        drawStoreGrid();
      }

      function showFailures() {
        const f = storeState.failed || [];
        App.modal({
          title: `${f.length} 个书源加载失败`, width: 520,
          bodyHtml: f.map(x => `<div class="test-stage fail" style="display:block"><div class="test-stage-title">${App.esc(x.sourceName)}</div><div class="test-stage-body">${App.esc(x.message || '')}</div></div>`).join('') || '<div class="modal-text">没有失败记录</div>',
        });
      }

      // ---------- 书源管理 ----------
      function renderManage() {
        body.innerHTML = `
          <div class="banner" style="margin-bottom:14px">${App.ic('shield', 16)}<div>本应用不内置、不推荐任何书源；规则由你自行导入与维护，网络请求只发往你配置的域名。点击状态标签可运行三段测试（搜索 → 目录 → 正文）。</div></div>
          <div id="source-list"></div>`;
        drawSourceList();
      }

      function healthChip(s) {
        const h = HEALTH[s.health] || HEALTH.unknown;
        const extra = s.health === 'unknown' ? '' : (s.p75Ms ? ` · ${(s.p75Ms / 1000).toFixed(1)}s` : '');
        return `<span class="health ${h.cls}" data-health="${App.esc(s.id)}" title="点击运行三段测试">${App.esc(h.label + extra)}</span>`;
      }

      function drawSourceList() {
        const listEl = App.$('#source-list', body);
        if (!listEl) return;
        if (!sources.length) {
          listEl.innerHTML = `<div class="empty-state">
            <div class="empty-ic">${App.ic('sources', 30)}</div>
            <div class="empty-title">还没有书源</div>
            <div class="empty-sub">点击「导入书源」选择本地 .json / .txt / .zip 书源文件\n导入后自动检测书源状态；文件内含书籍时会自动上架\n找书：点右上角搜索，或书源菜单「用此书源搜索书籍」</div>
            <div class="empty-actions"><button class="btn primary" data-act="import-source">导入书源</button><button class="btn" data-act="add-source">手动新建</button></div>
          </div>`;
          return;
        }
        listEl.innerHTML = sources.map(s => {
          const groups = String(s.groupName || '').split(/[,，]/).map(x => x.trim()).filter(Boolean);
          const disabledByPlugin = s.sourcePluginEnabled === false;
          return `<div class="source-card" data-source="${App.esc(s.id)}">
            <div class="source-head">
              <div class="row-icon ${s.enabled && !disabledByPlugin ? 'brand' : ''}">${App.ic('sources', 18)}</div>
              <div class="grow"><div class="source-name ellipsis">${App.esc(s.name)}</div><div class="source-url ellipsis">${App.esc(s.url)}</div></div>
              <button class="switch ${s.enabled ? 'on' : ''}" data-toggle="${App.esc(s.id)}" title="${s.enabled ? '已启用' : '已停用'}"></button>
              <button class="icon-btn sm" data-menu="${App.esc(s.id)}" title="更多">${App.ic('more', 18)}</button>
            </div>
            <div class="source-meta">
              ${healthChip(s)}
              ${groups.map(g => `<span class="badge gray">${App.esc(g)}</span>`).join('')}
              ${s.enabledExplore ? '<span class="badge">含发现页</span>' : ''}
              ${!s.enabled ? '<span class="badge gray">已停用</span>' : ''}
              ${disabledByPlugin ? '<span class="badge warn">所属书源插件已停用</span>' : ''}
              ${s.lastCheckAt ? `<span class="muted" style="font-size:11.5px">最近检测 ${App.fmtTime(s.lastCheckAt)}</span>` : ''}
            </div>
          </div>`;
        }).join('');
      }

      function sourceMenu(anchor, id, x, y) {
        const s = sources.find(v => v.id === id);
        if (!s) return;
        const items = [
          { label: '用此书源搜索书籍', icon: 'search', onClick: () => App.show('search', { sourceId: id, sourceName: s.name, from: 'store' }) },
          { label: '三段测试', icon: 'shield', onClick: () => openEdit(s, { autoTest: true }) },
          { label: '编辑书源', icon: 'edit', onClick: () => openEdit(s, {}) },
          { label: '复制书源 JSON', icon: 'copy', onClick: async () => { await App.api('app.clipboardWrite', s.json); App.toast('已复制书源 JSON'); } },
          { sep: true },
          { label: '删除书源', icon: 'delete', danger: true, onClick: async () => {
            const ok = await App.confirm({ title: `删除书源「${s.name}」？`, message: '已加入书架的书源书籍仍会保留，但未缓存的章节将无法继续加载。', okText: '删除', danger: true });
            if (!ok) return;
            await App.api('sources.delete', id);
            App.toast(`已删除书源「${s.name}」`);
            await refreshManage();
          } },
        ];
        const r = anchor ? anchor.getBoundingClientRect() : null;
        App.ctxMenu(x != null ? x : (r ? r.left - 140 : 100), y != null ? y : (r ? r.bottom + 4 : 100), items);
      }

      function openEdit(s, opts) {
        App.show('sourceedit', Object.assign({ source: s, from: 'store' }, opts || {}));
      }

      async function refreshManage() {
        await loadSources();
        drawSourceList();
      }

      // ---------- 事件 ----------
      root.addEventListener('click', async (e) => {
        const segBtn = e.target.closest('[data-tab]');
        if (segBtn) {
          tab = segBtn.dataset.tab;
          App.state.current.params.tab = tab;
          renderTab();
          return;
        }
        const act0 = e.target.closest('[data-act]');
        if (act0) {
          const a = act0.dataset.act;
          if (a === 'search') { App.show('search', { from: tab === 'manage' ? 'store' : 'store' }); return; }
          if (a === 'import-source') { await importSourceDialog(); return; }
          if (a === 'add-source') { App.show('sourceedit', { source: null, from: 'store' }); return; }
          if (a === 'go-manage') { tab = 'manage'; App.state.current.params.tab = 'manage'; renderTab(); return; }
          if (a === 'reload-store') { loadStore(true); return; }
          if (a === 'more-page') { if (!storeState.loading) { storeState.page++; loadStore(false); } return; }
          if (a === 'show-failures') { showFailures(); return; }
        }
        if (tab === 'store') {
          const srcBtn = e.target.closest('[data-src]');
          if (srcBtn && srcBtn.id !== undefined && body.contains(srcBtn)) {
            const id = srcBtn.dataset.src;
            if (id !== storeState.srcId) {
              storeState.srcId = id;
              const cats = categoriesForState();
              storeState.cat = cats.includes('推荐') || !id ? '推荐' : ((storeSources.find(x => x.id === id)?.categories[0]?.title) || '推荐');
              drawStoreFrame(); loadStore(true);
            }
            return;
          }
          const catBtn = e.target.closest('[data-cat]');
          if (catBtn) {
            const c = catBtn.dataset.cat;
            if (c !== storeState.cat) {
              storeState.cat = c;
              drawStoreFrame(); loadStore(true);
            }
            return;
          }
          const card = e.target.closest('.store-card');
          if (card) {
            const b = storeState.books[Number(card.dataset.idx)];
            if (b) App.show('bookdetail', { sourceId: b.sourceId, bookUrl: b.bookUrl, fallback: b, from: 'store' });
            return;
          }
          const st = e.target.closest('#store-status');
          if (st && storeState.failed.length) showFailures();
        } else {
          const toggle = e.target.closest('[data-toggle]');
          if (toggle) {
            const id = toggle.dataset.toggle;
            const s = sources.find(v => v.id === id);
            if (!s) return;
            const next = !s.enabled;
            await App.api('sources.setEnabled', id, next);
            s.enabled = next;
            App.toast(next ? `已启用「${s.name}」` : `已停用「${s.name}」`);
            drawSourceList();
            loadSources();
            return;
          }
          const h = e.target.closest('[data-health]');
          if (h) { const s = sources.find(v => v.id === h.dataset.health); if (s) openEdit(s, { autoTest: true }); return; }
          const menuBtn = e.target.closest('[data-menu]');
          if (menuBtn) { sourceMenu(menuBtn, menuBtn.dataset.menu); return; }
          const card = e.target.closest('.source-card');
          if (card && !e.target.closest('button')) { const s = sources.find(v => v.id === card.dataset.source); if (s) openEdit(s, {}); }
        }
      });
      root.addEventListener('contextmenu', (e) => {
        if (tab !== 'manage') return;
        const card = e.target.closest('.source-card');
        if (!card) return;
        e.preventDefault();
        sourceMenu(card, card.dataset.source, e.clientX, e.clientY);
      });

      const offHealth = App.api && window.api.on('sources:health', (ev) => {
        const s = sources.find(v => v.id === ev.id);
        if (s) { s.health = ev.health; if (ev.ms) s.p75Ms = ev.ms; if (tab === 'manage') drawSourceList(); }
      });
      const offData = App.EventBus.on('data:changed', async () => { await loadSources(); if (tab === 'manage') drawSourceList(); });
      el.__cleanup = () => { offHealth && offHealth(); offData(); };

      function renderTab() {
        updateHead();
        root.querySelectorAll('.seg-item').forEach(b => b.classList.toggle('on', b.dataset.tab === tab));
        if (tab === 'store') { renderStore(); } else { renderManage(); }
      }

      await loadSources();
      renderTab();
    },
  };

  // =====================================================================
  // 书源编辑 / 新建 / 三段测试
  // =====================================================================
  const FIELD_DEFS = {
    ruleSearch: [['bookList', '列表 bookList'], ['name', '书名 name'], ['author', '作者 author'], ['kind', '分类 kind'], ['wordCount', '字数 wordCount'], ['lastChapter', '最新章节 lastChapter'], ['intro', '简介 intro'], ['coverUrl', '封面 coverUrl'], ['bookUrl', '书籍地址 bookUrl']],
    ruleExplore: [['bookList', '列表 bookList'], ['name', '书名 name'], ['author', '作者 author'], ['kind', '分类 kind'], ['wordCount', '字数 wordCount'], ['lastChapter', '最新章节 lastChapter'], ['intro', '简介 intro'], ['coverUrl', '封面 coverUrl'], ['bookUrl', '书籍地址 bookUrl']],
    ruleBookInfo: [['init', '预处理 init'], ['name', '书名 name'], ['author', '作者 author'], ['kind', '分类 kind'], ['wordCount', '字数 wordCount'], ['lastChapter', '最新章节 lastChapter'], ['intro', '简介 intro'], ['coverUrl', '封面 coverUrl'], ['tocUrl', '目录地址 tocUrl']],
    ruleToc: [['chapterList', '章节列表 chapterList'], ['chapterName', '章节名 chapterName'], ['chapterUrl', '章节地址 chapterUrl'], ['nextTocUrl', '下一页 nextTocUrl']],
    ruleContent: [['content', '正文 content'], ['title', '标题 title'], ['nextContentUrl', '下一页 nextContentUrl'], ['sourceRegex', '正文正则 sourceRegex'], ['replaceRegex', '替换规则 replaceRegex']],
  };

  function emptySource() {
    return {
      url: '', name: '', group: '', comment: '', enabled: true, enabledExplore: false, weight: 0, header: '',
      searchUrl: '', exploreUrl: '', jsLib: '',
      ruleSearch: { bookList: '', name: '', author: '', kind: '', wordCount: '', lastChapter: '', intro: '', coverUrl: '', bookUrl: '' },
      ruleExplore: { bookList: '', name: '', author: '', kind: '', wordCount: '', lastChapter: '', intro: '', coverUrl: '', bookUrl: '' },
      ruleBookInfo: { init: '', name: '', author: '', kind: '', wordCount: '', lastChapter: '', intro: '', coverUrl: '', tocUrl: '' },
      ruleToc: { chapterList: '', chapterName: '', chapterUrl: '', nextTocUrl: '' },
      ruleContent: { content: '', title: '', nextContentUrl: '', webJs: '', sourceRegex: '', replaceRegex: '' },
      concurrentRate: '', respondTime: 15000,
    };
  }

  function ruleSection(key, title) {
    return `<div class="edit-section"><div class="edit-section-title">${App.esc(title)}</div>
      <div class="form-grid">${FIELD_DEFS[key].map(([f, label]) => `<div class="field"><div class="field-label">${App.esc(label)}</div><input class="input mono" data-rule="${key}.${f}"></div>`).join('')}</div></div>`;
  }

  Pages.sourceedit = {
    nav: 'store',
    async render(el, params) {
      const isNew = !params.source;
      let model = params.source ? JSON.parse(JSON.stringify(params.source)) : emptySource();
      if (!model.ruleExplore) model.ruleExplore = emptySource().ruleExplore;
      if (!model.ruleBookInfo) model.ruleBookInfo = emptySource().ruleBookInfo;
      model.ruleSearch = Object.assign(emptySource().ruleSearch, model.ruleSearch || {});
      model.ruleExplore = Object.assign(emptySource().ruleExplore, model.ruleExplore || {});
      model.ruleBookInfo = Object.assign(emptySource().ruleBookInfo, model.ruleBookInfo || {});
      model.ruleToc = Object.assign(emptySource().ruleToc, model.ruleToc || {});
      model.ruleContent = Object.assign(emptySource().ruleContent, model.ruleContent || {});
      let testResult = null; let testing = false;

      const root = document.createElement('div');
      root.innerHTML = `
        <div class="page-head">
          <button class="icon-btn head-back" data-act="back">${App.ic('back', 22)}</button>
          <div class="page-head-main"><div class="page-title">${isNew ? '新建书源' : '编辑书源'}</div><div class="page-sub">${isNew ? '填写站点地址与解析规则；保存后自动检测可用性' : App.esc(model.name || model.url || '')}</div></div>
          <div class="page-actions">
            <button class="btn ghost" data-act="test-top">运行三段测试</button>
            <button class="btn primary" data-act="save">保存</button>
          </div>
        </div>
        <div id="edit-issues"></div>
        <div class="edit-section">
          <div class="edit-section-title">基本信息</div>
          <div class="form-grid">
            <div class="field"><div class="field-label">书源名称 bookSourceName</div><input class="input" data-basic="name" placeholder="例如：我的书源"></div>
            <div class="field"><div class="field-label">书源地址 bookSourceUrl（唯一标识，通常填站点首页）</div><input class="input mono" data-basic="url" placeholder="https://example.com"></div>
            <div class="field"><div class="field-label">分组 bookSourceGroup（逗号分隔）</div><input class="input" data-basic="group" placeholder="自定义"></div>
            <div class="field"><div class="field-label">超时 respondTime（毫秒，3000–60000）</div><input class="input mono" data-basic="respondTime" placeholder="15000"></div>
            <div class="field full"><div class="field-label">搜索地址 searchUrl（支持 {{key}} 关键词、{{page}} 页码、{{'base64' 等 JS 片段}}）</div><textarea class="textarea" rows="2" data-basic="searchUrl" placeholder="/search.php?q={{key}}&page={{page}}"></textarea></div>
            <div class="field full"><div class="field-label">发现地址 exploreUrl（栏目文本行「分类::地址」或 JSON 数组，可留空）</div><textarea class="textarea" rows="3" data-basic="exploreUrl" placeholder="推荐::/rank/{{page}}&#10;玄幻::/category/1/{{page}}"></textarea></div>
            <div class="field"><div class="field-label">请求头 header（JSON 对象，可留空）</div><textarea class="textarea" rows="3" data-basic="header" placeholder='{"User-Agent":"..."}'></textarea></div>
            <div class="field"><div class="field-label">JS 库 jsLib（可选，书源公共函数）</div><textarea class="textarea" rows="3" data-basic="jsLib" placeholder="function getHeaderMap(){...}"></textarea></div>
          </div>
        </div>
        ${ruleSection('ruleSearch', '搜索规则 ruleSearch')}
        ${ruleSection('ruleExplore', '发现规则 ruleExplore（留空时回退到搜索规则）')}
        ${ruleSection('ruleBookInfo', '书籍详情 ruleBookInfo（留空时使用搜索结果信息）')}
        ${ruleSection('ruleToc', '目录规则 ruleToc')}
        ${ruleSection('ruleContent', '正文规则 ruleContent')}
        <div class="edit-section" id="test-panel">
          <div class="edit-section-title">三段测试 <span class="muted">搜索 → 目录 → 正文</span></div>
          <div class="form-grid">
            <div class="field"><div class="field-label">搜索关键词</div><input class="input" id="test-keyword" placeholder="测试" value="${App.esc(params.keyword || '测试')}"></div>
            <div class="field"><div class="field-label">书籍地址（可留空，先用搜索命中）</div><input class="input mono" id="test-book-url" placeholder="https://…/book/1"></div>
            <div class="field full"><div class="field-label">章节地址（可留空，先用目录命中）</div><input class="input mono" id="test-chapter-url" placeholder="https://…/read/1"></div>
          </div>
          <div class="flex items-center gap8 mt8"><button class="btn primary sm" data-act="test">运行三段测试</button><span class="muted" style="font-size:12px">测试不会保存修改；只请求书源规则中填写的地址</span></div>
          <div id="test-result" class="mt12"></div>
        </div>
        <div class="edit-section">
          <div class="edit-section-title">规则语法说明 <span class="muted">兼容开源阅读（Legado）书源</span></div>
          <div class="field-hint" style="margin-top:0;line-height:1.8">
            · CSS / 默认规则：<span class="mono">class.book-list@class.book-item</span>、<span class="mono">tag.a.0@text</span>、<span class="mono">tag.a@href</span>、索引 <span class="mono">.0</span> / <span class="mono">.-1</span>、排除 <span class="mono">!0</span>、<span class="mono">children</span>、<span class="mono">text.关键词</span><br>
            · CSS 显式写法：<span class="mono">@css:#content p@text</span>、<span class="mono">@css:.cover@src</span>；XPath 基础子集：<span class="mono">//div[@class="row"]/a/@href</span><br>
            · JSON 接口：<span class="mono">$.data.list[*]</span>、<span class="mono">json:$.name</span>；替换：<span class="mono">##正则##替换</span>；备选 <span class="mono">||</span>；合并 <span class="mono">&amp;&amp;</span>；模板 <span class="mono">{{key}}</span><br>
            · JS：<span class="mono">&lt;js&gt;…&lt;/js&gt;</span> / <span class="mono">@js:…</span>，可用 result / src / baseUrl / baseUrl / java.ajax / java.md5Encode / org.jsoup.Jsoup；依赖 webView、Packages.* 高级接口的规则不支持
          </div>
        </div>
        <div class="edit-section">
          <details><summary class="edit-section-title" style="cursor:pointer;margin:0">原始 JSON（高级）</summary>
            <textarea class="textarea mt12" id="raw-json" rows="12" spellcheck="false"></textarea>
            <div class="mt8"><button class="btn sm" data-act="apply-json">从 JSON 应用</button></div>
          </details>
        </div>`;
      el.appendChild(root);

      function fillForm() {
        root.querySelectorAll('[data-basic]').forEach(inp => {
          const k = inp.dataset.basic;
          inp.value = model[k] == null ? '' : model[k];
        });
        root.querySelectorAll('[data-rule]').forEach(inp => {
          const [sec, f] = inp.dataset.rule.split('.');
          inp.value = (model[sec] && model[sec][f]) || '';
        });
        App.$('#raw-json', root).value = JSON.stringify(toJson(model), null, 2);
      }
      function collect() {
        root.querySelectorAll('[data-basic]').forEach(inp => {
          const k = inp.dataset.basic;
          model[k] = k === 'respondTime' ? (parseInt(inp.value, 10) || 15000) : inp.value.trim();
        });
        root.querySelectorAll('[data-rule]').forEach(inp => {
          const [sec, f] = inp.dataset.rule.split('.');
          model[sec][f] = inp.value.trim();
        });
        return model;
      }
      function toJson(m) {
        return {
          bookSourceUrl: m.url, bookSourceName: m.name, bookSourceGroup: m.group, bookSourceComment: m.comment || '',
          enabled: m.enabled !== false, enabledExplore: !!m.enabledExplore, weight: m.weight || 0,
          header: m.header || '', searchUrl: m.searchUrl || '', exploreUrl: m.exploreUrl || '', jsLib: m.jsLib || '',
          ruleSearch: m.ruleSearch, ruleExplore: m.ruleExplore, ruleBookInfo: m.ruleBookInfo, ruleToc: m.ruleToc, ruleContent: m.ruleContent,
          concurrentRate: m.concurrentRate || '', respondTime: m.respondTime || 15000,
        };
      }

      function drawTest() {
        const box = App.$('#test-result', root);
        if (testing) { box.innerHTML = `<div class="loading-line"><div class="spinner"></div>正在测试（搜索 → 目录 → 正文）…</div>`; return; }
        if (!testResult) { box.innerHTML = ''; return; }
        box.innerHTML = testResult.map(st => `
          <div class="test-stage ${st.ok ? 'ok' : 'fail'}">
            <div class="flex items-center gap8" style="min-width:132px"><span class="badge ${st.ok ? 'success' : 'danger'}">${st.ok ? '通过' : '失败'}</span></div>
            <div class="grow"><div class="test-stage-title">${App.esc(st.title)} <span class="muted" style="font-weight:400">· ${st.ms}ms${st.hits ? ' · 命中 ' + st.hits : ''}</span></div>
              ${st.error ? `<div class="test-stage-body">${App.esc(st.error)}</div>` : (st.snippet ? `<div class="test-stage-body">${App.esc(st.snippet)}</div>` : '')}
            </div>
          </div>`).join('');
      }

      async function runTest() {
        collect();
        if (!model.url) { App.toast('请先填写书源地址 bookSourceUrl', 'error'); return; }
        if (!model.searchUrl) { App.toast('请先填写搜索地址 searchUrl', 'error'); return; }
        testing = true; testResult = null; drawTest();
        try {
          testResult = await App.api('sources.test', toJson(model), {
            keyword: App.$('#test-keyword', root).value || '测试',
            bookUrl: App.$('#test-book-url', root).value.trim(), chapterUrl: App.$('#test-chapter-url', root).value.trim(),
          });
          const allOk = testResult.every(s => s.ok);
          if (allOk) App.toast('三段测试全部通过');
        } catch (e) { testResult = [{ title: '测试异常', ok: false, ms: 0, hits: 0, snippet: '', error: (e && e.message) || '测试失败' }]; }
        testing = false; drawTest();
        App.$('#test-panel', root).scrollIntoView({ behavior: 'smooth', block: 'start' });
      }

      async function save() {
        collect();
        if (!model.url) { App.toast('书源地址 bookSourceUrl 不能为空', 'error'); return; }
        try {
          const res = await App.api('sources.save', toJson(model));
          if (!res.ok) {
            const issues = (res.issues || []).filter(i => i.fatal).map(i => `· ${i.message}`).join('\n');
            await App.alert('无法保存', (res.message || '保存失败') + (issues ? '\n' + issues : ''));
            return;
          }
          App.toast(res.created ? '书源已保存，正在检测状态…' : '书源已保存');
          if (res.created) App.api('sources.probe', [res.id]).catch(() => {});
          App.EventBus.emit('data:changed');
          App.back('store', { tab: 'manage' });
        } catch (e) { App.toast('保存失败：' + ((e && e.message) || e), 'error'); }
      }

      root.addEventListener('click', (e) => {
        const btn = e.target.closest('[data-act]');
        if (!btn) return;
        const a = btn.dataset.act;
        if (a === 'back') { App.back('store', { tab: 'manage' }); }
        else if (a === 'test' || a === 'test-top') { runTest(); }
        else if (a === 'save') { save(); }
        else if (a === 'apply-json') {
          try {
            const obj = JSON.parse(App.$('#raw-json', root).value);
            const fill = (dst, src) => { for (const k of Object.keys(dst)) if (src && typeof dst[k] === 'object') fill(dst[k], src[k]); else if (src && src[k] !== undefined && src[k] !== null) dst[k] = Array.isArray(src[k]) ? src[k].join(',') : String(src[k]); };
            const fresh = emptySource(); fill(fresh, obj);
            model = fresh; fillForm(); App.toast('已从 JSON 应用到表单');
          } catch (err) { App.toast('JSON 解析失败：' + err.message, 'error'); }
        }
      });

      fillForm();
      if (params.autoTest) setTimeout(() => runTest(), 60);
    },
  };
})();
