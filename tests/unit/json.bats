#!/usr/bin/env bats
# Unit tests of json.sh and of the escape of output.sh with tests/cases/json-strings.json.

setup() {
  jq() { command jq -b "$@"; } # on Windows jq writes CRLF unless it runs in binary mode
  ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  # shellcheck source=../../scripts/lib/output.sh
  . "$ROOT/scripts/lib/output.sh"
  # shellcheck source=../../scripts/lib/json.sh
  . "$ROOT/scripts/lib/json.sh"
}

@test "json_escape and json_unescape agree with the shared cases" {
  local row text json
  while IFS= read -r row; do
    text=$(jq -r .text <<< "$row")
    json=$(jq -r .json <<< "$row")
    [ "$(json_unescape "$json")" = "$text" ]
    if [ "$(jq -r '.unescapeOnly // false' <<< "$row")" = false ]; then [ "$(json_escape "$text")" = "$json" ]; fi
  done < <(jq -c '.[]' "$ROOT/tests/cases/json-strings.json")
}

@test "json_get_string reads an unescaped key and ignores an escaped one" {
  [ "$(json_get_string command '{"toolArgs":{"command":"git status"}}')" = 'git status' ]
  [ -z "$(json_get_string command '{"toolArgs":"{\"command\":\"x\"}"}')" ]
}

@test "json_get_bool reads true, false and a missing key" {
  [ "$(json_get_bool stop_hook_active '{"stop_hook_active":true}')" = true ]
  [ "$(json_get_bool stop_hook_active '{"stop_hook_active": false}')" = false ]
  [ "$(json_get_bool stop_hook_active '{}')" = false ]
}

@test "json_unescape never evaluates the digits of a bad unicode escape" {
  local marker="$BATS_TEST_TMPDIR/pwned" payload
  for payload in 'a[$(touch '"$marker"')]+\u1+s ' '\u0+o' 'x\ud83d\u1+s' '\u12'; do
    json_unescape "$payload" > /dev/null
    [ ! -e "$marker" ]
  done
  [ "$(json_unescape '\u1+s ')" = '\u1+s ' ]
  [ "$(json_unescape 'a\u0+ob')" = 'a\u0+ob' ]
}

@test "json_get_object reads a nested object, with braces and quotes inside strings" {
  local json='{"a":{"x":"}{","y":{"z":1}},"b":{"name":"say \"hi\" }"},"c":null}'
  [ "$(json_get_object a "$json")" = '{"x":"}{","y":{"z":1}}' ]
  [ "$(json_get_object b "$json")" = '{"name":"say \"hi\" }"}' ]
  [ "$(json_get_string name "$(json_get_object b "$json")")" = 'say "hi" }' ]
}

@test "json_get_object gives nothing for null, a missing key, a string value or an object that is not closed" {
  [ -z "$(json_get_object c '{"c":null}')" ]
  [ -z "$(json_get_object d '{"c":{"x":1}}')" ]
  [ -z "$(json_get_object c '{"c":"{}"}')" ]
  [ -z "$(json_get_object c '{"c":{"x":1')" ]
}

@test "json_get_object ignores a key that is inside an escaped string" {
  [ -z "$(json_get_object c '{"t":"{\"c\":{\"x\":1}}"}')" ]
  [ "$(json_get_object c '{"t":"{\"c\":{\"x\":1}}","c":{"y":2}}')" = '{"y":2}' ]
}

@test "json_get_scalar reads a string, a number, and nothing for null or an object" {
  [ "$(json_get_scalar id '{"id":"abc"}')" = abc ]
  [ "$(json_get_scalar id '{"id": 42}')" = 42 ]
  [ -z "$(json_get_scalar id '{"id":null}')" ]
  [ -z "$(json_get_scalar id '{"id":{"x":1}}')" ]
}
