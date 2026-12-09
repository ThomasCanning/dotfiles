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

client_query() {
  local client="$1" fmt="$2"
  if [[ -n "$client" ]]; then
    tmux display-message -c "$client" -p "$fmt" 2>/dev/null || tmux display-message -p "$fmt" 2>/dev/null || true
  else
    tmux display-message -p "$fmt" 2>/dev/null || true
  fi
}

preview_theme() {
  local theme="$1"
  local client="${2:-}"
  if ! is_valid_theme "$theme"; then
    return 0
  fi
  load_theme "$theme"
  apply_tmux "$theme"
  apply_terminal
  if [[ -n "$client" ]]; then
    tmux refresh-client -t "$client" 2>/dev/null || true
  else
    tmux refresh-client 2>/dev/null || true
  fi
}

export_themes_json() {
  python3 - "$THEMES_DIR" "${THEMES[@]}" <<'PY'
import json, os, subprocess, sys

themes_dir = sys.argv[1]
slugs = sys.argv[2:]
keys = [
    "THEME_NAME", "FONT_LABEL", "ITERM_PROFILE", "ITERM_FONT", "ITERM_LIGATURES", "SWATCH_1",
    "THM_BG", "THM_FG", "THM_CRUST", "THM_MANTLE",
    "THM_SURFACE_0", "THM_SURFACE_1", "THM_SURFACE_2",
    "THM_OVERLAY_0", "THM_OVERLAY_1", "THM_OVERLAY_2",
    "THM_SUBTEXT_0", "THM_SUBTEXT_1",
    "THM_MAUVE", "THM_RED", "THM_PEACH", "THM_YELLOW", "THM_GREEN", "THM_TEAL", "THM_BLUE", "THM_LAVENDER",
    "TERM_BG", "TERM_FG",
    *[f"TERM_ANSI_{i}" for i in range(16)],
]
fmt = "\\n".join(f"{k}=${{{k}:-}}" for k in keys)
script = []
for slug in slugs:
    path = os.path.join(themes_dir, f"{slug}.sh")
    script.append(f'printf "__THEME__=%s\\n" "{slug}"; source "{path}"; printf "{fmt}\\n"')
out = subprocess.check_output(["bash", "-c", "; ".join(script)], text=True)

items = []
cur = None
for line in out.splitlines():
    if line.startswith("__THEME__="):
        if cur:
            items.append(cur)
        cur = {"slug": line.split("=", 1)[1]}
    elif cur is not None and "=" in line:
        k, v = line.split("=", 1)
        cur[k] = v
if cur:
    items.append(cur)

print(json.dumps(items))
PY
}

run_picker() {
  local client="${1:-}"
  local original
  original="$(get_current_theme)"

  local themes_json
  themes_json="$(export_themes_json)"

  local choice_file
  choice_file="$(mktemp "${TMPDIR:-/tmp}/tmux-theme-choice.XXXXXX")"
  trap 'rm -f "${choice_file:-}"' EXIT

  local tui_py=""
  read -r -d '' tui_py <<'PY' || true
import errno
import json
import os
import re
import select
import shutil
import signal
import subprocess
import sys
import termios
import time
import tty
import unicodedata

choice_file, original_slug, script_path, client = sys.argv[1:5]
themes = json.loads(os.environ["THEMES_JSON"])
if not themes:
    sys.exit(0)

RST = "\033[0m"
BOLD = "\033[1m"
SGR_MOUSE_RE = re.compile(r"^\x1b\[<(\d+);(\d+);(\d+)([Mm])")
CSI_RE = re.compile(r"^\x1b\[[0-9;?]*[A-Za-z~]")
SS3_RE = re.compile(r"^\x1bO[A-Za-z]")


def hex_rgb(value):
    h = value.lstrip("#")
    return int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16)


def fg(color):
    r, g, b = hex_rgb(color)
    return f"\033[38;2;{r};{g};{b}m"


