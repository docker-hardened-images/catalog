#!/usr/bin/env node
// Bundle inventory and notices for the Deck frontend.
//
// Runs in the Prow checkout after `_bin/ts-rollup` has written every bundle
// listed in --packages. For each entry it bundles the tsc output again with
// upstream's rollup.config.js through rollup's JavaScript API and fails unless
// the code equals the intermediate bundle ts-rollup wrote, so the module graph
// read here is the graph of the shipped bundle. Every module that renders code
// is then classified:
//
//   - tsc output under _output/js/            Prow's own TypeScript
//   - \0commonjsHelpers.js                    glue emitted by @rollup/plugin-commonjs
//   - <root>/node_modules/<name>/...          an npm package root
//
// Anything else is fatal. Each npm root becomes one name@version row, which
// must match the root's package.json and a yarn.lock entry. The script then:
//
//   1. stages each root's package.json and license files below --stage-dir,
//      for sbom@v1 to catalog, so the SBOM lists exactly the bundled set;
//   2. copies each root's license files below --notices-dir/<name>@<version>/,
//      adds the zlib grant carried by pako's rendered lib/zlib modules, and
//      writes NOTICES.frontend, including the prettify.css adaptation note;
//   3. derives each package's license terms from its license files and checks
//      them against the package.json declaration; writes their union, one SPDX
//      ID per line, to --notices-dir/LICENSES;
//   4. writes --out-json, the inventory the reconcile step and tests read.
//
// usage:
//   node frontend-inventory.cjs --packages <.ts-packages> --static-map <static-map> \
//     --lock <yarn.lock> --prettify-css <file> --stage-dir <dir> --notices-dir <dir> --out-json <file>

'use strict'

const fs = require('node:fs')
const path = require('node:path')

function die(msg) {
  console.error(`frontend-inventory: ${msg}`)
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
  for (const key of ['packages', 'static-map', 'lock', 'prettify-css', 'stage-dir', 'notices-dir', 'out-json']) {
    if (!out[key]) {
      die(`missing --${key}`)
    }
  }
  return out
}

const args = parseArgs(process.argv.slice(2))
const root = process.cwd()
const jsOutputDir = path.join(root, '_output/js')
const projectRequire = require('node:module').createRequire(path.join(root, 'package.json'))
const rollup = projectRequire('rollup')
const loadConfigFile = projectRequire('rollup/dist/loadConfigFile')

// ----------------------------------------------------------- .ts-packages

// The file is a flat YAML list of {dir, entrypoint, dst}; any other shape is fatal.
function readPackages(file) {
  const out = []
  for (const raw of fs.readFileSync(file, 'utf8').split('\n')) {
    const line = raw.trimEnd()
    if (line === '' || line === 'packages:') {
      continue
    }
    const m = line.match(/^(- |  )(dir|entrypoint|dst): (\S+)$/)
    if (!m) {
      die(`unexpected line in ${file}: ${JSON.stringify(line)}`)
    }
    if (m[1] === '- ') {
      out.push({})
    }
    const cur = out[out.length - 1]
    if (!cur || cur[m[2]] !== undefined) {
      die(`malformed entry in ${file} near ${JSON.stringify(line)}`)
    }
    cur[m[2]] = m[3]
  }
  for (const p of out) {
    if (!p.dir || !p.entrypoint || !p.dst) {
      die(`incomplete entry in ${file}: ${JSON.stringify(p)}`)
    }
  }
  if (out.length === 0) {
    die(`${file} lists no packages`)
  }
  return out
}

// gather-static.sh's map: one "/<source dir>/-><payload dir>" per line.
function readStaticMap(file) {
  const out = []
  for (const line of fs.readFileSync(file, 'utf8').split('\n')) {
    if (line === '') {
      continue
    }
    const m = line.match(/^\/(\S+\/)->(\S+)$/)
    if (!m) {
      die(`unexpected line in ${file}: ${JSON.stringify(line)}`)
    }
    out.push({src: m[1], dst: m[2]})
  }
  return out
}

function payloadPath(map, file) {
  const m = map.find(e => file.startsWith(e.src))
  if (!m) {
    die(`${file} is outside every static-map source`)
  }
  return m.dst + '/' + file.slice(m.src.length)
}

// -------------------------------------------------------------- yarn.lock

