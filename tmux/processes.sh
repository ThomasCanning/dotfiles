#!/usr/bin/env bash
set -euo pipefail

export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT_PATH="$SCRIPT_DIR/$(basename "${BASH_SOURCE[0]}")"
HELPER="$SCRIPT_DIR/lib/shell_procs.py"
# shellcheck source=lib/floating.sh
source "$SCRIPT_DIR/lib/floating.sh"

PROC_BROWSE_KEYS="j,k,g,G,q,/,i,o,x,X,r"

resolve_cur_pane() {
  local client="${1:-}"
  client_query "$client" '#{?#{pane_floating_flag},#{@floating_origin_pane},#{pane_id}}'
}

header_text() {
  python3 "$HELPER" header
}

footer_text() {
  local search="${1:-0}"
  if [[ "$search" == "1" ]]; then
    printf '%s⏎%s jump   %s^o%s open   %s^x%s kill   %sesc%s browse' \
      "$C_LAVENDER" "$C_SUBTEXT" \
      "$C_LAVENDER" "$C_SUBTEXT" \
      "$C_LAVENDER" "$C_SUBTEXT" \
      "$C_LAVENDER" "$C_SUBTEXT"
    return
  fi
  printf '%sj/k%s move  %s⏎%s jump  %so%s open  %sx%s kill  %sX%s force  %sq%s quit' \
    "$C_LAVENDER" "$C_SUBTEXT" \
    "$C_LAVENDER" "$C_SUBTEXT" \
    "$C_LAVENDER" "$C_SUBTEXT" \
    "$C_LAVENDER" "$C_SUBTEXT" \
    "$C_LAVENDER" "$C_SUBTEXT" \
    "$C_LAVENDER" "$C_SUBTEXT"
}

list_items() {
  local client="${1:-}"
  local cur_pane
  cur_pane="$(resolve_cur_pane "$client")"
  python3 "$HELPER" list "$cur_pane"
}

render_preview() {
  local kind="$1" pid="${2:-}" pane_id="${3:-}"
  python3 "$HELPER" preview "$kind" "$pid" "$pane_id" "${FZF_PREVIEW_COLUMNS:-60}" "${FZF_PREVIEW_LINES:-26}"
}

enter_search() {
  load_active_theme
  local footer
  footer="$(footer_text 1)"
  printf 'hide-header+show-input+unbind(%s)+change-footer(%s)\n' "$PROC_BROWSE_KEYS" "$footer"
}

handle_esc() {
  if [[ "${FZF_INPUT_STATE:-hidden}" != "enabled" ]]; then
    printf 'abort\n'
    return
  fi
  load_active_theme
  local header footer
  header="$(header_text)"
  footer="$(footer_text 0)"
  printf 'clear-query+hide-input+change-header(%s)+show-header+rebind(%s)+change-footer(%s)\n' \
    "$header" "$PROC_BROWSE_KEYS" "$footer"
}

refresh_view() {
  local client="${1:-}"
  load_active_theme
  local header header_vis=""
  header="$(header_text)"
  if [[ "${FZF_INPUT_STATE:-hidden}" == "enabled" ]]; then
    header_vis="+hide-header"
  fi
  printf "reload('%s' list '%s')+change-header(%s)%s+refresh-preview\n" \
    "$SCRIPT_PATH" "$client" "$header" "$header_vis"
}

