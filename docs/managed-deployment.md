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

    msiexec /i norma-copilot-vX.Y.Z.msi /qn
    msiexec /x norma-copilot-vX.Y.Z.msi /qn

macOS:

    sudo installer -pkg norma-copilot-vX.Y.Z.pkg -target /
    sudo "/Library/Application Support/Norma/copilot/uninstall.sh"

Intune: deploy the MSI as a Windows line-of-business app (MSI) or a Win32 app with the commands above. Intune installs
as SYSTEM, which the MSI expects.

The PKG from the release is not signed. Intune accepts a PKG as a macOS line-of-business app only when a Developer ID
Installer certificate signed it, so do not upload this file as a line-of-business app. Deploy it in one of these ways:

- Intune: upload a macOS shell script that downloads the PKG from your own storage and runs `installer -pkg norma-copilot-vX.Y.Z.pkg -target /` as root. Intune runs such scripts as root, and `installer` does not need a signature.
- Jamf or another MDM that installs an unsigned package as root.
- Sign it yourself: run `bash installers/macos/build-pkg.sh X.Y.Z out.pkg "Developer ID Installer: Your Company (TEAMID)"`, then notarize the result. The signed file can go in as a line-of-business app.

## Settings that an administrator sets

The names below are checked against an installed VS Code with `tests/e2e/vscode/check-policy-names.sh`. The names
were not confirmed against the Copilot and VS Code documentation when this page was written: run the check on the VS
Code version of your machines before you rely on a name.

- Name: `strictKnownMarketplaces` - Copilot managed settings. Allows only the listed marketplaces, so a developer cannot add another source of plugins. The list must include `awesome-copilot`.
- Name: `disableAllHooks` - Copilot managed settings. Leave it unset. With it set to true Copilot runs no hook at all, including the policy file, and Norma is off.
- Name: `ChatEnabledPlugins` - VS Code policy. Controls which plugins the chat may use.
- Name: `vscode.temporaryAllowLocalHarness` - set it to `false` so VS Code does not run a local harness outside the policy.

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
