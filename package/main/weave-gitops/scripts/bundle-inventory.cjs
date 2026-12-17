#!/usr/bin/env node
// Bundle inventory for the weave-gitops UI.
//
// The Go buildinfo cataloger sees Go modules only. The UI bundle embeds npm
// code that no package manifest in the payload declares, so this script derives
// the inventory from what Parcel actually emitted: the output of
// `parcel build --detailed-report <n>`, which lists every source asset placed in
// every bundle.
//
// For each bundle it records the source assets. Each node_modules asset maps to
// its deepest package root; each package root becomes one name@version row. The
// script then:
//
//   1. stages every bundled package root (package.json plus license and notice
//      files) under --stage-dir/node_modules/<root path>, which sbom@v1 then
//      catalogs, so the SBOM lists exactly the bundled set;
//   2. writes --out-json, the inventory the notices generator reads;
//   3. checks that the dist/ file set equals the report's bundle list, that
//      every --expect name@version reached the bundle, that no proprietary font
//      file or reference ships, and that the Roboto Mono name table reports
//      --roboto-version.
//
// Every package in --bumps (the yarn/bump@v2 manifest) must reach the bundle at
// exactly its pinned version. Any line it cannot classify, any asset it cannot
// map and any failed check is fatal.
//
// usage:
//   node bundle-inventory.cjs --report <file> --project-root <dir> \
//     --dist-dir <dir> --stage-dir <dir> --out-json <file> \
//     --roboto-version <v> --bumps <yarn-bumps.json>

'use strict'

const fs = require('node:fs')
const path = require('node:path')
const zlib = require('node:zlib')

function die(msg) {
  console.error(`bundle-inventory: ${msg}`)
  process.exit(1)
}

function parseArgs(argv) {
  const out = {}
  for (let i = 0; i < argv.length; i += 2) {
    const key = argv[i]
    if (!key.startsWith('--') || argv[i + 1] === undefined) {
      die(`bad argument near ${key}`)
    }
    out[key.slice(2)] = argv[i + 1]
  }
  for (const key of ['report', 'project-root', 'dist-dir', 'stage-dir', 'out-json', 'roboto-version', 'bumps']) {
    if (!out[key]) {
      die(`missing --${key}`)
    }
  }
  return out
}

const args = parseArgs(process.argv.slice(2))
const projectRoot = path.resolve(args['project-root'])
const distDir = path.resolve(args['dist-dir'])
const stageDir = path.resolve(args['stage-dir'])
const distRel = path.relative(projectRoot, distDir)

// ------------------------------------------------------------ report parsing

