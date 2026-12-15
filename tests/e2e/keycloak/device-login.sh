#!/usr/bin/env bash
# Completes a device login in Keycloak like a browser does: opens the verification URL, submits the login form,
# and accepts the grant page when there is one. Usage: device-login.sh URL USER PASSWORD_FILE
# The password is the first line of PASSWORD_FILE: it never appears on a command line. curl reads it from a private copy.
# The success is not judged on the text of the pages (a theme changes them): the caller polls the token endpoint.
# NORMA_LOGIN_CONNECT_TO (HOST1:PORT1:HOST2:PORT2) sends the requests of a host to another one (a local stack).
set -eu

url=$1 user=$2 password_file=$3
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
jar=$work/jar
origin=$(printf '%s' "$url" | sed 's|^\([a-z]*://[^/]*\).*|\1|')
connect=()
[ -z "${NORMA_LOGIN_CONNECT_TO:-}" ] || connect=(--connect-to "$NORMA_LOGIN_CONNECT_TO")

fetch() { curl -sS --max-time 60 -L -c "$jar" -b "$jar" "${connect[@]}" "$@"; }

form_action() { grep -o '<form[^>]*action="[^"]*"' "$1" | head -n 1 | sed 's/.*action="//; s/"$//; s/&amp;/\&/g'; }

fetch -o "$work/login.html" "$url"
action=$(form_action "$work/login.html")
[ -n "$action" ] || { echo "device-login: no form on the verification page" >&2; exit 1; }
if grep -q 'name="username"' "$work/login.html"; then
  printf '%s' "$(head -n 1 "$password_file")" > "$work/pw"
  (cd "$work" && fetch --data-urlencode "username=$user" --data-urlencode "password@pw" -o "$work/after.html" "$action")
else
  cp "$work/login.html" "$work/after.html"
fi
if grep -q 'name="username"' "$work/after.html"; then echo "device-login: the login form came back: the user or the password is not right" >&2; exit 1; fi
if grep -q 'name="accept"' "$work/after.html"; then
  action=$origin$(form_action "$work/after.html")
  code=$(grep -o '<input[^>]*name="code"[^>]*>' "$work/after.html" | sed 's/.*value="//; s/".*//')
  fetch --data-urlencode "code=$code" --data-urlencode 'accept=Yes' -o "$work/done.html" "$action"
fi
