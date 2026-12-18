'use strict';
// VladStream Deck TV interface. Runs in the TV app's WebView (window.VladStream is the native bridge)
// and in any browser for testing. Navigation is built for a TV remote: arrows, OK, Back.

const native = window.VladStream || null;
const $ = (s, r = document) => r.querySelector(s);
const $$ = (s, r = document) => Array.from(r.querySelectorAll(s));
const view = $('#view');

const ICON = {
  play: '<svg viewBox="0 0 24 24"><path d="M8 5v14l11-7z"/></svg>',
  restart: '<svg viewBox="0 0 24 24"><path d="M12 5V2L7 6l5 4V7a6 6 0 1 1-6 6H4a8 8 0 1 0 8-8z"/></svg>',
  folder: '<svg viewBox="0 0 24 24"><path d="M10 4H4a2 2 0 0 0-2 2v12a2 2 0 0 0 2 2h16a2 2 0 0 0 2-2V8a2 2 0 0 0-2-2h-8z"/></svg>',
  video: '<svg viewBox="0 0 24 24"><path d="M4 4h16a2 2 0 0 1 2 2v12a2 2 0 0 1-2 2H4a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2zm6 4.5v7l6-3.5z"/></svg>',
  photo: '<svg viewBox="0 0 24 24"><path d="M21 19V5a2 2 0 0 0-2-2H5a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h14a2 2 0 0 0 2-2zM8.5 13.5l2.5 3 3.5-4.5 4.5 6H5z"/></svg>',
  mixed: '<svg viewBox="0 0 24 24"><path d="M4 6H2v14a2 2 0 0 0 2 2h14v-2H4zm16-4H8a2 2 0 0 0-2 2v12a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V4a2 2 0 0 0-2-2zm-8 12.5v-9l6 4.5z"/></svg>',
  search: '<svg viewBox="0 0 24 24"><path d="M15.5 14h-.8l-.3-.3A6.5 6.5 0 1 0 14 15.5l.3.3v.8l5 5 1.5-1.5zm-6 0a4.5 4.5 0 1 1 0-9 4.5 4.5 0 0 1 0 9z"/></svg>'
};

// ------------------------------------------------------------------ helpers
async function api(path, opts) {
  const res = await fetch(path, opts);
  if (!res.ok) throw new Error((await res.json().catch(() => ({}))).error || res.statusText);
  return res.json();
}
function post(path, body) { return api(path, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body) }).catch(() => null); }
function esc(s) { return String(s ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c])); }
function clock(sec) {
  sec = Math.max(0, Math.round(sec || 0));
  const h = Math.floor(sec / 3600), m = Math.floor(sec / 60) % 60, s = sec % 60;
  return (h ? h + ':' + String(m).padStart(2, '0') : m) + ':' + String(s).padStart(2, '0');
}
function niceDuration(sec) {
  if (!sec) return '';
  const h = Math.floor(sec / 3600), m = Math.round((sec % 3600) / 60);
  return h ? `${h} h ${m} min` : `${Math.max(1, m)} min`;
}
function dateLabel(ms) { return new Date(ms).toLocaleDateString(undefined, { day: 'numeric', month: 'short', year: 'numeric' }); }
let toastTimer;
function toast(msg) { const t = $('#toast'); t.textContent = msg; t.classList.add('show'); clearTimeout(toastTimer); toastTimer = setTimeout(() => t.classList.remove('show'), 2800); }
function thumbUrl(item, size) { return item.thumb ? `${item.thumb}?s=${size || 480}` : ''; }
function setBackdrop(url) { $('#backdrop').style.backgroundImage = url ? `url("${url}")` : ''; }

