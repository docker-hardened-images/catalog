const {readFileSync, realpathSync} = require('node:fs');
const {createRequire} = require('node:module');

const [npm, beforePath, afterPath, phase] = process.argv.slice(2);
const semver = createRequire(realpathSync(npm))('semver');
if (!['angular-19', 'strict'].includes(phase)) {
  throw new Error('Expected lock check phase angular-19 or strict');
}

function readLock(file) {
  const {packages, lockfileVersion} = JSON.parse(readFileSync(file, 'utf8'));
  if (![2, 3].includes(lockfileVersion) || !packages?.['']) {
    throw new Error(`${file}: expected an npm v2 or v3 lock with a root package`);
  }
  const entries = new Map();
  for (const [path, entry] of Object.entries(packages)) {
    if (path === '') {
      entries.set(path, {edges: dependencyEdges(entry, true)});
      continue;
    }
    const installedAs = path.match(/(?:^|\/)node_modules\/((?:@[^/]+\/)?[^/]+)$/)?.[1];
    const name = entry.name ?? installedAs; // npm aliases record the real name in .name
    if (!installedAs || !name || entry.link || !semver.valid(entry.version)) {
      throw new Error(`${file}: invalid or unsupported lock entry ${path}`);
    }
    entries.set(path, {name, version: entry.version, edges: dependencyEdges(entry)});
  }
  if (entries.size === 1) throw new Error(`${file}: empty package lock`);
  return entries;
}

function dependencyEdges(entry, root = false) {
  const edges = new Map();
  for (const name of Object.keys(entry.peerDependencies ?? {})) {
    edges.set(name, {peer: true, optional: entry.peerDependenciesMeta?.[name]?.optional === true});
  }
  for (const name of Object.keys({
    ...(root ? entry.devDependencies : {}),
    ...entry.dependencies,
  })) edges.set(name, {peer: false, optional: false});
  for (const name of Object.keys(entry.optionalDependencies ?? {})) {
    edges.set(name, {peer: false, optional: true});
  }
  return edges;
}

function parent(path) {
  const index = path.lastIndexOf('/node_modules/');
  return index < 0 ? '' : path.slice(0, index);
}

function resolveEdge(entries, from, name, {peer, optional}) {
  // Peers live alongside the consumer; ordinary dependencies can also be
  // installed inside it. Walk outward in npm's node_modules lookup order.
  for (let scope = peer ? parent(from) : from; ; scope = parent(scope)) {
    const path = `${scope ? `${scope}/` : ''}node_modules/${name}`;
    if (entries.has(path)) return path;
    if (!scope) break;
  }
  if (!optional) throw new Error(`Unresolved npm dependency: ${from || '<root>'} -> ${name}`);
}

// Exact exceptions for the coordinated Angular 19 migration only. The first
// two are build-tool pins; the last two are Babel's preset-env variants.
const allowed = new Map([
  ['node_modules/@angular-devkit/build-angular/node_modules/autoprefixer', ['autoprefixer', '10.4.22', '10.4.20']],
  ['node_modules/@angular-devkit/build-angular/node_modules/watchpack', ['watchpack', '2.4.4', '2.4.2']],
  ['node_modules/@babel/plugin-proposal-private-property-in-object',
    ['@babel/plugin-proposal-private-property-in-object', '7.21.11', '7.21.0-placeholder-for-preset-env.2']],
  ['node_modules/@babel/preset-modules', ['@babel/preset-modules', '0.1.6', '0.1.6-no-external-plugins']],
]);
const before = readLock(beforePath);
const after = readLock(afterPath);
const versions = new Map();
for (const [path, {name, version}] of before) {
  if (!path) continue;
  const key = `${name}@${semver.major(version)}`;
  const floor = versions.get(key);
  if (!floor || semver.lt(version, floor)) versions.set(key, version);
}

let failures = 0;
const reported = new Set();
function checkVersion(path, {name, version}, floor, edge = '') {
  if (!floor || !semver.lt(version, floor)) return;
  const key = JSON.stringify([path, floor, version]);
  if (reported.has(key)) return;
  reported.add(key);
  const exception = phase === 'angular-19' && allowed.get(path);
  if (exception && exception[0] === name && exception[1] === floor && exception[2] === version) {
    console.log(`Known Angular migration pin: ${path} ${floor} -> ${version}`);
  } else {
    console.error(`Unexpected npm downgrade${edge}: ${path} (${name}) ${floor} -> ${version}`);
    failures++;
  }
}

// Follow pairs of surviving dependency edges from the lock root and from
// consumers still in the same slot (even if their incoming edge changed).
// Pairing by the consumer's edge lets either endpoint move without letting
// the new resolution borrow its floor from an unrelated consumer.
const seen = new Set();
const pending = [['', '']];
for (const [path, entry] of before) {
  if (path && entry.name === after.get(path)?.name) pending.push([path, path]);
}
for (const [oldPath, newPath] of pending) {
  const key = JSON.stringify([oldPath, newPath]);
  if (seen.has(key)) continue;
  seen.add(key);
  const old = before.get(oldPath);
  const next = after.get(newPath);
  if (old.name !== next.name) continue;
  if (newPath) checkVersion(newPath, next, old.version, ` from ${oldPath}`);
  for (const [name, oldEdge] of old.edges) {
    const newEdge = next.edges.get(name);
    if (!newEdge) continue;
    const oldTarget = resolveEdge(before, oldPath, name, oldEdge);
    const newTarget = resolveEdge(after, newPath, name, newEdge);
    if (oldTarget !== undefined && newTarget !== undefined) pending.push([oldTarget, newTarget]);
  }
}

for (const [path, {name, version}] of after) {
  if (!path) continue;
  const prior = before.get(path);
  // The same physical slot gets its own floor. For relocated/new slots, use
  // the lowest previous version of that identity and major: parallel major
  // lines and older copies that already existed do not constitute downgrades.
  const floor = prior?.name === name
    ? prior.version
    : versions.get(`${name}@${semver.major(version)}`);
  checkVersion(path, {name, version}, floor);
}
if (failures) process.exitCode = 1;
else console.log(`npm lock downgrade check passed (${phase}): ${afterPath}`);
