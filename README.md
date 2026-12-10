# AGY Bridge

Let Codex and other coding coordinators call the Antigravity (`agy`) CLI, follow its live progress, resume a conversation, and inspect a readable transcript.

The coordinator owns the task and its prompt. AGY Bridge passes that prompt through as supplied; it does not write or rewrite prompts.

## Requirements

- Node.js 20 or later
- Antigravity CLI (`agy`) installed and authenticated

## Quick start

### Ask your coordinator to set it up

Give an AI coding coordinator with local terminal and file access the following message. A chat-only AI can explain the steps, but cannot install software on your computer.

**Copy and send to your AI:**

```text
Please install AGY Bridge from https://github.com/pisai00/Agy-Agent-Bridge
Read README.md and skills/agy-setup/SKILL.md first. Check prerequisites,
install the bridge and its skills into the appropriate directory for your
coordinator host, and run doctor --live using the installed launcher.
Preserve existing settings and customizations. If login or a permission
requires my interaction, tell me the specific step, then continue validation.
Report the installed command and what was actually verified.
```

**繁體中文版本：**

```text
請幫我安裝 https://github.com/pisai00/Agy-Agent-Bridge
先閱讀 README.md 與 skills/agy-setup/SKILL.md，檢查環境，安裝 Bridge，
並將附帶的 skills 安裝到適合你的協調者目錄。
使用安裝後的啟動器執行 doctor --live，驗證真實 AGY 回應。
保留既有設定與自訂內容；需要我登入或授權時，告訴我具體步驟，再繼續驗證。
最後回報可用的啟動指令，以及實際通過哪些檢查。
```

The coordinator follows [the setup skill](skills/agy-setup/SKILL.md). Authentication and operating-system permissions may still need your interaction. Live verification makes a real AGY request and may consume quota. The setup command does not itself install Node.js or AGY, log in, or change global settings.

### Terminal installation (for coordinators or manual use)

Obtain a checkout first (or reuse an existing checkout):

```sh
git clone https://github.com/pisai00/Agy-Agent-Bridge.git
cd Agy-Agent-Bridge
```

From a checkout, it can run:

```text
node bin/agy-bridge.mjs doctor
node bin/agy-bridge.mjs setup --skills-dir <your-host-skill-directory>
```

Replace `<your-host-skill-directory>` with the actual skill directory configured for your coordinator. The name is a placeholder, not a literal path. Omit `--skills-dir` to install only the standalone runtime and bundled skills without changing host discovery.

`setup` defaults to `~/.agy-bridge/install` and returns an absolute command to use. It installs `agy-coordinator` and `agy-setup` with their own launchers; PATH changes are unnecessary. Use the returned command with `doctor --live` for a real AGY response check (may consume quota). Existing customizations are preserved: conflicting files cause setup to stop before writing. Node.js and AGY installation/login are separate prerequisites; the setup skill helps the coordinator handle them using the intended publisher's instructions.

### Run a task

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
