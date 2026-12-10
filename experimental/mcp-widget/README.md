# AGY task panel experiment

This optional prototype is separate from the CLI runtime and installer. It uses
the official MCP and MCP Apps SDKs. It displays AGY activity and offers explicit
continuation and cancellation through the existing Bridge CLI. It does not use
Antigravity's private API or implement tool approvals.

## Run

From this directory:

```sh
npm ci --ignore-scripts
npm run build
npm test
```

Register `node /absolute/path/to/server.mjs --run-dir /absolute/path/to/run`
as a local stdio MCP server in a compatible host. The run must contain
`manifest.json`, `prompt.txt`, and `events.ndjson`. The server is bound to that
initial run and its continuations; tools accept no file paths. Registration exposes the prompt and
tool output to the host. Choose a run appropriate to share with your coordinator.

Call `show_agy_transcript`. Compatible MCP Apps hosts should render its HTML
resource. The widget refreshes every two seconds while visible, or on **Refresh**.
Updates preserve open tool details; identical snapshots avoid rebuilding cards.
Without MCP Apps support, only the tool's text/structured data will be available.
There is no standalone HTTP server or browser-panel fallback.

For isolated live tests, use `--runs-root /absolute/path/to/test-runs` instead
of `--run-dir`. The widget waits for a run, then follows the newest immediate
run directory by creation time. Hidden folders and linked directories are
excluded. Scope this root to records appropriate to share with the host.
After sending a continuation, the panel stays with that new run.
In Codex, the widget's **Open app in tab** control opens the same MCP app in
the right panel, alongside the coordinator chat.
On connection, the widget requests the host's expanded (`fullscreen`) display
mode once if offered. The host controls the surface and may reject automatic
expansion; in that case the inline panel and manual expand control remain usable.
Polling never repeats the expansion request.

## Continue and cancel

Enter a message and choose **Send to AGY**, or press Ctrl/Command+Enter.
The server saves the exact UTF-8 input under the selected run's
`widget-submissions/` folder and launches `resume --from-run` into a unique
sibling directory with `--no-window`. It preserves workspace, CLI executable,
state directory and explicit model/agent settings. Only completed conversations
can resume; uncertain or cancelled runs are never force-resumed. The panel keeps
up to 30 linked prior turns from the same scoped folder and conversation.
Duplicate request IDs are deduplicated during the server session. A failed
request retains the input; inspect the transcript before retrying an ambiguous
network failure. Drafts persist while this widget remains mounted.

**Cancel task** requests cancellation only for the currently displayed run and
shows **Cancelling** until its controller records completion. It preserves logs
and stops the local CLI process tree; remote service/tool termination remains
unverified. Closing the panel or MCP server does not cancel a detached task.

The two mutation tools are app-only and operate on a server-selected run ID.
The UI rechecks capabilities after every refresh; the server rejects stale IDs,
parallel submissions, inactive controllers and unsupported states. A restarted
host must reload the MCP server to discover newly added tools.

Live validation on 2026-12-10: two real AGY CLI runs read sample orders,
executed separate statistics and verification commands, and returned three
orders with total quantity 40. The rendered widget automatically changed from
an active command to verification and completed results, without manual refresh.
The right-panel app also displayed the resulting transcript and tool output.
The control backend was then verified through an SDK MCP client with one real
continuation: the conversation ID was preserved, an active command was observed,
and cancellation reached `cancelled` while retaining 17 transcript cards.
The new composer and cancellation buttons still require verification in the
desktop host after it reloads the updated MCP tool registration.

## Prototype limits

- One selected task at a time; no task picker or new-conversation button yet.
- Safe literal text display, including Markdown source; no rich Markdown yet.
- 8 MiB event-file limit; malformed complete events are counted, partial last
  lines are deferred. This prototype rereads bounded files on refresh.
- Controller liveness is checked locally; remote liveness is not verified.
- MCP transport/resource tests do not prove that a particular desktop host
  actually renders the widget. Verify host rendering separately.
- No changes to the existing CLI or native viewer.
