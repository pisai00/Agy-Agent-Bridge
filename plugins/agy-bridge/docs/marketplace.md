# GitHub marketplace distribution

The repository exposes **AGY Bridge** through `.agents/plugins/marketplace.json`.
The installable, prebuilt package lives at `plugins/agy-bridge/`. Commit that
directory with the catalog so installing from GitHub requires no build step.
It includes both portable and Codex compatibility manifests, two skills, the
Bridge runtime, a bundled stdio MCP server and the widget HTML.

## User installation

```sh
codex plugin marketplace add https://github.com/pisai00/Agy-Agent-Bridge.git
codex plugin add agy-bridge@agy-bridge-marketplace
```

Users can give the repository URL and an installation request to their AI; the
README and setup skill provide these steps. A bare URL does not automatically
install code. Node.js 20+, AGY installation and user authentication remain
prerequisites. The plugin does not install AGY, change AGY permissions or run
a live task during installation. Older clients without `plugin add` can use
the desktop Plugins page after adding the marketplace. Reload the host to
discover the plugin's tools and skills.

For updates, refresh the Git marketplace and install the available package:

```sh
codex plugin marketplace upgrade agy-bridge-marketplace
codex plugin add agy-bridge@agy-bridge-marketplace
```

For local development replace the GitHub URL with the absolute repository path.
Uninstall with `codex plugin remove agy-bridge@agy-bridge-marketplace`; run data
under `~/.agy-bridge/plugin-runs/` is deliberately retained. The existing
standalone installation is not removed or modified. Avoid enabling both an old
manually registered widget server and the plugin's server unless intentional.

## Build and validate

Edit runtime files in `bin/`, skills in `skills/`, widget code in
`experimental/mcp-widget/`, and plugin launchers in `plugin-src/`. The plugin
folder is generated; don't patch the copy directly. The unfinished ACP backend
is excluded from the package.

```sh
npm --prefix experimental/mcp-widget ci --ignore-scripts
node scripts/build-plugin.mjs
node scripts/check-plugin.mjs
node scripts/check-marketplace.mjs /absolute/path/to/codex
```

`build-plugin.mjs` replaces only `plugins/agy-bridge/` using an explicit runtime
allowlist. It bundles dependencies and retains third-party notices. Never add
credentials, settings, task logs or `node_modules` to the distribution.
`check-plugin.mjs` relocates the package into a temporary path with spaces and
checks the skill launcher, CLI help, MCP tools and widget without dependencies
or AGY requests. `check-marketplace.mjs` uses a separate temporary Codex profile
to add and install the local source without changing the user's normal profile.
These checks do not prove a remote GitHub revision contains unpublished files.

Bump the plugin version in the build script when preparing an update, rebuild,
review the generated package and push the catalog and package together. A URL
installation can only fetch changes already pushed to GitHub.

## Runtime behavior

The MCP server and packaged CLI share `~/.agy-bridge/plugin-runs/` by default.
Set `AGY_BRIDGE_RUNS_ROOT` consistently for both processes to override it. Plugin
files may live in a read-only/versioned cache; logs and submissions live outside
that cache. The server works without AGY installed so the setup skill can explain
missing prerequisites. Missing Node prevents MCP startup but does not remove the
skills. CLI fallback instructions remain available if the widget fails.

The task panel is experimental, reads one selected task with available history,
and exposes continuation/cancellation only through explicit widget actions.
It neither registers AGY as a native Codex sub-agent nor uses private App APIs.
