#!/usr/bin/env node

import { spawn } from "node:child_process";
import { accessSync, constants, statSync } from "node:fs";
import { delimiter, join } from "node:path";

const adapter = "/opt/pi-acp/lib/node_modules/pi-acp/dist/index.js";

function isExecutable(path) {
  try {
    accessSync(path, constants.X_OK);
    return statSync(path).isFile();
  } catch {
    return false;
  }
}

// The pi this composition installed, wherever its kit put it: pi-mixin
// installs /usr/local/bin/pi, the pi workload kit
// /usr/local/share/npm-global/bin/pi. An explicit PI_ACP_PI_COMMAND wins when
// it names something executable; otherwise PATH order, so the adapter drives
// the same binary an interactive `pi` runs.
//
// The fallbacks after PATH are what this wrapper is for. The adapter's own
// resolution is PI_ACP_PI_COMMAND then bare `pi` on PATH, and a host that
// spawns the ACP server through `sbx exec -i` does not necessarily hand it
// the login shell's PATH — so on the workload kit, whose prefix is only on
// PATH through the image environment, the adapter can come up with no agent
// behind it and fail at session/new rather than at startup.
function resolvePi() {
  const fromPath = (process.env.PATH ?? "")
    .split(delimiter)
    .filter(Boolean)
    .map((dir) => join(dir, "pi"));
  const candidates = [
    process.env.PI_ACP_PI_COMMAND,
    ...fromPath,
    "/usr/local/bin/pi",
    "/usr/local/share/npm-global/bin/pi",
    "/opt/pi/bin/pi",
  ].filter(Boolean);
  return { found: candidates.find(isExecutable), candidates };
}

const pi = resolvePi();
if (!pi.found) {
  console.error(
    `pi-acp: no pi binary found; looked for ${[...new Set(pi.candidates)].join(", ")}`,
  );
  process.exit(127);
}

// stdio is inherited rather than piped: ACP is a byte stream the client owns
// both ends of, and this wrapper has nothing to translate. Inheriting keeps
// the adapter's own stdin-close and SIGTERM handling intact instead of
// putting a second process's buffering in front of it.
const child = spawn(process.execPath, [adapter, ...process.argv.slice(2)], {
  env: { ...process.env, PI_ACP_PI_COMMAND: pi.found },
  stdio: "inherit",
});

for (const signal of ["SIGINT", "SIGTERM", "SIGHUP"]) {
  process.once(signal, () => child.kill(signal));
}

child.once("error", (error) => {
  console.error(`pi-acp: ${error.message}`);
  process.exitCode = 1;
});

child.once("exit", (code, signal) => {
  process.exitCode = code ?? (signal ? 1 : 0);
});
