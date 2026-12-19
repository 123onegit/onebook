/* 书籍详情：元数据、书源切换（候选）、目录、加入书架 / 开始阅读 */
(function () {
  const App = window.App;
  const Pages = App.pages = App.pages || {};

  Pages.bookdetail = {
    nav: 'store',
    async render(el, params) {
      let candidates = (params.candidates && params.candidates.length ? [...params.candidates] : [{ ...(params.fallback || {}), sourceId: params.sourceId, sourceName: params.fallback && params.fallback.sourceName, bookUrl: params.bookUrl }]);
      let activeIdx = Math.max(0, candidates.findIndex(c => c.sourceId === params.sourceId && c.bookUrl === params.bookUrl));
      if (activeIdx < 0) activeIdx = 0;
      let detail = null; let loading = true; let introOpen = false; let tocShowAll = false;
      const state = App.state;

      const root = document.createElement('div');
      root.innerHTML = `
        <div class="page-head">
          <button class="icon-btn head-back" data-act="back">${App.ic('back', 22)}</button>
          <div class="page-head-main"><div class="page-title">书籍详情</div><div class="page-sub" id="detail-sub"></div></div>
        </div>
        <div id="detail-body"></div>`;
      el.appendChild(root);
      const body = App.$('#detail-body', root);
      const subEl = App.$('#detail-sub', root);

      async function load() {
        loading = true; detail = null;
        const c = candidates[activeIdx];
        subEl.textContent = `来源：${c.sourceName || '书源'}`;
        body.innerHTML = `<div class="loading-line"><div class="spinner"></div>正在获取书籍信息与目录…</div>`;
        try {
          const res = await App.api('sources.bookDetail', { sourceId: c.sourceId, bookUrl: c.bookUrl, fallback: c });
          detail = res;
          // 回填候选信息（详情更准确）
          if (!candidates[activeIdx].coverUrl && res.info.coverUrl) candidates[activeIdx].coverUrl = res.info.coverUrl;
        } catch (e) {
          detail = { error: (e && e.message) || '加载失败', info: { name: c.name || '未知书名', author: c.author || '' }, toc: [], tocError: '' };
        }
        loading = false;
        draw();
      }

      function draw() {
        if (!detail) return;
        if (detail.error && !detail.info.name) {
          body.innerHTML = `<div class="empty-state"><div class="empty-ic">${App.ic('info', 28)}</div><div class="empty-title">加载失败</div><div class="empty-sub">${App.esc(detail.error)}</div><div class="empty-actions"><button class="btn primary" data-act="reload">重试</button></div></div>`;
          return;
        }
        const info = detail.info;
        const c = candidates[activeIdx];
        const title = info.name || c.name || '未命名';
        const coverBook = { title, coverColor: '#4A6C87' };
        const intro = info.intro || '';
        const chapters = detail.toc || [];
        const maxShow = tocShowAll ? chapters.length : 220;
        const existingId = detail.existingBookId;
        const activeSourceName = detail.sourceName || c.sourceName || '书源';
        const isSameAsExisting = !!existingId; // 由后端按书名+作者判断；当前选中的书源是否为已有书原源由 addToShelf 内部处理

        body.innerHTML = `
          ${detail.error ? `<div class="banner warn mb12">${App.ic('info', 15)}<div>${App.esc(detail.error)}</div></div>` : ''}
          <div class="detail-hero">
            <div class="detail-cover cover-wrap" id="detail-cover">${App.coverHtml(coverBook, { fontSize: title.length <= 4 ? 22 : 17 })}</div>
            <div class="detail-main">
              <div class="detail-title">${App.esc(title)}</div>
              <div class="detail-author">${App.esc(info.author || '佚名')}${info.kind ? ' · ' + App.esc(info.kind) : ''}</div>
              <div class="detail-tags">
                ${info.kind ? info.kind.split(/[,\s/，]+/).filter(Boolean).slice(0, 5).map(k => `<span class="badge gray">${App.esc(k)}</span>`).join('') : ''}
                ${info.wordCount ? `<span class="badge gray">${App.esc(info.wordCount)}</span>` : ''}
                <span class="badge source">${App.esc(activeSourceName)}</span>
                ${existingId ? '<span class="badge success">已在书架</span>' : ''}
              </div>
              <div class="detail-meta">
                ${info.lastChapter ? `最新：${App.esc(info.lastChapter)}<br>` : ''}
                目录：${chapters.length ? `${chapters.length} 章` : (detail.tocError ? '加载失败' : '暂无')}
              </div>
              ${intro ? `<div class="detail-intro ${introOpen ? '' : 'clamp3'}" id="detail-intro">${App.esc(intro)}</div>${intro.length > 90 ? `<button class="link" data-act="toggle-intro" style="margin-top:4px">${introOpen ? '收起' : '展开全部'}</button>` : ''}` : ''}
              ${candidates.length > 1 ? `<div class="detail-tags" style="margin-top:12px"><span class="label" style="font-size:12px;align-self:center">搜索到的书源：</span>${candidates.map((x, i) => `<button class="chip ${i === activeIdx ? 'on' : ''}" data-cand="${i}">${App.esc(x.sourceName || '书源')}</button>`).join('')}</div>` : ''}
              <div class="detail-actions">
                ${existingId
                  ? `<button class="btn primary lg" data-act="read-existing">开始阅读</button>${c.sourceId && detail.existingOriginSource !== c.sourceId ? '' : ''}<button class="btn lg" data-act="add">切换 / 绑定当前书源</button>`
                  : `<button class="btn primary lg" data-act="add">加入书架</button>`}
                <button class="btn" data-act="reload">刷新</button>
                ${chapters.length ? `<button class="btn ghost" data-act="read-first" ${existingId ? 'style="display:none"' : ''}>从第一章开始</button>` : ''}
              </div>
            </div>
          </div>
          <div class="section-label"><span class="grow">目录 · ${chapters.length} 章</span>${detail.tocError ? `<span class="badge danger">目录加载失败</span>` : ''}</div>
          ${detail.tocError ? `<div class="banner warn mb12">${App.ic('info', 15)}<div>${App.esc(detail.tocError)}　${existingId ? '已有书籍可先使用旧目录阅读' : '可重新加载，或换一个书源'}</div></div>` : ''}
          <div class="list-card"><div class="chapter-list" id="chapter-list">
            ${chapters.length ? chapters.slice(0, maxShow).map((t, i) => `<div class="chapter-item" data-ch="${i}"><span class="idx">${i + 1}</span><span class="name">${App.esc(t.title)}</span></div>`).join('') : `<div class="empty-sub" style="padding:20px 16px">暂无章节</div>`}
          </div></div>
          ${chapters.length > maxShow ? `<div class="center mt12"><button class="btn sm" data-act="show-all">显示全部 ${chapters.length} 章</button></div>` : ''}`;

        // 远程封面
        const covUrl = info.coverUrl || c.coverUrl;
        if (covUrl) {
          App.api('covers.get', covUrl, c.bookUrl).then(data => {
            if (!data) return;
            const wrap = App.$('#detail-cover', body); if (!wrap) return;
            const img = document.createElement('img'); img.className = 'cover-img'; img.src = data; img.onerror = () => img.remove(); wrap.appendChild(img);
          }).catch(() => {});
        }
      }

      async function ensureOnShelf() {
        const c = candidates[activeIdx];
        if (!detail || detail.error && !detail.toc) return null;
        if (!detail.toc || !detail.toc.length) { App.toast('目录为空，无法加入书架：' + (detail.tocError || '书源目录规则未命中'), 'error'); return null; }
        try {
          const res = await App.api('sources.addToShelf', { sourceId: c.sourceId, bookUrl: c.bookUrl, info: detail.info, toc: detail.toc, candidates: candidates.map(x => ({ name: x.name, author: x.author, bookUrl: x.bookUrl, sourceId: x.sourceId, sourceName: x.sourceName, lastChapter: x.lastChapter })) });
          detail.existingBookId = res.bookId;
          App.EventBus.emit('data:changed');
          return res.bookId;
        } catch (e) { App.toast('加入书架失败：' + ((e && e.message) || e), 'error'); return null; }
      }

      root.addEventListener('click', async (e) => {
        const btn = e.target.closest('[data-act]');
        if (btn) {
          const a = btn.dataset.act;
          if (a === 'back') { App.back(params.from === 'store' ? 'store' : 'search', params.from === 'search' ? (params.backParams || { from: 'shelf' }) : {}); }
          else if (a === 'reload') load();
          else if (a === 'toggle-intro') { introOpen = !introOpen; draw(); }
          else if (a === 'show-all') { tocShowAll = true; draw(); }
          else if (a === 'add') {
            btn.disabled = true;
            const id = await ensureOnShelf();
            btn.disabled = false;
            if (id) { App.toast(`已加入书架《${detail.info.name || '未命名'}》`); App.reader.open(id); }
          } else if (a === 'read-existing') { App.reader.open(detail.existingBookId); }
          else if (a === 'read-first') {
            btn.disabled = true; const id = await ensureOnShelf(); btn.disabled = false;
            if (id) App.reader.open(id, { chapterUid: 'ch_0' });
          }
          return;
        }
        const cand = e.target.closest('[data-cand]');
        if (cand) {
          const idx = Number(cand.dataset.cand);
          if (idx !== activeIdx) { activeIdx = idx; load(); }
          return;
        }
        const ch = e.target.closest('[data-ch]');
        if (ch) {
          const idx = Number(ch.dataset.ch);
          if (detail.existingBookId) { App.reader.open(detail.existingBookId, { chapterUid: 'ch_' + idx, jumpChapter: true }); return; }
          const id = await ensureOnShelf();
          if (id) App.reader.open(id, { chapterUid: 'ch_' + idx });
        }
      });

      await load();
    },
  };
})();