// ------------------------------------------------------------------ focus engine (D-pad)
const Focus = {
  el: null,
  set(el, scroll = true) {
    if (!el) return;
    if (this.el) this.el.classList.remove('focused');
    this.el = el; el.classList.add('focused');
    // Text fields only take keyboard focus on OK, so the TV keyboard doesn't pop up while passing by.
    if (document.activeElement && document.activeElement.tagName === 'INPUT' && !el.contains(document.activeElement)) document.activeElement.blur();
    if (scroll) reveal(el);
    if (el.dataset.backdrop) setBackdrop(el.dataset.backdrop);
    const tab = el.closest('.tabs'); if (!tab && screenStack.length) current().focusKey = el.dataset.key;
  },
  candidates() { return $$('[data-focus]').filter((e) => e.offsetParent !== null && !e.closest('[hidden]')); },
  move(dir) {
    const cur = this.el && document.contains(this.el) ? this.el : null;
    const list = this.candidates();
    if (!cur) return this.set(list.find((e) => !e.classList.contains('tab')) || list[0]);
    const a = cur.getBoundingClientRect();
    const ax = a.left + a.width / 2, ay = a.top + a.height / 2;
    let best = null, bestScore = Infinity;
    for (const e of list) {
      if (e === cur) continue;
      const b = e.getBoundingClientRect(), bx = b.left + b.width / 2, by = b.top + b.height / 2;
      let primary, secondary, overlap;
      if (dir === 'left' || dir === 'right') {
        primary = dir === 'right' ? b.left - a.right : a.left - b.right;
        if ((dir === 'right' ? bx - ax : ax - bx) <= 1) continue;
        overlap = Math.min(a.bottom, b.bottom) - Math.max(a.top, b.top) > 0;
        secondary = Math.abs(by - ay);
      } else {
        primary = dir === 'down' ? b.top - a.bottom : a.top - b.bottom;
        if ((dir === 'down' ? by - ay : ay - by) <= 1) continue;
        overlap = Math.min(a.right, b.right) - Math.max(a.left, b.left) > 0;
        secondary = Math.abs(bx - ax);
      }
      const score = Math.max(0, primary) + secondary * (overlap ? 0.5 : 3);
      if (score < bestScore) { bestScore = score; best = e; }
    }
    if (best) this.set(best);
    return !!best;
  }
};

// Keeps the focused element on screen: horizontal rows slide, pages scroll vertically.
function reveal(el) {
  const track = el.closest('.track');
  if (track) {
    const viewW = track.parentElement.clientWidth, pad = viewW * 0.042;
    let shift = Number(track.dataset.shift || 0);
    const left = el.offsetLeft - shift, right = left + el.offsetWidth;
    if (right > viewW - pad) shift += right - (viewW - pad);
    if (left < pad) shift -= pad - left;
    shift = Math.max(0, Math.min(shift, track.scrollWidth - viewW));
    track.dataset.shift = shift; track.style.transform = `translateX(${-shift}px)`;
  }
  const inner = el.closest('.scroller-inner');
  if (inner) {
    const viewH = inner.parentElement.clientHeight;
    let y = Number(inner.dataset.y || 0);
    const block = el.closest('.row') || el.closest('.hero') || el;
    const blockTop = offsetIn(block, inner) - y, blockBottom = blockTop + block.offsetHeight;
    if (blockBottom > viewH - viewH * 0.06) y += blockBottom - viewH + viewH * 0.06;
    if (blockTop < viewH * 0.02) y -= viewH * 0.02 - blockTop;
    y = Math.max(0, Math.min(y, Math.max(0, inner.scrollHeight - viewH)));
    inner.dataset.y = y; inner.style.transform = `translateY(${-y}px)`;
    if (current() && current().name !== 'tab') current().scrollY = y;
  }
  lazyLoad();
}
function offsetIn(el, ancestor) { let y = 0; while (el && el !== ancestor) { y += el.offsetTop; el = el.offsetParent; } return y; }

function lazyLoad() {
  const h = window.innerHeight, w = window.innerWidth;
  for (const img of $$('img[data-src]')) {
    const r = img.getBoundingClientRect();
    if (r.bottom > -h * 0.5 && r.top < h * 1.6 && r.right > -w * 0.2 && r.left < w * 1.6) {
      img.src = img.dataset.src; img.removeAttribute('data-src');
      img.onload = () => img.classList.add('loaded');
      img.onerror = () => img.remove();
    }
  }
}

