'use strict';
// VladStream Deck media server: shares chosen PC folders/files with the VladStream Deck TV app on the home network.
// No dependencies beyond Node.js itself. Run: node server.js   (manager UI: http://localhost:8890/manage)

const http = require('http');
const fs = require('fs');
const fsp = fs.promises;
const path = require('path');
const os = require('os');
const dgram = require('dgram');
const crypto = require('crypto');
const { spawn, execFile } = require('child_process');
const { probe } = require('./probe');

const VERSION = '1.1.0';
const ROOT = path.resolve(__dirname, '..');
const DATA = process.env.VLADSTREAM_DATA || path.join(ROOT, 'data');
const CACHE = path.join(DATA, 'cache');
const CONFIG_PATH = path.join(DATA, 'config.json');
const STATE_PATH = path.join(DATA, 'state.json');
const HELPER = path.join(__dirname, 'helper', 'VladStreamHelper.exe');
const WEB = path.join(__dirname, 'web');
const APK = path.join(ROOT, 'android', 'build', 'VladStreamDeck.apk');
const TV_PACKAGE = 'com.vladstream.deck';
const DISCOVERY_PORT = 8891;

const VIDEO_EXT = new Set(['.mp4', '.mkv', '.avi', '.mov', '.m4v', '.webm', '.ts', '.m2ts', '.mts', '.wmv', '.flv', '.mpg', '.mpeg', '.3gp']);
const PHOTO_EXT = new Set(['.jpg', '.jpeg', '.png', '.gif', '.bmp', '.webp', '.heic', '.tif', '.tiff']);
const MIME = {
  '.mp4': 'video/mp4', '.m4v': 'video/mp4', '.mkv': 'video/x-matroska', '.webm': 'video/webm', '.mov': 'video/quicktime',
  '.avi': 'video/x-msvideo', '.ts': 'video/mp2t', '.m2ts': 'video/mp2t', '.mts': 'video/mp2t', '.wmv': 'video/x-ms-wmv',
  '.flv': 'video/x-flv', '.mpg': 'video/mpeg', '.mpeg': 'video/mpeg', '.3gp': 'video/3gpp',
  '.jpg': 'image/jpeg', '.jpeg': 'image/jpeg', '.png': 'image/png', '.gif': 'image/gif', '.bmp': 'image/bmp',
  '.webp': 'image/webp', '.heic': 'image/heic', '.tif': 'image/tiff', '.tiff': 'image/tiff',
  '.srt': 'application/x-subrip; charset=utf-8', '.vtt': 'text/vtt; charset=utf-8',
  '.html': 'text/html; charset=utf-8', '.js': 'text/javascript; charset=utf-8', '.css': 'text/css; charset=utf-8',
  '.svg': 'image/svg+xml', '.ico': 'image/x-icon', '.json': 'application/json; charset=utf-8', '.woff2': 'font/woff2'
};
const collator = new Intl.Collator(undefined, { numeric: true, sensitivity: 'base' });

// ---------------------------------------------------------------- config and state
fs.mkdirSync(CACHE, { recursive: true });

function readJson(file, fallback) {
  try { return JSON.parse(fs.readFileSync(file, 'utf8').replace(/^/, '')); } catch { return fallback; }
}
function writeJsonAtomic(file, obj) {
  const tmp = file + '.tmp';
  fs.writeFileSync(tmp, JSON.stringify(obj, null, 2));
  fs.renameSync(tmp, file);
}

const config = Object.assign({ serverName: `${os.hostname()}`, port: 8890, libraries: [] }, readJson(CONFIG_PATH, {}));
const state = Object.assign({ progress: {}, meta: {}, activity: [], devices: {}, prefs: { global: {}, items: {} }, probe: {} }, readJson(STATE_PATH, {}));
function saveConfig() { writeJsonAtomic(CONFIG_PATH, config); }
let stateTimer = null;
function saveStateSoon() {
  if (stateTimer) return;
  stateTimer = setTimeout(() => { stateTimer = null; try { writeJsonAtomic(STATE_PATH, state); } catch (e) { log('state save failed: ' + e.message); } }, 2000);
}
if (!fs.existsSync(CONFIG_PATH)) saveConfig();

// VLADSTREAM_LOG (set by the tray app) also writes each line to a log file.
function log(msg) {
  const line = new Date().toLocaleTimeString('en-GB', { hour12: false }) + ' ' + msg;
  console.log(line);
  if (process.env.VLADSTREAM_LOG) { try { fs.appendFileSync(process.env.VLADSTREAM_LOG, line + '\n'); } catch { } }
}
process.on('uncaughtException', (e) => { log('error: ' + (e && e.stack || e)); });
function newId() { return crypto.randomBytes(4).toString('hex'); }
function sha1(s) { return crypto.createHash('sha1').update(s).digest('hex'); }

// ---------------------------------------------------------------- Windows helper process
// One long-running helper (thumbnails, photo resizing, video metadata); requests are queued by id.
const helper = { proc: null, pending: new Map(), seq: 0, buffer: '' };
// The helper is C#; on a fresh copy it is compiled once with the .NET Framework compiler built into Windows.
function ensureHelper() {
  if (fs.existsSync(HELPER)) return true;
  const csc = path.join(process.env.WINDIR || 'C:\\Windows', 'Microsoft.NET', 'Framework64', 'v4.0.30319', 'csc.exe');
  if (!fs.existsSync(csc)) { log('helper missing and no C# compiler found: ' + HELPER); return false; }
  log('compiling the Windows helper (first run)...');
  const r = require('child_process').spawnSync(csc, ['/nologo', '/target:exe', '/platform:x64', '/optimize+', '/out:' + HELPER,
    '/r:System.Drawing.dll', '/r:System.Windows.Forms.dll', '/r:Microsoft.CSharp.dll', HELPER.replace(/\.exe$/, '.cs')], { windowsHide: true, encoding: 'utf8' });
  if (r.status !== 0) log('helper compile failed: ' + (r.stdout || '') + (r.stderr || ''));
  return fs.existsSync(HELPER);
}
function helperStart() {
  if (!ensureHelper()) return;
  const p = spawn(HELPER, ['serve'], { windowsHide: true, stdio: ['pipe', 'pipe', 'ignore'] });
  helper.proc = p; helper.buffer = '';
  p.stdout.setEncoding('utf8');
  p.stdout.on('data', (chunk) => {
    helper.buffer += chunk;
    let nl;
    while ((nl = helper.buffer.indexOf('\n')) >= 0) {
      const line = helper.buffer.slice(0, nl).replace(/^/, '').replace(/\r$/, '');
      helper.buffer = helper.buffer.slice(nl + 1);
      const [id, status, ...rest] = line.split('\t');
      const job = helper.pending.get(id);
      if (!job) continue;
      helper.pending.delete(id); clearTimeout(job.timer);
      status === 'ok' ? job.resolve(rest.join('\t')) : job.reject(new Error(rest.join('\t') || 'helper error'));
    }
  });
  p.on('exit', () => {
    helper.proc = null;
    for (const job of helper.pending.values()) { clearTimeout(job.timer); job.reject(new Error('helper exited')); }
    helper.pending.clear();
  });
}
function helperCall(op, ...args) {
  return new Promise((resolve, reject) => {
    if (!helper.proc) helperStart();
    if (!helper.proc) return reject(new Error('helper unavailable'));
    const id = String(++helper.seq);
    const timer = setTimeout(() => { helper.pending.delete(id); reject(new Error('helper timeout')); }, 45000);
    helper.pending.set(id, { resolve, reject, timer });
    helper.proc.stdin.write([id, op, ...args].join('\t') + '\n');
  });
}
const inflight = new Map();   // de-duplicates concurrent requests for the same cached file
function once(key, fn) {
  if (inflight.has(key)) return inflight.get(key);
  const p = fn().finally(() => inflight.delete(key));
  inflight.set(key, p);
  return p;
}