// Yarn classic: unindented key lines ending in ':', then an indented version line.
function readLock(file) {
  const versions = new Map()
  let names = null
  for (const line of fs.readFileSync(file, 'utf8').split('\n')) {
    if (line === '' || line.startsWith('#')) {
      names = null
      continue
    }
    if (!line.startsWith(' ')) {
      if (!line.endsWith(':')) {
        die(`unexpected yarn.lock line: ${JSON.stringify(line)}`)
      }
      names = new Set(line.slice(0, -1).split(', ').map(k => {
        const key = k.replace(/^"|"$/g, '')
        return key.slice(0, key.lastIndexOf('@'))
      }))
      continue
    }
    const m = line.match(/^ {2}version "([^"]+)"$/)
    if (m && names) {
      for (const n of names) {
        if (!versions.has(n)) {
          versions.set(n, new Set())
        }
        versions.get(n).add(m[1])
      }
    }
  }
  if (versions.size === 0) {
    die(`${file} has no entries`)
  }
  return versions
}

// --------------------------------------------------------------- licenses

const licenseFileRe = /^(LICEN[CS]E|COPYING)([.-].*)?$/i
const zlibGrant = 'Permission is granted to anyone to use this software for any purpose'

function licenseFamily(text, file) {
  if (text.includes('Apache License')) {
    return 'Apache-2.0'
  }
  if (text.includes('Permission is hereby granted, free of charge')) {
    return 'MIT'
  }
  if (text.includes('Permission to use, copy, modify, and/or distribute')) {
    return 'ISC'
  }
  if (text.includes('Redistribution and use') && /Neither the name/i.test(text)) {
    return 'BSD-3-Clause'
  }
  if (text.includes('Redistribution and use')) {
    return 'BSD-2-Clause'
  }
  if (text.includes(zlibGrant)) {
    return 'Zlib'
  }
  die(`license outside the allowlist: ${file}`)
}

// The contiguous // comment block holding the zlib grant, without comment markers.
function zlibNotice(file) {
  const lines = fs.readFileSync(file, 'utf8').split('\n')
  const at = lines.findIndex(l => l.includes(zlibGrant))
  if (at < 0) {
    return null
  }
  let start = at
  while (start > 0 && lines[start - 1].startsWith('//')) {
    start--
  }
  let end = at
  while (end + 1 < lines.length && lines[end + 1].startsWith('//')) {
    end++
  }
  return lines.slice(start, end + 1).map(l => l.replace(/^\/\/ ?/, '')).join('\n').trim() + '\n'
}

// Declared terms of a package.json license field. "BSD" names no SPDX license, so it stands for
// whichever BSD text the package's license file carries.
function declaredTerms(pkg, families, key) {
  if (typeof pkg.license !== 'string' || pkg.license === '') {
    die(`${key} declares no license string`)
  }
  const tokens = pkg.license.replace(/[()]/g, ' ').split(/\s+/).filter(t => t !== '' && t !== 'AND')
  if (tokens.includes('OR') || tokens.includes('WITH')) {
    die(`${key} declares ${pkg.license}; only AND expressions are handled`)
  }
  return tokens.map(t => {
    if (t !== 'BSD') {
      return t
    }
    const bsd = [...families].filter(f => f.startsWith('BSD-'))
    if (bsd.length !== 1) {
      die(`${key} declares BSD but its license files carry ${JSON.stringify([...families])}`)
    }
    return bsd[0]
  })
}

// ------------------------------------------------------------------ main

function stripId(id) {
  return id.replace(/^\0/, '').replace(/\?commonjs-[a-z-]+$/, '')
}

function npmRoot(file) {
  const marker = '/node_modules/'
  const idx = file.lastIndexOf(marker)
  const after = file.slice(idx + marker.length).split('/')
  const segs = after[0].startsWith('@') ? after.slice(0, 2) : after.slice(0, 1)
  if (segs.length === 0 || segs.some(s => s === '')) {
    die(`cannot resolve the package root of ${file}`)
  }
  return file.slice(0, idx + marker.length) + segs.join('/')
}

