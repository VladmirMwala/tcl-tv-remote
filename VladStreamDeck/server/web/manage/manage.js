'use strict';
// VladStream Deck manager (runs only on this PC). Talks to the local server's /api/admin endpoints.

const $ = (s) => document.querySelector(s);
const icons = {
  videos: '<svg viewBox="0 0 24 24"><rect x="3" y="5" width="18" height="14" rx="2"/><path d="M10 9.5v5l4.5-2.5z"/></svg>',
  photos: '<svg viewBox="0 0 24 24"><rect x="3" y="5" width="18" height="14" rx="2"/><circle cx="9" cy="10" r="1.6"/><path d="m21 16-5-5-8 8"/></svg>',
  mixed: '<svg viewBox="0 0 24 24"><path d="M3 7a2 2 0 0 1 2-2h4l2 2h8a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2Z"/></svg>',
  play: '<svg viewBox="0 0 24 24"><path d="M8 5v14l11-7z"/></svg>',
  view: '<svg viewBox="0 0 24 24"><circle cx="12" cy="12" r="3"/><path d="M2 12s3.5-7 10-7 10 7 10 7-3.5 7-10 7S2 12 2 12Z"/></svg>',
  tv: '<svg viewBox="0 0 24 24"><rect x="3" y="5" width="18" height="12" rx="2"/><path d="M8 21h8"/></svg>'
};

async function api(method, url, body) {
  const res = await fetch(url, { method, headers: { 'X-VladStream': '1', 'Content-Type': 'application/json' }, body: body ? JSON.stringify(body) : undefined });
  const data = await res.json().catch(() => ({}));
  if (!res.ok) throw new Error(data.error || res.statusText);
  return data;
}

let toastTimer;
function toast(msg, error) {
  const t = $('#toast');
  t.textContent = msg; t.className = 'toast show' + (error ? ' error' : '');
  clearTimeout(toastTimer); toastTimer = setTimeout(() => { t.className = 'toast'; }, error ? 6000 : 3000);
}

function size(bytes) {
  if (!bytes) return '0 GB';
  const u = ['B', 'KB', 'MB', 'GB', 'TB']; let i = 0;
  while (bytes >= 1024 && i < u.length - 1) { bytes /= 1024; i++; }
  return `${bytes.toFixed(bytes >= 100 || i < 2 ? 0 : 1)} ${u[i]}`;
}
function ago(t) {
  const s = (Date.now() - t) / 1000;
  if (s < 60) return 'just now';
  if (s < 3600) return `${Math.floor(s / 60)} min ago`;
  if (s < 86400) return `${Math.floor(s / 3600)} h ago`;
  return new Date(t).toLocaleDateString();
}
function clock(sec) {
  sec = Math.max(0, Math.round(sec || 0));
  const h = Math.floor(sec / 3600), m = Math.floor(sec / 60) % 60, s = sec % 60;
  return (h ? h + ':' + String(m).padStart(2, '0') : m) + ':' + String(s).padStart(2, '0');
}
function esc(s) { return String(s ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c])); }

let status = null;
let editing = false;   // don't re-render the library list while a name is being edited

async function refresh(force) {
  try {
    status = await api('GET', '/api/admin/status' + (force ? '?refresh=1' : ''));
    render();
  } catch (e) {
    $('#statusPill').className = 'pill bad'; $('#statusText').textContent = 'Server not responding';
  }
}

