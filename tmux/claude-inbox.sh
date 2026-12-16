#!/usr/bin/env bash
set -euo pipefail

export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT_PATH="$SCRIPT_DIR/$(basename "${BASH_SOURCE[0]}")"
# shellcheck source=lib/floating.sh
source "$SCRIPT_DIR/lib/floating.sh"

INBOX_BROWSE_KEYS="j,k,g,G,q,/,i,space"

is_claude_pane() {
  local cmd="$1" title="$2" state="$3"
  if [[ -n "$state" ]]; then
    return 0
  fi
  if [[ "$cmd" == "claude" || "$cmd" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    return 0
  fi
  case "$title" in
    "✳ "*|"Claude Code"*|"⠋ "*|"⠙ "*|"⠹ "*|"⠸ "*|"⠼ "*|"⠴ "*|"⠦ "*|"⠧ "*|"⠇ "*|"⠏ "*|"⠂ "*|"⠐ "*|"⠠ "*|"⠄ "*)
      return 0
      ;;
  esac
  return 1
}

clean_title() {
  local title="$1" fallback="$2"
  local t="$title"
  # Strip leading Claude sparkle or braille spinner glyph plus space.
  case "$t" in
    "✳ "*|"⠋ "*|"⠙ "*|"⠹ "*|"⠸ "*|"⠼ "*|"⠴ "*|"⠦ "*|"⠧ "*|"⠇ "*|"⠏ "*|"⠂ "*|"⠐ "*|"⠠ "*|"⠄ "*|"⠁ "*|"⠈ "*|"⢀ "*|"⡀ "*|"✶ "*|"✻ "*|"✽ "*|"✢ "*|"· "*)
      t="${t#* }"
      ;;
  esac
  # Fall back to window name when the pane title is empty or a generic user@host shell prompt.
  if [[ -z "$t" || "$t" == *@*:* || "$t" == "Claude Code" ]]; then
    printf '%s' "$fallback"
  else
    printf '%s' "$t"
  fi
}

state_rank() {
  case "$1" in
    waiting) printf '0' ;;
    running) printf '1' ;;
    done)    printf '2' ;;
    *)       printf '3' ;;
  esac
}

state_icon() {
  local b
  b="$(claude_badge "$1")"
  if [[ -n "$b" ]]; then
    printf '%s' "$b"
  else
    printf '%s·%s' "$C_OVERLAY" "$C_RESET"
  fi
}

state_pill() {
  local p
  p="$(claude_pill "$1")"
  if [[ -n "$p" ]]; then
    printf '%s' "$p"
  else
    printf '%s· idle%s' "$C_OVERLAY" "$C_RESET"
  fi
}

header_text() {
  local w=0 r=0 d=0 idle=0
  local cmd title state
  while IFS="$SEP" read -r cmd title state; do
    if ! is_claude_pane "$cmd" "$title" "$state"; then
      continue
    fi
    case "$state" in
      waiting) w=$((w + 1)) ;;
      running) r=$((r + 1)) ;;
      done)    d=$((d + 1)) ;;
      *)       idle=$((idle + 1)) ;;
    esac
  done < <(tmux list-panes -a -F "#{pane_current_command}${SEP}#{pane_title}${SEP}#{@claude_state}" 2>/dev/null || true)

  local counts=""
  if (( w > 0 )); then counts+=" ${C_BOLD}${C_RED}${w}!${C_RESET}"; fi
  if (( r > 0 )); then counts+=" ${C_YELLOW}${r}⟳${C_RESET}"; fi
  if (( d > 0 )); then counts+=" ${C_GREEN}${d}✓${C_RESET}"; fi
  if (( w == 0 && r == 0 && d == 0 && idle > 0 )); then
    counts+=" ${C_OVERLAY}${idle} idle${C_RESET}"
  fi

  if [[ -n "$counts" ]]; then
    printf '%s%sClaude%s %s  %s·  / search%s' \
      "$C_BOLD" "$C_LAVENDER" "$C_RESET" "$counts" "$C_OVERLAY" "$C_RESET"
  else
    printf '%s%sClaude%s  %s·  / search%s' \
      "$C_BOLD" "$C_LAVENDER" "$C_RESET" "$C_OVERLAY" "$C_RESET"
  fi
}

