#!/usr/bin/env bash
set -euo pipefail

export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT_PATH="$SCRIPT_DIR/$(basename "${BASH_SOURCE[0]}")"
# shellcheck source=lib/floating.sh
source "$SCRIPT_DIR/lib/floating.sh"

CATPPUCCIN_CONF="$HOME/.tmux/plugins/tmux/catppuccin_tmux.conf"
THEMES=(coolnight tokyo-night rose-pine everforest oxocarbon abyssal monokai-pro glacier)
PROFILES_JSON="$SCRIPT_DIR/iterm2-profiles.json"
ITERM_DYNAMIC_DIR="$HOME/Library/Application Support/iTerm2/DynamicProfiles"

is_valid_theme() {
  local candidate="$1" t
  for t in "${THEMES[@]}"; do
    if [[ "$t" == "$candidate" ]]; then
      return 0
    fi
  done
  return 1
}

get_current_theme() {
  if [[ -r "$STATE_FILE" ]]; then
    local saved
    saved="$(tr -d '[:space:]' < "$STATE_FILE")"
    if is_valid_theme "$saved"; then
      printf '%s\n' "$saved"
      return
    fi
  fi
  printf '%s\n' "${THEMES[0]}"
}

save_theme() {
  mkdir -p "$(dirname "$STATE_FILE")"
  printf '%s\n' "$1" > "$STATE_FILE"
}

load_theme() {
  # shellcheck disable=SC1090
  source "$THEMES_DIR/$1.sh"
}

# Batch all tmux option updates into a single source-file call and re-source
# catppuccin_tmux.conf so styles expanded with -F rebuild against the new @thm_* tokens.
# status-right is untouched so tmux-continuum's autosave hook stays intact.
apply_tmux() {
  local theme="$1"
  {
    printf 'set -gq @active_theme "%s"\n' "$theme"
    printf 'set -gq @thm_bg "%s"\n' "$THM_BG"
    printf 'set -gq @thm_fg "%s"\n' "$THM_FG"
    printf 'set -gq @thm_crust "%s"\n' "$THM_CRUST"
    printf 'set -gq @thm_mantle "%s"\n' "$THM_MANTLE"
    printf 'set -gq @thm_surface_0 "%s"\n' "$THM_SURFACE_0"
    printf 'set -gq @thm_surface_1 "%s"\n' "$THM_SURFACE_1"
    printf 'set -gq @thm_surface_2 "%s"\n' "$THM_SURFACE_2"
    printf 'set -gq @thm_overlay_0 "%s"\n' "$THM_OVERLAY_0"
    printf 'set -gq @thm_overlay_1 "%s"\n' "$THM_OVERLAY_1"
    printf 'set -gq @thm_overlay_2 "%s"\n' "$THM_OVERLAY_2"
    printf 'set -gq @thm_subtext_0 "%s"\n' "$THM_SUBTEXT_0"
    printf 'set -gq @thm_subtext_1 "%s"\n' "$THM_SUBTEXT_1"
    printf 'set -gq @thm_rosewater "%s"\n' "$THM_ROSEWATER"
    printf 'set -gq @thm_flamingo "%s"\n' "$THM_FLAMINGO"
    printf 'set -gq @thm_pink "%s"\n' "$THM_PINK"
    printf 'set -gq @thm_mauve "%s"\n' "$THM_MAUVE"
    printf 'set -gq @thm_red "%s"\n' "$THM_RED"
    printf 'set -gq @thm_maroon "%s"\n' "$THM_MAROON"
    printf 'set -gq @thm_peach "%s"\n' "$THM_PEACH"
    printf 'set -gq @thm_yellow "%s"\n' "$THM_YELLOW"
    printf 'set -gq @thm_green "%s"\n' "$THM_GREEN"
    printf 'set -gq @thm_teal "%s"\n' "$THM_TEAL"
    printf 'set -gq @thm_sky "%s"\n' "$THM_SKY"
    printf 'set -gq @thm_sapphire "%s"\n' "$THM_SAPPHIRE"
    printf 'set -gq @thm_blue "%s"\n' "$THM_BLUE"
    printf 'set -gq @thm_lavender "%s"\n' "$THM_LAVENDER"
    if [[ -f "$CATPPUCCIN_CONF" ]]; then
      printf 'source-file "%s"\n' "$CATPPUCCIN_CONF"
    fi
    printf 'set -gF mode-style "bg=#{@thm_lavender},fg=#{@thm_crust}"\n'
    printf 'set -gF message-style "fg=#{@thm_lavender},bg=#{@thm_mantle},align=centre"\n'
    printf 'set -gF message-command-style "fg=#{@thm_lavender},bg=#{@thm_mantle},align=centre"\n'
    printf 'set -gF menu-style "bg=#{@thm_mantle},fg=#{@thm_fg}"\n'
    printf 'set -gF menu-border-style "fg=#{@thm_lavender},bg=#{@thm_mantle}"\n'
    printf 'set -gF menu-selected-style "bg=#{@thm_lavender},fg=#{@thm_crust},bold"\n'
    printf 'set -g menu-border-lines rounded\n'
    printf 'set -gF popup-style "bg=#{@thm_mantle},fg=#{@thm_fg}"\n'
    printf 'set -gF popup-border-style "fg=#{@thm_lavender},bg=#{@thm_mantle}"\n'
    printf 'set -g popup-border-lines rounded\n'
    printf 'set -gF display-panes-active-colour "#{@thm_lavender}"\n'
    printf 'set -gF display-panes-colour "#{@thm_overlay_2}"\n'
  } | tmux source-file -

  tmux refresh-client -S 2>/dev/null || true
}