function render() {
  const s = status;
  document.title = `VladStream Deck - ${s.name}`;
  $('#serverName').textContent = s.name;
  $('#statusPill').className = 'pill ok';
  $('#statusText').textContent = s.indexing ? 'Scanning libraries...' : `Sharing on ${s.addresses[0] ? s.addresses[0].replace('http://', '') : 'this PC'}`;
  const totals = s.libraries.filter((l) => l.enabled).reduce((a, l) => ({ v: a.v + l.videos, p: a.p + l.photos, b: a.b + l.bytes }), { v: 0, p: 0, b: 0 });
  $('#statVideos').textContent = totals.v.toLocaleString();
  $('#statPhotos').textContent = totals.p.toLocaleString();
  $('#statSize').textContent = size(totals.b);
  $('#addresses').textContent = s.addresses.join('   ') || 'No network connection';

  // TV app card
  const tv = s.tv, btn = $('#installTv');
  btn.hidden = true;
  if (!tv.device) $('#tvState').textContent = 'No TV set up';
  else if (!tv.reachable) $('#tvState').textContent = 'TV is off or not reachable';
  else if (!tv.installed) { $('#tvState').textContent = 'Not installed yet'; btn.hidden = !tv.apkVersion; btn.textContent = 'Install on TV'; }
  else if (tv.apkVersion && tv.apkVersion !== tv.version) { $('#tvState').textContent = `v${tv.version} (update ready: v${tv.apkVersion})`; btn.hidden = false; btn.textContent = 'Update TV app'; }
  else $('#tvState').innerHTML = `Installed &middot; v${esc(tv.version)}`;

  if (!editing) renderLibraries();
  renderDevices();
  renderActivity();
}

function renderLibraries() {
  const box = $('#libraries');
  $('#empty').hidden = status.libraries.length > 0;
  box.innerHTML = status.libraries.map((l) => `
    <article class="lib ${l.enabled ? '' : 'disabled'}" data-id="${l.id}">
      <div class="lib-icon ${l.type}">${icons[l.type]}</div>
      <div>
        <input class="lib-name" value="${esc(l.name)}" aria-label="Library name" spellcheck="false">
        <div class="lib-meta">
          ${l.kind === 'folder' ? `<span class="path" title="${esc(l.path)}">${esc(l.path)}</span>` : `<span>${l.files} picked file${l.files === 1 ? '' : 's'}</span>`}
          <span>${l.videos ? `${l.videos.toLocaleString()} video${l.videos === 1 ? '' : 's'}` : ''}${l.videos && l.photos ? ' &middot; ' : ''}${l.photos ? `${l.photos.toLocaleString()} photo${l.photos === 1 ? '' : 's'}` : ''}${!l.videos && !l.photos ? 'Nothing to show yet' : ''}</span>
          <span>${size(l.bytes)}</span>
        </div>
      </div>
      <div class="lib-side">
        <fieldset class="segmented" aria-label="What to show">
          ${['videos', 'photos', 'mixed'].map((t) => `<label><input type="radio" name="t-${l.id}" value="${t}" ${l.type === t ? 'checked' : ''}><span>${{ videos: 'Videos', photos: 'Photos', mixed: 'Both' }[t]}</span></label>`).join('')}
        </fieldset>
        ${l.kind === 'files' ? '<button class="btn ghost" data-act="files" title="Manage files">Files</button>' : ''}
        <button class="btn ghost" data-act="reveal" title="Show in File Explorer">Open</button>
        <button class="btn ghost" data-act="toggle" title="${l.enabled ? 'Hide from the TV' : 'Show on the TV'}">${l.enabled ? 'Hide' : 'Show'}</button>
        <button class="btn ghost danger" data-act="remove" title="Stop sharing (your files are not touched)">Remove</button>
      </div>
    </article>`).join('');
}

function renderDevices() {
  const list = status.devices;
  if (!list.length) { $('#devices').innerHTML = '<p class="muted">No TV has connected yet. Open VladStream Deck on the TV.</p>'; return; }
  $('#devices').innerHTML = list.map((d) => `
    <div class="device">
      <div class="avatar">${icons.tv}</div>
      <div>
        <div class="name"><span class="online ${d.online ? 'on' : ''}"></span>${esc(d.name || d.ip)} <span class="muted mono">${esc(d.ip)}</span></div>
        ${d.nowPlaying ? `<div class="playing">Playing <b>${esc(d.nowPlaying.name)}</b> &middot; ${clock(d.nowPlaying.pos)} / ${clock(d.nowPlaying.dur)}</div>
          <div class="bar"><i style="width:${d.nowPlaying.dur ? Math.min(100, d.nowPlaying.pos / d.nowPlaying.dur * 100) : 0}%"></i></div>`
          : `<div class="playing">${d.online ? 'Browsing' : 'Last seen ' + ago(d.lastSeen)}</div>`}
      </div>
    </div>`).join('');
}