// ------------------------------------------------------------------ cards
function itemCard(item, ctx) {
  const pct = item.progress && item.progress.dur ? Math.min(100, item.progress.pos / item.progress.dur * 100) : 0;
  const isVideo = item.type === 'video';
  const meta = isVideo ? [item.duration ? niceDuration(item.duration) : '', item.libName && ctx !== 'browse' ? item.libName : ''].filter(Boolean).join(' · ')
    : dateLabel(item.taken ? Date.parse(item.taken) : item.mtime);
  return `<button class="card ${isVideo ? '' : 'photo'}" data-focus data-key="${esc(item.id)}" data-act="item" data-id="${esc(item.id)}" data-backdrop="${esc(thumbUrl(item, 480))}">
    <div class="art"><div class="glyph">${isVideo ? ICON.video : ICON.photo}</div>${item.thumb ? `<img data-src="${esc(thumbUrl(item, isVideo ? 480 : 360))}" alt="">` : ''}
      ${isVideo ? cardChips(item.q) : ''}
      ${isVideo && item.duration ? `<span class="badge">${clock(item.duration)}</span>` : ''}
      ${item.progress && item.progress.watched ? '<span class="watched">&#10003;</span>' : ''}
      ${pct && !(item.progress && item.progress.watched) ? `<span class="bar"><i style="width:${pct}%"></i></span>` : ''}</div>
    <div class="title">${esc(item.name)}</div><div class="meta">${esc(meta)}</div></button>`;
}
// Picture & sound quality read from the file on the PC: 4K, Dolby Vision / HDR10 / HDR10+ / HLG, Atmos.
function hdrChip(hdr, long) {
  if (!hdr) return '';
  return hdr === 'Dolby Vision' ? `<span class="chip dv">${long ? 'Dolby Vision' : 'DV'}</span>` : `<span class="chip hdr">${esc(hdr)}</span>`;
}
function cardChips(q) {
  if (!q) return '';
  const c = (q.res === '4K' ? '<span class="chip k4">4K</span>' : '') + hdrChip(q.hdr) + (q.atmos ? '<span class="chip atmos">ATMOS</span>' : '');
  return c ? `<span class="chips">${c}</span>` : '';
}
function heroChips(q) {
  if (!q) return '';
  const parts = [];
  if (q.res) parts.push(`<span class="chip k4">${q.res === '4K' ? '4K Ultra HD' : esc(q.res)}</span>`);
  if (q.hdr) parts.push(hdrChip(q.hdr, true));
  if (q.atmos) parts.push('<span class="chip atmos">Dolby Atmos</span>');
  else if (q.audio) parts.push(`<span class="chip">${esc(q.audio)}${q.ch ? ' ' + esc(q.ch) : ''}</span>`);
  if (q.atmos && q.ch) parts.push(`<span class="chip">${esc(q.audio || '')} ${esc(q.ch)}</span>`);
  if (q.langs && q.langs.length > 1) parts.push(`<span class="chip">${q.langs.length} audio languages</span>`);
  if (q.subs) parts.push(`<span class="chip">${q.subs} subtitle language${q.subs === 1 ? '' : 's'}</span>`);
  return (parts.length ? `<div class="chips-row">${parts.join('')}</div>` : '') + (q.warn ? `<div class="warn">${esc(q.warn)}</div>` : '');
}
function folderCard(f) {
  return `<button class="card folder" data-focus data-key="${esc(f.id)}" data-act="folder" data-lib="${esc(f.lib)}" data-path="${esc(f.path)}" data-backdrop="${esc(f.thumb ? f.thumb + '?s=480' : '')}">
    <div class="art">${f.thumb ? `<img data-src="${esc(f.thumb)}?s=480" alt="">` : ''}<span class="folder-tag">${ICON.folder}${f.count ?? ''}</span></div>
    <div class="title">${esc(f.name)}</div><div class="meta">${f.count === 1 ? '1 item' : (f.count || 0) + ' items'}</div></button>`;
}
function libCard(l) {
  const parts = [l.videos ? `${l.videos} video${l.videos === 1 ? '' : 's'}` : '', l.photos ? `${l.photos} photo${l.photos === 1 ? '' : 's'}` : ''].filter(Boolean).join(' · ') || 'Empty';
  return `<button class="card lib" data-focus data-key="lib:${esc(l.id)}" data-act="folder" data-lib="${esc(l.id)}" data-path="">
    <div class="art ${l.type}">${ICON[l.type === 'videos' ? 'video' : l.type === 'photos' ? 'photo' : 'mixed']}</div>
    <div class="title">${esc(l.name)}</div><div class="meta">${parts}</div></button>`;
}
function row(title, cardsHtml, extra = '') {
  return cardsHtml ? `<section class="row"><h2>${esc(title)}${extra ? `<small>${esc(extra)}</small>` : ''}</h2><div class="track">${cardsHtml}</div></section>` : '';
}

