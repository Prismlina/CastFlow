// Runs in an isolated WebKit content world, including ordinary iframes.
// Inspect HTML media elements and publisher-declared alternate media. No request interception or session copying.
(() => {
  if (globalThis.__castFlowInstalled) return;
  globalThis.__castFlowInstalled = true;
  const encrypted = new WeakSet();
  const frame = Math.random().toString(36).slice(2);
  let previous = "";
  const watched = new WeakSet();
  const mp4Types = ["video/mp4", "video/x-m4v"];
  const hlsTypes = ["application/vnd.apple.mpegurl", "application/x-mpegurl", "application/mpegurl", "audio/mpegurl", "audio/x-mpegurl"];
  function mediaElements() {
    // querySelectorAll on a document does not enter open shadow roots.
    const roots = [document], videos = new Set(), links = new Set(), alternatives = new Set();
    for (let i = 0; i < roots.length; i++) {
      const root = roots[i];
      for (const v of root.querySelectorAll("video")) videos.add(v);
      // Published media links are separate from the active video player.
      for (const a of root.querySelectorAll("a[href]")) {
        if (links.size < 100) links.add(a);
      }
      // HTML rel=alternate identifies an explicitly offered alternate representation.
      for (const link of root.querySelectorAll('link[rel~="alternate"][href][type], a[rel~="alternate"][href][type]')) {
        if (alternatives.size < 20) alternatives.add(link);
      }
      for (const node of root.querySelectorAll("*")) {
        if (node.shadowRoot && roots.length < 64) roots.push(node.shadowRoot);
      }
    }
    return {videos, links, alternatives};
  }
  function candidate(raw, type, title, base) {
    if (!raw) return null;
    try {
      const u = new URL(raw, base);
      if (!["http:", "https:"].includes(u.protocol) || u.username || u.password) return null;
      const hint = (type || "").toLowerCase().split(";")[0].trim();
      const declared = hlsTypes.includes(hint) ? "application/x-mpegurl" : mp4Types.includes(hint) ? "video/mp4" :
        ["application/dash+xml", "video/webm"].includes(hint) ? hint : "";
      const mime = declared || (/\.m3u8$/i.test(u.pathname) ? "application/x-mpegurl" :
        /\.mpd$/i.test(u.pathname) ? "application/dash+xml" :
        /\.webm$/i.test(u.pathname) ? "video/webm" :
        /\.(mp4|m4v)$/i.test(u.pathname) ? "video/mp4" : "");
      if (!mime) return null;
      return {url: u.href, type: mime, title: title || "Video"};
    } catch { return null; }
  }
  function subtitleTracks(v) {
    const base = v.baseURI || document.baseURI;
    const tracks = [];
    for (const t of v.querySelectorAll("track")) {
      const kind = (t.getAttribute("kind") || "subtitles").toLowerCase();
      if (!["subtitles", "captions"].includes(kind)) continue;
      try {
        const u = new URL(t.getAttribute("src") || "", t.baseURI || base);
        if (!["http:", "https:"].includes(u.protocol) || u.username || u.password || !/\.vtt$/i.test(u.pathname)) continue;
        tracks.push({url: u.href, label: t.getAttribute("label") || "Subtitles", language: t.getAttribute("srclang") || ""});
      } catch {}
    }
    return tracks.slice(0, 20);
  }
  function declaredLive(node) {
    return (node?.getAttribute?.("data-cast-stream-type") || "").toLowerCase() === "live";
  }
  function scan(force = false) {
    const found = new Map();
    const diagnostics = {videos: 0, playing: 0, protected: 0, browserOnly: 0, unsupported: 0, waiting: 0};
    const {videos, links, alternatives} = mediaElements();
    const browserPlayers = [];
    for (const v of videos) {
      if (!watched.has(v)) {
        watched.add(v);
        // Encrypted events within a shadow tree may never reach document.
        for (const event of ["encrypted", "webkitneedkey"]) {
          v.addEventListener?.(event, () => { encrypted.add(v); scan(true); });
        }
      }
      diagnostics.videos++;
      if (v.paused === false && !v.ended) diagnostics.playing++;
      if (encrypted.has(v) || v.mediaKeys || v.webkitKeys) { diagnostics.protected++; continue; }
      if (v.srcObject) { diagnostics.browserOnly++; browserPlayers.push(v); continue; }
      const base = v.baseURI || document.baseURI;
      const title = v.getAttribute("aria-label") || document.title || "Video";
      const children = [...v.querySelectorAll("source")];
      // Only offer the active URL when the player already selected a source.
      const current = v.currentSrc || v.getAttribute("src");
      if (current && /^(blob|data|mediastream):/i.test(current)) {
        diagnostics.browserOnly++;
        browserPlayers.push(v);
        continue;
      }
      const absolute = raw => { try { return new URL(raw, base).href; } catch { return ""; } };
      const matching = current && children.find(s => absolute(s.src || s.getAttribute("src")) === absolute(current));
      const entries = current ? [[current, matching?.type || matching?.getAttribute("type") || v.getAttribute("type")]] :
        children.map(s => [s.getAttribute("src"), s.getAttribute("type")]);
      let usable = false;
      const tracks = subtitleTracks(v);
      for (const [url, type] of entries) {
        const c = candidate(url, type, title, base);
        if (c) { usable = true; found.set(c.url, {...c, tracks, live: declaredLive(v) || declaredLive(matching)}); }
      }
      if (!usable) {
        if (entries.some(([url]) => !!url)) diagnostics.unsupported++;
        else diagnostics.waiting++;
      }
    }
    // Only explicit published links: no request sniffing, blob extraction or session copying.
    // Avoid offering links as an alternative to an identified protected/browser-only player.
    if (!diagnostics.protected && !diagnostics.browserOnly) {
      for (const a of links) {
        const c = candidate(a.getAttribute("href"), a.getAttribute("type"),
          "Linked media: " + ((a.textContent || "").trim().slice(0, 80) || "Video"), a.baseURI || document.baseURI);
        if (c && !found.has(c.url)) found.set(c.url, {...c, tracks: []});
      }
    }
    // A publisher may explicitly offer a separate direct media representation even if
    // its inline player uses a blob. Do not recover the blob's underlying segments.
    // Never use an alternate to a player identified as protected.
    if (!diagnostics.protected) {
      for (const link of alternatives) {
        const type = (link.getAttribute("type") || "").toLowerCase().split(";")[0].trim();
        if (![...mp4Types, ...hlsTypes, "application/dash+xml", "video/webm"].includes(type)) continue;
        const name = (link.getAttribute("title") || link.textContent || "").trim().slice(0, 80);
        const c = candidate(link.getAttribute("href"), type,
          "Published alternative: " + (name || "Video"), link.baseURI || document.baseURI);
        if (c && !found.has(c.url)) {
          const forID = link.getAttribute("data-cast-for");
          // Never attach captions from a different player. If there are multiple
          // players the publisher must identify the matching video by element ID.
          const associated = forID ? [...videos].filter(v => v.getAttribute("id") === forID) :
            videos.size === 1 && browserPlayers.length === 1 ? browserPlayers : [];
          const player = associated.length === 1 ? associated[0] : null;
          found.set(c.url, {...c, tracks: player ? subtitleTracks(player) : [],
            live: declaredLive(link) || declaredLive(player)});
        }
      }
    }
    const items = [...found.values()].slice(0, 40);
    const serialized = JSON.stringify({items, diagnostics});
    if (force || serialized !== previous) {
      previous = serialized;
      try { window.webkit.messageHandlers.castFlowMedia.postMessage({frame, items, diagnostics}); } catch {}
    }
  }
  document.addEventListener("encrypted", e => { encrypted.add(e.target); scan(true); }, true);
  document.addEventListener("webkitneedkey", e => { encrypted.add(e.target); scan(true); }, true);
  for (const event of ["loadedmetadata", "play", "emptied"]) document.addEventListener(event, () => scan(true), true);
  // Poll rather than observe the entire DOM on every mutation.
  setInterval(() => scan(true), 2500);
  scan(true);
})();
