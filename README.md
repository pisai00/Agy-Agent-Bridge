# AGY Bridge

Let Codex and other coding coordinators call the Antigravity (`agy`) CLI, follow its live progress, resume a conversation, and inspect a readable transcript.

The coordinator owns the task and its prompt. AGY Bridge passes that prompt through as supplied; it does not write or rewrite prompts.

## Requirements

- Node.js 20 or later
- Antigravity CLI (`agy`) installed and authenticated

## Quick start

Run a task from the project directory:

```powershell
node .\bin\agy-bridge.mjs run `
  --cwd "D:/work/my-project" `
  --prompt-file "D:/work/my-project/task.txt"
```

The bridge starts AGY in headless `stream-json` mode and writes a unique run folder under `.agy-runs/`. On Windows, it automatically opens a native live conversation window; use `--no-window` for unattended runs. Closing the window does not stop AGY. It also shows response text and tool activity in the terminal while saving the raw event stream, prompt, stdout, stderr, and manifest.

## Inspect a conversation

```powershell
# Follow an active run from another terminal
node .\bin\agy-bridge.mjs watch --run-dir "D:/work/my-project/.agy-runs/<run-id>" --follow

# Read the saved transcript
node .\bin\agy-bridge.mjs transcript --run-dir "D:/work/my-project/.agy-runs/<run-id>"

# Open the native Windows conversation window
node .\bin\agy-bridge.mjs view --run-dir "D:/work/my-project/.agy-runs/<run-id>"
```

`view` opens an independent PowerShell/WPF window on Windows, with live refresh, selectable conversation text, expandable tool details, and follow scrolling. Windows PowerShell 5.1 with WPF is required. Use `view --html --run-dir <run-dir>` to export `transcript.html`; HTML export is also the default on other platforms. Window diagnostics are saved to `viewer.log` in the run directory.

## Resume a conversation

```powershell
node .\bin\agy-bridge.mjs resume `
  --cwd "D:/work/my-project" `
  --from-run "D:/work/my-project/.agy-runs/<previous-run-id>" `
  --prompt-file "D:/work/my-project/follow-up.txt"
```

The prior manifest supplies AGY's conversation ID. If the previous run did not complete cleanly, inspect it first; `--force` is available when you intentionally choose to continue.

## Add the coordinator skill

Copy [`skills/agy-coordinator`](skills/agy-coordinator) into the skill directory your coding coordinator supports. The skill documents the available commands, how to track a run, and how to retrieve an AGY transcript.

## Reference commands

```powershell
agy -p "<prompt supplied by the coordinator>" --output-format stream-json
agy -p "<follow-up supplied by the coordinator>" --conversation "<conversation-id>" --output-format stream-json
agy --input-format stream-json --output-format stream-json
```

See [`docs/commands.md`](docs/commands.md) for more examples and details.

## Local data and safety

Run folders can contain prompts, source code excerpts, tool arguments, and command output. Keep `.agy-runs/` out of source control and treat transcripts as sensitive. AGY Bridge starts processes with argument arrays and `shell: false`, refuses to reuse a run folder, and blocks concurrent writers to a resumed conversation.

The bridge reports process and AGY result status. A successful run does not prove the code changes are correct; the coordinator should inspect AGY's work.

## License

MIT. See [LICENSE](LICENSE).