// ---------------------------------------------------------------- libraries and items
function libById(id) { return config.libraries.find((l) => l.id === id && l.enabled !== false); }
function mediaKind(name) {
  const ext = path.extname(name).toLowerCase();
  return VIDEO_EXT.has(ext) ? 'video' : PHOTO_EXT.has(ext) ? 'photo' : null;
}
function wants(lib, kind) { return lib.type === 'mixed' || (lib.type === 'videos' && kind === 'video') || (lib.type === 'photos' && kind === 'photo'); }
// Also hides the 'Sample' clips and folders that come with downloaded movies.
function hiddenName(name) {
  return name.startsWith('.') || name.startsWith('$') || /^(desktop\.ini|thumbs\.db|system volume information|samples?)$/i.test(name) ||
    /(^|[\s._-])sample[\s._-]*\.(mkv|mp4|avi|m4v|mov|wmv|ts|webm)$/i.test(name);
}

// Resolves a library-relative path to an absolute one, refusing anything outside the library.
function resolveItem(lib, rel) {
  rel = (rel || '').replace(/\\/g, '/').replace(/^\/+/, '');
  if (lib.kind === 'files') {
    if (!rel) return { abs: null, rel: '' };
    const f = (lib.files || []).find((x) => x.id === rel);
    return f ? { abs: f.path, rel } : null;
  }
  const abs = path.resolve(lib.path, rel);
  const root = path.resolve(lib.path);
  if (abs !== root && !abs.toLowerCase().startsWith(root.toLowerCase() + path.sep)) return null;
  return { abs, rel };
}

