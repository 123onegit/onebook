/* UI 基础组件：DOM 帮助、Toast、Modal、确认框、右键菜单、格式化 */
(function () {
  const App = window.App = window.App || {};
  const Icons = window.Icons;

  App.esc = function (s) {
    return String(s == null ? '' : s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
  };
  App.ic = (name, size, cls) => Icons.svg(name, size || 20, cls || '');
  App.logo = (size) => Icons.logo(size);
  App.$ = (sel, root) => (root || document).querySelector(sel);
  App.$$ = (sel, root) => Array.from((root || document).querySelectorAll(sel));
  App.h = function (html) {
    const t = document.createElement('template');
    t.innerHTML = String(html).trim();
    return t.content.firstElementChild;
  };
  App.sleep = (ms) => new Promise(r => setTimeout(r, ms));

  App.humanSize = function (bytes) {
    const n = Number(bytes) || 0;
    if (n >= 1073741824) return (n / 1073741824).toFixed(1) + ' GB';
    if (n >= 1048576) return (n / 1048576).toFixed(1) + ' MB';
    if (n >= 1024) return (n / 1024).toFixed(1) + ' KB';
    return n + ' B';
  };
  App.fmtTime = function (ts) {
    if (!ts) return '';
    const d = new Date(ts); const pad = (n) => String(n).padStart(2, '0');
    const now = new Date();
    const sameYear = d.getFullYear() === now.getFullYear();
    const date = `${sameYear ? '' : d.getFullYear() + '-'}${pad(d.getMonth() + 1)}-${pad(d.getDate())}`;
    return `${date} ${pad(d.getHours())}:${pad(d.getMinutes())}`;
  };
  App.fmtClock = function (ts) {
    const d = new Date(ts || Date.now()); const pad = (n) => String(n).padStart(2, '0');
    return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())} ${pad(d.getHours())}:${pad(d.getMinutes())}`;
  };
  App.fmtRate = (v) => `${(Math.round((Number(v) || 1) * 100) / 100)}×`;

  App.colorOf = function (book) {
    let c = book && book.coverColor;
    if (typeof c === 'number') c = '#' + (c >>> 0).toString(16).padStart(8, '0').slice(2);
    if (typeof c !== 'string' || !/^#[0-9a-fA-F]{6}$/.test(c)) c = '#4A6C87';
    return c;
  };
  App.coverHtml = function (book, opts = {}) {
    const title = book.title || '未命名';
    const c = App.colorOf(book);
    const cls = 'cover ' + (opts.cls || '');
    const style = `background:linear-gradient(155deg, ${c} 0%, ${shade(c, -16)} 100%)`;
    const fs = opts.fontSize || (title.length <= 4 ? 17 : title.length <= 8 ? 15 : 13);
    return `<div class="${cls}" style="${style}"><span class="cover-title" style="font-size:${fs}px">${App.esc(title)}</span></div>`;
  };
  function shade(hex, amt) {
    const n = parseInt(hex.slice(1), 16);
    const clamp = (v) => Math.max(0, Math.min(255, v));
    const r = clamp((n >> 16) + amt); const g = clamp(((n >> 8) & 0xff) + amt); const b = clamp((n & 0xff) + amt);
    return '#' + ((1 << 24) + (r << 16) + (g << 8) + b).toString(16).slice(1);
  }

  // ---------- Toast ----------
  App.toast = function (msg, type) {
    const root = document.getElementById('toast-root');
    if (!root) return;
    // 同类消息只保留一条
    const old = Array.from(root.children).find(el => el.dataset.msg === String(msg));
    if (old) old.remove();
    const el = App.h(`<div class="toast ${type === 'error' ? 'error' : ''}" data-msg="${App.esc(msg)}">${type === 'error' ? App.ic('info', 15) : ''}<span>${App.esc(msg)}</span></div>`);
    root.appendChild(el);
    requestAnimationFrame(() => el.classList.add('show'));
    const ttl = type === 'error' ? 3600 : 2400;
    setTimeout(() => { el.classList.remove('show'); setTimeout(() => el.remove(), 220); }, ttl);
  };

  // ---------- Modal ----------
  App.modal = function ({ title, body, bodyHtml, actions, width, onMount, dismissible = true, className = '' }) {
    return new Promise((resolve) => {
      const root = document.getElementById('overlay-root');
      const mask = App.h(`<div class="modal-mask">
        <div class="modal ${className}" role="dialog" aria-modal="true" ${width ? `style="width:${typeof width === 'number' ? width + 'px' : width}"` : ''}>
          <div class="modal-head"><div class="modal-title">${App.esc(title || '')}</div></div>
          <div class="modal-body"></div>
          <div class="modal-actions"></div>
        </div></div>`);
      const bodyEl = App.$('.modal-body', mask);
      if (typeof body === 'string') bodyEl.innerHTML = body;
      else if (body) bodyEl.appendChild(body);
      if (bodyHtml) bodyEl.innerHTML = bodyHtml;
      const actionsEl = App.$('.modal-actions', mask);
      let closed = false;
      const close = (val) => {
        if (closed) return; closed = true;
        document.removeEventListener('keydown', onKey, true);
        mask.classList.remove('show');
        setTimeout(() => mask.remove(), 160);
        resolve(val === undefined ? null : val);
      };
      mask.__close = close;
      (actions || [{ label: '好的', value: 'ok', primary: true }]).forEach((a) => {
        const btn = App.h(`<button class="btn ${a.primary ? 'primary' : ''} ${a.danger ? 'danger' : ''} ${a.kind === 'text' ? 'text' : ''}">${App.esc(a.label)}</button>`);
        btn.addEventListener('click', () => {
          if (a.onClick) { const r = a.onClick(bodyEl, close); if (r === false) return; }
          close(a.value !== undefined ? a.value : a.label);
        });
        actionsEl.appendChild(btn);
      });
      const onKey = (e) => { if (e.key === 'Escape' && dismissible) { e.stopPropagation(); close(null); } };
      document.addEventListener('keydown', onKey, true);
      if (dismissible) mask.addEventListener('mousedown', (e) => { if (e.target === mask) close(null); });
      root.appendChild(mask);
      requestAnimationFrame(() => mask.classList.add('show'));
      if (onMount) onMount(bodyEl, close, mask);
      const firstInput = bodyEl.querySelector('input,textarea');
      if (firstInput) setTimeout(() => firstInput.focus(), 40);
    });
  };

  App.alert = function (title, message, okText) {
    return App.modal({ title, bodyHtml: `<div class="modal-text">${App.esc(message).replace(/\n/g, '<br>')}</div>`, actions: [{ label: okText || '好的', value: true, primary: true }] });
  };

  App.confirm = function ({ title, message, okText = '确定', cancelText = '取消', danger = false }) {
    return App.modal({
      title,
      bodyHtml: `<div class="modal-text">${App.esc(message || '').replace(/\n/g, '<br>')}</div>`,
      actions: [{ label: cancelText, value: false }, { label: okText, value: true, primary: !danger, danger }],
    }).then(v => v === true);
  };

  App.prompt = function ({ title, label, placeholder = '', value = '', okText = '确定', multiline = false, hint = '' }) {
    const field = multiline
      ? `<textarea class="input" id="prompt-input" rows="4" placeholder="${App.esc(placeholder)}">${App.esc(value)}</textarea>`
      : `<input class="input" id="prompt-input" placeholder="${App.esc(placeholder)}" value="${App.esc(value)}">`;
    return App.modal({
      title,
      bodyHtml: `${label ? `<div class="field-label">${App.esc(label)}</div>` : ''}${field}${hint ? `<div class="field-hint">${App.esc(hint)}</div>` : ''}`,
      actions: [
        { label: '取消', value: null },
        { label: okText, primary: true, onClick: (body, close) => { const v = body.querySelector('#prompt-input').value; close(v); return false; } },
      ],
      onMount: (body) => {
        const input = body.querySelector('#prompt-input');
        if (!multiline) input.addEventListener('keydown', (e) => {
          if (e.key === 'Enter') { e.preventDefault(); const v = input.value; const m = body.closest('.modal-mask'); if (m && m.__close) m.__close(v); }
        });
      },
    });
  };

  // ---------- 右键 / 下拉菜单 ----------
  App.ctxMenu = function (x, y, items) {
    closeCtxMenu();
    const el = App.h(`<div class="ctx-menu"></div>`);
    for (const it of items) {
      if (it === 'sep' || it.sep) { el.appendChild(App.h('<div class="ctx-sep"></div>')); continue; }
      const row = App.h(`<button class="ctx-item ${it.danger ? 'danger' : ''} ${it.disabled ? 'disabled' : ''}">${it.icon ? App.ic(it.icon, 16) : '<span class="ctx-ico-gap"></span>'}<span>${App.esc(it.label)}</span></button>`);
      if (it.disabled) row.disabled = true;
      else row.addEventListener('click', () => { closeCtxMenu(); setTimeout(() => it.onClick && it.onClick(), 0); });
      el.appendChild(row);
    }
    document.body.appendChild(el);
    const rect = el.getBoundingClientRect();
    const px = Math.min(x, window.innerWidth - rect.width - 8);
    const py = Math.min(y, window.innerHeight - rect.height - 8);
    el.style.left = Math.max(8, px) + 'px';
    el.style.top = Math.max(8, py) + 'px';
    requestAnimationFrame(() => el.classList.add('show'));
  };
  function closeCtxMenu() { document.querySelectorAll('.ctx-menu').forEach(e => e.remove()); }
  document.addEventListener('mousedown', (e) => { if (!e.target.closest('.ctx-menu')) closeCtxMenu(); }, true);
  document.addEventListener('scroll', closeCtxMenu, true);
  window.addEventListener('blur', closeCtxMenu);
  window.addEventListener('resize', closeCtxMenu);
  App.closeCtxMenu = closeCtxMenu;

  // ---------- 其它 ----------
  App.setSwitch = function (el, on) { el.classList.toggle('on', !!on); el.setAttribute('aria-checked', on ? 'true' : 'false'); };
  App.EventBus = {
    map: {},
    on(ev, cb) { (this.map[ev] = this.map[ev] || []).push(cb); return () => { this.map[ev] = (this.map[ev] || []).filter(f => f !== cb); }; },
    emit(ev, payload) { for (const f of (this.map[ev] || [])) { try { f(payload); } catch (e) { console.error(e); } } },
  };
})();
