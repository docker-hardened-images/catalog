import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { promisify } from 'node:util';

const root = process.cwd();
const markdown = path.join(root, 'packages/superset-ui-core/src/components/SafeMarkdown/SafeMarkdown.tsx');
const requireFromRoot = createRequire(path.join(root, 'package.json'));

function packageVersion(entry, name) {
  for (let dir = path.dirname(entry); dir !== path.dirname(dir); dir = path.dirname(dir)) {
    try {
      const pkg = JSON.parse(readFileSync(path.join(dir, 'package.json'), 'utf8'));
      if (pkg.name === name) return pkg.version;
    } catch (error) {
      if (error.code !== 'ENOENT') throw error;
    }
  }
  throw new Error(`Could not find ${name} package metadata for ${entry}`);
}

async function verify(resolve, label) {
  const rehype = await resolve(markdown, 'rehype-raw');
  const hast = await resolve(rehype, 'hast-util-raw');
  const parser = await resolve(hast, 'parse5');
  const hastVersion = packageVersion(hast, 'hast-util-raw');
  const parserVersion = packageVersion(parser, 'parse5');
  console.log(`${label}: rehype-raw → hast-util-raw@${hastVersion} → parse5@${parserVersion} (${path.relative(root, parser)})`);
  assert.equal(hastVersion, '9.2.2');
  assert.equal(parserVersion, '8.1.1');
}

if (process.argv.includes('--mode=production')) {
  const webpack = requireFromRoot('webpack');
  const config = requireFromRoot('./webpack.config.js');
  const compiler = webpack({ ...config, mode: 'production' });
  try {
    const resolver = compiler.resolverFactory.get('normal', { dependencyType: 'esm' });
    const resolve = promisify(resolver.resolve.bind(resolver));
    await verify((issuer, name) => resolve({ issuer }, path.dirname(issuer), name, {}), 'Webpack production');
  } finally {
    await promisify(compiler.close.bind(compiler))();
  }
} else {
  await verify(
    (issuer, name) => fileURLToPath(import.meta.resolve(name, pathToFileURL(issuer).href)),
    'UI SBOM production tree',
  );
}
