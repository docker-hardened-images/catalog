const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const root = path.resolve(process.argv[2], 'node_modules');
assert(fs.statSync(root).isDirectory());
let removed = 0;
let bytes = 0;

function visit(directory) {
  for (const entry of fs.readdirSync(directory, { withFileTypes: true })) {
    const filename = path.join(directory, entry.name);
    if (entry.isDirectory()) {
      visit(filename);
      continue;
    }
    if (!entry.isFile() || !/\.(?:js|mjs|cjs)\.map$/.test(entry.name)) continue;
    const parts = path.relative(root, filename).split(path.sep);
    const start = parts.lastIndexOf('node_modules') + 1;
    const end = start + (parts[start].startsWith('@') ? 2 : 1);
    const manifest = path.join(root, ...parts.slice(0, end), 'package.json');
    if (!fs.existsSync(manifest)) continue;
    const component = JSON.parse(fs.readFileSync(manifest, 'utf8'));
    if (!component.license && !component.licenses) continue;
    const generated = filename.slice(0, -4);
    if (!fs.existsSync(generated) || !fs.lstatSync(generated).isFile()) continue;
    const source = fs.readFileSync(generated, 'utf8');
    const directive = source.match(/(^|\n)[\t ]*\/\/[#@][\t ]*sourceMappingURL=([^\r\n]+)(\r?\n)?$/);
    if (!directive || directive[2].trim() !== entry.name) continue;
    let map;
    try {
      map = JSON.parse(fs.readFileSync(filename, 'utf8'));
    } catch (error) {
      if (error instanceof SyntaxError) continue;
      throw error;
    }
    if (!map || map.version !== 3 || typeof map.mappings !== 'string' || !Array.isArray(map.sources)) continue;
    const keys = new Set(['version', 'file', 'sourceRoot', 'sources', 'sourcesContent', 'names', 'mappings', 'ignoreList', 'x_google_ignoreList']);
    if (Object.keys(map).some((key) => !keys.has(key))) continue;
    bytes += fs.statSync(filename).size;
    fs.unlinkSync(filename);
    assert(!fs.existsSync(filename));
    removed++;
  }
}

visit(root);
assert(removed > 0, 'expected external dependency JavaScript source maps');
console.log(JSON.stringify({ removedJavaScriptSourceMaps: removed, removedBytes: bytes }));
