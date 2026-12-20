---
name: norma-status
description: Shows whether Norma is connected for this Copilot session and which account and repository it checks. Use it when the user asks if Norma is on, why a commit was blocked, or who is signed in.
---

# Norma status

Run the status script of the Norma plugin and report its output to the user in plain words.
The plugin folder is the value of the variable `COPILOT_PLUGIN_ROOT`. The script lives in its `scripts` folder.

- On macOS and Linux run: `bash "$COPILOT_PLUGIN_ROOT/scripts/norma-hook.sh" status`
- On Windows run: `powershell -NoProfile -ExecutionPolicy Bypass -File "$env:COPILOT_PLUGIN_ROOT\scripts\norma-hook.ps1" status`

The script prints the plugin version, the login state, the repository remote, what happens when Norma cannot check, and the answer of the Norma server (`GET /api/v1/plugin/copilot/status`, asked only when the user is logged in).
If the variable is empty or the script is not found, say that the Norma plugin scripts are not installed yet.

When the first line says `Managed policy hooks: active`, the managed install (MSI or PKG) runs the checks and the plugin hooks stand down. The version, the login issuer and the server shown are then those of the managed install, not of the plugin copy.