async function bundleModules(p) {
  const base = p.entrypoint.replace(/\.ts$/, '')
  const jsOut = path.join('_output/js', p.dir, `${base}.js`)
  const rollupOut = path.join('_output/js', p.dir, `${base}_bundle.js`)
  const shipped = path.normalize(path.join(p.dir, p.dst))
  for (const f of [jsOut, rollupOut, shipped]) {
    if (!fs.statSync(f, {throwIfNoEntry: false})?.isFile()) {
      die(`${f} is missing for ${p.dir}/${p.entrypoint}`)
    }
  }

  // rollup.config.js reads both variables when it loads; ts-rollup passes --preserveSymlinks.
  process.env.ROLLUP_ENTRYPOINT = jsOut
  process.env.ROLLUP_OUT_FILE = rollupOut
  const {options, warnings} = await loadConfigFile(path.join(root, 'rollup.config.js'), {preserveSymlinks: true})
  warnings.flush()
  if (options.length !== 1 || options[0].output.length !== 1) {
    die('rollup.config.js must define one input and one output')
  }
  const bundle = await rollup.rollup({...options[0], onwarn: () => {}})
  const {output} = await bundle.generate(options[0].output[0])
  await bundle.close()
  const chunks = output.filter(o => o.type === 'chunk')
  if (chunks.length !== 1 || output.length !== 1) {
    die(`${rollupOut}: expected one chunk, got ${output.length} outputs`)
  }
  if (chunks[0].code !== fs.readFileSync(rollupOut, 'utf8')) {
    die(`${rollupOut}: the inventory pass does not reproduce the bundle ts-rollup wrote`)
  }

  const npm = []
  let firstParty = 0
  let helpers = 0
  for (const [id, info] of Object.entries(chunks[0].modules)) {
    if (info.renderedLength === 0) {
      continue
    }
    const file = stripId(id)
    if (file.includes('/node_modules/')) {
      npm.push(file)
    } else if (file.startsWith(jsOutputDir + '/')) {
      firstParty++
    } else if (file === 'commonjsHelpers.js') {
      helpers++
    } else {
      die(`${shipped}: unclassified module ${JSON.stringify(id)}`)
    }
  }
  if (firstParty === 0) {
    die(`${shipped}: no first-party module rendered`)
  }
  return {shipped, npm, firstParty, helpers}
}

