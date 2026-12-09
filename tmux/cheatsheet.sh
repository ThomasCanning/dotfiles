#!/usr/bin/env bash
set -euo pipefail

export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT_PATH="$SCRIPT_DIR/$(basename "${BASH_SOURCE[0]}")"
THEMES_DIR="$SCRIPT_DIR/themes"
STATE_FILE="${XDG_STATE_HOME:-$HOME/.local/state}/tmux-theme"

BROWSE_KEYS="j,k,g,G,q,/,i"

fg_hex() {
  local h="${1#\#}"
  printf '\033[38;2;%d;%d;%dm' "0x${h:0:2}" "0x${h:2:2}" "0x${h:4:2}"
}

load_active_theme() {
  local theme="coolnight"
  if [[ -r "$STATE_FILE" ]]; then
    local saved
    saved="$(tr -d '[:space:]' < "$STATE_FILE")"
    if [[ -n "$saved" && -f "$THEMES_DIR/$saved.sh" ]]; then
      theme="$saved"
    fi
  fi
  # shellcheck disable=SC1090
  source "$THEMES_DIR/$theme.sh"

  local h="${THM_MANTLE#\#}"
  local r=$((16#${h:0:2})) g=$((16#${h:2:2})) b=$((16#${h:4:2}))
  local lum=$(( (r * 299 + g * 587 + b * 114) / 1000 ))
  if (( lum > 128 )); then
    BASE_SCHEME="light"
  else
    BASE_SCHEME="dark"
  fi

  C_RESET=$'\033[0m'
  C_BOLD=$'\033[1m'
  C_FG="$(fg_hex "$THM_FG")"
  C_LAVENDER="$(fg_hex "$THM_LAVENDER")"
  C_SUBTEXT="$(fg_hex "$THM_SUBTEXT_0")"
  C_OVERLAY="$(fg_hex "$THM_OVERLAY_1")"
  C_GREEN="$(fg_hex "$THM_GREEN")"
  C_YELLOW="$(fg_hex "$THM_YELLOW")"
  C_BLUE="$(fg_hex "$THM_BLUE")"
  C_MAUVE="$(fg_hex "$THM_MAUVE")"
}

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
  entry "C-Space s"             "Session & window browser"            "(or click session name top-right)"
  entry "C-Space a"             "Claude Code inbox across sessions"   "(sorted by ! / ⟳ / ✓)"
  entry "C-Space g"             "Theme & font switcher"               "(8 themes, Enter twice to keep)"
  entry "C-Space /  or  ?"      "This keybindings cheat-sheet"

  section "$C_YELLOW" "SCROLLBACK & CLIPBOARD"
  entry "C-Space P"             "Copy entire pane scrollback to clipboard"
  entry "C-Space E"             "Open pane scrollback in Neovim"      "(search with /, yank with visual)"
  entry "Mouse drag"            "Select & copy straight to clipboard" "(stays in copy mode)"
  entry "Mouse wheel"           "Scroll pane history"                 "(2 lines per tick)"
  entry "C-Space ["             "Enter vi copy mode"                  "(Space select · y copy · / search · q exit)"
  entry "C-Space y"             "Copy current command line to clipboard"
  entry "C-Space Y"             "Copy current pane folder path to clipboard"

  section "$C_BLUE" "PANES & SPLITS"
  entry "C-Space 5"             "Split side-by-side (horizontal)"     "(same folder)"
  entry "C-Space 6"             "Split top-to-bottom (vertical)"      "(same folder)"
  entry "C-Space h / j / k / l" "Move focus between panes"
  entry "Ctrl-h / j / k / l"    "Move across tmux panes & Neovim splits"
  entry "C-Space z"             "Zoom / unzoom current pane full-screen"
  entry "C-Space x"             "Close current pane"                  "(no confirmation)"
  entry "C-Space q"             "Flash pane numbers"                  "(press number to jump)"
  entry "C-Space {  /  }"       "Swap pane with previous / next"
  entry "C-Space !"             "Break current pane into its own window"
  entry "C-Space Space"         "Cycle pane layouts"

  section "$C_GREEN" "WINDOWS"
  entry "C-Space c"             "New window"                          "(same folder)"
  entry "C-Space 1 .. 9"        "Jump directly to window by number"   "(or click tab)"
  entry "C-Space n  /  p"       "Next / previous window"              "(or wheel on tab bar)"
  entry "C-Space ,"             "Rename current window"
  entry "C-Space &"             "Close current window"                "(no confirmation)"
  entry "C-Space w"             "Native tmux window & pane tree"

  section "$C_LAVENDER" "SESSIONS & CONFIG"
  entry "C-Space L"             "Switch back to last session"
  entry "C-Space \$"            "Rename current session"
  entry "C-Space d"             "Detach from tmux"                    "(sessions stay running)"
  entry "C-Space r"             "Reload ~/.tmux.conf"
  entry "C-Space C-s / C-r"     "Save / restore sessions manually"    "(auto-saves every 15m)"

  section "$C_SUBTEXT" "INSIDE POPUPS"
  entry "j / k  or  ↓ / ↑"      "Move down / up"                      "(g top · G bottom)"
  entry "/  or  i"              "Start fuzzy filtering"               "(Esc back to browse)"
  entry "Enter  or  2× click"   "Select item and close"
  entry "Tab"                   "Toggle Sessions ↔ Windows"           "(Session Browser)"
  entry "^n  /  ^r  /  ^x"      "New / rename / kill"                 "(Session Browser)"
  entry "d  /  r"               "Dismiss badge / refresh live"        "(Claude Inbox)"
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
  load_active_theme
  export SHELL="/bin/bash"

  local color_spec
  color_spec="${BASE_SCHEME}"
  color_spec+=",bg:${THM_MANTLE},fg:${THM_FG}"
  color_spec+=",bg+:${THM_SURFACE_0},fg+:${THM_FG}"
  color_spec+=",gutter:${THM_MANTLE},pointer:${THM_LAVENDER}"
  color_spec+=",prompt:${THM_LAVENDER}:bold,query:${THM_FG},ghost:${THM_OVERLAY_1}"
  color_spec+=",hl:${THM_LAVENDER}:bold,hl+:${THM_LAVENDER}:bold"
  color_spec+=",info:${THM_OVERLAY_1},spinner:${THM_LAVENDER}"
  color_spec+=",header:${THM_FG},header-border:${THM_SURFACE_1}"
  color_spec+=",input-border:${THM_SURFACE_1},footer-border:${THM_SURFACE_1},footer:${THM_SUBTEXT_0}"
  color_spec+=",scrollbar:${THM_SURFACE_2}"

  local init_header init_footer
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
}

open_popup() {
  local client="${1:-}"
  if ! command -v fzf >/dev/null 2>&1; then
    tmux list-keys -N
    return
  fi

  local popup_args=(
    -x C -y C
    -w 76% -h 82%
    -b rounded
    -T "#[align=centre,bold] Keybindings "
    -E
  )
  if [[ -n "$client" ]]; then
    tmux display-popup -c "$client" "${popup_args[@]}" "'$SCRIPT_PATH' run"
  else
    tmux display-popup "${popup_args[@]}" "'$SCRIPT_PATH' run"
  fi
}

cmd="${1:-open}"
shift || true

case "$cmd" in
  open)
    open_popup "${1:-}"
    ;;
  run)
    run_sheet
    ;;
  enter-search)
    enter_search
    ;;
  handle-esc)
    handle_esc
    ;;
  *)
    echo "Usage: $0 {open|run|enter-search|handle-esc}" >&2
    exit 1
    ;;
esac
