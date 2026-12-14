const { copyFileSync, mkdirSync, readFileSync } = require('node:fs');
const path = require('node:path');

const [statsFile, destination] = process.argv.slice(2);
const stats = JSON.parse(readFileSync(statsFile, 'utf8'));
const manifests = new Set();
const nodeModules = path.resolve('node_modules');

function collect(resource) {
  if (!resource) return;
  const relative = path.relative(nodeModules, resource);
  if (relative.startsWith('../') || path.isAbsolute(relative)) return;

  // Use the innermost installed package, preserving nested copies and scopes.
  const parts = relative.split('/');
  const start = parts.lastIndexOf('node_modules') + 1;
  const end = start + (parts[start]?.startsWith('@') ? 2 : 1);
  // Webpack's virtual grafana-public-path.js lives directly in node_modules.
  if (end >= parts.length) return;
  manifests.add(path.join('node_modules', ...parts.slice(0, end), 'package.json'));
}

function visitModules(modules) {
  for (const module of modules) {
    if (module.filteredModules || module.filteredChildren) {
      throw new Error('Webpack omitted modules from the frontend inventory');
    }
    collect(module.nameForCondition);
    visitModules(module.modules ?? module.children ?? []);
  }
}

function visitAssets(assets) {
  for (const asset of assets) {
    if (asset.filteredChildren) {
      throw new Error('Webpack omitted assets from the frontend inventory');
    }
    if (asset.info?.sourceFilename) {
      collect(path.resolve('src', asset.info.sourceFilename));
    }
    visitAssets(asset.children ?? []);
  }
}

function visitCompilation(compilation) {
  if (compilation.filteredAssets) {
    throw new Error('Webpack omitted assets from the frontend inventory');
  }
  for (const chunk of compilation.chunks ?? []) {
    if (!chunk.files?.length && !chunk.auxiliaryFiles?.length) continue;
    if (!Array.isArray(chunk.modules) || chunk.filteredModules) {
      throw new Error(`Missing complete module inventory for Webpack chunk ${chunk.id}`);
    }
    visitModules(chunk.modules);
  }
  visitAssets(compilation.assets ?? []);
  for (const child of compilation.children ?? []) visitCompilation(child);
}

if (!stats.chunks?.some((chunk) => chunk.files?.includes('module.js'))) {
  throw new Error('Webpack inventory is missing the plugin entry chunk');
}
visitCompilation(stats);
if (!manifests.size) throw new Error('No bundled npm manifests found');

for (const manifest of [...manifests].sort()) {
  const target = path.join(destination, manifest);
  mkdirSync(path.dirname(target), { recursive: true });
  copyFileSync(manifest, target);
}
console.log(`Staged ${manifests.size} npm manifests from emitted Webpack modules and assets`);
