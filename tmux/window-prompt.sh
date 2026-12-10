#!/usr/bin/env bash
set -euo pipefail

export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT_PATH="$SCRIPT_DIR/$(basename "${BASH_SOURCE[0]}")"
# shellcheck source=lib/floating.sh
source "$SCRIPT_DIR/lib/floating.sh"

read_input() {
  local title="$1" hint="$2" initial="$3" placeholder="$4" is_err="${5:-0}"
  python3 "$SCRIPT_DIR/lib/prompt_tui.py" input "$title" "$hint" "$initial" "$placeholder" "$is_err"
}

run_new() {
  local client="$1" sid="$2" cur_path="${3:-$HOME}" default_name="${4:-}" rezoom_pane="${5:-}"

  local name
  if ! name="$(read_input "New Window" "Enter for default · Esc to cancel" "" "$default_name" 0)"; then
    floating_self_close "$client" "$rezoom_pane" 0 ""
    return 0
  fi
  name="$(printf '%s' "$name" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"

  local post_cmd=""
  if [[ -n "$sid" ]]; then
    if [[ -n "$name" ]]; then
      printf -v post_cmd 'tmux new-window -t %q -c %q -n %q' "${sid}:" "$cur_path" "$name"
    else
      printf -v post_cmd 'tmux new-window -t %q -c %q' "${sid}:" "$cur_path"
    fi
  else
    if [[ -n "$name" ]]; then
      printf -v post_cmd 'tmux new-window -c %q -n %q' "$cur_path" "$name"
    else
      printf -v post_cmd 'tmux new-window -c %q' "$cur_path"
    fi
  fi

  floating_self_close "$client" "$rezoom_pane" 0 "$post_cmd"
}

run_rename() {
  local client="$1" wid="$2" cur_name="${3:-}" default_name="${4:-}" rezoom_pane="${5:-}"
  [[ -n "$wid" ]] || return 0

  local name
  if ! name="$(read_input "Rename Window" "Enter to save · Esc to cancel" "$cur_name" "$default_name" 0)"; then
    floating_self_close "$client" "$rezoom_pane" 0 ""
    return 0
  fi
  name="$(printf '%s' "$name" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"

  local post_cmd=""
  if [[ -z "$name" ]]; then
    printf -v post_cmd 'tmux set-window-option -t %q automatic-rename on 2>/dev/null || true; tmux refresh-client -S 2>/dev/null || true' "$wid"
  elif [[ "$name" != "$cur_name" ]]; then
    printf -v post_cmd 'tmux rename-window -t %q %q 2>/dev/null || true; tmux refresh-client -S 2>/dev/null || true' "$wid" "$name"
  fi

  floating_self_close "$client" "$rezoom_pane" 0 "$post_cmd"
}

open_popup() {
  local mode="$1" client="${2:-}"

  local title inner_cmd kind="window-prompt-${mode}"
  if [[ "$mode" == "rename" ]]; then
    local info wid cur_name default_name
    info="$(client_query "$client" "#{window_id}${SEP}#{window_name}${SEP}#{b:pane_current_path}")"
    IFS="$SEP" read -r wid cur_name default_name <<< "$info"
    [[ -n "$wid" ]] || return 0
    title=" Rename Window "
    printf -v inner_cmd '%q run-rename %q %q %q %q {rezoom}' \
      "$SCRIPT_PATH" "$client" "$wid" "$cur_name" "$default_name"
  else
    local info sid cur_path default_name is_floating origin_pane
    info="$(client_query "$client" "#{session_id}${SEP}#{pane_current_path}${SEP}#{b:pane_current_path}${SEP}#{pane_floating_flag}${SEP}#{@floating_origin_pane}")"
    IFS="$SEP" read -r sid cur_path default_name is_floating origin_pane <<< "$info"
    if [[ "$is_floating" == "1" && -n "$origin_pane" ]]; then
      local oinfo
      oinfo="$(tmux display-message -t "$origin_pane" -p "#{pane_current_path}${SEP}#{b:pane_current_path}" 2>/dev/null || true)"
      if [[ -n "$oinfo" ]]; then
        IFS="$SEP" read -r cur_path default_name <<< "$oinfo"
      fi
    fi
    title=" New Window "
    printf -v inner_cmd '%q run-new %q %q %q %q {rezoom}' \
      "$SCRIPT_PATH" "$client" "$sid" "${cur_path:-$HOME}" "$default_name"
  fi

  floating_open \
    --kind "$kind" \
    --client "$client" \
    --width 50 \
    --height 7 \
    --fallback-title "$title" \
    --cmd "$inner_cmd"
}

cmd="${1:-}"
shift || true

case "$cmd" in
  new)
    open_popup new "${1:-}"
    ;;
  rename)
    open_popup rename "${1:-}"
    ;;
  run-new)
    run_new "${1:-}" "${2:-}" "${3:-$HOME}" "${4:-}" "${5:-}"
    ;;
  run-rename)
    run_rename "${1:-}" "${2:-}" "${3:-}" "${4:-}" "${5:-}"
    ;;
  read-input)
    # Usage: read-input <hint> <initial> <placeholder> [is_err] [title]
    read_input "${5:-}" "${1:-}" "${2:-}" "${3:-}" "${4:-0}"
    ;;
  *)
    echo "Usage: $0 {new|rename|run-new|run-rename|read-input}" >&2
    exit 1
    ;;
esac
