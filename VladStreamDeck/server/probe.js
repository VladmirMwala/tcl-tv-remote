'use strict';
// Reads what is really inside a video file (resolution, HDR / Dolby Vision, codecs, audio and
// subtitle tracks with their languages) from its headers. Matroska (.mkv/.webm) and MP4/MOV are
// parsed directly; only the header area is read, so a 60 GB remux costs a few hundred KB.

const fsp = require('fs').promises;

const MAX_ELEMENT = 8 << 20;     // never read a single header element bigger than this
const MAX_MOOV = 48 << 20;

async function probe(file) {
  const fh = await fsp.open(file, 'r');
  try {
    const size = (await fh.stat()).size;
    const read = async (pos, len) => {
      len = Math.max(0, Math.min(len, size - pos));
      const b = Buffer.alloc(len);
      if (len) await fh.read(b, 0, len, pos);
      return b;
    };
    const head = await read(0, 16);
    if (head.length >= 4 && head.readUInt32BE(0) === 0x1A45DFA3) return await probeMkv(read, size);
    if (head.length >= 8 && /^(ftyp|moov|mdat|free|wide|skip)$/.test(head.toString('latin1', 4, 8))) return await probeMp4(read, size);
    return { container: 'other' };
  } finally { await fh.close(); }
}

// ---------------------------------------------------------------- Matroska
const ID = {
  Segment: 0x18538067, SeekHead: 0x114D9B74, Seek: 0x4DBB, SeekID: 0x53AB, SeekPosition: 0x53AC,
  Info: 0x1549A966, TimecodeScale: 0x2AD7B1, Duration: 0x4489, Tracks: 0x1654AE6B, Cluster: 0x1F43B675,
  TrackEntry: 0xAE, TrackNumber: 0xD7, TrackType: 0x83, CodecID: 0x86, Language: 0x22B59C, LanguageIETF: 0x22B59D,
  Name: 0x536E, FlagDefault: 0x88, FlagForced: 0x55AA, FlagEnabled: 0xB9,
  Video: 0xE0, PixelWidth: 0xB0, PixelHeight: 0xBA, Colour: 0x55B0, BitsPerChannel: 0x55B2, Transfer: 0x55BA, Primaries: 0x55BB,
  MasteringMetadata: 0x55D0, MaxCLL: 0x55BC,
  Audio: 0xE1, SamplingFrequency: 0xB5, Channels: 0x9F,
  BlockAdditionMapping: 0x41E4, BlockAddIDType: 0x41E7, BlockAddIDExtraData: 0x41ED, CodecPrivate: 0x63A2
};

function vint(b, p, keepMarker) {
  if (p >= b.length) return null;
  const x = b[p];
  let len = 1, mask = 0x80;
  while (len <= 8 && !(x & mask)) { len++; mask >>= 1; }
  if (len > 8 || p + len > b.length) return null;
  let v = keepMarker ? x : x & (mask - 1);
  let ones = (x & (mask - 1)) === mask - 1;
  for (let i = 1; i < len; i++) { v = v * 256 + b[p + i]; if (b[p + i] !== 0xFF) ones = false; }
  return { v: !keepMarker && ones ? -1 : v, len };
}

function* elements(b, start = 0, end = b.length) {
  let p = start;
  while (p < end) {
    const id = vint(b, p, true); if (!id || id.len > 4) return;
    const sz = vint(b, p + id.len, false); if (!sz) return;
    const data = p + id.len + sz.len;
    const size = sz.v < 0 ? end - data : sz.v;
    yield { id: id.v, data, size, end: Math.min(end, data + size) };
    p = data + size;
  }
}

const uint = (b, e) => { let v = 0; for (let i = e.data; i < e.end; i++) v = v * 256 + b[i]; return v; };
const str = (b, e) => b.toString('utf8', e.data, e.end).replace(/\0+$/, '');
const float = (b, e) => e.size === 4 ? b.readFloatBE(e.data) : e.size === 8 ? b.readDoubleBE(e.data) : 0;

