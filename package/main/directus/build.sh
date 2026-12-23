#!/bin/bash
# Shared build for the debian-13 and alpine-3.24 leaves. Expects, exported by the
# definition pipeline (frontend vars are not expanded inside this file):
#   SOURCE_DIR - parent of the directus checkout
#   TARGET_DIR - package root, the payload lands at usr/lib/nodejs/directus
#
# Mirrors upstream's Dockerfile.dhi: install the pnpm workspace, build every
# package, deploy the production tree of the "directus" package, then compile
# argon2 from source instead of shipping its prebuilt binary.
set -eux -o pipefail

: "${SOURCE_DIR:?SOURCE_DIR is required}"
: "${TARGET_DIR:?TARGET_DIR is required}"

cd "${SOURCE_DIR}/directus"

export CI=true
# plain output keeps the step log under BuildKit's 2 MiB clip
export NO_COLOR=1
export NODE_OPTIONS=--max-old-space-size=8192
# The pnpm store cache mount is shared by the debian and alpine builds. The
# content-addressable tarball store is libc-agnostic, but the side-effects
# cache is not, so it must not hand one leaf the other leaf's native addons.
export npm_config_side_effects_cache=false

# node-gyp builds argon2 and isolated-vm against the installed headers when
# the nodejs dev package ships them, instead of downloading a header tarball.
if [ -f /usr/include/node/node_api.h ]; then
  export npm_config_nodedir=/usr
fi
# isolated-vm and sqlite3 compile from source instead of fetching GitHub
# release prebuilds the shared builder egress cannot always reach; sqlite3
# ships its sqlite amalgamation in the npm tarball. sharp and snappy have no
# install script, so their npm prebuilt binaries are not affected.
export npm_config_build_from_source=true

# pnpm is the version the packageManager field of package.json pins.
# Debian's node-corepack activates that pin. Alpine installs the same pin
# with npm: the corepack apk depends on the nodejs virtual, so it cannot be
# installed beside the pinned nodejs-26 package.
if command -v corepack >/dev/null 2>&1; then
  corepack enable
  corepack prepare --activate
else
  pnpm_version="$(node -p 'require("./package.json").packageManager.split("@")[1].split("+")[0]')"
  npm install -g "pnpm@${pnpm_version}"
fi
pnpm --version

# pnpm deploy retains both libc flavours of platform bindings, so the leaf
# names its own libc, removes the other one below, and rejects any survivor.
# Node reports the glibc runtime version only on glibc; the build root has no
# /etc/alpine-release to test instead.
DHI_LIBC=$(node -p "process.report.getReport().header.glibcVersionRuntime ? 'glibc' : 'musl'")
export DHI_LIBC
PNPM_STORE_DIR="/root/.local/share/pnpm/store/${DHI_LIBC}-$(uname -m)"