// Parcel prints terminal control sequences around its progress lines.
function clean(line) {
  return line.replace(/\x1b\[[0-9;?]*[A-Za-z]/g, '').replace(/\x1b[78]/g, '').trimEnd()
}

const sizeRe = /\s+(?:⚠️\s+)?[0-9.]+\s*(?:B|KB|MB|GB)?\s+[0-9.]+(?:ms|s|m)$/
const bundles = new Map()
let current = null
const preamble = [
  /^yarn run v/, /^\$ /, /^Building\.\.\.$/, /^Bundling\.\.\.$/, /^Packaging & Optimizing\.\.\.$/,
  /^✨ Built in /, /^Done in /, /^console: Browserslist: caniuse-lite is outdated/, /^\s+npx (update-)?browserslist/,
  /^Browserslist: caniuse-lite is outdated\. Please run:$/,
  /^\s+Why you should do it regularly/, /^https:\/\/github\.com\/browserslist\/(browserslist|update-db)#/,
]

for (const raw of fs.readFileSync(args.report, 'utf8').split('\n')) {
  const line = clean(raw)
  if (line.trim() === '') {
    continue
  }
  const asset = line.match(/^[├└]── (\S+)/)
  if (asset) {
    if (!current) {
      die(`asset line before any bundle: ${line}`)
    }
    current.assets.push(asset[1])
    continue
  }
  const bundle = line.match(/^(\S+)/)
  if (bundle && bundle[1].startsWith(`${distRel}/`) && sizeRe.test(line)) {
    current = {file: bundle[1].slice(distRel.length + 1), assets: []}
    if (bundles.has(current.file)) {
      die(`bundle listed twice: ${current.file}`)
    }
    bundles.set(current.file, current)
    continue
  }
  if (preamble.some(re => re.test(line))) {
    continue
  }
  die(`unclassified report line: ${JSON.stringify(line)}`)
}

if (bundles.size === 0) {
  die('report lists no bundles')
}

// ------------------------------------------------------------- dist file set

const distFiles = fs.readdirSync(distDir).sort()
const reportFiles = [...bundles.keys()].sort()
if (JSON.stringify(distFiles) !== JSON.stringify(reportFiles)) {
  die(`dist/ ${JSON.stringify(distFiles)} differs from report ${JSON.stringify(reportFiles)}`)
}
for (const f of distFiles) {
  if (!fs.statSync(path.join(distDir, f)).isFile()) {
    die(`dist/${f} is not a regular file`)
  }
}

// ------------------------------------------------------------ package roots

const marker = 'node_modules/'
const roots = new Map()
let firstParty = 0

function rootOf(asset) {
  const idx = asset.lastIndexOf(marker)
  const after = asset.slice(idx + marker.length).split('/')
  const segs = after[0].startsWith('@') ? after.slice(0, 2) : after.slice(0, 1)
  if (segs.length === 0 || segs.some(s => s === '')) {
    die(`cannot resolve package root of ${asset}`)
  }
  return asset.slice(0, idx + marker.length) + segs.join('/')
}

for (const b of bundles.values()) {
  for (const asset of b.assets) {
    if (asset.startsWith(marker)) {
      const root = rootOf(asset)
      if (!roots.has(root)) {
        roots.set(root, new Set())
      }
      roots.get(root).add(b.file)
      continue
    }
    if (asset.startsWith('ui/') || asset === 'package.json') {
      firstParty++
      continue
    }
    die(`unmapped asset ${asset} in ${b.file}`)
  }
}

const licenseFileRe = /^(LICEN[CS]E|COPYING|UNLICEN[CS]E)([.-].*)?$/i
const noticeFileRe = /^NOTICE([.-].*)?$/i

function declaredLicense(pkg) {
  if (typeof pkg.license === 'string') {
    return pkg.license
  }
  if (pkg.license && typeof pkg.license.type === 'string') {
    return pkg.license.type
  }
  if (Array.isArray(pkg.licenses) && pkg.licenses.length > 0) {
    return pkg.licenses.map(l => (typeof l === 'string' ? l : l.type)).join(' OR ')
  }
  return ''
}

const rows = new Map()
for (const [root, files] of [...roots.entries()].sort()) {
  const abs = path.join(projectRoot, root)
  const manifest = path.join(abs, 'package.json')
  if (!fs.existsSync(manifest)) {
    die(`no package.json at bundled package root ${root}`)
  }
  const pkg = JSON.parse(fs.readFileSync(manifest, 'utf8'))
  if (!pkg.name || !pkg.version) {
    die(`package.json without name or version: ${manifest}`)
  }
  const license = declaredLicense(pkg)
  if (license === '') {
    die(`${pkg.name}@${pkg.version} declares no license`)
  }
  const entries = fs.readdirSync(abs).sort()
  const licenseFiles = entries.filter(f => licenseFileRe.test(f) && fs.statSync(path.join(abs, f)).isFile())
  const noticeFiles = entries.filter(f => noticeFileRe.test(f) && fs.statSync(path.join(abs, f)).isFile())

  const dest = path.join(stageDir, root)
  fs.mkdirSync(dest, {recursive: true})
  for (const f of ['package.json', ...licenseFiles, ...noticeFiles]) {
    fs.copyFileSync(path.join(abs, f), path.join(dest, f))
  }

  const key = `${pkg.name}@${pkg.version}`
  const row = rows.get(key) || {
    name: pkg.name,
    version: pkg.version,
    license,
    purl: `pkg:npm/${pkg.name.replace(/^@/, '%40')}@${pkg.version}`,
    roots: [],
    bundles: [],
    licenseFiles: [],
    noticeFiles: [],
    readme: '',
    author: '',
  }
  if (row.license !== license) {
    die(`${key} declares ${row.license} and ${license} at different roots`)
  }
  row.roots.push(root)
  row.bundles = [...new Set([...row.bundles, ...files])].sort()
  for (const f of licenseFiles) {
    row.licenseFiles.push({file: `${root}/${f}`, text: fs.readFileSync(path.join(abs, f), 'utf8')})
  }
  for (const f of noticeFiles) {
    row.noticeFiles.push({file: `${root}/${f}`, text: fs.readFileSync(path.join(abs, f), 'utf8')})
  }
  if (licenseFiles.length === 0) {
    const readme = entries.find(f => /^readme(\.md|\.markdown|\.txt)?$/i.test(f))
    row.readme = readme ? fs.readFileSync(path.join(abs, readme), 'utf8') : ''
    const a = pkg.author
    row.author = typeof a === 'string' ? a : a && a.name ? a.name + (a.email ? ` <${a.email}>` : '') : ''
  }
  rows.set(key, row)
}

// --------------------------------------------------------------- pinned set

const inventory = new Map()
for (const r of rows.values()) {
  if (!inventory.has(r.name)) {
    inventory.set(r.name, new Set())
  }
  inventory.get(r.name).add(r.version)
}
const bumps = JSON.parse(fs.readFileSync(args.bumps, 'utf8'))
if (!Array.isArray(bumps) || bumps.length === 0) {
  die(`${args.bumps} lists no bumps`)
}
for (const b of bumps) {
  const name = b.package
  const version = b.version
  const want = `${name}@${version}`
  const got = inventory.get(name)
  if (!got) {
    die(`expected ${want} is not in the bundle`)
  }
  if (!got.has(version) || got.size !== 1) {
    die(`expected only ${want} in the bundle, found ${[...got].join(', ')}`)
  }
}

// ---------------------------------------------------------------- fonts

const fontExt = /\.(otf|ttf|woff2?|eot)$/i
const proximaFile = /proxima/i
for (const f of distFiles) {
  if (fontExt.test(f) && proximaFile.test(f)) {
    die(`proprietary font file ships: dist/${f}`)
  }
  if (/\.(js|css|html)$/i.test(f)) {
    const text = fs.readFileSync(path.join(distDir, f), 'utf8')
    if (text.includes('ProximaNova')) {
      die(`dist/${f} references ProximaNova`)
    }
    if (/url\([^)]*proxima[^)]*\)/i.test(text) || /src:\s*url\([^)]*proxima/i.test(text)) {
      die(`dist/${f} has a url() naming a proxima font file`)
    }
  }
}