async function probeMkv(read, fileSize) {
  // EBML header, then the Segment.
  let b = await read(0, 64);
  let seg = null;
  for (const e of elements(b)) { if (e.id === ID.Segment) { seg = e; break; } }
  if (!seg) return { container: 'mkv' };
  const segStart = seg.data;
  const out = { container: 'mkv' };
  let tracksPos = -1, infoPos = -1, gotTracks = false, gotInfo = false;

  const readElement = async (pos) => {
    const h = await read(pos, 16);
    const id = vint(h, 0, true), sz = id && vint(h, id.len, false);
    if (!id || !sz) return null;
    const hdr = id.len + sz.len;
    if (sz.v < 0 || sz.v > MAX_ELEMENT) return { id: id.v, pos, hdr, size: sz.v, buf: null };
    return { id: id.v, pos, hdr, size: sz.v, buf: await read(pos + hdr, sz.v) };
  };

  // Walk the Segment's top-level children until the first Cluster (Tracks and Info come before
  // the media in practically every file); fall back to the SeekHead if they come later.
  let p = segStart;
  for (let n = 0; n < 64 && p < fileSize && !(gotTracks && gotInfo); n++) {
    const h = await read(p, 16);
    const id = vint(h, 0, true), sz = id && vint(h, id.len, false);
    if (!id || !sz) break;
    const hdr = id.len + sz.len;
    if (id.v === ID.Cluster || sz.v < 0) break;
    if (id.v === ID.SeekHead || id.v === ID.Tracks || id.v === ID.Info) {
      if (sz.v <= MAX_ELEMENT) {
        const buf = await read(p + hdr, sz.v);
        if (id.v === ID.SeekHead) {
          for (const s of elements(buf)) {
            if (s.id !== ID.Seek) continue;
            let sid = 0, spos = -1;
            for (const c of elements(buf, s.data, s.end)) {
              if (c.id === ID.SeekID) sid = uint(buf, c);
              else if (c.id === ID.SeekPosition) spos = uint(buf, c);
            }
            if (sid === ID.Tracks) tracksPos = segStart + spos;
            if (sid === ID.Info) infoPos = segStart + spos;
          }
        } else if (id.v === ID.Tracks) { parseTracks(buf, out); gotTracks = true; }
        else { parseInfo(buf, out); gotInfo = true; }
      }
    }
    p += hdr + sz.v;
  }
  if (!gotTracks && tracksPos > 0) { const e = await readElement(tracksPos); if (e && e.buf && e.id === ID.Tracks) parseTracks(e.buf, out); }
  if (!gotInfo && infoPos > 0) { const e = await readElement(infoPos); if (e && e.buf && e.id === ID.Info) parseInfo(e.buf, out); }
  return out;
}

function parseInfo(b, out) {
  let scale = 1000000, dur = 0;
  for (const e of elements(b)) {
    if (e.id === ID.TimecodeScale) scale = uint(b, e);
    else if (e.id === ID.Duration) dur = float(b, e);
  }
  if (dur > 0) out.duration = Math.round(dur * scale / 1e9);
}

const MKV_CODEC = {
  'V_MPEGH/ISO/HEVC': 'hevc', 'V_MPEG4/ISO/AVC': 'h264', 'V_AV1': 'av1', 'V_VP9': 'vp9', 'V_VP8': 'vp8',
  'V_MPEG2': 'mpeg2', 'V_MPEG4/ISO/ASP': 'mpeg4', 'V_MPEG4/ISO/SP': 'mpeg4', 'V_MPEG4/ISO/AP': 'mpeg4', 'V_MS/VFW/FOURCC': 'vfw',
  'V_MPEG1': 'mpeg1', 'V_THEORA': 'theora', 'V_REAL/RV40': 'real',
  A_EAC3: 'eac3', A_AC3: 'ac3', A_DTS: 'dts', 'A_DTS/EXPRESS': 'dts', 'A_DTS/LOSSLESS': 'dts', A_TRUEHD: 'truehd', A_MLP: 'truehd',
  A_AAC: 'aac', 'A_AAC/MPEG4/LC': 'aac', 'A_AAC/MPEG2/LC': 'aac', 'A_AAC/MPEG4/LC/SBR': 'aac', A_OPUS: 'opus', A_FLAC: 'flac', A_VORBIS: 'vorbis',
  'A_MPEG/L3': 'mp3', 'A_MPEG/L2': 'mp2', 'A_PCM/INT/LIT': 'pcm', 'A_PCM/INT/BIG': 'pcm', 'A_PCM/FLOAT/IEEE': 'pcm', A_AC4: 'ac4',
  'S_TEXT/UTF8': 'srt', 'S_TEXT/ASS': 'ass', 'S_TEXT/SSA': 'ass', 'S_ASS': 'ass', 'S_SSA': 'ass', 'S_TEXT/WEBVTT': 'vtt', 'S_HDMV/PGS': 'pgs',
  'S_VOBSUB': 'vobsub', 'S_DVBSUB': 'dvbsub', 'S_HDMV/TEXTST': 'textst'
};

