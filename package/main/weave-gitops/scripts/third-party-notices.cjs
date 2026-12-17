#!/usr/bin/env node
// Generates THIRD-PARTY-NOTICES.txt and SOURCE.md for weave-gitops.
//
// Go: every dep line of `go version -m` on the built server, joined with the
// module's license, copying and notice files from the module cache. JS: every
// row of the bundle inventory (bundle-inventory.cjs), joined with the package's
// license and notice files. Components that ship no license file are resolved
// through license-sources.json only; anything else without text is fatal.
//
// SOURCE.md is the MPL-2.0 section 3.2 notice: the upstream archive, the DHI
// modification diff, every MPL-2.0 Go module with its go.sum hash and proxy
// URL, and the policy-agent/api grant provenance.
//
// The SPDX identifiers found across all components must equal
// --expect-license, so a dependency change that adds a license fails the
// build until the package license is updated.
//
// usage:
//   node third-party-notices.cjs --go-version-m <file> --gomodcache <dir> \
//     --inventory <json> --license-sources <json> --license-dir <dir> \
//     --version <v> --commit <sha> --expect-license <expr> \
//     --out-notices <file> --out-source <file>

'use strict'

const crypto = require('node:crypto')
const fs = require('node:fs')
const path = require('node:path')

function die(msg) {
  console.error(`third-party-notices: ${msg}`)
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
  for (const key of ['go-version-m', 'gomodcache', 'inventory', 'license-sources', 'license-dir', 'version',
    'commit', 'expect-license', 'out-notices', 'out-source']) {
    if (!out[key]) {
      die(`missing --${key}`)
    }
  }
  return out
}

const args = parseArgs(process.argv.slice(2))
const sources = JSON.parse(fs.readFileSync(args['license-sources'], 'utf8'))
const licenseDir = path.resolve(args['license-dir'])
const inventory = JSON.parse(fs.readFileSync(args.inventory, 'utf8'))

function readPinned(name) {
  const file = path.join(licenseDir, name)
  if (!fs.existsSync(file)) {
    die(`pinned license file missing: ${file}`)
  }
  const text = fs.readFileSync(file, 'utf8')
  if (text.trim() === '') {
    die(`pinned license file empty: ${file}`)
  }
  return text
}

function gitBlob(text) {
  const body = Buffer.from(text, 'utf8')
  return crypto.createHash('sha1').update(`blob ${body.length}\0`).update(body).digest('hex')
}

// ------------------------------------------------------------ classification

// Each rule names an SPDX id and the phrases its standard text contains.
const rules = [
  ['MPL-2.0', [/Mozilla Public License,? [Vv]ersion 2\.0/]],
  ['Apache-2.0', [/Apache License/, /Version 2\.0/]],
  ['MIT', [/Permission is hereby granted, free of charge/]],
  ['ISC', [/Permission to use, copy, modify, and(\/or)? distribute this software for any purpose/]],
  ['Unlicense', [/This is free and unencumbered software released into the public domain/]],
  ['BSD-3-Clause', [/Redistribution and use in source and binary forms/, /(Neither the name|names of its contributors|name of the copyright holder)/]],
  ['BSD-2-Clause', [/Redistribution and use in source and binary forms/]],
]

function classify(text, where) {
  const flat = text.replace(/\s+/g, ' ')
  const found = []
  for (const [id, phrases] of rules) {
    if (phrases.every(re => re.test(flat))) {
      if (id === 'BSD-2-Clause' && found.includes('BSD-3-Clause')) {
        continue
      }
      found.push(id)
    }
  }
  if (found.length === 0) {
    die(`cannot classify the license text of ${where}`)
  }
  return found
}

function spdxIds(expr) {
  return expr.replace(/[()]/g, ' ').split(/\s+(?:AND|OR|WITH)\s+|\s+/).filter(Boolean)
}

// ---------------------------------------------------------------- Go modules

const licenseFileRe = /^(LICEN[CS]E|COPYING|UNLICEN[CS]E)([.-].*)?$/i
const noticeFileRe = /^NOTICE([.-].*)?$/i

function escapeModule(p) {
  return p.replace(/[A-Z]/g, c => '!' + c.toLowerCase())
}

const goDeps = []
const goModLines = fs.readFileSync(args['go-version-m'], 'utf8').split('\n')
for (let i = 0; i < goModLines.length; i++) {
  const f = goModLines[i].trim().split(/\t+/)
  if (f[0] !== 'dep') {
    continue
  }
  const next = (goModLines[i + 1] || '').trim().split(/\t+/)
  if (next[0] === '=>') {
    die(`replaced module ${f[1]} => ${next[1]} ${next[2]} is not supported`)
  }
  if (!f[3] || !f[3].startsWith('h1:')) {
    die(`dep ${f[1]} ${f[2]} has no go.sum hash`)
  }
  goDeps.push({path: f[1], version: f[2], sum: f[3]})
}
if (goDeps.length < 100) {
  die(`only ${goDeps.length} dep lines in go version -m output`)
}

