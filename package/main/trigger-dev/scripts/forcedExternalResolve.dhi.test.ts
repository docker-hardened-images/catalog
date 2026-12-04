import * as esbuild from "esbuild";
import { mkdir, mkdtemp, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { createExternalsBuildExtension } from "./externals.js";

function assert(condition: boolean, message: string): asserts condition {
  if (!condition) {
    throw new Error(message);
  }
}

async function writePackage(root: string, name: string): Promise<void> {
  const packageRoot = join(root, "node_modules", name);
  await mkdir(packageRoot, { recursive: true });
  await writeFile(
    join(packageRoot, "package.json"),
    JSON.stringify({ name, version: "1.0.0", main: "index.js" }),
  );
  await writeFile(join(packageRoot, "index.js"), `export default ${JSON.stringify(name)};\n`);
}

async function main(): Promise<void> {
  const root = await mkdtemp(join(tmpdir(), "trigger-forced-external-"));

  try {
    await writePackage(root, "forced.package");
    await writePackage(root, "forcedxpackage");

    let externalsPlugin: esbuild.Plugin | undefined;
    const extension = createExternalsBuildExtension(
      "deploy",
      { build: { autoDetectExternal: false } } as never,
      ["forced.package"],
    );

    extension.onBuildStart?.({
      registerPlugin(plugin: esbuild.Plugin) {
        externalsPlugin = plugin;
      },
    } as never);

    assert(externalsPlugin, "forced-external extension did not register its esbuild plugin");

    const result = await esbuild.build({
      absWorkingDir: root,
      bundle: true,
      format: "esm",
      logLevel: "silent",
      metafile: true,
      platform: "node",
      plugins: [externalsPlugin],
      stdin: {
        contents: [
          'import forced from "forced.package";',
          'import similar from "forcedxpackage";',
          "console.log(forced, similar);",
        ].join("\n"),
        loader: "js",
        resolveDir: root,
        sourcefile: "entry.js",
      },
      write: false,
    });

    const outputs = Object.values(result.metafile.outputs);
    const imports = outputs.flatMap((output) => output.imports);
    const inputs = Object.keys(result.metafile.inputs);

    assert(
      imports.some((entry) => entry.path === "forced.package" && entry.external),
      "configured forced package was not externalized",
    );
    assert(
      !imports.some((entry) => entry.path === "forcedxpackage" && entry.external),
      "literal forced-package filter matched a similar package",
    );
    assert(
      inputs.some((input) => input.endsWith("node_modules/forcedxpackage/index.js")),
      "similar package was not bundled",
    );
    assert(
      !inputs.some((input) => input.endsWith("node_modules/forced.package/index.js")),
      "configured forced package was bundled",
    );

    console.log("forced-external resolver regression ok");
  } finally {
    await rm(root, { force: true, recursive: true });
  }
}

main().catch((error: unknown) => {
  console.error(error);
  process.exit(1);
});