function parseTracks(b, out) {
  out.video = null; out.audio = []; out.subs = [];
  for (const t of elements(b)) {
    if (t.id !== ID.TrackEntry) continue;
    const tr = { type: 0, codec: '', lang: 'eng', name: '', def: true, forced: false };
    let langIetf = '';
    for (const e of elements(b, t.data, t.end)) {
      switch (e.id) {
        case ID.TrackType: tr.type = uint(b, e); break;
        case ID.CodecID: tr.codecId = str(b, e); tr.codec = MKV_CODEC[tr.codecId] || tr.codecId.toLowerCase(); break;
        case ID.Language: tr.lang = str(b, e); break;
        case ID.LanguageIETF: langIetf = str(b, e); break;
        case ID.Name: tr.name = str(b, e); break;
        case ID.FlagDefault: tr.def = uint(b, e) === 1; break;
        case ID.FlagForced: tr.forced = uint(b, e) === 1; break;
        case ID.CodecPrivate: tr.priv = b.subarray(e.data, e.end); break;
        case ID.Video:
          for (const v of elements(b, e.data, e.end)) {
            if (v.id === ID.PixelWidth) tr.width = uint(b, v);
            else if (v.id === ID.PixelHeight) tr.height = uint(b, v);
            else if (v.id === ID.Colour) {
              for (const c of elements(b, v.data, v.end)) {
                if (c.id === ID.Transfer) tr.transfer = uint(b, c);
                else if (c.id === ID.Primaries) tr.primaries = uint(b, c);
                else if (c.id === ID.BitsPerChannel) tr.bits = uint(b, c);
                else if (c.id === ID.MaxCLL) tr.maxCll = uint(b, c);
                else if (c.id === ID.MasteringMetadata) tr.mastering = true;
              }
            }
          }
          break;
        case ID.Audio:
          for (const a of elements(b, e.data, e.end)) {
            if (a.id === ID.Channels) tr.channels = uint(b, a);
            else if (a.id === ID.SamplingFrequency) tr.rate = Math.round(float(b, a));
          }
          break;
        case ID.BlockAdditionMapping: {
          let type = 0, extra = null;
          for (const m of elements(b, e.data, e.end)) {
            if (m.id === ID.BlockAddIDType) type = uint(b, m);
            else if (m.id === ID.BlockAddIDExtraData) extra = b.subarray(m.data, m.end);
          }
          // 'dvcC' / 'dvvC' / 'dvwC': a Dolby Vision configuration record.
          if ((type === 0x64766343 || type === 0x64767643 || type === 0x64767743) && extra && extra.length >= 5) {
            tr.dv = { profile: extra[2] >> 1, level: ((extra[2] & 1) << 5) | (extra[3] >> 3), compat: extra[4] >> 4 };
          }
          break;
        }
      }
    }
    if (langIetf) tr.lang = langIetf;
    if (tr.type === 1 && tr.codec === 'hevc' && tr.priv) fromHvcc(tr, tr.priv);
    if (tr.type === 1 && !out.video) out.video = videoSummary(tr);
    else if (tr.type === 2) out.audio.push({ codec: tr.codec, channels: tr.channels || 0, rate: tr.rate || 0, lang: tr.lang, name: tr.name, def: tr.def, atmos: /atmos/i.test(tr.name) });
    else if (tr.type === 17) out.subs.push({ codec: tr.codec, lang: tr.lang, name: tr.name, forced: tr.forced || /forced/i.test(tr.name), def: tr.def });
  }
}

