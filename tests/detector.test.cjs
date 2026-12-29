const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const path = require('node:path');
const code = fs.readFileSync(path.join(__dirname, '../CastFlow/detect.js'), 'utf8');

function source(raw, type = '') {
  return {src: new URL(raw, 'https://example.test/').href, type,
    getAttribute: name => ({src: raw, type}[name] ?? null)};
}
function video({url = '', type = '', children = [], tracks = [], mediaKeys = null, current = ''} = {}) {
  return {currentSrc: current, mediaKeys, getAttribute: name => ({src: url, type}[name] ?? null),
    querySelectorAll: tag => tag === "track" ? tracks : children};
}
function webpage(videos, elements = [], links = [], alternatives = []) {
  const handlers = {}, messages = [], timers = [];
  const doc = {baseURI: 'https://example.test/watch/', title: 'Test video',
    querySelectorAll: tag => tag === 'video' ? videos : tag === '*' ? elements : tag === 'a[href]' ? links : tag === 'link[rel~="alternate"][href][type], a[rel~="alternate"][href][type]' ? alternatives : [],
    addEventListener: (event, fn) => {handlers[event] = fn;}};
  vm.runInNewContext(code, {
    document: doc, URL, Math, WeakSet, Map, JSON,
    window: {webkit: {messageHandlers: {castFlowMedia: {postMessage: m => messages.push(JSON.parse(JSON.stringify(m)))}}}},
    setInterval: f => timers.push(f)
  });
  return {items: () => messages.at(-1).items, diagnostics: () => messages.at(-1).diagnostics, event: (name, target) => handlers[name]({target}),
    tick: () => timers.forEach(f => f())};
}
test('detects relative MP4 and HLS URLs, retains query strings', () => {
  const page = webpage([video({url: '../clip.mp4?quality=hd'}), video({url: 'https://example.test/live.m3u8'})]);
  assert.deepEqual(page.items().map(x=>x.url), ['https://example.test/clip.mp4?quality=hd','https://example.test/live.m3u8']);
});
test('recognizes extensionless typed sources and deduplicates', () => {
  const s = source('https://example.test/stream','video/mp4');
  const page = webpage([video({children: [s,s]}), video({children: [s]})]);
  assert.equal(page.items().length,1);
  assert.equal(page.items()[0].type,'video/mp4');
});
test('rejects blob, data, unsupported formats, and URL user credentials', () => {
  const page = webpage(['blob:https://example.test/id','data:video/mp4,abc','https://example.test/film.mkv','https://user:pass@example.test/video.mp4'].map(url=>video({url})));
  assert.equal(page.items().length,0);
});
test('ignores a video marked encrypted or with attached media keys', () => {
  const a=video({url:'a.mp4'}), b=video({url:'b.mp4', mediaKeys:{}});
  const page=webpage([a,b]);
  assert.equal(page.items().length,1);
  page.event('encrypted',a);
  assert.equal(page.items().length,0);
});
test('does not expose alternate source when active player uses a blob URL', () => {
  const page=webpage([video({current:'blob:https://example.test/abc',children:[source('clip.mp4')]})]);
  assert.equal(page.items().length,0);
});
test('updates when a video appears or is removed', () => {
  const arr = [], page = webpage(arr);
  assert.equal(page.items().length,0);
  arr.push(video({url:'clip.mp4'})); page.tick(); assert.equal(page.items().length,1);
  arr.pop(); page.tick(); assert.equal(page.items().length,0);
});

test('detects relative WebVTT subtitles only for the corresponding video', () => {
  const track = (attrs) => ({getAttribute: key => attrs[key] ?? null});
  const first = video({url:'a.mp4', tracks:[
    track({src:'../english.vtt?key=1', kind:'subtitles', label:'English', srclang:'en'}),
    track({src:'https://example.test/dutch.vtt',kind:'captions', label:'Dutch',srclang:'nl'}),
    track({src:'track.vtt',kind:'metadata'}),
    track({src:'blob:https://example.test/private',kind:'subtitles'}),
    track({src:'https://user:pass@example.test/private.vtt',kind:'subtitles'}),
    track({src:'srt.srt',kind:'subtitles'})
  ]});
  const page=webpage([first,video({url:'b.mp4'})]);
  assert.deepEqual(page.items()[0].tracks.map(t=>t.url), ['https://example.test/english.vtt?key=1','https://example.test/dutch.vtt']);
  assert.equal(page.items()[0].tracks[1].language,'nl');
  assert.equal(page.items()[1].tracks.length,0);
  page.event('encrypted',first);
  assert.equal(page.items().length,1);
});
test('adblock filters cover known domains but not lookalike domains or arbitrary videos', () => {
  const rules = JSON.parse(fs.readFileSync(path.join(__dirname,'../CastFlow/ad-rules.json'),'utf8'));
  const blocked = url => rules.some(r=>r.action.type==='block' && new RegExp(r.trigger['url-filter']).test(url));
  assert.ok(rules.length >= 50);
  assert.ok(blocked('https://doubleclick.net/banner'));
  assert.ok(blocked('https://a.b.doubleclick.net/ads'));
  assert.ok(blocked('https://amazon-adsystem.com/ads'));
  assert.equal(blocked('https://doubleclick.net.evil.example/video.mp4'),false);
  assert.equal(blocked('https://example.test/video.mp4?doubleclick.net'),false);
  assert.ok(rules.every(r=>r.trigger['load-type'][0]==='third-party'));
});

