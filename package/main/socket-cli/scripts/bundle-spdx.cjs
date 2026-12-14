#!/usr/bin/env node
// SPDX for the esbuild CLI bundle. Check the emitted code as well as the
// metafile: code inside an opaque prebundle is not a separate esbuild input.

const fs = require('node:fs')
const path = require('node:path')

const metaPath = process.argv[2]
const outPath = process.argv[3]
const version = process.argv[4]

if (!metaPath || !outPath || !version) {
  console.error('usage: bundle-spdx.cjs <meta.json> <out.json> <version>')
  process.exit(1)
}

const meta = JSON.parse(fs.readFileSync(metaPath, 'utf8'))
const buildDir = path.dirname(metaPath)
const esbuildCwd = path.resolve(buildDir, '..')
const cli = fs.readFileSync(path.join(buildDir, 'cli.js'), 'utf8')
const output = Object.entries(meta.outputs || {}).find(([file]) => path.basename(file) === 'cli.js')?.[1]
if (!output) throw new Error('missing cli.js in the esbuild metafile')
const inputs = Object.keys(output.inputs).filter(input => output.inputs[input].bytesInOutput > 0)
const found = new Map()

function add(name, ver) {
  if (!name || !ver) {
    return
  }
  if (name === 'socket-cli-monorepo' || name === '.pnpm') {
    return
  }
  if (ver === '0.0.0' || ver.startsWith('0.0.0-')) {
    return
  }
  found.set(`${name}@${ver}`, {name, version: ver})
}

add('socket', version)
add('@socketsecurity/cli', version)

function readPkg(dir) {
  const pkgPath = path.join(dir, 'package.json')
  if (!fs.existsSync(pkgPath)) {
    return null
  }
  try {
    const pkg = JSON.parse(fs.readFileSync(pkgPath, 'utf8'))
    if (!pkg.name || !pkg.version) {
      return null
    }
    return pkg
  } catch {
    return null
  }
}

for (const input of inputs) {
  if (/\/node_modules\/(?:glob|tar)\/dist\/[^/]+\/(?:server\/)?index\.min\.js$/.test(input)) {
    throw new Error(`unexpected prebundled entry: ${input}`)
  }
  if (!input.includes('node_modules')) {
    continue
  }
  const abs = path.isAbsolute(input) ? input : path.resolve(esbuildCwd, input)
  let dir = path.dirname(abs)
  for (let i = 0; i < 12; i++) {
    const inModules = dir.includes(`${path.sep}node_modules${path.sep}`) || dir.endsWith(`${path.sep}node_modules`)
    if (inModules) {
      const pkg = readPkg(dir)
      if (pkg) {
        add(pkg.name, pkg.version)
        break
      }
    }
    const parent = path.dirname(dir)
    if (parent === dir) {
      break
    }
    dir = parent
  }
}

const unbundledEntries = {
  glob: /\/node_modules\/glob\/dist\/(?:commonjs|esm)\/index\.js$/,
  tar: /\/node_modules\/tar\/dist\/(?:commonjs|esm)\/server\/index\.js$/,
}
for (const [name, entry] of Object.entries(unbundledEntries)) {
  if (!inputs.some(input => entry.test(input))) {
    throw new Error(`missing unbundled ${name} input in cli.js`)
  }
}
const auditedVersions = {
  cacache: '20.0.1',
  'make-fetch-happen': '15.0.6',
  libnpmpack: '9.0.9',
  pacote: '21.5.1',
  tar: '8.1.7',
  'ip-address': '10.7.4',
  sigstore: '4.1.1',
  glob: '14.0.6',
  minimatch: '11.0.10',
}
for (const [name, expected] of Object.entries(auditedVersions)) {
  const versions = [...found.values()].filter(pkg => pkg.name === name).map(pkg => pkg.version)
  if (versions.length !== 1 || versions[0] !== expected) {
    throw new Error(`expected ${name}@${expected} as an emitted input; observed versions: ${versions}`)
  }
}

