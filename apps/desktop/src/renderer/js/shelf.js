/* 书架：继续阅读、网格 / 列表、筛选、排序、置顶、书籍信息、右键菜单 */
(function () {
  const App = window.App;
  const Pages = App.pages = App.pages || {};

  const SORTS = [
    { key: 'recent', label: '最近阅读' }, { key: 'added', label: '最近添加' },
    { key: 'title', label: '书名' }, { key: 'words', label: '字数' },
  ];
  const sortLabel = (k) => (SORTS.find(s => s.key === k) || SORTS[0]).label;

  function sortBooks(list, sort) {
    const arr = [...list];
    const cmp = {
      recent: (a, b) => (b.lastReadAt || 0) - (a.lastReadAt || 0),
      added: (a, b) => (b.addedAt || 0) - (a.addedAt || 0),
      title: (a, b) => String(a.title).localeCompare(String(b.title), 'zh-Hans-CN'),
      words: (a, b) => (b.wordCount || 0) - (a.wordCount || 0),
    }[sort] || ((a, b) => 0);
    return arr.sort((a, b) => (Number(!!b.isTop) - Number(!!a.isTop)) || cmp(a, b));
  }

  function coverHtml(book, opts) {
    const cloned = Object.assign({}, book, { title: (book.title || '未命名').replace(/(（副本）|\(副本\))$/, '') });
    return App.coverHtml(cloned, opts);
  }

  Pages.shelf = {
    nav: 'shelf',
    async render(el) {
      const prefs = await App.refreshPrefs();
      let books = await App.api('shelf.list');
      let filter = prefs.shelfFilter || 'all';
      let sort = prefs.shelfSort || 'recent';
      let mode = prefs.shelfMode || 'grid';

      const root = document.createElement('div');
      root.innerHTML = `
        <div class="page-head">
          <div class="page-head-main"><div class="page-title">书架</div><div class="page-sub" id="shelf-sub"></div></div>
          <div class="page-actions">
            <button class="icon-btn" data-act="search" title="搜索书籍 (Ctrl+K)">${App.ic('search', 21)}</button>
            <button class="icon-btn" data-act="mode" id="btn-mode" title="切换网格 / 列表"></button>
            <button class="icon-btn" data-act="sort" title="排序">${App.ic('sort', 21)}</button>
            <button class="btn sm ghost" data-act="import-center" style="margin-left:6px">导入</button>
          </div>
        </div>
        <div id="shelf-body"></div>`;
      el.appendChild(root);
      const body = App.$('#shelf-body', root);
      const sub = App.$('#shelf-sub', root);
      const modeBtn = App.$('#btn-mode', root);

      function updateSub() {
        const local = books.filter(b => b.type === 'local').length;
        const src = books.filter(b => b.type === 'source').length;
        sub.textContent = `共 ${books.length} 本 · 本地 ${local} · 书源 ${src}`;
      }
      function setModeIcon() { modeBtn.innerHTML = App.ic(mode === 'grid' ? 'list' : 'grid', 21); }

      function renderBody() {
        updateSub(); setModeIcon();
        let list = books.filter(b => filter === 'all' || b.type === filter);
        list = sortBooks(list, sort);
        if (!books.length) { body.innerHTML = emptyAll(); return; }
        if (!list.length) { body.innerHTML = emptyFiltered(); return; }

        const recent = sortBooks(books.filter(b => (b.lastReadAt || 0) > 0 && (b.percent || 0) > 0), 'recent')[0];
        let html = '';
        html += `<div class="filter-bar">
          <div class="chip-row">
            ${[['all', '全部'], ['local', '本地'], ['source', '书源']].map(([k, l]) => `<button class="chip ${filter === k ? 'on' : ''}" data-filter="${k}">${l}</button>`).join('')}
          </div>
          <div class="grow"></div>
          <button class="chip plain" data-act="sort">${App.esc(sortLabel(sort))} ${App.ic('chevron', 13)}</button>
        </div>`;
        if (recent && filter !== 'source') {
          const pct = Math.round(Math.max(0, Math.min(1, recent.percent || 0)) * 100);
          const chName = recent.lastChapter || (recent.currentChapterIdx ? `第 ${recent.currentChapterIdx + 1} 章` : '');
          html += `<div class="section-label"><span class="grow">继续阅读</span></div>
          <div class="continue-card" data-open="${recent.bookId}">
            <div class="continue-cover cover-wrap">${coverHtml(recent, { fontSize: 12 })}</div>
            <div class="continue-info">
              <div class="continue-title ellipsis">${App.esc(recent.title)}</div>
              <div class="continue-sub ellipsis">${recent.author ? App.esc(recent.author) + ' · ' : ''}${App.esc(chName || '尚未开始')}</div>
              <div class="continue-meta"><div class="progress"><i style="width:${pct}%"></i></div><span class="continue-pct">${pct}%</span><span class="continue-go">继续阅读 ${App.ic('chevron', 14)}</span></div>
            </div>
          </div>`;
        }
        html += `<div class="section-label"><span class="grow">${filter === 'all' ? '全部书籍' : filter === 'local' ? '本地书籍' : '书源书籍'} · 按${sortLabel(sort)}</span><span>${list.length} 本</span></div>`;
        if (mode === 'grid') {
          html += `<div class="shelf-grid">${list.map(b => {
            const pct = Math.round(Math.max(0, Math.min(1, b.percent || 0)) * 100);
            return `<div class="book-card" data-book="${b.bookId}" title="${App.esc(b.title)}">
              <div class="cover-wrap">${coverHtml(b)}<span class="badge">${b.type === 'local' ? '本地' : '书源'}</span>
                <button class="book-more" data-more="${b.bookId}" title="更多">${App.ic('more', 16)}</button></div>
              <div class="book-title clamp2">${b.isTop ? `<span class="pin">置顶 · </span>` : ''}${App.esc(b.title)}</div>
              <div class="book-meta"><span class="ellipsis">${App.esc(b.author || (b.type === 'source' ? (b.sourceName || '书源') : '未知作者'))}</span></div>
              <div class="progress"><i style="width:${pct}%"></i></div>
            </div>`;
          }).join('')}</div>`;
        } else {
          html += `<div class="shelf-list">${list.map(b => {
            const pct = Math.round(Math.max(0, Math.min(1, b.percent || 0)) * 100);
            const subline = b.type === 'source'
              ? `${b.author || '佚名'} · ${b.sourceName || '书源'}${b.boundSources.length > 1 ? ` · ${b.boundSources.length} 源` : ''} · 已读 ${pct}%`
              : `${b.author || '未知作者'} · ${b.chapterCount} 章 · 已读 ${pct}%`;
            return `<div class="shelf-row" data-book="${b.bookId}">
              <div class="cover-wrap">${coverHtml(b, { fontSize: 9 })}</div>
              <div class="shelf-row-main">
                <div class="shelf-row-title"><span class="ellipsis">${App.esc(b.title)}</span><span class="badge ${b.type === 'local' ? 'local' : 'source'}">${b.type === 'local' ? '本地' : '书源'}</span>${b.isTop ? '<span class="badge gray">置顶</span>' : ''}</div>
                <div class="shelf-row-sub ellipsis">${App.esc(subline)}</div>
                <div class="shelf-row-progress"><div class="progress"><i style="width:${pct}%"></i></div><span class="continue-pct">${pct}%</span></div>
              </div>
              <button class="icon-btn sm" data-more="${b.bookId}" title="更多">${App.ic('more', 18)}</button>
            </div>`;
          }).join('')}</div>`;
        }
        body.innerHTML = html;
      }

      function emptyAll() {
        return `<div class="empty-state">
          <div class="empty-ic">${App.ic('shelf', 32)}</div>
          <div class="empty-title">书架空空如也</div>
          <div class="empty-sub">导入 TXT / EPUB 电子书或书源 JSON，也可去书城搜索添加</div>
          <div class="empty-actions">
            <button class="btn primary" data-act="import">导入书籍 / 书源</button>
            <button class="btn" data-act="goto-manage">配置书源</button>
            <button class="btn ghost" data-act="search">搜索书籍</button>
          </div></div>`;
      }
      function emptyFiltered() {
        if (filter === 'source') {
          const hasSources = books.some(b => b.type === 'local') || true;
          return `<div class="empty-state"><div class="empty-ic">${App.ic('sources', 30)}</div>
            <div class="empty-title">还没有书源书籍</div>
            <div class="empty-sub">书源只是搜索规则，需搜索书名后加入书架</div>
            <div class="empty-actions"><button class="btn primary" data-act="search">搜索书籍</button><button class="btn" data-act="goto-manage">管理书源</button></div></div>`;
        }
        return `<div class="empty-state"><div class="empty-ic">${App.ic('file', 30)}</div>
          <div class="empty-title">还没有本地书籍</div>
          <div class="empty-sub">导入 TXT / EPUB 文件，离线可读</div>
          <div class="empty-actions"><button class="btn primary" data-act="import-local">导入本地书籍</button><button class="btn" data-act="search">去搜索书籍</button></div></div>`;
      }

      async function openMenu(anchor, bookId, x, y) {
        const b = books.find(x => x.bookId === bookId);
        if (!b) return;
        const items = [
          { label: (b.percent || 0) > 0 ? '继续阅读' : '开始阅读', icon: 'play', onClick: () => openReader(bookId) },
          { label: b.isTop ? '取消置顶' : '置顶', icon: 'sort', onClick: async () => { await App.api('shelf.setTop', bookId, !b.isTop); await reload(); } },
          { label: '书籍信息', icon: 'edit', onClick: () => showBookInfo(bookId) },
        ];
        if (b.type === 'source') {
          items.push('sep');
          if (b.boundSources.length > 1) items.push({ label: `切换书源（${b.boundSources.length} 个）`, icon: 'sources', onClick: () => switchSourceDialog(bookId) });
          items.push({ label: '刷新目录', icon: 'refresh', onClick: async () => {
            try { App.toast('正在刷新目录…'); const r = await App.api('reader.refreshToc', bookId); App.toast(`目录已更新 · ${r.count} 章`); await reload(); }
            catch (e) { App.toast(e.message || '刷新失败', 'error'); }
          } });
          if (b.chapterCount > 0) items.push({ label: '清除章节缓存', icon: 'clean', onClick: async () => { const n = await App.api('book.clearCache', bookId); App.toast(`已清除缓存 ${App.humanSize(n)}`); await reload(); } });
        }
        items.push('sep');
        items.push({ label: '从书架移除', icon: 'delete', danger: true, onClick: () => removeBook(b) });
        const rect = anchor ? anchor.getBoundingClientRect() : null;
        App.ctxMenu(x != null ? x : (rect ? rect.left : 100), y != null ? y : (rect ? rect.bottom + 4 : 100), items);
      }

      async function reload() {
        books = await App.api('shelf.list');
        renderBody();
      }

      async function removeBook(b) {
        const ok = await App.confirm({ title: `删除《${b.title}》？`, message: '阅读进度、标注笔记将一并删除。' + (b.type === 'local' ? '原文件副本也会从应用数据中移除（不会删除你最初导入的文件）。' : ''), okText: '删除', danger: true });
        if (!ok) return;
        await App.api('shelf.remove', b.bookId);
        App.toast(`已移除《${b.title}》`);
        await reload();
      }

      function openReader(bookId) { App.reader.open(bookId); }

      async function switchSourceDialog(bookId) {
        const data = await App.api('book.get', bookId);
        if (!data) return;
        const b = data.book;
        const bindings = b.boundSources || [];
        const body = App.h(`<div>${bindings.map(bs => `
          <div class="row" data-sid="${App.esc(bs.sourceId)}" style="border-radius:12px;background:${bs.active ? 'var(--brand-tint)' : 'var(--sunken)'};margin-bottom:8px">
            <div class="row-icon ${bs.active ? 'brand' : ''}">${App.ic('sources', 17)}</div>
            <div class="row-main"><div class="row-title">${App.esc(bs.sourceName || '书源')}${bs.active ? ' <span class="badge">当前</span>' : ''}</div><div class="row-sub">${App.esc(bs.bookUrl || '')}</div></div>
          </div>`).join('')}<div class="field-hint">切换后自动拉取新书源目录，并按章节标题 / 百分比同步阅读进度。</div></div>`);
        const chosen = await App.modal({
          title: '切换书源', body, width: 520,
          actions: [{ label: '取消', value: null }, { label: '确认切换', value: 'ok', primary: true, onClick: (bodyEl, close) => {
            const sel = bodyEl.querySelector('.row.sel');
            if (!sel) { App.toast('请选择要切换的书源'); return false; }
            close(sel.dataset.sid); return false;
          } }],
          onMount: (bodyEl) => {
            bodyEl.querySelectorAll('.row').forEach(r => r.addEventListener('click', () => {
              bodyEl.querySelectorAll('.row').forEach(x => x.classList.remove('sel'));
              r.classList.add('sel'); r.style.background = 'var(--brand-tint)';
            }));
          },
        });
        if (!chosen || chosen === 'ok') return;
        try {
          App.toast('正在切换书源并同步目录…');
          const r = await App.api('sources.switch', bookId, chosen);
          App.toast(`已切换到「${r.sourceName}」· ${r.tocCount} 章`);
          await reload();
        } catch (e) { App.toast(e.message || '切换失败', 'error'); }
      }

      async function showBookInfo(bookId) {
        const data = await App.api('book.get', bookId);
        if (!data) return;
        const b = data.book;
        const isLocal = b.type === 'local';
        const body = App.h(`<div>
          <div class="flex gap12" style="margin-bottom:14px"><div style="width:64px;flex:0 0 auto" class="cover-wrap">${coverHtml(b, { fontSize: 11 })}</div>
            <div class="grow"><div class="badge ${isLocal ? 'local' : 'source'}" style="margin-bottom:6px">${isLocal ? '本地 · ' + (b.format || '').toUpperCase() : '书源'}</div>
            <div class="row-sub">${b.chapterCount} 章 · ${(b.wordCount || 0).toLocaleString()} 字${b.sourceName ? ' · ' + App.esc(b.sourceName) : ''}</div></div></div>
          <div class="field"><div class="field-label">书名</div><input class="input" id="meta-title" value="${App.esc(b.title)}"></div>
          <div class="field"><div class="field-label">作者</div><input class="input" id="meta-author" value="${App.esc(b.author || '')}" placeholder="未知作者"></div>
          <div class="field"><div class="field-label">简介</div><textarea class="textarea" id="meta-intro" style="font-family:var(--font);font-size:13px;min-height:64px" placeholder="暂无简介">${App.esc(b.intro || '')}</textarea></div>
          ${isLocal ? `<div class="field"><div class="field-label">章节正则（留空使用默认规则：第X章 / Chapter N / 序章等）</div><input class="input mono" id="meta-regex" value="${App.esc(b.chapterRegex || '')}" placeholder="^(第\\s*[0-9一二三四五六七八九十]+\\s*[章节回]..."></div>` : ''}
          <div class="field-hint">${isLocal ? '「保存并重新切分目录」会按当前正则重新生成章节，阅读进度若指向不存在的章节将回到开头。' : '书源书籍的目录由书源规则生成，可在书源管理中刷新目录或切换书源。'}</div>
        </div>`);
        await App.modal({
          title: '书籍信息', body, width: 520,
          actions: isLocal
            ? [{ label: '取消', value: null }, { label: '保存', value: 'save' }, { label: '保存并重新切分目录', value: 'resplit', primary: true }]
            : [{ label: '取消', value: null }, { label: '保存', value: 'save', primary: true }],
          onMount: (bodyEl, close) => {
            const save = async (resplit) => {
              const payload = {
                title: bodyEl.querySelector('#meta-title').value, author: bodyEl.querySelector('#meta-author').value,
                intro: bodyEl.querySelector('#meta-intro').value,
                regex: isLocal ? bodyEl.querySelector('#meta-regex').value : (b.chapterRegex || ''), resplit,
              };
              const r = await App.api('book.updateMeta', bookId, payload);
              if (r.type === 'failure') { App.toast(r.message || '保存失败', 'error'); return; }
              close('done');
              App.toast(resplit ? `已保存并重新切分为 ${r.chapterCount} 章` : '已保存');
              await reload();
            };
            const btns = bodyEl.closest('.modal-mask').querySelectorAll('.modal-actions .btn');
            // 覆盖默认动作
            btns.forEach(btn => {
              const label = btn.textContent;
              const clone = btn.cloneNode(true); btn.replaceWith(clone);
              clone.addEventListener('click', () => {
                if (label === '取消') close(null);
                else if (label === '保存') save(false);
                else save(true);
              });
            });
          },
        });
      }

      root.addEventListener('click', (e) => {
        const act = e.target.closest('[data-act]');
        if (act) {
          const a = act.dataset.act;
          if (a === 'search') { App.show('search', { from: 'shelf' }); return; }
          if (a === 'mode') { mode = mode === 'grid' ? 'list' : 'grid'; App.setPrefs({ shelfMode: mode }); renderBody(); return; }
          if (a === 'sort') {
            const r = act.getBoundingClientRect();
            App.ctxMenu(r.left, r.bottom + 4, SORTS.map(s => ({ label: s.label + (sort === s.key ? ' ✓' : ''), onClick: async () => { sort = s.key; await App.setPrefs({ shelfSort: sort }); renderBody(); } })));
            return;
          }
          if (a === 'import-center') { App.show('importcenter', { nav: 'shelf' }); return; }
          if (a === 'import' || a === 'import-local') { App.show('importcenter', { nav: 'shelf' }); return; }
          if (a === 'goto-manage') { App.show('store', { tab: 'manage' }); return; }
        }
        const more = e.target.closest('[data-more]');
        if (more) { e.stopPropagation(); openMenu(more, more.dataset.more); return; }
        const filterBtn = e.target.closest('[data-filter]');
        if (filterBtn) { filter = filterBtn.dataset.filter; App.setPrefs({ shelfFilter: filter }); renderBody(); return; }
        const open = e.target.closest('[data-open]');
        if (open) { openReader(open.dataset.open); return; }
        const card = e.target.closest('[data-book]');
        if (card) openReader(card.dataset.book);
      });
      root.addEventListener('contextmenu', (e) => {
        const card = e.target.closest('[data-book]');
        if (!card) return;
        e.preventDefault();
        openMenu(card, card.dataset.book, e.clientX, e.clientY);
      });

      const off = App.EventBus.on('data:changed', () => { reload(); });
      el.__cleanup = () => off();
      renderBody();
    },
  };
})();
