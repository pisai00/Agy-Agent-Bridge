# Codex marketplace installation

Add the GitHub source, then install the plugin:

```sh
codex plugin marketplace add https://github.com/pisai00/Agy-Agent-Bridge.git
codex plugin add agy-bridge@agy-bridge-marketplace
```

On clients without `codex plugin add`, install **AGY Bridge** from the AGY Bridge
source in the desktop Plugins page after adding the marketplace. Reload Codex
when needed to discover new skills and MCP tools. If a Git-backed source is
already present, use `codex plugin marketplace upgrade agy-bridge-marketplace`.

The package includes its CLI, skill launchers, bundled MCP dependencies and widget.
Node.js 20+ must be available as `node` to Codex, and AGY must be installed and
authenticated by the user. No `npm install` or separate `codex mcp add` is needed.
Use `node <this-skill-directory>/scripts/agy-bridge.mjs doctor` for local checks.
Do not infer a login failure from sandbox credential/network restrictions.
Only run `doctor --live` if live verification is wanted; preserve model choice
and respect quota constraints. Never bundle credentials or copy them to the plugin.

The plugin launchers store runs under `~/.agy-bridge/plugin-runs/`, or the absolute
`AGY_BRIDGE_RUNS_ROOT` environment variable when set consistently for both CLI and
MCP. Data survives plugin updates and uninstall. Run/resume suppress the native
window in this distribution; use `view --run-dir <dir>` to open it explicitly.
The standalone CLI keeps its existing defaults.

If MCP fails, the packaged CLI and skills remain usable. Inspect `status` and
the run directory before retrying an ambiguous Send action. Use CLI `cancel`
to stop an active local run when the panel is unavailable. Plugin installation
does not configure AGY's permission settings or automatically run a task.
