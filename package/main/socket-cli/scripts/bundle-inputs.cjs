const { createHash } = require('node:crypto')
const fs = require('node:fs')
const { createRequire } = require('node:module')
const path = require('node:path')

// Socket lib 3.2.0 ships these dependencies as opaque esbuild bundles.
// Resolve them from the CLI lockfile so their transitive pins and SBOM apply.
const libInputs = {
  cacache: 'c24350aa33bed439730a447d8d2145bf583305aeb498f989f17f6f8b7ef8b953',
  libnpmpack: '63cb2904e78d488c6c77e300b964502bc9e1fb7eebb544ed3fb457a5d4b1639a',
  'make-fetch-happen': 'fd8bdc241dd460124e597547f0afce13223fe840808a4cea37a82f576c4b1d8b',
  pacote: '0b061365531792dc4e206fc1d64784757e68d14cc4ab620a3469006fd302b045',
}
const sdkDigest = 'd17b7f4168e4195fb2e59397cd2120b981632d992a56dcc88961f00e942c1e4c'

function readAuditedInput(file, digest) {
  const contents = fs.readFileSync(file)
  if (createHash('sha256').update(contents).digest('hex') !== digest) {
    throw new Error(`Socket prebundle changed; re-audit ${file}`)
  }
  return contents.toString('utf8')
}

function replaceOnce(source, old, replacement) {
  const parts = source.split(old)
  if (parts.length !== 2) throw new Error(`expected exactly one Socket build marker: ${old}`)
  return parts.join(replacement)
}

function bundleInputs(lockfileRoot) {
  const resolveFromLockfile = createRequire(path.join(lockfileRoot, 'package.json')).resolve
  return {
    name: 'dhi-socket-cli-bundle-inputs',
    setup(build) {
      build.onResolve({ filter: /^glob$/ }, args =>
        build.resolve('glob/raw', {
          importer: args.importer,
          resolveDir: args.resolveDir,
          kind: args.kind,
          namespace: args.namespace,
        }),
      )

      build.onResolve({ filter: /^tar$/ }, args => {
        if (!/\/node_modules\/pacote\/lib\//.test(args.importer)) return
        // Use the unbundled server entry so SPDX can account for its inputs.
        return build.resolve('tar/raw', {
          importer: args.importer,
          resolveDir: args.resolveDir,
          kind: args.kind,
          namespace: args.namespace,
        })
      })

      build.onLoad({ filter: /\/@socketsecurity\/lib\/dist\/external\/(cacache|libnpmpack|make-fetch-happen|pacote)\.js$/ }, args => {
        const name = path.basename(args.path, '.js')
        readAuditedInput(args.path, libInputs[name])
        return { contents: `module.exports = require(${JSON.stringify(name)});`, resolveDir: lockfileRoot, loader: 'js' }
      })

      build.onLoad({ filter: /\/@socketsecurity\/sdk\/dist\/index\.js$/ }, args => {
        const source = readAuditedInput(args.path, sdkDigest)
        // The SDK embeds lib's cacache as one complete CommonJS module.
        // Keep its callers and the SDK API unchanged.
        const start = '// @socketsecurity/lib/dist/external/cacache.js\n'
        const end = '// @socketsecurity/lib/dist/cacache.js\n'
        const startParts = source.split(start)
        if (startParts.length !== 2) throw new Error('SDK cacache start marker changed')
        const endParts = startParts[1].split(end)
        if (endParts.length !== 2) throw new Error('SDK cacache end marker changed')
        const cacache = JSON.stringify(resolveFromLockfile('cacache'))
        const contents = startParts[0] +
          `var require_cacache = () => require(${cacache});\n\n` + end + endParts[1]
        return { contents, resolveDir: path.dirname(args.path), loader: 'js' }
      })
    },
  }
}

module.exports = bundleInputs

if (require.main === module) {
  const config = 'packages/cli/.config/esbuild.cli.build.mjs'
  let source = fs.readFileSync(config, 'utf8')
  source = replaceOnce(source, 'bundle: true,', 'bundle: true,\n  metafile: true,')
  source = replaceOnce(source, '  plugins: [', '  plugins: [\n    dhiBundleInputs(socketCliRoot),')
  source = replaceOnce(source, '      if (result.outputFiles', [
    '      writeFileSync("build/esbuild-meta.json", JSON.stringify(result.metafile))',
    '      if (result.outputFiles',
  ].join('\n'))
  fs.writeFileSync(config, `import dhiBundleInputs from ${JSON.stringify(__filename)}\n${source}`)
}
