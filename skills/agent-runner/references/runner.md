# Runner profile and command reference

The runner is intentionally provider-neutral. A profile supplies the executable and argument templates for one CLI. This keeps provider syntax and provider-specific assumptions out of the runner core.

## Profile format

```json
{
  "command": "agent-cli",
  "args": ["run", "--input", "{prompt}", "--directory", "{cwd}"],
  "resumeArgs": ["continue", "{conversationId}", "--input", "{prompt}"],
  "env": {}
}
```

Available placeholders: `{cwd}`, `{prompt}`, `{promptFile}`, `{runDir}`, `{model}`, `{effort}`, and `{conversationId}`. Unknown placeholders are rejected. The `args` value is an array, not a shell command string. `resumeArgs` is optional and is required only for `resume`. Environment values may also contain placeholders.

`{prompt}` inserts the full prompt as one process argument. Use `{promptFile}` if the selected CLI reads a prompt file. Check that CLI's own documentation for its syntax and input limits. When passing secrets, prefer the agent's supported secret management over writing them into a profile.

See [`../../../profiles/command-template.example.json`](../../../profiles/command-template.example.json) for a ready-to-copy template with comments in a neighboring Markdown file.

## `run`

```powershell
node <runner> run `
  --profile "D:/path/to/profile.json" `
  --cwd "D:/path/to/workspace" `
  --prompt-file "D:/path/to/prompt.txt" `
  --run-dir "D:/path/to/.agent-runs/task/run-01" `
  --model "model-id" `
  --effort "medium" `
  --conversation-id "provider-session-id" `
  --timeout "10m"
```

Required: `--profile`, `--cwd`, `--prompt-file`, and a new `--run-dir`. `--model`, `--effort`, `--conversation-id`, `--timeout`, and `--state-dir` are optional. The model, effort, and conversation values are passed only if the profile references their placeholders.

The runner refuses a pre-existing run directory. A run stores a copy of the prompt, standard output, standard error, and a manifest. The manifest includes the executable, rendered arguments, working directory, times, process ID, exit code, and runner-level status. Treat it as potentially sensitive.

## `resume`

```powershell
node <runner> resume `
  --profile "D:/path/to/profile.json" `
  --cwd "D:/path/to/workspace" `
  --prompt-file "D:/path/to/follow-up.txt" `
  --run-dir "D:/path/to/.agent-runs/task/run-02" `
  --from-run "D:/path/to/.agent-runs/task/run-01"
```

The prior manifest provides the conversation ID, unless `--conversation-id` overrides it. The profile's `resumeArgs` builds the provider-specific continuation call. A live prior process blocks resume. A prior run that did not end in `process_completed` requires inspection and explicit `--force`.

## `status`

```powershell
node <runner> status --run-dir "D:/path/to/.agent-runs/task/run-01"
```

Reads the manifest and checks whether its recorded process ID is alive. It does not call the provider CLI and cannot determine whether the agent's work is correct.

## Status meanings

| Status | Meaning |
| --- | --- |
| `running` | Process started and has not reported its final exit yet. |
| `process_completed` | Process returned exit code 0. This is not task acceptance. |
| `process_failed` | Process returned a nonzero exit code or signal. |
| `timed_out` | Configured time limit elapsed and the runner attempted to stop the process. |
| `failed` | Runner could not start the configured process. |

## State and concurrency

Conversation locks are kept under `~/.agent-runner/conversations` by default. Set `--state-dir` to use another local directory. A live process holding a conversation ID blocks a second writer. If a process is force-terminated, inspect its logs and affected files before resuming. A stale lock remains in place on purpose; after reviewing its `owner.json` and run directory, remove the named `.lock` directory to allow a retry.
