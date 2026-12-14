#!/usr/bin/env bash
# Small JSON readers with no jq. They read the string and boolean fields of the hook input.

# join_surrogates: when cp (in json_unescape) is a high surrogate followed by a \uXXXX low one, joins both into one code point
# and moves i past the second escape.
join_surrogates() {
  local low=${s:i+3:4}
  if [ "$cp" -ge 55296 ] && [ "$cp" -le 56319 ] && [ "${s:i+1:2}" = '\u' ] && [[ $low =~ ^[0-9A-Fa-f]{4}$ ]]; then
    low=$((16#$low)); cp=$(((cp - 55296) * 1024 + (low - 56320) + 65536)); i=$((i + 6))
  fi
}

# json_unescape TEXT: the text of a JSON string without its quotes.
json_unescape() {
  local s=$1 out='' i=0 n=${#1} c hex cp
  while [ "$i" -lt "$n" ]; do
    c=${s:i:1}
    if [ "$c" != '\' ]; then out+=$c; i=$((i + 1)); continue; fi
    i=$((i + 1)); c=${s:i:1}
    case $c in
      n) out+=$'\n' ;; t) out+=$'\t' ;; r) out+=$'\r' ;; b) out+=$'\b' ;; f) out+=$'\f' ;;
      u) hex=${s:i+1:4}
         if [[ ! $hex =~ ^[0-9A-Fa-f]{4}$ ]]; then out+='\u'; i=$((i + 1)); continue; fi
         cp=$((16#$hex)); i=$((i + 4))
         join_surrogates
         out+=$(codepoint_to_utf8 "$cp") ;;
      *) out+=$c ;;
    esac
    i=$((i + 1))
  done
  printf '%s' "$out"
}

codepoint_to_utf8() {
  local cp=$1
  if [ "$cp" -lt 128 ]; then printf "\\x$(printf '%02x' "$cp")"
  elif [ "$cp" -lt 2048 ]; then printf "\\x$(printf '%02x' $((192 | cp >> 6)))\\x$(printf '%02x' $((128 | cp & 63)))"
  elif [ "$cp" -lt 65536 ]; then printf "\\x$(printf '%02x' $((224 | cp >> 12)))\\x$(printf '%02x' $((128 | (cp >> 6) & 63)))\\x$(printf '%02x' $((128 | cp & 63)))"
  else printf "\\x$(printf '%02x' $((240 | cp >> 18)))\\x$(printf '%02x' $((128 | (cp >> 12) & 63)))\\x$(printf '%02x' $((128 | (cp >> 6) & 63)))\\x$(printf '%02x' $((128 | cp & 63)))"
  fi
}

# json_get_string KEY JSON: the first string value of an unescaped "KEY".
json_get_string() {
  local re='(^|[^\\])"'"$1"'"[[:space:]]*:[[:space:]]*"(([\\].|[^"\\])*)"'
  if [[ $2 =~ $re ]]; then json_unescape "${BASH_REMATCH[2]}"; fi
}

# json_get_bool KEY JSON: prints true or false (false when the key is not there).
json_get_bool() {
  local re='(^|[^\\])"'"$1"'"[[:space:]]*:[[:space:]]*(true|false)'
  if [[ $2 =~ $re ]]; then printf '%s' "${BASH_REMATCH[2]}"; else printf 'false'; fi
}