# Manifest edits before the install. CVE pins land in the workspace overrides
# map below, or on the catalog line when the dependents use a catalog:
# specifier, which an override with a version selector does not match.
# tsdown and tsx move to the api devDependencies: upstream lists these build
# tools under dependencies although nothing in api/src imports
# them, so pnpm deploy --prod would ship them with a second rolldown and an
# esbuild binary. A frozen install refuses a manifest the lockfile does not
# reflect, so the lockfile is regenerated for these edits first.
node -e '
  const fs = require("node:fs");
  const wsFile = "pnpm-workspace.yaml";
  let ws = fs.readFileSync(wsFile, "utf8");
  const overrides = {
    "fast-uri@3": "3.1.9", // CVE-2026-75899, CVE-2026-75931, CVE-2026-75975, CVE-2026-76172, GHSA-qw65-cvwx-89v3, GHSA-58mr-gqgx-xq4g, GHSA-hrr3-gc8f-f4qj, CVE-2026-110095, CVE-2026-110180, CVE-2026-110306, CVE-2026-110725
    "axios": "1.20.0", // CVE-2026-101898, CVE-2026-101899, CVE-2026-101900, CVE-2026-101901, CVE-2026-101902, CVE-2026-101903, CVE-2026-101904, CVE-2026-101905, CVE-2026-101906, CVE-2026-101907, CVE-2026-101908, CVE-2026-101909
    "basic-ftp": "6.2.4", // CVE-2026-102990, CVE-2026-126345, CVE-2026-126346
    // fast-xml-parser stays at the 5.12.1 that the pinned upstream lockfile
    // resolves for both of its importers, so it needs no override here.
    "axios-cache-interceptor": "1.12.3", // typed against axios 1.19+, needed to compile update-check with axios 1.20
    "@types/node": "26.2.0", // pnpm deploy requires one peer graph; match the upstream catalog version
    "brace-expansion@5": "5.0.12", // CVE-2026-102276, CVE-2026-102277, CVE-2026-102278
    "ip-address@10": "10.7.4", // CVE-2026-101911, CVE-2026-101912, CVE-2026-111997
    "@simple-git/argv-parser": "2.0.1", // CVE-2026-102829
    "proxy-addr": "2.0.8", // CVE-2026-90711
    "sharp": "0.35.5", // GHSA-wq5f-xc86-pv6w
    "simple-git": "4.0.1", // CVE-2026-102828, CVE-2026-102826, CVE-2026-102827
    "source-map-js": "1.2.2", // CVE-2026-93749
    "@hono/node-server@1": "2.1.6", // CVE-2026-118663, CVE-2026-126210, CVE-2026-126343
    "hono@4": "4.13.16", // CVE-2026-126355, CVE-2026-126356, CVE-2026-126357, CVE-2026-126358, CVE-2026-126359
    "follow-redirects": "1.16.2", // CVE-2026-116689
    "joi": "18.3.1", // CVE-2026-118772
    // minimatch (10.x copies and the 11.x catalog copies) is pinned by
    // patch/pnpm-bumps.json, which the bump step checks against the workspace.
    "zod@4": "4.6.6", // CVE-2023-54404
    "undici@6": "6.29.1", // CVE-2026-109383, CVE-2026-109869, CVE-2026-109924, CVE-2026-109932, CVE-2026-87018
    "undici@7": "7.30.1", // CVE-2026-109383, CVE-2026-109829, CVE-2026-109869, CVE-2026-109841, CVE-2026-109924, CVE-2026-109932, CVE-2026-87018, CVE-2026-87029
    "@azure/msal-node": "7.1.0", // CVE-2026-109461
    "body-parser@1": "1.20.9", // CVE-2026-111181
    "body-parser@2": "2.4.0", // CVE-2026-111181
    // nodemailer stays at the catalog pin 10.1.7. GHSA-85x2-q946-cp5h,
    // GHSA-8c8m-p3m8-cjg8, and GHSA-m943-m63m-w62w are fixed in 10.1.4, so
    // pinning 10.1.4 would downgrade the published package.
  };
  const directusVersion = JSON.parse(fs.readFileSync("directus/package.json", "utf8")).version;
  if (typeof directusVersion !== "string" || directusVersion.length === 0) {
    throw new Error("directus/package.json has no version; cannot scope the @modelcontextprotocol/sdk pin");
  }
  // CVE-2026-104850 is fixed in 1.31.0. Directus 12.5.0 already depends on
  // 1.32.1, so forcing 1.31.0 would downgrade that line. 12.4.1 still resolves 1.30.0.
  if (directusVersion.startsWith("12.4.")) {
    overrides["@modelcontextprotocol/sdk"] = "1.31.0"; // CVE-2026-104850
  }
  const overrideLines = Object.entries(overrides)
    .map(([name, version]) => "  " + JSON.stringify(name) + ": " + JSON.stringify(version))
    .join("\n");
  const overrideAnchor = "\noverrides:\n";
  if (!ws.includes(overrideAnchor)) throw new Error("pnpm-workspace.yaml has no overrides map");
  ws = ws.replace(overrideAnchor, overrideAnchor + overrideLines + "\n");
  for (const [from, to, current, why] of [
    ["qs: 6.16.0", "qs: 6.16.1", "qs: 6.16.1", "CVE-2026-110816"],
    // knex fills its optional mysql2 peer from this catalog line, so the
    // lockfile re-resolve below moves those copies with the catalog pin.
    ["mysql2: 3.24.4", "mysql2: 3.25.0", "mysql2: 3.25.0", "CVE-2026-139877"],
  ]) {
    const line = "\n  " + from + "\n";
    const currentLine = "\n  " + current + "\n";
    if (ws.includes(line)) ws = ws.replace(line, "\n  " + to + "\n");
    else if (!ws.includes(currentLine)) throw new Error("catalog entry " + from + " or " + current + " not found, re-check the " + why + " pin");
  }
  const shellEmulator = "\nshellEmulator: true\n";
  if (!ws.includes(shellEmulator)) throw new Error("pnpm-workspace.yaml no longer enables shellEmulator");
  ws = ws.replace(shellEmulator, "\nshellEmulator: false\n");
  if (ws.includes("supportedArchitectures")) throw new Error("upstream now sets supportedArchitectures, re-check the libc selection");
  ws += "\ninjectWorkspacePackages: true\nsupportedArchitectures:\n  os:\n    - current\n  cpu:\n    - current\n  libc:\n    - " + process.env.DHI_LIBC + "\n";
  const apiFile = "api/package.json";
  const api = JSON.parse(fs.readFileSync(apiFile, "utf8"));
  for (const dep of ["tsdown", "tsx"]) {
    if (!(dep in api.dependencies)) throw new Error(dep + " is no longer an api dependency, drop this move");
    api.devDependencies[dep] = api.dependencies[dep];
    delete api.dependencies[dep];
  }
  fs.writeFileSync(apiFile, JSON.stringify(api, null, "\t") + "\n");
  // isolated-vm 7.0.1 does not compile under GCC 15 without <cstdint>; the
  // patch rides in through pnpm patchedDependencies (see patch/ for the why).
  fs.mkdirSync("patches", { recursive: true });
  // Each patch in patch/ is written under the package it applies to, with the
  // file its diff changes. The diff body starts at its first "--- a/" line.
  const vendored = [
    ["isolated-vm-cstdint.patch", "isolated-vm@7.0.1", "src/lib/timer.h"],
    ["node-gyp-tar8.patch", "node-gyp@12.4.0", "lib/install.js"],
    ["sqlite3-extract-sync.patch", "sqlite3@6.0.1", "deps/extract.js"],
  ];
  const patchedEntries = vendored.map(([file, pkg, target]) => {
    const patch = fs.readFileSync(process.env.SOURCE_DIR + "/patch/" + file, "utf8");
    const patchBody = patch.indexOf("--- a/");
    if (patchBody < 0) throw new Error(file + " has no unified diff body");
    fs.writeFileSync("patches/" + pkg + ".patch", "diff --git a/" + target + " b/" + target + "\n" + patch.slice(patchBody));
    return "  \"" + pkg + "\": \"patches/" + pkg + ".patch\"";
  });
  const buildsAnchor = "\nallowBuilds:\n";
  if (!ws.includes(buildsAnchor)) throw new Error("pnpm-workspace.yaml has no allowBuilds map");
  ws = ws.replace(buildsAnchor, "\npatchedDependencies:\n" + patchedEntries.join("\n") + "\n" + buildsAnchor);
  fs.writeFileSync(wsFile, ws);
