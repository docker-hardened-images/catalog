const fs = require('node:fs')
const path = require('node:path')

function useRawExports(root) {
  const manifestPath = path.join(root, 'package.json')
  const manifest = JSON.parse(fs.readFileSync(manifestPath, 'utf8'))
  const raw = manifest.exports['./raw']
  for (const { default: entry } of Object.values(raw)) {
    fs.accessSync(path.join(root, entry))
  }
  const { import: esm, require: cjs, ...otherConditions } = raw
  // Keep the format-specific defaults ahead of module-sync, which can match require() first.
  manifest.exports['.'] = { import: esm, require: cjs, ...otherConditions }
  manifest.main = cjs.default
  manifest.module = esm.default

  for (const format of ['commonjs', 'esm']) {
    const bundle = path.join(root, 'dist', format, 'index.min.js')
    fs.unlinkSync(bundle)
    fs.unlinkSync(bundle + '.map')
  }
  fs.writeFileSync(manifestPath, JSON.stringify(manifest, null, 2) + '\n')
}

const globRoot = process.argv[2]
useRawExports(globRoot)
useRawExports(path.join(globRoot, 'node_modules/minimatch'))
