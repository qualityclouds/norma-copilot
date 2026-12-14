#!/usr/bin/env bash
# Completes a device login in Keycloak like a browser does: opens the verification URL, submits the
# login form, and accepts the grant page when there is one. Usage: device-login.sh URL USER PASSWORD
# It uses the test user of norma-plugin-test-realm.json. The password goes to curl through a private file.
set -eu

url=$1 user=$2 password=$3
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
jar=$work/jar
origin=$(printf '%s' "$url" | sed 's|^\([a-z]*://[^/]*\).*|\1|')

fetch() { curl -sS -L -c "$jar" -b "$jar" "$@"; }

form_action() { grep -o '<form[^>]*action="[^"]*"' "$1" | head -n 1 | sed 's/.*action="//; s/"$//; s/&amp;/\&/g'; }

fetch -o "$work/login.html" "$url"
action=$(form_action "$work/login.html")
[ -n "$action" ] || { echo "device-login: no form on the verification page" >&2; exit 1; }
if grep -q 'name="username"' "$work/login.html"; then
  printf 'data-urlencode = "password=%s"\n' "$password" > "$work/pw.cfg"
  fetch -K "$work/pw.cfg" --data-urlencode "username=$user" -o "$work/after.html" "$action"
else
  cp "$work/login.html" "$work/after.html"
fi
if grep -q 'name="accept"' "$work/after.html"; then
  action=$origin$(form_action "$work/after.html")
  code=$(grep -o '<input[^>]*name="code"[^>]*>' "$work/after.html" | sed 's/.*value="//; s/".*//')
  fetch --data-urlencode "code=$code" --data-urlencode 'accept=Yes' -o "$work/done.html" "$action"
else
  cp "$work/after.html" "$work/done.html"
fi
grep -qi 'success\|logged in\|may now close' "$work/done.html" || { echo "device-login: no success page" >&2; exit 1; }
