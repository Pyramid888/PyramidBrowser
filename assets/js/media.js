(function () {
  if (!window.__pyrMedia) {
    var muted = false;
    function apply() {
      document.querySelectorAll('video,audio').forEach(function (m) { m.muted = muted || m.__pyrUserMuted === true ? true : m.muted; if (muted) m.muted = true; });
    }
    new MutationObserver(function () { if (muted) apply(); }).observe(document.documentElement, { childList: true, subtree: true });
    document.addEventListener('play', function (e) { if (muted && e.target && e.target.muted === false) e.target.muted = true; }, true);
    window.__pyrMedia = {
      mute: function (on) {
        muted = on;
        document.querySelectorAll('video,audio').forEach(function (m) { m.muted = on; });
        return muted;
      },
      playing: function () {
        var any = false;
        document.querySelectorAll('video,audio').forEach(function (m) { if (!m.paused && !m.ended && m.readyState > 2) any = true; });
        return any;
      },
      pip: function () {
        var v = Array.prototype.filter.call(document.querySelectorAll('video'), function (x) { return !x.paused; })[0] || document.querySelector('video');
        if (!v) return 'novideo';
        if (document.pictureInPictureEnabled && v.requestPictureInPicture) { v.requestPictureInPicture(); return 'pip'; }
        if (v.webkitSetPresentationMode) { v.webkitSetPresentationMode('picture-in-picture'); return 'pip'; }
        return 'unsupported';
      },
      selection: function () { return String(window.getSelection ? window.getSelection() : ''); },
      speed: function (r) { document.querySelectorAll('video,audio').forEach(function (m) { m.playbackRate = r; }); return r; }
    };
  }
  return 'ready';
})()
