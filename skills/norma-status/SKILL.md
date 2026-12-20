---
name: norma-status
description: Shows the state of Norma for this Copilot session. Use it when the user asks if Norma is on, why a commit was refused, who is signed in, or which repository Norma checks. It shows the Norma account, the organization, the plugin version, the repository of the current folder and whether Norma knows it, and the result of the last live check.
---

# Norma status

Run the status command of the Norma plugin and tell the user what it prints, in plain words.
The command only reads the state. It never starts a login and never prints a token.

## Find the plugin folder

The plugin folder is two folders above the folder of this file (`skills/norma-status/SKILL.md`).
The script is in the `scripts` folder of the plugin folder.
Do not use the variable `COPILOT_PLUGIN_ROOT`: it is empty in the shell of the agent.

## Run the command

Replace `<plugin folder>` with the full path of the plugin folder.

- On macOS and Linux run: `bash "<plugin folder>/scripts/norma-hook.sh" status`
- On Windows run: `powershell -NoProfile -ExecutionPolicy Bypass -File "<plugin folder>\scripts\norma-hook.ps1" status`

Run the command in the folder of the repository that the user works in. Norma finds the repository from the `origin` remote of that folder.
Run only the word `status`. Do not run the hook events (`sessionStart`, `userPromptSubmitted`, `agentStop`, `preToolUse`).

## Tell the user the result

Show every line of the output, one by one, in plain words. The lines tell:

- the Norma account and the organization that is signed in, or that nobody is signed in;
- the version of the plugin;
- the repository of the current folder, and whether Norma knows it;
- what happens when Norma cannot check;
- the result of the last live check on this machine, or that there is none yet.

Do not hide a line and do not add facts that the output does not show.

## When the command cannot run

- If the script is not found, say that the Norma plugin scripts are not installed in that folder, and name the folder that you tried.
- If Windows PowerShell says that the execution policy blocks the script, say that the policy of the machine blocks the Norma hooks and that code is not checked. A Group Policy or an AllSigned policy needs a change by the IT team of the user.