function renderActivity() {
  const a = status.activity;
  $('#activity').innerHTML = a.length ? a.map((x) => `
    <li>${x.type === 'video' ? icons.play : icons.view}<span class="what"><b>${esc(x.name)}</b> <span class="muted">${esc(x.lib || '')}</span></span><span class="when">${ago(x.time)}</span></li>`).join('')
    : '<li class="muted">Nothing played yet.</li>';
}

// ---- adding libraries
function guessType(paths) {
  const v = /\.(mp4|mkv|avi|mov|m4v|webm|ts|wmv|flv|mpg|mpeg|3gp)$/i, p = /\.(jpe?g|png|gif|bmp|webp|heic)$/i;
  const nv = paths.filter((x) => v.test(x)).length, np = paths.filter((x) => p.test(x)).length;
  if (paths.length === 1 && !nv && !np) return /photo|picture|camera|dcim|image/i.test(paths[0]) ? 'photos' : /movie|film|video|series|show/i.test(paths[0]) ? 'videos' : 'mixed';
  return nv && !np ? 'videos' : np && !nv ? 'photos' : 'mixed';
}

function askLibrary({ title, path, name, type, ok }) {
  return new Promise((resolve) => {
    const d = $('#libDialog');
    $('#libDialogTitle').textContent = title; $('#libDialogPath').textContent = path;
    $('#libName').value = name; $('#libOk').textContent = ok;
    d.querySelector(`input[value="${type}"]`).checked = true;
    d.onclose = () => resolve(d.returnValue === 'ok' ? { name: $('#libName').value.trim(), type: d.querySelector('input[name=type]:checked').value } : null);
    d.returnValue = ''; d.showModal(); $('#libName').select();
  });
}

async function addFolder() {
  const btns = [$('#addFolder'), $('#addFolderEmpty')]; btns.forEach((b) => { b.disabled = true; });
  try {
    toast('Choose a folder in the window that opened...');
    const { paths } = await api('POST', '/api/admin/pick', { mode: 'folder' });
    if (!paths.length) return;
    const folder = paths[0];
    const choice = await askLibrary({ title: 'Share this folder', path: folder, name: folder.split('\\').filter(Boolean).pop() || folder, type: guessType([folder]), ok: 'Share' });
    if (!choice) return;
    await api('POST', '/api/admin/libraries', { kind: 'folder', path: folder, name: choice.name, type: choice.type });
    toast(`"${choice.name}" is now on the TV`); refresh();
  } catch (e) { toast(e.message, true); } finally { btns.forEach((b) => { b.disabled = false; }); }
}

async function addFiles() {
  $('#addFiles').disabled = true;
  try {
    toast('Choose videos and photos in the window that opened...');
    const { paths } = await api('POST', '/api/admin/pick', { mode: 'files' });
    if (!paths.length) return;
    const choice = await askLibrary({ title: `Share ${paths.length} file${paths.length === 1 ? '' : 's'}`, path: paths.length === 1 ? paths[0] : `${paths[0]} and ${paths.length - 1} more`, name: 'My picks', type: guessType(paths), ok: 'Share' });
    if (!choice) return;
    await api('POST', '/api/admin/libraries', { kind: 'files', files: paths, name: choice.name, type: choice.type });
    toast(`"${choice.name}" is now on the TV`); refresh();
  } catch (e) { toast(e.message, true); } finally { $('#addFiles').disabled = false; }
}

let filesLib = null;
async function showFiles(id) {
  filesLib = status.libraries.find((l) => l.id === id);
  const { files } = await api('GET', `/api/admin/libraries/${id}/files`);
  $('#filesTitle').textContent = filesLib.name;
  $('#filesList').innerHTML = files.map((f) => `<li data-file="${esc(f.id)}"><span title="${esc(f.path)}">${esc(f.name)} ${f.exists ? '' : '<span class="missing">missing</span>'}</span><button type="button" class="btn ghost danger" data-remove-file>Remove</button></li>`).join('') || '<li class="muted">No files.</li>';
  if (!$('#filesDialog').open) $('#filesDialog').showModal();
}