'
# Refresh the knex peer snapshots that a catalog edit alone would leave on the old mysql2.
pnpm --store-dir="${PNPM_STORE_DIR}" update --recursive --lockfile-only mysql2
pnpm --store-dir="${PNPM_STORE_DIR}" install --recursive --lockfile-only
pnpm --store-dir="${PNPM_STORE_DIR}" install --recursive --frozen-lockfile

pnpm --recursive --workspace-concurrency=2 run build

pnpm --store-dir="${PNPM_STORE_DIR}" --filter directus deploy --prod dist

# Upstream unit suites (vitest in every workspace package that defines a test
# script; pnpm skips the rest). The blackbox and e2e suites need a running
# Directus with real databases, so they run against the consuming image
# instead. directus-extension.test.ts scaffolds an extension and resolves
# @types/node, typescript and vue through npm view, so its result depends on
# the npm registry, not on the built code. The dot reporter keeps the step log
# under BuildKit's 2 MiB clip; failures still print. One workspace suite at a
# time: each vitest run already takes every CPU, and running four of them at
# once made mocked api tests hit the 5s timeout.
pnpm --recursive --workspace-concurrency=1 --filter '!tests-blackbox' --filter '!e2e' --filter '!@directus/app' test --passWithNoTests --reporter=dot --silent --testTimeout=30000 --exclude '**/directus-extension.test.ts'

