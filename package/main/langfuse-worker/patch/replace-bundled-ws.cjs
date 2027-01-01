const assert = require("node:assert/strict");
const { execFileSync } = require("node:child_process");
const { createHash } = require("node:crypto");
const fs = require("node:fs");
const path = require("node:path");

const [modules, archive, version] = process.argv.slice(2);
const hash = (data) => createHash("sha256").update(data).digest("hex");
const next = [];
const playwright = [];
// Walk physical files only; pnpm symlinks alias the same package directories.
const dirs = [path.resolve(modules)];
while (dirs.length) {
  const dir = dirs.pop();
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    const file = path.join(dir, entry.name);
    if (entry.isDirectory()) dirs.push(file);
    if (!entry.isFile() || entry.name !== "index.js") continue;
    if (file.endsWith("/node_modules/next/dist/compiled/ws/index.js")) next.push(file);
    if (file.endsWith("/node_modules/playwright-core/lib/utilsBundleImpl/index.js")) playwright.push(file);
  }
}
assert.ok(next.length, "Next.js's ws bundle moved or disappeared; recheck the deployed package");
assert.ok(playwright.length, "Playwright's utils bundle moved or disappeared; recheck the deployed package");

function installWs(dir) {
  fs.mkdirSync(dir);
  execFileSync("tar", ["-xzf", archive, "-C", dir, "--strip-components=1"]);
  const manifest = require(path.join(dir, "package.json"));
  assert.equal(manifest.name, "ws");
  assert.equal(manifest.version, version);
  assert.equal(typeof require(dir).WebSocketServer, "function");
}

for (const file of next) {
  assert.equal(hash(fs.readFileSync(file)), "af354cb13a11abe910cdbcb70943cb450b01b24f322026ae3f88d428d148395d", file);
  const dir = path.dirname(file);
  fs.rmSync(dir, { recursive: true });
  installWs(dir);
  console.log(`Next.js: installed ws ${version} in ${file}`);
}

for (const file of playwright) {
  const bundle = fs.readFileSync(file, "utf8");
  assert.equal(hash(bundle), "d1c838d1cce44a1fe36b28fee2eb29ed20daca1de44d3065f476cb31f245a505", file);

  // This exact 1.57.0 bundle has a contiguous ws block, from ws's constants to
  // its WebSocketServer. The following module starts YAML. Keep the four
  // factories consumed by Playwright's existing CommonJS export wrappers.
  const first = bundle.indexOf('var Yr=w(($B,iv)=>{"use strict";iv.exports={BINARY_TYPES:');
  const end = bundle.indexOf('var Le=w(ut=>{"use strict";var Mu=Symbol.for("yaml.alias")');
  assert.ok(first >= 0 && end > first, `Cannot locate the ws block in ${file}`);
  const external = 'var dhiWs=require("./ws"),wu=()=>dhiWs.Receiver,Eu=()=>dhiWs.Sender,Nu=()=>dhiWs,Xv=()=>dhiWs.WebSocketServer;';
  const dir = path.dirname(file);
  const ws = path.join(dir, "ws");
  installWs(ws);

  // pnpm can hardlink separate package instances; do not overwrite their inode.
  const replacement = `${file}.new`;
  fs.writeFileSync(replacement, bundle.slice(0, first) + external + bundle.slice(end), {
    flag: "wx",
    mode: fs.statSync(file).mode,
  });
  fs.renameSync(replacement, file);
  const patched = require(file);
  const fixed = require(ws);
  assert.equal(patched.ws, fixed);
  assert.equal(patched.wsServer, fixed.WebSocketServer);
  assert.equal(patched.wsReceiver, fixed.Receiver);
  assert.equal(patched.wsSender, fixed.Sender);
  console.log(`Playwright: installed ws ${version} in ${file}`);
}
