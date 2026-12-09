#!/usr/bin/env bash
set -euo pipefail

export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT_PATH="$SCRIPT_DIR/$(basename "${BASH_SOURCE[0]}")"
THEMES_DIR="$SCRIPT_DIR/themes"
STATE_FILE="${XDG_STATE_HOME:-$HOME/.local/state}/tmux-theme"
CATPPUCCIN_CONF="$HOME/.tmux/plugins/tmux/catppuccin_tmux.conf"

THEMES=(coolnight tokyo-night rose-pine everforest oxocarbon abyssal monokai-pro glacier)
PROFILES_JSON="$SCRIPT_DIR/iterm2-profiles.json"
ITERM_DYNAMIC_DIR="$HOME/Library/Application Support/iTerm2/DynamicProfiles"

is_valid_theme() {
  local candidate="$1"
  local t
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
  python3 - "$THEMES_DIR" "$PROFILES_JSON" "${THEMES[@]}" <<'PY'
import json, os, subprocess, sys

themes_dir, out_path = sys.argv[1], sys.argv[2]
slugs = sys.argv[3:]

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
for slug in slugs:
    path = os.path.join(themes_dir, f"{slug}.sh")
    keys = [
        "ITERM_PROFILE", "ITERM_FONT", "ITERM_LIGATURES",
        "TERM_BG", "TERM_FG", "TERM_BOLD", "TERM_LINK",
        "TERM_SELBG", "TERM_SELFG", "TERM_CURBG", "TERM_CURFG", "TERM_TAB",
        *[f"TERM_ANSI_{i}" for i in range(16)],
    ]
    fmt = "\\n".join(f"{k}=${{{k}:-}}" for k in keys)
    out = subprocess.check_output(
        ["bash", "-c", f'source "{path}"; printf "{fmt}\\n"'],
        text=True,
    )
    data = dict(line.split("=", 1) for line in out.splitlines() if "=" in line)

    if data["ITERM_PROFILE"] == "Default" or not data["ITERM_FONT"]:
        continue

    prof = {
        "Name": data["ITERM_PROFILE"],
        "Guid": f"tmux-theme-{slug}",
        "Dynamic Profile Parent Name": "Default",
        "Normal Font": data["ITERM_FONT"],
        "ASCII Ligatures": data["ITERM_LIGATURES"] == "true",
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
    if data["TERM_TAB"] and data["TERM_TAB"] != "default":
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
  local theme="$1"
  local silent="${2:-}"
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
  local step="$1"
  local silent="${2:-}"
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

show_menu() {
  local client="${1:-}"
  local current active_idx=0 i=0
  current="$(get_current_theme)"

  local quoted_client=""
  if [[ -n "$client" ]]; then
    quoted_client=" '$client'"
  fi

  local items=()
  local slug marker name_pad font_pad name_spaces font_spaces label key
  for slug in "${THEMES[@]}"; do
    load_theme "$slug"
    if [[ "$slug" == "$current" ]]; then
      marker="● "
      active_idx="$i"
    else
      marker="  "
    fi
    name_pad=$((12 - ${#THEME_NAME}))
    if (( name_pad < 1 )); then name_pad=1; fi
    font_pad=$((15 - ${#FONT_LABEL}))
    if (( font_pad < 1 )); then font_pad=1; fi
    name_spaces="$(printf '%*s' "$name_pad" '')"
    font_spaces="$(printf '%*s' "$font_pad" '')"
    label="${marker}${THEME_NAME}${name_spaces}· ${FONT_LABEL}${font_spaces}#[fg=${SWATCH_1}]█#[fg=#${TERM_BG}]█"
    key="$((i + 1))"
    items+=("$label" "$key" "run-shell -b \"'$SCRIPT_PATH' pick $slug$quoted_client\"")
    i=$((i + 1))
  done

  items+=("" "" "")
  items+=("  Next theme" "n" "run-shell -b \"'$SCRIPT_PATH' menu-step 1$quoted_client\"")
  items+=("  Previous theme" "p" "run-shell -b \"'$SCRIPT_PATH' menu-step -1$quoted_client\"")

  if [[ -n "$client" ]]; then
    tmux display-menu -c "$client" \
      -T "#[align=centre,bold] Theme " \
      -x C -y C \
      -C "$active_idx" \
      "${items[@]}"
  else
    tmux display-menu \
      -T "#[align=centre,bold] Theme " \
      -x C -y C \
      -C "$active_idx" \
      "${items[@]}"
  fi
}

# First selection applies the theme and reopens the menu so you can preview it.
# Selecting the already-active theme a second time confirms and lets the menu close.
pick_theme() {
  local theme="$1"
  local client="${2:-}"
  local current
  current="$(get_current_theme)"
  if [[ "$theme" == "$current" ]]; then
    load_theme "$theme"
    tmux display-message "Theme: $THEME_NAME" 2>/dev/null || true
    return
  fi
  set_theme "$theme" --silent
  show_menu "$client"
}

cmd="${1:-apply}"
shift || true

case "$cmd" in
  set)
    set_theme "${1:-coolnight}" "${2:-}"
    ;;
  pick)
    pick_theme "${1:-coolnight}" "${2:-}"
    ;;
  menu-step)
    cycle_theme "${1:-1}" --silent
    show_menu "${2:-}"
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
  menu)
    show_menu "${1:-}"
    ;;
  *)
    echo "Usage: $0 {set <name>|pick <name> [client]|menu-step <step> [client]|next|prev|apply [--silent]|sync-terminal|sync-profiles|menu [client]}" >&2
    exit 1
    ;;
esac
