# Hook input fixtures

`copilot-cli/` holds hook inputs recorded from GitHub Copilot CLI 1.0.126 on Windows (repository hooks that write
their stdin to a file). Only values that identify a machine or hold text of a prompt are replaced: the session id,
the folder, the transcript path, the timestamp and the prompt (`PROMPT`). The two `-after-block` files are the
inputs of the run in which agentStop answered `{"decision":"block","reason":"X"}`: Copilot then sends
userPromptSubmitted with the reason as the prompt, and a second agentStop with `stop_hook_active` true.
`preToolUse-mcp-live_check.json` is a call of the tool `live_check` of a local MCP server named `norma`.

`vscode/` is NOT recorded: it follows the documented snake_case shape of the VS Code agent hooks. Record it with
`code serve-web` and a signed-in Copilot Chat when that is possible.
