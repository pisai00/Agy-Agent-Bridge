# Installation and diagnostics

Carry the user's setup request through installation and verification. The bridge manages invocation and evidence; preserve coordinator-authored task prompts unchanged.

## Locate and diagnose

For an installed copy, call `node <agy-setup-skill-directory>/scripts/agy-bridge.mjs doctor`. When using a source checkout, call `node <checkout>/bin/agy-bridge.mjs doctor`. Resolve placeholders to actual absolute paths. Do not assume the npm name is published or `agy-bridge` is on PATH.

If no checkout exists, obtain the project from `https://github.com/pisai00/Agy-Agent-Bridge` in a user-appropriate local directory. Check the repository instructions before running it. Node.js 20+ and AGY CLI are prerequisites. If either is missing, use the publisher's current official installation instructions and the host's available installation tools within the user's authorization; do not invent download URLs or silently install a similarly named package. If Node is absent, diagnose it with the shell before invoking the bridge.

For AGY's documented commands and linked installation/authentication guides, start with the [official CLI reference](https://antigravity.google/docs/cli/reference/). Once AGY is present, use `agy --help` or `agy help <subcommand>` to check local capabilities. `agy install` configures shell/PATH integration for an existing CLI; it is not a way to obtain a missing executable. Consult only the relevant command help rather than running configuration commands to discover their behavior.

`doctor` checks local executable availability and WPF. It does not prove login. Credential, network, and quota errors in a sandbox do not establish that the normal user session is logged out. Retry in the authorized local user environment when available.

## Install

Determine the host's actual skill directory from its environment or documented configuration; ask only if it cannot be determined. Then run:

```text
node <checkout>/bin/agy-bridge.mjs setup --skills-dir <host-skill-directory>
```

The default runtime destination is `~/.agy-bridge/install`; use `--install-dir <directory>` for a user-selected destination. Setup copies the runtime and installs `agy-coordinator` and `agy-setup` with launchers pointing to that runtime. It returns absolute paths and a command array. Use these rather than relying on PATH. Repeating setup is safe for unchanged managed files. If a destination was customized or conflicts, preserve it and choose a new destination or review the differences with the user; do not delete customizations to make installation succeed.

Omitting `--skills-dir` installs only the runtime and bundled skills without changing host discovery. Setup rejects symlinked or conflicting destinations and preserves unrelated files.

Setup does not change global PATH, AGY settings, credentials, model preferences, or host configuration. Use the host's documented skill reload mechanism if newly installed skills are not discovered in the current chat. Installation alone does not verify host discovery.

## Verify and hand off

Use the returned installed command to run `doctor --live` when the user's setup request includes end-to-end verification. This makes a real AGY request, may consume quota, and saves diagnostic evidence in a temporary directory. It uses its own diagnostic prompt, not a rewritten user task. Inspect the report and evidence before concluding readiness.

If authentication or a system permission requires user interaction, identify the concrete required step, let the user complete it, then continue verification. Do not collect credentials in chat. A live failure requires diagnosis, not an automatic login reset.

On Windows, run/resume opens a native viewer by default; use `--no-window` for unattended work. To verify visible output, open the live diagnostic run with `view --run-dir <evidence-directory>/run`. Other platforms use HTML export. Report what was installed, the usable command, what verification passed, and any remaining user action. Do not claim resume or visible-window behavior was checked unless actually tested.

## Diagnostic output

`doctor` emits JSON diagnostics for Node, the AGY executable and Windows WPF. `--agy <path>` selects an executable. A normal doctor check is local and does not verify authentication. `doctor --live` runs an isolated diagnostic turn with a fixed diagnostic prompt, a bounded timeout, no automatic window, and retained temporary evidence. Failure is not automatically classified as logout. Exit code is nonzero if a required check fails; WPF absence is a warning because terminal/HTML workflows remain available.
