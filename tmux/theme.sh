#!/usr/bin/env bash
set -euo pipefail

export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT_PATH="$SCRIPT_DIR/$(basename "${BASH_SOURCE[0]}")"
# shellcheck source=lib/floating.sh
source "$SCRIPT_DIR/lib/floating.sh"

CATPPUCCIN_CONF="$HOME/.tmux/plugins/tmux/catppuccin_tmux.conf"
THEMES=(
  coolnight
  tokyo-night
  rose-pine
  oxocarbon
  abyssal
  monokai-pro
  dusk-atelier
  aurora-glass
  risograph
  outrun-grid
  blueprint
  jade-mist
  nebula-drift
)
PROFILES_JSON="$SCRIPT_DIR/iterm2-profiles.json"
BACKGROUNDS_DIR="$SCRIPT_DIR/backgrounds"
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
  # Clear optional per-theme overrides before sourcing so values never leak across themes.
  THEME_TAG=""
  SWATCH_2=""
  SWATCH_3=""
  ITERM_BG_IMAGE=""
  ITERM_BG_MODE=""
  ITERM_BG_BLEND=""
  ITERM_TRANSPARENCY=""
  ITERM_BLUR=""
  ITERM_BLUR_RADIUS=""
  ITERM_VSPACE=""
  ITERM_HSPACE=""
  ITERM_CURSOR_TYPE=""
  ITERM_CURSOR_BLINK=""
  ITERM_CURSOR_SLIDE=""
  ITERM_CURSOR_SMOOTH_BLINK=""
  ITERM_CURSOR_ANIMATE=""
  ITERM_CURSOR_SHADOW=""
  ITERM_CURSOR_HDR=""
  ITERM_CURSOR_GUIDE=""
  ITERM_CURSOR_GUIDE_COLOR=""
  ITERM_CURSOR_GUIDE_ALPHA=""
  TMUX_BAR_STYLE=""
  TMUX_TAB_STYLE=""
  TMUX_TAB_COLORS=""
  TMUX_TAB_PALETTE=""
  TMUX_SESSION_BG=""
  TMUX_SESSION_FG=""
  TMUX_ACTIVE_TAB_COLOR=""
  TMUX_INACTIVE_TAB_COLOR=""
  TMUX_HOME_COLOR=""
  TMUX_CLAUDE_SEMANTIC=""
  TMUX_ANIMATE=""
  TMUX_BORDER_LINES=""
  TMUX_BORDER_ACTIVE=""
  # shellcheck disable=SC1090
  source "$THEMES_DIR/$1.sh"
}

resolve_token() {
  local tok="${1:-}" fallback="${2:-}"
  if [[ -n "$tok" && "$tok" =~ ^THM_[A-Z0-9_]+$ ]]; then
    printf '%s' "${!tok}"
  else
    printf '%s' "$fallback"
  fi
}

# Build a pure-tmux format conditional cycling 5 colors by window index (#I).
build_tab_palette_expr() {
  local spec="${1:-THM_TEAL,THM_SKY,THM_MAUVE,THM_PINK,THM_PEACH}"
  local t1 t2 t3 t4 t5 c1 c2 c3 c4 c5
  IFS=',' read -r t1 t2 t3 t4 t5 <<< "$spec"
  c1="$(resolve_token "$t1" "$THM_TEAL")"
  c2="$(resolve_token "$t2" "$THM_SKY")"
  c3="$(resolve_token "$t3" "$THM_MAUVE")"
  c4="$(resolve_token "$t4" "$THM_PINK")"
  c5="$(resolve_token "$t5" "$THM_PEACH")"
  printf '#{?#{m:*[16],#I},%s,#{?#{m:*[27],#I},%s,#{?#{m:*[38],#I},%s,#{?#{m:*[49],#I},%s,%s}}}}' \
    "$c1" "$c2" "$c3" "$c4" "$c5"
}

# Pure-tmux 5-frame color cycle keyed on the current second's last digit (%S).
build_sec5_color_expr() {
  local c0="$1" c1="$2" c2="$3" c3="$4" c4="$5"
  printf '#{?#{m:*[05],%%S},%s,#{?#{m:*[16],%%S},%s,#{?#{m:*[27],%%S},%s,#{?#{m:*[38],%%S},%s,%s}}}}' \
    "$c0" "$c1" "$c2" "$c3" "$c4"
}

