// Runs in an isolated WebKit content world, including ordinary iframes.
// Only inspect HTML media elements. No network interception, credentials, or DRM handling.
(() => {
  if (globalThis.__castFlowInstalled) return;
  globalThis.__castFlowInstalled = true;
  const encrypted = new WeakSet();
  const frame = Math.random().toString(36).slice(2);
  let previous = "";
  function candidate(raw, type, title) {
    if (!raw) return null;
    try {
      const u = new URL(raw, document.baseURI);
      if (!["http:", "https:"].includes(u.protocol) || u.username || u.password) return null;
      const hint = (type || "").toLowerCase().split(";")[0];
      if (!/\.(mp4|m4v|m3u8)$/i.test(u.pathname) &&
          !["video/mp4", "application/vnd.apple.mpegurl", "application/x-mpegurl"].includes(hint)) return null;
      return {url: u.href, type: hint, title: title || "Video"};
    } catch { return null; }
  }
  function scan(force = false) {
    const found = new Map();
    for (const v of document.querySelectorAll("video")) {
      if (encrypted.has(v) || v.mediaKeys || v.webkitKeys) continue;
      const title = v.getAttribute("aria-label") || document.title || "Video";
      const children = [...v.querySelectorAll("source")];
      // Only offer the active URL when the player already selected a source.
      const current = v.currentSrc || v.getAttribute("src");
      const entries = current ? [[current, children.find(s => s.src === v.currentSrc)?.type || v.getAttribute("type")]] :
        children.map(s => [s.getAttribute("src"), s.getAttribute("type")]);
      const tracks = [];
      for (const t of v.querySelectorAll("track")) {
        const kind = (t.getAttribute("kind") || "subtitles").toLowerCase();
        if (!["subtitles", "captions"].includes(kind)) continue;
        try {
          const u = new URL(t.getAttribute("src") || "", document.baseURI);
          if (!["http:", "https:"].includes(u.protocol) || u.username || u.password || !/\.vtt$/i.test(u.pathname)) continue;
          tracks.push({url: u.href, label: t.getAttribute("label") || "Subtitles", language: t.getAttribute("srclang") || ""});
        } catch {}
      }
      for (const [url, type] of entries) {
        const c = candidate(url, type, title);
        if (c) found.set(c.url, {...c, tracks: tracks.slice(0, 20)});
      }
    }
    const items = [...found.values()].slice(0, 40);
    const serialized = JSON.stringify(items);
    if (force || serialized !== previous) {
      previous = serialized;
      try { window.webkit.messageHandlers.castFlowMedia.postMessage({frame, items}); } catch {}
    }
  }
  document.addEventListener("encrypted", e => { encrypted.add(e.target); scan(true); }, true);
  document.addEventListener("webkitneedkey", e => { encrypted.add(e.target); scan(true); }, true);
  for (const event of ["loadedmetadata", "play", "emptied"]) document.addEventListener(event, () => scan(true), true);
  // Poll rather than observe the entire DOM on every mutation.
  setInterval(() => scan(true), 2500);
  scan(true);
})();
