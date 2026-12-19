/* 我的 / 笔记与书签 / 插件管理 / 朗读引擎设置 / 关于与合规 */
(function () {
  const App = window.App;
  const Pages = App.pages = App.pages || {};

  const TYPE_LABEL = { bookmark: '书签', highlight: '划线', underline: '划线', note: '想法' };

  // ------------------------------ 我的 ------------------------------
  Pages.mine = {
    nav: 'mine',
    async render(el) {
      const root = document.createElement('div');
      root.innerHTML = `
        <div class="page-head"><div class="page-head-main"><div class="page-title">我的</div><div class="page-sub">本地优先 · 无账号 · 无遥测</div></div></div>
        <div id="mine-body"><div class="loading-line"><div class="spinner"></div>加载中…</div></div>`;
      el.appendChild(root);
      const body = App.$('#mine-body', root);
      let stats = null;

      async function load() { stats = await App.api('mine.stats'); draw(); }

      function draw() {
        const s = stats;
        const version = (App.state.info && App.state.info.version) || '0.1.0';
        body.innerHTML = `
          <div class="mine-hero">
            <div class="mine-hero-title">全部数据都在本机</div>
            <div class="mine-pill">${App.ic('check', 13)} 无账号 · 无会员 · 无云端同步 · 无遥测上报</div>
            <div class="mine-stats">
              <div class="stat-col" data-go="shelf"><div class="stat-num">${s.books}</div><div class="stat-label">在架书籍</div></div>
              <div class="stat-col" data-go="sources"><div class="stat-num">${s.sources}</div><div class="stat-label">书源</div></div>
              <div class="stat-col" data-go="notes"><div class="stat-num">${s.annotations}</div><div class="stat-label">标注笔记</div></div>
            </div>
          </div>
          <div class="section-label">我的记录</div>
          <div class="list-card">
            <div class="row" data-go="notes"><div class="row-icon brand">${App.ic('quote', 18)}</div>
              <div class="row-main"><div class="row-title">笔记与书签</div><div class="row-sub brand">书签 ${s.bookmarks} · 划线 ${s.underlines} · 想法 ${s.notes}，点击查看全部</div></div><span class="row-arrow">${App.ic('chevron', 20)}</span></div>
          </div>
          <div class="section-label">功能插件</div>
          <div class="list-card">
            <div class="row" data-go="plugins"><div class="row-icon brand">${App.ic('plugin', 18)}</div>
              <div class="row-main"><div class="row-title">插件管理</div><div class="row-sub brand">已启用 ${s.enabledPlugins}/${s.allPlugins} · 有声朗读、书源、离线下载等按需启停</div></div><span class="row-arrow">${App.ic('chevron', 20)}</span></div>
          </div>
          <div class="section-label">数据管理</div>
          <div class="list-card">
            <div class="row" data-act="backup-export"><div class="row-icon brand">${App.ic('backup', 18)}</div>
              <div class="row-main"><div class="row-title">备份导出</div><div class="row-sub brand">${s.lastBackupAt ? '上次导出：' + App.fmtTime(s.lastBackupAt) : '单文件 zip：书架、进度、标注、书源与正文'} ${s.lastBackupAt ? '· 含书架、进度、标注、书源与正文' : ''}</div></div><span class="row-arrow">${App.ic('chevron', 20)}</span></div>
            <div class="row" data-act="backup-restore"><div class="row-icon brand">${App.ic('upload', 18)}</div>
              <div class="row-main"><div class="row-title">备份恢复</div><div class="row-sub brand">从 .zip 备份包恢复：进度取较新、标注去重合并、书源按 URL 覆盖</div></div><span class="row-arrow">${App.ic('chevron', 20)}</span></div>
            <div class="row" data-act="clear-cache"><div class="row-icon">${App.ic('clean', 18)}</div>
              <div class="row-main"><div class="row-title">清除临时缓存</div><div class="row-sub">当前临时缓存：${App.humanSize(s.tempCacheSize)}（书源已下载章节缓存与临时文件）</div></div><span class="row-arrow">${App.ic('chevron', 20)}</span></div>
            <div class="row" data-act="clear-all"><div class="row-icon danger">${App.ic('delete', 18)}</div>
              <div class="row-main"><div class="row-title danger">清除全部数据</div><div class="row-sub">删除全部书籍、进度、标注、书源与缓存（不可恢复）</div></div><span class="row-arrow">${App.ic('chevron', 20)}</span></div>
          </div>
          <div class="section-label">阅读与朗读</div>
          <div class="list-card">
            <div class="row" data-go="tts"><div class="row-icon brand">${App.ic('volume', 18)}</div>
              <div class="row-main"><div class="row-title">朗读引擎设置</div><div class="row-sub brand">A 系统离线 / B 自建 / C BYOK 云 · 情绪与语速参数</div></div><span class="row-arrow">${App.ic('chevron', 20)}</span></div>
            <div class="row" data-go="sources"><div class="row-icon brand">${App.ic('sources', 18)}</div>
              <div class="row-main"><div class="row-title">书源管理</div><div class="row-sub brand">导入、编辑、三段测试书源</div></div><span class="row-arrow">${App.ic('chevron', 20)}</span></div>
            <div class="row" data-go="import"><div class="row-icon brand">${App.ic('folder', 18)}</div>
              <div class="row-main"><div class="row-title">导入中心</div><div class="row-sub brand">选择文件、扫描文件夹、Wi-Fi 传书</div></div><span class="row-arrow">${App.ic('chevron', 20)}</span></div>
          </div>
          <div class="section-label">关于与合规</div>
          <div class="list-card">
            <div class="row" data-act="compliance"><div class="row-icon">${App.ic('shield', 18)}</div>
              <div class="row-main"><div class="row-title">版权与合规说明</div><div class="row-sub">仅导入你有权使用的文件；书源规则由你自行配置</div></div><span class="row-arrow">${App.ic('chevron', 20)}</span></div>
            <div class="row" data-act="privacy"><div class="row-icon">${App.ic('lock', 18)}</div>
              <div class="row-main"><div class="row-title">数据与隐私</div><div class="row-sub">无账号、无遥测；朗读默认完全离线</div></div><span class="row-arrow">${App.ic('chevron', 20)}</span></div>
            <div class="row static"><div class="row-icon">${App.ic('info', 18)}</div>
              <div class="row-main"><div class="row-title">关于 ONEBOOK</div><div class="row-sub">ONEBOOK Windows v${App.esc(version)} · 本地导入与书源版 · 无账号 · 本地优先</div></div></div>
          </div>
          <div class="mt16" style="font-size:11.5px;color:var(--muted);line-height:1.7;padding:0 4px 8px">
            数据目录：<span class="selectable mono">${App.esc(s.dataDir || '')}</span> · <button class="link muted" data-act="open-data-dir">打开目录</button>
          </div>`;
      }

      async function doExport() {
        const res = await App.api('backup.exportDialog');
        if (res.cancelled) return;
        if (!res.ok) { App.alert('导出失败', res.message || '写入备份包失败，请检查存储空间'); return; }
        const s = res.summary;
        App.toast(`已导出：${s.books} 本书 · ${s.sources} 个书源 · ${s.annotations} 条标注 · ${s.contentFiles} 个正文文件`);
        const open = await App.modal({
          title: '备份导出完成', width: 480,
          bodyHtml: `<div class="modal-text">已导出 ${s.books} 本书 · ${s.chapters} 条章节 · ${s.sources} 个书源 · ${s.annotations} 条标注 · ${s.contentFiles} 个正文文件<br><br><span class="mono" style="font-size:12px;word-break:break-all">${App.esc(res.path)}</span></div>`,
          actions: [{ label: '关闭', value: null }, { label: '打开所在文件夹', value: 'open', primary: true }],
        });
        if (open === 'open') App.api('app.revealFile', res.path);
        await load();
      }

      async function doRestore() {
        const picked = await App.api('backup.pickRestore');
        if (picked.cancelled) return;
        if (!picked.ok) { App.alert('无法恢复', picked.message || '无法读取备份包'); return; }
        const ok = await App.confirm({
          title: '恢复备份',
          message: '将读取备份包并与当前数据合并：\n· 阅读进度取较新的一份；\n· 标注按内容去重合并；\n· 书源按 URL 覆盖更新；\n· 缺失的正文文件会从备份中还原。',
          okText: '开始恢复',
        });
        if (!ok) return;
        try {
          App.toast('正在恢复…');
          const res = await App.api('backup.restore', picked.path);
          if (!res.ok) { App.alert('恢复失败', res.message || '备份包格式不正确'); return; }
          const s = res.summary;
          await App.alert('恢复完成', `书籍 ${s.books} 本\n章节 ${s.chapters} 条\n书源 ${s.sources} 个\n标注 ${s.annotations} 条\n进度 ${s.progress} 条（跳过较旧的 ${s.skippedProgress} 条）\n正文文件 ${s.contentFiles} 个`);
          App.EventBus.emit('data:changed');
          await load();
        } catch (e) { App.alert('恢复失败', (e && e.message) || '备份包格式不正确'); }
      }

      async function doClearCache() {
        const res = await App.api('data.clearTempCache');
        App.toast(res.freed ? `已清除临时缓存 ${App.humanSize(res.freed)}` : '临时缓存已是空的');
        await load();
      }

      async function doClearAll() {
        const body = App.h(`<div>
          <label class="flex items-center gap8" style="cursor:pointer;font-size:13px;color:var(--text)"><input type="checkbox" id="clear-confirm"> 我已知晓：将删除全部书籍、阅读进度、标注笔记、书源与缓存，且不可恢复</label>
          <div class="field-hint mt8">这相当于把应用恢复到初始状态（合规同意状态与设置保留）。建议先到「数据管理 → 备份导出」做一份备份。</div>
        </div>`);
        const res = await App.modal({
          title: '清除全部数据', body, width: 460,
          actions: [
            { label: '取消', value: null },
            { label: '确认清除', value: 'ok', danger: true, onClick: (bodyEl, close) => { if (!bodyEl.querySelector('#clear-confirm').checked) { App.toast('请先勾选确认'); return false; } close('ok'); return false; } },
          ],
        });
        if (res !== 'ok') return;
        try {
          await App.api('data.clearAll');
          App.toast('已清除全部数据');
          App.EventBus.emit('data:changed');
          await load();
        } catch (e) { App.alert('清除失败', (e && e.message) || '未知错误'); }
      }

      root.addEventListener('click', async (e) => {
        const btn = e.target.closest('[data-act]');
        if (btn) {
          const a = btn.dataset.act;
          if (a === 'backup-export') doExport();
          else if (a === 'backup-restore') doRestore();
          else if (a === 'clear-cache') doClearCache();
          else if (a === 'clear-all') doClearAll();
          else if (a === 'compliance') App.showCompliance();
          else if (a === 'privacy') App.showAbout();
          else if (a === 'open-data-dir') App.api('app.openPath', stats.dataDir);
          return;
        }
        const go = e.target.closest('[data-go]');
        if (go) {
          const k = go.dataset.go;
          if (k === 'shelf') App.show('shelf');
          else if (k === 'sources') App.show('store', { tab: 'manage' });
          else if (k === 'notes') App.show('notes', { from: 'mine' });
          else if (k === 'plugins') App.show('plugins', { from: 'mine' });
          else if (k === 'tts') App.show('tts', { from: 'mine' });
          else if (k === 'import') App.show('importcenter', { nav: 'mine' });
        }
      });

      const off = App.EventBus.on('data:changed', load);
      el.__cleanup = () => off();
      await load();
    },
  };

  App.showCompliance = function () {
    return App.modal({
      title: '版权与合规说明', width: 480,
      bodyHtml: `<div class="compliance-body">
        <p>欢迎使用 ONEBOOK。</p>
        <p>本应用是一款纯工具型阅读器：不提供任何书籍内容与书源，不要求注册登录。</p>
        <ol><li>请仅导入您拥有合法权利的本地文件；</li><li>书源规则需您自行配置，请确保来源合法，勿用于破解 DRM 或绕过付费墙；</li><li>本应用不采集、不上报任何用户数据。</li></ol>
      </div>`,
    });
  };

  App.showAbout = function () {
    const version = (App.state.info && App.state.info.version) || '0.1.0';
    return App.modal({
      title: '数据与隐私', width: 480,
      bodyHtml: `<div class="modal-text" style="line-height:1.9">
        · 本应用不要求注册登录，不采集设备信息，不做任何后台上报；<br>
        · 所有书籍、进度、标注、书源与设置都只保存在本机；<br>
        · 书源网络请求只发往你在书源里显式填写的域名；<br>
        · 朗读默认 A 档系统离线 TTS，正文不出端；<br>
        · 选择 B / C 档时需你明确同意；<br>
        · 备份包由你自行保存到所选位置，应用不保留副本。<br><br>
        <span class="muted" style="font-size:12px">ONEBOOK Windows v${App.esc(version)} · 本地导入与书源版 · 无账号 · 本地优先</span>
      </div>`,
    });
  };

  // ------------------------------ 笔记与书签 ------------------------------
  Pages.notes = {
    nav: 'mine',
    async render(el, params) {
      let type = 'all'; let data = null;
      const root = document.createElement('div');
      root.innerHTML = `
        <div class="page-head">
          <button class="icon-btn head-back" data-act="back">${App.ic('back', 22)}</button>
          <div class="page-head-main"><div class="page-title">笔记与书签</div><div class="page-sub">点击条目回到原文位置</div></div>
        </div>
        <div class="chip-row" id="note-chips" style="margin-bottom:12px"></div>
        <div id="note-list"></div>`;
      el.appendChild(root);
      const chips = App.$('#note-chips', root); const list = App.$('#note-list', root);

      async function load() {
        data = await App.api('notes.list', { type });
        draw();
      }
      function draw() {
        const c = data.counts;
        chips.innerHTML = [['all', '全部', c.all], ['bookmark', '书签', c.bookmark], ['underline', '划线', c.underline], ['note', '想法', c.note]]
          .map(([k, l, n]) => `<button class="chip ${type === k ? 'on' : ''}" data-type="${k}">${l} ${n}</button>`).join('');
        if (!data.list.length) {
          list.innerHTML = `<div class="empty-state"><div class="empty-ic">${App.ic('quote', 28)}</div><div class="empty-title">还没有笔记与书签</div>
            <div class="empty-sub">阅读时鼠标选中文字可划线、写想法\n点击阅读器底部「书签」可添加书签</div></div>`;
          return;
        }
        list.innerHTML = data.list.map(a => {
          const label = TYPE_LABEL[a.type] || '标注';
          const badgeCls = a.type === 'bookmark' ? 'gray' : a.type === 'note' ? 'warn' : 'source';
          const excerpt = a.type === 'bookmark' ? (a.content || '（书签）') : a.content;
          return `<div class="note-card" data-id="${a.id}">
            <div class="note-head"><span class="badge ${badgeCls}">${label}</span>
              <span class="grow ellipsis"><span class="note-book" data-open="${a.bookId}">${App.esc(a.bookTitle)}</span> · ${App.esc(a.chapterTitle || '')}</span>
              <span>${App.fmtTime(a.createdAt)}</span>
              <button class="icon-btn sm danger" data-del="${a.id}" title="删除">${App.ic('delete', 16)}</button></div>
            ${a.type === 'bookmark' ? `<div class="note-content" style="color:var(--text2);font-size:13px">${App.esc(excerpt)}</div>` : `<div class="note-content">${App.esc(a.content)}</div>`}
            ${a.type === 'note' && a.thought ? `<div class="note-thought">${App.esc(a.thought)}</div>` : ''}
          </div>`;
        }).join('');
      }

      root.addEventListener('click', async (e) => {
        const back = e.target.closest('[data-act="back"]');
        if (back) { App.back('mine'); return; }
        const chip = e.target.closest('[data-type]');
        if (chip) { type = chip.dataset.type; await load(); return; }
        const del = e.target.closest('[data-del]');
        if (del) {
          e.stopPropagation();
          const ok = await App.confirm({ title: '删除这条记录？', message: '删除后无法恢复', okText: '删除', danger: true });
          if (!ok) return;
          await App.api('reader.deleteAnnotation', Number(del.dataset.del));
          await load();
          return;
        }
        const card = e.target.closest('.note-card');
        if (card && data) {
          const a = data.list.find(x => x.id === Number(card.dataset.id));
          if (!a) return;
          if (!a.bookExists) { App.toast('书籍已从书架移除'); return; }
          App.reader.open(a.bookId, { chapterUid: a.chapterUid, charOffset: a.startOff });
        }
      });
      await load();
    },
  };

  // ------------------------------ 插件管理 ------------------------------
  Pages.plugins = {
    nav: 'mine',
    async render(el) {
      const root = document.createElement('div');
      root.innerHTML = `
        <div class="page-head">
          <button class="icon-btn head-back" data-act="back">${App.ic('back', 22)}</button>
          <div class="page-head-main"><div class="page-title">插件管理</div><div class="page-sub">内置能力按需启停；支持导入 JSON 书源插件包（type = book_source）</div></div>
          <div class="page-actions"><button class="btn ghost" data-act="install">${App.ic('upload', 16)} 导入扩展插件</button></div>
        </div>
        <div id="plugin-list"></div>`;
      el.appendChild(root);
      const list = App.$('#plugin-list', root);
      let plugins = [];

      async function load() { plugins = await App.api('plugins.list'); draw(); }
      function draw() {
        list.innerHTML = plugins.map(p => `
          <div class="plugin-card" data-id="${App.esc(p.id)}">
            <div class="row-icon ${p.enabled ? 'brand' : ''}" style="width:42px;height:42px">${App.ic(p.icon === 'local_import' ? 'folder' : p.icon || 'plugin', 20)}</div>
            <div class="plugin-main">
              <div class="plugin-name">${App.esc(p.name)} <span class="badge gray">v${App.esc(p.version)}</span>${p.builtIn ? '' : '<span class="badge">扩展插件</span>'}${!p.builtIn ? `<span class="badge source">含 ${p.sourceCount || (p.sourceIds || []).length} 个书源</span>` : ''}${p.enabled ? '' : '<span class="badge warn">已停用</span>'}</div>
              <div class="plugin-desc">${App.esc(p.description)}</div>
            </div>
            ${p.builtIn ? '' : `<button class="btn sm danger" data-uninstall="${App.esc(p.id)}">卸载</button>`}
            <button class="switch ${p.enabled ? 'on' : ''}" data-toggle="${App.esc(p.id)}" title="${p.enabled ? '已启用' : '已停用'}"></button>
          </div>`).join('');
      }

      root.addEventListener('click', async (e) => {
        const back = e.target.closest('[data-act="back"]');
        if (back) { App.back('mine'); return; }
        const install = e.target.closest('[data-act="install"]');
        if (install) {
          try {
            const res = await App.api('plugins.installDialog');
            if (res.cancelled) return;
            if (!res.ok) { App.alert('插件安装失败', res.message || '不是有效的插件文件'); return; }
            await App.alert('插件已安装', `「${res.pluginName}」\n${res.message}`);
            App.EventBus.emit('data:changed');
            await load();
          } catch (err) { App.alert('插件安装失败', (err && err.message) || ''); }
          return;
        }
        const toggle = e.target.closest('[data-toggle]');
        if (toggle) {
          const id = toggle.dataset.toggle;
          const p = plugins.find(x => x.id === id);
          if (!p) return;
          const next = !p.enabled;
          App.api('plugins.setEnabled', id, next).then((list2) => { plugins = list2; draw(); App.toast(next ? `已启用「${p.name}」` : `已停用「${p.name}」`); });
          return;
        }
        const un = e.target.closest('[data-uninstall]');
        if (un) {
          const id = un.dataset.uninstall;
          const p = plugins.find(x => x.id === id);
          if (!p) return;
          const ok = await App.confirm({ title: `卸载「${p.name}」？`, message: `将同时移除该插件包含的 ${(p.sourceIds || []).length} 个书源。`, okText: '卸载', danger: true });
          if (!ok) return;
          await App.api('plugins.uninstall', id);
          App.toast('已卸载扩展插件');
          App.EventBus.emit('data:changed');
          await load();
        }
      });
      await load();
    },
  };

  // ------------------------------ 朗读引擎设置 ------------------------------
  Pages.tts = {
    nav: 'mine',
    async render(el) {
      const prefs = await App.refreshPrefs();
      const val = (k, d) => prefs[k] === undefined ? d : prefs[k];
      const root = document.createElement('div');
      root.innerHTML = `
        <div class="page-head">
          <button class="icon-btn head-back" data-act="back">${App.ic('back', 22)}</button>
          <div class="page-head-main"><div class="page-title">朗读引擎设置</div><div class="page-sub">情感化朗读 · 三档可插拔引擎 · 默认完全离线</div></div>
        </div>
        <div class="edit-section">
          <div class="edit-section-title">引擎档位</div>
          <div class="chip-row" id="tier-row">
            <button class="chip" data-tier="A">A · 系统离线保底</button>
            <button class="chip" data-tier="B">B · 自建服务</button>
            <button class="chip" data-tier="C">C · BYOK 云</button>
          </div>
          <div class="field-hint" id="tier-hint"></div>
        </div>
        <div class="edit-section">
          <div class="edit-section-title">朗读参数</div>
          <div class="row static" style="padding:8px 0"><div class="row-main"><div class="row-title" style="font-size:13px">语速</div></div><div style="width:240px"><input type="range" id="tts-rate" min="0.25" max="3" step="0.25" style="width:100%"></div><div class="brand-text" id="tts-rate-val" style="width:52px;text-align:right;font-weight:700;font-size:13px"></div></div>
          <div class="row static" style="padding:8px 0"><div class="row-main"><div class="row-title" style="font-size:13px">情绪强度</div><div class="row-sub">规则快路径判定的情绪幅度（0–1，默认 0.35）</div></div><div style="width:240px"><input type="range" id="tts-emotion" min="0" max="1" step="0.05" style="width:100%"></div><div class="brand-text" id="tts-emotion-val" style="width:52px;text-align:right;font-weight:700;font-size:13px"></div></div>
          <div class="row static" style="padding:8px 0"><div class="row-main"><div class="row-title" style="font-size:13px">旁白 / 对白语速差</div><div class="row-sub">对白相对旁白的语速偏移（0–0.3，默认 0.08）</div></div><div style="width:240px"><input type="range" id="tts-narr" min="0" max="0.3" step="0.01" style="width:100%"></div><div class="brand-text" id="tts-narr-val" style="width:52px;text-align:right;font-weight:700;font-size:13px"></div></div>
          <div class="row static" style="padding:10px 0"><div class="row-main"><div class="row-title" style="font-size:13px">自动翻页</div><div class="row-sub">朗读到章末后自动进入下一章</div></div><button class="switch" id="sw-tts-auto"></button></div>
          <div class="row static" style="padding:10px 0"><div class="row-main"><div class="row-title" style="font-size:13px">预取下一段</div><div class="row-sub">提前准备后续段落，衔接更自然</div></div><button class="switch" id="sw-tts-prefetch"></button></div>
        </div>
        <div class="edit-section">
          <div class="edit-section-title">高级（B / C 档）</div>
          <div class="row static" style="padding:10px 0 4px"><div class="row-main"><div class="row-title" style="font-size:13px">网络外发总开关</div><div class="row-sub" style="color:var(--warn)">默认关闭（正文永不出端）。开启后 B / C 档才会把正文文本发往你配置的服务。</div></div><button class="switch" id="sw-tts-outbound"></button></div>
          <div class="form-grid mt12">
            <div class="field"><div class="field-label">服务地址 endpoint</div><input class="input mono" id="tts-endpoint" placeholder="https://…"></div>
            <div class="field"><div class="field-label">音色 voice</div><input class="input" id="tts-voice" placeholder="例如：zh-CN-XiaoxiaoNeural"></div>
            <div class="field full"><div class="field-label">API Key（仅保存在本机）</div><input class="input mono" id="tts-key" type="password" placeholder="仅 B / C 档使用，可留空" autocomplete="off"></div>
          </div>
          <div class="field-hint">当前版本的朗读由系统离线 TTS（Windows 语音合成，A 档）实际发声：B / C 档设置会被保存，但不会发送任何正文。A 档语速直接作用于系统朗读。</div>
        </div>`;
      el.appendChild(root);

      const HINTS = {
        A: 'A 档：使用系统离线语音（Windows SAPI）逐段朗读，正文完全不出端，无需配置。',
        B: 'B 档：对接你自建的情感语音服务（如 CosyVoice / Qwen3-TTS 自托管）。当前版本仅保存配置，不实际调用。',
        C: 'C 档：BYOK 对接云端情感语音服务。需开启「网络外发总开关」才会发送正文；当前版本仅保存配置，不实际调用。',
      };
      const tierRow = App.$('#tier-row', root);
      let tier = val('ttsTier', 'A');
      function drawTier() {
        tierRow.querySelectorAll('[data-tier]').forEach(b => b.classList.toggle('on', b.dataset.tier === tier));
        App.$('#tier-hint', root).textContent = HINTS[tier] || HINTS.A;
        const adv = tier !== 'A';
        ['#tts-endpoint', '#tts-voice', '#tts-key'].forEach(s => { const i = App.$(s, root); i.disabled = !adv; i.style.opacity = adv ? '1' : '.5'; });
      }
      const rate = App.$('#tts-rate', root), emotion = App.$('#tts-emotion', root), narr = App.$('#tts-narr', root);
      rate.value = Number(val('ttsRate', 1)); emotion.value = Number(val('ttsEmotion', 0.35)); narr.value = Number(val('ttsNarrDiff', 0.08));
      const showVals = () => {
        App.$('#tts-rate-val', root).textContent = App.fmtRate(rate.value);
        App.$('#tts-emotion-val', root).textContent = Number(emotion.value).toFixed(2);
        App.$('#tts-narr-val', root).textContent = Number(narr.value).toFixed(2);
      };
      showVals(); drawTier();
      const save = (patch) => App.setPrefs(patch);
      rate.addEventListener('input', showVals); rate.addEventListener('change', () => save({ ttsRate: Number(rate.value) }));
      emotion.addEventListener('input', showVals); emotion.addEventListener('change', () => save({ ttsEmotion: Number(emotion.value) }));
      narr.addEventListener('input', showVals); narr.addEventListener('change', () => save({ ttsNarrDiff: Number(narr.value) }));
      const bindSwitch = (sel, key, def) => {
        const el = App.$(sel, root); App.setSwitch(el, val(key, def) ? true : false);
        el.addEventListener('click', () => { const next = !el.classList.contains('on'); App.setSwitch(el, next); save({ [key]: next }); if (key === 'ttsOutbound' && next) App.toast('已开启网络外发开关，请确认服务地址可信'); });
      };
      bindSwitch('#sw-tts-auto', 'ttsAutoPage', true);
      bindSwitch('#sw-tts-prefetch', 'ttsPrefetch', true);
      bindSwitch('#sw-tts-outbound', 'ttsOutbound', false);
      App.$('#tts-endpoint', root).value = val('ttsEndpoint', '');
      App.$('#tts-voice', root).value = val('ttsVoice', '');
      ['#tts-endpoint', '#tts-voice', '#tts-key'].forEach(s => App.$(s, root).addEventListener('change', (e) => save({ [s.slice(1).replace('-', '') === 'ttsendpoint' ? 'ttsEndpoint' : s === '#tts-voice' ? 'ttsVoice' : 'ttsKey']: e.target.value.trim() })));
      tierRow.addEventListener('click', (e) => {
        const b = e.target.closest('[data-tier]'); if (!b) return;
        tier = b.dataset.tier; drawTier(); save({ ttsTier: tier });
        if (tier !== 'A') App.toast('当前版本仅保存 B / C 档配置，实际朗读仍使用 A 档系统离线引擎');
      });
      root.addEventListener('click', (e) => { if (e.target.closest('[data-act="back"]')) App.back('mine'); });
    },
  };
})();
