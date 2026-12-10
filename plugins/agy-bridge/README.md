# AGY Bridge

Let Codex and other coding coordinators call the Antigravity (`agy`) CLI, follow its progress, resume conversations, and inspect responses and tool activity.

The coordinator owns the task and its prompt. AGY Bridge passes that prompt through unchanged.

## Install from GitHub with your AI

Copy this message to your AI:

> Install the AGY Bridge Codex plugin from https://github.com/pisai00/Agy-Agent-Bridge and check my local prerequisites. Do not run a paid/quota-consuming test unless I request one.

The repository is a Codex marketplace containing one plugin: both skills, the
Bridge CLI, and the MCP task panel. Your AI can run:

```sh
codex plugin marketplace add https://github.com/pisai00/Agy-Agent-Bridge.git
codex plugin add agy-bridge@agy-bridge-marketplace
```

Reload Codex if needed, then ask your AI to set up AGY Bridge. Older clients can
install **AGY Bridge** from the added source in the desktop Plugins page.
The package is prebuilt; users do not need npm dependencies or manual MCP registration.
Login or permission prompts may require your interaction.

For other AI hosts, use the [standalone setup instructions](skills/agy-setup/references/installation.md).

Requirements: Node.js 20+ and an installed, authenticated AGY CLI. Your AI can help you check and prepare these prerequisites.

The plugin stores runs in `~/.agy-bridge/plugin-runs/` outside its installation
folder. Its task panel supports live activity, conversation continuation and local
cancellation. CLI and skills remain usable if MCP is unavailable.
See [plugin installation and updates](skills/agy-setup/references/plugin-installation.md).

Maintainers: [build and validate the marketplace package](docs/marketplace.md)
before pushing a release. A local change is not available at the GitHub URL until pushed.

## What you can ask your AI to do

**The commands below are included in the installed skills.** Tell your AI what you want; it can choose and run the appropriate commands for you. You do not need to type them yourself. Login or system permissions may still need your interaction.

| Command | What it does | Example request to your AI |
| --- | --- | --- |
| `setup` | Installs the standalone runtime and coordinator skills; repeatable without overwriting conflicting customizations. | "Install AGY Bridge and set up its skills." |
| `doctor` | Checks Node.js, AGY CLI compatibility, and Windows viewer prerequisites. | "Check my AGY Bridge environment." |
| `doctor --live` | Makes an isolated real AGY request to verify connectivity and execution. | "Verify that AGY can actually run a task." |
| `run` | Sends the coordinator's task to AGY unchanged and saves execution evidence. | "Have AGY implement this feature and run the tests." |
| `resume` | Continues an earlier AGY conversation using its ID or saved run. | "Continue the last AGY conversation and fix the failing tests." |
| `run --worktree` | Starts a task on a new branch in a separate Git worktree; saved-run continuation reuses it. | "Have AGY work in an isolated checkout." |
| `diff` | Reads tracked changes against the task's starting commit and lists untracked files. | "Review the changes from this isolated task." |
| `status` | Reports a run's recorded status and whether its process is still alive. | "What is the current status of the AGY run?" |
| `cancel` | Requests that the active bridge controller stop its local AGY process. | "Stop this AGY run and keep its logs." |
| `watch --follow` | Follows new response text and tool activity in the terminal. | "Follow this run's progress." |
| `transcript` | Reads the saved prompt and a readable summary of emitted conversation events. | "Show me the conversation from this AGY run." |
| `view` | Opens a live native Windows viewer; exports HTML on other platforms. | "Open the conversation viewer for this task." |
| `view --html` | Exports a self-contained HTML transcript for local viewing. | "Export this conversation as HTML." |

### Isolated Git tasks

Ask your AI to use `run --worktree` (optionally `--base <commit>`). Each task gets
a separate directory under `~/.codex/worktrees/` and a `codex/agy-<uuid>` branch.
Continuation with `--from-run` reuses that directory. Original uncommitted changes,
dependencies, and local files such as `.env` are not copied. This is an independent
checkout, not a permission sandbox; task prompts remain unchanged.

