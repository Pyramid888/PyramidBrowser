(function () {
  if (window.__pyrVid) return 'already';
  window.__pyrVid = true;
  var hud = document.createElement('div');
  hud.style.cssText = 'position:fixed;left:50%;top:18%;transform:translateX(-50%);z-index:2147483647;background:rgba(0,0,0,.72);color:#fff;font:700 18px sans-serif;padding:10px 18px;border-radius:14px;display:none;pointer-events:none;';
  function showHud(t) {
    if (!hud.parentNode) document.documentElement.appendChild(hud);
    hud.textContent = t; hud.style.display = 'block';
    clearTimeout(showHud.t); showHud.t = setTimeout(function () { hud.style.display = 'none'; }, 700);
  }
  function videoAt(x, y) {
    var vs = document.querySelectorAll('video');
    for (var i = 0; i < vs.length; i++) {
      var r = vs[i].getBoundingClientRect();
      if (r.width > 120 && r.height > 80 && x >= r.left && x <= r.right && y >= r.top && y <= r.bottom) return vs[i];
    }
    return null;
  }
  var st = null, lastTap = 0, lp = null, boosted = false;
  document.addEventListener('touchstart', function (e) {
    if (e.touches.length !== 1) return;
    var t = e.touches[0], v = videoAt(t.clientX, t.clientY);
    if (!v) { st = null; return; }
    var r = v.getBoundingClientRect();
    st = { v: v, x: t.clientX, y: t.clientY, left: t.clientX < r.left + r.width / 2, vol: v.volume, time: v.currentTime,
           bri: parseFloat((v.style.filter.match(/brightness\(([\d.]+)\)/) || [0, 1])[1]), mode: '', rate: v.playbackRate };
    lp = setTimeout(function () { if (st && !st.mode) { st.mode = 'speed'; boosted = true; st.v.playbackRate = 2; showHud('2×'); } }, 450);
  }, { capture: true, passive: true });
  document.addEventListener('touchmove', function (e) {
    if (!st) return;
    var t = e.touches[0], dx = t.clientX - st.x, dy = t.clientY - st.y;
    if (!st.mode) {
      if (Math.abs(dx) < 14 && Math.abs(dy) < 14) return;
      clearTimeout(lp);
      st.mode = Math.abs(dy) > Math.abs(dx) ? (st.left ? 'bri' : 'vol') : 'seek';
    }
    if (st.mode === 'speed') return;
    e.preventDefault();
    var r = st.v.getBoundingClientRect();
    if (st.mode === 'vol') { st.v.muted = false; st.v.volume = Math.max(0, Math.min(1, st.vol - dy / r.height)); showHud('🔊 ' + Math.round(st.v.volume * 100) + '%'); }
    else if (st.mode === 'bri') { var b = Math.max(0.2, Math.min(2, st.bri - dy / r.height)); st.v.style.filter = 'brightness(' + b + ')'; showHud('☀ ' + Math.round(b * 100) + '%'); }
    else if (st.mode === 'seek') { var s = Math.max(0, Math.min(st.v.duration || 1e9, st.time + dx / 8)); st.v.currentTime = s; showHud((dx >= 0 ? '⏩ ' : '⏪ ') + Math.round(s) + 's'); }
  }, { capture: true, passive: false });
  document.addEventListener('touchend', function (e) {
    clearTimeout(lp);
    if (st && boosted) { st.v.playbackRate = st.rate; boosted = false; }
    if (st && !st.mode) {
      var now = Date.now();
      if (now - lastTap < 320) {
        st.v.currentTime += st.left ? -10 : 10;
        showHud(st.left ? '⏪ 10s' : '10s ⏩');
        e.preventDefault();
      }
      lastTap = now;
    }
    st = null;
  }, { capture: true, passive: false });
  window.__pyrVidSpeed = function (r) {
    var vs = document.querySelectorAll('video');
    for (var i = 0; i < vs.length; i++) vs[i].playbackRate = r;
    showHud(r + '×');
    return r;
  };
  return 'ok';
})()
