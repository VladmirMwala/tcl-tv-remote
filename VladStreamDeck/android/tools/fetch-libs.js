// Downloads the player library (AndroidX Media3 / ExoPlayer) and what it needs at runtime into android/libs,
// checking each file against the repository's published SHA-1. Run: node tools/fetch-libs.js [media3-version]
// Only runtime code is kept: compile-time annotation packages and Kotlin are not needed by this Java app.
'use strict';
const fs = require('fs'), path = require('path'), crypto = require('crypto');
const LIBS = path.join(__dirname, '..', 'libs');
const REPOS = ['https://dl.google.com/android/maven2', 'https://repo1.maven.org/maven2'];
const SKIP = [/^org\.jetbrains/, /^androidx\.annotation/, /^org\.checkerframework/, /^com\.google\.errorprone/, /^com\.google\.j2objc/,
  /^org\.jspecify/, /^com\.google\.code\.findbugs/, /^com\.google\.guava:listenablefuture/, /^androidx\.media3:media3-(ui|session|cast|test)/];
const ROOTS = ['androidx.media3:media3-exoplayer'];

async function get(url, binary) {
  const r = await fetch(url);
  if (!r.ok) throw new Error(`${r.status} ${url}`);
  return binary ? Buffer.from(await r.arrayBuffer()) : r.text();
}
async function firstRepo(rel, binary) {
  let last;
  for (const base of REPOS) { try { return { body: await get(`${base}/${rel}`, binary), base }; } catch (e) { last = e; } }
  throw last;
}
const gpath = (g, a) => `${g.replace(/\./g, '/')}/${a}`;
const tag = (xml, name) => { const m = xml.match(new RegExp(`<${name}>\\s*([^<]*?)\\s*</${name}>`)); return m ? m[1] : null; };

async function latest(g, a) {
  const { body } = await firstRepo(`${gpath(g, a)}/maven-metadata.xml`);
  const versions = [...body.matchAll(/<version>([^<]+)<\/version>/g)].map((m) => m[1]).filter((v) => /^\d+\.\d+\.\d+$/.test(v));
  return versions.sort((x, y) => x.split('.').map(Number).reduce((r, n, i) => r || n - y.split('.').map(Number)[i], 0)).pop();
}

async function main() {
  const media3 = process.argv[2] || await latest('androidx.media3', 'media3-exoplayer');
  console.log(`Media3 ${media3}`);
  fs.mkdirSync(LIBS, { recursive: true });
  const seen = new Map();   // "g:a" -> version
  const queue = ROOTS.map((r) => [r, media3]);
  while (queue.length) {
    const [ga, version] = queue.shift();
    if (SKIP.some((re) => re.test(ga))) continue;
    if (seen.has(ga)) continue;
    seen.set(ga, version);
    const [g, a] = ga.split(':');
    const base = `${gpath(g, a)}/${version}/${a}-${version}`;
    const { body: pom } = await firstRepo(`${base}.pom`);
    const props = Object.fromEntries([...pom.matchAll(/<([\w.-]+)>([^<]*)<\/\1>/g)].filter((m) => m[1].includes('.')).map((m) => [m[1], m[2]]));
    for (const d of pom.replace(/<dependencyManagement>[\s\S]*?<\/dependencyManagement>/, '').matchAll(/<dependency>([\s\S]*?)<\/dependency>/g)) {
      const x = d[1], scope = tag(x, 'scope') || 'compile';
      if (['test', 'provided', 'system'].includes(scope) || tag(x, 'optional') === 'true') continue;
      let v = (tag(x, 'version') || '').replace(/[[\]()]/g, '').split(',')[0];
      v = v.replace(/\$\{([^}]+)\}/g, (_, k) => props[k] || (k === 'project.version' ? version : ''));
      if (v) queue.push([`${tag(x, 'groupId')}:${tag(x, 'artifactId')}`, v]);
    }
    const packaging = tag(pom.replace(/<parent>[\s\S]*?<\/parent>/, ''), 'packaging') || 'jar';
    const ext = packaging === 'aar' ? 'aar' : 'jar';
    const { body: file, base: repo } = await firstRepo(`${base}.${ext}`, true);
    const sha = (await get(`${repo}/${base}.${ext}.sha1`)).trim().split(/\s/)[0];
    const actual = crypto.createHash('sha1').update(file).digest('hex');
    if (sha !== actual) throw new Error(`checksum mismatch for ${ga}:${version}`);
    fs.writeFileSync(path.join(LIBS, `${a}-${version}.${ext}`), file);
    console.log(`  ${ga}:${version}  ${ext}  ${(file.length / 1024).toFixed(0)} KB  sha1 ok`);
  }
  fs.writeFileSync(path.join(LIBS, 'libs.json'), JSON.stringify({ media3, artifacts: Object.fromEntries(seen) }, null, 2));
}
main().catch((e) => { console.error(e.message); process.exit(1); });