The widget's **Worktree diff** tab offers a file list, addition/deletion counts,
line numbers, and colored changes against the starting commit;
use **Refresh diff** to update it. This includes tracked commits and pending edits,
while untracked files are listed by name only. Large output is truncated and marked.
Diff viewing uses no model quota. Integration and cleanup remain with your AI:
branches and worktrees are retained after completion, cancellation, or failure.
See the [worktree skill reference](skills/agy-coordinator/references/worktrees.md).

### Conversation viewer

On Windows, `run`, `resume`, and `view` use one PowerShell/WPF workbench per local user session. Later calls switch the existing window to the requested run instead of opening another workbench. Runs visited in that window remain accessible in its sidebar, including across workspaces. It refreshes during execution and supports selectable text, follow scrolling, expandable tool details, and Markdown replies: headings, emphasis, lists, quotes, code blocks, and basic tables. Expand **Markdown source** to see the original reply.

Closing the window does not stop AGY. Your AI can use `--no-window` for unattended runs or `view --html` for HTML export. Native windows require Windows PowerShell 5.1 with WPF; terminal commands and HTML export are available on other platforms.

The workbench groups nearby runs from the same workspace by conversation. Saved turns appear together in order, and follow-ups target the latest available turn. After a run completes successfully, type a follow-up and click **Send** or press **Ctrl+Enter**; **Enter** inserts a newline. Each submission preserves your text unchanged in a separate run. Sending is disabled while launching or running, for incomplete/failed/cancelled runs, and when the conversation ID is missing.

The activity row shows elapsed time, last activity and the current tool. **Stop** requests local cancellation for runs started by a supporting bridge version; closing the window still leaves AGY running. Local cancellation does not prove that the remote service or its tools stopped. New events are read incrementally, and unchanged message controls remain intact during updates.

Drafts are saved separately for each workspace and conversation, restored when switching or reopening, and cleared when a submission is accepted locally. They are stored as local plaintext under `~/.agy-bridge/workbench/drafts/`; moving run records to `.deleted-runs/` does not erase drafts. Tool cards show the command or file path, recorded duration, and a short output/error summary without expanding; **Full tool details** retains the complete recorded event history. Displayed commands are never executed by clicking a card.

Right-click a sidebar run and choose **Delete local run...** to remove a stopped run from the list after confirmation. Its folder moves to `.deleted-runs/` beside the run folders, so the files remain recoverable. This does not delete the AGY conversation or other turns. Running runs and pending submissions cannot be deleted. To restore a record, move its folder back beside the other runs; this is a local holding folder, not the Windows Recycle Bin.

## Documentation for coordinators and manual use

- [Setup skill](skills/agy-setup/SKILL.md): installation, prerequisite checks, login handoff, and verification.
- [Coordinator skill](skills/agy-coordinator/SKILL.md): task execution, progress tracking, resuming, and result inspection.
- [Installation reference](skills/agy-setup/references/installation.md): setup commands and diagnostics.
- [Command reference](skills/agy-coordinator/references/commands.md): flags, manual command examples, run files, and status interpretation.
- [Native AGY discovery](skills/agy-coordinator/references/agy-cli.md): official documentation, installed CLI help, and capabilities beyond the bridge.

`setup` installs the runtime under `~/.agy-bridge/install` by default and generates skill launchers, so PATH changes are unnecessary. The coordinator selects the appropriate host skill directory. Setup does not itself install Node.js or AGY, authenticate, or change global settings.

## Local records and usage

AGY Bridge runs on your computer; AGY uses its cloud service and account quota.
Viewing saved conversations and diffs does not consume model quota.

Runs are saved in `~/.agy-bridge/plugin-runs/` for the plugin, or
`<workspace>/.agy-runs/` for standalone use. Records remain until you remove them,
including after uninstalling the plugin. Keep earlier runs to retain conversation history.

Closing the viewer leaves tasks running; use **Cancel** to stop a task.
Your AI can handle reviewing results, integrating changes, and cleaning up old records.

## License

MIT. See [LICENSE](LICENSE).
