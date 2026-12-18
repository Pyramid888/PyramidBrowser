/// Scripts JavaScript embarqués (injectés par les moteurs natifs).
class PyramidScripts {
  /// Anti-fingerprinting : bruit sur Canvas / AudioContext / WebGL, valeurs matérielles génériques.
  static const String fingerprint = r'''
(function () {
  if (window.__pyrFP) return;
  window.__pyrFP = true;
  var seed = Math.floor(Math.random() * 2147483647) | 1;
  function rnd(i) {
    var x = (seed ^ (i * 2654435761)) | 0;
    x ^= x << 13; x ^= x >>> 17; x ^= x << 5;
    return x >>> 0;
  }
  function noise(img) {
    var d = img.data;
    for (var i = 0; i < d.length; i += 4 * 97) { d[i] = (d[i] + (rnd(i) & 1)) & 255; }
    return img;
  }
  try {
    var oGet = CanvasRenderingContext2D.prototype.getImageData;
    CanvasRenderingContext2D.prototype.getImageData = function () { return noise(oGet.apply(this, arguments)); };
    var oURL = HTMLCanvasElement.prototype.toDataURL;
    var cloneNoisy = function (src) {
      var c = document.createElement('canvas');
      c.width = src.width; c.height = src.height;
      var x = c.getContext('2d');
      x.drawImage(src, 0, 0);
      var id = oGet.call(x, 0, 0, c.width, c.height);
      noise(id);
      x.putImageData(id, 0, 0);
      return c;
    };
    HTMLCanvasElement.prototype.toDataURL = function () {
      try { if (this.width && this.height) return oURL.apply(cloneNoisy(this), arguments); } catch (e) {}
      return oURL.apply(this, arguments);
    };
    var oBlob = HTMLCanvasElement.prototype.toBlob;
    HTMLCanvasElement.prototype.toBlob = function () {
      try { if (this.width && this.height) return oBlob.apply(cloneNoisy(this), arguments); } catch (e) {}
      return oBlob.apply(this, arguments);
    };
  } catch (e) {}
  try {
    var oCh = AudioBuffer.prototype.getChannelData;
    AudioBuffer.prototype.getChannelData = function () {
      var a = oCh.apply(this, arguments);
      if (!this.__pyrN) {
        this.__pyrN = true;
        for (var i = 0; i < a.length; i += 100) { a[i] += ((rnd(i) % 1000) - 500) * 1e-10; }
      }
      return a;
    };
    var oF = AnalyserNode.prototype.getFloatFrequencyData;
    AnalyserNode.prototype.getFloatFrequencyData = function (arr) {
      oF.apply(this, arguments);
      for (var i = 0; i < arr.length; i++) { arr[i] += ((rnd(i) % 100) - 50) * 1e-4; }
    };
  } catch (e) {}
  try {
    var gp = function (proto) {
      var o = proto.getParameter;
      proto.getParameter = function (p) {
        if (p === 37445) return 'Google Inc.';
        if (p === 37446) return 'ANGLE (Generic Renderer)';
        return o.apply(this, arguments);
      };
    };
    if (window.WebGLRenderingContext) gp(WebGLRenderingContext.prototype);
    if (window.WebGL2RenderingContext) gp(WebGL2RenderingContext.prototype);
  } catch (e) {}
  try {
    Object.defineProperty(Navigator.prototype, 'hardwareConcurrency', { get: function () { return 4; } });
    Object.defineProperty(Navigator.prototype, 'deviceMemory', { get: function () { return 8; } });
  } catch (e) {}
})();
''';

  /// Mode sombre intelligent : n'inverse que les pages réellement claires.
  static String dark(bool on) => '($_darkBody)(${on ? 'true' : 'false'});';

  static const String _darkBody = r'''
function (on) {
  var ID = '__pyr_dark';
  var old = document.getElementById(ID);
  if (!on) { if (old) old.remove(); return 'off'; }
  if (old) return 'on';
  function lum(c) {
    var m = c.match(/[\d.]+/g);
    if (!m) return null;
    var n = m.map(Number);
    if (n.length >= 4 && n[3] === 0) return null;
    return (0.299 * n[0] + 0.587 * n[1] + 0.114 * n[2]) / 255;
  }
  var l = lum(getComputedStyle(document.body || document.documentElement).backgroundColor);
  if (l === null) l = lum(getComputedStyle(document.documentElement).backgroundColor);
  if (l === null) l = 1;
  if (l < 0.45) return 'already-dark';
  var s = document.createElement('style');
  s.id = ID;
  s.textContent = 'html{filter:invert(1) hue-rotate(180deg)!important;background:#fff!important}' +
    'img,picture,video,canvas,svg image,iframe,[style*="background-image"]{filter:invert(1) hue-rotate(180deg)!important}';
  (document.head || document.documentElement).appendChild(s);
  return 'on';
}
''';

