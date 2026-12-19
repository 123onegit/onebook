/* 导入中心 + 统一导入结果处理（本地电子书 / 书源 JSON / 备份包 / 冲突选择 / Wi-Fi 传书） */
(function () {
  const App = window.App;
  const Pages = App.pages = App.pages || {};

  function stateText(t) {
    switch (t.state) {
      case 'done': return { text: '已完成', cls: 'done' };
      case 'failed': return { text: t.error || '导入失败', cls: 'failed' };
      case 'skipped': return { text: t.error || '已跳过', cls: '' };
      case 'conflict': return { text: t.error || '重复', cls: 'conflict' };
      case 'importing': return { text: `正在导入 ${t.progress || 0}%`, cls: '' };
      default: return { text: t.state, cls: '' };
    }
  }

  function resultSummaryModal(title, lines, extraHtml, actions) {
    return App.modal({
      title,
      bodyHtml: `<div class="modal-text">${lines.map(l => App.esc(l)).join('<br>')}</div>${extraHtml || ''}`,
      actions: actions || [{ label: '好的', value: 'ok', primary: true }],
      width: 480,
    });
  }

  async function showStructuredOutcome(o, fileName) {
    if (o.fatal) { await resultSummaryModal('无法导入该文件', [o.fatal, '', '支持格式：', '· TXT / EPUB 电子书', '· 开源阅读书源 JSON（bookSourceUrl / ruleSearch）', '· 书籍 JSON（bookUrl / name / origin，含书源书籍会自动加入书架）']); return; }
    const lines = [];
    if (o.addedSources + o.updatedSources + o.skippedSources > 0) {
      lines.push('书源：');
      if (o.addedSources) lines.push(`  新增 ${o.addedSources} 个`);
      if (o.updatedSources) lines.push(`  更新 ${o.updatedSources} 个`);
      if (o.skippedSources) lines.push(`  跳过 ${o.skippedSources} 个`);
    }
    if (o.addedBooks + o.existingBooks + o.skippedBooks > 0) {
      lines.push('书籍：');
      if (o.addedBooks) lines.push(`  已加入书架 ${o.addedBooks} 本`);
      if (o.existingBooks) lines.push(`  已在书架 ${o.existingBooks} 本`);
      if (o.skippedBooks) lines.push(`  跳过 ${o.skippedBooks} 本`);
      if (o.addedBookNames && o.addedBookNames.length) lines.push('  已上架：' + o.addedBookNames.slice(0, 6).map(n => `《${n}》`).join(' ') + (o.addedBookNames.length > 6 ? ' 等' : ''));
    }
    if (o.warnings) lines.push(`\n${o.warnings} 处规则提示（不阻断导入，可到书源编辑页测试修正）`);
    const msgs = (o.messages || []).slice(0, 5);
    if (msgs.length) lines.push('', ...msgs.map(m => '· ' + m));
    if (o.messages && o.messages.length > 5) lines.push(`… 另有 ${o.messages.length - 5} 条`);
    const any = o.addedSources + o.updatedSources + o.addedBooks > 0;
    if (any && o.addedBooks === 0 && o.existingBooks === 0) {
      lines.push('', '提示：书源只是搜索/阅读规则，不包含书籍，不会自动新增到书架。', '点击「搜索书籍」按书名搜索并加入书架。');
    }
    if (o.newSourceIds && o.newSourceIds.length) App.api('sources.probe', o.newSourceIds).catch(() => {});
    const r = await App.modal({
      title: any ? '导入完成' : '未导入任何内容',
      bodyHtml: `<div class="modal-text">${lines.map(l => App.esc(l)).join('<br>')}</div>`,
      width: 500,
      actions: [
        { label: '关闭', value: 'close' },
        { label: '搜索书籍', value: 'search' },
        { label: '查看书架', value: 'shelf', primary: any && o.addedBooks > 0 },
      ],
    });
    if (r === 'shelf') App.show('shelf');
    else if (r === 'search') App.show('search', { from: 'shelf' });
  }

  /** 处理导入结果（来自选择文件 / 拖拽 / 扫描文件夹 / Wi-Fi），返回 {books, sources, skipped, failed} */
  App.handleImportResults = async function (results) {
    const sum = { books: 0, sources: 0, skipped: 0, failed: 0, lastError: '', handled: false };
    if (!results || !results.length) return sum;
    // 冲突逐个询问
    const queue = [...results];
    const doneNotes = [];
    while (queue.length) {
      const r = queue.shift();
      if (!r) continue;
      if (r.type === 'need_conflict') {
        const choice = await App.modal({
          title: `《${r.existingTitle}》已在书架`,
          bodyHtml: `<div class="modal-text">检测到相同内容（${App.esc(r.existingSizeText || '')}）。请选择处理方式：</div>`,
          width: 480,
          actions: [
            { label: '取消', value: 'cancel' },
            { label: '跳过（已在书架）', value: 'SKIP' },
            { label: '保留两份（副本以「（副本）」命名）', value: 'KEEP_BOTH' },
            { label: '覆盖已有书籍（保留阅读进度）', value: 'OVERWRITE' },
          ],
        });
        if (!choice || choice === 'cancel') { sum.skipped++; continue; }
        try {
          const res = await App.api('import.conflictResolve', r.token, choice);
          queue.unshift(res);
        } catch (e) { sum.failed++; sum.lastError = (e && e.message) || '导入失败'; }
        continue;
      }
      if (r.type === 'success') { sum.books++; sum.handled = true; doneNotes.push(`已导入《${r.title}》· ${r.chapterCount} 章`); continue; }
      if (r.type === 'duplicated') { sum.skipped++; doneNotes.push(`已跳过：${r.title} 已在书架`); continue; }
      if (r.type === 'failure') { sum.failed++; sum.lastError = r.message || '导入失败'; continue; }
      if (r.type === 'backup') {
        const go = await App.modal({
          title: '检测到 ONEBOOK 备份包', width: 440,
          bodyHtml: `<div class="modal-text">为避免误覆盖当前数据，请到「我的 → 备份恢复」进行恢复。</div>`,
          actions: [{ label: '关闭', value: 'close' }, { label: '去我的', value: 'mine', primary: true }],
        });
        sum.handled = true;
        if (go === 'mine') App.show('mine');
        continue;
      }
      if (r.type === 'plugin') {
        sum.handled = true;
        if (r.ok) { sum.sources += (r.added || 0) + (r.updated || 0); doneNotes.push(`已安装扩展插件「${r.pluginName}」：${r.message}`); }
        else { sum.failed++; sum.lastError = r.message || '插件安装失败'; await resultSummaryModal('插件安装失败', [r.message || '未知错误']); }
        continue;
      }
      if (r.type === 'structured') {
        sum.handled = true;
        const o = r.outcome;
        sum.books += o.addedBooks || 0; sum.sources += (o.addedSources || 0) + (o.updatedSources || 0);
        sum.skipped += (o.skippedSources || 0) + (o.skippedBooks || 0);
        if (o.fatal) sum.failed++;
        await showStructuredOutcome(o, r.fileName);
        continue;
      }
    }
    if (doneNotes.length || sum.failed) {
      const lines = [...doneNotes];
      if (sum.failed > 0) lines.push(`失败 ${sum.failed} 项（${sum.lastError || '未知错误'}）`);
      const title = sum.books > 0 || sum.sources > 0 ? '导入完成' : (sum.failed > 0 ? '导入失败' : '书籍已在书架');
      const body = lines.map(l => App.esc(l)).join('<br>') + (sum.failed > 0 ? '<div class="field-hint" style="margin-top:10px">若是电子书：可尝试转为 UTF-8 编码的 .txt 后重新导入。<br>若是书源 / 书籍数据：请确认文件内容为合法 JSON，且包含 bookSourceUrl / ruleSearch / bookUrl 等字段。</div>' : '');
      if (sum.failed > 0 || doneNotes.length > 1) await App.modal({ title, bodyHtml: `<div class="modal-text">${body}</div>`, width: 460 });
      else App.toast(lines[0]);
    }
    App.EventBus.emit('data:changed');
    return sum;
  };

  App.pickImportFiles = async function () {
    try {
      const res = await App.api('import.chooseFiles');
      if (res.cancelled) return;
      await App.handleImportResults(res.results);
      if (App.state.current.name === 'importcenter') App.refresh();
    } catch (e) { App.toast('导入失败：' + ((e && e.message) || e), 'error'); }
  };

  // ---------------- 导入中心页面 ----------------
  Pages.importcenter = {
    render(el, params) {
      const root = document.createElement('div');
      root.innerHTML = `
        <div class="page-head">
          <button class="icon-btn head-back" data-act="back">${App.ic('back', 22)}</button>
          <div class="page-head-main"><div class="page-title">导入中心</div><div class="page-sub">本地电子书（TXT / EPUB）· 书源 / 书籍 JSON · ONEBOOK 备份包</div></div>
        </div>
        <div class="entry-grid">
          <button class="entry-card" data-act="pick">
            <div class="entry-ic">${App.ic('folder', 21)}</div>
            <div class="entry-title">选择文件</div><div class="entry-sub">支持多选：TXT / EPUB 电子书、书源 JSON、书籍 JSON、备份 zip</div>
          </button>
          <button class="entry-card" data-act="scan">
            <div class="entry-ic" style="background:var(--success-bg);color:var(--success)">${App.ic('file', 21)}</div>
            <div class="entry-title">扫描文件夹</div><div class="entry-sub">递归扫描文件夹内的 .txt / .epub / .json，自动批量导入</div>
          </button>
          <button class="entry-card" data-act="wifi">
            <div class="entry-ic" style="background:var(--warn-bg);color:var(--warn)">${App.ic('wifi', 21)}</div>
            <div class="entry-title">Wi-Fi 传书</div><div class="entry-sub">手机连同一 Wi-Fi 后打开地址上传文件，离开自动关闭</div>
          </button>
        </div>
        <div id="wifi-panel"></div>
        <div class="section-label"><span class="grow">最近导入</span><button class="link muted" data-act="clear-history">清空记录</button></div>
        <div class="list-card" id="task-list"></div>
        <div class="field-hint" style="margin:12px 4px 0">提示：导入完成后书籍立即出现在书架；重复内容会提示「覆盖 / 保留两份 / 跳过」。书源 JSON 只增加书源，不包含书籍内容。</div>`;
      el.appendChild(root);

      const taskList = App.$('#task-list', root);
      const wifiPanel = App.$('#wifi-panel', root);

      async function loadTasks() {
        const tasks = await App.api('import.history');
        if (!tasks.length) {
          taskList.innerHTML = `<div class="empty-state" style="padding:28px 16px"><div class="empty-sub">还没有导入记录</div></div>`;
          return;
        }
        taskList.innerHTML = tasks.map(t => {
          const st = stateText(t);
          return `<div class="task-row"><div class="row-icon ${t.state === 'done' ? 'success' : t.state === 'failed' ? 'danger' : t.state === 'conflict' ? 'warn' : ''}">${App.ic(t.format === 'epub' ? 'file' : 'shelf', 18)}</div>
            <div class="row-main"><div class="task-name">${App.esc(t.name)}</div><div class="task-state ${st.cls}">${App.esc(st.text)}</div></div>
            <div class="muted" style="font-size:11.5px">${App.fmtTime(t.createdAt)}</div></div>`;
        }).join('');
      }

      async function renderWifi() {
        const info = await App.api('wifi.info');
        if (!info.running) { wifiPanel.innerHTML = ''; return; }
        wifiPanel.innerHTML = `<div class="card" style="margin-top:14px">
          <div class="flex items-center gap6" style="gap:8px"><span class="badge success">传书服务已开启</span><span class="muted" style="font-size:12px">10 分钟无操作自动关闭</span></div>
          <div class="mt12">${info.urls.map(u => `<div class="flex items-center gap8 mt8"><div class="wifi-url">${App.esc(u)}</div><button class="btn sm ghost" data-copy="${App.esc(u)}">复制</button></div>`).join('')}</div>
          <div class="field-hint">手机与电脑连接同一 Wi-Fi 后，在手机浏览器打开以上地址，选择或拖入 TXT / EPUB / 书源 JSON 即可上传到电脑。</div>
          ${info.received.length ? `<div class="section-label" style="margin:14px 0 6px">已接收</div>${info.received.map(r => `<div class="flex items-center gap8" style="font-size:12.5px;padding:3px 0"><span class="grow ellipsis">${App.esc(r.name)}</span><span class="${r.ok ? 'badge success' : 'badge danger'}">${App.esc(r.message || (r.ok ? '已完成' : '失败'))}</span></div>`).join('')}` : ''}
          <div class="mt12"><button class="btn sm" data-act="wifi-stop">停止传书</button></div>
        </div>`;
      }

      root.addEventListener('click', async (e) => {
        const copy = e.target.closest('[data-copy]');
        if (copy) { await App.api('app.clipboardWrite', copy.dataset.copy); App.toast('已复制地址'); return; }
        const btn = e.target.closest('[data-act]');
        if (!btn) return;
        const act = btn.dataset.act;
        if (act === 'back') App.back('shelf');
        else if (act === 'pick') App.pickImportFiles();
        else if (act === 'wifi') {
          const info = await App.api('wifi.start');
          if (!info.ok) { App.toast(info.error || info.message || 'Wi-Fi 传书启动失败', 'error'); return; }
          renderWifi();
          if (info.urls && info.urls.length) App.toast('传书服务已开启');
        } else if (act === 'wifi-stop') { await App.api('wifi.stop'); renderWifi(); App.toast('已停止 Wi-Fi 传书'); }
        else if (act === 'scan') {
          btn.disabled = true; App.toast('正在识别文件…');
          try {
            const res = await App.api('import.scanFolder');
            if (res.cancelled) return;
            if (res.empty) { await App.alert('没有可导入的文件', '文件夹中没有可导入的文件（支持 .txt / .epub / .json 书源 / .zip 备份）'); return; }
            const sum = await App.handleImportResults(res.results);
            if (!sum.handled && !sum.skipped && !sum.failed) App.toast('没有可导入的文件');
            await loadTasks();
          } catch (err) { App.toast('扫描失败：' + ((err && err.message) || err), 'error'); }
          finally { btn.disabled = false; }
        } else if (act === 'clear-history') { await App.api('import.clearHistory'); loadTasks(); }
      });

      const onWifi = App.EventBus.on('wifi:state', () => renderWifi());
      const onData = App.EventBus.on('data:changed', () => loadTasks());
      loadTasks();
      renderWifi();
      el.__cleanup = () => { onWifi(); onData(); };
    },
  };
})();
