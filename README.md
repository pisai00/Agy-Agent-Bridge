# AGY Bridge

Let Codex and other coding coordinators call the Antigravity (`agy`) CLI, follow its progress, resume conversations, and inspect responses and tool activity.

The coordinator owns the task and its prompt. AGY Bridge passes that prompt through unchanged.

## Install with your AI

Copy this message to your AI:

> Please read this project's installation instructions, install it, and verify it works: https://github.com/pisai00/Agy-Agent-Bridge

Your AI needs local terminal and file access. It can follow the [setup skill](skills/agy-setup/SKILL.md) to check prerequisites, install the bridge and skills, and verify a real AGY response. Login or permission prompts may need your interaction; live verification may consume AGY quota.

Requirements: Node.js 20+ and an installed, authenticated AGY CLI. Your AI can help you check and prepare these prerequisites.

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
| `watch --follow` | Follows new response text and tool activity in the terminal. | "Follow this run's progress." |
| `transcript` | Reads the saved prompt and a readable summary of emitted conversation events. | "Show me the conversation from this AGY run." |
| `view` | Opens a live native Windows viewer; exports HTML on other platforms. | "Open the conversation viewer for this task." |
| `view --html` | Exports a self-contained HTML transcript for local viewing. | "Export this conversation as HTML." |

### Conversation viewer

On Windows, `run` and `resume` automatically open an independent PowerShell/WPF window. It refreshes during execution and supports selectable text, follow scrolling, expandable tool details, and Markdown replies: headings, emphasis, lists, quotes, code blocks, and basic tables. Expand **Markdown source** to see the original reply.

Closing the window does not stop AGY. Your AI can use `--no-window` for unattended runs or `view --html` for HTML export. Native windows require Windows PowerShell 5.1 with WPF; terminal commands and HTML export are available on other platforms.

The workbench sidebar lists nearby runs from the same workspace. After a run completes successfully, type a follow-up and click **Send** or press **Ctrl+Enter** to continue the same AGY conversation; **Enter** inserts a newline. The window switches to the new run and follows its progress. Each submission preserves your text unchanged in a separate run. Sending is disabled while launching or running, for incomplete/failed runs, and when the conversation ID is missing.

## Documentation for coordinators and manual use

- [Setup skill](skills/agy-setup/SKILL.md): installation, prerequisite checks, login handoff, and verification.
- [Coordinator skill](skills/agy-coordinator/SKILL.md): task execution, progress tracking, resuming, and result inspection.
- [Installation reference](skills/agy-setup/references/installation.md): setup commands and diagnostics.
- [Command reference](skills/agy-coordinator/references/commands.md): flags, manual command examples, run files, and status interpretation.
- [Native AGY discovery](skills/agy-coordinator/references/agy-cli.md): official documentation, installed CLI help, and capabilities beyond the bridge.

`setup` installs the runtime under `~/.agy-bridge/install` by default and generates skill launchers, so PATH changes are unnecessary. The coordinator selects the appropriate host skill directory. Setup does not itself install Node.js or AGY, authenticate, or change global settings.

## Local records and limitations

Run folders default to `.agy-runs/` and can contain prompts, source excerpts, tool arguments, and output. Keep them out of source control and treat transcripts as sensitive.

Each run preserves the events emitted by AGY for that invocation. Resuming does not automatically retrieve all previous conversation history; retain earlier runs. The native viewer supports a Markdown subset, does not load images or execute HTML, and shows local file-link targets without launching them.

The bridge records process and AGY result status. The coordinator remains responsible for reviewing the work; a successful status alone does not prove correctness.

## License

MIT. See [LICENSE](LICENSE).
