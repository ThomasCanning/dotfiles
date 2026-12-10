#!/usr/bin/env bash
set -euo pipefail

export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT_PATH="$SCRIPT_DIR/$(basename "${BASH_SOURCE[0]}")"
# shellcheck source=lib/floating.sh
source "$SCRIPT_DIR/lib/floating.sh"

do_kill_session() {
  local sid="$1" client="${2:-}"
  [[ -n "$sid" ]] || return 0

  # Re-check session count after confirmation and switch to the most recent other session first.
  local total_sessions
  total_sessions="$(tmux list-sessions -F '#{session_id}' 2>/dev/null | wc -l | tr -d '[:space:]')"
  if (( total_sessions > 1 )); then
    local other
    other="$(tmux list-sessions -F "#{session_activity} #{session_id}" 2>/dev/null | sort -rn | awk -v cur="$sid" '$2 != cur { print $2; exit }' || true)"
    if [[ -n "$other" ]]; then
      if [[ -n "$client" ]]; then
        tmux switch-client -c "$client" -t "$other" \; kill-session -t "$sid" 2>/dev/null || true
      else
        tmux switch-client -t "$other" \; kill-session -t "$sid" 2>/dev/null || true
      fi
      return 0
    fi
  fi
  tmux kill-session -t "$sid" 2>/dev/null || true
}

run_prompt() {
  local client="$1" kind="$2" sid="$3" sname="$4" total_sessions="$5" rezoom_pane="${6:-}"

  local prefix suffix
  if (( total_sessions <= 1 )); then
    prefix="Last session "
    suffix=" (tmux will exit)"
  else
    prefix="Last ${kind} in "
    suffix=""
  fi

  local post_cmd=""
  if python3 "$SCRIPT_DIR/lib/prompt_tui.py" confirm "Kill Session" "$prefix" "'${sname}'" "$suffix" "kill session"; then
    printf -v post_cmd '%q do-kill %q %q' "$SCRIPT_PATH" "$sid" "$client"
    floating_self_close "$client" "" 0 "$post_cmd"
  else
    floating_self_close "$client" "$rezoom_pane" 0 ""
  fi
}

confirm_kill_session() {
  local kind="$1" client="${2:-}"

  local info sid sname
  info="$(client_query "$client" "#{session_id}${SEP}#{session_name}")"
  IFS="$SEP" read -r sid sname <<< "$info"
  [[ -n "$sid" ]] || return 0

  local total_sessions
  total_sessions="$(tmux list-sessions -F '#{session_id}' 2>/dev/null | wc -l | tr -d '[:space:]')"

  local inner_cmd
  printf -v inner_cmd '%q run-prompt %q %q %q %q %q {rezoom}' \
    "$SCRIPT_PATH" "$client" "$kind" "$sid" "$sname" "$total_sessions"

  floating_open \
    --kind safe-kill \
    --client "$client" \
    --width 54 \
    --height 7 \
    --fallback-title " Kill Session " \
    --cmd "$inner_cmd"
}

cmd="${1:-}"
shift || true

case "$cmd" in
  pane)
    confirm_kill_session pane "${1:-}"
    ;;
  window)
    confirm_kill_session window "${1:-}"
    ;;
  run-prompt)
    run_prompt "${1:-}" "${2:-pane}" "${3:-}" "${4:-}" "${5:-1}" "${6:-}"
    ;;
  do-kill)
    do_kill_session "${1:-}" "${2:-}"
    ;;
  *)
    echo "Usage: $0 {pane|window|run-prompt|do-kill}" >&2
    exit 1
    ;;
esac
