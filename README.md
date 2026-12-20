# Norma plugin for GitHub Copilot

Quality Clouds makes this plugin and Norma. This plugin runs Norma Livecheck on the code that GitHub Copilot agents write.

## What the plugin does

The plugin adds hooks to GitHub Copilot. The hooks run two live checks:

- At the end of each agent turn, the plugin checks the files that the agent changed. It sends only the files that git tracks or stages. Norma reports only the new issues, compared with `HEAD`. When it finds new issues, it tells the agent to fix them in one more turn. After 3 rounds of feedback in one turn, the end-of-turn check lets the turn end.
- Before each agent commit, the plugin checks the staged files. When it finds new issues, it refuses the commit. The check before a commit has no round limit: the commit stays refused until the issues are fixed.

The plugin also has:

- A filtered Norma MCP server at `https://api.qualityclouds.ai/mcp/x/hooks`. It has no `live_check` tool and no `register_applied_actions` tool, because the hooks do those jobs.
- The skill `norma-status`. It shows the state of Norma for the current folder.

## Quality Clouds makes this plugin and Norma

Quality Clouds is the publisher of the plugin and of the Norma service that the plugin calls. The source code of the plugin is in this repository: <https://github.com/qualityclouds/norma-copilot>. For Norma, see <https://qualityclouds.com/documentation/norma/getting-started/>.

The plugin never downloads or runs other code. It runs only the scripts that are in the plugin folder.

## Requirements

- A Norma account in an organization whose plan includes Livecheck.
- The repository is imported in Norma. Norma matches it by the `origin` remote of the local repository. See <https://qualityclouds.com/documentation/norma/repositories>.
- GitHub Copilot CLI or the agent plugins of Visual Studio Code. The folder must be a trusted folder for Copilot, because Copilot runs plugin hooks only in trusted folders.
- Windows: Windows PowerShell 5.1 and git. macOS and Linux: bash, git and curl.

## Install

Copilot CLI, from the `awesome-copilot` marketplace:

    copilot plugin install norma@awesome-copilot

Copilot CLI, from the marketplace of this repository:

    copilot plugin marketplace add qualityclouds/norma-copilot
    copilot plugin install norma@norma-copilot

Visual Studio Code: use the agent plugins view and install `norma`. See <https://code.visualstudio.com/docs/copilot/customization/agent-plugins>.

To update the plugin:

    copilot plugin update norma

For the commands of Copilot, see <https://docs.github.com/en/copilot>.

## First login

The first time that a hook runs, the plugin starts a device login. It shows a code and an address on `account.qualityclouds.com`. Open the address, sign in to Norma and approve the plugin. The consent screen asks you to allow "Run Livecheck on your code". You give this consent one time. The plugin then keeps a token on this machine. The token needs no new login until it is revoked or until the idle limits of the Norma login end it. After that, the next hook starts the device login again.

The MCP server of the plugin needs a second login. Copilot starts it the first time that you use a tool of that server.

## What the hooks send and never send

The hooks send this data to `api.qualityclouds.ai`:

- The new content of each tracked or staged source, configuration, infrastructure and dependency file that changed, and its `HEAD` content, so that Norma can find only the new issues.
- The path of the file, relative to the repository.
- The remote URL of the repository. The plugin removes credentials from the remote before it sends it.
- These fields, in each request: `hook_format`, `hook_call_id`, `client_session_id`, `turn_id`, `stop_hook_active`, `tool_call_id`, `client`, `plugin_version`, `os`, `installation_id`, `model`, `remote_url`, `index`, `path`, `new` and `base`.

The hooks never send:

- Files that git ignores, and untracked files that are not staged.
- `.env` files, documentation files, data files and binary files.
- The session log of Copilot. The plugin reads the session log on this machine only to find the model name. Only the model name goes to Norma.

Norma processes the content in memory and does not store it.

The plugin keeps the credential in the user scope of DPAPI on Windows, in the Keychain on macOS, and in a file with mode 600 on Linux. The plugin talks only to these hosts: `api.qualityclouds.ai` and `account.qualityclouds.com`. This is also true for sandboxed sessions: a sandbox must allow these two hosts, and the plugin needs no other.

## When Norma cannot check

When Norma is not available, a token is missing, or a check takes more than 45 seconds, the plugin allows the work and shows a "not checked" message. This is the default.

An administrator of the organization can change this in the Norma settings. The setting "Refuse the commit" refuses an agent commit when Norma cannot check the staged files.

## Limits

- The plugin checks the commits of the agent only. Manual commits and the commits of the Copilot cloud agent are covered by the PR Quality Gates of Norma.
- JetBrains IDEs, Visual Studio, Xcode and Eclipse are not supported.
- The commit check reads a plain `git commit` after `git add`.
- An untracked file is checked only when it is staged.
- A file is checked up to 1 MB.
- Norma has rate limits for the checks of each user and each organization.
- Norma runs the rules on the server, one file at a time.
- Other AI coding tools are out of scope (Out of Scope item 13).
- Accepting an issue with a reason is out of scope (Out of Scope item 19).

## The norma-status skill

Ask Copilot "What is the Norma status?". The skill `norma-status` runs `norma-hook status`. The command shows:

- the Norma account and the organization;
- the version of the plugin;
- the repository of the current folder, and whether Norma knows it;
- what happens when Norma cannot check;
- the result of the last live check on this machine.

The command never starts a login and never prints a token.

## Managed deployment

An administrator can enable the plugin for all users with the managed settings of Copilot:

    {"enabledPlugins":{"norma@awesome-copilot":true}}

To allow only known marketplaces, set `strictKnownMarketplaces` in the managed settings and list the marketplaces that you trust.

For Visual Studio Code, use the device policies `vscode.temporaryAllowLocalHarness=false` and `ChatEnabledPlugins`. See <https://code.visualstudio.com/docs/enterprise/policies>.

## Windows execution policy

The hook command starts PowerShell with `-ExecutionPolicy Bypass`. This sets the Process scope only. It does not override Group Policy (`MachinePolicy` or `UserPolicy`), AppLocker or WDAC. It does override a `LocalMachine` or `CurrentUser` policy, for example `AllSigned` set with `Set-ExecutionPolicy`.

The releases of the plugin are not signed. When a policy that Bypass does not override blocks the script, Copilot shows: "Norma: the PowerShell policy of this machine blocks the Norma hooks. Code is not checked." The agent is not stopped.

When signed releases exist, the IT team of the customer adds the Quality Clouds certificate to Trusted Publishers on machines with an AllSigned policy. A developer who installs the plugin by hand on an AllSigned machine needs this certificate from the IT team.

## License

Apache-2.0. See the file `LICENSE`.