// ---------------------------------------------------------------- HEVC sequence parameter set
// Many HDR10 files carry no container colour info: the transfer function (PQ / HLG) is only in
// the SPS's VUI, inside the decoder configuration record (hvcC). Parse just enough to reach it.
function fromHvcc(t, c) {
  if (c.length < 23) return;
  t.bits = t.bits || (c[17] & 7) + 8;
  t.profile = c[1] & 31;               // 1 Main, 2 Main 10
  let p = 23;
  for (let a = 0, arrays = c[22]; a < arrays && p + 3 <= c.length; a++) {
    const type = c[p] & 63, n = c.readUInt16BE(p + 1); p += 3;
    for (let i = 0; i < n && p + 2 <= c.length; i++) {
      const len = c.readUInt16BE(p); p += 2;
      if (type === 33 && (t.transfer === undefined || t.transfer === 2)) {
        try { const v = parseSps(c.subarray(p, p + len)); if (v) { if (v.transfer && v.transfer !== 2) t.transfer = v.transfer; if (v.primaries && v.primaries !== 2) t.primaries = v.primaries; if (v.bits) t.bits = v.bits; } } catch { }
      }
      p += len;
    }
  }
}

function bitReader(nal) {
  // drop emulation-prevention bytes (00 00 03)
  const b = [];
  for (let i = 0; i < nal.length; i++) {
    if (i >= 2 && nal[i] === 3 && nal[i - 1] === 0 && nal[i - 2] === 0) continue;
    b.push(nal[i]);
  }
  let pos = 0;
  const u = (n) => { let v = 0; for (let i = 0; i < n; i++) { if (pos >> 3 >= b.length) throw new Error('eof'); v = v * 2 + ((b[pos >> 3] >> (7 - (pos & 7))) & 1); pos++; } return v; };
  const ue = () => { let z = 0; while (u(1) === 0) { if (++z > 31) throw new Error('bad ue'); } return z ? (2 ** z - 1) + u(z) : 0; };
  const se = () => { const k = ue(); return k & 1 ? (k + 1) / 2 : -k / 2; };
  return { u, ue, se };
}

function parseSps(nal) {
  const r = bitReader(nal);
  r.u(16);                                    // NAL header
  r.u(4); const maxSub = r.u(3); r.u(1);
  // profile_tier_level
  r.u(8); r.u(32); r.u(48); r.u(8);
  const subProfile = [], subLevel = [];
  for (let i = 0; i < maxSub; i++) { subProfile.push(r.u(1)); subLevel.push(r.u(1)); }
  if (maxSub > 0) for (let i = maxSub; i < 8; i++) r.u(2);
  for (let i = 0; i < maxSub; i++) { if (subProfile[i]) { r.u(8); r.u(32); r.u(48); } if (subLevel[i]) r.u(8); }
  r.ue();                                     // sps id
  const chroma = r.ue(); if (chroma === 3) r.u(1);
  r.ue(); r.ue();                             // width, height
  if (r.u(1)) { r.ue(); r.ue(); r.ue(); r.ue(); }
  const bits = r.ue() + 8; r.ue();
  const log2PocLsb = r.ue() + 4;
  const ordering = r.u(1);
  for (let i = ordering ? 0 : maxSub; i <= maxSub; i++) { r.ue(); r.ue(); r.ue(); }
  r.ue(); r.ue(); r.ue(); r.ue(); r.ue(); r.ue();
  if (r.u(1) && r.u(1)) {                     // scaling lists
    for (let size = 0; size < 4; size++) {
      for (let m = 0; m < 6; m += size === 3 ? 3 : 1) {
        if (!r.u(1)) r.ue();
        else { const n = Math.min(64, 1 << (4 + (size << 1))); if (size > 1) r.se(); for (let k = 0; k < n; k++) r.se(); }
      }
    }
  }
  r.u(1); r.u(1);                             // amp, sao
  if (r.u(1)) { r.u(4); r.u(4); r.ue(); r.ue(); r.u(1); }   // pcm
  const sets = r.ue(), deltas = [];
  for (let i = 0; i < sets; i++) {
    let inter = i ? r.u(1) : 0;
    if (inter) {
      r.u(1); r.ue();
      let n = 0;
      for (let j = 0; j <= deltas[i - 1]; j++) { const used = r.u(1); const use = used ? 1 : r.u(1); if (use) n++; }
      deltas.push(n);
    } else {
      const neg = r.ue(), pos = r.ue();
      for (let j = 0; j < neg + pos; j++) { r.ue(); r.u(1); }
      deltas.push(neg + pos);
    }
  }
  if (r.u(1)) { const n = r.ue(); for (let i = 0; i < n; i++) { r.u(log2PocLsb); r.u(1); } }
  r.u(1); r.u(1);                             // temporal mvp, strong intra smoothing
  if (!r.u(1)) return { bits };               // no VUI
  if (r.u(1)) { if (r.u(8) === 255) r.u(32); }   // aspect ratio
  if (r.u(1)) r.u(1);                         // overscan
  if (r.u(1)) {                               // video signal type
    r.u(3); r.u(1);
    if (r.u(1)) { const primaries = r.u(8), transfer = r.u(8); return { bits, primaries, transfer }; }
  }
  return { bits };
}