// ------------------------------------------------------------------ screens
const screenStack = [];
let currentBrowse = null;      // lib/path of the folder on screen
const items = new Map();       // id -> item, for the cards on screen
let context = [];              // items of the current screen, in order (photo viewer / playlists)
function current() { return screenStack[screenStack.length - 1]; }
function remember(list) { for (const i of list) items.set(i.id, i); }

async function show(name, params = {}, push = true) {
  if (push) screenStack.push({ name, params, focusKey: null, scrollY: 0 });
  $$('.tab').forEach((t) => t.classList.toggle('active', t.dataset.tab === (screenStack[0] || {}).params.tab));
  view.innerHTML = '<div class="loading"><div class="spinner"></div></div>';
  try { await SCREENS[name](params); }
  catch (e) { view.innerHTML = `<div class="empty"><h2>Can't reach ${esc(state.serverName)}</h2>Make sure the PC is on and VladStream Deck is running.<br><br><button class="btn primary" data-focus data-act="retry">Try again</button></div>`; }
  restoreFocus();
}
function restoreFocus() {
  const s = current();
  const inner = $('.scroller-inner');
  if (inner && s && s.scrollY) { inner.dataset.y = s.scrollY; inner.style.transform = `translateY(${-s.scrollY}px)`; }
  const target = s && s.focusKey && $$('[data-focus]', view).find((e) => e.dataset.key === s.focusKey);
  Focus.set(target || $('[data-focus]', view) || $('.tab.active'));
  lazyLoad();
}
function wrap(html) { view.innerHTML = `<div class="scroller"><div class="scroller-inner">${html}</div></div>`; }