  /// Recherche dans la page avec compteur (iOS / Windows). API : __pyrFind(text, forward) -> [courant, total]
  static const String find = r'''
(function () {
  if (window.__pyrFind) return;
  var marks = [], cur = -1, last = '';
  function clear() {
    document.querySelectorAll('mark.__pyr_mark').forEach(function (m) {
      var p = m.parentNode;
      if (!p) return;
      p.replaceChild(document.createTextNode(m.textContent), m);
      p.normalize();
    });
    marks = []; cur = -1; last = '';
  }
  function style() {
    if (document.getElementById('__pyr_find_css')) return;
    var s = document.createElement('style');
    s.id = '__pyr_find_css';
    s.textContent = 'mark.__pyr_mark{background:#ffe08a;color:#000;border-radius:2px}mark.__pyr_cur{background:#ff9f43!important}';
    document.documentElement.appendChild(s);
  }
  function search(t) {
    clear();
    if (!t) return;
    style();
    var re = new RegExp(t.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'), 'gi');
    var w = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT, {
      acceptNode: function (n) {
        var p = n.parentNode;
        if (!p || /^(SCRIPT|STYLE|NOSCRIPT|TEXTAREA|MARK)$/.test(p.nodeName)) return NodeFilter.FILTER_REJECT;
        re.lastIndex = 0;
        var ok = re.test(n.nodeValue);
        re.lastIndex = 0;
        return ok ? NodeFilter.FILTER_ACCEPT : NodeFilter.FILTER_REJECT;
      }
    });
    var nodes = [];
    while (w.nextNode()) nodes.push(w.currentNode);
    nodes.forEach(function (n) {
      var frag = document.createDocumentFragment();
      var s = n.nodeValue, i = 0, m;
      re.lastIndex = 0;
      while ((m = re.exec(s))) {
        if (m[0].length === 0) { re.lastIndex++; continue; }
        frag.appendChild(document.createTextNode(s.slice(i, m.index)));
        var k = document.createElement('mark');
        k.className = '__pyr_mark';
        k.textContent = m[0];
        frag.appendChild(k);
        i = m.index + m[0].length;
      }
      frag.appendChild(document.createTextNode(s.slice(i)));
      n.parentNode.replaceChild(frag, n);
    });
    marks = Array.prototype.slice.call(document.querySelectorAll('mark.__pyr_mark'));
    last = t;
  }
  window.__pyrFind = function (t, fwd) {
    if (t !== last) { search(t); cur = -1; }
    if (!marks.length) return [0, 0];
    if (cur >= 0 && marks[cur]) marks[cur].classList.remove('__pyr_cur');
    cur = fwd ? (cur + 1) % marks.length : (cur <= 0 ? marks.length - 1 : cur - 1);
    marks[cur].classList.add('__pyr_cur');
    marks[cur].scrollIntoView({ block: 'center', inline: 'nearest' });
    return [cur + 1, marks.length];
  };
  window.__pyrFindClear = clear;
})();
''';

  /// Sonde de traqueurs (iOS) : liste les hôtes tiers sollicités par la page.
  static const String probe = r'''
(function () {
  if (window.__pyrProbe) return;
  window.__pyrProbe = true;
  var seen = {}, out = [], timer = null;
  function sched() {
    if (timer) return;
    timer = setTimeout(function () {
      timer = null;
      var b = out.splice(0);
      if (b.length) window.webkit.messageHandlers.pyramid.postMessage({ t: 'hosts', hosts: b });
    }, 400);
  }
  function add(u) {
    try {
      var h = new URL(u, location.href).hostname;
      if (h && h !== location.hostname && !seen[h]) { seen[h] = 1; out.push(h); sched(); }
    } catch (e) {}
  }
  var of = window.fetch;
  if (of) window.fetch = function (i) { try { add(typeof i === 'string' ? i : i.url); } catch (e) {} return of.apply(this, arguments); };
  var ox = XMLHttpRequest.prototype.open;
  XMLHttpRequest.prototype.open = function (m, u) { add(u); return ox.apply(this, arguments); };
  function scan(n) {
    if (n.nodeType !== 1) return;
    if (n.src) add(n.src);
    if (n.querySelectorAll) n.querySelectorAll('[src]').forEach(function (e) { add(e.src); });
  }
  new MutationObserver(function (ms) { ms.forEach(function (m) { m.addedNodes.forEach(scan); }); })
    .observe(document, { childList: true, subtree: true });
  document.addEventListener('DOMContentLoaded', function () { document.querySelectorAll('[src]').forEach(function (e) { add(e.src); }); });
})();
''';
}