def bg(color):
    r, g, b = hex_rgb(color)
    return f"\033[48;2;{r};{g};{b}m"


def is_light(hex_color):
    r, g, b = hex_rgb(hex_color)
    return (r * 299 + g * 587 + b * 114) / 1000 > 128


def char_width(ch):
    if unicodedata.combining(ch):
        return 0
    return 2 if unicodedata.east_asian_width(ch) in ("W", "F") else 1


def disp_width(text):
    return sum(char_width(ch) for ch in text)


def truncate(text, max_w):
    if max_w <= 0:
        return ""
    if disp_width(text) <= max_w:
        return text
    if max_w == 1:
        return "…"
    out = []
    w = 0
    for ch in text:
        cw = char_width(ch)
        if w + cw > max_w - 1:
            break
        out.append(ch)
        w += cw
    return "".join(out) + "…"


def fit_plain(text, width):
    t = truncate(text, width)
    pad = max(0, width - disp_width(t))
    return t + (" " * pad)


def build_footer(t, term_w):
    bg_m = bg(t["THM_MANTLE"])
    c_lav = fg(t["THM_LAVENDER"])
    c_sub = fg(t["THM_SUBTEXT_0"])
    c_ov = fg(t["THM_OVERLAY_1"])
    n = len(themes)
    num_range = f"1-{min(n, 9)}"

    full = [("j/k", " move"), (num_range, " jump"), ("⏎", " keep"), ("esc", " cancel")]
    compact = [("j/k", " move"), ("⏎", " keep"), ("esc", " cancel")]
    tiny = [("⏎", " keep"), ("esc", " cancel")]

    for parts in (full, compact, tiny):
        plain = "  ·  ".join(k + v for k, v in parts)
        if disp_width(plain) + 2 <= term_w:
            rendered = []
            for i, (k, v) in enumerate(parts):
                if i > 0:
                    rendered.append(c_ov + "  ·  ")
                rendered.append(c_lav + k + c_sub + v)
            pad_l = (term_w - disp_width(plain)) // 2
            pad_r = term_w - disp_width(plain) - pad_l
            return bg_m + (" " * pad_l) + "".join(rendered) + bg_m + (" " * pad_r) + RST

    plain = truncate("⏎ keep · esc cancel", term_w)
    pad = max(0, term_w - disp_width(plain))
    return bg_m + c_sub + plain + (" " * pad) + RST


def render_spans(spans, width, canvas_bg):
    """Render [(style_seq, text), ...] clipped cleanly to width on canvas_bg."""
    out = [canvas_bg]
    used = 0
    for style, text in spans:
        if used >= width:
            break
        rem = width - used
        piece = truncate(text, rem)
        out.append(style + piece)
        used += disp_width(piece)
    if used < width:
        out.append(canvas_bg + (" " * (width - used)))
    out.append(RST)
    return "".join(out)