// Turns release-style names into titles:
//   "Motor.City.2026.1080p.WEBRip.10Bit.DDP5.1.x265-NeoNoir.mkv"   -> "Motor City (2026)"
//   "Lanterns.S01E05.Lights.Out.1080p.WEBRip.x265-NeoNoir.mkv"      -> "Lanterns · S1 E5 · Lights Out"
//   "Lanterns.S01.1080p.WEBRip.10Bit.DDP5.1.x265-NeoNoir" (folder)  -> "Lanterns · Season 1"
const RELEASE_TAG = /(^|\s)(2160p|1080p|720p|576p|480p|4k|uhd|hdr(10)?\+?|dovi|x26[45]|h\s?26[45]|hevc|avc|10\s?bit|8\s?bit|web[\s-]?dl|web[\s-]?rip|web|blu[\s-]?ray|brrip|bdrip|hdrip|dvdrip|hdtv|remux|amzn|nf|dsnp|hmax|atvp|hulu|pcok|ddp?\s?\d(\s\d)?|dd\+|e?ac3|aac(\s?\d(\s\d)?)?|dts(-hd)?|truehd|atmos|flac|proper|repack|extended|unrated|imax|dual\s audio|multi|yify|yts|rarbg)(?=\s|$|-|\])/i;
function tidyTitle(s) {
  return s.replace(/[\[({]\s*[\])}]/g, ' ').replace(/[\s\-–:,([{]+$/, '').replace(/^[\s\-–:,]+/, '').replace(/\s{2,}/g, ' ').trim();
}
function cutTags(s) { const m = s.match(RELEASE_TAG); return tidyTitle(m ? s.slice(0, m.index) : s); }
function cleanTitle(name, isFolder) {
  const s = (isFolder ? name : name.replace(/\.[^.]+$/, '')).replace(/[._]+/g, ' ').replace(/\s+/g, ' ').trim();
  const ep = s.match(/^(.*?)\s*\bS(\d{1,2})\s?E(\d{1,3})\b(.*)$/i);
  if (ep) return [tidyTitle(ep[1]), `S${+ep[2]} E${+ep[3]}`, cutTags(ep[4])].filter(Boolean).join(' · ');
  const season = s.match(/^(.+?)\s*\b(?:S(\d{1,2})|Season\s*(\d{1,2}))\b/i);
  if (season && tidyTitle(season[1])) return `${tidyTitle(season[1])} · Season ${+(season[2] || season[3])}`;
  const years = [...s.matchAll(/(?:^|[\s(\[])((?:19|20)\d{2})(?=$|[\s)\]])/g)].filter((m) => m.index > 0);
  if (years.length) {
    const y = years[years.length - 1];
    let title = tidyTitle(cutTags(s.slice(0, y.index)));
    const dup = title.replace(new RegExp(`[\\s(]*${y[1]}\\)?$`), '').trim();   // "Pressure 2026 2026" -> "Pressure"
    if (dup) title = dup;
    if (title) return `${title} (${y[1]})`;
  }
  return cutTags(s) || name;
}

function enc(rel) { return rel.split('/').map(encodeURIComponent).join('/'); }

function itemFor(lib, rel, abs, st, kind) {
  const key = lib.id + ':' + rel;
  const p = state.progress[key];
  const m = state.meta[metaKey(abs, st)];
  const base = `${lib.id}/${enc(rel)}`;
  const out = {
    id: key, lib: lib.id, libName: lib.name, path: rel, type: kind,
    name: kind === 'video' ? cleanTitle(path.basename(abs)) : path.basename(abs).replace(/\.[^.]+$/, ''),
    file: path.basename(abs), size: st.size, mtime: st.mtimeMs,
    url: '/media/' + base, thumb: '/thumb/' + base, photo: kind === 'photo' ? '/photo/' + base : undefined,
    duration: m && m.duration || undefined, width: m && m.width || undefined, height: m && m.height || undefined,
    taken: m && m.taken || undefined,
    progress: p ? { pos: p.pos, dur: p.dur, watched: !!p.watched } : undefined
  };
  if (kind === 'video') {
    const q = quality(abs, st);
    if (q) { out.q = q; if (q.hdr) out.hdr = q.hdr; if (!out.duration && q.duration) out.duration = q.duration; }
  }
  return out;
}

function metaKey(abs, st) { return sha1(abs.toLowerCase() + '|' + st.size + '|' + Math.round(st.mtimeMs)); }

// ---------------------------------------------------------------- picture & sound quality
// What is really inside each video (read from its headers by probe.js, cached by file+size+date),
// with the file name's release tags as a fallback, summarised for badges on the TV.
const probeQueue = [], probing = new Set();
let probeRunning = 0;
function queueProbe(abs, st) {
  const k = metaKey(abs, st);
  if (state.probe[k] || probing.has(k)) return;
  probing.add(k);
  probeQueue.push({ k, abs });
  pumpProbes();
}
function pumpProbes() {
  while (probeRunning < 2 && probeQueue.length) {
    const { k, abs } = probeQueue.shift();
    probeRunning++;
    probeFile(k, abs).finally(() => { probeRunning--; pumpProbes(); });
  }
}
async function probeFile(k, abs) {
  try {
    const r = await probe(abs);
    state.probe[k] = { at: Date.now(), container: r.container, duration: r.duration || 0, video: r.video || null,
      audio: r.audio || [], subs: (r.subs || []).map((s) => ({ codec: s.codec, lang: s.lang, forced: s.forced || undefined })) };
  } catch (e) { state.probe[k] = { at: Date.now(), error: String(e.message || e) }; }
  probing.delete(k);
  saveStateSoon();
  return state.probe[k];
}
async function probeNow(abs, st) {
  const k = metaKey(abs, st);
  return state.probe[k] || probeFile(k, abs);
}

const TV_VIDEO = { hevc: 4096, av1: 4096, vp9: 4096, h264: 4096, mpeg2: 1920, mpeg4: 1920, vp8: 1920, mpeg1: 1920 };
const TV_AUDIO = new Set(['eac3', 'ac3', 'ac4', 'aac', 'opus', 'flac', 'vorbis', 'mp3', 'mp2', 'pcm']);
const AUDIO_NAME = { eac3: 'DD+', ac3: 'Dolby Digital', ac4: 'AC-4', truehd: 'TrueHD', dts: 'DTS', aac: 'AAC', opus: 'Opus', flac: 'FLAC', vorbis: 'Vorbis', mp3: 'MP3', mp2: 'MP2', pcm: 'PCM' };
const langOf = (l) => String(l || 'und').toLowerCase().split('-')[0];

function quality(abs, st) {
  const pr = state.probe[metaKey(abs, st)];
  const tags = path.basename(abs).replace(/[._]/g, ' ');
  const q = {};
  const v = pr && pr.video;
  if (v && v.width) {
    const w = v.width, h = v.height;
    q.res = w >= 3200 || h >= 2000 ? '4K' : w >= 1800 || h >= 1000 ? '1080p' : w >= 1200 || h >= 700 ? '720p' : 'SD';
    q.w = w; q.h = h; q.codec = v.codec; if (v.bits) q.bits = v.bits;
    if (v.hdr) q.hdr = v.hdr === 'HDR10' && /hdr10\s?(\+|plus)/i.test(tags) ? 'HDR10+' : v.hdr;
    if (v.dv) { q.dvProfile = v.dv.profile; q.dvBase = v.dvBase || undefined; }
    const max = TV_VIDEO[v.codec];
    if (!max) q.warn = `The TV has no decoder for this video's format (${v.codec})`;
    else if (Math.max(w, h) > max) q.warn = `This video (${w}×${h}) is larger than the TV can decode for ${v.codec.toUpperCase()}`;
  } else {
    if (/\b(2160p|4k|uhd)\b/i.test(tags)) q.res = '4K'; else if (/\b1080p\b/i.test(tags)) q.res = '1080p'; else if (/\b720p\b/i.test(tags)) q.res = '720p';
    if (/\b(dv|dovi|dolby\s?vision)\b/i.test(tags)) q.hdr = 'Dolby Vision';
    else if (/\bhdr10\s?(\+|plus)/i.test(tags)) q.hdr = 'HDR10+';
    else if (/\bhdr(10)?\b/i.test(tags)) q.hdr = 'HDR10';
  }
  const audio = (pr && pr.audio) || [];
  if (audio.length) {
    const playable = audio.filter((a) => TV_AUDIO.has(a.codec));
    const main = playable.find((a) => a.def) || playable[0] || audio[0];
    q.audio = AUDIO_NAME[main.codec] || main.codec.toUpperCase();
    if (main.channels) q.ch = main.channels === 6 ? '5.1' : main.channels === 8 ? '7.1' : main.channels === 2 ? 'Stereo' : main.channels === 1 ? 'Mono' : main.channels + ' ch';
    q.atmos = audio.some((a) => a.atmos) || (/\batmos\b/i.test(tags) && audio.some((a) => a.codec === 'eac3' || a.codec === 'truehd')) || undefined;
    const langs = [...new Set(audio.map((a) => langOf(a.lang)).filter((l) => l !== 'und'))];
    if (langs.length > 1) q.langs = langs;
    if (!playable.length) q.warn = q.warn || `The TV can't decode ${q.audio} sound; it may play silently unless your sound system supports it`;
  } else if (/\batmos\b/i.test(tags)) q.atmos = true;
  if (pr && pr.subs && pr.subs.length) q.subs = new Set(pr.subs.map((s) => langOf(s.lang))).size;
  if (pr && pr.duration) q.duration = pr.duration;
  return Object.keys(q).length ? q : null;
}
const metaQueue = new Set();
function queueMeta(abs, st) {
  const k = metaKey(abs, st);
  if (state.meta[k] || metaQueue.has(k)) return;
  metaQueue.add(k);
  helperCall('meta', abs).then((json) => { state.meta[k] = JSON.parse(json); saveStateSoon(); })
    .catch(() => { state.meta[k] = { duration: 0 }; }).finally(() => metaQueue.delete(k));
}

async function listFolder(lib, rel) {
  const r = resolveItem(lib, rel);
  if (!r) throw httpError(404, 'Not found');
  const folders = [], items = [];
  if (lib.kind === 'files') {
    for (const f of lib.files || []) {
      let st; try { st = await fsp.stat(f.path); } catch { continue; }
      const kind = mediaKind(f.path);
      if (kind) { if (kind === 'video') { queueMeta(f.path, st); queueProbe(f.path, st); } items.push(itemFor(lib, f.id, f.path, st, kind)); }
    }
  } else {
    let entries; try { entries = await fsp.readdir(r.abs, { withFileTypes: true }); } catch { throw httpError(404, 'Folder not available'); }
    for (const e of entries) {
      if (hiddenName(e.name)) continue;
      const childRel = r.rel ? r.rel + '/' + e.name : e.name;
      const abs = path.join(r.abs, e.name);
      if (e.isDirectory()) {
        folders.push({ type: 'folder', lib: lib.id, path: childRel, name: lib.type === 'photos' ? e.name : cleanTitle(e.name, true), id: lib.id + ':' + childRel });
      } else {
        const kind = mediaKind(e.name);
        if (!kind || !wants(lib, kind)) continue;
        let st; try { st = await fsp.stat(abs); } catch { continue; }
        if (kind === 'video') { queueMeta(abs, st); queueProbe(abs, st); }
        items.push(itemFor(lib, childRel, abs, st, kind));
      }
    }
    // Each folder gets a cover (its first media file, looking one level down) and an item count.
    await Promise.all(folders.map(async (f) => {
      const info = await folderPeek(lib, path.join(r.abs, path.basename(f.path)), f.path);
      Object.assign(f, info);
    }));
  }
  if (lib.kind !== 'files') for (let i = folders.length - 1; i >= 0; i--) if (!folders[i].count) folders.splice(i, 1);   // nothing to show inside
  folders.sort((a, b) => collator.compare(a.name, b.name));
  items.sort((a, b) => collator.compare(a.file, b.file));
  return { lib: { id: lib.id, name: lib.name, type: lib.type }, path: r.rel, folders, items };
}

async function folderPeek(lib, abs, rel) {
  let entries; try { entries = await fsp.readdir(abs, { withFileTypes: true }); } catch { return { count: 0 }; }
  let count = 0, cover = null;
  const subs = [];
  for (const e of entries) {
    if (hiddenName(e.name)) continue;
    if (e.isDirectory()) { subs.push(e.name); continue; }
    const kind = mediaKind(e.name);
    if (kind && wants(lib, kind)) { count++; if (!cover) cover = rel + '/' + e.name; }
  }
  // Subfolders count only if they hold something to show (so e.g. a software download folder stays hidden).
  for (const sub of subs.sort(collator.compare).slice(0, 40)) {
    try {
      const inner = await fsp.readdir(path.join(abs, sub));
      const f = inner.sort(collator.compare).find((n) => { const k = mediaKind(n); return k && !hiddenName(n) && wants(lib, k); });
      if (f) { count++; if (!cover) cover = rel + '/' + sub + '/' + f; }
    } catch { }
  }
  return { count, thumb: cover ? `/thumb/${lib.id}/${enc(cover)}` : undefined };
}

// ---------------------------------------------------------------- background index (recent, search)
let index = [];        // { lib, rel, abs, name, kind, size, mtime }
let indexing = false, indexDirty = true, indexedAt = 0;
const INDEX_LIMIT = 60000;

async function rebuildIndex() {
  if (indexing) { indexDirty = true; return; }
  indexing = true; indexDirty = false;
  const out = [];
  for (const lib of config.libraries.filter((l) => l.enabled !== false)) {
    if (lib.kind === 'files') {
      for (const f of lib.files || []) {
        try { const st = await fsp.stat(f.path); const kind = mediaKind(f.path); if (kind) out.push({ lib: lib.id, rel: f.id, abs: f.path, name: path.basename(f.path), kind, size: st.size, mtime: st.mtimeMs }); } catch { }
      }
      continue;
    }
    const walk = async (dir, rel, depth) => {
      if (out.length >= INDEX_LIMIT || depth > 14) return;
      let entries; try { entries = await fsp.readdir(dir, { withFileTypes: true }); } catch { return; }
      for (const e of entries) {
        if (hiddenName(e.name)) continue;
        const abs = path.join(dir, e.name), childRel = rel ? rel + '/' + e.name : e.name;
        if (e.isDirectory()) { await walk(abs, childRel, depth + 1); continue; }
        const kind = mediaKind(e.name);
        if (!kind || !wants(lib, kind)) continue;
        try { const st = await fsp.stat(abs); out.push({ lib: lib.id, rel: childRel, abs, name: e.name, kind, size: st.size, mtime: st.mtimeMs }); } catch { }
      }
    };
    await walk(lib.path, '', 0);
  }
  index = out; indexedAt = Date.now(); indexing = false;
  const live = new Set();
  for (const e of out) if (e.kind === 'video') { const st = { size: e.size, mtimeMs: e.mtime }; live.add(metaKey(e.abs, st)); queueProbe(e.abs, st); }   // badges ready before anyone browses
  if (out.length < INDEX_LIMIT) for (const k of Object.keys(state.probe)) if (!live.has(k) && !probing.has(k)) delete state.probe[k];   // files that are gone
  log(`indexed ${out.length} files in ${config.libraries.length} libraries`);
  if (indexDirty) setTimeout(rebuildIndex, 1000);
}
function indexItem(e) {
  const lib = libById(e.lib); if (!lib) return null;
  return itemFor(lib, e.rel, e.abs, { size: e.size, mtimeMs: e.mtime }, e.kind);
}

let watchers = [];
function watchLibraries() {
  for (const w of watchers) try { w.close(); } catch { }
  watchers = [];
  let timer = null;
  const dirty = () => { clearTimeout(timer); timer = setTimeout(rebuildIndex, 5000); };
  for (const lib of config.libraries) {
    if (lib.kind !== 'folder' || lib.enabled === false) continue;
    try { watchers.push(fs.watch(lib.path, { recursive: true }, dirty)); } catch { }
  }
}

// ---------------------------------------------------------------- devices and activity
function clientIp(req) { return (req.socket.remoteAddress || '').replace(/^::ffff:/, ''); }
function isLocal(req) { const ip = clientIp(req); return ip === '127.0.0.1' || ip === '::1'; }
function isPrivate(ip) {
  return /^(127\.|10\.|192\.168\.|169\.254\.)/.test(ip) || /^172\.(1[6-9]|2\d|3[01])\./.test(ip) || ip === '::1' || /^f[cd]|^fe80/i.test(ip);
}
function touchDevice(req) {
  const ip = clientIp(req);
  if (isLocal(req)) return null;
  const ua = req.headers['user-agent'] || '';
  const m = ua.match(/VladStreamDeck\/([\d.]+)\s*\(([^)]*)\)/);
  const d = state.devices[ip] || (state.devices[ip] = { ip, firstSeen: Date.now() });
  d.lastSeen = Date.now();
  if (m) { d.app = m[1]; d.name = m[2]; } else if (!d.name) d.name = /Android/.test(ua) ? 'Android device' : 'Browser';
  return d;
}
function addActivity(req, action, item) {
  const d = touchDevice(req);
  state.activity.unshift({ time: Date.now(), device: d ? d.name : 'This PC', ip: clientIp(req), action, name: item.name || item.file, type: item.type, lib: item.libName });
  state.activity.length = Math.min(state.activity.length, 60);
  saveStateSoon();
}

// ---------------------------------------------------------------- HTTP helpers
function httpError(code, message) { const e = new Error(message); e.code = code; return e; }
function sendJson(res, code, obj) {
  const body = JSON.stringify(obj);
  res.writeHead(code, { 'Content-Type': 'application/json; charset=utf-8', 'Cache-Control': 'no-store', 'Content-Length': Buffer.byteLength(body) });
  res.end(body);
}
function readBody(req) {
  return new Promise((resolve, reject) => {
    let data = '';
    req.setEncoding('utf8');
    req.on('data', (c) => { data += c; if (data.length > 1e6) { reject(httpError(413, 'Too large')); req.destroy(); } });
    req.on('end', () => { try { resolve(data ? JSON.parse(data) : {}); } catch { reject(httpError(400, 'Bad JSON')); } });
    req.on('error', reject);
  });
}

// Streams a file with HTTP range support, so the TV can seek instantly.
async function sendFile(req, res, abs, opts = {}) {
  let st; try { st = await fsp.stat(abs); } catch { throw httpError(404, 'File not found'); }
  const type = opts.type || MIME[path.extname(abs).toLowerCase()] || 'application/octet-stream';
  const headers = { 'Content-Type': type, 'Accept-Ranges': 'bytes', 'Last-Modified': new Date(st.mtimeMs).toUTCString() };
  if (opts.cache) headers['Cache-Control'] = typeof opts.cache === 'string' ? opts.cache : `max-age=${opts.cache}`;
  let start = 0, end = st.size - 1, code = 200;
  const range = /^bytes=(\d*)-(\d*)$/.exec(req.headers.range || '');
  if (range && st.size > 0) {
    if (range[1] === '') { start = Math.max(0, st.size - Number(range[2])); }
    else { start = Number(range[1]); if (range[2] !== '') end = Math.min(Number(range[2]), st.size - 1); }
    if (start > end || start >= st.size) { res.writeHead(416, { 'Content-Range': `bytes */${st.size}` }); return res.end(); }
    code = 206; headers['Content-Range'] = `bytes ${start}-${end}/${st.size}`;
  }
  headers['Content-Length'] = st.size === 0 ? 0 : end - start + 1;
  res.writeHead(code, headers);
  if (req.method === 'HEAD' || st.size === 0) return res.end();
  const stream = fs.createReadStream(abs, { start, end, highWaterMark: 256 * 1024 });
  stream.on('error', () => res.destroy());
  res.on('close', () => stream.destroy());
  stream.pipe(res);
}

async function cachedImage(op, lib, rel, size) {
  const r = resolveItem(lib, rel);
  if (!r || !r.abs) throw httpError(404, 'Not found');
  let st; try { st = await fsp.stat(r.abs); } catch { throw httpError(404, 'File not found'); }
  const file = path.join(CACHE, op, sha1(`${r.abs.toLowerCase()}|${st.size}|${Math.round(st.mtimeMs)}|${size}`) + '.jpg');
  if (fs.existsSync(file)) return file;
  if (fs.existsSync(file + '.none')) throw httpError(404, 'No preview');
  return once(file, async () => {
    try { await helperCall(op, r.abs, file, String(size)); return file; }
    catch (e) { if (op === 'thumb') fs.writeFile(file + '.none', '', () => { }); throw httpError(404, 'No preview: ' + e.message); }
  });
}

// ---- subtitles: files next to the video ("Movie.en.srt", "Movie.English.forced.srt") and in
// "Subs"/"Subtitles" folders ("Subs/English.srt", "Subs/Movie/2_English.srt").
const LANGS = {
  en: ['en', 'eng', 'english'], fr: ['fr', 'fre', 'fra', 'french', 'francais'], es: ['es', 'spa', 'spanish', 'espanol', 'latino'],
  pt: ['pt', 'por', 'portuguese', 'brazilian', 'ptbr', 'pt-br'], de: ['de', 'ger', 'deu', 'german'], it: ['it', 'ita', 'italian'],
  ar: ['ar', 'ara', 'arabic'], sw: ['sw', 'swa', 'swahili', 'kiswahili'], zh: ['zh', 'chi', 'zho', 'chinese'], hi: ['hi', 'hin', 'hindi'],
  ru: ['ru', 'rus', 'russian'], ja: ['ja', 'jpn', 'japanese'], ko: ['ko', 'kor', 'korean'], nl: ['nl', 'dut', 'nld', 'dutch'],
  tr: ['tr', 'tur', 'turkish'], pl: ['pl', 'pol', 'polish'], sv: ['sv', 'swe', 'swedish'], id: ['id', 'ind', 'indonesian']
};
const LANG_NAMES = { en: 'English', fr: 'French', es: 'Spanish', pt: 'Portuguese', de: 'German', it: 'Italian', ar: 'Arabic', sw: 'Swahili', zh: 'Chinese', hi: 'Hindi', ru: 'Russian', ja: 'Japanese', ko: 'Korean', nl: 'Dutch', tr: 'Turkish', pl: 'Polish', sv: 'Swedish', id: 'Indonesian' };
const SUBTITLE_EXT = ['.srt', '.vtt', '.ass', '.ssa'];
function detectLang(text) {
  const tokens = text.toLowerCase().split(/[^a-z-]+/).filter(Boolean);
  for (const [code, names] of Object.entries(LANGS)) if (tokens.some((t) => names.includes(t))) return code;
  return null;
}
function findSubtitles(abs) {
  const dir = path.dirname(abs), base = path.basename(abs).replace(/\.[^.]+$/, '');
  const found = [];
  const add = (file, hint) => {
    const lang = detectLang(hint);
    const forced = /forced/i.test(hint), sdh = /\b(sdh|hi|cc)\b/i.test(hint);
    found.push({ file, lang, forced, label: [lang ? LANG_NAMES[lang] : (hint.replace(/[._]+/g, ' ').trim() || 'Subtitles'), forced ? '(forced)' : '', sdh ? '(SDH)' : ''].filter(Boolean).join(' ') });
  };
  let names = []; try { names = fs.readdirSync(dir); } catch { }
  for (const n of names) {
    const ext = path.extname(n).toLowerCase();
    if (SUBTITLE_EXT.includes(ext) && n.toLowerCase().startsWith(base.toLowerCase())) add(path.join(dir, n), n.slice(base.length, -ext.length));
  }
  for (const folder of names.filter((n) => /^(subs?|subtitles?)$/i.test(n))) {
    const scan = (d, depth) => {
      let list = []; try { list = fs.readdirSync(d, { withFileTypes: true }); } catch { return; }
      for (const e of list) {
        const p = path.join(d, e.name);
        if (e.isDirectory() && depth < 1 && (names.length < 3 || e.name.toLowerCase().startsWith(base.toLowerCase().slice(0, 12)))) scan(p, depth + 1);
        else if (SUBTITLE_EXT.includes(path.extname(e.name).toLowerCase())) add(p, e.name.replace(/\.[^.]+$/, ''));
      }
    };
    scan(path.join(dir, folder), 0);
  }
  found.sort((a, b) => (a.lang === 'en' ? -1 : 0) - (b.lang === 'en' ? -1 : 0) || Number(a.forced) - Number(b.forced) || collator.compare(a.label, b.label));
  return found.map((s, i) => ({ index: i, label: s.label, lang: s.lang, forced: s.forced, format: path.extname(s.file).slice(1).toLowerCase(), _file: s.file }));
}
// Subtitle text as UTF-8 SRT/VTT; legacy Windows-1252 files are converted, ASS/SSA become SRT.
function subtitleText(file) {
  const buf = fs.readFileSync(file);
  let text;
  try { text = new TextDecoder('utf-8', { fatal: true }).decode(buf); } catch { text = new TextDecoder('windows-1252').decode(buf); }
  text = text.replace(/^/, '');
  if (/\.(ass|ssa)$/i.test(file)) {
    const out = []; let n = 0, format = null;
    const ts = (t) => { const m = /(\d+):(\d+):(\d+)[.:](\d+)/.exec(t); if (!m) return '00:00:00,000'; return `${m[1].padStart(2, '0')}:${m[2]}:${m[3]},${m[4].padEnd(3, '0').slice(0, 3)}`; };
    for (const line of text.split(/\r?\n/)) {
      if (/^Format:/i.test(line) && !format) format = line.slice(7).split(',').map((s) => s.trim().toLowerCase());
      if (!/^Dialogue:/i.test(line)) continue;
      const parts = line.slice(9).split(','); const f = format || ['layer', 'start', 'end', 'style', 'name', 'marginl', 'marginr', 'marginv', 'effect', 'text'];
      const ti = f.indexOf('text');
      const body = parts.slice(ti).join(',').replace(/\{[^}]*\}/g, '').replace(/\\N/gi, '\n').trim();
      if (body) out.push(`${++n}\n${ts(parts[f.indexOf('start')])} --> ${ts(parts[f.indexOf('end')])}\n${body}\n`);
    }
    text = out.join('\n');
  }
  return text;
}

function lanAddresses() {
  const out = [];
  for (const [name, list] of Object.entries(os.networkInterfaces())) {
    for (const a of list || []) if (a.family === 'IPv4' && !a.internal && isPrivate(a.address) && !/vEthernet|WSL|Hyper-V|VirtualBox|VMware/i.test(name)) out.push({ name, address: a.address, netmask: a.netmask });
  }
  return out;
}
function addressFor(remoteIp) {
  const lan = lanAddresses();
  const same = lan.find((a) => a.address.split('.').slice(0, 3).join('.') === String(remoteIp).split('.').slice(0, 3).join('.'));
  return (same || lan[0] || { address: '127.0.0.1' }).address;
}

// ---------------------------------------------------------------- TV integration (adb)
function tvSettings() {
  const cfg = readJson(path.join(ROOT, '..', 'tv-config.json'), {});
  const adb = [path.join(process.env.LOCALAPPDATA || '', 'Android', 'Sdk', 'platform-tools', 'adb.exe')].find((p) => fs.existsSync(p)) || 'adb';
  return { device: cfg.device, adb };
}
function run(cmd, args, timeout = 120000) {
  return new Promise((resolve) => execFile(cmd, args, { windowsHide: true, timeout, maxBuffer: 4 * 1024 * 1024 }, (err, stdout, stderr) =>
    resolve({ ok: !err, out: (String(stdout) + String(stderr)).trim() })));
}
let tvCache = { at: 0, value: null };
async function tvStatus(force) {
  if (!force && Date.now() - tvCache.at < 20000 && tvCache.value) return tvCache.value;
  const { device, adb } = tvSettings();
  const v = { device, reachable: false, installed: false, version: null, apkVersion: apkVersion() };
  if (device) {
    await run(adb, ['connect', device], 8000);
    const st = await run(adb, ['-s', device, 'get-state'], 8000);
    v.reachable = /device/.test(st.out);
    if (v.reachable) {
      const d = await run(adb, ['-s', device, 'shell', 'dumpsys', 'package', TV_PACKAGE], 15000);
      const m = /versionName=(\S+)/.exec(d.out);
      if (m) { v.installed = true; v.version = m[1]; }
    }
  }
  tvCache = { at: Date.now(), value: v };
  return v;
}
function apkVersion() {
  try { const j = readJson(path.join(ROOT, 'android', 'build', 'version.json'), null); return j && fs.existsSync(APK) ? j.versionName : null; } catch { return null; }
}
async function tvOpen() {
  const { device, adb } = tvSettings();
  if (!device) throw httpError(400, 'No TV configured (tv-config.json)');
  const url = `http://${addressFor(device.split(':')[0])}:${config.port}`;
  const r = await run(adb, ['-s', device, 'shell', 'am', 'start', '-n', `${TV_PACKAGE}/.MainActivity`, '--es', 'server', url], 20000);
  return { ok: r.ok && !/Error/.test(r.out), url, out: r.out };
}

// ---------------------------------------------------------------- routes
const routes = [];
function route(method, pattern, handler, opts = {}) { routes.push({ method, pattern, handler, opts }); }

async function handle(req, res) {
  const u = new URL(req.url, 'http://x');
  const ip = clientIp(req);
  if (!isPrivate(ip)) { res.writeHead(403); return res.end('VladStream Deck only serves your home network.'); }
  for (const r of routes) {
    if (r.method !== req.method && !(r.method === 'GET' && req.method === 'HEAD')) continue;
    const m = typeof r.pattern === 'string' ? (u.pathname === r.pattern ? [] : null) : r.pattern.exec(u.pathname);
    if (!m) continue;
    if (r.opts.admin) {
      // Management only from this PC, from the manager page itself (custom header blocks cross-site requests).
      const host = (req.headers.host || '').split(':')[0];
      if (!isLocal(req) || !/^(localhost|127\.0\.0\.1)$/.test(host) || req.headers['x-vladstream'] !== '1') throw httpError(403, 'Management is only available on this PC.');
    }
    return r.handler(req, res, u, m);
  }
  throw httpError(404, 'Not found');
}

function libraryList() {
  const counts = {};
  for (const e of index) { const c = counts[e.lib] || (counts[e.lib] = { videos: 0, photos: 0, bytes: 0 }); c[e.kind === 'video' ? 'videos' : 'photos']++; c.bytes += e.size; }
  return config.libraries.map((l) => Object.assign({ id: l.id, name: l.name, type: l.type, kind: l.kind, path: l.path, files: l.kind === 'files' ? (l.files || []).length : undefined, enabled: l.enabled !== false }, counts[l.id] || { videos: 0, photos: 0, bytes: 0 }));
}

// Static pages: /tv (the TV app's interface) and /manage (this PC's manager).
route('GET', '/', (req, res) => { res.writeHead(302, { Location: isLocal(req) ? '/manage/' : '/tv/' }); res.end(); });
route('GET', /^\/(tv|manage)$/, (req, res, u, m) => { res.writeHead(302, { Location: `/${m[1]}/` }); res.end(); });
route('GET', /^\/(tv|manage)\/(.*)$/, async (req, res, u, m) => {
  const dir = path.join(WEB, m[1]);
  const file = path.resolve(dir, m[2] || 'index.html');
  if (!file.startsWith(dir)) throw httpError(404, 'Not found');
  if (m[1] === 'manage' && !isLocal(req)) throw httpError(403, 'The manager is only available on this PC.');
  await sendFile(req, res, file, { cache: 'no-cache' });   // always revalidate, so interface updates reach the TV at once
});

route('GET', '/api/info', (req, res) => {
  touchDevice(req);
  sendJson(res, 200, { name: config.serverName, version: VERSION, libraries: libraryList().filter((l) => l.enabled).map(({ path: _p, ...l }) => l) });
});

route('GET', '/api/home', (req, res) => {
  touchDevice(req);
  const byMtime = [...index].sort((a, b) => b.mtime - a.mtime);
  const cont = Object.entries(state.progress)
    .filter(([, p]) => !p.watched && p.pos > 20 && p.dur > 0)
    .sort((a, b) => b[1].updated - a[1].updated).slice(0, 20)
    .map(([key]) => { const [libId, ...rest] = key.split(':'); const rel = rest.join(':'); const e = index.find((x) => x.lib === libId && x.rel === rel); return e && indexItem(e); })
    .filter(Boolean);
  sendJson(res, 200, {
    name: config.serverName,
    continue: cont,
    recentVideos: byMtime.filter((e) => e.kind === 'video').slice(0, 24).map(indexItem).filter(Boolean),
    recentPhotos: byMtime.filter((e) => e.kind === 'photo').slice(0, 30).map(indexItem).filter(Boolean),
    libraries: libraryList().filter((l) => l.enabled).map(({ path: _p, ...l }) => l),
    indexing, indexedAt
  });
});

route('GET', '/api/browse', async (req, res, u) => {
  touchDevice(req);
  const lib = libById(u.searchParams.get('lib'));
  if (!lib) throw httpError(404, 'Library not found');
  sendJson(res, 200, await listFolder(lib, u.searchParams.get('path') || ''));
});

route('GET', '/api/search', (req, res, u) => {
  touchDevice(req);
  const words = (u.searchParams.get('q') || '').toLowerCase().split(/\s+/).filter(Boolean);
  if (!words.length) return sendJson(res, 200, { items: [] });
  const items = index.filter((e) => { const s = (e.rel + ' ' + e.name).toLowerCase(); return words.every((w) => s.includes(w)); })
    .sort((a, b) => b.mtime - a.mtime).slice(0, 120).map(indexItem).filter(Boolean);
  sendJson(res, 200, { items });
});

route('POST', '/api/progress', async (req, res) => {
  const b = await readBody(req);
  const lib = libById(b.lib); if (!lib) throw httpError(404, 'Library not found');
  const key = lib.id + ':' + b.path;
  const prev = state.progress[key];
  const watched = b.dur > 0 && (b.pos / b.dur > 0.92 || b.dur - b.pos < 90);
  // Keep the client's position if it is newer (the TV also saves locally while the PC is unreachable).
  const updated = Number(b.at) > 0 && Number(b.at) <= Date.now() + 60e3 ? Number(b.at) : Date.now();
  if (prev && prev.updated > updated) return sendJson(res, 200, { ok: true, watched: prev.watched, kept: 'newer' });
  state.progress[key] = { pos: Math.max(0, Math.round(Number(b.pos) * 10) / 10 || 0), dur: Math.max(0, Math.round(Number(b.dur)) || 0), watched, updated };
  const d = touchDevice(req);
  const r = resolveItem(lib, b.path);
  if (d && r && r.abs) {
    d.nowPlaying = b.stopped ? null : { name: cleanTitle(path.basename(r.abs)), pos: b.pos, dur: b.dur, at: Date.now() };
    if (!prev || b.started) addActivity(req, 'played', { name: cleanTitle(path.basename(r.abs)), type: 'video', libName: lib.name });
  }
  saveStateSoon();
  sendJson(res, 200, { ok: true, watched });
});

route('POST', '/api/viewed', async (req, res) => {
  const b = await readBody(req);
  const lib = libById(b.lib); if (!lib) throw httpError(404, 'Library not found');
  addActivity(req, b.action || 'viewed', { name: b.name, type: b.type || 'photo', libName: lib.name });
  sendJson(res, 200, { ok: true });
});

route('GET', /^\/media\/([^/]+)\/(.+)$/, async (req, res, u, m) => {
  const lib = libById(m[1]); if (!lib) throw httpError(404, 'Library not found');
  const r = resolveItem(lib, decodeURIComponent(m[2]));
  if (!r || !r.abs) throw httpError(404, 'Not found');
  touchDevice(req);
  await sendFile(req, res, r.abs);
});

route('GET', /^\/thumb\/([^/]+)\/(.+)$/, async (req, res, u, m) => {
  const lib = libById(m[1]); if (!lib) throw httpError(404, 'Library not found');
  const size = Math.min(1280, Math.max(96, Number(u.searchParams.get('s')) || 400));
  await sendFile(req, res, await cachedImage('thumb', lib, decodeURIComponent(m[2]), size), { type: 'image/jpeg', cache: 604800 });
});

route('GET', /^\/photo\/([^/]+)\/(.+)$/, async (req, res, u, m) => {
  const lib = libById(m[1]); if (!lib) throw httpError(404, 'Library not found');
  const rel = decodeURIComponent(m[2]);
  const size = Math.min(3840, Math.max(320, Number(u.searchParams.get('s')) || 1920));
  try { await sendFile(req, res, await cachedImage('photo', lib, rel, size), { type: 'image/jpeg', cache: 604800 }); }
  catch (e) {   // formats GDI+ can't read (HEIC, WebP): send the original and let the TV decode it
    const r = resolveItem(lib, rel); if (!r || !r.abs) throw e;
    await sendFile(req, res, r.abs, { cache: 3600 });
  }
});

route('GET', /^\/subs\/([^/]+)\/(.+)$/, async (req, res, u, m) => {
  const lib = libById(m[1]); if (!lib) throw httpError(404, 'Library not found');
  const r = resolveItem(lib, decodeURIComponent(m[2]));
  const subs = r && r.abs ? findSubtitles(r.abs) : [];
  const s = subs[Number(u.searchParams.get('i')) || 0];
  if (!s) throw httpError(404, 'No subtitles');
  const text = subtitleText(s._file);
  const vtt = /^WEBVTT/.test(text);
  res.writeHead(200, { 'Content-Type': vtt ? 'text/vtt; charset=utf-8' : 'application/x-subrip; charset=utf-8', 'Cache-Control': 'no-store' });
  res.end(text);
});

// Everything the player needs to start a video in one call: the item, exact resume position,
// subtitle files, the choices remembered for this video, global preferences, and the folder's
// other videos for "next"/"previous".
route('GET', '/api/play', async (req, res, u) => {
  touchDevice(req);
  const lib = libById(u.searchParams.get('lib')); if (!lib) throw httpError(404, 'Library not found');
  const rel = u.searchParams.get('path') || '';
  const r = resolveItem(lib, rel); if (!r || !r.abs) throw httpError(404, 'Not found');
  let st; try { st = await fsp.stat(r.abs); } catch { throw httpError(404, 'File not found'); }
  await Promise.race([probeNow(r.abs, st), new Promise((ok) => setTimeout(ok, 2500))]).catch(() => { });
  const item = itemFor(lib, r.rel, r.abs, st, 'video');
  const key = lib.id + ':' + r.rel;
  const subtitles = findSubtitles(r.abs).map(({ _file, ...s }) => Object.assign(s, { url: `/subs/${lib.id}/${enc(r.rel)}?i=${s.index}` }));
  let playlist = [];
  try {
    const parentRel = lib.kind === 'files' ? '' : r.rel.split('/').slice(0, -1).join('/');
    const listing = await listFolder(lib, parentRel);
    playlist = listing.items.filter((i) => i.type === 'video').map((i) => ({ lib: i.lib, path: i.path, name: i.name, thumb: i.thumb, duration: i.duration }));
  } catch { }
  const p = state.progress[key];
  sendJson(res, 200, {
    item, subtitles, playlist,
    resume: p && !p.watched && p.pos > 15 ? p.pos : 0,
    resumeAt: p ? p.updated : 0,
    watched: !!(p && p.watched),
    prefs: (state.prefs.items || {})[key] || null,
    global: state.prefs.global || {}
  });
});

// Remembered audio/subtitle choices: per video ("item") and as defaults for every video ("global").
route('POST', '/api/prefs', async (req, res) => {
  const b = await readBody(req);
  state.prefs.items = state.prefs.items || {};
  if (b.lib && typeof b.path === 'string' && b.item && typeof b.item === 'object') {
    const key = b.lib + ':' + b.path;
    state.prefs.items[key] = Object.assign({}, state.prefs.items[key], b.item, { updated: Date.now() });
  }
  if (b.global && typeof b.global === 'object') state.prefs.global = Object.assign({}, state.prefs.global, b.global);
  saveStateSoon();
  sendJson(res, 200, { ok: true, global: state.prefs.global || {} });
});

// ---- management (this PC only)
route('GET', '/api/admin/status', async (req, res, u) => {
  const now = Date.now();
  sendJson(res, 200, {
    name: config.serverName, version: VERSION, port: config.port, uptime: process.uptime(),
    addresses: lanAddresses().map((a) => `http://${a.address}:${config.port}`),
    libraries: libraryList(), indexing, indexedAt, total: index.length,
    devices: Object.values(state.devices).filter((d) => now - d.lastSeen < 7 * 86400e3).sort((a, b) => b.lastSeen - a.lastSeen)
      .map((d) => Object.assign({}, d, { online: now - d.lastSeen < 120e3, nowPlaying: d.nowPlaying && now - d.nowPlaying.at < 60e3 ? d.nowPlaying : null })),
    activity: state.activity.slice(0, 30),
    tv: await tvStatus(u.searchParams.get('refresh') === '1')
  });
}, { admin: true });

route('POST', '/api/admin/pick', async (req, res) => {
  const b = await readBody(req);
  const r = await run(HELPER, [b.mode === 'files' ? 'pick-files' : 'pick-folder'], 15 * 60000);
  sendJson(res, 200, { paths: r.out.replace(/^/, '').split(/\r?\n/).map((s) => s.trim()).filter(Boolean) });
}, { admin: true });

route('POST', '/api/admin/libraries', async (req, res) => {
  const b = await readBody(req);
  const type = ['videos', 'photos', 'mixed'].includes(b.type) ? b.type : 'mixed';
  let lib;
  if (b.kind === 'files') {
    const files = (b.files || []).filter((f) => mediaKind(f) && fs.existsSync(f)).map((f) => ({ id: sha1(f.toLowerCase()).slice(0, 12) + path.extname(f).toLowerCase(), path: f }));
    if (!files.length) throw httpError(400, 'No videos or photos selected');
    lib = { id: newId(), name: b.name || 'My picks', type, kind: 'files', files, addedAt: Date.now() };
  } else {
    if (!b.path || !fs.existsSync(b.path) || !fs.statSync(b.path).isDirectory()) throw httpError(400, 'Folder not found');
    lib = { id: newId(), name: b.name || path.basename(b.path) || b.path, type, kind: 'folder', path: b.path, addedAt: Date.now() };
  }
  config.libraries.push(lib); saveConfig(); watchLibraries(); rebuildIndex();
  sendJson(res, 200, lib);
}, { admin: true });

route('PATCH', /^\/api\/admin\/libraries\/([^/]+)$/, async (req, res, u, m) => {
  const lib = config.libraries.find((l) => l.id === m[1]); if (!lib) throw httpError(404, 'Library not found');
  const b = await readBody(req);
  if (typeof b.name === 'string' && b.name.trim()) lib.name = b.name.trim().slice(0, 60);
  if (['videos', 'photos', 'mixed'].includes(b.type)) lib.type = b.type;
  if (typeof b.enabled === 'boolean') lib.enabled = b.enabled;
  if (Array.isArray(b.addFiles) && lib.kind === 'files') {
    for (const f of b.addFiles) if (mediaKind(f) && fs.existsSync(f) && !lib.files.some((x) => x.path.toLowerCase() === f.toLowerCase())) lib.files.push({ id: sha1(f.toLowerCase()).slice(0, 12) + path.extname(f).toLowerCase(), path: f });
  }
  if (Array.isArray(b.removeFiles) && lib.kind === 'files') lib.files = lib.files.filter((x) => !b.removeFiles.includes(x.id));
  if (typeof b.index === 'number') { config.libraries.splice(config.libraries.indexOf(lib), 1); config.libraries.splice(Math.max(0, Math.min(b.index, config.libraries.length)), 0, lib); }
  saveConfig(); watchLibraries(); rebuildIndex();
  sendJson(res, 200, lib);
}, { admin: true });

route('GET', /^\/api\/admin\/libraries\/([^/]+)\/files$/, (req, res, u, m) => {
  const lib = config.libraries.find((l) => l.id === m[1]); if (!lib) throw httpError(404, 'Library not found');
  sendJson(res, 200, { files: (lib.files || []).map((f) => ({ id: f.id, path: f.path, name: path.basename(f.path), exists: fs.existsSync(f.path) })) });
}, { admin: true });

route('DELETE', /^\/api\/admin\/libraries\/([^/]+)$/, (req, res, u, m) => {
  const i = config.libraries.findIndex((l) => l.id === m[1]); if (i < 0) throw httpError(404, 'Library not found');
  config.libraries.splice(i, 1); saveConfig(); watchLibraries(); rebuildIndex();
  sendJson(res, 200, { ok: true });
}, { admin: true });

route('POST', '/api/admin/settings', async (req, res) => {
  const b = await readBody(req);
  if (typeof b.serverName === 'string' && b.serverName.trim()) config.serverName = b.serverName.trim().slice(0, 40);
  saveConfig(); sendJson(res, 200, { ok: true, name: config.serverName });
}, { admin: true });

route('POST', '/api/admin/rescan', (req, res) => { rebuildIndex(); sendJson(res, 200, { ok: true }); }, { admin: true });

route('POST', '/api/admin/clear-history', (req, res) => { state.progress = {}; state.activity = []; saveStateSoon(); sendJson(res, 200, { ok: true }); }, { admin: true });
route('POST', '/api/admin/clear-prefs', (req, res) => { state.prefs = { global: {}, items: {} }; saveStateSoon(); sendJson(res, 200, { ok: true }); }, { admin: true });

route('POST', '/api/admin/reveal', async (req, res) => {
  const b = await readBody(req);
  const lib = config.libraries.find((l) => l.id === b.lib);
  const target = lib && (lib.kind === 'folder' ? lib.path : (lib.files[0] || {}).path);
  if (target) spawn('explorer.exe', lib.kind === 'folder' ? [target] : ['/select,', target], { detached: true, stdio: 'ignore' }).unref();
  sendJson(res, 200, { ok: !!target });
}, { admin: true });

route('POST', '/api/admin/tv/install', async (req, res) => {
  const { device, adb } = tvSettings();
  if (!device) throw httpError(400, 'No TV configured (tv-config.json)');
  if (!fs.existsSync(APK)) throw httpError(400, 'The TV app has not been built yet.');
  await run(adb, ['connect', device], 8000);
  const r = await run(adb, ['-s', device, 'install', '-r', APK], 300000);
  if (!/Success/.test(r.out)) throw httpError(500, 'Install failed: ' + r.out.slice(-300));
  const open = await tvOpen();
  tvCache.at = 0;
  sendJson(res, 200, { ok: true, opened: open.ok, url: open.url });
}, { admin: true });

route('POST', '/api/admin/tv/open', async (req, res) => { sendJson(res, 200, await tvOpen()); }, { admin: true });

// ---------------------------------------------------------------- start
const server = http.createServer((req, res) => {
  handle(req, res).catch((e) => {
    if (res.headersSent) return res.destroy();
    sendJson(res, e.code && e.code >= 400 && e.code < 600 ? e.code : 500, { error: e.message });
    if (!e.code || e.code >= 500) log(`${req.method} ${req.url}: ${e.stack || e.message}`);
  });
});
server.keepAliveTimeout = 65000;
server.on('error', (e) => { log('server error: ' + e.message); process.exit(e.code === 'EADDRINUSE' ? 3 : 1); });
server.listen(config.port, '0.0.0.0', () => {
  log(`VladStream Deck ${VERSION} on port ${config.port}: ${lanAddresses().map((a) => a.address).join(', ')}`);
  rebuildIndex(); watchLibraries(); helperStart();
  setInterval(() => { if (Date.now() - indexedAt > 15 * 60e3) rebuildIndex(); }, 60e3);
});

// LAN discovery: the TV app broadcasts VLADSTREAM_DISCOVER; we answer with our address.
const udp = dgram.createSocket({ type: 'udp4', reuseAddr: true });
udp.on('message', (msg, rinfo) => {
  if (!isPrivate(rinfo.address) || !/^VLADSTREAM_DISCOVER/.test(msg.toString())) return;
  const reply = Buffer.from(JSON.stringify({ app: 'VladStreamDeck', name: config.serverName, version: VERSION, url: `http://${addressFor(rinfo.address)}:${config.port}` }));
  udp.send(reply, rinfo.port, rinfo.address);
});
udp.on('error', (e) => log('discovery disabled: ' + e.message));
udp.bind(DISCOVERY_PORT);

process.on('SIGINT', () => { try { writeJsonAtomic(STATE_PATH, state); } catch { } process.exit(0); });