test('finds directly playable video inside nested open shadow roots', () => {
  const root = (videos, elements) => ({querySelectorAll: tag => tag === 'video' ? videos : tag === '*' ? elements : []});
  const v = video({current: 'https://example.test/stream', children: [source('https://example.test/stream', 'application/mpegurl; codecs=x')]});
  v.paused = false;
  const page = webpage([], [{shadowRoot: root([], [{shadowRoot: root([v], [])}])}]);
  assert.equal(page.items().length, 1);
  assert.equal(page.items()[0].type, 'application/x-mpegurl');
  assert.equal(page.diagnostics().playing, 1);
});
test('distinguishes browser-only, protected, unsupported and waiting players', () => {
  const stream = video({}); stream.srcObject = {};
  const page = webpage([stream, video({current:'blob:https://example.test/id'}), video({url:'a.mp4', mediaKeys:{}}), video({url:'https://example.test/unknown'}), video({})]);
  assert.equal(page.items().length, 0);
  assert.deepEqual(page.diagnostics(), {videos:5, playing:0, protected:1, browserOnly:2, unsupported:1, waiting:1});
});
test('uses the element base URL and normalizes declared MP4 MIME aliases', () => {
  const v = video({url:'stream', type:' Video/X-M4V ; codecs=x'});
  v.baseURI = 'https://example.test/other/';
  const page = webpage([v]);
  assert.equal(page.items()[0].url, 'https://example.test/other/stream');
  assert.equal(page.items()[0].type, 'video/mp4');
});

test('recognizes WebM and DASH by extension and declared MIME type', () => {
  const page = webpage([
    video({url:'clip.webm?quality=hd'}), video({url:'live.mpd'}),
    video({url:'dash',type:'application/dash+xml; charset=utf-8'}),
    video({url:'webm',type:'VIDEO/WEBM; codecs="vp9"'}),
    video({url:'wrong.mp4',type:'application/dash+xml'})
  ]);
  assert.deepEqual(page.items().map(x=>x.type), ['video/webm','application/dash+xml','application/dash+xml','video/webm','application/dash+xml']);
});
test('recognizes explicitly published direct media links without fetching them', () => {
  const anchor = (href, type, textContent) => ({textContent, getAttribute: name => ({href,type}[name] ?? null)});
  const page = webpage([], [], [anchor('movie.mpd','','Public stream'),anchor('asset','video/webm','Public clip'),anchor('page','','Homepage'),anchor('blob:https://example.test/a','video/mp4','Browser stream')]);
  assert.equal(page.items().length,2);
  assert.equal(page.items()[0].title,'Linked media: Public stream');
  assert.equal(page.items()[1].type,'video/webm');
});
test('does not present linked alternatives for browser-only or protected playback', () => {
  const anchor = {textContent:'Public stream',getAttribute: key=> key==='href' ? 'video.mpd' : null};
  for (const v of [video({current:'blob:https://example.test/id'}),video({url:'a.mp4',mediaKeys:{}})]) {
    assert.equal(webpage([v], [], [anchor]).items().length,0);
  }
});

function alternative(href, type, title = '') {
  return {getAttribute: key => ({href, type, title, rel:'alternate'}[key] ?? null)};
}
test('allows an explicit typed publisher alternative when the player is browser-only', () => {
  const page = webpage([video({current:'blob:https://example.test/temporary'})], [], [], [
    alternative('../stream', 'application/vnd.apple.mpegurl', 'Public stream'),
    alternative('movie.webm', 'video/webm', 'Public clip')
  ]);
  assert.equal(page.diagnostics().browserOnly,1);
  assert.deepEqual(page.items().map(x=>[x.title,x.type,x.url]), [
    ['Published alternative: Public stream','application/x-mpegurl','https://example.test/stream'],
    ['Published alternative: Public clip','video/webm','https://example.test/watch/movie.webm']
  ]);
});
test('rejects alternatives to identified protected playback', () => {
  const v=video({current:'blob:https://example.test/temporary'});
  const page=webpage([v], [], [], [alternative('clip.mp4','video/mp4')]);
  assert.equal(page.items().length,1);
  page.event('encrypted',v);
  assert.equal(page.items().length,0);
});
test('rejects untyped, HTML, blob and credential-containing alternatives', () => {
  const page=webpage([video({current:'blob:https://example.test/temporary'})], [], [], [
    alternative('clip.mp4','text/html'), alternative('clip.mp4',''),
    alternative('blob:https://example.test/hidden','video/mp4'),
    alternative('https://user:pass@example.test/clip.mp4','video/mp4')
  ]);
  assert.equal(page.items().length,0);
});
