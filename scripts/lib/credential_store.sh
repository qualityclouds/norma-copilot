#!/usr/bin/env bash
# The credential and the device-flow state of the user (D8): the Keychain on macOS, a file with mode 600 elsewhere.
# A secret is never on the command line: security reads its commands on stdin.

NORMA_KEYCHAIN_SERVICE=norma-copilot

secret_backend() {
  if [ "$(uname -s)" = Darwin ] && command -v security > /dev/null 2>&1; then printf 'keychain'; else printf 'file'; fi
}

issuer_key() { printf '%s' "$1" | cksum | cut -d' ' -f1; }

# secret_write NAME TEXT / secret_read NAME / secret_clear NAME
secret_write() {
  local file
  if [ "$(secret_backend)" = keychain ]; then
    printf 'add-generic-password -U -s %s -a "%s" -w "%s"\n' "$NORMA_KEYCHAIN_SERVICE" "$1" "$2" | security -i > /dev/null 2>&1
    return
  fi
  file=$(secret_folder)/$1
  (umask 077; mkdir -p "$(dirname "$file")"; printf '%s' "$2" > "$file"); chmod 600 "$file"
}

secret_read() {
  if [ "$(secret_backend)" = keychain ]; then
    security find-generic-password -s "$NORMA_KEYCHAIN_SERVICE" -a "$1" -w 2> /dev/null
    return
  fi
  [ -f "$(secret_folder)/$1" ] && cat "$(secret_folder)/$1"
}

secret_clear() {
  if [ "$(secret_backend)" = keychain ]; then
    printf 'delete-generic-password -s %s -a "%s"\n' "$NORMA_KEYCHAIN_SERVICE" "$1" | security -i > /dev/null 2>&1
    return 0
  fi
  rm -f "$(secret_folder)/$1"
}

# pair_get KEY TEXT: the value of KEY in text like a=1;b=2.
pair_get() {
  local re="(^|;)$1=([^;]*)"
  if [[ $2 =~ $re ]]; then printf '%s' "${BASH_REMATCH[2]}"; fi
}

read_credential() { secret_read "credential-$(issuer_key "$1")"; }
save_credential() { secret_write "credential-$(issuer_key "$1")" "$2"; }
clear_credential() { secret_clear "credential-$(issuer_key "$1")"; }
read_device_state() { secret_read "device-$(issuer_key "$1")"; }
save_device_state() { secret_write "device-$(issuer_key "$1")" "$2"; }
clear_device_state() { secret_clear "device-$(issuer_key "$1")"; }

file_age() {
  local now mtime
  now=$(date +%s)
  mtime=$(stat -c %Y "$1" 2> /dev/null || stat -f %m "$1" 2> /dev/null || printf '%s' "$now")
  printf '%s' $((now - mtime))
}

# with_refresh_lock COMMAND...: one hook refreshes at a time. A lock older than 30 s is stale. Fails when the lock is not got.
with_refresh_lock() {
  local lock waited=0 left
  lock=$(secret_folder)/refresh.lock
  (umask 077; mkdir -p "$(secret_folder)")
  left=$(($(seconds_left) / 4)); [ "$left" -gt 10 ] && left=10
  until mkdir "$lock" 2> /dev/null; do
    if [ "$(file_age "$lock")" -gt 30 ]; then rmdir "$lock" 2> /dev/null; continue; fi
    [ "$waited" -lt $((left * 10)) ] || return 1
    sleep 0.1; waited=$((waited + 1))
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
