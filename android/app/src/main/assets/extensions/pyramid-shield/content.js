browser.runtime.sendMessage({ t: "css" }).then((css) => {
  if (!css) return;
  const s = document.createElement("style");
  s.textContent = css;
  (document.head || document.documentElement).appendChild(s);
}).catch(() => {});

// Pont d'évaluation JavaScript (Dart -> page), uniquement dans le cadre principal.
if (window === window.top) {
  try {
    const port = browser.runtime.connectNative("pyramidTools");
    port.onMessage.addListener(async (m) => {
      let out = null;
      try {
        const v = await (0, eval)(m.code);
        out = JSON.stringify(v === undefined ? null : v);
      } catch (e) {
        out = null;
      }
      if (m.id >= 0) port.postMessage({ id: m.id, result: out });
    });
  } catch (e) { /* pas de pont natif */ }
}
