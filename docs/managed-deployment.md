# Managed deployment of Norma for GitHub Copilot

This page is for the administrator who installs Norma on many machines. The managed install puts the hooks in a
folder that only an administrator can write. A developer cannot switch them off by changing the plugin or the
repository.

## What the installer puts on the machine

| System | Runtime (read-only for users) | Policy hook file (read by Copilot) |
| --- | --- | --- |
| Windows (MSI) | `C:\ProgramData\Norma\copilot` | `C:\ProgramData\GitHub\Copilot\policy.d\norma.json` |
| macOS (PKG) | `/Library/Application Support/Norma/copilot` | `/etc/github-copilot/policy.d/norma.json` |

The policy file runs the hooks of the runtime folder. When a trusted policy file runs the hooks, the plugin copy
stands down, so each event is checked once. Folders that exist before the install and that users can write are
refused: the install fails.

## Install and uninstall

Windows, as an administrator:

    msiexec /i norma-copilot.msi /qn
    msiexec /x norma-copilot.msi /qn

macOS:

    sudo installer -pkg norma-copilot.pkg -target /
    sudo "/Library/Application Support/Norma/copilot/uninstall.sh"

Intune: deploy the MSI as a Windows line-of-business app (MSI) or a Win32 app with the commands above. Intune installs
as SYSTEM, which the MSI expects.

The PKG from the release is not signed. In Intune, add it as a macOS app of the PKG type (the app type that takes a
package without a Developer ID Installer signature), not as a line-of-business app, which refuses an unsigned package.
Jamf or another MDM that installs a package as root works too.

To sign it yourself, run `bash installers/macos/build-pkg.sh X.Y.Z out.pkg "Developer ID Installer: Your Company (TEAMID)"`
and notarize the result.

## Why the install is still needed, and the login of each user

A user can turn off the hooks of a plugin with `disableAllHooks`, but not the hooks of a policy file. The managed
install puts Norma in the policy file, so the check stays on when a user sets `disableAllHooks` in a user or
repository settings file. The plugin alone is not enough for a managed machine.

Each user logs in to Norma once, in the browser, the first time Copilot runs a hook. The login data is per user and
stays in the profile of the user after the uninstall: the MSI and the PKG remove the runtime and the policy file, not
the login of any user.

## Settings that an administrator sets

The names below are checked against an installed VS Code with `tests/e2e/vscode/check-policy-names.sh`. The names
were not confirmed against the Copilot and VS Code documentation when this page was written: run the check on the VS
Code version of your machines before you rely on a name.

- Name: `strictKnownMarketplaces` - Copilot managed settings. Allows only the listed marketplaces, so a developer cannot add another source of plugins. The list must include `awesome-copilot`.
- Name: `disableAllHooks` - Copilot setting of a user. A user can set it to turn off the hooks of a plugin, but not the hooks of a policy file, which the managed install provides.
- Name: `ChatEnabledPlugins` - VS Code policy. Controls which plugins the chat may use.
- Name: `vscode.temporaryAllowLocalHarness` - set it to `false` so VS Code does not run a local harness outside the policy.

## Deploy the settings

The VS Code policies (`ChatEnabledPlugins`, `vscode.temporaryAllowLocalHarness`) go where VS Code reads its policy:

| System | Where |
| --- | --- |
| Windows | Registry `HKLM\SOFTWARE\Policies\Microsoft\VSCode`, written by Group Policy with the VS Code ADMX template or by Intune |
| macOS | A configuration profile (MDM) with the VS Code policy keys |
| Linux | The file `/etc/vscode/policy.json` |

To turn the Norma plugin on for every developer, add this block to the Copilot managed settings. The plugin comes from the `awesome-copilot` marketplace, so `strictKnownMarketplaces` must list `awesome-copilot`. Without it Copilot refuses the marketplace and the plugin does not load.

    { "enabledPlugins": { "norma@awesome-copilot": true } }

## PowerShell policy and the certificate

The Windows hook commands start `powershell.exe` with `-ExecutionPolicy Bypass` for the Norma script only. If the
machine enforces AllSigned or an AppLocker rule, the wrapper prints "Norma: the PowerShell policy of this machine
blocks the Norma hooks. Code is not checked." and the commit goes on. That is a visible failure, not a bypass.

The way to run the hooks on such a machine is to sign the scripts and trust the publisher. Build the MSI with a
`.cer` file (`Build-Msi.ps1 -PublisherCertificate file.cer`): the MSI then installs the certificate in the
TrustedPublisher store of the machine, but only when you set the public property `INSTALL_TRUSTED_PUBLISHER=1`. The
default is off, so a machine that does not set it gets no certificate. The `.cer` is the AllSigned or AppLocker way to
allow signed Norma scripts; it does not turn the policy off.

    msiexec /i norma-copilot.msi /qn [INSTALL_TRUSTED_PUBLISHER=1]

The MSI also needs `ProgramData` to be `C:\ProgramData`, the only folder where Copilot reads its policy file. On a
machine that moves it, the install stops with a message.

## Check an installed machine

Run `norma-status` in Copilot: it reports "Managed policy hooks: active" with the version and the install folder.