async function main() {
  const packages = readPackages(args.packages)
  const staticMap = readStaticMap(args['static-map'])
  const lock = readLock(args.lock)
  const stageDir = path.resolve(args['stage-dir'])
  const noticesDir = path.resolve(args['notices-dir'])

  const bundles = []
  const roots = new Map()
  for (const p of packages) {
    const b = await bundleModules(p)
    b.shipped = payloadPath(staticMap, b.shipped)
    const bundleRoots = new Set()
    for (const file of b.npm) {
      const r = npmRoot(file)
      bundleRoots.add(r)
      if (!roots.has(r)) {
        roots.set(r, {bundles: new Set(), files: new Set()})
      }
      roots.get(r).bundles.add(b.shipped)
      roots.get(r).files.add(file)
    }
    bundles.push({file: b.shipped, firstPartyModules: b.firstParty, commonjsHelpers: b.helpers,
      packageRoots: [...bundleRoots].map(r => path.relative(root, r)).sort()})
  }
  if (bundles.length !== packages.length) {
    die('bundle count differs from --packages')
  }

  const rows = new Map()
  for (const [abs, use] of [...roots.entries()].sort()) {
    const rel = path.relative(root, abs)
    const pkg = JSON.parse(fs.readFileSync(path.join(abs, 'package.json'), 'utf8'))
    if (!pkg.name || !pkg.version) {
      die(`${rel}/package.json has no name or version`)
    }
    const key = `${pkg.name}@${pkg.version}`
    if (!rel.endsWith(`node_modules/${pkg.name}`)) {
      die(`${key} is installed at ${rel}`)
    }
    if (!lock.get(pkg.name)?.has(pkg.version)) {
      die(`${key} has no yarn.lock entry`)
    }
    if (rows.has(key)) {
      die(`${key} is bundled from two roots`)
    }

    const licenseFiles = fs.readdirSync(abs).filter(f => licenseFileRe.test(f) && fs.statSync(path.join(abs, f)).isFile()).sort()
    if (licenseFiles.length === 0) {
      die(`${key} ships no license file`)
    }
    const families = new Set(licenseFiles.map(f => licenseFamily(fs.readFileSync(path.join(abs, f), 'utf8'), `${rel}/${f}`)))

    // Rendered files that carry the zlib grant contribute it as a separate notice.
    const grants = new Map()
    for (const f of [...use.files].sort()) {
      const n = zlibNotice(f)
      if (n !== null) {
        grants.set(n, (grants.get(n) || []).concat(path.relative(abs, f)))
      }
    }
    if (grants.size > 1) {
      die(`${key}: rendered files carry ${grants.size} different zlib notices`)
    }
    if (grants.size === 1) {
      families.add('Zlib')
    }

    const declared = declaredTerms(pkg, families, key)
    const missing = declared.filter(t => !families.has(t))
    const undeclared = [...families].filter(f => !declared.includes(f))
    if (missing.length || undeclared.length) {
      die(`${key} declares ${pkg.license}, its notices carry ${[...families].join(', ')}`)
    }

    fs.mkdirSync(path.join(stageDir, rel), {recursive: true})
    const dest = path.join(noticesDir, key)
    fs.mkdirSync(dest, {recursive: true})
    for (const f of ['package.json', ...licenseFiles]) {
      fs.copyFileSync(path.join(abs, f), path.join(stageDir, rel, f))
    }
    for (const f of licenseFiles) {
      fs.copyFileSync(path.join(abs, f), path.join(dest, f))
    }
    let zlibFiles = []
    if (grants.size === 1) {
      const [[text, files]] = [...grants.entries()]
      fs.writeFileSync(path.join(dest, 'ZLIB-NOTICE'), text)
      zlibFiles = files
    }

    rows.set(key, {
      name: pkg.name,
      version: pkg.version,
      declared: pkg.license,
      licenses: [...families].sort(),
      purl: `pkg:npm/${pkg.name.replace(/^@/, '%40')}@${pkg.version}`,
      root: rel,
      bundles: [...use.bundles].sort(),
      licenseFiles,
      zlibNoticeFrom: zlibFiles,
    })
  }

  // static/common/prettify.css is Prow source adapted from code-prettify's desert scheme.
  const css = fs.readFileSync(args['prettify-css'], 'utf8')
  if (!css.startsWith('/* google/code-prettify (https://github.com/google/code-prettify) */')) {
    die(`${args['prettify-css']} no longer names google/code-prettify`)
  }
  const prettify = [...rows.values()].find(r => r.name === 'code-prettify')
  if (!prettify) {
    die('code-prettify is not bundled, but prettify.css credits it')
  }

  const list = [...rows.values()].sort((a, b) => `${a.name}@${a.version}`.localeCompare(`${b.name}@${b.version}`))
  const union = [...new Set(list.flatMap(r => r.licenses))].sort()
  const text = [
    'Third-party code bundled into the Deck frontend (static/*_bundle.min.js and',
    'lenses/*/script_bundle.min.js), derived from the rollup module graph of each bundle.',
    'Each directory below holds the license files of one package, copied from the',
    'installed release yarn.lock pins.',
    '',
    ...list.flatMap(r => [
      `${r.name} ${r.version}`,
      `  license: ${r.licenses.join(' AND ')} (package.json: ${r.declared})`,
      `  notices: ${[...r.licenseFiles, ...(r.zlibNoticeFrom.length ? ['ZLIB-NOTICE'] : [])].map(f => `${r.name}@${r.version}/${f}`).join(', ')}`,
      ...(r.zlibNoticeFrom.length ? [`  ZLIB-NOTICE: the grant in ${r.zlibNoticeFrom.join(', ')}`] : []),
      `  bundles: ${r.bundles.join(', ')}`,
      '',
    ]),
    'static/common/prettify.css is part of Prow (Apache-2.0). It is adapted from the',
    `"desert" style of ${prettify.name} ${prettify.version} (Apache-2.0); see`,
    `${prettify.name}@${prettify.version}/${prettify.licenseFiles.join(', ')}.`,
    '',
  ].join('\n')
  fs.writeFileSync(path.join(noticesDir, 'NOTICES.frontend'), text)
  fs.writeFileSync(path.join(noticesDir, 'LICENSES'), union.join('\n') + '\n')
  fs.writeFileSync(args['out-json'], JSON.stringify({bundles, packages: list, licenses: union}, null, 2) + '\n')

  console.log(`bundles ${bundles.length}, npm packages ${list.length}: ${list.map(r => `${r.name}@${r.version}`).join(' ')}; licenses ${union.join(' ')}`)
}

main().catch(err => die(err.stack || String(err)))
