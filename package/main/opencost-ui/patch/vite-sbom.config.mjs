import { copyFileSync, mkdirSync, readdirSync, readFileSync } from "node:fs";
import path from "node:path";
import { mergeConfig } from "vite";
import upstream from "./vite.config.ts";

const sbomDir = "/tmp/opencost-ui-sbom";

export default mergeConfig(upstream, {
  plugins: [{
    name: "dhi-browser-sbom",
    apply: "build",
    writeBundle(_options, bundle) {
      // The server build only renders the SPA shell; its JS is not packaged.
      if (this.environment.config.consumer !== "client") return;

      const packages = new Set();
      const add = (id) => {
        const file = path.relative(process.cwd(), path.resolve(id.split("?")[0]));
        if (!file.startsWith("node_modules/")) return;
        const parts = file.split("/");
        const start = parts.lastIndexOf("node_modules") + 1;
        const end = start + (parts[start].startsWith("@") ? 2 : 1);
        packages.add(parts.slice(0, end).join("/"));
      };

      let chunks = 0;
      for (const output of Object.values(bundle)) {
        if (output.type === "chunk") {
          chunks++;
          for (const [id, module] of Object.entries(output.modules)) {
            if (module.renderedLength === 0) continue;
            if (id.startsWith("\0vite/") || id === "\0commonjsHelpers.js") {
              // Vite supplies these generated browser runtime helpers.
              packages.add("node_modules/vite");
            } else {
              add(id);
            }
          }
        } else {
          for (const name of output.originalFileNames) add(name);
        }
      }

      // Vite tracks Sass and CSS imports as watch files, not as JS modules.
      for (const file of this.getWatchFiles()) {
        if (/\.(css|scss|sass)$/.test(file)) add(file);
      }
      if (chunks === 0 || !packages.has("node_modules/react-dom")) {
        this.error("No browser bundle inventory (expected rendered React DOM)");
      }

      for (const dir of [...packages].sort()) {
        const dest = path.join(sbomDir, dir);
        const { name, version } = JSON.parse(readFileSync(path.join(dir, "package.json"), "utf8"));
        if (!name || !version) this.error(`Missing npm package identity: ${dir}`);
        mkdirSync(dest, { recursive: true });
        for (const file of readdirSync(dir, { withFileTypes: true })) {
          if (file.isFile() && /^(package\.json$|licen[cs]e|copying|notice)/i.test(file.name)) {
            copyFileSync(path.join(dir, file.name), path.join(dest, file.name));
          }
        }
        console.log(`Browser SBOM: ${name}@${version}`);
      }
      console.log(`Browser SBOM: ${packages.size} package paths from ${chunks} client chunks`);
    },
  }],
});