// WOFF 1.0: 44-byte header, then 20-byte table directory entries; a table is
// zlib-compressed when its compressed length is below its original length.
function woffTable(buf, tag) {
  if (buf.toString('latin1', 0, 4) !== 'wOFF') {
    die('font is not WOFF 1.0')
  }
  const numTables = buf.readUInt16BE(12)
  for (let i = 0; i < numTables; i++) {
    const e = 44 + i * 20
    if (buf.toString('latin1', e, e + 4) !== tag) {
      continue
    }
    const off = buf.readUInt32BE(e + 4)
    const compLen = buf.readUInt32BE(e + 8)
    const origLen = buf.readUInt32BE(e + 12)
    const data = buf.subarray(off, off + compLen)
    return compLen < origLen ? zlib.inflateSync(data) : data
  }
  die(`no ${tag} table`)
}

function nameRecords(name) {
  const count = name.readUInt16BE(2)
  const strOff = name.readUInt16BE(4)
  const out = {}
  for (let i = 0; i < count; i++) {
    const r = 6 + i * 12
    const platform = name.readUInt16BE(r)
    const nameId = name.readUInt16BE(r + 6)
    const len = name.readUInt16BE(r + 8)
    const off = name.readUInt16BE(r + 10)
    const raw = Buffer.from(name.subarray(strOff + off, strOff + off + len))
    const text = platform === 3 || platform === 0 ? raw.swap16().toString('utf16le') : raw.toString('latin1')
    out[nameId] = out[nameId] || []
    out[nameId].push(text)
  }
  return out
}

const fonts = distFiles.filter(f => fontExt.test(f))
if (fonts.length !== 1 || !/^roboto-mono-regular\.[0-9a-f]+\.woff$/.test(fonts[0])) {
  die(`expected exactly one roboto-mono-regular.*.woff font, found ${JSON.stringify(fonts)}`)
}
const names = nameRecords(woffTable(fs.readFileSync(path.join(distDir, fonts[0])), 'name'))
const allNames = Object.values(names).flat().join('\n')
if (/proxima|mark simonson/i.test(allNames)) {
  die(`${fonts[0]} name table names Proxima Nova or Mark Simonson`)
}
const family = (names[1] || [])[0] || ''
const version = ((names[5] || [])[0] || '').match(/([0-9]+\.[0-9]+)/)
const copyright = (names[0] || [])[0] || ''
if (family !== 'Roboto Mono') {
  die(`${fonts[0]} family is ${JSON.stringify(family)}, want Roboto Mono`)
}
if (!version || version[1] !== args['roboto-version']) {
  die(`${fonts[0]} version is ${version && version[1]}, want ${args['roboto-version']}`)
}
if (!/google/i.test(copyright) || !/apache\.org\/licenses\/LICENSE-2\.0/i.test((names[14] || []).join(' '))) {
  die(`${fonts[0]} copyright or license URL changed: ${JSON.stringify({copyright, url: names[14]})}`)
}

// ---------------------------------------------------------------- output

const out = {
  bundles: [...bundles.values()].map(b => ({file: b.file, assets: b.assets.length})),
  firstPartyAssets: firstParty,
  roots: roots.size,
  font: {file: fonts[0], family, version: version[1], copyright},
  packages: [...rows.values()].sort((a, b) => (a.name + '@' + a.version).localeCompare(b.name + '@' + b.version)),
}
fs.writeFileSync(args['out-json'], JSON.stringify(out, null, 2) + '\n')

const stagedRoots = []
;(function walk(dir) {
  for (const e of fs.readdirSync(dir, {withFileTypes: true})) {
    const p = path.join(dir, e.name)
    if (e.isDirectory()) {
      walk(p)
    } else if (e.name === 'package.json') {
      stagedRoots.push(p)
    }
  }
})(stageDir)
if (stagedRoots.length !== roots.size) {
  die(`staged ${stagedRoots.length} package roots, inventory has ${roots.size}`)
}

console.log(`bundles ${bundles.size}, package roots ${roots.size}, name@version ${rows.size}, ` +
  `without license file ${out.packages.filter(p => p.licenseFiles.length === 0).length}, font ${family} ${version[1]}`)
