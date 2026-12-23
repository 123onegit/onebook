/*
 * Friend Link Manager — embeddable widget.
 *
 * Two ways to use it:
 *
 * 1) Public pull (tool must be publicly reachable):
 *    <div id="friend-links"></div>
 *    <script src="https://your-tool/api/v1/public/friend-links.js"
 *            data-token="SITE_PUBLIC_TOKEN"
 *            data-target="#friend-links"></script>
 *
 * 2) Static same-origin (local-only tool; files uploaded by SFTP):
 *    <div id="friend-links"></div>
 *    <script src="/friend-links.js"
 *            data-source="/friend-links.json"
 *            data-target="#friend-links"></script>
 *
 * The widget is deliberately tiny and dependency-free. It renders a plain
 * <ul>/<a> list, escapes names via textContent, only accepts http/https links,
 * opens links in a new tab (no nofollow), and fails silently: a CORS/429/network
 * error must never break the host page.
 */
(function () {
  'use strict';

  function start() {
    var script = document.currentScript;
    if (!script) {
      var scripts = document.querySelectorAll('script[data-token],script[data-source]');
      script = scripts.length ? scripts[scripts.length - 1] : null;
    }
    if (!script) return;

    var token = script.getAttribute('data-token');
    var source = script.getAttribute('data-source');
    if (!token && !source) return;

    var endpoint;
    if (source) {
      endpoint = new URL(source, window.location.href).href;
    } else {
      var src = script.src || '';
      var marker = '/friend-links.js';
      var at = src.indexOf(marker);
      endpoint = at >= 0
        ? src.slice(0, at) + '/friend-links/' + encodeURIComponent(token)
        : '/api/v1/public/friend-links/' + encodeURIComponent(token);
    }

    var selector = script.getAttribute('data-target');
    var container = selector ? document.querySelector(selector) : null;

    function render(payload) {
      var data = payload && payload.data ? payload.data : payload;
      var links = data && data.links ? data.links : [];
      if (!Array.isArray(links)) links = [];

      var list = document.createElement('ul');
      list.className = 'friend-links';

      links.forEach(function (link) {
        if (!link || !link.url) return;
        var href;
        try {
          href = new URL(String(link.url), window.location.href);
        } catch (err) {
          return;
        }
        if (href.protocol !== 'http:' && href.protocol !== 'https:') return;

        var item = document.createElement('li');
        var anchor = document.createElement('a');
        anchor.href = href.href;
        anchor.textContent = link.name ? String(link.name) : href.href;
        anchor.target = '_blank';
        anchor.rel = 'noopener';
        item.appendChild(anchor);
        list.appendChild(item);
      });

      if (container) {
        container.replaceChildren(list);
        return;
      }
      if (list.childNodes.length > 0 && script.parentNode) {
        script.parentNode.insertBefore(list, script.nextSibling);
      }
    }

    function load() {
      if (typeof fetch !== 'function') return;
      var glue = endpoint.indexOf('?') >= 0 ? '&' : '?';
      fetch(endpoint + glue + '_fl=' + Date.now(), { credentials: 'omit', cache: 'no-store' })
        .then(function (response) {
          if (!response.ok) return null;
          return response.json();
        })
        .then(function (payload) {
          if (payload) render(payload);
        })
        .catch(function () {
          /* silent by design */
        });
    }

    window.FriendLinks = { reload: load };
    load();

    // 远程改完 friend-links.json 后，已打开的页面最迟 1 分钟内自动跟上
    setInterval(function () {
      if (!document.hidden) load();
    }, 60000);
    document.addEventListener('visibilitychange', function () {
      if (!document.hidden) load();
    });
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', start, { once: true });
  } else {
    start();
  }
})();
