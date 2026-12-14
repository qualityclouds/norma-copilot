#!/usr/bin/env bats
# Unit tests of credential_store.sh: the file with mode 600, and the Keychain commands with the secret off the command line.
bats_require_minimum_version 1.5.0

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  export XDG_CONFIG_HOME="$BATS_TEST_TMPDIR/config"
  # shellcheck source=../../scripts/lib/git.sh
  . "$ROOT/scripts/lib/git.sh"
  # shellcheck source=../../scripts/lib/turn_state.sh
  . "$ROOT/scripts/lib/turn_state.sh"
  # shellcheck source=../../scripts/lib/credential_store.sh
  . "$ROOT/scripts/lib/credential_store.sh"
}

file_mode() { stat -c %a "$1" 2> /dev/null || stat -f %Lp "$1"; }

@test "a credential round trip uses a file with mode 600 in a folder with mode 700" {
  [ "$(secret_backend)" = file ] || skip "the Keychain is used on this system"
  save_credential https://issuer.example/realms/a 'access=A;refresh=R;exp=1'
  [ "$(read_credential https://issuer.example/realms/a)" = 'access=A;refresh=R;exp=1' ]
  file=$(secret_folder)/credential-$(issuer_key https://issuer.example/realms/a)
  [ "$(file_mode "$file")" = 600 ]
  [ "$(file_mode "$(secret_folder)")" = 700 ]
  clear_credential https://issuer.example/realms/a
  [ -z "$(read_credential https://issuer.example/realms/a)" ]
}

@test "two issuers have two credentials" {
  [ "$(secret_backend)" = file ] || skip "the Keychain is used on this system"
  save_credential https://one.example 'access=1'
  save_credential https://two.example 'access=2'
  [ "$(read_credential https://one.example)" = 'access=1' ]
  [ "$(read_credential https://two.example)" = 'access=2' ]
}

@test "the Keychain gets the secret on stdin and never on the command line" {
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  cat > "$BATS_TEST_TMPDIR/bin/security" <<'SCRIPT'
#!/bin/sh
printf '%s\n' "$*" >> "$RECORD_DIR/argv"
cat >> "$RECORD_DIR/stdin"
SCRIPT
  chmod +x "$BATS_TEST_TMPDIR/bin/security"
  export RECORD_DIR=$BATS_TEST_TMPDIR PATH="$BATS_TEST_TMPDIR/bin:$PATH"
  uname() { printf 'Darwin\n'; }
  [ "$(secret_backend)" = keychain ]
  save_credential https://issuer.example 'access=SECRET-VALUE;refresh=R'
  run ! grep -q 'SECRET-VALUE' "$BATS_TEST_TMPDIR/argv"
  grep -q 'SECRET-VALUE' "$BATS_TEST_TMPDIR/stdin"
  grep -q '^-i$' "$BATS_TEST_TMPDIR/argv"
}

# A fake security with a keychain in a folder. Like the real one, "security -i" cuts a command line at 4095 bytes.
fake_keychain() {
  mkdir -p "$BATS_TEST_TMPDIR/bin" "$BATS_TEST_TMPDIR/kc"
  cat > "$BATS_TEST_TMPDIR/bin/security" <<'SCRIPT'
#!/bin/sh
dir=$KC_DIR
if [ "$1" = find-generic-password ]; then
  [ -f "$dir/$5" ] && cat "$dir/$5"
  exit 0
fi
while IFS= read -r line; do
  line=$(printf '%s' "$line" | cut -c1-4095)
  case $line in
    add-generic-password*) name=${line#*-a \"}; name=${name%%\"*}; value=${line#*-w \"}; value=${value%\"}; printf '%s' "$value" > "$dir/$name" ;;
    delete-generic-password*) name=${line#*-a \"}; rm -f "$dir/${name%%\"*}" ;;
  esac
done
SCRIPT
  chmod +x "$BATS_TEST_TMPDIR/bin/security"
  export KC_DIR=$BATS_TEST_TMPDIR/kc PATH="$BATS_TEST_TMPDIR/bin:$PATH"
  # shellcheck disable=SC2329  # called by the code under test
  uname() { printf 'Darwin\n'; }
}

@test "a credential of 5000 bytes is stored whole in the Keychain, one item for each token" {
  fake_keychain
  access=$(head -c 2500 /dev/zero | tr '\0' a)
  refresh=$(head -c 2500 /dev/zero | tr '\0' r)
  save_credential https://issuer.example "access=$access;refresh=$refresh;exp=99"
  [ "$(read_credential https://issuer.example)" = "access=$access;refresh=$refresh;exp=99" ]
  [ "$(find "$KC_DIR" -type f | wc -l)" -eq 3 ]
  [ ! -d "$(secret_folder)" ] || [ -z "$(find "$(secret_folder)" -name 'credential-*' -type f)" ]
}

@test "a value of 3000+ bytes that the Keychain cannot hold goes to the file with mode 600 and is read back whole" {
  fake_keychain
  value=$(head -c 4500 /dev/zero | tr '\0' x)
  secret_write long-value "$value"
  [ "$(secret_read long-value)" = "$value" ]
  [ ! -e "$KC_DIR/long-value" ]
  [ "$(file_mode "$(secret_folder)/long-value")" = 600 ]
}

@test "a value with a quote, a backslash or a newline never reaches the Keychain command" {
  fake_keychain
  secret_write quote 'a"b; add-generic-password -s x'
  secret_write slash 'a\b'
  secret_write lines $'one\ntwo'
  [ -z "$(ls "$KC_DIR")" ]
  [ "$(secret_read quote)" = 'a"b; add-generic-password -s x' ]
  [ "$(secret_read slash)" = 'a\b' ]
  [ "$(secret_read lines)" = $'one\ntwo' ]
}

@test "a new write that falls back to the file hides the old Keychain value, and clear removes both" {
  fake_keychain
  secret_write item short
  [ -f "$KC_DIR/item" ]
  secret_write item "$(head -c 4500 /dev/zero | tr '\0' y)"
  [ ! -e "$KC_DIR/item" ]
  [ "$(secret_read item | wc -c)" -eq 4500 ]
  secret_clear item
  [ -z "$(secret_read item)" ]
}

@test "a Keychain round trip works in a temporary keychain on macOS" {
  [ "$(uname -s)" = Darwin ] || skip "needs macOS"
  [ -n "${NORMA_TEST_KEYCHAIN:-}" ] || skip "set NORMA_TEST_KEYCHAIN=1 to use a temporary keychain (CI only)"
  keychain="$BATS_TEST_TMPDIR/test.keychain-db"
  security create-keychain -p test "$keychain"
  security unlock-keychain -p test "$keychain"
  previous=$(security default-keychain | tr -d ' "')
  security default-keychain -s "$keychain"
  save_credential https://issuer.example 'access=A;refresh=R;exp=1'
  [ "$(read_credential https://issuer.example)" = 'access=A;refresh=R;exp=1' ]
  clear_credential https://issuer.example
  [ -z "$(read_credential https://issuer.example)" ]
  security default-keychain -s "$previous"
  security delete-keychain "$keychain"
}
