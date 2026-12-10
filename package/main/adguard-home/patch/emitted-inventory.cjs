'use strict';

// Runs upstream's production webpack compile (webpack.prod.js, as `npm run
// build-prod` does) and writes the npm packages whose code or assets end up in
// an emitted chunk, one "name@version<TAB>node_modules path" line per package,
// sorted. Usage, from client_v2 with BUILD_ENV=prod:
//
//   node emitted-inventory.cjs <inventory-out> <babel-helpers-out>
//
// <babel-helpers-out> receives "used", "unused" or "unknown": whether the
// shipped Babel config inlines any helper into the shipped sources.

const fs = require('node:fs');
const path = require('node:path');

const [inventoryOut, helpersOut] = process.argv.slice(2);
if (!inventoryOut || !helpersOut) {
    console.error('usage: node emitted-inventory.cjs <inventory-out> <babel-helpers-out>');
    process.exit(2);
}
if (process.env.BUILD_ENV !== 'prod') {
    console.error('BUILD_ENV must be prod');
    process.exit(2);
}

const root = process.cwd();
const marker = `${path.sep}node_modules${path.sep}`;

function packageRoot(resource) {
    const idx = resource.lastIndexOf(marker);
    if (idx < 0) {
        return null;
    }
    const rest = resource.slice(idx + marker.length).split(path.sep);
    const depth = rest[0].startsWith('@') ? 2 : 1;
    return resource.slice(0, idx + marker.length) + rest.slice(0, depth).join(path.sep);
}

function collect(modules, emitted, sources) {
    for (const m of modules || []) {
        if (m.modules) {
            collect(m.modules, emitted, sources);
        }
        const resource = m.nameForCondition;
        if (!resource || !path.isAbsolute(resource)) {
            continue;
        }
        const pkgRoot = packageRoot(resource);
        if (pkgRoot) {
            emitted.add(pkgRoot);
        } else if (/\.tsx?$/.test(resource) && resource.startsWith(root + path.sep)) {
            sources.add(resource);
        }
    }
}

async function main() {
    const webpack = require('webpack');
    const babel = require('@babel/core');
    const config = (await import(path.join(root, 'webpack.prod.js'))).default;

    const stats = await new Promise((resolve, reject) => {
        webpack(config).run((err, result) => (err ? reject(err) : resolve(result)));
    });
    if (stats.hasErrors()) {
        console.error(stats.toString({ all: false, errors: true }));
        process.exit(1);
    }

    const json = stats.toJson({
        all: false,
        modules: true,
        nestedModules: true,
        chunkModules: false,
        orphanModules: false,
        ids: true,
        moduleAssets: true,
    });

    const emittedModules = json.modules.filter((m) => !m.orphan && (m.chunks || []).length > 0);
    const emitted = new Set();
    const sources = new Set();
    collect(emittedModules, emitted, sources);

    const lines = [];
    for (const pkgRoot of emitted) {
        const manifest = JSON.parse(fs.readFileSync(path.join(pkgRoot, 'package.json'), 'utf8'));
        if (!manifest.name || !manifest.version) {
            throw new Error(`no name/version in ${pkgRoot}/package.json`);
        }
        lines.push(`${manifest.name}@${manifest.version}\t${path.relative(root, pkgRoot)}`);
    }
    lines.sort();
    if (lines.length === 0) {
        throw new Error('no npm package reached an emitted chunk');
    }
    fs.writeFileSync(inventoryOut, lines.join('\n') + '\n');

    // Babel asks file.get('helperGenerator') before it inlines a helper, so a
    // generator that records the name and returns nothing observes every
    // injection without changing the output. If another plugin installs its
    // own generator, the answer is "unknown".
    const usedHelpers = new Set();
    let decided = sources.size > 0;
    const recordHelpers = () => ({
        pre(file) {
            if (file.get('helperGenerator')) {
                decided = false;
            }
            file.set('helperGenerator', (name) => {
                usedHelpers.add(name);
                return undefined;
            });
        },
    });
    for (const file of sources) {
        await babel.transformFileAsync(file, {
            cwd: root,
            configFile: path.join(root, 'babel.config.cjs'),
            caller: {
                name: 'babel-loader',
                target: 'web',
                supportsStaticESM: true,
                supportsDynamicImport: true,
                supportsTopLevelAwait: true,
            },
            plugins: [recordHelpers],
            code: false,
            ast: false,
        });
    }
    let helpers = 'unknown';
    if (decided) {
        helpers = usedHelpers.size > 0 ? 'used' : 'unused';
    }
    fs.writeFileSync(helpersOut, helpers + '\n');

    console.log(
        `emitted npm packages: ${lines.length}; shipped sources: ${sources.size}; ` +
            `babel helpers: ${helpers} [${[...usedHelpers].sort().join(' ')}]`,
    );
}

main().catch((err) => {
    console.error(err);
    process.exit(1);
});
