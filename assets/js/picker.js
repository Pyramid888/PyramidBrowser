new Promise(function (resolve) {
  var MSG = '__MSG__';
  var hl = document.createElement('div');
  hl.style.cssText = 'position:fixed;z-index:2147483646;pointer-events:none;border:2px solid #ff3b6b;background:rgba(255,59,107,.18);border-radius:4px;display:none;';
  var banner = document.createElement('div');
  banner.textContent = MSG;
  banner.style.cssText = 'position:fixed;left:50%;top:12px;transform:translateX(-50%);z-index:2147483647;background:#241b3a;color:#fff;font:600 14px sans-serif;padding:10px 16px;border-radius:22px;box-shadow:0 4px 16px rgba(0,0,0,.4);';
  var cancel = document.createElement('span');
  cancel.textContent = '  ✕';
  cancel.style.cssText = 'cursor:pointer;margin-left:8px;';
  banner.appendChild(cancel);
  document.documentElement.appendChild(hl);
  document.documentElement.appendChild(banner);
  var current = null;
  function selectorOf(el) {
    if (el.id && document.querySelectorAll('#' + CSS.escape(el.id)).length === 1) return '#' + CSS.escape(el.id);
    var parts = [];
    while (el && el.nodeType === 1 && el !== document.documentElement) {
      var part = el.nodeName.toLowerCase();
      if (el.id) { parts.unshift(part + '#' + CSS.escape(el.id)); break; }
      var cls = (el.className && typeof el.className === 'string') ? el.className.trim().split(/\s+/).filter(function (c) { return c && !/^\d|:/.test(c); }).slice(0, 2) : [];
      if (cls.length) part += '.' + cls.map(function (c) { return CSS.escape(c); }).join('.');
      var sib = el.parentNode ? Array.prototype.filter.call(el.parentNode.children, function (s) { return s.nodeName === el.nodeName; }) : [];
      if (sib.length > 1) part += ':nth-of-type(' + (sib.indexOf(el) + 1) + ')';
      parts.unshift(part);
      el = el.parentNode;
    }
    return parts.join(' > ');
  }
  function pick(x, y) {
    var el = document.elementFromPoint(x, y);
    if (!el || el === banner || banner.contains(el) || el === hl) return null;
    return el;
  }
  function show(el) {
    current = el;
    if (!el) { hl.style.display = 'none'; return; }
    var r = el.getBoundingClientRect();
    hl.style.display = 'block';
    hl.style.left = r.left + 'px'; hl.style.top = r.top + 'px';
    hl.style.width = r.width + 'px'; hl.style.height = r.height + 'px';
  }
  function done(v) {
    document.removeEventListener('mousemove', mm, true);
    document.removeEventListener('click', ck, true);
    document.removeEventListener('touchstart', ts, true);
    document.removeEventListener('touchend', te, true);
    document.removeEventListener('keydown', kd, true);
    hl.remove(); banner.remove();
    resolve(v);
  }
  function mm(e) { show(pick(e.clientX, e.clientY)); }
  function ck(e) {
    if (e.target === cancel) { done(''); return; }
    e.preventDefault(); e.stopPropagation();
    var el = pick(e.clientX, e.clientY);
    if (el) done(selectorOf(el));
  }
  var tapEl = null;
  function ts(e) {
    var t = e.touches[0];
    if (e.target === cancel) { done(''); return; }
    tapEl = pick(t.clientX, t.clientY);
    show(tapEl);
    e.preventDefault(); e.stopPropagation();
  }
  function te(e) {
    e.preventDefault(); e.stopPropagation();
    if (tapEl) done(selectorOf(tapEl));
  }
  function kd(e) { if (e.key === 'Escape') done(''); }
  document.addEventListener('mousemove', mm, true);
  document.addEventListener('click', ck, true);
  document.addEventListener('touchstart', ts, { capture: true, passive: false });
  document.addEventListener('touchend', te, { capture: true, passive: false });
  document.addEventListener('keydown', kd, true);
})