def build_preview_lines(t, width, height):
    c_canvas = bg(t["TERM_BG"])
    c_fg = fg(t["TERM_FG"])
    c_acc = fg(t["SWATCH_1"])
    c_sub = fg(t["THM_SUBTEXT_0"])
    c_ov = fg(t["THM_OVERLAY_1"])
    c_s1 = fg(t["THM_SURFACE_1"])
    c_green = fg(t["THM_GREEN"])
    a = [fg(t[f"TERM_ANSI_{i}"]) for i in range(16)]

    blank = c_canvas + (" " * width) + RST
    lines = []

    if height >= 13:
        lines.append(blank)

    # Title + dark/light + active pill
    mode_lbl = "light" if is_light(t["TERM_BG"]) else "dark"
    title_spans = [
        (c_canvas, "  "),
        (c_canvas + c_acc + BOLD, t["THEME_NAME"]),
        (c_canvas + c_ov, f"  ·  {mode_lbl}"),
    ]
    if t["slug"] == original_slug:
        title_spans.append((c_canvas + c_ov, "  ·  "))
        title_spans.append((c_canvas + c_green, "active"))
    lines.append(render_spans(title_spans, width, c_canvas))

    # Font metadata line
    font_parts = [t["FONT_LABEL"]]
    iterm_font = t.get("ITERM_FONT", "").strip()
    if iterm_font:
        toks = iterm_font.split()
        if toks and toks[-1].isdigit():
            font_parts.append(f"{toks[-1]}pt")
        if t.get("ITERM_LIGATURES") == "true":
            font_parts.append("ligatures")
    else:
        font_parts.append("Default profile")
    lines.append(render_spans(
        [(c_canvas, "  "), (c_canvas + c_sub, " · ".join(font_parts))],
        width, c_canvas,
    ))

    # Divider
    rule_w = max(0, width - 2)
    lines.append(c_canvas + " " + c_s1 + ("─" * rule_w) + c_canvas + (" " if width >= 2 else "") + RST)

    # Mini tmux status bar preview in the theme's exact @thm_* tokens
    bar_w = max(0, width - 4)
    if bar_w >= 16:
        bar_bg = bg(t["THM_BG"])
        tab1_num = bg(t["THM_LAVENDER"]) + fg(t["THM_CRUST"]) + BOLD
        tab1_txt = bg(t["THM_SURFACE_0"]) + fg(t["THM_FG"]) + BOLD
        tab2_num = bg(t["THM_OVERLAY_0"]) + fg(t["THM_CRUST"])
        tab2_txt = bg(t["THM_SURFACE_0"]) + fg(t["THM_SUBTEXT_0"])
        left_plain = " 1  dotfiles ⟳   2  api ✓ "
        right_plain = "main  "
        gap = bar_w - disp_width(left_plain) - disp_width(right_plain)
        if gap >= 1:
            bar = (
                c_canvas + "  "
                + tab1_num + " 1 " + RST
                + tab1_txt + " dotfiles " + fg(t["THM_LAVENDER"]) + "⟳ " + RST
                + bar_bg + " "
                + tab2_num + " 2 " + RST
                + tab2_txt + " api " + fg(t["THM_LAVENDER"]) + "✓ " + RST
                + bar_bg + (" " * gap)
                + fg(t["THM_LAVENDER"]) + "main "
                + fg(t["THM_SUBTEXT_0"]) + " " + RST
                + c_canvas + "  " + RST
            )
            lines.append(bar)
        else:
            lines.append(render_spans(
                [
                    (c_canvas, "  "),
                    (tab1_num, " 1 "),
                    (tab1_txt, " dotfiles ⟳ "),
                    (bar_bg, " " * max(0, bar_w - 15)),
                ],
                width, c_canvas,
            ))

    if height >= 12:
        lines.append(blank)

    # Terminal / code snippet showing ANSI colors & ligatures
    lines.append(render_spans([
        (c_canvas, "  "),
        (c_canvas + a[4] + BOLD, "~/dotfiles"),
        (c_canvas, "  "),
        (c_canvas + a[5], "main"),
        (c_canvas + a[2], " ✓"),
    ], width, c_canvas))
    lines.append(render_spans([
        (c_canvas, "  "),
        (c_canvas + c_acc + BOLD, "❯ "),
        (c_canvas + c_fg, "git status --short"),
    ], width, c_canvas))
    lines.append(render_spans([
        (c_canvas, "  "),
        (c_canvas + a[3] + BOLD, "M "),
        (c_canvas + c_fg, "tmux/theme.sh"),
    ], width, c_canvas))
    lines.append(render_spans([
        (c_canvas, "  "),
        (c_canvas + a[5], "fn "),
        (c_canvas + a[4], "pick"),
        (c_canvas + c_fg, "(t) "),
        (c_canvas + a[6], "=> "),
        (c_canvas + a[3], "t "),
        (c_canvas + a[6], "!= "),
        (c_canvas + c_fg, "cur "),
        (c_canvas + a[6], "-> "),
        (c_canvas + a[2], "apply"),
        (c_canvas + c_fg, "(t)"),
    ], width, c_canvas))

    if height >= 11:
        lines.append(blank)

    # 16-color ANSI palette rows (0..7 normal, 8..15 bright)
    norm_spans = [(c_canvas, "  ")]
    for i in range(8):
        norm_spans.append((c_canvas + a[i], "██"))
        if i < 7:
            norm_spans.append((c_canvas, " "))
    if width >= 35:
        norm_spans.append((c_canvas + c_ov, "   normal"))
    lines.append(render_spans(norm_spans, width, c_canvas))

    bright_spans = [(c_canvas, "  ")]
    for i in range(8, 16):
        bright_spans.append((c_canvas + a[i], "██"))
        if i < 15:
            bright_spans.append((c_canvas, " "))
    if width >= 35:
        bright_spans.append((c_canvas + c_ov, "   bright"))
    lines.append(render_spans(bright_spans, width, c_canvas))

    while len(lines) < height:
        lines.append(blank)
    return lines[:height]


