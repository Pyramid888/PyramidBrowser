"use strict";
const CFG = self.PYRAMID_CFG || { mode: "native" };
let blockedHosts = new Set();
let patterns = [];
let cosmeticCss = "";
let version = -1;
let ready = false;
let pending = [];

async function ask(msg) {
  if (CFG.mode === "native") {
    return browser.runtime.sendNativeMessage("pyramidShield", msg);
  }
  if (msg.t === "rules") {
    const r = await fetch(CFG.base + "/rules");
    return r.text();
  }
  if (msg.t === "version") {
    const r = await fetch(CFG.base + "/version");
    return parseInt(await r.text(), 10);
  }
  await fetch(CFG.base + "/blocked", { method: "POST", body: JSON.stringify(msg) });
  return null;
}

async function loadRules() {
  try {
    const raw = await ask({ t: "rules" });
    const j = typeof raw === "string" ? JSON.parse(raw) : raw;
    blockedHosts = new Set(j.domains || []);
    patterns = j.patterns || [];
    cosmeticCss = (j.cosmetic && j.cosmetic.length) ? j.cosmetic.join(",") + "{display:none!important}" : "";
    version = typeof j.version === "number" ? j.version : version;
    ready = true;
  } catch (e) {
    ready = false;
  }
}

function hostBlocked(host) {
  let h = host;
  while (h) {
    if (blockedHosts.has(h)) return true;
    const i = h.indexOf(".");
    if (i < 0) return false;
    h = h.slice(i + 1);
  }
  return false;
}

function hostOf(u) {
  try { return new URL(u).hostname; } catch (e) { return ""; }
}

browser.webRequest.onBeforeRequest.addListener((d) => {
  if (!ready || d.type === "main_frame") return {};
  const host = hostOf(d.url);
  const originHost = hostOf(d.originUrl || d.documentUrl || "");
  if (!host || host === originHost) return {};
  if (hostBlocked(host) || patterns.some((p) => d.url.indexOf(p) !== -1)) {
    pending.push({ origin: d.originUrl || d.documentUrl || "", url: d.url });
    return { cancel: true };
  }
  return {};
}, { urls: ["<all_urls>"] }, ["blocking"]);

browser.runtime.onMessage.addListener((m) => {
  if (m && m.t === "css") return Promise.resolve(cosmeticCss);
  return undefined;
});

setInterval(() => {
  if (!pending.length) return;
  const batch = pending.splice(0, pending.length);
  ask({ t: "blocked", items: batch }).catch(() => {});
}, 700);

setInterval(async () => {
  try {
    const v = await ask({ t: "version" });
    if (v !== version) await loadRules();
  } catch (e) { /* ignore */ }
}, 4000);

loadRules();
