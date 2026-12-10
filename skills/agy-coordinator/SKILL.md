---
name: agy-coordinator
description: Call the Antigravity CLI from a coding coordinator, track its run, resume a conversation, and inspect AGY's transcript.
---

# AGY Coordinator

Use AGY Bridge when delegating a task to Antigravity. The coordinator supplies the task; pass its prompt unchanged.

## Entry point

After setup, call `node <this-skill-directory>/scripts/agy-bridge.mjs`. From a source checkout, call `node <checkout>/bin/agy-bridge.mjs`. Resolve these to actual absolute paths; do not assume PATH was configured. Node.js 20+ and an authenticated AGY CLI are prerequisites.

## Workflow

- In the marketplace plugin, the skill launcher saves runs in `~/.agy-bridge/plugin-runs/` and suppresses native windows. The bundled `show_agy_transcript` MCP tool opens the latest run's task panel; it refreshes automatically and offers guarded continuation and cancellation. Use `view` explicitly for the native window. Read [references/plugin.md](references/plugin.md) for scope and fallback behavior.
- Start with `run --cwd <project-dir> --prompt-file <task-file>` (or `--prompt`). Preserve the reported run directory and conversation ID.
- For isolated Git tasks, add `--worktree` (optional `--base <commit>`). Read [references/worktrees.md](references/worktrees.md) for directory inheritance, diff inspection, and retained worktrees. Resume with `--from-run` to preserve the workspace; integration and cleanup belong to the coordinator.
- Inspect progress with `status` or `watch --follow`, passing `--run-dir`. Read saved output with `transcript` or open it with `view`.
- Continue with `resume --cwd <project-dir> --from-run <prior-run-dir> --prompt-file <follow-up-file>`. Inspect non-success runs before intentionally using `--force`; an uncertain run may still have underlying work in progress.
- Windows runs open a native window automatically; `--no-window` disables it. Closing the viewer does not stop AGY.
- Review execution evidence and actual work before accepting results. Process success alone does not establish correctness.

Read [references/commands.md](references/commands.md) when selecting additional flags, interpreting statuses and logs, resuming by conversation ID, or troubleshooting transcript/viewer behavior. Use `help` for the CLI flag list.

Read [references/agy-cli.md](references/agy-cli.md) when discovering models, quotas, agents, MCP/plugins, or other native AGY features. It links official documentation and shows how to query installed CLI help; native AGY features are not automatically supported by the bridge.
