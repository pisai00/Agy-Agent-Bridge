---
name: agent-runner
description: Delegate bounded, authorized tasks to a configured command-line agent through a local runner that records process evidence and guards conversation resumes. Use when the user requests command-line agent delegation or the host's orchestration policy selects it.
---

# Agent Runner

Use `scripts/agent-runner.mjs` to run a bounded task with a command-line agent defined in a JSON profile. Profiles translate common values such as prompt, workspace, model, and conversation ID into the syntax expected by a particular CLI. Do not assume that different providers use the same flags or continuation behavior.

## Boundaries

- The user's task authorizes only the requested scope. Delegation does not grant additional permissions or authorize unrelated edits.
- Do not delegate a task if its inputs, expected output, or allowed changes cannot be made concrete.
- Do not delegate trivial answers or single-file reads. For tightly coupled work, choose one implementation path and preserve the applicable review and approval steps.
- Never change global agent-host configuration as part of delegation.

## Configure and run a task

1. Copy `profiles/command-template.example.json` and set the executable and arguments required by the selected agent CLI. Keep provider-specific options in the profile rather than adding assumptions to this generic runner.
2. Create a prompt file and a unique, previously unused run directory inside the task workspace.
3. Include absolute paths, workspace context, task inputs, allowed changes, expected verification, and an instruction to stop and report inaccessible inputs rather than searching unrelated locations.
4. Use the runner:

```powershell
node <runner-path> run `
  --profile "D:/path/to/agent-profile.json" `
  --cwd "D:/absolute/path/to/workspace" `
  --prompt-file "D:/absolute/path/to/workspace/.agent-runs/task/prompt.txt" `
  --run-dir "D:/absolute/path/to/workspace/.agent-runs/task/run-01" `
  --timeout "180s"
```

Add `--model <id>` or `--effort <level>` when the profile uses those placeholders. Do not construct shell commands from prompt text. The runner starts a process with `shell: false`. `--cwd` must be an absolute path, and each run directory must be new.

The runner writes `prompt.txt`, `stdout.log`, `stderr.log`, and `manifest.json` into the run directory. Treat these files as potentially sensitive and do not commit them to a public repository.

## Inspect and accept results

```powershell
node <runner-path> status --run-dir "D:/absolute/path/to/workspace/.agent-runs/task/run-01"
```

The manifest reports process-level evidence only. A zero exit code does not prove that the agent completed the task correctly or followed all requested constraints. Inspect the manifest, logs, and affected files independently. Timeouts and incomplete runs require inspection before retrying.

## Resume a conversation

Prefer provenance-backed continuation:

```powershell
node <runner-path> resume `
  --profile "D:/path/to/agent-profile.json" `
  --cwd "D:/absolute/path/to/workspace" `
  --from-run "D:/absolute/path/to/workspace/.agent-runs/task/run-01" `
  --prompt-file "D:/absolute/path/to/workspace/.agent-runs/task/continue.txt" `
  --run-dir "D:/absolute/path/to/workspace/.agent-runs/task/run-02"
```

The runner rejects a live writer. If the prior process failed or timed out, inspect it before deciding whether `--force` is appropriate. Never launch a second writer blindly while a process may still be changing files.

For profile options and run status details, see [`references/runner.md`](references/runner.md).
