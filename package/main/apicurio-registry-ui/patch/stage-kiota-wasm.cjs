const assert = require("node:assert/strict");
const { createHash } = require("node:crypto");
const fs = require("node:fs");
const path = require("node:path");

const [source, target] = process.argv.slice(2);
const staged = new Map();

function verify(name, expected, encoding) {
  assert.match(name, /^[\w.-]+(?:\/[\w.-]+)?$/);
  assert(!name.split("/").some(part => part === "." || part === ".."));
  const file = fs.readFileSync(path.join(source, name));
  assert(file.length > 0, `${name} is empty`);
  assert.equal(createHash("sha256").update(file).digest(encoding), expected, name);
  staged.set(name, file);
}

// Pin the generated boot module and the JS/symbol files that the .NET 10
// manifest names without integrity hashes, as well as both entry modules.
const pins = fs.readFileSync(path.join(__dirname, "kiota-wasm/bundle.sha256"), "utf8");
for (const line of pins.trimEnd().split("\n")) {
  const [, hash, name] = /^([a-f0-9]{64})  (\S+)$/.exec(line);
  verify(name, hash, "hex");
}

// Parse the JSON inside the pinned module without executing generated JS.
const boot = staged.get("dotnet.boot.js").toString("utf8");
const [, json] = /\/\*json-start\*\/([\s\S]*?)\/\*json-end\*\//.exec(boot);
const { mainAssemblyName, resources } = JSON.parse(json);
assert.equal(mainAssemblyName, "client-gen.dll");

function verifyResources(entries, prefix = "") {
  for (const { name, hash } of entries) {
    assert.match(name, /^[\w.-]+$/);
    const file = prefix + name;
    if (hash === undefined) {
      assert(staged.has(file), `${file} has no SHA-256 pin`);
    } else {
      assert.match(hash, /^sha256-[A-Za-z0-9+/]{43}=$/);
      verify(file, hash.slice("sha256-".length), "base64");
    }
  }
}

for (const [kind, entries] of Object.entries(resources)) {
  if (kind === "hash") continue; // Aggregate hash, pinned as part of the module.
  if (kind === "satelliteResources") {
    for (const [locale, assets] of Object.entries(entries)) {
      assert.match(locale, /^[\w-]+$/);
      verifyResources(assets, `${locale}/`);
    }
  } else {
    assert(Array.isArray(entries), `unrecognized resource group: ${kind}`);
    verifyResources(entries);
  }
}

for (const file of ["main.js", "dotnet.js", "dotnet.native.wasm", mainAssemblyName, "YamlDotNet.dll"]) {
  assert(staged.has(file), `missing ${file}`);
}

// Ship only verified assets. The SDK's temporary files, lockfiles, runtime
// config and unreferenced source maps are not needed by the browser loader.
for (const [name, bytes] of staged) {
  const file = path.join(target, name);
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, bytes, { mode: 0o644 });
}
console.log(`Verified and staged ${staged.size} kiota-wasm assets`);