function videoSummary(t) {
  // ITU-T H.273 transfer characteristics: 16 = SMPTE ST 2084 (PQ, HDR10), 18 = ARIB STD-B67 (HLG).
  let hdr = null;
  if (t.dv) hdr = 'Dolby Vision';
  else if (t.transfer === 16) hdr = 'HDR10';
  else if (t.transfer === 18) hdr = 'HLG';
  return {
    codec: t.codec, width: t.width || 0, height: t.height || 0, bits: t.bits || 0, hdr,
    dv: t.dv || undefined, dvBase: t.dv ? (t.transfer === 16 || t.dv.compat === 1 || t.dv.compat === 6 ? 'HDR10' : t.dv.compat === 4 ? 'HLG' : t.dv.compat === 2 ? 'SDR' : '') : undefined,
    bt2020: t.primaries === 9 || undefined, maxCll: t.maxCll || undefined
  };
}

// ---------------------------------------------------------------- MP4 / MOV
async function probeMp4(read, fileSize) {
  // Find 'moov' among the top-level boxes (it can be at the start or the very end).
  let p = 0, moov = null;
  for (let n = 0; n < 200 && p + 8 <= fileSize; n++) {
    const h = await read(p, 16);
    let size = h.readUInt32BE(0); const type = h.toString('latin1', 4, 8); let hdr = 8;
    if (size === 1) { size = Number(h.readBigUInt64BE(8)); hdr = 16; } else if (size === 0) size = fileSize - p;
    if (size < hdr) break;
    if (type === 'moov') { if (size <= MAX_MOOV) moov = await read(p + hdr, size - hdr); break; }
    p += size;
  }
  const out = { container: 'mp4', video: null, audio: [], subs: [] };
  if (!moov) return out;
  for (const box of boxes(moov)) {
    if (box.type === 'mvhd') {
      const v = moov[box.data];
      const ts = v === 1 ? moov.readUInt32BE(box.data + 20) : moov.readUInt32BE(box.data + 12);
      const d = v === 1 ? Number(moov.readBigUInt64BE(box.data + 24)) : moov.readUInt32BE(box.data + 16);
      if (ts) out.duration = Math.round(d / ts);
    } else if (box.type === 'trak') parseTrak(moov, box, out);
  }
  return out;
}

function* boxes(b, start = 0, end = b.length) {
  let p = start;
  while (p + 8 <= end) {
    let size = b.readUInt32BE(p); const type = b.toString('latin1', p + 4, p + 8); let hdr = 8;
    if (size === 1 && p + 16 <= end) { size = Number(b.readBigUInt64BE(p + 8)); hdr = 16; } else if (size === 0) size = end - p;
    if (size < hdr) return;
    yield { type, data: p + hdr, end: Math.min(end, p + size) };
    p += size;
  }
}
const find = (b, box, type) => { for (const c of boxes(b, box.data, box.end)) if (c.type === type) return c; return null; };

