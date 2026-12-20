#!/usr/bin/env bash
# The server lines of the status command (functional rule 58), read from the answer of GET /api/v1/plugin/copilot/status.
# Pure functions: no network and no file. Every value of the server goes through status_clean before it is printed.

# status_clean TEXT: the text on one line, with no control character and no bidi control, so that a name that comes from
# the server cannot fake a line or turn the text around (C0 and DEL, C1, U+200E, U+200F, U+202A-202E, U+2066-2069, U+061C).
status_clean() {
  printf '%s' "$1" | tr -d '\000-\037\177' | LC_ALL=C sed \
    -e $'s/\xe2\x80[\x8e\x8f\xaa-\xae]//g' -e $'s/\xe2\x81[\xa6-\xa9]//g' -e $'s/\xd8\x9c//g' -e $'s/\xc2[\x80-\x9f]//g'
}

# status_text KEY OBJECT: the cleaned string or number of KEY in OBJECT.
status_text() { status_clean "$(json_get_scalar "$1" "$2")"; }

status_account_line() {
  local name
  name=$(status_text username "$1"); [ -n "$name" ] || name=$(status_text user_id "$1")
  printf 'Norma account: %s\n' "${name:-not known}"
}

status_organisation_line() {
  local name
  name=$(status_text name "$1"); [ -n "$name" ] || name=$(status_text id "$1")
  printf 'Organization: %s\n' "${name:-not known}"
}

# status_repository_line OBJECT: yes (name), or no. and the message of the server unchanged.
status_repository_line() {
  local name message
  name=$(status_text name "$1"); message=$(status_text message "$1")
  case $(json_get_string status "$1") in
    linked) printf 'Norma knows this repository: yes%s\n' "${name:+ ($name)}" ;;
    not_in_norma | no_remote) printf 'Norma knows this repository: no.%s\n' "${message:+ $message}" ;;
    *) printf 'Norma knows this repository: not known\n' ;;
  esac
}

status_recorded_line() {
  local time
  time=$(status_text checked_at "$1")
  printf 'Last live check that Norma recorded: %s\n' "${time:-none}"
}

# status_answer_lines BODY: the four lines of a 200 answer. The body of another shape gives "not available".
status_answer_lines() {
  case $1 in '{'*'}') ;; *) printf 'Norma server: not available\n'; return 0 ;; esac
  status_account_line "$(json_get_object account "$1")"
  status_organisation_line "$(json_get_object organisation "$1")"
  status_repository_line "$(json_get_object repository "$1")"
  status_recorded_line "$(json_get_object last_live_check "$1")"
}

status_busy_line() {
  local seconds
  seconds=$(printf '%s' "$1" | tr -cd '0-9')
  if [ -n "$seconds" ]; then printf 'Norma server: busy, try again in %s seconds\n' "$seconds"; else printf 'Norma server: busy, try again later\n'; fi
}

# status_server_lines STATE BODY RETRY_AFTER: STATE is not_logged_in, not_renewed, invalid, busy, unavailable or ok.
status_server_lines() {
  case $1 in
    not_logged_in) printf 'Norma server: not asked: the next live check opens the Norma login\n' ;;
    not_renewed) printf 'Norma server: not asked: the login could not be renewed now\n' ;;
    invalid) printf 'Norma server: the login is not valid (the next live check opens the Norma login again)\n' ;;
    busy) status_busy_line "${3:-}" ;;
    ok) status_answer_lines "$2" ;;
    *) printf 'Norma server: not available\n' ;;
  esac
}
