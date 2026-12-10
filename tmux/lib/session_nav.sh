#!/bin/bash
# Fast vim-style relative line numbers and count motions for session-picker.sh.
# Runs directly under /bin/bash with precomputed theme tokens to keep key latency minimal.
set -euo pipefail

SELF="$0"
cmd="${1:-}"
state="${2:-}"

C_RESET="${C_RESET:-}"
C_BOLD="${C_BOLD:-}"
C_LAVENDER="${C_LAVENDER:-}"
C_OVERLAY="${C_OVERLAY:-}"
BASE_HEADER="${BASE_HEADER:-}"

load_env() {
  if [[ -n "$state" && "$state" != "-" && -r "${state}.env" ]]; then
    # shellcheck disable=SC1090
    source "${state}.env"
  fi
}

render_list() {
  local raw_pos="${1:-1}"
  load_env

  local lines=() ln
  if [[ "$state" == "-" ]]; then
    while IFS= read -r ln; do
      lines+=("$ln")
    done
  else
    [[ -r "${state}.items" ]] || return 0
    while IFS= read -r ln; do
      lines+=("$ln")
    done < "${state}.items"
  fi

  local total="${#lines[@]}"
  (( total > 0 )) || return 0

  local pos=1
  if [[ "$raw_pos" =~ ^[0-9]+$ ]]; then
    pos=$((10#$raw_pos))
  fi
  (( pos < 1 )) && pos=1
  (( pos > total )) && pos=$total

  if [[ -n "$state" && "$state" != "-" ]]; then
    printf '%d\n' "$pos" > "${state}.pos"
  fi

  local w=2
  (( total >= 100 )) && w=3
  (( total >= 1000 )) && w=4

  local i=0 k r1 t r2 s disp d
  for ln in "${lines[@]}"; do
    i=$((i + 1))
    k="${ln%%$'\t'*}"; r1="${ln#*$'\t'}"
    t="${r1%%$'\t'*}"; r2="${r1#*$'\t'}"
    s="${r2%%$'\t'*}"; disp="${r2#*$'\t'}"
    if (( i == pos )); then
      # Match Neovim hybrid number + relativenumber: left-aligned real row number on cursor line.
      printf '%s\t%s\t%s\t%s%s%-*d%s %s\n' \
        "$k" "$t" "$s" "$C_BOLD" "$C_LAVENDER" "$w" "$i" "$C_RESET" "$disp"
    else
      d=$(( i > pos ? i - pos : pos - i ))
      printf '%s\t%s\t%s\t%s%*d%s %s\n' \
        "$k" "$t" "$s" "$C_OVERLAY" "$w" "$d" "$C_RESET" "$disp"
    fi
  done
}

header_with_count() {
  local c="$1"
  printf '%s   %s%s%s%s' "$BASE_HEADER" "$C_BOLD" "$C_LAVENDER" "$c" "$C_RESET"
}

case "$cmd" in
  render)
    render_list "${3:-1}"
    ;;
  digit)
    d="${3:-}"
    [[ "$d" =~ ^[0-9]$ ]] || exit 0
    load_env
    c=""
    [[ -r "${state}.count" ]] && read -r c < "${state}.count" || true
    # Ignore standalone 0 since it is not a valid repeat count.
    if [[ -z "$c" && "$d" == "0" ]]; then
      exit 0
    fi
    c="${c}${d}"
    c="${c:0:4}"
    printf '%s\n' "$c" > "${state}.count"
    printf 'change-header(%s)\n' "$(header_with_count "$c")"
    ;;
  bspace)
    # Keep backspace working normally in Search mode because fzf unbind disables built-in defaults.
    if [[ "${FZF_INPUT_STATE:-hidden}" == "enabled" ]]; then
      printf 'backward-delete-char\n'
      exit 0
    fi
    load_env
    c=""
    [[ -r "${state}.count" ]] && read -r c < "${state}.count" || true
    [[ -n "$c" ]] || exit 0
    c="${c%?}"
    if [[ -n "$c" ]]; then
      printf '%s\n' "$c" > "${state}.count"
      printf 'change-header(%s)\n' "$(header_with_count "$c")"
    else
      rm -f "${state}.count"
      printf 'change-header(%s)\n' "$BASE_HEADER"
    fi
    ;;
  move)
    op="${3:-down}"
    if [[ "${FZF_INPUT_STATE:-hidden}" == "enabled" ]]; then
      if [[ "$op" == "down" || "$op" == "up" ]]; then
        printf '%s\n' "$op"
      fi
      exit 0
    fi
    load_env
    c=""
    [[ -r "${state}.count" ]] && read -r c < "${state}.count" || true
    rm -f "${state}.count"

    p=1
    if [[ "${FZF_POS:-}" =~ ^[0-9]+$ ]]; then
      p=$((10#$FZF_POS))
    fi
    m=1
    if [[ "${FZF_MATCH_COUNT:-}" =~ ^[0-9]+$ ]]; then
      m=$((10#$FZF_MATCH_COUNT))
    fi
    (( m < 1 )) && m=1

    t="$p"
    case "$op" in
      down)
        n=$((10#${c:-1}))
        t=$((p + n))
        (( t > m )) && t=$m
        ;;
      up)
        n=$((10#${c:-1}))
        t=$((p - n))
        (( t < 1 )) && t=1
        ;;
      G)
        if [[ -n "$c" ]]; then
          t=$((10#$c))
          (( t > m )) && t=$m
          (( t < 1 )) && t=1
        else
          t="$m"
        fi
        ;;
      g)
        if [[ -n "$c" ]]; then
          t=$((10#$c))
          (( t > m )) && t=$m
          (( t < 1 )) && t=1
        else
          t=1
        fi
        ;;
    esac

    out=""
    if [[ -n "$c" ]]; then
      out="change-header(${BASE_HEADER})"
    fi
    if (( t != p )); then
      # Record target position ahead of pos() so the subsequent focus event skips a duplicate reload.
      printf '%d\n' "$t" > "${state}.pos"
      if [[ -n "$out" ]]; then out+="+"; fi
      printf -v reload_cmd '%q render %q %d' "$SELF" "$state" "$t"
      out+="pos(${t})+reload-sync(${reload_cmd})"
    fi
    [[ -n "$out" ]] && printf '%s\n' "$out"
    ;;
  focus)
    [[ "${FZF_INPUT_STATE:-hidden}" == "enabled" ]] && exit 0
    load_env
    pos=1
    if [[ "${FZF_POS:-}" =~ ^[0-9]+$ ]]; then
      pos=$((10#$FZF_POS))
    fi
    cur=0
    if [[ -r "${state}.pos" ]]; then
      read -r cur < "${state}.pos" || true
    fi

    out=""
    if [[ -s "${state}.count" ]]; then
      rm -f "${state}.count"
      out="change-header(${BASE_HEADER})"
    fi
    if [[ "$pos" != "$cur" ]]; then
      if [[ -n "$out" ]]; then out+="+"; fi
      printf -v reload_cmd '%q render %q %d' "$SELF" "$state" "$pos"
      out+="reload-sync(${reload_cmd})"
    fi
    [[ -n "$out" ]] && printf '%s\n' "$out"
    ;;
  esc)
    picker="${3:-}"
    client="${4:-}"
    if [[ "${FZF_INPUT_STATE:-hidden}" == "enabled" ]]; then
      exec "$picker" handle-esc "$client" "$state"
    fi
    if [[ -s "${state}.count" ]]; then
      load_env
      rm -f "${state}.count"
      printf 'change-header(%s)\n' "$BASE_HEADER"
      exit 0
    fi
    printf 'abort\n'
    ;;
  *)
    exit 1
    ;;
esac