open_url() {
  local url="${1:-}"
  [[ "$url" =~ ^https?:// ]] || return 0
  if [[ -d "/Applications/Google Chrome.app" ]]; then
    open -a "Google Chrome" "$url" >/dev/null 2>&1 || open "$url" >/dev/null 2>&1 || true
  else
    open "$url" >/dev/null 2>&1 || true
  fi
}

open_modal_child() {
  local client="$1" parent_fp="$2" width="$3" title="$4" inner_cmd="$5"
  local chan="tmux-proc-modal-$$-$RANDOM"
  local wrapped_cmd
  printf -v wrapped_cmd 'trap "tmux wait-for -S %q 2>/dev/null || true" EXIT; %s' "$chan" "$inner_cmd"
  floating_open \
    --kind modal-child \
    --client "$client" \
    --parent "$parent_fp" \
    --wait-chan "$chan" \
    --no-toggle \
    --width "$width" \
    --height 7 \
    --fallback-title "$title" \
    --cmd "$wrapped_cmd"
}

prompt_kill() {
  local kind="$1" pid="${2:-}" label="${3:-}" mode="${4:-TERM}"
  if [[ "$kind" != "proc" || -z "$pid" ]]; then
    return 0
  fi
  local title="Kill Process" verb="kill" prefix="Stop "
  if [[ "$mode" == "KILL" ]]; then
    title="Force Kill"
    verb="force-kill"
    prefix="SIGKILL "
  fi
  local disp="${label:-PID $pid}"
  if python3 "$SCRIPT_DIR/lib/prompt_tui.py" confirm "$title" "$prefix" "'${disp}'" " (PID ${pid})" "$verb"; then
    python3 "$HELPER" kill "$pid" "$mode"
  fi
}

prompt_kill_popup() {
  local client="$1" parent_fp="${2:-}" kind="${3:-}" pid="${4:-}" label="${5:-}" mode="${6:-TERM}"
  if [[ "$kind" != "proc" || -z "$pid" ]]; then
    return 0
  fi
  local title=" Kill Process "
  if [[ "$mode" == "KILL" ]]; then
    title=" Force Kill "
  fi
  if [[ -n "$parent_fp" ]]; then
    local inner_cmd
    printf -v inner_cmd '%q prompt-kill %q %q %q %q' "$SCRIPT_PATH" "$kind" "$pid" "$label" "$mode"
    open_modal_child "$client" "$parent_fp" 56 "$title" "$inner_cmd"
  else
    prompt_kill "$kind" "$pid" "$label" "$mode"
  fi
}

# Polls processes/ports while the popup is open: reloads the list only when
# running jobs or listening ports change, and refreshes the preview pane otherwise.
watch_loop() {
  local sock="$1" parent_pid="$2"
  local tries=0
  while [[ ! -S "$sock" ]] && (( tries < 30 )); do
    kill -0 "$parent_pid" 2>/dev/null || return 0
    sleep 0.1
    tries=$((tries + 1))
  done
  [[ -S "$sock" ]] || return 0

  local last_snap cur_snap
  last_snap="$(python3 "$HELPER" snapshot 2>/dev/null || true)"

  while [[ -S "$sock" ]] && kill -0 "$parent_pid" 2>/dev/null; do
    sleep 1.5
    [[ -S "$sock" ]] || break
    cur_snap="$(python3 "$HELPER" snapshot 2>/dev/null || true)"
    if [[ "$cur_snap" != "$last_snap" ]]; then
      last_snap="$cur_snap"
      curl -sf --max-time 1 --unix-socket "$sock" -X POST http://localhost/ -d 'trigger(f12)' >/dev/null 2>&1 || break
    else
      curl -sf --max-time 1 --unix-socket "$sock" -X POST http://localhost/ -d 'refresh-preview' >/dev/null 2>&1 || break
    fi
  done
}

run_popup() {
  local client="${1:-}" rezoom_pane="${2:-}"
  load_active_theme
  export SHELL="/bin/bash"

  SOCK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/tmux-processes.XXXXXX")"
  chmod 700 "$SOCK_DIR"
  local sock="$SOCK_DIR/fzf.sock"
  WATCHER_PID=""
  trap 'kill "${WATCHER_PID:-}" 2>/dev/null || true; rm -rf "${SOCK_DIR:-}"' EXIT HUP TERM

  watch_loop "$sock" "$$" </dev/null >/dev/null 2>&1 &
  WATCHER_PID="$!"

  local parent_fp="" prompt_action="execute"
  if [[ -n "${TMUX_PANE:-}" ]]; then
    local ff
    ff="$(tmux display-message -t "$TMUX_PANE" -p '#{pane_floating_flag}' 2>/dev/null || echo 0)"
    if [[ "$ff" == "1" ]]; then
      parent_fp="$TMUX_PANE"
      prompt_action="execute-silent"
    fi
  fi

  local color_spec init_header init_footer
  color_spec="$(fzf_color_spec 1 1)"
  init_header="$(header_text)"
  init_footer="$(footer_text 0)"

  local kill_term_bind kill_force_bind
  kill_term_bind="${prompt_action}('$SCRIPT_PATH' prompt-kill-popup '$client' '$parent_fp' {1} {2} {4} TERM)+trigger(f12)"
  kill_force_bind="${prompt_action}('$SCRIPT_PATH' prompt-kill-popup '$client' '$parent_fp' {1} {2} {4} KILL)+trigger(f12)"

  local selected=""
  selected="$(
    list_items "$client" | fzf \
      --listen="$sock" \
      --ansi \
      --no-input \
      --delimiter=$'\t' \
      --with-nth=6.. \
      --id-nth=1,2 \
      --layout=reverse \
      --border=none \
      --padding=0,1 \
      --header-first \
      --header="$init_header" \
      --header-border=line \
      --input-border=line \
      --footer-border=line \
      --preview-window='right:52%:border-line' \
      --info=inline-right \
      --gutter=' ' \
      --pointer='▎' \
      --prompt='Processes ❯ ' \
      --ghost='filter by command, port, session...' \
      --footer="$init_footer" \
      --color="$color_spec" \
      --preview="'$SCRIPT_PATH' preview {1} {2} {3}" \
      --bind="j:down,k:up,g:first,G:last,q:abort" \
      --bind="r:trigger(f12)" \
      --bind="o:execute-silent('$SCRIPT_PATH' open-url {5})" \
      --bind="ctrl-o:execute-silent('$SCRIPT_PATH' open-url {5})" \
      --bind="x:${kill_term_bind}" \
      --bind="ctrl-x:${kill_term_bind}" \
      --bind="X:${kill_force_bind}" \
      --bind="/:transform('$SCRIPT_PATH' enter-search)" \
      --bind="i:transform('$SCRIPT_PATH' enter-search)" \
      --bind="esc:transform('$SCRIPT_PATH' handle-esc)" \
      --bind="f12:track-current+transform('$SCRIPT_PATH' refresh '$client')"
  )" || true

  kill "$WATCHER_PID" 2>/dev/null || true

  local post_cmd=""
  if [[ -n "$selected" ]]; then
    local kind pid pane_id
    IFS=$'\t' read -r kind pid pane_id _ <<< "$selected"
    if [[ "$kind" == "proc" && -n "$pane_id" ]]; then
      if [[ -n "$client" ]]; then
        printf -v post_cmd 'tmux switch-client -c %q -t %q' "$client" "$pane_id"
      else
        printf -v post_cmd 'tmux switch-client -t %q' "$pane_id"
      fi
    elif [[ "$kind" == "proc" && -n "$pid" ]]; then
      printf -v post_cmd 'tmux display-message %q 2>/dev/null || true' "PID $pid is not attached to a tmux pane"
    fi
  fi

  floating_self_close "$client" "$rezoom_pane" 0 "$post_cmd"
}

open_popup() {
  local client="${1:-}"
  if ! command -v fzf >/dev/null 2>&1; then
    tmux display-message "fzf is required for the Processes popup"
    return
  fi

  local run_cmd
  printf -v run_cmd '%q run %q {rezoom}' "$SCRIPT_PATH" "$client"
  floating_open \
    --kind processes \
    --client "$client" \
    --width 88% \
    --height 78% \
    --fallback-title " Processes " \
    --cmd "$run_cmd"
}

cmd="${1:-open}"
shift || true

case "$cmd" in
  open|toggle)
    open_popup "${1:-}"
    ;;
  run)
    run_popup "${1:-}" "${2:-}"
    ;;
  list)
    list_items "${1:-}"
    ;;
  preview)
    render_preview "${1:-}" "${2:-}" "${3:-}"
    ;;
  enter-search)
    enter_search
    ;;
  handle-esc)
    handle_esc
    ;;
  refresh)
    refresh_view "${1:-}"
    ;;
  prompt-kill)
    prompt_kill "${1:-}" "${2:-}" "${3:-}" "${4:-TERM}"
    ;;
  prompt-kill-popup)
    prompt_kill_popup "${1:-}" "${2:-}" "${3:-}" "${4:-}" "${5:-}" "${6:-TERM}"
    ;;
  open-url)
    open_url "${1:-}"
    ;;
  *)
    echo "Usage: $0 {open|toggle|run|list|preview|enter-search|handle-esc|refresh|prompt-kill|prompt-kill-popup|open-url}" >&2
    exit 1
    ;;
esac
