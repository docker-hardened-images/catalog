const assert = require('node:assert/strict');
const { createHash } = require('node:crypto');
const { readFileSync, readdirSync } = require('node:fs');
const { join } = require('node:path');

// npm's node-html-parser@9.0.22 bundles domutils@4.1.2 and css-what@8.1.0.
// Verify the published bytes before emitting SPDX rows for the embedded code.
const bundles = {
  'dist/index.cjs': '622e7a54f6a997b97866105e364c97cd506003694ca06ca6f6f59eeefc6036fc',
  'dist/index.mjs': 'a5ff86d504b3dbd9b273fbb5ebba501c27c9974297d49c3359065f1752cbfa9a',
  'dist/index.umd.js': '1800cc5b1467212e7ca897ec60e8ee021bffe02eecf2ca50206cb5884909cc86',
};

const modules = process.argv[2];
const parsers = readdirSync(modules, { recursive: true, withFileTypes: true })
  .filter((entry) => entry.name === 'node-html-parser' && (entry.isDirectory() || entry.isSymbolicLink()))
  .map((entry) => join(entry.parentPath, entry.name));

assert.ok(parsers.includes(join(modules, 'node-html-parser')), 'Renovate must ship its direct node-html-parser dependency');

for (const parser of parsers) {
  const manifest = JSON.parse(readFileSync(join(parser, 'package.json'), 'utf8'));
  assert.equal(manifest.version, '9.0.22', `${parser}: unexpected parser version`);
  assert.equal(manifest.exports['.'].require.default, './dist/index.cjs');
  assert.equal(manifest.exports['.'].import.default, './dist/index.mjs');
  for (const [file, expected] of Object.entries(bundles)) {
    const path = join(parser, file);
    const actual = createHash('sha256').update(readFileSync(path)).digest('hex');
    assert.equal(actual, expected, `${path}: unexpected bundle; recheck embedded versions before updating SPDX`);
    console.log(`${path}: verified ${actual}`);
  }
}
