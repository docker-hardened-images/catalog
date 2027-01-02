'use strict';

// Reconciles the staged install root with its package-lock.json and with the npm SBOM generated from it:
// every production lock entry for this platform is on disk with the locked name and version, nothing else is
// (no node_modules/.bin either), the SBOM lists every staged name@version, and every other SBOM row comes from a
// manifest in the payload.

const fs = require('node:fs');
const path = require('node:path');

const [root, sbomPath] = process.argv.slice(2);

function fail(message) {
  console.error(`verify-payload: ${message}`);
  process.exit(1);
}

if (!root || !sbomPath) {
  fail('usage: verify-payload.cjs <install root> <spdx json>');
}

const readJSON = (file) => JSON.parse(fs.readFileSync(file, 'utf8'));
const stat = (file) => fs.lstatSync(file, { throwIfNoEntry: false });
const workspaces = ['bundler', 'diff', 'optimizer'];

const licenseFiles = [
  'LICENSE',
  'NOTICE',
  'licenses/asyncapi-spec/LICENSE',
  'licenses/asyncapi-spec/NOTICE',
  ...workspaces.flatMap((w) => [`packages/${w}/LICENSE`, `packages/${w}/NOTICE`]),
];
for (const rel of licenseFiles) {
  if (!stat(path.join(root, rel))?.isFile()) {
    fail(`missing license file ${rel}`);
  }
}

const lock = readJSON(path.join(root, 'package-lock.json'));

function allowed(list, value) {
  if (!list || list.length === 0) {
    return true;
  }
  if (list.includes(`!${value}`)) {
    return false;
  }
  const positive = list.filter((v) => !v.startsWith('!'));
  return positive.length === 0 || positive.includes(value);
}

const nameFromKey = (key) => key.slice(key.lastIndexOf('node_modules/') + 'node_modules/'.length);

const expected = new Map();
const links = new Map();
const excluded = [];
for (const [key, entry] of Object.entries(lock.packages)) {
  if (key === '' || entry.dev) {
    continue;
  }
  if (entry.link) {
    links.set(key, entry.resolved);
    continue;
  }
  if (allowed(entry.os, 'linux') && allowed(entry.cpu, process.arch) &&
      allowed(entry.libc, 'glibc') !== allowed(entry.libc, 'musl')) {
    fail(`${key} varies by libc; the same payload cannot ship in both the DEB and APK`);
  }
  if (!allowed(entry.os, 'linux') || !allowed(entry.cpu, process.arch) || !allowed(entry.libc, 'glibc')) {
    if (!entry.optional) {
      fail(`${key} is excluded on linux/${process.arch} but is not optional`);
    }
    excluded.push(`${key}@${entry.version}`);
    continue;
  }
  expected.set(key, { name: entry.name || nameFromKey(key), version: entry.version });
}
console.log(`excluded for linux/${process.arch}: ${excluded.join(', ') || 'none'}`);
for (const id of excluded) {
  if (stat(path.join(root, id.slice(0, id.lastIndexOf('@'))))) {
    fail(`excluded entry ${id} is present on disk`);
  }
}

for (const [key, target] of links) {
  const st = stat(path.join(root, key));
  if (target === '' || !expected.has(target)) {
    if (st) {
      fail(`${key} links to ${target || 'the install root'}, which is not shipped as a link`);
    }
    console.log(`not shipped: link ${key} -> ${target || 'the install root'}`);
    continue;
  }
  if (!st?.isSymbolicLink() || fs.realpathSync(path.join(root, key)) !== fs.realpathSync(path.join(root, target))) {
    fail(`${key} should link to ${target}`);
  }
}

const staged = new Set();
function walk(modulesDir, relDir) {
  for (const entry of fs.readdirSync(modulesDir, { withFileTypes: true })) {
    if (entry.name === '.bin') {
      fail(`${relDir}/.bin ships; no node_modules/.bin link is reachable from /usr/bin/asyncapi`);
    }
    if (entry.name === '.package-lock.json') {
      continue;
    }
    if (entry.name.startsWith('@') && entry.isDirectory()) {
      for (const scoped of fs.readdirSync(path.join(modulesDir, entry.name))) {
        visit(path.join(modulesDir, entry.name, scoped), `${relDir}/${entry.name}/${scoped}`);
      }
      continue;
    }
    visit(path.join(modulesDir, entry.name), `${relDir}/${entry.name}`);
  }
}
function visit(abs, rel) {
  const st = stat(abs);
  if (st.isSymbolicLink()) {
    if (!links.has(rel)) {
      fail(`unexpected symlink ${rel}`);
    }
    return;
  }
  if (!st.isDirectory() || !stat(path.join(abs, 'package.json'))) {
    fail(`${rel} is not a package root`);
  }
  staged.add(rel);
  if (stat(path.join(abs, 'node_modules'))?.isDirectory()) {
    walk(path.join(abs, 'node_modules'), `${rel}/node_modules`);
  }
}
walk(path.join(root, 'node_modules'), 'node_modules');
for (const w of workspaces) {
  staged.add(`packages/${w}`);
  if (stat(path.join(root, 'packages', w, 'node_modules'))?.isDirectory()) {
    walk(path.join(root, 'packages', w, 'node_modules'), `packages/${w}/node_modules`);
  }
}