def render_frame(selected, term_w, term_h):
    t = themes[selected]
    bg_m = bg(t["THM_MANTLE"])
    bg_s1 = bg(t["THM_SURFACE_1"])
    c_fg = fg(t["THM_FG"])
    c_lav = fg(t["THM_LAVENDER"])
    c_ov = fg(t["THM_OVERLAY_1"])
    c_s1 = fg(t["THM_SURFACE_1"])

    rows = [bg_m + (" " * term_w) + RST for _ in range(term_h)]

    # Header row
    left_hdr = "  Themes  ·  live preview"
    right_hdr = "C-Space g  "
    if term_w >= disp_width(left_hdr) + disp_width(right_hdr) + 2:
        gap = term_w - disp_width(left_hdr) - disp_width(right_hdr)
        rows[0] = (
            bg_m + "  "
            + c_lav + BOLD + "Themes" + RST
            + bg_m + c_ov + "  ·  live preview"
            + bg_m + (" " * gap)
            + c_ov + right_hdr + RST
        )
    else:
        hdr = truncate("Themes", max(1, term_w - 4))
        rows[0] = bg_m + "  " + c_lav + BOLD + hdr + RST + bg_m + (" " * max(0, term_w - 2 - disp_width(hdr))) + RST

    rule = bg_m + " " + c_s1 + ("─" * max(0, term_w - 2)) + bg_m + (" " if term_w >= 2 else "") + RST
    if term_h >= 2:
        rows[1] = rule
    if term_h >= 4:
        rows[term_h - 2] = rule
    if term_h >= 3:
        rows[term_h - 1] = build_footer(t, term_w)

    body_top = 2 if term_h >= 4 else 1
    body_h = max(1, (term_h - 2) - body_top) if term_h >= 4 else max(1, term_h - 2)

    show_preview = term_w >= 56
    if show_preview:
        left_w = min(32, max(24, int(term_w * 0.40)))
        right_w = term_w - left_w - 1
    else:
        left_w = term_w
        right_w = 0

    # Render left theme list
    top_pad = 1 if body_h >= len(themes) + 2 else 0
    left_lines = [bg_m + (" " * left_w) + RST for _ in range(body_h)]
    hitboxes = []

    for idx, item in enumerate(themes):
        row_i = top_pad + idx
        if row_i >= body_h:
            break
        is_sel = idx == selected
        is_orig = item["slug"] == original_slug
        r_bg = bg_s1 if is_sel else bg_m
        ptr = (c_lav + "▎") if is_sel else " "
        num_str = f"{idx + 1}" if idx < 9 else " "
        num_style = (c_lav + BOLD) if is_sel else c_ov
        dot = (c_lav + "●") if is_orig else " "

        # 3-block mini swatch: canvas bg, primary accent, secondary accent
        show_swatches = left_w >= 24
        swatch_w = 5 if show_swatches else 0
        # Prefix cells: ptr(1) + sp(1) + num(1) + sp(1) + dot(1) + sp(1) = 6
        name_budget = max(4, left_w - 6 - swatch_w - 1)
        disp_name = fit_plain(item["THEME_NAME"], name_budget)
        name_style = (c_fg + BOLD) if is_sel else c_fg

        if show_swatches:
            sw = (
                " "
                + fg(item["TERM_BG"]) + "█"
                + fg(item["SWATCH_1"]) + "█"
                + fg(item["THM_MAUVE"]) + "█"
                + " "
            )
        else:
            sw = ""

        used = 6 + disp_width(disp_name) + swatch_w
        trail = " " * max(0, left_w - used)
        left_lines[row_i] = (
            r_bg + ptr + " "
            + num_style + num_str + RST + r_bg + " "
            + dot + r_bg + " "
            + name_style + disp_name + RST + r_bg
            + trail + sw + RST
        )
        # 1-based inclusive hitbox matching SGR mouse events
        hitboxes.append((idx, 1, body_top + row_i + 1, left_w, body_top + row_i + 1))

    if show_preview:
        right_lines = build_preview_lines(t, right_w, body_h)
        sep = bg_m + c_s1 + "│" + RST
        for i in range(body_h):
            rows[body_top + i] = left_lines[i] + sep + right_lines[i]
    else:
        for i in range(body_h):
            rows[body_top + i] = left_lines[i]

    out = ["\033[?2026h\033[?25l"]
    for i, line in enumerate(rows):
        out.append(f"\033[{i + 1};1H{line}")
    out.append("\033[?2026l")
    return "".join(out), hitboxes