const entries = []
const allIds = new Set(['MPL-2.0'])
const mplModules = []

for (const d of goDeps) {
  const key = `${d.path}@${d.version}`
  const dir = path.join(args.gomodcache, `${escapeModule(d.path)}@${d.version}`)
  if (!fs.existsSync(dir)) {
    die(`module ${key} is not in the module cache at ${dir}`)
  }
  const files = fs.readdirSync(dir).sort()
  const texts = files.filter(f => licenseFileRe.test(f) && fs.statSync(path.join(dir, f)).isFile())
    .map(f => ({file: f, text: fs.readFileSync(path.join(dir, f), 'utf8')}))
  const notices = files.filter(f => noticeFileRe.test(f) && fs.statSync(path.join(dir, f)).isFile())
    .map(f => ({file: f, text: fs.readFileSync(path.join(dir, f), 'utf8')}))
  let note = ''
  let ids
  if (texts.length === 0) {
    const src = sources.go[key]
    if (!src) {
      die(`Go module ${key} ships no license file and has no license-sources.json entry`)
    }
    const text = readPinned(src.file)
    if (src['git-blob'] && gitBlob(text) !== src['git-blob']) {
      die(`${src.file} is git blob ${gitBlob(text)}, want ${src['git-blob']} for ${key}`)
    }
    texts.push({file: src.file, text})
    note = src.note
    ids = classify(text, key)
    if (!ids.includes(src.spdx)) {
      die(`${key} text classifies as ${ids.join(', ')}, want ${src.spdx}`)
    }
  } else {
    if (sources.go[key]) {
      die(`${key} now ships a license file; drop its license-sources.json entry`)
    }
    ids = [...new Set(texts.flatMap(t => classify(t.text, `${key}/${t.file}`)))]
  }
  ids.forEach(id => allIds.add(id))
  if (ids.includes('MPL-2.0')) {
    mplModules.push(d)
  }
  entries.push({
    kind: 'Go module',
    name: d.path,
    version: d.version,
    license: ids.join(' AND '),
    purl: `pkg:golang/${d.path}@${d.version}`,
    note,
    texts,
    notices,
  })
}

for (const key of Object.keys(sources.go)) {
  if (!goDeps.some(d => `${d.path}@${d.version}` === key)) {
    die(`license-sources.json names ${key}, which is not linked; regenerate the entry for the linked version`)
  }
}

// ------------------------------------------------------------------- npm

const usedNpm = new Set()
for (const p of inventory.packages) {
  const key = `${p.name}@${p.version}`
  let texts = p.licenseFiles.map(f => ({file: path.basename(f.file), text: f.text}))
  let note = ''
  if (texts.length === 0) {
    const src = sources.npm[key]
    if (!src) {
      die(`npm package ${key} ships no license file and has no license-sources.json entry`)
    }
    usedNpm.add(key)
    note = src.note
    if (src.file) {
      texts = [{file: src.file, text: readPinned(src.file)}]
    } else if (src['readme-section']) {
      const at = p.readme.indexOf(src['readme-section'])
      if (at < 0) {
        die(`${key} README has no ${src['readme-section']} section`)
      }
      texts = [{file: 'README.md', text: p.readme.slice(at)}]
    } else {
      die(`license-sources.json entry for ${key} names no source`)
    }
    const ids = classify(texts[0].text, key)
    if (!spdxIds(p.license).every(id => ids.includes(id))) {
      die(`${key} declares ${p.license} but its license source classifies as ${ids.join(', ')}`)
    }
  } else if (sources.npm[key]) {
    die(`${key} now ships a license file; drop its license-sources.json entry`)
  }
  for (const t of texts) {
    if (t.text.trim() === '') {
      die(`empty license text for ${key}`)
    }
  }
  spdxIds(p.license).forEach(id => allIds.add(id))
  entries.push({
    kind: 'npm package',
    name: p.name,
    version: p.version,
    license: p.license,
    purl: p.purl,
    note,
    texts,
    notices: p.noticeFiles.map(f => ({file: path.basename(f.file), text: f.text})),
  })
}
for (const key of Object.keys(sources.npm)) {
  if (!usedNpm.has(key)) {
    die(`license-sources.json names ${key}, which is not a bundled package without a license file`)
  }
}

// ------------------------------------------------------------------ font

const apache = readPinned('Apache-2.0.txt')
if (!/Version 2\.0, January 2004/.test(apache)) {
  die('Apache-2.0.txt is not the Apache License 2.0 text')
}
allIds.add('Apache-2.0')
entries.push({
  kind: 'font',
  name: 'Roboto Mono',
  version: inventory.font.version,
  license: 'Apache-2.0',
  purl: `pkg:generic/google/roboto-mono@${inventory.font.version}`,
  note: `Shipped as ${inventory.font.file}. ${inventory.font.copyright} The name table points at ` +
    'http://www.apache.org/licenses/LICENSE-2.0; the text below is that license.',
  texts: [{file: 'Apache-2.0.txt', text: apache}],
  notices: [],
})

