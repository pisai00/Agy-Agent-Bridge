# AGY CLI discovery and official documentation

Read this reference when the task needs AGY capabilities beyond the bridge commands, model/quota discovery, or the authoritative CLI/event specification. This is a lookup guide, not a frozen copy of the vendor manual. Links and help syntax were checked on 2026-12-10.

## Sources to consult

- [Official CLI reference](https://antigravity.google/docs/cli/reference/): flags, subcommands, and interactive CLI behavior.
- [Official headless reference](https://antigravity.google/docs/cli/headless/): print mode, streaming input/output, structured results, and event fields.
- [Official command cheat sheet](https://antigravity.google/docs/cheatsheet/): features by surface, slash commands, and customization entry points.

For exact syntax supported by the user's installed executable, inspect its built-in help first. Use the official documentation for semantics and examples; if they disagree, report the version/capability mismatch rather than assuming the online feature exists locally. Do not silently update AGY to resolve a mismatch.

```text
agy --help
agy help <subcommand>
agy conversations list --help
agy mcp list --help
```

Replace `agy` with the user's selected executable when appropriate. `agy help plugin` gives the plugin command overview; the checked build rejects `agy plugin list --help`, so do not assume every leaf command supports a help flag. To inspect a service command, use its help form rather than starting the service.

## Capability map

The following command families were observed in local help. Read the relevant help before choosing flags or making changes; availability may differ by installation.

| Need | Discovery entry point | What to look for |
| --- | --- | --- |
| Model selection | `agy help models`, then `agy models` | Available model identifiers; do not hardcode a model list. |
| Account quota | `agy help usage`, then `agy usage --json` | Current quota information; network/credential failures are not proof of logout. |
| Agent selection | `agy help agents`, then `agy agents` | Available agents to use with `--agent`. |
| Saved conversations | `agy help conversations` | `list`, `clean`, and `compact`; read leaf help for filters and backup behavior. |
| MCP connections | `agy help mcp` | Inspect configurations with `list`; add/remove/enable/disable alter configuration. |
| Plugins | `agy help plugin` | Listing, validation, installation, imports, and enable/disable operations. |
| Editor/client protocol | `agy help acp` | ACP stdio server options; this is not an MCP server. |
| Remote Control | `agy help remote-control` | Status, start, and stop of the remote-control service. |
| Remote agents/projects | `agy --help` and official CLI reference | `--remote-agent`, `--project`, and `--new-project`. |
| CLI maintenance | `agy help changelog`, `agy help update`, `agy help install` | Release notes, updating, and shell/PATH configuration. `install` configures an existing CLI. |
| Advanced headless IO | `agy --help` and official headless reference | `--input-format stream-json`, `--json-schema`, output formats, and terminal result fields. |
| Session options | `agy --help` | Additional workspace directories, session-only `--settings`, sandbox and permission options. |

Model, agent, and quota queries may contact services. Read-only inspection does not authorize unrelated configuration changes. Apply the user's requested scope to plugin/MCP changes, conversation cleanup, updates, permissions, and remote services. Do not start a daemon, delete history, or change permission settings merely to discover what a command does.

## Bridge coverage

Use [commands.md](commands.md) for the bridge's supported interface. It currently forwards `--model`, `--agent`, `--effort`, `--mode`, and `--print-timeout`, selects AGY with `--agy`, and manages explicit conversation IDs through `resume`. It fixes output to `stream-json` and records each invocation in its own run directory.

The bridge does **not** expose a generic passthrough for arbitrary AGY flags or wrap the command families above. In particular, ACP, remote execution/control, schema-constrained output, streaming stdin, and session-only settings are not bridge features simply because AGY supports them. Inspect bridge `help` before passing a flag.

For an authorized native AGY operation not covered by the bridge, invoke AGY directly with verified arguments and explain that bridge logging, viewer startup, and conversation locks will not apply. Do not run a direct writer against a conversation while a bridge turn is active. Preserve task text unchanged and use literal argument passing; discovering a feature is not a reason to rewrite the coordinator's prompt.

## Interactive commands and customizations

The official cheat sheet also routes to skills, rules, custom subagents, hooks, plugins, and MCP documentation. These are AGY's own customization mechanisms; this repository's coordinator skills belong to the host AI that calls AGY.

Interactive slash commands are distinct from shell subcommands. Check their documented surface and headless support before use. Do not assume `agy <slash-command-name>` exists or send a slash-command probe as a user task just to obtain help. Consult the official references without changing the user's AGY customizations.