// ---- events
$('#addFolder').onclick = addFolder;
$('#addFolderEmpty').onclick = addFolder;
$('#addFiles').onclick = addFiles;
$('#rescan').onclick = async () => { await api('POST', '/api/admin/rescan'); toast('Rescanning libraries'); setTimeout(refresh, 1500); };
$('#clearHistory').onclick = async () => { if (confirm('Clear "Continue watching" and the activity list?')) { await api('POST', '/api/admin/clear-history'); toast('History cleared'); refresh(); } };
$('#serverName').onclick = async () => {
  const name = prompt('Name of this PC on the TV:', status.name);
  if (name && name.trim()) { await api('POST', '/api/admin/settings', { serverName: name.trim() }); refresh(); }
};
$('#openOnTv').onclick = async () => {
  const b = $('#openOnTv'); b.disabled = true;
  try { const r = await api('POST', '/api/admin/tv/open'); toast(r.ok ? 'VladStream Deck is opening on the TV' : 'Could not open it on the TV: ' + r.out, !r.ok); }
  catch (e) { toast(e.message, true); } finally { b.disabled = false; }
};
$('#installTv').onclick = async () => {
  const b = $('#installTv'); b.disabled = true; b.textContent = 'Installing...';
  try { await api('POST', '/api/admin/tv/install'); toast('VladStream Deck is installed and opening on the TV'); refresh(true); }
  catch (e) { toast(e.message, true); } finally { b.disabled = false; }
};

$('#libraries').addEventListener('change', async (e) => {
  const card = e.target.closest('.lib'); if (!card || e.target.type !== 'radio') return;
  await api('PATCH', `/api/admin/libraries/${card.dataset.id}`, { type: e.target.value }); refresh();
});
$('#libraries').addEventListener('focusin', (e) => { if (e.target.classList.contains('lib-name')) editing = true; });
$('#libraries').addEventListener('focusout', async (e) => {
  if (!e.target.classList.contains('lib-name')) return;
  editing = false;
  const card = e.target.closest('.lib'), lib = status.libraries.find((l) => l.id === card.dataset.id);
  const name = e.target.value.trim();
  if (name && name !== lib.name) { await api('PATCH', `/api/admin/libraries/${lib.id}`, { name }); toast('Renamed'); }
  refresh();
});
$('#libraries').addEventListener('keydown', (e) => { if (e.target.classList.contains('lib-name') && e.key === 'Enter') e.target.blur(); });
$('#libraries').addEventListener('click', async (e) => {
  const b = e.target.closest('[data-act]'); if (!b) return;
  const id = b.closest('.lib').dataset.id, lib = status.libraries.find((l) => l.id === id);
  try {
    if (b.dataset.act === 'remove') {
      if (!confirm(`Stop sharing "${lib.name}"? Your files are not deleted.`)) return;
      await api('DELETE', `/api/admin/libraries/${id}`); toast(`"${lib.name}" removed from the TV`);
    } else if (b.dataset.act === 'toggle') {
      await api('PATCH', `/api/admin/libraries/${id}`, { enabled: !lib.enabled });
    } else if (b.dataset.act === 'reveal') {
      await api('POST', '/api/admin/reveal', { lib: id });
    } else if (b.dataset.act === 'files') {
      return showFiles(id);
    }
    refresh();
  } catch (err) { toast(err.message, true); }
});
$('#filesList').addEventListener('click', async (e) => {
  if (!e.target.matches('[data-remove-file]')) return;
  await api('PATCH', `/api/admin/libraries/${filesLib.id}`, { removeFiles: [e.target.closest('li').dataset.file] });
  await refresh(); showFiles(filesLib.id);
});
$('#filesAdd').onclick = async () => {
  const { paths } = await api('POST', '/api/admin/pick', { mode: 'files' });
  if (!paths.length) return;
  await api('PATCH', `/api/admin/libraries/${filesLib.id}`, { addFiles: paths });
  await refresh(); showFiles(filesLib.id);
};

refresh(true);
setInterval(() => { if (!document.hidden) refresh(); }, 4000);