// ------------------------------------------------------- license expression

const expected = new Set(spdxIds(args['expect-license']))
const missing = [...allIds].filter(id => !expected.has(id))
const extra = [...expected].filter(id => !allIds.has(id))
if (missing.length || extra.length) {
  die(`component licenses ${[...allIds].sort().join(' AND ')} differ from --expect-license ` +
    `(missing ${missing.join(', ') || 'none'}, unused ${extra.join(', ') || 'none'})`)
}

// --------------------------------------------------------------- notices

const rule = '='.repeat(80)
const thin = '-'.repeat(80)
const out = [
  `Third-party notices for weave-gitops ${args.version}`,
  '',
  'The gitops-server executable links the Go modules listed below, and the UI bundle under',
  'usr/lib/weave-gitops/dist contains the npm packages and the font listed below. Each entry',
  'gives the component, its license and the license and notice texts it ships with.',
  '',
]
for (const e of entries) {
  out.push(rule, `${e.kind}: ${e.name}`, `Version: ${e.version}`, `License: ${e.license}`, `Package URL: ${e.purl}`)
  if (e.note) {
    out.push(`Note: ${e.note}`)
  }
  for (const t of e.texts) {
    out.push(thin, `${t.file}:`, '', t.text.trimEnd())
  }
  for (const n of e.notices) {
    out.push(thin, `${n.file}:`, '', n.text.trimEnd())
  }
  out.push('')
}
const notices = out.join('\n') + '\n'
if (/ProximaNova|Mark Simonson/.test(notices)) {
  die('notices name the Proxima Nova font')
}
fs.writeFileSync(args['out-notices'], notices)

// ---------------------------------------------------------------- SOURCE.md

const policy = goDeps.find(d => d.path === 'github.com/weaveworks/policy-agent/api')
if (!policy) {
  die('github.com/weaveworks/policy-agent/api is no longer linked; rewrite SOURCE.md section (d)')
}
const policyKey = `${policy.path}@${policy.version}`
if (!sources.go[policyKey]) {
  die(`no provenance entry for ${policyKey}`)
}

const src = [
  `# Corresponding source for weave-gitops ${args.version}`,
  '',
  'The gitops-server executable and the UI in this package contain Covered Software under the',
  'Mozilla Public License, version 2.0 (MPL-2.0). As section 3.2 of that license requires, this',
  'file tells you how to obtain the Source Code Form of that Covered Software. The license text is',
  'in LICENSE, next to this file.',
  '',
  '## (a) Upstream source',
  '',
  `weave-gitops v${args.version}, commit ${args.commit}:`,
  '',
  `https://github.com/weaveworks/weave-gitops/archive/${args.commit}.tar.gz`,
  '',
  '## (b) Modifications made for this build',
  '',
  'source/dhi-modifications.diff is a unified diff of every source file this build changed, generated',
  'from pristine copies of the files in (a) against the tree that was compiled. Extract the archive',
  'from (a), change into its top-level directory and run `patch -p1 < dhi-modifications.diff` to',
  'obtain exactly the source that was compiled. source/patches/ holds the patch applied to the UI',
  'sources, and source/yarn-bumps.json the npm version manifest that produced the package.json and',
  'yarn.lock changes; the go.mod and go.sum changes come from Go module version updates.',
  '',
  '## (c) MPL-2.0 Go modules linked into gitops-server',
  '',
  'These modules are used unmodified. The Source Code Form of each is the module zip at the URL',
  'given; `go mod download -json <module>@<version>` verifies that zip against the listed hash.',
  '',
  '| Module | Version | go.sum hash | Source |',
  '| --- | --- | --- | --- |',
  ...mplModules.map(d => `| ${d.path} | ${d.version} | ${d.sum} | ` +
    `https://proxy.golang.org/${escapeModule(d.path)}/@v/${d.version}.zip |`),
  '',
  `## (d) ${policy.path} license provenance`,
  '',
  sources.go[policyKey].note,
  '',
  `Module source: https://proxy.golang.org/${escapeModule(policy.path)}/@v/${policy.version}.zip`,
  '',
]
const sourceMd = src.join('\n')
for (const want of [args.commit, '9129992f685423be80e99cde19868f1c21bbcd01', ...mplModules.map(d => d.path)]) {
  if (!sourceMd.includes(want)) {
    die(`SOURCE.md does not name ${want}`)
  }
}
fs.writeFileSync(args['out-source'], sourceMd)

console.log(`notices: ${goDeps.length} Go modules, ${inventory.packages.length} npm packages, 1 font; ` +
  `MPL-2.0 modules ${mplModules.map(d => d.path).join(', ')}; licenses ${[...allIds].sort().join(' AND ')}`)
