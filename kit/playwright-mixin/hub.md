# Playwright for Docker Sandboxes

This v3 mixin Kit adds the [Playwright](https://playwright.dev/) CLI, `@playwright/test`, and headless Chromium to a
compatible Debian 13 workload. It composes with agent workloads such as
[Claude Code](https://hub.docker.com/r/sbx/claude) and [Shell](https://hub.docker.com/r/sbx/shell).

This Kit is built on Docker Hardened Images.

## Use

Add `--kit sbx/playwright` when creating your sandbox. The Kit keeps the workload's command, user, home directory, and
package database.

```console
sbx run sbx/claude --kit sbx/playwright
```

Run `playwright --version`, then `npx playwright test` in your project. For browser scripts, use
`const { chromium } = require('playwright')`. `NODE_PATH` makes the global packages available even without a local
`package.json`. Projects with local dependencies use their own packages.

The driver and matching test runner arrive in the Kit. Sandbox creation installs Chromium, its headless shell, and
native libraries through apt. The browser follows the distribution's Chromium security updates rather than a bundled
Chrome-for-Testing build. The workload needs apt, Bash, and access to its configured package repositories.

## Choose a Node.js fallback

The Kit preserves Node.js when the workload or another Kit already supplies it. That interpreter must meet Playwright's
Node.js 20 or newer requirement. The Kit installs npm and npx independently when missing.

| Argument      | Default | Values           | Meaning                                                                                    |
| ------------- | ------- | ---------------- | ------------------------------------------------------------------------------------------ |
| `nodeVersion` | `24`    | `22`, `24`, `26` | DHI Node.js major to install when Node.js is absent. An existing interpreter is preserved. |

For example, add `--kit-arg nodeVersion=22` when creating the sandbox.

```console
sbx run sbx/claude --kit sbx/playwright --kit-arg nodeVersion=22
```

## Run browsers

Chromium runs headlessly. Screenshots, PDFs, traces, and videos work without a display server. Headed mode, `codegen`,
and the UI runner need a display server that you supply. Firefox and WebKit are not provisioned.

Keep `PLAYWRIGHT_BROWSERS_PATH=/opt/ms-playwright`. This shared directory is writable by the agent. If your project pins
a different Playwright release, run `npx playwright install chromium` to download its matching browser. Downloading
Firefox or WebKit alone does not install their additional native libraries.

Browser CDN hosts are allowed at runtime. Package repositories are allowed during installation. Sites under test need
their own network policy grants. Installing project npm dependencies also needs the registry hosts your project uses.

## References

See the [Sandbox Kit v3 specification](https://github.com/docker/sandbox-kit-spec/blob/main/docs/spec/SPEC-v3.md),
[Playwright documentation](https://playwright.dev/docs/intro), and
[Docker Hardened Images documentation](https://docs.docker.com/dhi/).