# The app suite passes, but its rich-text tests create tiptap editors without
# destroying them, so a prosemirror observer timer fires after happy-dom is
# torn down and vitest exits 1 on that unhandled error. The flag ignores only
# that class for the app suite; every assertion in it still gates.
pnpm --filter @directus/app test -- --reporter=dot --silent --dangerouslyIgnoreUnhandledErrors

cd dist

# Upstream Dockerfile.dhi drops the argon2 prebuilds and compiles the addon
# with the toolchain of this build, so the shipped binary has a source path.
# node-gyp comes from the workspace install (sqlite3 depends on it), with the
# copy pnpm bundles as the fallback; the distro npm packages place it under
# different prefixes, so npm root -g is not a stable way to find it. find
# exits 1 when a starting path is missing, and Alpine has no corepack cache,
# so that directory is searched only when it exists. Only the built addon is
# kept; node-gyp's object files and Makefiles are not payload.
node_gyp=$(find "${SOURCE_DIR}/directus/node_modules/.pnpm" -path '*/node_modules/node-gyp/bin/node-gyp.js' -print -quit)
if [ -z "${node_gyp}" ] && [ -d /root/.cache/node/corepack ]; then
  node_gyp=$(find /root/.cache/node/corepack -path '*/node_modules/node-gyp/bin/node-gyp.js' -print -quit)
fi
test -n "${node_gyp}"
argon2_dir=$(find node_modules -type d -name argon2 -exec test -f '{}/argon2.cjs' ';' -print | sed -n '1p')
test -n "${argon2_dir}"
rm -rf "${argon2_dir}/prebuilds"
(cd "${argon2_dir}" && node "${node_gyp}" rebuild)
test -f "${argon2_dir}/build/Release/argon2.node"
mv "${argon2_dir}/build/Release/argon2.node" "${argon2_dir}/argon2.node"
rm -rf "${argon2_dir}/build"
mkdir -p "${argon2_dir}/build/Release"
mv "${argon2_dir}/argon2.node" "${argon2_dir}/build/Release/argon2.node"

# pnpm deploy retains optional native packages for the other libc even when
# supportedArchitectures names only this build's libc. They cannot load in the
# target and inflate both the package and its SBOM, so remove their package
# directories and links while retaining the native package selected above.
if [ "${DHI_LIBC}" = musl ]; then
  foreign='^(@img\+sharp(-libvips)?-linux-(x64|arm64)@|@braintrust\+bt-linux-(x64|arm64)@|.*-(x64|arm64)-gnu@)'
else
  foreign='musl'
fi
for foreign_path in node_modules/.pnpm/*; do
  foreign_dir=${foreign_path##*/}
  if ! printf '%s\n' "${foreign_dir}" | grep -Eq "${foreign}"; then
    continue
  fi
  while IFS= read -r -d '' link; do
    case "$(readlink "${link}")" in
      *"${foreign_dir}"*) rm "${link}" ;;
    esac
  done < <(find node_modules -type l -print0)
  rm -rf "${foreign_path}"
done

# Lock files nested inside dependencies (example projects, benchmarks) are read
# by the SBOM indexer as installed packages and produced phantom findings on
# versions nothing ships; pnpm never reads them after the install. pnpm's own
# record at node_modules/.pnpm/lock.yaml has a different name and stays.
find node_modules -type f \( -name pnpm-lock.yaml -o -name package-lock.json -o -name npm-shrinkwrap.json -o -name yarn.lock -o -name 'bun.lock*' \) -delete

# pnpm's record of the installed set becomes the deploy root lockfile so the
# SBOM indexer catalogues the real node_modules tree; without one the
# attestation lists no npm package at all.
cp node_modules/.pnpm/lock.yaml pnpm-lock.yaml

# Upstream keeps only the essential package.json fields in the deployed tree
# (directus/directus#20338).
node -e '
  const fs = require("node:fs");
  const f = "package.json";
  const { name, version, type, exports, bin } = JSON.parse(fs.readFileSync(f, "utf8"));
  const { packageManager } = JSON.parse(fs.readFileSync("../" + f, "utf8"));
  fs.writeFileSync(f, JSON.stringify({ name, version, type, exports, bin, packageManager }, null, 2) + "\n");
'

