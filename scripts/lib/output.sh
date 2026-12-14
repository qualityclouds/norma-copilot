#!/usr/bin/env bash
# Output of the hook: JSON text, progress lines, and the one final object (D5).

json_escape() {
  local s=$1
  s=${s//\\/\\\\}
  s=${s//\"/\\\"}
  s=${s//$'\n'/\\n}
  s=${s//$'\r'/\\r}
  s=${s//$'\t'/\\t}
  printf '%s' "$s"
}

format_progress() { printf '{"type":"progress","message":"%s"}\n' "$(json_escape "$1")"; }
format_block() { printf '{"decision":"block","reason":"%s"}\n' "$(json_escape "$1")"; }
format_deny() { printf '{"permissionDecision":"deny","permissionDecisionReason":"%s"}\n' "$(json_escape "$1")"; }

# The raw (still escaped) reason of a final line.
answer_raw_reason() {
  local re='"(reason|permissionDecisionReason)"[[:space:]]*:[[:space:]]*"(([\\].|[^"\\])*)"'
  if [[ $1 =~ $re ]]; then printf '%s' "${BASH_REMATCH[2]}"; fi
}

answer_kind() {
  local block='"decision"[[:space:]]*:[[:space:]]*"block"' deny='"permissionDecision"[[:space:]]*:[[:space:]]*"deny"'
  if [[ $1 =~ $block ]]; then printf 'block'; elif [[ $1 =~ $deny ]]; then printf 'deny'; else printf 'allow'; fi
}

# merge_answers FILE...: each file holds the lines of one answer. Prints the progress lines, then one final object.
merge_answers() {
  local file line final kind blocks='' denies='' reason
  for file in "$@"; do
    final=''
    while IFS= read -r line || [ -n "$line" ]; do
      [ -n "$line" ] || continue
      [ -n "$final" ] && printf '%s\n' "$final"
      final=$line
    done < "$file"
    [ -n "$final" ] || continue
    kind=$(answer_kind "$final")
    reason=$(answer_raw_reason "$final")
    if [ "$kind" = block ]; then blocks="${blocks:+$blocks\\n\\n}$reason"; fi
    if [ "$kind" = deny ]; then denies="${denies:+$denies\\n\\n}$reason"; fi
  done
  if [ -n "$blocks" ]; then printf '{"decision":"block","reason":"%s"}\n' "$blocks"
  elif [ -n "$denies" ]; then printf '{"permissionDecision":"deny","permissionDecisionReason":"%s"}\n' "$denies"
  else printf '{}\n'; fi
}