const SCREENS = {
  async tab({ tab }) { return SCREENS[tab](); },

  async home() {
    const h = await api('/api/home');
    state.serverName = h.name; $('#serverName').textContent = h.name;
    remember([...h.continue, ...h.recentVideos, ...h.recentPhotos]);
    if (!h.libraries.length) { setBackdrop(''); return wrap(`<div class="empty"><h2>Nothing shared yet</h2>On your PC, open <b>VladStream Deck</b> and add a folder of videos or photos.<br>It will appear here straight away.</div>`); }
    const hero = h.continue[0] || h.recentVideos[0];
    let heroHtml = '';
    if (hero) {
      const resume = hero.progress && !hero.progress.watched && hero.progress.pos > 15;
      heroHtml = `<section class="hero">
        <div class="hero-art" style="background-image:url('${esc(thumbUrl(hero, 960))}')"></div>
        <div class="hero-text"><div class="eyebrow">${resume ? 'Continue watching' : 'Recently added'}</div><h1>${esc(hero.name)}</h1>
          <div class="sub">${[hero.libName, hero.duration ? niceDuration(hero.duration) : '', resume ? `${clock(hero.progress.pos)} watched` : ''].filter(Boolean).map(esc).join(' &middot; ')}</div>
          ${heroChips(hero.q)}
          <button class="btn primary" data-focus data-key="hero-play" data-act="play" data-id="${esc(hero.id)}" data-backdrop="${esc(thumbUrl(hero, 480))}">${ICON.play}${resume ? 'Resume' : 'Play'}</button>
          ${resume ? `<button class="btn" data-focus data-key="hero-restart" data-act="restart" data-id="${esc(hero.id)}">${ICON.restart}Start over</button>` : ''}
        </div></section>`;
      setBackdrop(thumbUrl(hero, 480));
    }
    wrap(heroHtml +
      row('Continue watching', h.continue.map((i) => itemCard(i)).join('')) +
      row('Recently added', h.recentVideos.map((i) => itemCard(i)).join(''), 'Videos') +
      row('Recent photos', h.recentPhotos.map((i) => itemCard(i)).join('')) +
      row('Your libraries', h.libraries.map(libCard).join('')));
  },

  async videos() { return SCREENS.kind('video'); },
  async photos() { return SCREENS.kind('photo'); },
  async kind(kind) {
    const h = await api('/api/home');
    const libs = h.libraries.filter((l) => (kind === 'video' ? l.videos : l.photos) > 0 || l.type === (kind === 'video' ? 'videos' : 'photos'));
    const recent = kind === 'video' ? h.recentVideos : h.recentPhotos;
    remember(recent);
    if (!libs.length) return wrap(`<div class="empty"><h2>No ${kind}s shared yet</h2>Add a folder in VladStream Deck on your PC.</div>`);
    if (libs.length === 1 && !recent.length) return SCREENS.browse({ lib: libs[0].id, path: '' });
    wrap(row(kind === 'video' ? 'Video libraries' : 'Photo libraries', libs.map(libCard).join('')) +
      row(kind === 'video' ? 'Recently added' : 'Latest photos', recent.map((i) => itemCard(i)).join('')));
  },

  async browse({ lib, path, sort }) {
    currentBrowse = { lib, path: path || '' };
    const d = await api(`/api/browse?lib=${encodeURIComponent(lib)}&path=${encodeURIComponent(path || '')}`);
    remember(d.items);
    sort = sort || (d.lib.type === 'photos' ? 'newest' : 'name');
    const list = [...d.items].sort(sort === 'newest' ? (a, b) => (b.taken ? Date.parse(b.taken) : b.mtime) - (a.taken ? Date.parse(a.taken) : a.mtime) : () => 0);
    context = list;
    const photosOnly = list.length && list.every((i) => i.type === 'photo') && !d.folders.length;
    const crumbs = [d.lib.name, ...(d.path ? d.path.split('/').slice(0, -1) : [])].join('  /  ');
    const title = d.path ? d.path.split('/').pop() : d.lib.name;
    const count = [d.folders.length ? `${d.folders.length} folder${d.folders.length === 1 ? '' : 's'}` : '', list.length ? `${list.length} item${list.length === 1 ? '' : 's'}` : ''].filter(Boolean).join(' · ');
    const firstThumb = (list.find((i) => i.thumb) || d.folders.find((f) => f.thumb) || {}).thumb;
    setBackdrop(firstThumb ? firstThumb + '?s=480' : '');
    const playAll = list.some((i) => i.type === 'photo') ? `<button class="btn" data-focus data-key="slideshow" data-act="slideshow">${ICON.play}Slideshow</button>` : '';
    wrap(`<div class="page-head"><div><div class="crumbs">${esc(d.path ? crumbs : 'Library')}</div><h1>${esc(title)}</h1><div class="count">${esc(count || 'Empty folder')}</div></div>
        <div>${playAll}<button class="chip ${sort === 'name' ? 'on' : ''}" data-focus data-key="sort-name" data-act="sort" data-sort="name">A-Z</button><button class="chip ${sort === 'newest' ? 'on' : ''}" data-focus data-key="sort-new" data-act="sort" data-sort="newest">Newest</button></div></div>
      ${!d.folders.length && !list.length ? '<div class="empty">Nothing to show in this folder.</div>' : ''}
      <div class="grid ${photosOnly ? 'photos' : ''}">${d.folders.map(folderCard).join('')}${list.map((i) => itemCard(i, 'browse')).join('')}</div>`);
  },

  async search({ q }) {
    wrap(`<div class="search-box" data-focus data-key="search-box" data-input>${ICON.search}<input id="q" placeholder="Search videos and photos" value="${esc(q || '')}" autocomplete="off"></div><div id="results"></div>`);
    const input = $('#q');
    let timer;
    input.addEventListener('input', () => { clearTimeout(timer); timer = setTimeout(() => runSearch(input.value), 350); });
    if (q) runSearch(q);
  },

  async settings() {
    const g = state.global;
    const opt = (key, label, hint, value) => `<button class="setting" data-focus data-key="set-${key}" data-act="setting" data-setting="${key}"><div><div class="label">${label}</div>${hint ? `<div class="hint">${hint}</div>` : ''}</div><div class="value">${esc(value)}</div></button>`;
    wrap(`<div class="settings">
      ${opt('audioLang', 'Preferred audio', 'Chosen automatically when a video has several audio tracks', langName(g.audioLang, 'File default'))}
      ${opt('subLang', 'Subtitles', 'Shown automatically when available in this language', g.subsOn === false || !g.subLang ? 'Off' : langName(g.subLang))}
      ${opt('subSize', 'Subtitle size', '', ({ s: 'Small', m: 'Medium', l: 'Large', xl: 'Extra large' })[g.subSize || 'm'])}
      ${opt('subBg', 'Subtitle background', '', g.subBg === false ? 'Outline only' : 'Shaded box')}
      ${opt('autoNext', 'Play next video automatically', 'Counts down at the end of a video', g.autoNext === false ? 'Off' : 'On')}
      ${opt('resumeMode', 'When you reopen a video', '', g.resumeMode === 'auto' ? 'Resume automatically' : 'Ask: resume or start over')}
      ${opt('slideSec', 'Slideshow speed', '', `${g.slideSec || 6} seconds per photo`)}
      ${opt('server', 'PC', native ? 'Press OK to search for another PC' : 'Server address', `${state.serverName} (${location.host})`)}
      ${opt('about', 'About', 'VladStream Deck for TV', `App ${native && native.version ? native.version() : 'web'} · Server ${state.version || ''}`)}
    </div>`);
  }
};