# The native addons must load with the node of this build. argon2 is the
# rebuilt one; isolated-vm and sqlite3 keep the binaries their install scripts
# compiled, while snappy and sharp use the selected prebuilt packages. sqlite3
# is an optional dependency whose missing binary would not fail the install.
# Top-level await exits 13 when a promise never settles, and the marker check
# below fails the build unless every probe ran.
probe=$(node --input-type=module -e '
  import { createServer } from "node:http";
  import { createRequire } from "node:module";
  import { existsSync, mkdirSync, mkdtempSync, readFileSync, realpathSync, rmSync, writeFileSync } from "node:fs";
  import { tmpdir } from "node:os";
  import { join } from "node:path";
  const here = createRequire(process.cwd() + "/");
  const api = realpathSync(here.resolve("./node_modules/@directus/api/package.json"));
  const r = createRequire(api);
  const argon2 = r("argon2");
  const sharp = r("sharp");
  const ivm = r("isolated-vm");
  const sqlite3 = r("sqlite3");
  const snappy = r("snappy");
  const isolate = new ivm.Isolate({ memoryLimit: 8 });
  const two = isolate.createContextSync().evalSync("1 + 1");
  isolate.dispose();
  if (two !== 2) throw new Error("isolated-vm eval returned " + two);
  const ok = await argon2.verify(await argon2.hash("dhi"), "dhi");
  if (!ok) throw new Error("argon2 verify failed");
  const meta = await sharp({ create: { width: 2, height: 2, channels: 3, background: "#000" } }).png().toBuffer().then((b) => sharp(b).metadata());
  if (meta.width !== 2) throw new Error("sharp metadata width " + meta.width);
  const row = await new Promise((resolve, reject) => {
    const db = new sqlite3.Database(":memory:");
    db.get("select sqlite_version() as v", (err, res) => { db.close(); if (err) reject(err); else resolve(res); });
  });
  if (!row || !row.v) throw new Error("sqlite3 query returned " + JSON.stringify(row));
  const text = snappy.uncompressSync(snappy.compressSync("dhi"), { asBuffer: false });
  if (text !== "dhi") throw new Error("snappy round trip returned " + text);
  console.log("native addons ok: argon2, isolated-vm, sqlite3 " + row.v + ", snappy, sharp with libvips " + sharp.versions.vips);
  // Marketplace install path: the shipped InstallationManager from the packaged
  // @directus/api runs download(), extract({ file, cwd }) through the packaged tar,
  // the manifest parse, and the move into EXTENSIONS_PATH/.registry/<id>. The
  // registry is a loopback fixture that serves a benign npm pack archive. The
  // build root has no tar binary, so the archive is written by the same packaged
  // tar (create) and then installed by the manager.
  const tarVersion = JSON.parse(readFileSync(realpathSync(r.resolve("tar/package.json")), "utf8")).version;
  if (Number(tarVersion.split(".")[0]) !== 8) throw new Error("installed tar is " + tarVersion + ", expected major 8");
  const { create } = r("tar");
  // The fixture serves the protocol in packages/extensions-registry/src/constants.ts.
  // The shipped client still checks compatibility; do not depend on bundled variable names.
  const registryVersion = "2024-01-29";
  const work = mkdtempSync(join(tmpdir(), "dhi-mkt-"));
  const src = join(work, "src");
  mkdirSync(join(src, "package", "dist"), { recursive: true });
  writeFileSync(join(src, "package", "package.json"), JSON.stringify({
    name: "dhi-smoke-extension", version: "1.0.0", type: "module", main: "dist/index.js",
    "directus:extension": { type: "hook", path: "dist/index.js", source: "src/index.ts", host: "^12.0.0" },
  }));
  writeFileSync(join(src, "package", "dist", "index.js"), "export default () => {};\n");
  const archive = join(work, "fixture.tgz");
  await create({ gzip: true, file: archive, cwd: src }, ["package"]);
  const archiveBytes = readFileSync(archive);
  // The registry version ID is a folder name, not the manifest SemVer.
  const versionId = "dhi-smoke-extension-1-0-0";
  const server = createServer((req, res) => {
    // download() adds ?sandbox=true when MARKETPLACE_TRUST is the sandbox default,
    // so the route is matched on the path alone.
    const path = new URL(req.url, "http://127.0.0.1").pathname;
    if (path === "/version") {
      res.setHeader("content-type", "application/json");
      res.end(JSON.stringify({ version: registryVersion }));
      return;
    }
    if (path === "/download/" + versionId) {
      res.setHeader("content-type", "application/gzip");
      res.end(archiveBytes);
      return;
    }
    res.statusCode = 404;
    res.end();
  });
  await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
  const extensionsPath = join(work, "extensions");
  const tempPath = join(work, "temp");
  // @directus/env reads these when the manager module loads, so they are set first.
  process.env.TEMP_PATH = tempPath;
  process.env.EXTENSIONS_PATH = extensionsPath;
  process.env.MARKETPLACE_REGISTRY = "http://127.0.0.1:" + server.address().port;
  const { InstallationManager } = await import("@directus/api/extensions/lib/installation/manager");
  await new InstallationManager().install(versionId);
  server.closeAllConnections();
  server.close();
  const installed = join(extensionsPath, ".registry", versionId);
  const manifest = JSON.parse(readFileSync(join(installed, "package.json"), "utf8"));
  if (manifest["directus:extension"]?.type !== "hook") throw new Error("extension type not installed");
  if (!existsSync(join(installed, "dist", "index.js"))) throw new Error("extension entry not installed");
  if (existsSync(join(tempPath, "marketplace", versionId))) throw new Error("manager left its temp directory behind");
  rmSync(work, { recursive: true, force: true });
  console.log("extension install ok: " + manifest.name + "@" + manifest.version + " via InstallationManager into .registry/" + versionId + " with tar " + tarVersion);
  // The registry client arms a six hour timer for its API version cache, which
  // would keep the event loop of this probe alive after the markers print.
  process.exit(0);
')
printf '%s\n' "${probe}"
case "${probe}" in
  *"native addons ok"*) ;;
  *) echo "native addon probe did not complete" >&2; exit 1 ;;
