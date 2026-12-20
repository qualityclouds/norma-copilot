#!/usr/bin/env bats
# Wiring of release.yml and ci.yml (text checks: the workflows only run on GitHub).
# shellcheck disable=SC2016  # the patterns match the literal ${{ }} and $VAR text of the workflows

bats_require_minimum_version 1.5.0

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  RELEASE="$ROOT/.github/workflows/release.yml"
  CI="$ROOT/.github/workflows/ci.yml"
}

@test "ci.yml accepts the pins and the override as workflow_call inputs" {
  grep -q '^      awesome-copilot-ref:' "$CI"
  grep -q '^      copilot-cli-version:' "$CI"
  grep -q '^      skip-plugin-gates:' "$CI"
}

@test "release.yml passes the pins of the passing main run to ci.yml" {
  grep -q 'awesome-copilot-ref: \${{ needs.pins.outputs.awesome_copilot_sha }}' "$RELEASE"
  grep -q 'copilot-cli-version: \${{ needs.pins.outputs.copilot_cli_version }}' "$RELEASE"
  grep -q 'bash .github/scripts/read-ci-pins.sh "\$GITHUB_SHA"' "$RELEASE"
}

@test "release.yml has the admin override that skips only plugin-gates" {
  grep -q "skip-plugin-gates: \${{ vars.RELEASE_SKIP_PLUGIN_GATES == 'true' }}" "$RELEASE"
  grep -q "if: vars.RELEASE_SKIP_PLUGIN_GATES != 'true'" "$RELEASE"
  grep -q 'RELEASE_SKIP_PLUGIN_GATES' "$ROOT/.github/scripts/read-ci-pins.sh"
}

@test "ci.yml gives the gates only to plugin-gates and decides ci-ok with ci-ok.sh" {
  grep -q 'if: \${{ !inputs.skip-plugin-gates }}' "$CI"
  grep -q 'SKIP_PLUGIN_GATES: \${{ inputs.skip-plugin-gates }}' "$CI"
  grep -q 'run: bash .github/scripts/ci-ok.sh' "$CI"
}

@test "ci.yml does not install an unpinned Copilot CLI" {
  run ! grep -q 'npm i -g @github/copilot$' "$CI"
  run ! grep -q 'npm i -g @github/copilot$' "$ROOT/.github/actions/plugin-gates/action.yml"
  run ! grep -q 'npm i -g @github/copilot$' "$RELEASE"
}

@test "ci.yml can test a given ref and keeps its artifact names apart" {
  grep -q '^      ref:' "$CI"
  [ "$(grep -c 'ref: \${{ inputs.ref }}' "$CI")" -eq 12 ]
  grep -q "name: ci-pins\${{ inputs.ref && '-signed' || '' }}" "$CI"
  grep -q "log-artifact: plugin-gates-log\${{ inputs.ref && '-signed' || '' }}" "$CI"
}

@test "release.yml runs ci.yml on the moved tag after tag-signed" {
  grep -q '^  verify-signed:' "$RELEASE"
  grep -q 'ref: refs/tags/\${{ github.ref_name }}' "$RELEASE"
  grep -q 'needs: \[pins, tag-signed\]' "$RELEASE"
}

@test "publish waits for verify-signed and needs it green when signing is on" {
  grep -q 'needs: \[main-ancestry, checks, tag-version, sign, tag-signed, verify-signed, installers, sign-msi\]' "$RELEASE"
  grep -q "needs.verify-signed.result != 'failure'" "$RELEASE"
  grep -q "needs.tag-signed.result == 'success' && needs.verify-signed.result == 'success'" "$RELEASE"
}

@test "tag-signed moves the tag with a release GitHub App token, not with GITHUB_TOKEN" {
  job="$(awk '/^  tag-signed:/{f=1;next} /^  [a-z-]+:$/{f=0} f' "$RELEASE")"
  echo "$job" | grep -q 'actions/create-github-app-token@'
  echo "$job" | grep -q 'secrets.RELEASE_APP_PRIVATE_KEY'
  echo "$job" | grep -q 'environment: code-signing'
  echo "$job" | grep -q 'persist-credentials: false'
  run ! grep -q '^      contents: write' <<<"$job"
}

@test "every job after the skippable jobs has a status function in its if" {
  for job in sign tag-signed verify-signed publisher-certificate installers sign-msi publish bump-marketplace-ref post-release-install; do
    block="$(awk -v j="  $job:" '$0==j{f=1;next} /^  [a-z-]+:$/{f=0} f' "$RELEASE")"
    echo "$block" | grep -q '^    if: \${{ !cancelled() && ' || { echo "job $job has no status function in its if"; return 1; }
  done
}

@test "a tag moved by the release app ends the run as a no-op" {
  for job in main-ancestry tag-version; do
    block="$(awk -v j="  $job:" '$0==j{f=1;next} /^  [a-z-]+:$/{f=0} f' "$RELEASE")"
    echo "$block" | grep -qF "if: \${{ github.triggering_actor != format('{0}[bot]', vars.RELEASE_APP_SLUG) }}" || { echo "job $job has no release app guard"; return 1; }
  done
}

@test "the signature checks of the release get the expected thumbprint from CODE_SIGNING_THUMBPRINT" {
  [ "$(grep -c 'Test-AuthenticodeSignatures.ps1 .* -ExpectedThumbprint \$env:CODE_SIGNING_THUMBPRINT' "$RELEASE")" -eq 3 ]
  [ "$(grep -c 'CODE_SIGNING_THUMBPRINT: \${{ vars.CODE_SIGNING_THUMBPRINT }}' "$RELEASE")" -eq 5 ]
}

