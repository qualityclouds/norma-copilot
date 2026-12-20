#!/usr/bin/env bash
# The credential and the device-flow state of the user (D8): the Keychain on macOS, a file with mode 600 elsewhere.
# A secret is never on the command line: security reads its commands on stdin.

NORMA_KEYCHAIN_SERVICE=norma-copilot

secret_backend() {
  if [ "$(uname -s)" = Darwin ] && command -v security > /dev/null 2>&1; then printf 'keychain'; else printf 'file'; fi
}

issuer_key() { printf '%s' "$1" | cksum | cut -d' ' -f1; }

# The Keychain reads one command per line into a 4096-byte buffer, so a value is stored only when it is short and has
# no character that changes the command: '"', a backslash or a newline. Any other value goes to the file with mode 600.
NORMA_KEYCHAIN_MAX_BYTES=3000

keychain_accepts() {
  [ "$(printf '%s' "$1" | wc -c)" -le "$NORMA_KEYCHAIN_MAX_BYTES" ] || return 1
  case $1 in *'"'* | *$'\\'* | *$'\n'*) return 1 ;; esac
}

keychain_read() { security find-generic-password -s "$NORMA_KEYCHAIN_SERVICE" -a "$1" -w 2> /dev/null; }

# An item that is not there makes security answer 44: the clear is done either way.
keychain_clear() { printf 'delete-generic-password -s %s -a "%s"\n' "$NORMA_KEYCHAIN_SERVICE" "$1" | security -i > /dev/null 2>&1 || true; }

# keychain_write NAME TEXT: fails when the value was not stored whole (the write is read back and compared).
keychain_write() {
  keychain_accepts "$2" || return 1
  printf 'add-generic-password -U -s %s -a "%s" -w "%s"\n' "$NORMA_KEYCHAIN_SERVICE" "$1" "$2" | security -i > /dev/null 2>&1
  [ "$(keychain_read "$1")" = "$2" ]
}

file_write() {
  local file
  file=$(secret_folder)/$1
  (umask 077; mkdir -p "$(dirname "$file")"; printf '%s' "$2" > "$file"); chmod 600 "$file"
}

# secret_write NAME TEXT / secret_read NAME / secret_clear NAME
# On macOS a value the Keychain cannot hold whole goes to the file, and the old Keychain item is deleted so it cannot be read.
secret_write() {
  if [ "$(secret_backend)" = keychain ]; then
    if keychain_write "$1" "$2"; then rm -f "$(secret_folder)/$1"; return 0; fi
    keychain_clear "$1"
  fi
  file_write "$1" "$2"
}

secret_read() {
  local value
  if [ "$(secret_backend)" = keychain ]; then
    value=$(keychain_read "$1")
    if [ -n "$value" ]; then printf '%s' "$value"; return 0; fi
  fi
  [ -f "$(secret_folder)/$1" ] && cat "$(secret_folder)/$1"
}

secret_clear() {
  if [ "$(secret_backend)" = keychain ]; then keychain_clear "$1"; fi
  rm -f "$(secret_folder)/$1"
  return 0
}

# pair_get KEY TEXT: the value of KEY in text like a=1;b=2.
pair_get() {
  local re="(^|;)$1=([^;]*)"
  if [[ $2 =~ $re ]]; then printf '%s' "${BASH_REMATCH[2]}"; fi
}

# On macOS each token is its own Keychain item (credential-KEY-access, -refresh, -exp), so no line is near the 4 KB limit.
CREDENTIAL_PARTS='access refresh exp'

read_credential() {
  local name part value text=''
  name=credential-$(issuer_key "$1")
  if [ "$(secret_backend)" != keychain ]; then secret_read "$name"; return; fi
  for part in $CREDENTIAL_PARTS; do
    value=$(secret_read "$name-$part")
    [ -z "$value" ] || text="${text:+$text;}$part=$value"
  done
  if [ -n "$text" ]; then printf '%s' "$text"; else secret_read "$name"; fi
}

save_credential() {
  local name part
  name=credential-$(issuer_key "$1")
  if [ "$(secret_backend)" != keychain ]; then secret_write "$name" "$2"; return; fi
  for part in $CREDENTIAL_PARTS; do secret_write "$name-$part" "$(pair_get "$part" "$2")" || return 1; done
}

clear_credential() {
  local name part
  name=credential-$(issuer_key "$1")
  for part in $CREDENTIAL_PARTS; do secret_clear "$name-$part"; done
  secret_clear "$name"
}

read_device_state() { secret_read "device-$(issuer_key "$1")"; }
save_device_state() { secret_write "device-$(issuer_key "$1")" "$2"; }
clear_device_state() { secret_clear "device-$(issuer_key "$1")"; }

file_age() {
  local now mtime
  now=$(date +%s)
  mtime=$(stat -c %Y "$1" 2> /dev/null || stat -f %m "$1" 2> /dev/null || printf '%s' "$now")
  printf '%s' $((now - mtime))
}

# with_refresh_lock COMMAND...: one hook refreshes at a time. A lock older than 30 s is stale.
# It returns 75 when the lock is not got (COMMAND did not run), and the status of COMMAND otherwise.
with_refresh_lock() {
  local lock until_time left
  lock=$(secret_folder)/refresh.lock
  (umask 077; mkdir -p "$(secret_folder)")
  left=$(($(seconds_left) / 4)); [ "$left" -gt 10 ] && left=10
  until_time=$(($(date +%s) + left))
  until mkdir "$lock" 2> /dev/null; do
    if [ "$(file_age "$lock")" -gt 30 ]; then rmdir "$lock" 2> /dev/null; continue; fi
    [ "$(date +%s)" -lt "$until_time" ] || return 75
    sleep 0.1
  done
  "$@"
  local status=$?
  rmdir "$lock" 2> /dev/null
  return $status
}

installation_id() {
  local file
  file=$(secret_folder)/installation_id
  if [ ! -f "$file" ]; then (umask 077; mkdir -p "$(dirname "$file")"; new_id > "$file"); fi
  cat "$file"
}

read_when_unchecked() {
  local value=''
  [ -f "$(secret_folder)/when_unchecked" ] && value=$(cat "$(secret_folder)/when_unchecked")
  if [ "$value" = refuse ]; then printf 'refuse'; else printf 'allow'; fi
}

save_when_unchecked() {
  case $1 in allow | refuse) (umask 077; mkdir -p "$(secret_folder)"; printf '%s' "$1" > "$(secret_folder)/when_unchecked") ;; esac
}