const LANG_LIST = [null, 'en', 'fr', 'es', 'pt', 'sw', 'ar', 'de', 'it', 'zh', 'hi', 'ru', 'ja', 'ko', 'nl', 'tr'];
const LANG_NAMES = { en: 'English', fr: 'French', es: 'Spanish', pt: 'Portuguese', sw: 'Swahili', ar: 'Arabic', de: 'German', it: 'Italian', zh: 'Chinese', hi: 'Hindi', ru: 'Russian', ja: 'Japanese', ko: 'Korean', nl: 'Dutch', tr: 'Turkish' };
function langName(code, none = 'Off') { return code ? (LANG_NAMES[code] || code) : none; }

async function changeSetting(key, dir = 1) {
  const g = state.global, cycle = (arr, cur) => arr[(arr.indexOf(cur) + dir + arr.length) % arr.length];
  const patch = {};
  if (key === 'audioLang') patch.audioLang = cycle(LANG_LIST, g.audioLang || null);
  else if (key === 'subLang') { const next = cycle(LANG_LIST, g.subsOn === false ? null : (g.subLang || null)); patch.subLang = next; patch.subsOn = !!next; }
  else if (key === 'subSize') patch.subSize = cycle(['s', 'm', 'l', 'xl'], g.subSize || 'm');
  else if (key === 'subBg') patch.subBg = g.subBg === false;
  else if (key === 'autoNext') patch.autoNext = g.autoNext === false;
  else if (key === 'resumeMode') patch.resumeMode = g.resumeMode === 'auto' ? 'ask' : 'auto';
  else if (key === 'slideSec') patch.slideSec = cycle([4, 6, 8, 12, 20], g.slideSec || 6);
  else if (key === 'server') { if (native && native.chooseServer) native.chooseServer(); return; }
  else return;
  Object.assign(g, patch);
  await post('/api/prefs', { global: patch });
  const keep = Focus.el && Focus.el.dataset.key;
  await SCREENS.settings(); Focus.set($$('[data-focus]', view).find((e) => e.dataset.key === keep));
}

async function runSearch(q) {
  const box = $('#results'); if (!box) return;
  if (!q.trim()) { box.innerHTML = ''; return; }
  const d = await api('/api/search?q=' + encodeURIComponent(q)).catch(() => ({ items: [] }));
  remember(d.items); context = d.items;
  if (!$('#results')) return;
  box.innerHTML = d.items.length ? `<div class="grid">${d.items.map((i) => itemCard(i)).join('')}</div>` : `<div class="empty">No matches for "${esc(q)}".</div>`;
  lazyLoad();
}