footer_text() {
  local search="${1:-0}"
  if [[ "$search" == "1" ]]; then
    printf '%s⏎%s jump     %sesc%s browse' \
      "$C_LAVENDER" "$C_SUBTEXT" \
      "$C_LAVENDER" "$C_SUBTEXT"
    return
  fi
  printf '%sj/k%s move  %s⏎%s jump  %sspace%s seen  %s/%s search  %sq%s quit' \
    "$C_LAVENDER" "$C_SUBTEXT" \
    "$C_LAVENDER" "$C_SUBTEXT" \
    "$C_LAVENDER" "$C_SUBTEXT" \
    "$C_LAVENDER" "$C_SUBTEXT" \
    "$C_LAVENDER" "$C_SUBTEXT"
}

list_items() {
  local client="${1:-}"
  load_active_theme

  local cur_pid
  cur_pid="$(client_query "$client" '#{?#{pane_floating_flag},#{@floating_origin_pane},#{pane_id}}')"

  local rows=()
  local max_loc=8
  local act sid sname wid widx wname pid cmd title state
  while IFS="$SEP" read -r act sid sname wid widx wname pid cmd title state; do
    [[ -n "$pid" ]] || continue
    if ! is_claude_pane "$cmd" "$title" "$state"; then
      continue
    fi
    local rank inv_act loc clean
    rank="$(state_rank "$state")"
    inv_act=$((9999999999 - act))
    loc="${sname}:${widx}"
    if (( ${#loc} > max_loc )); then
      max_loc="${#loc}"
    fi
    clean="$(clean_title "$title" "$wname")"
    rows+=("$(printf '%s%s%010d%s%s%s%s%s%s%s%s%s%s%s%s' \
      "$rank" "$SEP" "$inv_act" "$SEP" \
      "$pid" "$SEP" "$sname" "$SEP" "$widx" "$SEP" "$state" "$SEP" "$clean" "$SEP" "$wname")")
  done < <(tmux list-panes -a -F "#{window_activity}${SEP}#{session_id}${SEP}#{session_name}${SEP}#{window_id}${SEP}#{window_index}${SEP}#{window_name}${SEP}#{pane_id}${SEP}#{pane_current_command}${SEP}#{pane_title}${SEP}#{@claude_state}" 2>/dev/null || true)

  if (( ${#rows[@]} == 0 )); then
    printf 'empty\t\t  %sNo active Claude Code panes%s\n' "$C_OVERLAY" "$C_RESET"
    return
  fi
  if (( max_loc > 18 )); then
    max_loc=18
  fi

  local _rk _ia clean
  while IFS="$SEP" read -r _rk _ia pid sname widx state clean wname; do
    local icon
    icon="$(state_icon "$state")"

    local loc="${sname}:${widx}"
    local disp_loc
    disp_loc="$(truncate_str "$loc" "$max_loc")"
    local pad=$((max_loc - ${#disp_loc} + 2))
    local spaces
    spaces="$(printf '%*s' "$pad" '')"

    local loc_colored
    if [[ "$disp_loc" == *:* ]]; then
      loc_colored="${C_SUBTEXT}${disp_loc%:*}:${C_OVERLAY}${disp_loc##*:}${C_RESET}"
    else
      loc_colored="${C_SUBTEXT}${disp_loc}${C_RESET}"
    fi

    local title_colored
    if [[ "$pid" == "$cur_pid" ]]; then
      title_colored="${C_BOLD}${C_LAVENDER}${clean}${C_RESET}"
    elif [[ "$state" == "waiting" ]]; then
      title_colored="${C_BOLD}${C_FG}${clean}${C_RESET}"
    else
      title_colored="${C_FG}${clean}${C_RESET}"
    fi

    printf 'pane\t%s\t%s %s%s%s\n' \
      "$pid" "$icon" "$loc_colored" "$spaces" "$title_colored"
  done < <(printf '%s\n' "${rows[@]}" | LC_ALL=C sort)
}

render_preview() {
  local kind="$1" pane_id="${2:-}"
  load_active_theme

  if [[ "$kind" == "empty" || -z "$pane_id" ]]; then
    printf '\n  %sNo Claude Code sessions detected.%s\n' "$C_SUBTEXT" "$C_RESET"
    printf '  %sStart Claude in any tmux pane and it will show up here.%s\n' "$C_OVERLAY" "$C_RESET"
    return
  fi

  local cols="${FZF_PREVIEW_COLUMNS:-60}"
  local lines="${FZF_PREVIEW_LINES:-28}"
  local rule
  rule="$(make_rule "$cols")"

  local info
  info="$(tmux display-message -t "$pane_id" -p "#{session_name}${SEP}#{window_index}${SEP}#{window_name}${SEP}#{pane_title}${SEP}#{@claude_state}${SEP}#{pane_current_path}${SEP}#{window_activity}" 2>/dev/null || true)"
  [[ -n "$info" ]] || return

  local sname widx wname title state cur_path act
  IFS="$SEP" read -r sname widx wname title state cur_path act <<< "$info"

  local clean pill rel
  clean="$(clean_title "$title" "$wname")"
  pill="$(state_pill "$state")"
  rel="$(relative_time "$act")"

  local max_title=$((cols - 16))
  if (( max_title < 16 )); then max_title=16; fi
  local disp_title
  disp_title="$(truncate_str "$clean" "$max_title")"

  local loc_part="${sname}:${widx} · ${wname}"
  local path_budget=$((cols - ${#loc_part} - ${#rel} - 8))
  local path_part=""
  if (( path_budget >= 10 )); then
    path_part="  ·  $(shorten_path "$cur_path" "$path_budget")"
  fi

  printf ' %s%s%s%s  %s\n' "$C_BOLD" "$C_LAVENDER" "$disp_title" "$C_RESET" "$pill"
  printf ' %s%s%s%s%s  ·  %s%s\n' \
    "$C_SUBTEXT" "$loc_part" "$C_OVERLAY" "$path_part" "$C_OVERLAY" "$rel" "$C_RESET"
  printf '%s%s%s\n' "$C_SURFACE1" "$rule" "$C_RESET"

  local avail=$((lines - 4))
  if (( avail < 4 )); then avail=4; fi
  capture_trimmed "$pane_id" "$avail"
}

enter_search() {
  load_active_theme
  local footer
  footer="$(footer_text 1)"
  printf 'hide-header+show-input+unbind(%s)+change-footer(%s)\n' "$INBOX_BROWSE_KEYS" "$footer"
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
    "$header" "$INBOX_BROWSE_KEYS" "$footer"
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

mark_seen() {
  local kind="${1:-}" pane_id="${2:-}" client="${3:-}"
  if [[ "$kind" != "pane" || -z "$pane_id" ]]; then
    return 0
  fi

  local cur_state
  cur_state="$(tmux display-message -t "$pane_id" -p '#{@claude_state}' 2>/dev/null || true)"
  if [[ "$cur_state" != "done" ]]; then
    return 0
  fi

  tmux set-option -p -u -t "$pane_id" @claude_state 2>/dev/null || true
  if [[ -n "$client" ]]; then
    tmux refresh-client -t "$client" -S 2>/dev/null || tmux refresh-client -S 2>/dev/null || true
  else
    tmux refresh-client -S 2>/dev/null || true
  fi

  load_active_theme
  local header header_vis="" pos="${FZF_POS:-1}"
  header="$(header_text)"
  if [[ "${FZF_INPUT_STATE:-hidden}" == "enabled" ]]; then
    header_vis="+hide-header"
  fi
  # Disable any tracking left over from a background refresh so the cursor stays at pos
  # for rapid triaging instead of following the cleared item down into the idle section.
  printf "untrack-current+reload-sync('%s' list '%s')+wait+pos(%s)+change-header(%s)%s+refresh-preview\n" \
    "$SCRIPT_PATH" "$client" "$pos" "$header" "$header_vis"
}

pane_snapshot() {
  tmux list-panes -a -F "#{pane_id}${SEP}#{@claude_state}${SEP}#{pane_title}${SEP}#{pane_current_command}" 2>/dev/null || true
}

# Polls tmux while the popup is open: reloads the list when a pane's state or title changes,
# and otherwise refreshes only the preview pane so live output streams without moving focus.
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
  last_snap="$(pane_snapshot)"

  while [[ -S "$sock" ]] && kill -0 "$parent_pid" 2>/dev/null; do
    sleep 1.5
    [[ -S "$sock" ]] || break
    cur_snap="$(pane_snapshot)"
    if [[ "$cur_snap" != "$last_snap" ]]; then
      last_snap="$cur_snap"
      curl -sf --unix-socket "$sock" -X POST http://localhost/ -d 'trigger(f12)' >/dev/null 2>&1 || break
    else
      curl -sf --unix-socket "$sock" -X POST http://localhost/ -d 'refresh-preview' >/dev/null 2>&1 || break
    fi
  done
}

run_inbox() {
  local client="${1:-}" rezoom_pane="${2:-}"
  load_active_theme
  export SHELL="/bin/bash"

  SOCK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/tmux-claude-inbox.XXXXXX")"
  chmod 700 "$SOCK_DIR"
  local sock="$SOCK_DIR/fzf.sock"
  WATCHER_PID=""
  trap 'kill "${WATCHER_PID:-}" 2>/dev/null || true; rm -rf "${SOCK_DIR:-}"' EXIT HUP TERM

  watch_loop "$sock" "$$" </dev/null >/dev/null 2>&1 &
  WATCHER_PID="$!"

  local color_spec init_header init_footer
  color_spec="$(fzf_color_spec 1 1)"
  init_header="$(header_text)"
  init_footer="$(footer_text 0)"

  local selected=""
  selected="$(
    list_items "$client" | fzf \
      --listen="$sock" \
      --ansi \
      --no-input \
      --delimiter=$'\t' \
      --with-nth=3.. \
      --id-nth=1,2 \
      --layout=reverse \
      --border=none \
      --padding=0,1 \
      --header-first \
      --header="$init_header" \
      --header-border=line \
      --input-border=line \
      --footer-border=line \
      --preview-window='right:56%:border-line' \
      --info=inline-right \
      --gutter=' ' \
      --pointer='▎' \
      --prompt='Claude ❯ ' \
      --ghost='filter conversations...' \
      --footer="$init_footer" \
      --color="$color_spec" \
      --preview="'$SCRIPT_PATH' preview {1} {2}" \
      --bind="j:down,k:up,g:first,G:last,q:abort" \
      --bind="space:transform('$SCRIPT_PATH' mark-seen {1} {2} '$client')" \
      --bind="/:transform('$SCRIPT_PATH' enter-search)" \
      --bind="i:transform('$SCRIPT_PATH' enter-search)" \
      --bind="esc:transform('$SCRIPT_PATH' handle-esc)" \
      --bind="f12:track-current+transform('$SCRIPT_PATH' refresh '$client')"
  )" || true

  kill "$WATCHER_PID" 2>/dev/null || true

  local post_cmd=""
  if [[ -n "$selected" ]]; then
    local kind pane_id
    IFS=$'\t' read -r kind pane_id _ <<< "$selected"
    if [[ "$kind" == "pane" && -n "$pane_id" ]]; then
      if [[ -n "$client" ]]; then
        printf -v post_cmd 'tmux switch-client -c %q -t %q' "$client" "$pane_id"
      else
        printf -v post_cmd 'tmux switch-client -t %q' "$pane_id"
      fi
    fi
  fi

  floating_self_close "$client" "$rezoom_pane" 0 "$post_cmd"
}

open_popup() {
  local client="${1:-}"
  if ! command -v fzf >/dev/null 2>&1; then
    tmux choose-tree -Zw
    return
  fi

  local run_cmd
  printf -v run_cmd '%q run %q {rezoom}' "$SCRIPT_PATH" "$client"
  floating_open \
    --kind claude-inbox \
    --client "$client" \
    --width 84% \
    --height 76% \
    --fallback-title " Claude Inbox " \
    --cmd "$run_cmd"
}

cmd="${1:-open}"
shift || true

case "$cmd" in
  open|toggle)
    open_popup "${1:-}"
    ;;
  run)
    run_inbox "${1:-}" "${2:-}"
    ;;
  list)
    list_items "${1:-}"
    ;;
  preview)
    render_preview "${1:-}" "${2:-}"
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
  mark-seen)
    mark_seen "${1:-}" "${2:-}" "${3:-}"
    ;;
  *)
    echo "Usage: $0 {open|toggle|run|list|preview|enter-search|handle-esc|refresh|mark-seen}" >&2
    exit 1
    ;;
esac