const implementationMarkers = [
  { name: 'minimatch', text: 'throw new TypeError("invalid pattern")', input: /\/node_modules\/minimatch\/dist\/(?:commonjs|esm)\/assert-valid-pattern\.js$/, count: 0 },
  { name: 'glob', text: '"GlobWalker"', input: /\/node_modules\/glob\/dist\/(?:commonjs|esm)\/walker\.js$/, count: 0 },
]
const inputNames = new Set(inputs)
let input = ''
for (const line of cli.split('\n')) {
  if (line.startsWith('// ') && inputNames.has(line.slice(3))) input = line.slice(3)
  for (const marker of implementationMarkers) {
    if (!line.includes(marker.text)) continue
    if (!marker.input.test(input)) throw new Error(`unexpected embedded ${marker.name} in ${input}`)
    marker.count++
  }
}
for (const { name, count } of implementationMarkers) {
  if (count !== 1) throw new Error(`expected one shipped ${name} implementation; found ${count}`)
}

const hasLib = [...found.values()].some(pkg => pkg.name === '@socketsecurity/lib')
if (!hasLib) {
  console.error('bundled SBOM is missing @socketsecurity/lib')
  console.error(Object.keys(meta.inputs || {}).slice(0, 40).join('\n'))
  process.exit(1)
}
if (found.size < 8) {
  console.error(`bundled SBOM only found ${found.size} packages`)
  process.exit(1)
}

function spdxId(name, ver) {
  return `SPDXRef-${(name + '-' + ver).replace(/[^A-Za-z0-9.+-]/g, '-')}`
}

const packages = [...found.values()].sort((a, b) => (a.name + a.version).localeCompare(b.name + b.version))
const spdxPackages = []
const relationships = []
const seenIds = new Set()
for (const pkg of packages) {
  let id = spdxId(pkg.name, pkg.version)
  while (seenIds.has(id)) {
    id += '-dup'
  }
  seenIds.add(id)
  // braces is patched in-tree. 3.0.4 is not an npm release, so the component
  // is recorded as this package's DHI purl instead of pkg:npm/braces@<version>.
  const patchedBraces = pkg.name === 'braces'
  const license = pkg.name === 'socket' || pkg.name === '@socketsecurity/cli' ? 'MIT' : 'NOASSERTION'
  const componentVersion = patchedBraces ? version : pkg.version
  const componentPurl = patchedBraces
    ? `pkg:dhi/socket-cli@${version}`
    : `pkg:npm/${pkg.name}@${pkg.version}`
  spdxPackages.push({
    SPDXID: id,
    name: patchedBraces ? 'socket-cli' : pkg.name,
    versionInfo: componentVersion,
    downloadLocation: 'NOASSERTION',
    filesAnalyzed: false,
    licenseConcluded: 'NOASSERTION',
    licenseDeclared: license,
    externalRefs: [
      {
        referenceCategory: 'PACKAGE-MANAGER',
        referenceType: 'purl',
        referenceLocator: componentPurl,
      },
    ],
  })
  relationships.push({
    spdxElementId: 'SPDXRef-DOCUMENT',
    relatedSpdxElement: id,
    relationshipType: 'DESCRIBES',
  })
}
const doc = {
  spdxVersion: 'SPDX-2.3',
  dataLicense: 'CC0-1.0',
  SPDXID: 'SPDXRef-DOCUMENT',
  name: `SPDX document for socket-cli bundle ${version}`,
  documentNamespace: `https://dhi.docker.com/spdx/socket-cli-bundle-${version}`,
  creationInfo: {
    created: '1970-01-01T00:00:00Z',
    creators: ['Organization: Docker, Inc.', 'Tool: dhi/build'],
  },
  packages: spdxPackages,
  relationships,
}

fs.mkdirSync(path.dirname(outPath), {recursive: true})
fs.writeFileSync(outPath, JSON.stringify(doc) + '\n')
console.log(`wrote ${spdxPackages.length} bundled packages to ${outPath}`)