# Write profile + color escape sequences directly to each attached client's outer TTY
# so iTerm2 fonts, ligatures, and colors update together without allow-passthrough.
apply_terminal() {
  local tty termtype
  while IFS=$'\t' read -r tty termtype; do
    [[ -n "$tty" && -w "$tty" ]] || continue
    if [[ "$termtype" == iTerm2* ]]; then
      printf '\033]1337;SetProfile=%s\a\033]1337;SetColors=fg=%s,bg=%s,bold=%s,link=%s,selbg=%s,selfg=%s,curbg=%s,curfg=%s,tab=%s,black=%s,red=%s,green=%s,yellow=%s,blue=%s,magenta=%s,cyan=%s,white=%s,br_black=%s,br_red=%s,br_green=%s,br_yellow=%s,br_blue=%s,br_magenta=%s,br_cyan=%s,br_white=%s\a' \
        "$ITERM_PROFILE" \
        "$TERM_FG" "$TERM_BG" "$TERM_BOLD" "$TERM_LINK" "$TERM_SELBG" "$TERM_SELFG" "$TERM_CURBG" "$TERM_CURFG" "$TERM_TAB" \
        "$TERM_ANSI_0" "$TERM_ANSI_1" "$TERM_ANSI_2" "$TERM_ANSI_3" \
        "$TERM_ANSI_4" "$TERM_ANSI_5" "$TERM_ANSI_6" "$TERM_ANSI_7" \
        "$TERM_ANSI_8" "$TERM_ANSI_9" "$TERM_ANSI_10" "$TERM_ANSI_11" \
        "$TERM_ANSI_12" "$TERM_ANSI_13" "$TERM_ANSI_14" "$TERM_ANSI_15" \
        > "$tty"
    else
      printf '\033]10;#%s\a\033]11;#%s\a\033]12;#%s\a' \
        "$TERM_FG" "$TERM_BG" "$TERM_CURBG" > "$tty"
      local i=0 c
      for c in \
        "$TERM_ANSI_0" "$TERM_ANSI_1" "$TERM_ANSI_2" "$TERM_ANSI_3" \
        "$TERM_ANSI_4" "$TERM_ANSI_5" "$TERM_ANSI_6" "$TERM_ANSI_7" \
        "$TERM_ANSI_8" "$TERM_ANSI_9" "$TERM_ANSI_10" "$TERM_ANSI_11" \
        "$TERM_ANSI_12" "$TERM_ANSI_13" "$TERM_ANSI_14" "$TERM_ANSI_15"; do
        printf '\033]4;%d;#%s\a' "$i" "$c" > "$tty"
        i=$((i + 1))
      done
    fi
  done < <(tmux list-clients -F $'#{client_tty}\t#{client_termtype}' 2>/dev/null || true)
}

