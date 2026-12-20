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

# json_get_scalar KEY JSON: the string or the number value of "KEY" (nothing for null, an object or a missing key).
json_get_scalar() {
  local re='(^|[^\\])"'"$1"'"[[:space:]]*:[[:space:]]*(-?[0-9]+)' value
  value=$(json_get_string "$1" "$2")
  if [ -n "$value" ]; then printf '%s' "$value"; elif [[ $2 =~ $re ]]; then printf '%s' "${BASH_REMATCH[2]}"; fi
}

# json_object_length TEXT: the length of the object that starts at the first character of TEXT. A brace inside a string
# does not count. Fails when the object is not closed.
json_object_length() {
  local s=$1 i=0 n=${#1} depth=0 in_string=0 c
  while [ "$i" -lt "$n" ]; do
    c=${s:i:1}; i=$((i + 1))
    if [ "$in_string" = 1 ]; then
      case $c in '\') i=$((i + 1)) ;; '"') in_string=0 ;; esac
      continue
    fi
    case $c in
      '"') in_string=1 ;;
      '{') depth=$((depth + 1)) ;;
      '}') depth=$((depth - 1)); if [ "$depth" -eq 0 ]; then printf '%s' "$i"; return 0; fi ;;
    esac
  done
  return 1
}

# json_get_object KEY JSON: the text of the object value of "KEY", braces included (nothing for null or a missing key).
json_get_object() {
  local re='(^|[^\\])"'"$1"'"[[:space:]]*:[[:space:]]*\{' rest length
  [[ $2 =~ $re ]] || return 0
  rest="{${2#*"${BASH_REMATCH[0]}"}"
  length=$(json_object_length "$rest") || return 0
  printf '%s' "${rest:0:length}"
}
