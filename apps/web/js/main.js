(function () {
  'use strict';

  /* 顶栏滚动阴影 */
  var header = document.querySelector('.site-header');
  if (header) {
    var onScroll = function () {
      header.classList.toggle('scrolled', window.scrollY > 8);
    };
    onScroll();
    window.addEventListener('scroll', onScroll, { passive: true });
  }

  /* 移动端菜单 */
  var toggle = document.querySelector('.nav-toggle');
  var nav = document.getElementById('nav');
  if (toggle && nav) {
    var setOpen = function (open) {
      nav.classList.toggle('open', open);
      toggle.setAttribute('aria-expanded', open ? 'true' : 'false');
      toggle.setAttribute('aria-label', open ? '关闭菜单' : '打开菜单');
    };
    toggle.addEventListener('click', function () {
      setOpen(!nav.classList.contains('open'));
    });
    nav.addEventListener('click', function (e) {
      if (e.target.closest('a')) setOpen(false);
    });
    document.addEventListener('click', function (e) {
      if (!nav.contains(e.target) && !toggle.contains(e.target)) setOpen(false);
    });
    document.addEventListener('keydown', function (e) {
      if (e.key === 'Escape') setOpen(false);
    });
  }

  /* 复制 SHA-256（一页可能有多个校验值，统一绑定所有 .copy-btn） */
  var copyBtns = document.querySelectorAll('.copy-btn');
  if (copyBtns.length) {
    var copyText = function (text) {
      if (navigator.clipboard && window.isSecureContext) {
        return navigator.clipboard.writeText(text);
      }
      return new Promise(function (resolve, reject) {
        var ta = document.createElement('textarea');
        ta.value = text;
        ta.setAttribute('readonly', '');
        ta.style.position = 'fixed';
        ta.style.opacity = '0';
        document.body.appendChild(ta);
        ta.select();
        try {
          document.execCommand('copy') ? resolve() : reject(new Error('copy failed'));
        } catch (err) {
          reject(err);
        } finally {
          document.body.removeChild(ta);
        }
      });
    };

    Array.prototype.forEach.call(copyBtns, function (copyBtn) {
      copyBtn.addEventListener('click', function () {
        var target = document.querySelector(copyBtn.getAttribute('data-copy'));
        if (!target) return;
        var label = copyBtn.querySelector('span');
        copyText(target.textContent.trim()).then(function () {
          copyBtn.classList.add('done');
          if (label) label.textContent = '已复制';
          clearTimeout(copyBtn._timer);
          copyBtn._timer = setTimeout(function () {
            copyBtn.classList.remove('done');
            if (label) label.textContent = '复制';
          }, 1800);
        }).catch(function () {
          if (label) label.textContent = '请手动复制';
        });
      });
    });
  }

  /* 友情链接：外链统一新标签打开、不带 nofollow；空列表时隐藏整块 */
  var friendBox = document.getElementById('friend-links');
  if (friendBox) {
    var friendShell = friendBox.closest('.footer-friends');
    var syncFriendLinks = function () {
      var anchors = friendBox.querySelectorAll('a');
      Array.prototype.forEach.call(anchors, function (a) {
        a.setAttribute('target', '_blank');
        var rel = (a.getAttribute('rel') || '').split(/\s+/).filter(function (token) {
          if (!token) return false;
          var lower = token.toLowerCase();
          return lower !== 'nofollow' && lower !== 'noopener' && lower !== 'noreferrer';
        });
        rel.push('noopener');
        a.setAttribute('rel', rel.join(' '));
      });
      if (friendShell) friendShell.hidden = anchors.length === 0;
    };
    syncFriendLinks();
    if ('MutationObserver' in window) {
      new MutationObserver(syncFriendLinks).observe(friendBox, { childList: true, subtree: true });
    }
  }

  /* 滚动入场 */
  var items = document.querySelectorAll('.reveal');
  if (!('IntersectionObserver' in window)) {
    Array.prototype.forEach.call(items, function (el) { el.classList.add('in'); });
    return;
  }
  var io = new IntersectionObserver(function (entries) {
    entries.forEach(function (entry) {
      if (entry.isIntersecting) {
        entry.target.classList.add('in');
        io.unobserve(entry.target);
      }
    });
  }, { rootMargin: '0px 0px -8% 0px', threshold: 0.06 });
  Array.prototype.forEach.call(items, function (el) { io.observe(el); });
})();
