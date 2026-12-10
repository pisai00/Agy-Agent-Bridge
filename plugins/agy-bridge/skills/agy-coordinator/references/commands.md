# Commands

AGY Bridge is a small local wrapper around the installed `agy` CLI. It does not compose or rewrite task prompts. The coordinator supplies the exact task using `--prompt` or `--prompt-file`.

## Invocation

Use `node <skill-directory>/scripts/agy-bridge.mjs` after installation. In a source checkout, use `node <checkout>/bin/agy-bridge.mjs`. In the examples below, `agy-bridge` stands for that resolved command; setup does not add it to PATH. Replace placeholders with actual paths.

## Start a task

```sh
agy-bridge run --cwd /path/to/project --prompt-file task.txt
agy-bridge run --cwd /path/to/project --prompt "<task supplied by coordinator>"
```

On Windows, `run` and `resume` automatically open a native WPF conversation window. Add `--no-window` to disable this for unattended use. The window refreshes while AGY runs; closing it does not terminate AGY.

Each `run` or `resume` creates a fresh directory under `<cwd>/.agy-runs/`, unless `--run-dir` selects another new directory. The run directory contains:

| File | Contents |
| --- | --- |
| `prompt.txt` | Exact prompt passed to AGY |
| `events.ndjson` | Parsed AGY stream-json events, one JSON object per line |
| `stdout.log` | Raw AGY standard output |
| `stderr.log` | AGY diagnostics |
| `manifest.json` | Run ID, conversation ID, status, timestamps, options and result |
| `transcript.html` | Created by `view --html` (or `view` outside Windows) |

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

`view` opens the native Windows viewer and returns immediately. It displays the prompt, AGY responses, expandable event/tool details, status, and stderr diagnostics, and follows new events automatically. Windows PowerShell 5.1/WPF is required. Inspect `viewer.log` if a window fails to appear. Use `view --html --run-dir <run-dir>` to export a self-contained HTML page instead. On non-Windows systems, `view` defaults to HTML export.

Each run captures the events emitted by AGY for that invocation. A resumed run does not necessarily replay earlier turns; retain earlier run directories to inspect them. The readable views summarize these events; `events.ndjson` preserves their complete payloads. Content not emitted by AGY is not available through the bridge.

The native viewer renders AGY replies as Markdown (headings, emphasis, lists, code blocks, quotes, and basic tables). Expand **Markdown source** to inspect the original text. Tool details and coordinator prompts remain literal text. Web links open only when clicked; local file links display their target without launching files. This is a lightweight Markdown subset, not a full CommonMark renderer; HTML and images are not executed or loaded.

The sidebar groups same-workspace sibling runs by conversation ID. The transcript orders local turns using `priorRunDir` dependencies and timestamps, and targets the latest turn for follow-ups. Missing or deleted records are not fetched from AGY. Stream bytes are read incrementally with a persistent UTF-8 decoder; unchanged message controls are preserved, and tool updates with the same step index share one card.

Native window calls are routed to a single workbench per local user session using a mutex and local request inbox; the short-lived launcher PID is not necessarily the workbench PID. The window retains access to runs visited during its lifetime across workspaces. Drafts are keyed by normalized workspace plus conversation ID (run directory before an ID exists), debounced to disk and saved before switching or closing. The workbench state is under `~/.agy-bridge/workbench/` by default; `AGY_BRIDGE_VIEWER_STATE` overrides this root for isolated environments. Drafts are plaintext and independent of run deletion. Tool cards expose literal commands/paths, recorded duration and a bounded result/error preview; full parameters and events remain expandable. No tool-card action executes displayed commands. Already-open older viewer versions must be closed normally to load upgraded code.

Use `cancel --run-dir <dir>` or the workbench **Stop** button to request cancellation from the active bridge controller. New runs record `supportsCancel`, `controllerPid`, `lastActivityAt`, and `currentTool`; older runs without controller support cannot use this operation. Cancellation preserves evidence and records `cancelled` plus `remoteCancelVerified: false`. On Windows the controller requests termination of its local child process tree; on other platforms it signals the immediate child. Neither confirms remote service/tool termination. Inspect the record before intentionally resuming a cancelled run with `--force`; the composer does not force resume. Closing a viewer does not request cancellation.

Right-click a sidebar item for **Delete local run...**. After confirmation, a stopped run moves to `.deleted-runs/` in its parent directory and disappears from the list. This preserves files for manual recovery; it does not delete the remote AGY conversation, other turns, or project files. Running/unknown runs and pending submissions are blocked. Restore by moving the saved folder back to its original location. Deleting the last visible run leaves an empty workbench; open another run with `view` to continue.

The workbench sidebar discovers direct sibling run directories with the same recorded workspace. Select a run to inspect its transcript. For a `process_completed` run with a conversation ID, the composer can resume that conversation: **Send** or **Ctrl+Enter** submits, while **Enter** adds a newline. It writes the exact input to a UTF-8 prompt file under the source run's `submissions/` directory and starts `resume --from-run` with a unique sibling run directory and `--no-window`. It preserves the recorded workspace, AGY executable, and state directory when available. Launch logs remain under `submissions/`; the existing window switches to the new run and follows updates. Pending, running, interrupted, failed, and incomplete runs cannot be submitted through the composer; it never adds `--force`. Closing the window leaves the CLI process running.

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