// ------------------------------------------------------------------ actions
function activate(el) {
  const act = el.dataset.act;
  if (el.classList.contains('tab')) return openTab(el.dataset.tab);
  if (act === 'retry') return show(current().name, current().params, false);
  if (act === 'folder') return show('browse', { lib: el.dataset.lib, path: el.dataset.path });
  if (act === 'sort') {
    const s = current();   // a tab that opened its only library directly becomes a normal folder screen
    s.params = Object.assign({ tab: s.params.tab }, currentBrowse, { sort: el.dataset.sort }); s.name = 'browse'; s.focusKey = el.dataset.key;
    return show('browse', s.params, false);
  }
  if (el.dataset.input !== undefined) { const i = $('input', el); if (i) i.focus(); return; }
  if (act === 'setting') return changeSetting(el.dataset.setting);
  if (act === 'slideshow') { const photos = context.filter((i) => i.type === 'photo'); if (photos.length) Photos.open(photos, 0, true); return; }
  const item = items.get(el.dataset.id);
  if (!item) return;
  if (act === 'play' || act === 'restart' || item.type === 'video') return play(item, act === 'restart');
  const photos = (context.length && context.includes(item) ? context : $$('[data-act=item]', el.closest('.track, .grid') || view).map((c) => items.get(c.dataset.id))).filter((i) => i && i.type === 'photo');
  Photos.open(photos, Math.max(0, photos.indexOf(item)));
}

function play(item, fromStart) {
  if (native) { native.play(JSON.stringify({ server: location.origin, lib: item.lib, path: item.path, fromStart: !!fromStart })); return; }
  const p = $('#html5Player'), v = $('video', p);   // browser testing fallback
  v.src = item.url; p.hidden = false;
  if (!fromStart && item.progress && item.progress.pos) v.currentTime = item.progress.pos;
  v.play().catch(() => { });
}

function openTab(tab) {
  screenStack.length = 0;
  show('tab', { tab });
}

function back() {
  if (!$('#photoViewer').hidden) { Photos.close(); return true; }
  if (!$('#html5Player').hidden) { const v = $('#html5Player video'); v.pause(); v.removeAttribute('src'); $('#html5Player').hidden = true; return true; }
  if (Focus.el && Focus.el.classList.contains('tab')) {
    if (screenStack.length <= 1 && screenStack[0] && screenStack[0].params.tab === 'home') return false;   // exit app
  }
  if (screenStack.length > 1) { screenStack.pop(); show(current().name, current().params, false); return true; }
  if (screenStack[0] && screenStack[0].params.tab !== 'home') { openTab('home'); return true; }
  Focus.set($('.tab.active')); return true;
}

// ------------------------------------------------------------------ photo viewer
const Photos = {
  list: [], i: 0, timer: null, front: 0, infoTimer: null,
  open(list, i, slideshow) {
    if (!list.length) return;
    this.list = list; this.i = i; $('#photoViewer').hidden = false;
    $$('.pv-img').forEach((img) => { img.classList.remove('show', 'kenburns'); img.removeAttribute('src'); });
    this.showAt(i); if (slideshow) this.toggleSlideshow(true);
    const hint = $('#pvHint'); hint.style.opacity = 1; setTimeout(() => { hint.style.opacity = 0; }, 4000);
    post('/api/viewed', { lib: list[i].lib, name: list[i].name, type: 'photo' });
  },
  url(item) { const w = Math.min(3840, Math.round(screen.width * (window.devicePixelRatio || 1)) || 1920); return `${item.photo || item.url}?s=${w}`; },
  showAt(i) {
    if (!this.list.length) return;
    this.i = (i + this.list.length) % this.list.length;
    const item = this.list[this.i];
    const imgs = $$('.pv-img'); const next = imgs[1 - this.front], cur = imgs[this.front];
    next.onload = () => { next.classList.add('show'); if (this.timer) { next.classList.remove('kenburns'); void next.offsetWidth; next.classList.add('kenburns'); } cur.classList.remove('show'); this.front = 1 - this.front; };
    next.src = this.url(item);
    new Image().src = this.url(this.list[(this.i + 1) % this.list.length]);   // preload the next one
    const when = item.taken ? Date.parse(item.taken) : item.mtime;
    $('#pvInfo').innerHTML = `<b>${esc(item.name)}</b>${dateLabel(when)} &middot; ${this.i + 1} of ${this.list.length}${item.width ? ` &middot; ${item.width}&times;${item.height}` : ''}${this.timer ? ' &middot; Slideshow' : ''}`;
    this.flashInfo();
  },
  flashInfo() { const info = $('#pvInfo'); info.classList.remove('hidden'); clearTimeout(this.infoTimer); this.infoTimer = setTimeout(() => info.classList.add('hidden'), 3500); },
  toggleSlideshow(on) {
    on = on === undefined ? !this.timer : on;
    clearInterval(this.timer); this.timer = null;
    if (on) { this.timer = setInterval(() => this.showAt(this.i + 1), (state.global.slideSec || 6) * 1000); toast('Slideshow started'); }
    else toast('Slideshow paused');
    this.showAt(this.i);
  },
  close() { clearInterval(this.timer); this.timer = null; $('#photoViewer').hidden = true; },
  key(k) {
    if (k === 'left') this.showAt(this.i - 1);
    else if (k === 'right') this.showAt(this.i + 1);
    else if (k === 'ok' || k === 'up') { const info = $('#pvInfo'); info.classList.contains('hidden') ? this.flashInfo() : info.classList.add('hidden'); }
    else if (k === 'play' || k === 'down') this.toggleSlideshow();
  }
};