@test "bump-marketplace-ref opens the pull request with a pull request app token, not the tag app, in a tag-only environment" {
  job="$(awk '/^  bump-marketplace-ref:/{f=1;next} /^  [a-z-]+:$/{f=0} f' "$RELEASE")"
  echo "$job" | grep -q 'actions/create-github-app-token@'
  echo "$job" | grep -q 'permission-pull-requests: write'
  echo "$job" | grep -q 'environment: release-pr'
  echo "$job" | grep -q 'vars.RELEASE_PR_APP_ID'
  echo "$job" | grep -q 'secrets.RELEASE_PR_APP_PRIVATE_KEY'
  run ! grep -qE 'vars.RELEASE_APP_ID|secrets.RELEASE_APP_PRIVATE_KEY' <<<"$job"
  echo "$job" | grep -q 'persist-credentials: false'
  run ! grep -q 'RELEASE_PR_TOKEN' "$RELEASE"
}

@test "post-release-install does not install from the public marketplace on main" {
  run ! grep -q 'Install from the public marketplace' "$RELEASE"
  run ! grep -q 'ref=main' "$RELEASE"
}

@test "post-release-install checks the signatures of the installed files when signing is on" {
  job="$(awk '/^  post-release-install:/{f=1;next} /^  [a-z-]+:$/{f=0} f' "$RELEASE")"
  echo "$job" | grep -q "SIGNED: \${{ vars.CODE_SIGNING_ENABLED == 'true' && 'signed' || '' }}"
  echo "$job" | grep -q 'install-and-check.sh .* "\$SIGNED"'
}

@test "copilot-e2e and installers-copilot-e2e give the Copilot token only to the three steps that run the scenarios" {
  run ! grep -q '^      COPILOT_E2E_TOKEN:' "$CI"
  [ "$(grep -c 'COPILOT_E2E_TOKEN: ' "$CI")" -eq 3 ]
  grep -q 'default: "1.0.126"' "$CI"
}

@test "installers builds the MSI and the PKG from the tag after tag-signed, and publish needs it and attaches both" {
  job="$(awk '/^  installers:/{f=1;next} /^  [a-z-]+:$/{f=0} f' "$RELEASE")"
  grep -q 'needs: \[main-ancestry, checks, tag-version, tag-signed, verify-signed, publisher-certificate\]' <<<"$job"
  grep -q 'ref: refs/tags/\${{ github.ref_name }}' <<<"$job"
  grep -q 'Build-Msi.ps1' <<<"$job"
  grep -q 'build-pkg.sh' <<<"$job"
  publish="$(awk '/^  publish:/{f=1;next} /^  [a-z-]+:$/{f=0} f' "$RELEASE")"
  grep -q 'gh release create .* "\${files\[@\]}"' <<<"$publish"
  grep -q "needs.installers.result == 'success'" "$RELEASE"
}

@test "only the MSI and the .ps1 files are checked for Authenticode signatures, the PKG is not" {
  job="$(awk '/^  sign-msi:/{f=1;next} /^  [a-z-]+:$/{f=0} f' "$RELEASE")"
  grep -q "Test-AuthenticodeSignatures.ps1 .* -Filter '\*.msi'" <<<"$job"
  grep -q 'environment: code-signing' <<<"$job"
  run ! grep -q '\.pkg' <<<"$job"
  [ "$(grep -v '^#' "$RELEASE" | grep -c -- "-Filter '")" -eq 1 ]
}

@test "the asset names are fixed: norma-copilot.msi and norma-copilot.pkg, with no version or tag in the name" {
  job="$(awk '/^  installers:/{f=1;next} /^  [a-z-]+:$/{f=0} f' "$RELEASE")"
  grep -q 'norma-copilot\.msi' <<<"$job"
  grep -q 'norma-copilot\.pkg' <<<"$job"
  run ! grep -qE 'norma-copilot-(\$|\{)' "$RELEASE"
  run ! grep -qE 'norma-copilot-v[0-9X]' "$RELEASE"
}

@test "with signing on the MSI is built with the public certificate downloaded from the Key Vault, and the release attaches the .cer" {
  job="$(awk '/^  publisher-certificate:/{f=1;next} /^  [a-z-]+:$/{f=0} f' "$RELEASE")"
  grep -q 'environment: code-signing' <<<"$job"
  grep -q 'az keyvault certificate download' <<<"$job"
  grep -q 'quality-clouds-code-signing.cer' <<<"$job"
  grep -q 'CODE_SIGNING_THUMBPRINT' <<<"$job"
  installers="$(awk '/^  installers:/{f=1;next} /^  [a-z-]+:$/{f=0} f' "$RELEASE")"
  grep -q 'PublisherCertificate' <<<"$installers"
  publish="$(awk '/^  publish:/{f=1;next} /^  [a-z-]+:$/{f=0} f' "$RELEASE")"
  grep -q "'\*.cer'" <<<"$publish"
}

@test "the release installers job runs the same install tests as ci.yml" {
  job="$(awk '/^  installers:/{f=1;next} /^  [a-z-]+:$/{f=0} f' "$RELEASE")"
  grep -q 'NORMA_INSTALLER_E2E=1 bats tests/installers$' <<<"$job"
  grep -q 'Invoke-Pester -Path tests/installers -ExcludeTagFilter RequiresAdmin -CI' <<<"$job"
  grep -q 'Invoke-Pester -Path tests/installers -TagFilter RequiresAdmin -CI' <<<"$job"
}