def hit_test(hitboxes, mx, my):
    for idx, x1, y1, x2, y2 in hitboxes:
        if x1 <= mx <= x2 and y1 <= my <= y2:
            return idx
    return None


def read_tokens(fd, buf):
    tokens = []
    while buf:
        if buf[0] == "\x1b":
            m = SGR_MOUSE_RE.match(buf)
            if m:
                tokens.append(("mouse", int(m.group(1)), int(m.group(2)), int(m.group(3)), m.group(4)))
                buf = buf[m.end():]
                continue
            m = CSI_RE.match(buf)
            if m:
                tokens.append(("csi", m.group(0)))
                buf = buf[m.end():]
                continue
            m = SS3_RE.match(buf)
            if m:
                tokens.append(("ss3", m.group(0)))
                buf = buf[m.end():]
                continue
            if len(buf) == 1 or (buf.startswith("\x1b[") and len(buf) < 24):
                r, _, _ = select.select([fd], [], [], 0.025)
                if r:
                    chunk = os.read(fd, 1024).decode("utf-8", errors="ignore")
                    if chunk:
                        buf += chunk
                        continue
            if buf == "\x1b":
                tokens.append(("esc",))
                buf = ""
            else:
                buf = buf[1:]
        else:
            tokens.append(("char", buf[0]))
            buf = buf[1:]
    return tokens, buf