# Generate iTerm2 Dynamic Profiles from themes/*.sh so theme definitions remain
# the single source of truth for fonts, ligatures, and colors.
sync_profiles() {
  python3 - "$SCRIPT_DIR/lib" "$PROFILES_JSON" "${THEMES[@]}" <<'PY'
import json, sys

sys.path.insert(0, sys.argv[1])
from tui import load_all_themes

out_path = sys.argv[2]
themes = load_all_themes(sys.argv[3:])

def hex_to_iterm(h):
    h = h.lstrip("#")
    return {
        "Color Space": "sRGB",
        "Red Component": int(h[0:2], 16) / 255.0,
        "Green Component": int(h[2:4], 16) / 255.0,
        "Blue Component": int(h[4:6], 16) / 255.0,
        "Alpha Component": 1.0,
    }

profiles = []
for data in themes:
    if data.get("ITERM_PROFILE") == "Default" or not data.get("ITERM_FONT"):
        continue
    prof = {
        "Name": data["ITERM_PROFILE"],
        "Guid": f"tmux-theme-{data['slug']}",
        "Dynamic Profile Parent Name": "Default",
        "Normal Font": data["ITERM_FONT"],
        "ASCII Ligatures": data.get("ITERM_LIGATURES") == "true",
        "Use Separate Colors for Light and Dark Mode": False,
        "Background Color": hex_to_iterm(data["TERM_BG"]),
        "Foreground Color": hex_to_iterm(data["TERM_FG"]),
        "Bold Color": hex_to_iterm(data["TERM_BOLD"]),
        "Link Color": hex_to_iterm(data["TERM_LINK"]),
        "Selection Color": hex_to_iterm(data["TERM_SELBG"]),
        "Selected Text Color": hex_to_iterm(data["TERM_SELFG"]),
        "Cursor Color": hex_to_iterm(data["TERM_CURBG"]),
        "Cursor Text Color": hex_to_iterm(data["TERM_CURFG"]),
    }
    if data.get("TERM_TAB") and data["TERM_TAB"] != "default":
        prof["Tab Color"] = hex_to_iterm(data["TERM_TAB"])
        prof["Use Tab Color"] = True
    for i in range(16):
        prof[f"Ansi {i} Color"] = hex_to_iterm(data[f"TERM_ANSI_{i}"])
    profiles.append(prof)

with open(out_path, "w") as f:
    json.dump({"Profiles": profiles}, f, indent=2)
    f.write("\n")
PY
  if [[ -d "$HOME/Library/Application Support/iTerm2" ]]; then
    mkdir -p "$ITERM_DYNAMIC_DIR"
    ln -sf "$PROFILES_JSON" "$ITERM_DYNAMIC_DIR/tmux-themes.json"
    # Keep the iTerm2 window pixel size fixed when switching between fonts of different cell dimensions.
    defaults write com.googlecode.iterm2 AdjustWindowForFontSizeChange -bool false
  fi
}

set_theme() {
  local theme="$1" silent="${2:-}"
  if ! is_valid_theme "$theme"; then
    tmux display-message "Unknown theme: $theme" 2>/dev/null || true
    exit 1
  fi
  load_theme "$theme"
  save_theme "$theme"
  apply_tmux "$theme"
  apply_terminal
  if [[ "$silent" != "--silent" ]]; then
    tmux display-message "Theme: $THEME_NAME" 2>/dev/null || true
  fi
}

cycle_theme() {
  local step="$1" silent="${2:-}"
  local current count idx=0 i
  current="$(get_current_theme)"
  count="${#THEMES[@]}"
  for ((i = 0; i < count; i++)); do
    if [[ "${THEMES[$i]}" == "$current" ]]; then
      idx="$i"
      break
    fi
  done
  local next_idx=$(( (idx + step + count) % count ))
  set_theme "${THEMES[$next_idx]}" "$silent"
}

preview_theme() {
  local theme="$1" client="${2:-}" pane_id="${3:-}"
  if ! is_valid_theme "$theme"; then
    return 0
  fi
  load_theme "$theme"
  apply_tmux "$theme"
  apply_terminal
  if [[ -n "$pane_id" ]]; then
    tmux select-pane -t "$pane_id" -P "bg=${THM_MANTLE},fg=${THM_FG}" 2>/dev/null || true
    tmux set-option -p -t "$pane_id" pane-active-border-style "fg=${THM_LAVENDER},bg=${THM_MANTLE}" 2>/dev/null || true
  fi
  if [[ -n "$client" ]]; then
    tmux refresh-client -t "$client" 2>/dev/null || true
  else
    tmux refresh-client 2>/dev/null || true
  fi
}

