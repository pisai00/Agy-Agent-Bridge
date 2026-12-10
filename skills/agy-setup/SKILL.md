---
name: agy-setup
description: Install, diagnose, or repair AGY Bridge and its coordinator skill when a user asks to set up AGY delegation or troubleshoot the local bridge environment.
---

# AGY Bridge setup

Carry the user's setup request through installation and verification while preserving existing settings and customizations.

Read [references/installation.md](references/installation.md) for prerequisite installation, destination selection, managed-file conflicts, host discovery, and live diagnostics. It contains the installation commands and troubleshooting details.

## Entry point and workflow

- When installed as a marketplace plugin, read [references/plugin-installation.md](references/plugin-installation.md). The runtime and skills are already bundled: check prerequisites with the packaged launcher instead of installing duplicate standalone skills. Live verification is optional and consumes AGY quota.
- From a checkout, use `node <checkout>/bin/agy-bridge.mjs`. For an installed copy, use `node <this-skill-directory>/scripts/agy-bridge.mjs`. Resolve absolute paths instead of relying on PATH or an assumed npm release.
- Run `doctor` for local checks. Use `setup` from a source checkout with the host's actual skill directory; preserve the returned installed command and paths.
- For end-to-end verification, run the installed command with `doctor --live`. This makes a real AGY request and may consume quota. Report the checks actually performed and remaining user actions.
- A sandbox credential or network failure does not prove the user's normal AGY session is logged out. Diagnose before resetting login; let the user handle authentication or permissions when required.

The bridge handles invocation and evidence, not task authoring. Preserve coordinator-authored prompts unchanged.