# Batch all tmux option updates into a single source-file call and re-source
# catppuccin_tmux.conf so styles expanded with -F rebuild against the new @thm_* tokens.
# status-right itself is never overwritten so tmux-continuum's autosave hook stays intact;
# themes customize the right side through @status_right_theme instead.
apply_tmux() {
  local theme="$1"
  local animate="${TMUX_ANIMATE:-none}"
  local bar_style="${TMUX_BAR_STYLE:-mantle}"
  local tab_style="${TMUX_TAB_STYLE:-rounded}"
  local tab_colors="${TMUX_TAB_COLORS:-single}"
  local border_lines="${TMUX_BORDER_LINES:-single}"
  local border_active
  border_active="$(resolve_token "$TMUX_BORDER_ACTIVE" "$THM_LAVENDER")"

  local bar_bg="$THM_MANTLE"
  if [[ "$bar_style" == "transparent" ]]; then
    bar_bg="default"
  fi

  local interval=15
  if [[ "$animate" != "none" ]]; then
    interval=1
  fi

  # Claude Code status icon format
  local claude_icon
  if [[ "${TMUX_CLAUDE_SEMANTIC:-false}" == "true" ]]; then
    local run_glyph="⟳"
    if [[ "$animate" != "none" ]]; then
      run_glyph='#{?#{m:*0,%S},⠋,#{?#{m:*1,%S},⠙,#{?#{m:*2,%S},⠹,#{?#{m:*3,%S},⠸,#{?#{m:*4,%S},⠼,#{?#{m:*5,%S},⠴,#{?#{m:*6,%S},⠦,#{?#{m:*7,%S},⠧,#{?#{m:*8,%S},⠇,⠏}}}}}}}}}'
    fi
    claude_icon="#{?#{m:*waiting*,#{E:@claude_states}},#[fg=${THM_RED}]#[bold] !#[nobold],#{?#{m:*running*,#{E:@claude_states}},#[fg=${THM_YELLOW}] ${run_glyph},#{?#{m:*done*,#{E:@claude_states}},#[fg=${THM_GREEN}] ✓,}}}"
  else
    claude_icon='#{?#{m:*waiting*,#{E:@claude_states}},#[fg=#{@thm_lavender}] !,#{?#{m:*running*,#{E:@claude_states}},#[fg=#{@thm_lavender}] ⟳,#{?#{m:*done*,#{E:@claude_states}},#[fg=#{@thm_lavender}] ✓,}}}'
  fi

  # Session pill (status-left)
  local status_left
  if [[ -n "$TMUX_SESSION_BG" ]]; then
    local s_bg s_fg
    s_bg="$(resolve_token "$TMUX_SESSION_BG" "$THM_LAVENDER")"
    s_fg="$(resolve_token "$TMUX_SESSION_FG" "$THM_CRUST")"
    local pill_bg="#{?client_prefix,${THM_RED},${s_bg}}"
    local pill_fg="#{?client_prefix,${THM_CRUST},${s_fg}}"
    case "$tab_style" in
      slanted)
        status_left="#[bg=${pill_bg},fg=${pill_fg},bold] #S #[nobold,fg=${pill_bg},bg=${bar_bg}]#[default] "
        ;;
      rounded)
        status_left="#[fg=${pill_bg},bg=${bar_bg}]#[bg=${pill_bg},fg=${pill_fg},bold]#S#[nobold,fg=${pill_bg},bg=${bar_bg}]#[default] "
        ;;
      *)
        status_left="#[bg=${pill_bg},fg=${pill_fg},bold] #S #[default] "
        ;;
    esac
  else
    status_left='#[bg=#{?client_prefix,#{@thm_lavender},#{@thm_surface_1}},fg=#{?client_prefix,#{@thm_surface_1},#{@thm_lavender}},bold] #S #[default] '
  fi

  # Right-hand home icon + optional live animation (@status_right_theme)
  local status_right_theme home_col
  home_col="$(resolve_token "$TMUX_HOME_COLOR" "$THM_SUBTEXT_0")"
  case "$animate" in
    aurora)
      local d1 d2 d3
      d1="$(build_sec5_color_expr "$THM_GREEN" "$THM_TEAL" "$THM_SKY" "$THM_MAUVE" "$THM_PINK")"
      d2="$(build_sec5_color_expr "$THM_TEAL" "$THM_SKY" "$THM_MAUVE" "$THM_PINK" "$THM_GREEN")"
      d3="$(build_sec5_color_expr "$THM_SKY" "$THM_MAUVE" "$THM_PINK" "$THM_GREEN" "$THM_TEAL")"
      status_right_theme="#[fg=${d1}]•#[fg=${d2}]•#[fg=${d3}]• #[fg=#{?client_prefix,${THM_RED},${home_col}}] "
      ;;
    neon)
      local n1 n2 n3
      n1="$(build_sec5_color_expr "$THM_TEAL" "$THM_PINK" "$THM_OVERLAY_1" "$THM_OVERLAY_0" "$THM_YELLOW")"
      n2="$(build_sec5_color_expr "$THM_OVERLAY_1" "$THM_TEAL" "$THM_PINK" "$THM_YELLOW" "$THM_OVERLAY_0")"
      n3="$(build_sec5_color_expr "$THM_OVERLAY_0" "$THM_OVERLAY_1" "$THM_TEAL" "$THM_PINK" "$THM_YELLOW")"
      status_right_theme="#[fg=${n1}]▸#[fg=${n2}]▸#[fg=${n3}]▸ #[fg=#{?client_prefix,${THM_RED},${home_col}}] "
      ;;
    cosmos)
      local sc sg
      sc="$(build_sec5_color_expr "$THM_YELLOW" "$THM_MAUVE" "$THM_PINK" "$THM_TEAL" "$THM_ROSEWATER")"
      sg='#{?#{m:*[05],%S},✦,#{?#{m:*[16],%S},✧,#{?#{m:*[27],%S},✶,#{?#{m:*[38],%S},·,✧}}}}'
      status_right_theme="#[fg=${sc}]${sg} #[fg=#{?client_prefix,${THM_RED},${home_col}}] "
      ;;
    *)
      if [[ -n "$TMUX_HOME_COLOR" ]]; then
        status_right_theme="#[fg=#{?client_prefix,${THM_RED},${home_col}}]  "
      else
        status_right_theme='#[fg=#{?client_prefix,#{@thm_red},#{@thm_subtext_0}}]  '
      fi
      ;;
  esac

  local custom_tabs=0
  if [[ "$bar_style" != "mantle" || "$tab_style" != "rounded" || "$tab_colors" != "single" \
     || -n "$TMUX_ACTIVE_TAB_COLOR" || -n "$TMUX_INACTIVE_TAB_COLOR" ]]; then
    custom_tabs=1
  fi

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

    # Reset catppuccin separator options before sourcing so -o guards never keep stale glyphs.
    printf 'set -gq @catppuccin_status_background "default"\n'
    printf 'set -gq @catppuccin_window_status_style "rounded"\n'
    printf 'set -gq @catppuccin_window_current_number_color "#{@thm_lavender}"\n'
    printf 'set -gq @catppuccin_window_number_color "#{@thm_overlay_2}"\n'
    printf 'set -ug @catppuccin_window_left_separator\n'
    printf 'set -ug @catppuccin_window_middle_separator\n'
    printf 'set -ug @catppuccin_window_right_separator\n'
    printf 'set -ug @catppuccin_window_current_left_separator\n'
    printf 'set -ug @catppuccin_window_current_middle_separator\n'
    printf 'set -ug @catppuccin_window_current_right_separator\n'
    printf "set -g @claude_icon '%s'\n" "$claude_icon"

    if [[ -f "$CATPPUCCIN_CONF" ]]; then
      printf 'source-file "%s"\n' "$CATPPUCCIN_CONF"
    fi

    printf 'set -g status-interval %d\n' "$interval"
    printf "set -g status-left '%s'\n" "$status_left"
    printf "set -g @status_right_theme '%s'\n" "$status_right_theme"

    if [[ "$bar_style" == "transparent" ]]; then
      printf 'set -g status-style "bg=default,fg=%s"\n' "$THM_FG"
    fi

    if (( custom_tabs == 1 )); then
      local act_num_bg act_num_fg="$THM_CRUST" act_txt_bg="$THM_SURFACE_1" act_txt_fg="$THM_FG"
      local inact_num_bg inact_num_fg inact_num_bold="" inact_txt_bg="$THM_SURFACE_0" inact_txt_fg="$THM_FG"
      if [[ "$tab_colors" == "palette" ]]; then
        local pal_expr
        pal_expr="$(build_tab_palette_expr "$TMUX_TAB_PALETTE")"
        act_num_bg="$pal_expr"
        inact_num_bg="$THM_SURFACE_1"
        inact_num_fg="$pal_expr"
        inact_num_bold=",bold"
        inact_txt_fg="$THM_SUBTEXT_0"
      else
        act_num_bg="$(resolve_token "$TMUX_ACTIVE_TAB_COLOR" "$THM_LAVENDER")"
        inact_num_bg="$(resolve_token "$TMUX_INACTIVE_TAB_COLOR" "$THM_OVERLAY_2")"
        inact_num_fg="$THM_CRUST"
      fi

      local fmt_inact fmt_act
      case "$tab_style" in
        slanted)
          fmt_inact="#[fg=${inact_num_bg},bg=${bar_bg}]#[fg=${inact_num_fg},bg=${inact_num_bg}${inact_num_bold}] #I#[nobold,fg=${inact_num_bg},bg=${inact_txt_bg}]#[fg=${inact_txt_fg},bg=${inact_txt_bg}] #W#{E:@claude_icon}#[fg=${inact_txt_bg},bg=${bar_bg}]#[default]"
          fmt_act="#[fg=${act_num_bg},bg=${bar_bg}]#[fg=${act_num_fg},bg=${act_num_bg},bold] #I#[nobold,fg=${act_num_bg},bg=${act_txt_bg}]#[fg=${act_txt_fg},bg=${act_txt_bg},bold] #W#{E:@claude_icon}#[nobold,fg=${act_txt_bg},bg=${bar_bg}]#[default]"
          ;;
        basic)
          fmt_inact="#[fg=${inact_num_fg},bg=${inact_num_bg}${inact_num_bold}] #I #[nobold,fg=${inact_txt_fg},bg=${inact_txt_bg}] #W#{E:@claude_icon} #[default]"
          fmt_act="#[fg=${act_num_fg},bg=${act_num_bg},bold] #I #[fg=${act_txt_fg},bg=${act_txt_bg},bold] #W#{E:@claude_icon} #[nobold,default]"
          ;;
        *)
          fmt_inact="#[fg=${inact_num_bg},bg=${bar_bg}]#[fg=${inact_num_fg},bg=${inact_num_bg}${inact_num_bold}]#I #[nobold,fg=${inact_txt_fg},bg=${inact_txt_bg}] #W#{E:@claude_icon}#[fg=${inact_txt_bg},bg=${bar_bg}]#[default]"
          fmt_act="#[fg=${act_num_bg},bg=${bar_bg}]#[fg=${act_num_fg},bg=${act_num_bg},bold]#I #[fg=${act_txt_fg},bg=${act_txt_bg},bold] #W#{E:@claude_icon}#[nobold,fg=${act_txt_bg},bg=${bar_bg}]#[default]"
          ;;
      esac
      printf "set -g window-status-format '%s'\n" "$fmt_inact"
      printf "set -g window-status-current-format '%s'\n" "$fmt_act"
    fi

    printf 'set -g pane-border-lines %s\n' "$border_lines"
    printf 'set -wg pane-active-border-style "fg=%s"\n' "$border_active"
    printf 'set -wg pane-border-style "fg=%s"\n' "$THM_OVERLAY_0"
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
# so iTerm2 fonts, ligatures, backgrounds, cursor styles, and colors update together.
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

