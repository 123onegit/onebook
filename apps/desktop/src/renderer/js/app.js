/* 应用外壳：启动、侧栏导航、页面路由、菜单动作、拖拽导入、合规提示 */
(function () {
  const App = window.App;
  App.pages = App.pages || {};
  App.state = { info: null, prefs: {}, current: { name: 'shelf', params: {} }, history: [] };
  let viewEl = null; let sidebarEl = null;

  App.api = function (method, ...args) { return window.api.call(method, ...args); };
  App.setPrefs = async function (patch) {
    App.state.prefs = await App.api('app.setPrefs', patch);
    return App.state.prefs;
  };
  App.refreshPrefs = async function () { App.state.prefs = await App.api('app.prefs'); return App.state.prefs; };

  const NAV_ITEMS = [
    { key: 'shelf', label: '书架', icon: 'shelf' },
    { key: 'store', label: '书城', icon: 'sources' },
    { key: 'sources', label: '书源管理', icon: 'code' },
    { key: 'mine', label: '我的', icon: 'mine' },
  ];

  App.renderSidebar = function () {
    sidebarEl.innerHTML = `
      <div class="brand">
        <div class="brand-mark">${App.logo(34)}</div>
        <div><div class="brand-name">ONEBOOK</div><div class="brand-sub">本地导入与书源版</div></div>
      </div>
      <nav class="nav">
        ${NAV_ITEMS.map(n => `<button class="nav-item" data-nav="${n.key}">${App.ic(n.icon, 19)}<span>${n.label}</span></button>`).join('')}
      </nav>
      <div class="sidebar-spacer"></div>
      <div class="privacy-card">
        <div class="privacy-title">${App.ic('shield', 15)}<span>本地优先</span></div>
        <div class="privacy-sub">无账号 · 无会员 · 无云端同步 · 无遥测上报</div>
      </div>`;
    sidebarEl.querySelectorAll('.nav-item').forEach(btn => {
      btn.addEventListener('click', () => {
        const key = btn.dataset.nav;
        if (key === 'sources') App.show('store', { tab: 'manage' });
        else if (key === 'store') App.show('store', { tab: 'store' });
        else App.show(key);
      });
    });
    App.setActiveNav(App.state.current.nav || App.state.current.name);
  };

  App.setActiveNav = function (key) {
    if (!sidebarEl) return;
    sidebarEl.querySelectorAll('.nav-item').forEach(b => b.classList.toggle('on', b.dataset.nav === key));
  };

  /** 路由：name 为 App.pages 中注册的页面；opts.replace 不压栈；opts.history 忽略 */
  App.show = async function (name, params = {}, opts = {}) {
    const page = App.pages[name];
    if (!page) { console.error('未知页面', name); return; }
    if (!opts.replace && !opts.fromHistory) {
      const cur = App.state.current;
      if (cur && cur.name && !opts.replace) App.state.history.push({ name: cur.name, params: cur.params, nav: cur.nav });
      if (App.state.history.length > 20) App.state.history.splice(0, App.state.history.length - 20);
    }
    App.closeCtxMenu && App.closeCtxMenu();
    const navKey = params.nav || page.nav || name;
    App.state.current = { name, params, nav: navKey };
    document.body.classList.toggle('no-sidebar', !!page.hideSidebar);
    if (App.state.info && App.state.info.prefs) { /* noop */ }
    App.setActiveNav(navKey);
    viewEl.innerHTML = '';
    viewEl.scrollTop = 0;
    document.getElementById('main').scrollTop = 0;
    try {
      await page.render(viewEl, params);
    } catch (e) {
      console.error(e);
      viewEl.innerHTML = `<div class="empty-state"><div class="empty-title">页面加载失败</div><div class="empty-sub">${App.esc((e && e.message) || e)}</div><button class="btn primary" onclick="location.reload()">重新加载</button></div>`;
    }
  };

  App.back = function (fallbackName = 'shelf', fallbackParams = {}) {
    const prev = App.state.history.pop();
    if (prev) App.show(prev.name, prev.params, { fromHistory: true });
    else App.show(fallbackName, fallbackParams, { replace: true });
  };

  /** 当前页刷新 */
  App.refresh = function () {
    const cur = App.state.current;
    if (!cur) return;
    App.show(cur.name, cur.params, { replace: true });
  };

  // ---------- 合规提示 ----------
  async function ensureCompliance() {
    if (App.state.prefs.complianceAgreed === true) return true;
    const bodyHtml = `
      <div class="compliance-body">
        <p>欢迎使用 ONEBOOK。</p>
        <p>本应用是一款纯工具型阅读器：不提供任何书籍内容与书源，不要求注册登录。</p>
        <ol>
          <li>请仅导入您拥有合法权利的本地文件；</li>
          <li>书源规则需您自行配置，请确保来源合法，勿用于破解 DRM 或绕过付费墙；</li>
          <li>本应用不采集、不上报任何用户数据。</li>
        </ol>
        <p class="compliance-foot">点击「同意并继续」即表示您已知悉并遵守上述约定。</p>
      </div>`;
    const res = await App.modal({
      title: '版权与合规提示', bodyHtml, dismissible: false, width: 460,
      actions: [{ label: '退出', value: 'exit' }, { label: '同意并继续', value: 'agree', primary: true }],
    });
    if (res !== 'agree') { window.close(); return false; }
    await App.setPrefs({ complianceAgreed: true });
    return true;
  }

  // ---------- 拖拽导入 ----------
  function initDragDrop() {
    const overlay = document.getElementById('drop-overlay');
    let depth = 0;
    const hasFiles = (e) => e.dataTransfer && Array.from(e.dataTransfer.types || []).includes('Files');
    window.addEventListener('dragenter', (e) => { if (!hasFiles(e)) return; e.preventDefault(); depth++; overlay.classList.remove('hidden'); });
    window.addEventListener('dragover', (e) => { if (!hasFiles(e)) return; e.preventDefault(); e.dataTransfer.dropEffect = 'copy'; });
    window.addEventListener('dragleave', (e) => { if (!hasFiles(e)) return; depth = Math.max(0, depth - 1); if (depth === 0) overlay.classList.add('hidden'); });
    window.addEventListener('drop', async (e) => {
      if (!hasFiles(e)) return; e.preventDefault(); depth = 0; overlay.classList.add('hidden');
      if (document.body.classList.contains('reading')) { App.toast('阅读中不处理拖入文件，请先退出阅读'); return; }
      const files = Array.from(e.dataTransfer.files || []);
      if (!files.length) return;
      const paths = [];
      for (const f of files) { try { const p = await window.api.pathForFile(f); if (p) paths.push(p); } catch (_) { /* ignore */ } }
      if (!paths.length) { App.toast('无法读取拖入的文件', 'error'); return; }
      try {
        const results = await App.api('import.paths', paths, 'ASK');
        await App.handleImportResults(results);
      } catch (err) { App.toast('导入失败：' + ((err && err.message) || err), 'error'); }
    });
  }

  // ---------- 主进程事件 ----------
  function initEvents() {
    window.api.on('menu:action', async (action) => {
      if (action === 'import') App.pages.importcenter && App.pages.importcenter.pickFiles();
      else if (action === 'import-source') App.pages.store && App.pages.store.importSource();
      else if (action === 'search') { if (!document.body.classList.contains('reading')) App.show('search', { from: App.state.current.nav || 'shelf' }); }
      else if (action === 'about') App.showAbout && App.showAbout();
      else if (action.startsWith('nav:')) {
        const key = action.slice(4);
        if (document.body.classList.contains('reading')) return;
        if (key === 'store') App.show('store', { tab: 'store' });
        else if (key === 'sources') App.show('store', { tab: 'manage' });
        else App.show(key);
      }
    });
    window.api.on('wifi:state', (info) => App.EventBus.emit('wifi:state', info));
    App.EventBus.on('nav', (name, params) => App.show(name, params || {}));
  }

  async function init() {
    viewEl = document.getElementById('view');
    sidebarEl = document.getElementById('sidebar');
    try { App.state.info = await App.api('app.info'); App.state.prefs = App.state.info.prefs || {}; }
    catch (e) { document.body.innerHTML = `<div style="padding:40px">应用初始化失败：${App.esc(e && e.message || e)}</div>`; return; }
    const ok = await ensureCompliance();
    if (!ok) return;
    App.renderSidebar();
    initEvents();
    initDragDrop();
    const dropIc = document.getElementById('drop-ic');
    if (dropIc) dropIc.innerHTML = App.ic('upload', 28);
    await App.show('shelf', {}, { replace: true });
  }

  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', init);
  else init();
})();
