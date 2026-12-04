# Profiles

Profiles map the runner's generic placeholders to the argument syntax of a specific command-line agent. Copy `command-template.example.json` and replace every placeholder command and option with values documented by the agent CLI you use.

Keep profiles free of API keys, tokens, and other credentials. Use the CLI's normal authentication or your environment's secret manager. If you contribute a provider-specific profile, document which CLI version it targets and avoid including credentials or private endpoints.