# Generate procedural PNG backgrounds and iTerm2 Dynamic Profiles from themes/*.sh so
# theme definitions remain the single source of truth for fonts, backgrounds, and colors.
sync_profiles() {
  if [[ -f "$SCRIPT_DIR/lib/gen_backgrounds.py" ]]; then
    python3 "$SCRIPT_DIR/lib/gen_backgrounds.py" "$BACKGROUNDS_DIR"
  fi
  python3 - "$SCRIPT_DIR/lib" "$PROFILES_JSON" "$BACKGROUNDS_DIR" "${THEMES[@]}" <<'PY'
import json, os, sys

sys.path.insert(0, sys.argv[1])
from tui import load_all_themes

out_path = sys.argv[2]
bg_dir = sys.argv[3]
themes = load_all_themes(sys.argv[4:])

BG_MODES = {"stretch": 0, "tile": 1, "fill": 2, "fit": 3}
CURSOR_TYPES = {"underline": 0, "bar": 1, "box": 2}

def hex_to_iterm(h, alpha=1.0):
    h = h.lstrip("#")
    return {
        "Color Space": "sRGB",
        "Red Component": int(h[0:2], 16) / 255.0,
        "Green Component": int(h[2:4], 16) / 255.0,
        "Blue Component": int(h[4:6], 16) / 255.0,
        "Alpha Component": float(alpha),
    }

def as_float(val, default):
    try:
        return float(val)
    except (TypeError, ValueError):
        return default

profiles = []
for data in themes:
    if data.get("ITERM_PROFILE") == "Default" or not data.get("ITERM_FONT"):
        continue

    bg_slug = data.get("ITERM_BG_IMAGE", "").strip()
    bg_path = os.path.join(bg_dir, f"{bg_slug}.png") if bg_slug else ""
    if bg_path and not os.path.isfile(bg_path):
        bg_path = ""

    transp = as_float(data.get("ITERM_TRANSPARENCY"), 0.0)
    blur = data.get("ITERM_BLUR") == "true"
    blur_radius = as_float(data.get("ITERM_BLUR_RADIUS"), 0.0) if blur else 0.0
    animate_move = data.get("ITERM_CURSOR_ANIMATE") == "true"
    use_guide = data.get("ITERM_CURSOR_GUIDE") == "true"
    guide_hex = data.get("ITERM_CURSOR_GUIDE_COLOR") or data["TERM_CURBG"]
    guide_alpha = as_float(data.get("ITERM_CURSOR_GUIDE_ALPHA"), 0.07)

    # Explicitly specify resettable defaults on every profile so switching between
    # creative themes and classic themes always clears backgrounds, blur, spacing, and cursor FX.
    prof = {
        "Name": data["ITERM_PROFILE"],
        "Guid": f"tmux-theme-{data['slug']}",
        "Dynamic Profile Parent Name": "Default",
        "Normal Font": data["ITERM_FONT"],
        "ASCII Ligatures": data.get("ITERM_LIGATURES") == "true",
        "Horizontal Spacing": as_float(data.get("ITERM_HSPACE"), 1.0),
        "Vertical Spacing": as_float(data.get("ITERM_VSPACE"), 1.0),
        "Background Image Location": bg_path,
        "Background Image Mode": BG_MODES.get(data.get("ITERM_BG_MODE", "stretch"), 0),
        "Blend": as_float(data.get("ITERM_BG_BLEND"), 0.5),
        "Transparency": transp,
        "Blur": blur,
        "Blur Radius": blur_radius,
        "Only The Default BG Color Uses Transparency": transp > 0.0,
        "Cursor Type": CURSOR_TYPES.get(data.get("ITERM_CURSOR_TYPE", "box"), 2),
        "Blinking Cursor": data.get("ITERM_CURSOR_BLINK") == "true",
        "Cursor Smooth Slide": data.get("ITERM_CURSOR_SLIDE") == "true",
        "Cursor Smooth Blink": data.get("ITERM_CURSOR_SMOOTH_BLINK") == "true",
        "Animate Movement": animate_move,
        "Animate Movement Only in Interactive Apps": not animate_move,
        "Cursor Shadow": data.get("ITERM_CURSOR_SHADOW") == "true",
        "HDR Cursor": data.get("ITERM_CURSOR_HDR") == "true",
        "Use Cursor Guide": use_guide,
        "Cursor Guide Color": hex_to_iterm(guide_hex, guide_alpha if use_guide else 0.0),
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

  local dims ww wh w=86 h=20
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
