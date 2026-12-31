/* ONEBOOK 官网留言页：邮箱验证码 + 留言提交 */
(function () {
  'use strict';

  var form = document.getElementById('fbForm');
  if (!form) return;

  var emailEl = document.getElementById('fbEmail');
  var codeEl = document.getElementById('fbCode');
  var contentEl = document.getElementById('fbContent');
  var hpEl = document.getElementById('fbHp');
  var countEl = document.getElementById('fbCount');
  var statusEl = document.getElementById('fbStatus');
  var sendBtn = document.getElementById('fbSendCode');
  var submitBtn = document.getElementById('fbSubmit');
  var doneEl = document.getElementById('fbDone');
  var againBtn = document.getElementById('fbAgain');

  var EMAIL_RE = /^[^\s@]+@[^\s@]+\.[^\s@]{2,}$/;
  var COOLDOWN_KEY = 'ob_fb_cd_until';
  var EMAIL_KEY = 'ob_fb_email';
  var cdTimer = null;

  /* ---------------- 提示 ---------------- */
  function setStatus(text, type) {
    statusEl.textContent = text || '';
    statusEl.className = 'fb-status' + (type ? ' ' + type : '');
  }

  /* ---------------- 本地记忆（仅邮箱与冷却时间） ---------------- */
  function storeGet(key) {
    try { return window.localStorage.getItem(key); } catch (e) { return null; }
  }
  function storeSet(key, val) {
    try { window.localStorage.setItem(key, val); } catch (e) { /* 隐私模式忽略 */ }
  }

  /* ---------------- 冷却倒计时 ---------------- */
  function setCooldown(seconds) {
    var until = Date.now() + seconds * 1000;
    storeSet(COOLDOWN_KEY, String(until));
    tickCooldown();
  }
  function tickCooldown() {
    clearTimeout(cdTimer);
    var until = Number(storeGet(COOLDOWN_KEY) || 0);
    var left = Math.ceil((until - Date.now()) / 1000);
    if (left > 0) {
      sendBtn.disabled = true;
      sendBtn.textContent = '重新发送 ' + left + 's';
      cdTimer = setTimeout(tickCooldown, 1000);
    } else {
      sendBtn.disabled = false;
      sendBtn.textContent = '发送验证码';
    }
  }

  /* ---------------- 与后端交互 ---------------- */
  function getChallenge() {
    return fetch('/api/feedback/challenge', { cache: 'no-store', credentials: 'same-origin' })
      .then(function (res) { return res.json(); })
      .then(function (data) {
        if (!data || !data.ok || !data.cid) throw new Error('无法连接留言服务，请稍后再试');
        return data;
      });
  }

  function postWithChallenge(path, payload) {
    var attempt = function (retried) {
      return getChallenge().then(function (ch) {
        return fetch(path, {
          method: 'POST',
          cache: 'no-store',
          credentials: 'same-origin',
          headers: {
            'Content-Type': 'application/json',
            'X-OB-Cid': ch.cid,
            'X-OB-Ts': String(ch.ts),
            'X-OB-Nonce': ch.nonce,
            'X-OB-Sign': ch.sign
          },
          body: JSON.stringify(payload)
        }).then(function (res) {
          return res.json().catch(function () { return null; }).then(function (data) {
            if (data && data.code === 'CHALLENGE' && !retried) return attempt(true);
            if (!data) throw new Error('服务返回异常（HTTP ' + res.status + '），请稍后再试');
            if (!res.ok || data.ok === false) {
              var err = new Error(data.error || '请求失败，请稍后再试');
              err.code = data.code;
              err.retryAfter = data.retryAfter;
              throw err;
            }
            return data;
          });
        });
      });
    };
    return attempt(false);
  }

  /* ---------------- 发送验证码 ---------------- */
  function validEmail() {
    var email = emailEl.value.trim();
    if (!email) { setStatus('请先填写邮箱地址', 'err'); emailEl.focus(); return null; }
    if (!EMAIL_RE.test(email) || email.length > 254) { setStatus('邮箱格式不正确，请检查后重试', 'err'); emailEl.focus(); return null; }
    return email;
  }

  sendBtn.addEventListener('click', function () {
    var email = validEmail();
    if (!email) return;
    if (sendBtn.disabled) return;
    sendBtn.disabled = true;
    sendBtn.textContent = '发送中…';
    setStatus('正在发送验证码…', '');
    postWithChallenge('/api/feedback/code', { email: email }).then(function (data) {
      storeSet(EMAIL_KEY, email);
      setCooldown(Number(data.retryAfter) || 60);
      setStatus('验证码已发送至 ' + email + '，10 分钟内有效，请查收邮箱（也看看垃圾邮件箱）。', 'ok');
      codeEl.focus();
    }).catch(function (err) {
      if (err.code === 'COOLDOWN' && err.retryAfter) {
        setCooldown(err.retryAfter);
        setStatus(err.message, 'err');
      } else {
        sendBtn.disabled = false;
        sendBtn.textContent = '发送验证码';
        setStatus(err.message || '验证码发送失败，请稍后再试', 'err');
      }
    });
  });

  /* ---------------- 输入限制 ---------------- */
  codeEl.addEventListener('input', function () {
    var digits = codeEl.value.replace(/\D+/g, '').slice(0, 6);
    if (digits !== codeEl.value) codeEl.value = digits;
  });
  contentEl.addEventListener('input', function () {
    countEl.textContent = String(contentEl.value.length);
  });

  /* ---------------- 提交留言 ---------------- */
  form.addEventListener('submit', function (e) {
    e.preventDefault();
    if (submitBtn.disabled) return;
    var email = validEmail();
    if (!email) return;
    var code = codeEl.value.trim();
    if (!/^\d{6}$/.test(code)) {
      setStatus('请输入 6 位数字验证码', 'err');
      codeEl.focus();
      return;
    }
    var content = contentEl.value.replace(/\r\n/g, '\n').trim();
    if (content.length < 2) {
      setStatus('留言内容太短了，至少写 2 个字', 'err');
      contentEl.focus();
      return;
    }

    submitBtn.disabled = true;
    submitBtn.textContent = '提交中…';
    setStatus('正在提交留言…', '');
    postWithChallenge('/api/feedback/submit', {
      email: email,
      code: code,
      content: content,
      hp: hpEl ? hpEl.value : ''
    }).then(function () {
      storeSet(EMAIL_KEY, email);
      setStatus('', '');
      form.hidden = true;
      doneEl.hidden = false;
      codeEl.value = '';
      contentEl.value = '';
      countEl.textContent = '0';
      clearTimeout(cdTimer);
    }).catch(function (err) {
      setStatus(err.message || '提交失败，请稍后再试', 'err');
      if (err.code === 'CODE_WRONG' || err.code === 'CODE_FORMAT') codeEl.focus();
      if (err.code === 'CODE_EXPIRED' || err.code === 'CODE_LOCKED') {
        codeEl.value = '';
        codeEl.focus();
      }
    }).finally(function () {
      submitBtn.disabled = false;
      submitBtn.textContent = '提交留言';
    });
  });

  againBtn.addEventListener('click', function () {
    doneEl.hidden = true;
    form.hidden = false;
    setStatus('', '');
    tickCooldown();
    emailEl.focus();
  });

  /* ---------------- 留言板（只展示审核通过的留言） ---------------- */
  var boardEl = document.getElementById('fbBoard');
  if (boardEl) {
    var boardEmpty = document.getElementById('fbBoardEmpty');
    var boardMore = document.getElementById('fbBoardMore');
    var boardTotal = document.getElementById('fbBoardTotal');
    var boardPage = 0;
    var boardPages = 1;
    var boardLoading = false;

    var esc = function (s) {
      return String(s == null ? '' : s).replace(/[&<>"']/g, function (m) {
        return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[m];
      });
    };
    var fmtDate = function (iso) {
      var d = new Date(iso);
      if (isNaN(d.getTime())) return '';
      try {
        return d.toLocaleDateString('zh-CN', { timeZone: 'Asia/Shanghai', year: 'numeric', month: '2-digit', day: '2-digit' });
      } catch (e) {
        return d.toLocaleDateString();
      }
    };

    var loadBoard = function () {
      if (boardLoading || boardPage >= boardPages) return;
      boardLoading = true;
      if (boardMore) { boardMore.disabled = true; boardMore.textContent = '加载中…'; }
      fetch('/api/feedback/board?page=' + (boardPage + 1) + '&size=9', { cache: 'no-store', credentials: 'same-origin' })
        .then(function (res) { return res.json(); })
        .then(function (data) {
          if (!data || !data.ok) throw new Error('bad response');
          boardPage = data.page;
          boardPages = data.pages;
          if (data.page === 1) boardEl.innerHTML = '';
          boardEl.insertAdjacentHTML('beforeend', data.items.map(function (it) {
            return '<article class="fb-post">' +
              '<p class="fb-post-text">' + esc(it.content) + '</p>' +
              '<footer class="fb-post-foot">' +
                '<span class="fb-post-mail">' + esc(it.email) + '</span>' +
                '<time datetime="' + esc(it.createdAt) + '">' + esc(fmtDate(it.createdAt)) + '</time>' +
              '</footer>' +
            '</article>';
          }).join(''));
          if (boardEmpty) boardEmpty.hidden = data.total > 0;
          if (boardTotal) {
            boardTotal.hidden = data.total <= 0;
            boardTotal.textContent = '共 ' + data.total + ' 条公开留言';
          }
          if (boardMore) boardMore.hidden = boardPage >= boardPages;
        })
        .catch(function () {
          if (boardPage === 0 && boardEmpty) {
            boardEmpty.hidden = false;
            boardEmpty.textContent = '留言板加载失败，请稍后再试。';
          }
        })
        .finally(function () {
          boardLoading = false;
          if (boardMore) { boardMore.disabled = false; boardMore.textContent = '加载更多留言'; }
        });
    };

    if (boardMore) boardMore.addEventListener('click', loadBoard);
    loadBoard();
  }

  /* ---------------- 初始化 ---------------- */
  var savedEmail = storeGet(EMAIL_KEY);
  if (savedEmail && EMAIL_RE.test(savedEmail)) emailEl.value = savedEmail;
  tickCooldown();
})();
