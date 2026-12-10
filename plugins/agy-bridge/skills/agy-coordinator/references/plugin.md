# Marketplace task panel

Call the packaged skill's `scripts/agy-bridge.mjs` launcher for CLI commands.
For `run` and `resume`, it chooses a unique directory under
`~/.agy-bridge/plugin-runs/` unless `--run-dir` is explicitly supplied, and adds
`--no-window`. The `AGY_BRIDGE_RUNS_ROOT` environment variable overrides this
root when set consistently in both the CLI and MCP processes.

Call the bundled `show_agy_transcript` tool to display the newest immediate run
in that folder. Only that configured folder is scanned. Explicit run directories
outside it are CLI-only. Once the panel sends a continuation, it follows that
task. It shows available linked prior turns from the same folder. This is an
external AGY task panel, not Codex's native sub-agent UI.

The panel's Send action forwards the exact input and preserves conversation,
workspace and explicit model settings. It only resumes completed runs and never
adds `--force`. Cancel requests local termination and preserves logs; remote
termination is not verified. The current widget renders Markdown as literal text.

The CLI and skills work independently of MCP. If the panel fails, use `status`,
`transcript`, `resume`, and `cancel` on the saved run path. If a send response is
lost, check for the newly created run before resending. Don't treat a disconnected
widget as proof that the task stopped. Closing the panel does not cancel a task.