const missing = [...expected.keys()].filter((k) => !staged.has(k));
const extra = [...staged].filter((k) => !expected.has(k));
if (missing.length || extra.length) {
  fail(`staged tree differs from the lock\nmissing: ${missing.join(', ')}\nunexpected: ${extra.join(', ')}`);
}

const manifests = new Set();
for (const [key, want] of expected) {
  const pkg = readJSON(path.join(root, key, 'package.json'));
  if (pkg.name !== want.name || pkg.version !== want.version) {
    fail(`${key}: package.json is ${pkg.name}@${pkg.version}, lock says ${want.name}@${want.version}`);
  }
  manifests.add(`${pkg.name.toLowerCase()}@${pkg.version}`);
}
const rootPkg = readJSON(path.join(root, 'package.json'));
const rootId = `${rootPkg.name.toLowerCase()}@${rootPkg.version}`;
console.log(`staged package roots: ${expected.size} (${manifests.size} distinct name@version)`);

const sbomIds = new Set();
const sbomSources = new Map();
for (const pkg of readJSON(sbomPath).packages || []) {
  for (const ref of pkg.externalRefs || []) {
    if (ref.referenceType !== 'purl' || !ref.referenceLocator.startsWith('pkg:npm/')) {
      continue;
    }
    const id = decodeURIComponent(ref.referenceLocator.slice('pkg:npm/'.length).split(/[?#]/)[0]);
    sbomIds.add(id);
    sbomSources.set(id, [...(sbomSources.get(id) || []), pkg.sourceInfo || 'no sourceInfo']);
  }
}
console.log(`sbom pkg:npm: ${sbomIds.size} distinct; install root ${rootId} listed: ${sbomIds.has(rootId)}`);
sbomIds.delete(rootId);
const notInSbom = [...manifests].filter((id) => !sbomIds.has(id));
if (notInSbom.length) {
  fail(`staged packages missing from the sbom: ${notInSbom.join(', ')}`);
}

// The cataloger also reads package.json files that are not lock entries but ship inside staged packages
// (bundled copies, sub-path entry manifests, fixtures). Each such row must point at a manifest on disk. PURL
// names are lowercase, so manifests are keyed by their lowercased name.
const onDisk = new Map();
function collectManifests(dir) {
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    const abs = path.join(dir, entry.name);
    if (entry.isDirectory()) {
      collectManifests(abs);
    } else if (entry.isFile()) {
      const signature = Buffer.alloc(4);
      const fd = fs.openSync(abs, 'r');
      try {
        fs.readSync(fd, signature, 0, signature.length, 0);
      } finally {
        fs.closeSync(fd);
      }
      if (entry.name.endsWith('.node') || signature.equals(Buffer.from('\x7fELF'))) {
        fail(`${path.relative(root, abs)} is native; verify portability before using one DEB/APK payload`);
      }
      if (entry.name !== 'package.json') {
        continue;
      }
      let pkg;
      try {
        pkg = readJSON(abs);
      } catch {
        continue;
      }
      if (typeof pkg.name !== 'string') {
        continue;
      }
      const id = `${pkg.name.toLowerCase()}@${typeof pkg.version === 'string' ? pkg.version : 'UNKNOWN'}`;
      onDisk.set(id, [...(onDisk.get(id) || []), path.relative(root, abs)]);
    }
  }
}
collectManifests(root);
const nested = [...sbomIds].filter((id) => !manifests.has(id));
const unshipped = nested.filter((id) => !onDisk.has(id));
if (unshipped.length) {
  fail(`sbom lists packages with no manifest in the payload:\n${unshipped.map((id) => `  ${id}: ${sbomSources.get(id).join(', ')}`).join('\n')}`);
}
for (const id of ['tar@7.5.22', 'postcss-selector-parser@7.1.6']) {
  if (onDisk.has(id) || sbomIds.has(id)) {
    fail(`obsolete npm bundle dependency ${id} is still in the payload or SBOM`);
  }
}
console.log(`sbom rows from manifests nested in staged packages: ${nested.length}`);
for (const id of nested.sort()) {
  console.log(`  ${id}: ${onDisk.get(id).join(', ')}`);
}

const npmPkg = readJSON(path.join(root, 'node_modules/npm/package.json'));
if (npmPkg.license !== 'Artistic-2.0' || !stat(path.join(root, 'node_modules/npm/LICENSE'))?.isFile()) {
  fail('node_modules/npm/LICENSE (Artistic-2.0) is missing');
}

const licenseName = /^(licen[cs]e|copying|notice)/i;
const unlicensed = [...expected.keys()]
  .filter((key) => !fs.readdirSync(path.join(root, key)).some((f) => licenseName.test(f)))
  .map((key) => {
    const pkg = readJSON(path.join(root, key, 'package.json'));
    const declared = typeof pkg.license === 'string' ? pkg.license : JSON.stringify(pkg.license || pkg.licenses || null);
    return `${key} (${pkg.name}@${pkg.version}, declared ${declared})`;
  });
console.log(`packages without a license file of their own: ${unlicensed.length}`);
for (const line of unlicensed) {
  console.log(`  ${line}`);
}