def main():
    stdin_fd = sys.stdin.fileno()
    stdout_fd = sys.stdout.fileno()
    old_tty = termios.tcgetattr(stdin_fd)

    resized = [False]

    def on_winch(_signum, _frame):
        resized[0] = True

    signal.signal(signal.SIGWINCH, on_winch)

    selected = next((i for i, it in enumerate(themes) if it["slug"] == original_slug), 0)
    last_previewed = original_slug
    pending_at = None
    active_proc = None
    chosen = None
    pressed_idx = None
    buf = ""
    in_tmux = bool(os.environ.get("TMUX"))
    cur_pointer = None

    def set_pointer(shape):
        nonlocal cur_pointer
        if shape == cur_pointer:
            return
        cur_pointer = shape
        osc = f"\033]22;{shape}\007"
        seq = f"\033Ptmux;\033{osc}\033\\" if in_tmux else osc
        os.write(stdout_fd, seq.encode("ascii"))

    def get_size():
        sz = shutil.get_terminal_size(fallback=(80, 18))
        return max(24, sz.columns), max(10, sz.lines)

    def maybe_dispatch_preview(force=False):
        nonlocal active_proc, last_previewed, pending_at
        if active_proc is not None:
            if active_proc.poll() is None:
                return
            active_proc = None
        want = themes[selected]["slug"]
        if want == last_previewed:
            pending_at = None
            return
        if not force and (pending_at is None or time.monotonic() < pending_at):
            return
        pending_at = None
        last_previewed = want
        argv = [script_path, "preview", want]
        if client:
            argv.append(client)
        active_proc = subprocess.Popen(
            argv,
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )

    try:
        tty.setraw(stdin_fd)
        os.write(stdout_fd, b"\033[?1049h\033[?25l\033[?1000h\033[?1003h\033[?1006h")
        set_pointer("default")

        term_w, term_h = get_size()
        frame, hitboxes = render_frame(selected, term_w, term_h)
        os.write(stdout_fd, frame.encode("utf-8"))

        while True:
            maybe_dispatch_preview()

            if resized[0]:
                resized[0] = False
                term_w, term_h = get_size()
                frame, hitboxes = render_frame(selected, term_w, term_h)
                os.write(stdout_fd, frame.encode("utf-8"))

            timeout = 0.04 if (pending_at is not None or active_proc is not None) else 0.15
            try:
                ready, _, _ = select.select([stdin_fd], [], [], timeout)
            except (InterruptedError, OSError) as exc:
                if getattr(exc, "errno", None) == errno.EINTR:
                    continue
                break

            if not ready:
                continue

            try:
                raw = os.read(stdin_fd, 4096)
            except OSError as exc:
                if exc.errno == errno.EINTR:
                    continue
                break

            if not raw:
                break

            buf += raw.decode("utf-8", errors="ignore")
            tokens, buf = read_tokens(stdin_fd, buf)

            prev_selected = selected
            instant_preview = False
            done = False

            for tok in tokens:
                kind = tok[0]
                if kind == "esc":
                    done = True
                    break
                if kind == "mouse":
                    _, btn, mx, my, action = tok
                    hit = hit_test(hitboxes, mx, my)
                    is_motion = bool(btn & 32)
                    if btn == 64 and action == "M":  # wheel up
                        selected = (selected - 1) % len(themes)
                    elif btn == 65 and action == "M":  # wheel down
                        selected = (selected + 1) % len(themes)
                    elif is_motion:
                        set_pointer("pointer" if hit is not None else "default")
                    elif (btn & 3) == 0 and action == "M":
                        pressed_idx = hit
                    elif (btn & 3) == 0 and action == "m":
                        if hit is not None and hit == pressed_idx:
                            if hit == selected:
                                chosen = themes[hit]["slug"]
                                done = True
                                break
                            selected = hit
                            instant_preview = True
                        pressed_idx = None
                elif kind == "csi":
                    seq = tok[1]
                    if seq == "\x1b[A":
                        selected = (selected - 1) % len(themes)
                    elif seq == "\x1b[B":
                        selected = (selected + 1) % len(themes)
                    elif seq == "\x1b[Z":
                        selected = (selected - 1) % len(themes)
                    elif seq in ("\x1b[H", "\x1b[1~"):
                        selected = 0
                    elif seq in ("\x1b[F", "\x1b[4~"):
                        selected = len(themes) - 1
                elif kind == "ss3":
                    seq = tok[1]
                    if seq == "\x1bOA":
                        selected = (selected - 1) % len(themes)
                    elif seq == "\x1bOB":
                        selected = (selected + 1) % len(themes)
                elif kind == "char":
                    ch = tok[1]
                    if ch in ("\x03", "\x04", "q", "Q"):
                        done = True
                        break
                    if ch in ("\r", "\n", " "):
                        chosen = themes[selected]["slug"]
                        done = True
                        break
                    if ch in ("j", "\t", "n"):
                        selected = (selected + 1) % len(themes)
                    elif ch in ("k", "p"):
                        selected = (selected - 1) % len(themes)
                    elif ch == "g":
                        selected = 0
                    elif ch == "G":
                        selected = len(themes) - 1
                    elif "1" <= ch <= "9":
                        idx = int(ch) - 1
                        if idx < len(themes):
                            if idx == selected:
                                chosen = themes[idx]["slug"]
                                done = True
                                break
                            selected = idx
                            instant_preview = True

            if done:
                break

            if selected != prev_selected:
                frame, hitboxes = render_frame(selected, term_w, term_h)
                os.write(stdout_fd, frame.encode("utf-8"))
                if instant_preview:
                    pending_at = time.monotonic()
                    maybe_dispatch_preview(force=True)
                else:
                    pending_at = time.monotonic() + 0.12
    finally:
        if active_proc is not None:
            try:
                active_proc.wait(timeout=3)
            except Exception:
                pass
        set_pointer("")
        os.write(stdout_fd, b"\033[?1003l\033[?1002l\033[?1000l\033[?1006l\033[?25h\033[?1049l")
        termios.tcsetattr(stdin_fd, termios.TCSADRAIN, old_tty)

    with open(choice_file, "w", encoding="utf-8") as f:
        f.write(f"{chosen or ''}\n{last_previewed}\n")


