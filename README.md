# Agent Task Runner

A small, dependency-free Node.js runner and installable skill for handing bounded tasks to command-line agents. It does not require a particular agent vendor or CLI.

Configure each CLI with a JSON profile that maps standard placeholders to that tool's own arguments. The runner keeps prompts and process logs in a new run directory, records a JSON manifest, and checks prior process evidence before resuming a conversation.

## Requirements

- Node.js 20 or later
- A command-line agent installed and authenticated

## Install the skill

Copy `skills/agent-runner` into the skill directory supported by your agent host. The included `SKILL.md` describes when and how to use the runner. The runner itself can also be used directly without installing the skill.

## Quick start

```powershell
$runner = "./skills/agent-runner/scripts/agent-runner.mjs"
node $runner help

node $runner run `
  --profile "./profiles/command-template.example.json" `
  --cwd "D:/work/my-project" `
  --prompt-file "D:/work/my-project/task-prompt.txt" `
  --run-dir "D:/work/my-project/.agent-runs/2026-12-04-task-01"
```

The example profile is a template, not a ready-to-run command. Copy it and replace the command and arguments with the syntax supported by your agent CLI.

Every `run` or `resume` requires a new, unused `--run-dir`. Do not reuse a run directory. Prompts and logs may contain private project data; keep run directories out of public repositories and configure `.gitignore` accordingly.

## Commands

| Command | Purpose |
| --- | --- |
| `run` | Start a task and write process evidence to a new run directory. |
| `resume` | Continue a conversation using the profile's `resumeArgs`. |
| `status` | Read the manifest and check whether the recorded process is alive. |

See [`skills/agent-runner/references/runner.md`](skills/agent-runner/references/runner.md) for full options, outputs, and safety behavior.

## Safety properties

- Starts the configured program with argument arrays and `shell: false`.
- Refuses to write into an existing run directory.
- Prevents simultaneous resume writers for the same conversation.
- Records process exit codes and timeouts; it does not interpret provider-specific event formats.
- Blocks concurrent writers using a per-conversation lock.
- Stores conversation locks locally under the user's home directory by default. Override with `--state-dir`.

The runner records execution evidence; it does not independently judge the quality or correctness of the worker's changes. Review the actual work before accepting it.

## License

MIT. See [LICENSE](LICENSE).
