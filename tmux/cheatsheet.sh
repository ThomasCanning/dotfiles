#!/usr/bin/env bash
set -euo pipefail

export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT_PATH="$SCRIPT_DIR/$(basename "${BASH_SOURCE[0]}")"
# shellcheck source=lib/floating.sh
source "$SCRIPT_DIR/lib/floating.sh"

section() {
  local color="$1" title="$2"
  printf '\n %s%s%s%s\n' "$C_BOLD" "$color" "$title" "$C_RESET"
}

entry() {
  local key="$1" desc="$2" hint="${3:-}"
  local pad=$((24 - ${#key}))
  if (( pad < 2 )); then pad=2; fi
  local spaces
  spaces="$(printf '%*s' "$pad" '')"
  if [[ -n "$hint" ]]; then
    printf '   %s%s%s%s%s%s%s  %s%s%s\n' \
      "$C_BOLD" "$C_LAVENDER" "$key" "$C_RESET" "$spaces" \
      "$C_FG" "$desc" "$C_OVERLAY" "$hint" "$C_RESET"
  else
    printf '   %s%s%s%s%s%s%s%s\n' \
      "$C_BOLD" "$C_LAVENDER" "$key" "$C_RESET" "$spaces" \
      "$C_FG" "$desc" "$C_RESET"
  fi
}

render_entries() {
  load_active_theme

  printf ' %s%sPOPUPS%s\n' "$C_BOLD" "$C_MAUVE" "$C_RESET"
  entry "C-Space m"             "Home launcher for all popups"        "(or click  top-right)"
  entry "C-Space s"             "Session & window browser"            "(or click session name top-left)"
  entry "C-Space a"             "Claude Code inbox across sessions"   "(sorted by ! / ⟳ / ✓)"
  entry "C-Space t"             "Running shell processes & ports"     "(jump · x kill · X force-kill)"
  entry "C-Space g"             "Theme & font switcher"               "(13 themes · live preview · ⏎ keep)"

  section "$C_YELLOW" "SCROLLBACK & CLIPBOARD"
  entry "C-Space P"             "Copy entire pane scrollback to clipboard"
  entry "C-Space E"             "Open pane scrollback in Neovim"      "(search with /, yank with visual)"
  entry "C-Space ["             "Enter vi copy mode"                  "(Space select · y copy · / search · q exit)"
  entry "C-Space y"             "Copy current command line to clipboard"
  entry "C-Space Y"             "Copy current pane folder path to clipboard"

  section "$C_BLUE" "PANES & SPLITS"
  entry "Ctrl-h / j / k / l"    "Move across tmux panes & Neovim splits"
  entry "C-Space f"             "Fork Claude Code into horizontal split" "(keeps original pane)"
  entry "C-Space z"             "Zoom / unzoom current pane full-screen"
  entry "C-Space q"             "Flash pane numbers"                  "(press number to jump)"
  entry "C-Space {  /  }"       "Swap pane with previous / next"
  entry "C-Space !"             "Break current pane into its own window"
  entry "C-Space Space"         "Cycle pane layouts"

  section "$C_GREEN" "WINDOWS"
  entry "C-Space C"             "New window running Claude Code"      "(same folder)"
  entry "C-Space F"             "Fork Claude Code into new window"    "(keeps original pane)"
  entry "C-Space n  /  p"       "Next / previous window"              "(or wheel on tab bar)"
  entry "C-Space ,"             "Rename current window"
  entry "C-Space &"             "Close current window"                "(confirms if last in session)"
  entry "C-Space w"             "Native tmux window & pane tree"

  section "$C_LAVENDER" "SESSIONS & CONFIG"
  entry "C-Space L"             "Switch back to last session"
  entry "C-Space \$"            "Rename current session"
  entry "C-Space d"             "Detach from tmux"                    "(sessions stay running)"
  entry "C-Space r"             "Reload ~/.tmux.conf"
  entry "C-Space C-s / C-r"     "Save / restore sessions manually"    "(auto-saves every 5m & on detach)"
}

header_text() {
  printf '%s%sPrefix:%s %sC-Space%s   %s·   / search bindings%s' \
    "$C_BOLD" "$C_LAVENDER" "$C_RESET" \
    "$C_BOLD" "$C_FG" "$C_OVERLAY" "$C_RESET"
}

footer_text() {
  local search="${1:-0}"
  if [[ "$search" == "1" ]]; then
    printf '%sesc%s clear search   %s^c%s close' \
      "$C_LAVENDER" "$C_SUBTEXT" \
      "$C_LAVENDER" "$C_SUBTEXT"
    return
  fi
  printf '%sj/k%s scroll   %sg/G%s top/bottom   %s/%s search   %sq / esc%s close' \
    "$C_LAVENDER" "$C_SUBTEXT" \
    "$C_LAVENDER" "$C_SUBTEXT" \
    "$C_LAVENDER" "$C_SUBTEXT" \
    "$C_LAVENDER" "$C_SUBTEXT"
}

enter_search() {
  load_active_theme
  local footer
  footer="$(footer_text 1)"
  printf 'hide-header+show-input+unbind(%s)+change-footer(%s)\n' "$BROWSE_KEYS" "$footer"
}

handle_esc() {
  if [[ "${FZF_INPUT_STATE:-hidden}" != "enabled" ]]; then
    printf 'abort\n'
    return
  fi
  load_active_theme
  local footer
  footer="$(footer_text 0)"
  printf 'clear-query+hide-input+show-header+rebind(%s)+change-footer(%s)\n' "$BROWSE_KEYS" "$footer"
}

run_sheet() {
  local client="${1:-}" rezoom_pane="${2:-}"
  load_active_theme
  export SHELL="/bin/bash"

  local color_spec init_header init_footer
  color_spec="$(fzf_color_spec 0 0)"
  init_header="$(header_text)"
  init_footer="$(footer_text 0)"

  render_entries | fzf \
    --ansi \
    --no-input \
    --no-sort \
    --layout=reverse \
    --border=none \
    --padding=0,1 \
    --header-first \
    --header="$init_header" \
    --header-border=line \
    --input-border=line \
    --footer-border=line \
    --info=inline-right \
    --gutter=' ' \
    --pointer='▎' \
    --prompt='Search ❯ ' \
    --ghost='filter bindings (scrollback, split, claude, copy...)...' \
    --footer="$init_footer" \
    --color="$color_spec" \
    --bind="j:down,k:up,g:first,G:last,q:abort,enter:abort" \
    --bind="/:transform('$SCRIPT_PATH' enter-search)" \
    --bind="i:transform('$SCRIPT_PATH' enter-search)" \
    --bind="esc:transform('$SCRIPT_PATH' handle-esc)" \
    >/dev/null || true

  floating_self_close "$client" "$rezoom_pane" 0 ""
}

open_popup() {
  local client="${1:-}"
  if ! command -v fzf >/dev/null 2>&1; then
    tmux list-keys -N
    return
  fi

  local run_cmd
  printf -v run_cmd '%q run %q {rezoom}' "$SCRIPT_PATH" "$client"
  floating_open \
    --kind cheatsheet \
    --client "$client" \
    --width 76% \
    --height 82% \
    --fallback-title " Keybindings " \
    --cmd "$run_cmd"
}

cmd="${1:-open}"
shift || true

case "$cmd" in
  open|toggle)
    open_popup "${1:-}"
    ;;
  run)
    run_sheet "${1:-}" "${2:-}"
    ;;
  enter-search)
    enter_search
    ;;
  handle-esc)
    handle_esc
    ;;
  *)
    echo "Usage: $0 {open|toggle|run|enter-search|handle-esc}" >&2
    exit 1
    ;;
esac