main()
PY

  THEMES_JSON="$themes_json" python3 -c "$tui_py" "$choice_file" "$original" "$SCRIPT_PATH" "$client" || true

  local chosen="" last_previewed="$original"
  if [[ -r "$choice_file" ]]; then
    {
      IFS= read -r chosen || true
      IFS= read -r last_previewed || true
    } < "$choice_file"
  fi

  if [[ -n "$chosen" ]]; then
    if [[ "$chosen" == "$last_previewed" ]]; then
      load_theme "$chosen"
      save_theme "$chosen"
      tmux display-message "Theme: $THEME_NAME" 2>/dev/null || true
    else
      set_theme "$chosen"
    fi
  elif [[ "$last_previewed" != "$original" ]]; then
    # Esc / q cancelled after live-previewing another theme: restore the saved one.
    load_theme "$original"
    apply_tmux "$original"
    apply_terminal
  fi
}

show_menu() {
  local client="${1:-}"
  local ww wh
  ww="$(client_query "$client" '#{window_width}')"
  wh="$(client_query "$client" '#{window_height}')"
  ww="${ww:-100}"
  wh="${wh:-30}"

  local w=82 h=20
  if (( ww - 4 < w )); then w=$((ww - 4)); fi
  if (( wh - 4 < h )); then h=$((wh - 4)); fi
  if (( w < 30 )); then w=30; fi
  if (( h < 12 )); then h=12; fi

  local inner_cmd
  printf -v inner_cmd '%q run-picker %q' "$SCRIPT_PATH" "$client"

  local popup_args=(
    -x C -y C
    -w "$w" -h "$h"
    -b rounded
    -T "#[align=centre,bold] Themes "
    -E
  )
  if [[ -n "$client" ]]; then
    tmux display-popup -c "$client" "${popup_args[@]}" "$inner_cmd"
  else
    tmux display-popup "${popup_args[@]}" "$inner_cmd"
  fi
}

cmd="${1:-apply}"
shift || true

case "$cmd" in
  set)
    set_theme "${1:-coolnight}" "${2:-}"
    ;;
  preview)
    preview_theme "${1:-}" "${2:-}"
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
  menu|open)
    show_menu "${1:-}"
    ;;
  run-picker)
    run_picker "${1:-}"
    ;;
  *)
    echo "Usage: $0 {set <name>|preview <name> [client]|next|prev|apply [--silent]|sync-terminal|sync-profiles|menu [client]|open [client]}" >&2
    exit 1
    ;;
esac
