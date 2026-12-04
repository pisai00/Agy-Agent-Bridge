# Commands

AGY Bridge is a small local wrapper around the installed `agy` CLI. It does not compose or rewrite task prompts. The coordinator supplies the exact task using `--prompt` or `--prompt-file`.

## Start a task

```sh
agy-bridge run --cwd /path/to/project --prompt-file task.txt
agy-bridge run --cwd /path/to/project --prompt "<task supplied by coordinator>"
```

Every invocation creates a fresh directory under `<cwd>/.agy-runs/`. The run directory contains:

| File | Contents |
| --- | --- |
| `prompt.txt` | Exact prompt passed to AGY |
| `events.ndjson` | Parsed AGY stream-json events, one JSON object per line |
| `stdout.log` | Raw AGY standard output |
| `stderr.log` | AGY diagnostics |
| `manifest.json` | Run ID, conversation ID, status, timestamps, options and result |
| `transcript.html` | Created on demand by `view` |

Optional AGY settings can be passed through: `--model`, `--agent`, `--effort`, `--mode`, and `--print-timeout`. `--timeout` is a bridge-side process timeout. `--agy` selects a non-default executable path.

## Follow progress

The `run` command prints response text and tool activity as it arrives. From another terminal, inspect a run:

```sh
agy-bridge status --run-dir /path/to/project/.agy-runs/<run-id>
agy-bridge watch --run-dir /path/to/project/.agy-runs/<run-id>
agy-bridge watch --run-dir /path/to/project/.agy-runs/<run-id> --follow
```

`status` reports `interrupted` when the manifest says a process was running but its PID is no longer alive. `watch --follow` exits when the run stops.

## Inspect conversation

```sh
agy-bridge transcript --run-dir /path/to/project/.agy-runs/<run-id>
agy-bridge view --run-dir /path/to/project/.agy-runs/<run-id>
```

`view` creates a self-contained local HTML page. Open the printed path in a browser. The page displays the prompt, AGY responses, tool activity, subagent references, and result status. Tool detail cards can be collapsed.

## Resume a conversation

Resume from an earlier run:

```sh
agy-bridge resume --cwd /path/to/project \
  --from-run /path/to/project/.agy-runs/<previous-run-id> \
  --prompt-file follow-up.txt
```

Or pass an AGY conversation ID directly:

```sh
agy-bridge resume --cwd /path/to/project \
  --conversation <conversation-id> --prompt-file follow-up.txt
```

The coordinator supplies the follow-up task unchanged. By default, resuming a run whose status is not `process_completed` is refused; `--force` overrides that guard after you have inspected the prior transcript. A per-conversation lock prevents simultaneous bridge processes from writing to the same conversation.

## Exit status

The bridge exits with code `0` only when the AGY process exits successfully and its result status is `SUCCESS`. Other outcomes—including timeout, process failure, AGY-reported failure, or missing result event—return nonzero and are recorded in `manifest.json`.

## Integration guidance

Coding coordinators can call the CLI as a normal process, capture its printed run directory, then call `status`, `watch`, or `transcript` as needed. Preserve and pass the coordinator's task content as-is. Do not treat a successful AGY status as proof that its changes are correct; inspect the workspace and review the conversation.
