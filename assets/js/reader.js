(function () {
  var ID = '__pyr_reader';
  var old = document.getElementById(ID);
  if (old) { old.remove(); document.documentElement.style.overflow = ''; return 'closed'; }
  var art = null;
  try { art = new Readability(document.cloneNode(true)).parse(); } catch (e) {}
  if (!art || !art.content) return 'unreadable';
  var def = { font: 'serif', size: 19, width: 680, theme: 'light', line: 1.7 };
  var prefs = def;
  try { prefs = Object.assign({}, def, JSON.parse(localStorage.getItem('__pyr_rd') || '{}')); } catch (e) {}
  var themes = {
    light: ['#ffffff', '#1d1d1f'], sepia: ['#f4ecd8', '#433422'], dark: ['#1c1b22', '#e6e6ea'], black: ['#000000', '#d8d8d8']
  };
  var fonts = { serif: 'Georgia, "Times New Roman", serif', sans: '-apple-system, "Segoe UI", Roboto, Arial, sans-serif', mono: 'ui-monospace, Menlo, Consolas, monospace' };
  var root = document.createElement('div');
  root.id = ID;
  root.style.cssText = 'position:fixed;inset:0;z-index:2147483647;overflow:auto;-webkit-overflow-scrolling:touch;';
  var wrap = document.createElement('div');
  var h = document.createElement('h1');
  h.textContent = art.title || document.title;
  h.style.cssText = 'margin:0 0 8px;line-height:1.25;font-weight:700;';
  var by = document.createElement('div');
  by.textContent = [art.byline, art.siteName].filter(Boolean).join(' · ');
  by.style.cssText = 'opacity:.65;font-size:.8em;margin-bottom:24px;';
  var body = document.createElement('div');
  body.innerHTML = art.content;
  body.querySelectorAll('script,style,iframe,form').forEach(function (n) { n.remove(); });
  body.querySelectorAll('img').forEach(function (i) { i.style.maxWidth = '100%'; i.style.height = 'auto'; });
  wrap.appendChild(h); wrap.appendChild(by); wrap.appendChild(body);
  var bar = document.createElement('div');
  bar.style.cssText = 'position:fixed;left:50%;bottom:16px;transform:translateX(-50%);display:flex;gap:4px;padding:6px 8px;border-radius:26px;background:rgba(30,30,36,.92);box-shadow:0 4px 18px rgba(0,0,0,.35);font:600 15px sans-serif;';
  function btn(label, fn) {
    var b = document.createElement('button');
    b.textContent = label;
    b.style.cssText = 'all:unset;cursor:pointer;color:#fff;padding:8px 12px;border-radius:18px;';
    b.onclick = function (e) { e.preventDefault(); fn(); apply(); };
    bar.appendChild(b);
  }
  function save() { try { localStorage.setItem('__pyr_rd', JSON.stringify(prefs)); } catch (e) {} }
  btn('A−', function () { prefs.size = Math.max(12, prefs.size - 1); save(); });
  btn('A+', function () { prefs.size = Math.min(36, prefs.size + 1); save(); });
  btn('Aa', function () { var k = Object.keys(fonts); prefs.font = k[(k.indexOf(prefs.font) + 1) % k.length]; save(); });
  btn('↔', function () { prefs.width = prefs.width >= 980 ? 520 : prefs.width + 130; save(); });
  btn('◐', function () { var k = Object.keys(themes); prefs.theme = k[(k.indexOf(prefs.theme) + 1) % k.length]; save(); });
  btn('✕', function () { root.remove(); document.documentElement.style.overflow = ''; });
  function apply() {
    var t = themes[prefs.theme] || themes.light;
    root.style.background = t[0];
    root.style.color = t[1];
    wrap.style.cssText = 'max-width:' + prefs.width + 'px;margin:0 auto;padding:48px 20px 110px;font-family:' + fonts[prefs.font] + ';font-size:' + prefs.size + 'px;line-height:' + prefs.line + ';';
    body.querySelectorAll('a').forEach(function (a) { a.style.color = prefs.theme === 'dark' || prefs.theme === 'black' ? '#9db7ff' : '#1a5fd0'; });
    h.style.fontSize = (prefs.size * 1.7) + 'px';
  }
  root.appendChild(wrap);
  root.appendChild(bar);
  document.documentElement.appendChild(root);
  document.documentElement.style.overflow = 'hidden';
  apply();
  return 'opened';
})()
