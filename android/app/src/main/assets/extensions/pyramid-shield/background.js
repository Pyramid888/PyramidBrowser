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

function nonPublicIpv4(bytes) {
  if (!bytes || bytes.length !== 4) return false;
  const a = bytes[0], b = bytes[1], c = bytes[2];
  return a === 0 || a === 10 || a === 127 ||
    (a === 100 && b >= 64 && b <= 127) ||
    (a === 169 && b === 254) ||
    (a === 172 && b >= 16 && b <= 31) ||
    (a === 192 && (b === 0 || b === 2 || b === 168)) ||
    (a === 192 && b === 88 && c === 99) ||
    (a === 198 && (b === 18 || b === 19)) ||
    (a === 198 && b === 51 && c === 100) ||
    (a === 203 && b === 0 && c === 113) ||
    a >= 224;
}

function ipv6Bytes(raw) {
  let host = String(raw || "").toLowerCase().split("%")[0];
  if (!host.includes(":")) return null;

  if (host.includes(".")) {
    const split = host.lastIndexOf(":");
    const ipv4 = host.slice(split + 1).split(".");
    if (ipv4.length !== 4 || !ipv4.every((part) => /^\d{1,3}$/.test(part) && Number(part) <= 255)) return null;
    const a = Number(ipv4[0]), b = Number(ipv4[1]), c = Number(ipv4[2]), d = Number(ipv4[3]);
    host = host.slice(0, split + 1) +
      (((a << 8) | b).toString(16)) + ":" + (((c << 8) | d).toString(16));
  }

  const marker = host.indexOf("::");
  let left, right;
  if (marker >= 0) {
    if (host.indexOf("::", marker + 2) >= 0) return null;
    left = host.slice(0, marker) ? host.slice(0, marker).split(":") : [];
    right = host.slice(marker + 2) ? host.slice(marker + 2).split(":") : [];
    const fill = 8 - left.length - right.length;
    if (fill < 1) return null;
    left = left.concat(Array(fill).fill("0"), right);
  } else {
    left = host.split(":");
    if (left.length !== 8) return null;
  }
  if (left.length !== 8 || !left.every((part) => /^[0-9a-f]{1,4}$/.test(part))) return null;
  const bytes = [];
  for (const part of left) {
    const value = parseInt(part, 16);
    bytes.push((value >> 8) & 255, value & 255);
  }
  return bytes;
}

function privateNetworkHost(rawHost) {
  const host = String(rawHost || "").toLowerCase().replace(/^\[|\]$/g, "").replace(/\.$/, "");
  if (!host) return false;
  if (host === "localhost" || host.endsWith(".localhost") || host.endsWith(".local") ||
      host.endsWith(".lan") || host.endsWith(".internal") || host.endsWith(".localdomain") ||
      host.endsWith(".home") || host.endsWith(".private") ||
      host === "home.arpa" || host.endsWith(".home.arpa")) return true;

  const ipv4 = host.split(".");
  if (ipv4.length === 4 && ipv4.every((part) =>
      /^\d{1,3}$/.test(part) &&
      (part === "0" || !part.startsWith("0")) &&
      Number(part) <= 255)) {
    return nonPublicIpv4(ipv4.map(Number));
  }

  const bytes = ipv6Bytes(host);
  if (bytes) {
    const mappedV4 = bytes.slice(0, 10).every((value) => value === 0) &&
      bytes[10] === 255 && bytes[11] === 255;
    const compatibleV4 = bytes.slice(0, 12).every((value) => value === 0);
    const nat64 = bytes[0] === 0 && bytes[1] === 100 && bytes[2] === 255 &&
      bytes[3] === 155 && bytes.slice(4, 12).every((value) => value === 0);
    if (mappedV4 || compatibleV4 || nat64) return nonPublicIpv4(bytes.slice(12));

    const unspecified = bytes.every((value) => value === 0);
    const loopback = bytes.slice(0, 15).every((value) => value === 0) && bytes[15] === 1;
    const uniqueLocal = (bytes[0] & 254) === 252;
    const linkLocal = bytes[0] === 254 && (bytes[1] & 192) === 128;
    const siteLocal = bytes[0] === 254 && (bytes[1] & 192) === 192;
    const multicast = bytes[0] === 255;
    const documentation = bytes[0] === 32 && bytes[1] === 1 &&
      bytes[2] === 13 && bytes[3] === 184;
    return unspecified || loopback || uniqueLocal || linkLocal ||
      siteLocal || multicast || documentation;
  }

  if (host.includes(":") || host.startsWith("0x") ||
      /^[0-9.]+$/.test(host)) return true;
  return !host.includes(".");
}

browser.webRequest.onBeforeRequest.addListener((d) => {
  const host = hostOf(d.url);
  if (!host) return {};
  if (privateNetworkHost(host)) {
    pending.push({ origin: d.originUrl || d.documentUrl || "", url: d.url });
    return { cancel: true };
  }
  if (!ready || d.type === "main_frame") return {};
  const originHost = hostOf(d.originUrl || d.documentUrl || "");
  if (host === originHost) return {};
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
