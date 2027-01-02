const assert = require('node:assert/strict')
const { execFileSync } = require('node:child_process')
const fs = require('node:fs')
const { createRequire } = require('node:module')
const os = require('node:os')
const path = require('node:path')
const { fileURLToPath, pathToFileURL } = require('node:url')

async function main() {
  const only = process.argv[2] === '--minimatch-only'
  const root = path.resolve(process.argv[only ? 3 : 2])
  const mmRoot = only ? root : path.join(root, 'node_modules/minimatch')
  for (const mod of [require(path.join(mmRoot, 'dist/commonjs/index.js')),
    await import(pathToFileURL(path.join(mmRoot, 'dist/esm/index.js')).href)]) {
    const { Minimatch, minimatch, makeRe, AST } = mod
    assert.equal(typeof makeRe, 'function')
    assert.equal(typeof AST.fromGlob, 'function')
    assert(makeRe('*.js').test('test.js'))
    const pattern = Array(30).fill('**/../a/b').join('/')
    const start = Date.now()
    const bounded = new Minimatch(pattern, { optimizationLevel: 2, braceExpandMax: 64 })
    assert.equal(bounded.set.length, 64)
    assert(Date.now() - start < 5000, 'pattern compilation exceeded its budget')
    const normal = new Minimatch('**/../a/b/**/../c/d', { optimizationLevel: 2 })
    assert.equal(normal.set.length, 4)
    assert(normal.match('../a/b/../c/d'))
    assert(normal.match('x/a/b/y/c/d'))
    const large = new Minimatch('{x,*}/{0..999}', { optimizationLevel: 2 })
    assert.equal(large.set.length, 2000)
    assert(large.match('y/999'))
    assert(!large.match('.y/5'))
    assert(minimatch('src/a.js', '**/*.@(js|ts)'))
  }
  if (!only) {
    const semver = require(path.join(root, 'node_modules/semver'))
    const version = require(path.join(mmRoot, 'package.json')).version
    assert(semver.satisfies(version, '^10.2.5'), 'backport must satisfy npm dependency range')

    const requireFromNpm = createRequire(path.join(root, 'package.json'))
    const globRoot = path.join(root, 'node_modules/glob')
    assert.equal(requireFromNpm('glob/package.json').version, '15.0.21')
    const cjsEntry = requireFromNpm.resolve('glob')
    const esmEntry = execFileSync(process.execPath, [
      '--input-type=module', '-e', "console.log(import.meta.resolve('glob'))",
    ], { cwd: root, encoding: 'utf8' }).trim()
    assert.equal(cjsEntry, path.join(globRoot, 'dist/commonjs/index.js'))
    assert.equal(fileURLToPath(esmEntry), path.join(globRoot, 'dist/esm/index.js'))
    const nestedMinimatch = path.join(globRoot, 'node_modules/minimatch')
    for (const entry of [cjsEntry, fileURLToPath(esmEntry)]) {
      const requireFromGlob = createRequire(entry)
      assert.equal(requireFromGlob.resolve('minimatch/package.json'), path.join(nestedMinimatch, 'package.json'))
      assert.equal(requireFromGlob('minimatch/package.json').version, '11.0.33')
      assert.equal(requireFromGlob.resolve('path-scurry/package.json'), path.join(globRoot, 'node_modules/path-scurry/package.json'))
      assert.equal(requireFromGlob('path-scurry/package.json').version, '4.1.8')
      const requireFromMinimatch = createRequire(requireFromGlob.resolve('minimatch/package.json'))
      for (const [name, version] of [['brace-expansion', '5.1.6'], ['@isaacs/nonrecursive-glob-match', '1.1.15']]) {
        const manifest = path.join(nestedMinimatch, 'node_modules', name, 'package.json')
        assert.equal(requireFromMinimatch.resolve(`${name}/package.json`), manifest)
        assert.equal(require(manifest).version, version)
      }
    }
    for (const dir of [globRoot, nestedMinimatch]) {
      for (const format of ['commonjs', 'esm']) {
        const bundle = path.join(dir, 'dist', format, 'index.min.js')
        assert(!fs.existsSync(bundle), `unexpected bundle: ${bundle}`)
        assert(!fs.existsSync(bundle + '.map'), `unexpected source map: ${bundle}.map`)
      }
    }

    const cwd = fs.mkdtempSync(path.join(os.tmpdir(), 'npm-glob-abort-'))
    function tree(dir, depth) {
      fs.mkdirSync(dir, { recursive: true }); fs.writeFileSync(path.join(dir, 'file'), '')
      if (depth) for (const name of ['a', 'b']) tree(path.join(dir, name), depth - 1)
    }
    tree(cwd, 5)
    try {
      for (const g of [requireFromNpm('glob'), await import(esmEntry)]) {
        assert.deepEqual(await g.glob('file', { cwd }), ['file'])
        const syncMatches = g.globSync('file', { cwd, withFileTypes: true, dot: true })
        assert.deepEqual(syncMatches.map(entry => entry.name), ['file'])
        assert(syncMatches[0].isFile())
        // glob 15 removed the stream API (globStream, globStreamSync); cover its promise and async iterator paths.
        for (const mode of ['glob', 'iterate']) {
          const ac = new AbortController(); const reason = new Error('regression-abort'); let reads = 0
          const count = () => { if (++reads === 1) ac.abort(reason) }
          const counted = { ...fs,
            readdir: (...args) => { count(); return fs.readdir(...args) },
            readdirSync: (...args) => { count(); return fs.readdirSync(...args) },
          }
          const opts = { cwd, signal: ac.signal, fs: counted }
          await assert.rejects(async () => {
            if (mode === 'glob') await g.glob('**', opts)
            else for await (const entry of g.iterate('**', opts)) { void entry }
          }, error => error === reason)
          const atReject = reads
          await new Promise(resolve => setTimeout(resolve, 150))
          assert.equal(atReject, 1, mode + ' read beyond cancellation')
          assert.equal(reads, atReject, mode + ' continued after rejection')
        }
      }
    } finally { fs.rmSync(cwd, { recursive: true, force: true }) }
  }
  console.log('PATTERN_REGRESSIONS_OK')
}
main().catch(error => { console.error(error); process.exitCode = 1 })
