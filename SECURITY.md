# Security

Report security issues privately to the repository maintainer rather than opening a public issue.

AGY Bridge starts the local `agy` executable with `shell: false`. Prompts, source code, tool arguments, and logs may contain sensitive information. Run data is written into the project workspace by default; review it before sharing and keep `.agy-runs/` out of source control.