// ------------------------------------------------------------------ input
const KEYMAP = { ArrowUp: 'up', ArrowDown: 'down', ArrowLeft: 'left', ArrowRight: 'right', Enter: 'ok', NumpadEnter: 'ok', ' ': 'ok',
  Escape: 'back', BrowserBack: 'back', GoBack: 'back', Backspace: 'back', MediaPlayPause: 'play', MediaPlay: 'play', MediaPause: 'play' };
document.addEventListener('keydown', (e) => {
  let k = KEYMAP[e.key] || ({ 4: 'back', 23: 'ok', 66: 'ok', 85: 'play', 179: 'play' })[e.keyCode];
  if (!k) return;
  const inInput = document.activeElement && document.activeElement.tagName === 'INPUT';
  if (inInput && (k === 'left' || k === 'right' || (k === 'ok' && e.key !== 'Enter') || (k === 'back' && e.key === 'Backspace'))) return;   // typing
  e.preventDefault();
  if (!$('#photoViewer').hidden) { if (k === 'back') back(); else Photos.key(k); return; }
  if (!$('#html5Player').hidden) { if (k === 'back') back(); return; }
  if (k === 'back') { if (!back() && native) native.exit(); return; }
  if (k === 'ok') { if (inInput) { document.activeElement.blur(); Focus.move('down'); return; } if (Focus.el) activate(Focus.el); return; }
  if (k === 'play') return;
  if (Focus.el && Focus.el.closest('.tabs') && k === 'down') { const first = $('[data-focus]', view); if (first) return Focus.set(screenStack.length && current().focusKey ? ($$('[data-focus]', view).find((x) => x.dataset.key === current().focusKey) || first) : first); }
  if (!Focus.move(k) && k === 'up') Focus.set($('.tab.active') || $('.tab'));
});
document.addEventListener('click', (e) => { const el = e.target.closest('[data-focus]'); if (el) { Focus.set(el, false); activate(el); } });

// Called by the TV app (Back key; returning from the video player).
window.hsBack = () => back();
window.hsOnResume = () => { if (current() && $('#photoViewer').hidden) { const s = current(); show(s.name, s.params, false); } };

// ------------------------------------------------------------------ start
const state = { serverName: 'PC', version: '', global: {} };
function tick() { $('#clock').textContent = new Date().toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' }); }
async function heartbeat() {
  try { const i = await api('/api/info'); state.serverName = i.name; state.version = i.version; $('#serverName').textContent = i.name; $('.server').classList.remove('offline'); }
  catch { $('.server').classList.add('offline'); }
}
(async function start() {
  tick(); setInterval(tick, 20000);
  await heartbeat(); setInterval(heartbeat, 30000);
  try { state.global = (await post('/api/prefs', {}))?.global || {}; } catch { }
  openTab('home');
})();
