# Isolated worktrees

Use `run --worktree` for a task that should edit a separate Git checkout. Git and an existing commit are required. The default remains execution in the supplied directory.

```sh
node <bridge> run --cwd <repo> --worktree --base HEAD --prompt-file <absolute-task-file> --no-window
node <bridge> resume --from-run <previous-run-dir> --prompt-file <absolute-follow-up-file> --no-window
node <bridge> diff --run-dir <run-dir>
```

The bridge creates `~/.codex/worktrees/agy-<uuid>/<repo>` on a new `codex/agy-<uuid>` branch. The manifest records the source repository, worktree path, branch, and resolved base commit. A source subdirectory maps to the same relative subdirectory in the worktree. Original uncommitted changes and untracked files are not copied. Dependencies, local configuration, and secrets such as `.env` may require separate preparation by the coordinator.

Preserve the run directory. `resume --from-run` inherits the same worktree and base, checks registration and branch identity, and refuses missing or changed worktrees. Omit `--cwd`, or supply the recorded worktree directory or original source directory. Do not add `--worktree` or `--base` to resume. Resuming only by conversation ID cannot recover worktree metadata. Continue supplying any custom AGY executable/state/model options used by the original CLI run; the widget carries these options forward automatically.

Prompt text is passed unchanged. Use absolute prompt-file paths; relative files are resolved against the execution workspace (the source directory before a new worktree is created, the recorded worktree on resume). Absolute paths inside task text still refer to those absolute locations. A worktree is directory isolation, not a filesystem or process security sandbox.

## Review changes

The widget shows the worktree path, branch, and base. Select **Worktree diff**, then **Refresh diff** when needed. Diff reads are explicit rather than part of conversation polling, and do not call AGY or consume model quota. The CLI `diff` command returns the same information as JSON.

Tracked changes are compared with the original task base, including task commits, staged changes, and unstaged changes. Untracked files are listed by name only; inspect their contents separately. Each Git output is capped at roughly 1 MiB and truncation is reported. Git external diff and text-conversion commands are disabled. Changes made during the read may produce a non-atomic snapshot; inspect final changes and tests before acceptance.

## Retention and handoff

Completion, cancellation, and execution failures retain the branch and worktree. Run records also remain. There are no merge, commit, or cleanup buttons. The coordinator reviews the diff and test evidence, handles integration under the user's instructions, and decides when retained worktrees and records can be removed. Do not delete a worktree while a task is active or before its changes have been accounted for. Removing it prevents continuation of that saved workspace.
