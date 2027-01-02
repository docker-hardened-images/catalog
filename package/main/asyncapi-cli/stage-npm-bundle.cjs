'use strict';

const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const [root, bundle] = process.argv.slice(2);
const read = (file) => JSON.parse(fs.readFileSync(file, 'utf8'));
const lockPath = path.join(root, 'package-lock.json');
const lock = read(lockPath);
const key = 'node_modules/npm';
const npm = read(path.join(bundle, 'package.json'));
assert.equal(npm.name, 'npm');
assert.equal(npm.version, '11.21.2');
assert.equal(lock.packages[key].version, npm.version);
assert.deepEqual(read(path.join(root, key, 'package.json')), npm);

// Keep the upstream npm tarball's lock metadata as the base source. Only
// the two inBundle entries below differ from that upstream archive.
for (const [name, before, after] of [
  ['tar', '7.5.22', '7.5.24'],
  ['postcss-selector-parser', '7.1.6', '7.1.8'],
]) {
  const rel = `node_modules/${name}`;
  const entry = lock.packages[`${key}/${rel}`];
  const original = read(path.join(root, key, rel, 'package.json'));
  const replacement = read(path.join(bundle, rel, 'package.json'));
  assert.equal(original.name, name);
  assert.equal(original.version, before);
  assert.equal(replacement.name, name);
  assert.equal(replacement.version, after);
  assert.equal(entry.version, before);
  assert.equal(entry.inBundle, true);
  assert.ok(!entry.resolved && !entry.integrity, `${name}: unexpected independent lock source`);
  for (const [dep, range] of Object.entries(replacement.dependencies || {})) {
    const installed = read(path.join(bundle, 'node_modules', dep, 'package.json'));
    const semver = require(path.join(bundle, 'node_modules/semver'));
    assert.ok(semver.satisfies(installed.version, range), `${name}: ${dep}@${installed.version} does not match ${range}`);
  }
  for (const field of ['version', 'license', 'dependencies', 'engines']) {
    if (replacement[field] === undefined) {
      delete entry[field];
    } else {
      entry[field] = replacement[field];
    }
  }
}
fs.writeFileSync(lockPath, `${JSON.stringify(lock, null, 2)}\n`);