revert_if_needed() {
  local original="$1"
  is_valid_theme "$original" || return 0
  local live
  live="$(tmux show-option -gv @active_theme 2>/dev/null || true)"
  if [[ -n "$live" && "$live" != "$original" ]]; then
    load_theme "$original"
    apply_tmux "$original"
    apply_terminal
  fi
}

run_picker() {
  local client="${1:-}" rezoom_pane="${2:-}"
  local original
  original="$(get_current_theme)"

  local choice_file
  choice_file="$(mktemp "${TMPDIR:-/tmp}/tmux-theme-choice.XXXXXX")"
  trap 'rm -f "${choice_file:-}"' EXIT

  python3 "$SCRIPT_DIR/lib/theme_tui.py" "$choice_file" "$original" "$SCRIPT_PATH" "$client" "${THEMES[@]}" || true

  local chosen="" last_previewed="$original"
  if [[ -r "$choice_file" ]]; then
    {
      IFS= read -r chosen || true
      IFS= read -r last_previewed || true
    } < "$choice_file"
  fi

  local post_cmd="" run_on_close=0
  if [[ -n "$chosen" ]]; then
    if [[ "$chosen" == "$last_previewed" ]]; then
      load_theme "$chosen"
      save_theme "$chosen"
      printf -v post_cmd 'tmux display-message %q 2>/dev/null || true' "Theme: $THEME_NAME"
    else
      printf -v post_cmd '%q set %q' "$SCRIPT_PATH" "$chosen"
    fi
  elif [[ "$last_previewed" != "$original" ]]; then
    run_on_close=1
  fi

  floating_self_close "$client" "$rezoom_pane" "$run_on_close" "$post_cmd"
}

show_menu() {
  local client="${1:-}"
  local original
  original="$(get_current_theme)"

  local dims ww wh w=80 h=18
  dims="$(client_query "$client" "#{window_width}${SEP}#{window_height}")"
  IFS="$SEP" read -r ww wh <<< "$dims"
  ww="${ww:-100}"
  wh="${wh:-30}"
  if (( ww - 4 < w )); then w=$((ww - 4)); fi
  if (( wh - 4 < h )); then h=$((wh - 4)); fi
  if (( w < 28 )); then w=28; fi
  if (( h < 10 )); then h=10; fi

  local run_cmd on_close_cmd
  printf -v run_cmd '%q run-picker %q {rezoom}' "$SCRIPT_PATH" "$client"
  printf -v on_close_cmd '%q revert-if-needed %q' "$SCRIPT_PATH" "$original"

  floating_open \
    --kind themes \
    --client "$client" \
    --width "$w" \
    --height "$h" \
    --fallback-title " Themes " \
    --reset-pointer \
    --on-close "$on_close_cmd" \
    --cmd "$run_cmd"
}

cmd="${1:-apply}"
shift || true

case "$cmd" in
  set)
    set_theme "${1:-coolnight}" "${2:-}"
    ;;
  preview)
    preview_theme "${1:-}" "${2:-}" "${3:-}"
    ;;
  revert-if-needed)
    revert_if_needed "${1:-}"
    ;;
  next)
    cycle_theme 1
    ;;
  prev)
    cycle_theme -1
    ;;
  apply)
    current="$(get_current_theme)"
    load_theme "$current"
    apply_tmux "$current"
    apply_terminal
    if [[ "${1:-}" != "--silent" ]]; then
      tmux display-message "Theme: $THEME_NAME" 2>/dev/null || true
    fi
    ;;
  sync-terminal)
    current="$(get_current_theme)"
    load_theme "$current"
    apply_terminal
    ;;
  sync-profiles)
    sync_profiles
    ;;
  menu|open|toggle)
    show_menu "${1:-}"
    ;;
  run-picker)
    run_picker "${1:-}" "${2:-}"
    ;;
  *)
    echo "Usage: $0 {set <name>|preview <name> [client] [pane]|revert-if-needed <name>|next|prev|apply [--silent]|sync-terminal|sync-profiles|menu [client]|open [client]}" >&2
    exit 1
    ;;
esac
