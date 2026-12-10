---
name: agy-coordinator
description: Call the Antigravity CLI from a coding coordinator, track its run, resume a conversation, and inspect AGY's transcript.
---

# AGY Coordinator

Use AGY Bridge when the coordinator decides a task should be delegated to Antigravity. The coordinator owns the task and provides its prompt. Pass that content through unchanged; AGY Bridge handles invocation and run evidence, not prompt authoring.

## Before calling

If installed by `setup`, invoke `node <this-skill-directory>/scripts/agy-bridge.mjs`; the generated launcher resolves the installed runtime without PATH changes. If the runtime is missing, use the `agy-setup` skill or the repository's `setup` command. Run `doctor` for local diagnostics and `doctor --live` for a real connectivity check.

- Confirm `agy` is installed and authenticated.
- Confirm `agy-bridge` is available, or call the repository script with Node.js 20+: `node /path/to/agy-bridge/bin/agy-bridge.mjs`.
- Set `--cwd` to the target project directory.
- Provide exactly one of `--prompt` or `--prompt-file`.

## Start and track

Start a task with the coordinator's task content:

```sh
agy-bridge run --cwd <project-dir> --prompt-file <task-file>
```

On Windows, the command automatically opens a native live conversation window; use `--no-window` for unattended runs. Closing the window does not stop AGY. The command prints live AGY response text and tool activity, then reports the run directory and conversation ID. Preserve the run directory for follow-up and review.

To inspect or follow a run:

```sh
agy-bridge status --run-dir <run-dir>
agy-bridge watch --run-dir <run-dir> --follow
agy-bridge transcript --run-dir <run-dir>
agy-bridge view --run-dir <run-dir>
```

`view` opens a native Windows window with live conversation updates and expandable tool details. Use `view --html --run-dir <run-dir>` to export HTML instead; other platforms default to HTML export.

## Continue an AGY conversation

Give the next coordinator-authored task to AGY while reusing the prior conversation:

```sh
agy-bridge resume --cwd <project-dir> \
  --from-run <prior-run-dir> --prompt-file <follow-up-file>
```

Inspect the earlier run before continuing after a non-success status. Pass `--force` only when intentionally continuing such a conversation. The bridge prevents simultaneous active writers for one conversation.

## Interpret the result

The bridge exit code and manifest distinguish successful AGY completion, AGY-reported failure, process failure, timeout, and incomplete output. Read the transcript when the outcome is unclear. The coordinator remains responsible for reviewing AGY's changes and deciding what to report or do next.

Run `agy-bridge help` for all supported flags. See the project `docs/commands.md` for run files, status details, and integration examples.