esac
case "${probe}" in
  *"extension install ok"*) ;;
  *) echo "extension install probe did not complete" >&2; exit 1 ;;
esac

# npm_config_nodedir above makes node-gyp skip its header download, which is the
# branch the tar 8 patch changes. This check runs the patched node-gyp install
# against a loopback server that serves the installed headers in the upstream
# archive layout (node-vX/include/node, with a SHASUMS256.txt). node-gyp must
# fetch the archive, verify its checksum, and extract node.h. The same server
# then serves a wrong digest and a SHASUMS256.txt without the archive's entry;
# node-gyp must refuse both at its checksum comparison and leave no headers behind.
if [ -f /usr/include/node/node_api.h ]; then
  NODE_GYP_JS="${node_gyp}" HEADERS_DIR=/usr/include/node node --input-type=module -e '
    import { execFile } from "node:child_process";
    import { createHash } from "node:crypto";
    import { createServer } from "node:http";
    import { createRequire } from "node:module";
    import { cpSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
    import { tmpdir } from "node:os";
    import { join } from "node:path";
    import { promisify } from "node:util";
    const run = promisify(execFile);
    // The build root has no tar binary. The archive is packed with the tar that
    // node-gyp itself resolves; the code under test is the download path of node-gyp.
    const { create } = createRequire(process.env.NODE_GYP_JS)("tar");
    const version = process.version;
    const name = "node-" + version + "-headers.tar.gz";
    const work = mkdtempSync(join(tmpdir(), "dhi-gyp-"));
    const served = join(work, "served", version);
    mkdirSync(served, { recursive: true });
    const stage = join(work, "stage", "node-" + version, "include");
    mkdirSync(stage, { recursive: true });
    cpSync(process.env.HEADERS_DIR, join(stage, "node"), { recursive: true });
    await create({ gzip: true, file: join(served, name), cwd: join(work, "stage") }, ["node-" + version]);
    const digest = createHash("sha256").update(readFileSync(join(served, name))).digest("hex");
    const server = createServer((req, res) => {
      const file = join(work, "served", decodeURIComponent(req.url));
      if (!existsSync(file)) { res.writeHead(404); res.end(); return; }
      res.end(readFileSync(file));
    });
    await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
    const env = { ...process.env };
    delete env.npm_config_nodedir;
    const url = "http://127.0.0.1:" + server.address().port;
    // Runs the node-gyp install against the served archive, with the given SHASUMS256.txt body.
    const install = (shasums, devdir) => {
      writeFileSync(join(served, "SHASUMS256.txt"), shasums);
      return run(process.execPath, [process.env.NODE_GYP_JS, "install", "--dist-url=" + url, "--devdir=" + devdir], { env, timeout: 300000 });
    };
    const headerPath = (devdir) => join(devdir, version.slice(1), "include", "node", "node.h");
    try {
      const good = join(work, "devdir-good");
      await install(digest + "  " + name + "\n", good);
      if (!existsSync(headerPath(good))) throw new Error("node-gyp did not extract node.h");
      console.log("node-gyp header download ok: " + version + " from a served " + name);
      // An incorrect expected digest and a SHASUMS256.txt without the archive must both be refused
      // by the checksum comparison, which is the only place node-gyp prints this mismatch for the
      // archive. Any other failure (timeout, fetch, extraction) fails the check, and neither case
      // may leave headers behind.
      const refusals = [
        ["wrong digest", "0".repeat(64) + "  " + name + "\n", "not match remote " + "0".repeat(64)],
        ["missing archive entry", digest + "  other-" + name + "\n", "not match remote undefined"],
      ];
      for (const [label, shasums, remote] of refusals) {
        const devdir = join(work, "devdir-" + label.replace(/ /g, "-"));
        let failure = null;
        try { await install(shasums, devdir); } catch (err) { failure = err; }
        if (!failure) throw new Error("node-gyp accepted headers with a " + label);
        const mismatch = name + " local checksum " + digest + " " + remote;
        if (!String(failure.stderr).includes(mismatch)) {
          throw new Error("node-gyp refused a " + label + " without the checksum mismatch, expected: " + mismatch);
        }
        if (existsSync(headerPath(devdir))) throw new Error("node-gyp installed headers despite a " + label);
      }
      console.log("node-gyp header digest check ok: wrong digest and missing archive entry refused at the checksum comparison");
    } finally {
      server.close();
      rmSync(work, { recursive: true, force: true });
    }
  '
fi

dest="${TARGET_DIR}/usr/lib/nodejs/directus"
mkdir -p "${dest}"
cp -a . "${dest}/"
cp -a ../ecosystem.config.cjs ../docker-entrypoint.cjs "${dest}/"

test -f "${dest}/cli.js"
test -f "${dest}/license"
test -f "${dest}/pnpm-lock.yaml"
test -f "${dest}/ecosystem.config.cjs"
test -f "${dest}/docker-entrypoint.cjs"
test -f "${dest}/node_modules/@directus/api/dist/cli/run.js"
test -f "${dest}/node_modules/@directus/api/dist/index.js"
test -z "$(find "${dest}" -path '*/node_modules/tsdown' -o -path '*/node_modules/tsx')"
test -z "$(ls "${dest}/node_modules/.pnpm" | grep -E '^stream-json@1\.')"
test -z "$(ls "${dest}/node_modules/.pnpm" | grep -E "${foreign}")"
dangling=$(find "${dest}" -type l ! -exec test -e {} ';' -print)
test -z "${dangling}"
absolute=$(find "${dest}" -type l -exec readlink '{}' ';' | { grep -E '^/' || true; })
test -z "${absolute}"
brackets=$(find "${dest}" -name '*[[]*')
if [ -n "${brackets}" ]; then
  echo "bracket file names in the payload, dhi/build-pkg cannot glob them" >&2
  printf '%s\n' "${brackets}" >&2
  exit 1
fi

# node is /usr/bin/node on both distros and the runtime image has no env, so
# the launchers name it directly instead of reusing the upstream shebangs.
# pm2 is reached through pnpm's hoisted node_modules so the path does not
# carry the pm2 version; upstream links the same bin at /usr/local/bin/pm2.
test -f "${dest}/node_modules/.pnpm/node_modules/pm2/bin/pm2"
mkdir -p "${TARGET_DIR}/usr/bin"
printf '#!/usr/bin/node\nimport("/usr/lib/nodejs/directus/cli.js");\n' > "${TARGET_DIR}/usr/bin/directus"
printf '#!/usr/bin/node\nrequire("/usr/lib/nodejs/directus/node_modules/.pnpm/node_modules/pm2/bin/pm2");\n' > "${TARGET_DIR}/usr/bin/pm2"
chmod 0755 "${TARGET_DIR}/usr/bin/directus" "${TARGET_DIR}/usr/bin/pm2"
