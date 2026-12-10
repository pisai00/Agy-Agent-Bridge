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
| `status` | Reports a run's recorded status and whether its process is still alive. | "What is the current status of the AGY run?" |
| `cancel` | Requests that the active bridge controller stop its local AGY process. | "Stop this AGY run and keep its logs." |
| `watch --follow` | Follows new response text and tool activity in the terminal. | "Follow this run's progress." |
| `transcript` | Reads the saved prompt and a readable summary of emitted conversation events. | "Show me the conversation from this AGY run." |
| `view` | Opens a live native Windows viewer; exports HTML on other platforms. | "Open the conversation viewer for this task." |
| `view --html` | Exports a self-contained HTML transcript for local viewing. | "Export this conversation as HTML." |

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

## Local records and limitations

### Execution, resources, and usage precautions

The Bridge CLI, MCP server, task panel, and native viewer run on the user's
computer. AGY still connects to its cloud service for model inference; this is
not an offline or locally hosted model. Task content sent to AGY is subject to
that service's account settings and data handling.

| Resource | Usage |
| --- | --- |
| CPU and memory | Node.js, the MCP server, and the viewer use local resources. Builds, tests, and other commands launched by AGY can use substantially more. Resource usage has not been benchmarked. |
| Disk | Prompts, conversation events, and tool output accumulate in local run folders. There is no automatic retention period or cleanup. |
| Network and quota | Running or resuming AGY uses its service and account quota. Viewing saved records or refreshing the widget does not invoke a model. Live diagnostics do consume quota. |
| GPU | The bridge itself does not require a GPU. Tasks that launch GPU-dependent software may use one. |

- **Local permissions:** AGY commands can read or modify files and run programs
  according to the user's AGY permissions and execution environment. Review task
  scope and use an isolated workspace for experiments. The plugin does not change
  AGY's permission settings.
- **Sensitive records:** Logs may contain private source code, prompts, tool
  arguments, and command output. Keep them out of source control and inspect
  them before sharing. A displayed transcript is also exposed to the host app.
- **Stopping tasks:** Closing the widget, native viewer, or MCP server does not
  cancel a detached task. Use Cancel or the CLI `cancel` command. Cancellation
  stops the local process; remote service/tool termination remains unverified.
- **Connection failures:** A failed or lost Send response does not mean the task
  failed to start. Check run records and status before retrying to avoid duplicate
  work. CLI inspection and control remain available if MCP is unavailable.
- **Retention:** Uninstalling the plugin leaves run records intact. Remove old
  records deliberately when no longer needed; removing prior turns also removes
  that portion of the local transcript history. Native-viewer drafts are stored
  separately, as described above.

Standalone run folders default to `<workspace>/.agy-runs/`; the marketplace
plugin defaults to `~/.agy-bridge/plugin-runs/` outside its installation cache.
An explicit `--run-dir` overrides the destination.

Each run preserves the events emitted by AGY for that invocation. The workbench combines available sibling records with the same workspace and conversation ID; it does not download missing history or search arbitrary directories. Retain earlier runs to keep the full local transcript. The native viewer supports a Markdown subset, does not load images or execute HTML, and shows local file-link targets without launching them.

The bridge records process and AGY result status. The coordinator remains responsible for reviewing the work; a successful status alone does not prove correctness.

## License

MIT. See [LICENSE](LICENSE).
