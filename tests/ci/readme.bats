#!/usr/bin/env bats
# README.md: neutral and technical, with the facts that a security reviewer needs.

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  README="$ROOT/README.md"
}

@test "every link goes to an allowed host" {
  local url
  while IFS= read -r url; do
    case $url in
      https://github.com/qualityclouds/norma-copilot* | https://qualityclouds.com/documentation/norma/* | https://docs.github.com/* | https://code.visualstudio.com/*) ;;
      *) echo "link not allowed: $url"; return 1 ;;
    esac
  done < <(grep -oE 'https?://[^ )>]+' "$README" | grep -vE 'api\.qualityclouds\.ai|account\.qualityclouds\.com')
}

@test "the README has no sales or sign-up link" {
  [ -z "$(grep -iE 'pricing|sign-?up|free trial|book a demo|/signup|/register' "$README")" ]
}

@test "the README says who makes the plugin and the license" {
  grep -q 'Quality Clouds makes' "$README"
  grep -q 'Apache-2.0' "$README"
  grep -q 'Apache License' "$ROOT/LICENSE"
}

@test "the README has both install commands" {
  grep -qF 'copilot plugin install norma@awesome-copilot' "$README"
  grep -qF 'copilot plugin marketplace add qualityclouds/norma-copilot' "$README"
  grep -qF 'copilot plugin install norma@norma-copilot' "$README"
}

@test "the README covers the execution policy and the managed deployment" {
  for text in AllSigned 'Trusted Publishers' 'Group Policy' 'Set-ExecutionPolicy' 'LocalMachine' \
    'needs this certificate from the IT team' 'strictKnownMarketplaces' 'ChatEnabledPlugins'; do
    grep -qF "$text" "$README" || { echo "missing: $text"; return 1; }
  done
}

@test "the README says what the hooks never send, and the limits" {
  for text in 'session log' 'model name' 'never downloads' 'Out of Scope item 13' 'Out of Scope item 19'; do
    grep -qF "$text" "$README" || { echo "missing: $text"; return 1; }
  done
}

@test "the privacy section names every field of the request samples" {
  local section field
  section=$(awk '/^## What the hooks send/ {found = 1; next} /^## / {found = 0} found' "$README")
  while IFS= read -r field; do
    grep -qF "\`$field\`" <<< "$section" || { echo "field not in the README: $field"; return 1; }
  done < <(grep -hoE 'Content-Disposition: form-data; name="[a-z_]+"' "$ROOT"/tests/contract/hook-request-samples/*.multipart | sed 's/.*name="//; s/"$//' | sort -u)
}

@test "the hosts of the README are the hosts of config/norma.json" {
  local hosts expected
  hosts=$(grep -oE '(api|account)\.qualityclouds\.(ai|com)' "$README" | sort -u)
  expected=$(grep -oE 'https://[a-z.]+' "$ROOT/config/norma.json" | sed 's|https://||' | grep -E '^(api|account)\.' | sort -u)
  [ "$hosts" = "$expected" ]
}