function parseTrak(b, trak, out) {
  const mdia = find(b, trak, 'mdia'); if (!mdia) return;
  const hdlr = find(b, mdia, 'hdlr'), mdhd = find(b, mdia, 'mdhd');
  const handler = hdlr ? b.toString('latin1', hdlr.data + 8, hdlr.data + 12) : '';
  let lang = 'und';
  if (mdhd) {
    const v = b[mdhd.data], off = mdhd.data + (v === 1 ? 32 : 20), code = b.readUInt16BE(off);
    lang = String.fromCharCode(((code >> 10) & 31) + 0x60, ((code >> 5) & 31) + 0x60, (code & 31) + 0x60);
  }
  const minf = find(b, mdia, 'minf'), stbl = minf && find(b, minf, 'stbl'), stsd = stbl && find(b, stbl, 'stsd');
  if (!stsd) return;
  const entry = boxes(b, stsd.data + 8, stsd.end).next().value; if (!entry) return;
  const fourcc = entry.type;
  if (handler === 'vide' && !out.video) {
    const t = { codec: MP4_CODEC[fourcc] || fourcc, width: b.readUInt16BE(entry.data + 24), height: b.readUInt16BE(entry.data + 26) };
    for (const c of boxes(b, entry.data + 78, entry.end)) {
      if (c.type === 'colr' && b.toString('latin1', c.data, c.data + 4) === 'nclx') { t.primaries = b.readUInt16BE(c.data + 4); t.transfer = b.readUInt16BE(c.data + 6); }
      else if (c.type === 'hvcC') fromHvcc(t, b.subarray(c.data, c.end));
      else if ((c.type === 'dvcC' || c.type === 'dvvC' || c.type === 'dvwC') && c.end - c.data >= 5) t.dv = { profile: b[c.data + 2] >> 1, level: ((b[c.data + 2] & 1) << 5) | (b[c.data + 3] >> 3), compat: b[c.data + 4] >> 4 };
    }
    if (/^dv(h1|he|a1|av)$|^dav1$/.test(fourcc) && !t.dv) t.dv = { profile: 0, compat: 0 };
    out.video = videoSummary(t);
  } else if (handler === 'soun') {
    const ver = b.readUInt16BE(entry.data + 8);
    const channels = b.readUInt16BE(entry.data + 16), rate = b.readUInt32BE(entry.data + 24) >>> 16;
    let atmos = false;
    const childStart = entry.data + 28 + (ver === 1 ? 16 : ver === 2 ? 36 : 0);
    for (const c of boxes(b, childStart, entry.end)) {
      // 'dec3' (E-AC-3 config): a non-zero flag_ec3_extension_type_a means Dolby Atmos (JOC).
      // Layout for one independent substream: 16 bits header, 24 bits substream info, then 9 bits
      // chan_loc (with dependent substreams) or 1 reserved bit, 7 reserved bits, then the flag.
      if (c.type === 'dec3' && c.end - c.data >= 7 && (b.readUInt16BE(c.data) & 7) === 0) {
        const deps = (b[c.data + 4] >> 1) & 0xF, at = c.data + (deps ? 7 : 6);
        if (at < c.end && (b[at] & 0x80)) atmos = true;
      }
    }
    out.audio.push({ codec: MP4_CODEC[fourcc] || fourcc, channels, rate, lang, name: '', def: out.audio.length === 0, atmos });
  } else if (handler === 'sbtl' || handler === 'subt' || handler === 'text') {
    out.subs.push({ codec: fourcc === 'tx3g' ? 'tx3g' : fourcc === 'wvtt' ? 'vtt' : fourcc, lang, name: '', forced: false, def: false });
  }
}

const MP4_CODEC = {
  hvc1: 'hevc', hev1: 'hevc', dvh1: 'hevc', dvhe: 'hevc', avc1: 'h264', avc3: 'h264', dva1: 'h264', dvav: 'h264', av01: 'av1', dav1: 'av1',
  vp09: 'vp9', mp4v: 'mpeg4', mp4a: 'aac', 'ec-3': 'eac3', 'ac-3': 'ac3', 'ac-4': 'ac4', Opus: 'opus', fLaC: 'flac', '.mp3': 'mp3',
  'dtsc': 'dts', 'dtsh': 'dts', 'dtsl': 'dts', 'dtse': 'dts', 'mlpa': 'truehd', lpcm: 'pcm', sowt: 'pcm', twos: 'pcm'
};

module.exports = { probe };
