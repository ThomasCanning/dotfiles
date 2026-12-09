#!/usr/bin/env bash
set -euo pipefail

export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT_PATH="$SCRIPT_DIR/$(basename "${BASH_SOURCE[0]}")"
THEMES_DIR="$SCRIPT_DIR/themes"
STATE_FILE="${XDG_STATE_HOME:-$HOME/.local/state}/tmux-theme"
SEP=$'\x1f'

# Popup registry: append an entry to add a new button to the Home launcher.
# Grid layout, popup size, keyboard navigation, hotkeys, and mouse hitboxes
# adapt automatically. Accent names map to THM_* tokens (lavender, peach,
# mauve, teal, blue, green, yellow, red, pink, sky, sapphire, flamingo).
# Optional icon_art provides a multi-line block-art icon (icon is the compact fallback).
# Command placeholders: {dir} expands to this directory, {client} to client TTY.
read -r -d '' DEFAULT_POPUPS_JSON <<'JSON' || true
[
  {
    "id": "sessions",
    "icon": "◫",
    "icon_art": [
      "█▀▀█▀▀█",
      "█  █▄▄█",
      "█▄▄█▄▄█"
    ],
    "title": "Sessions",
    "accent": "lavender",
    "cmd": ["{dir}/session-picker.sh", "open", "{client}"]
  },
  {
    "id": "claude",
    "icon": "✦",
    "icon_art": [
      "  ▄█▄  ",
      "▀▀███▀▀",
      "   ▀   "
    ],
    "title": "Claude Inbox",
    "accent": "peach",
    "cmd": ["{dir}/claude-inbox.sh", "open", "{client}"]
  },
  {
    "id": "themes",
    "icon": "◐",
    "icon_art": [
      "▄██▀▀▄",
      "███  █",
      "▀██▄▄▀"
    ],
    "title": "Themes",
    "accent": "mauve",
    "cmd": ["{dir}/theme.sh", "menu", "{client}"]
  },
  {
    "id": "cheatsheet",
    "icon": "?",
    "icon_art": [
      "▄▀▀▀▄",
      "  ▄▀ ",
      "  ▄  "
    ],
    "title": "Keybindings",
    "accent": "teal",
    "cmd": ["{dir}/cheatsheet.sh", "open", "{client}"]
  }
]
JSON

POPUPS_JSON="${HOME_POPUPS_JSON:-$DEFAULT_POPUPS_JSON}"

load_active_theme() {
  local theme="${HOME_THEME:-}"
  if [[ -z "$theme" || ! -f "$THEMES_DIR/$theme.sh" ]]; then
    theme="coolnight"
    if [[ -r "$STATE_FILE" ]]; then
      local saved
      saved="$(tr -d '[:space:]' < "$STATE_FILE")"
      if [[ -n "$saved" && -f "$THEMES_DIR/$saved.sh" ]]; then
        theme="$saved"
      fi
    fi
  fi
  # shellcheck disable=SC1090
  source "$THEMES_DIR/$theme.sh"
}

client_query() {
  local client="$1" fmt="$2"
  if [[ -n "$client" ]]; then
    tmux display-message -c "$client" -p "$fmt" 2>/dev/null || tmux display-message -p "$fmt" 2>/dev/null || true
  else
    tmux display-message -p "$fmt" 2>/dev/null || true
  fi
}

LOCK_DIR=""

lock_dir_for_client() {
  local client="${1:-default}"
  local safe="${client//[^A-Za-z0-9._-]/_}"
  printf '%s/tmux-home-lock-%s' "${TMPDIR:-/tmp}" "$safe"
}

acquire_lock() {
  local lockdir="$1"
  local tries=0
  while ! mkdir "$lockdir" 2>/dev/null; do
    if [[ -d "$lockdir" ]]; then
      local now mtime
      now="$(date +%s)"
      mtime="$(stat -f %m "$lockdir" 2>/dev/null || stat -c %Y "$lockdir" 2>/dev/null || echo "$now")"
      if (( now - mtime >= 5 )); then
        rmdir "$lockdir" 2>/dev/null || true
        continue
      fi
    fi
    tries=$((tries + 1))
    if (( tries >= 50 )); then
      return 1
    fi
    sleep 0.01
  done
  LOCK_DIR="$lockdir"
  trap 'release_lock' EXIT
  return 0
}

release_lock() {
  if [[ -n "${LOCK_DIR:-}" ]]; then
    rmdir "$LOCK_DIR" 2>/dev/null || true
    LOCK_DIR=""
  fi
}

restore_zoom() {
  local rezoom_pane="${1:-}"
  [[ -n "$rezoom_pane" ]] || return 0
  local info
  info="$(tmux display-message -t "$rezoom_pane" -p "#{window_panes}${SEP}#{window_zoomed_flag}" 2>/dev/null || true)"
  [[ -n "$info" ]] || return 0
  local wpanes wzoomed
  IFS="$SEP" read -r wpanes wzoomed <<< "$info"
  if [[ "$wzoomed" == "0" ]] && (( wpanes > 1 )); then
    tmux select-pane -t "$rezoom_pane" \; resize-pane -Z -t "$rezoom_pane" 2>/dev/null || true
  fi
}

close_home_pane() {
  local fp="$1" rezoom_override="${2:-}" skip_zoom="${3:-0}"
  local rezoom_pane="$rezoom_override"
  if [[ -z "$rezoom_pane" && -n "$fp" ]]; then
    rezoom_pane="$(tmux display-message -t "$fp" -p '#{@home_popup_rezoom}' 2>/dev/null || true)"
  fi
  if [[ -n "$fp" ]]; then
    tmux set-option -p -t "$fp" @home_popup_closing 1 2>/dev/null || true
    tmux kill-pane -t "$fp" 2>/dev/null || true
  fi
  if [[ "$skip_zoom" != "1" ]]; then
    restore_zoom "$rezoom_pane"
  fi
}

check_focus() {
  local fp="${1:-}" client="${2:-}"
  [[ -n "$fp" ]] || return 0

  local info
  info="$(tmux display-message -t "$fp" -p "#{pane_active}${SEP}#{window_active}${SEP}#{session_id}${SEP}#{window_id}${SEP}#{@home_popup_closing}" 2>/dev/null || true)"
  [[ -n "$info" ]] || return 0

  local pactive wactive psid pwid closing
  IFS="$SEP" read -r pactive wactive psid pwid closing <<< "$info"
  [[ "$closing" != "1" ]] || return 0

  local csid=""
  if [[ -n "$client" ]]; then
    csid="$(tmux display-message -c "$client" -p '#{session_id}' 2>/dev/null || true)"
  else
    csid="$psid"
  fi

  # Outer terminal focus loss (such as Cmd-Tab) triggers pane-focus-out while the popup
  # stays active in the client's current window, so keep it open in that case.
  if [[ "$pactive" == "1" && "$wactive" == "1" && "$psid" == "$csid" ]]; then
    return 0
  fi

  local lockdir
  lockdir="$(lock_dir_for_client "$client")"
  acquire_lock "$lockdir" || return 0
  closing="$(tmux display-message -t "$fp" -p '#{@home_popup_closing}' 2>/dev/null || true)"
  if [[ "$closing" != "1" ]]; then
    # If another floating pane took focus (e.g. clicking the session name), avoid
    # restoring zoom over the newly opened floating pane.
    local active_floating
    active_floating="$(tmux display-message -t "$pwid" -p '#{pane_floating_flag}' 2>/dev/null || echo 0)"
    close_home_pane "$fp" "" "$active_floating"
  fi
  release_lock
}

launch_popup_id() {
  local chosen_id="$1" client="${2:-}"
  HOME_POPUPS_JSON="$POPUPS_JSON" python3 - "$chosen_id" "$SCRIPT_DIR" "$client" <<'PY'
import json, os, shlex, subprocess, sys

chosen_id, script_dir, client = sys.argv[1], sys.argv[2], sys.argv[3]
popups = json.loads(os.environ["HOME_POPUPS_JSON"])
entry = next((p for p in popups if p.get("id") == chosen_id), None)
if not entry:
    sys.exit(0)

cmd = entry.get("cmd")
if isinstance(cmd, list):
    argv = []
    for part in cmd:
        if part == "{client}":
            if client:
                argv.append(client)
        else:
            argv.append(part.replace("{dir}", script_dir).replace("{client}", client))
    if argv:
        subprocess.run(argv, check=False)
elif isinstance(cmd, str) and cmd.strip():
    expanded = (
        cmd.replace("{dir}", shlex.quote(script_dir))
           .replace("{client}", shlex.quote(client))
    )
    subprocess.run(["/bin/bash", "-lc", expanded], check=False)
PY
}

finish_home() {
  local fp="${1:-}" client="${2:-}" chosen_id="${3:-}" rezoom_pane="${4:-}"
  local lockdir
  lockdir="$(lock_dir_for_client "$client")"
  acquire_lock "$lockdir" || true

  if [[ -n "$fp" ]]; then
    close_home_pane "$fp" "$rezoom_pane"
  else
    # Fallback display-popup closes when the inner command exits, so pause briefly
    # before opening the next modal overlay.
    sleep 0.05
  fi
  release_lock

  if [[ -n "$chosen_id" ]]; then
    launch_popup_id "$chosen_id" "$client"
  fi
}

run_tui() {
  local choice_file="$1"
  load_active_theme

  local tui_py=""
  read -r -d '' tui_py <<'PY' || true
import errno
import json
import os
import re
import select
import shutil
import signal
import sys
import termios
import tty
import unicodedata

choice_file = sys.argv[1]
popups = json.loads(os.environ["HOME_POPUPS_JSON"])
if not popups:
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


THM = {
    k[4:].lower(): v
    for k, v in os.environ.items()
    if k.startswith("THM_") and v.startswith("#") and len(v) == 7
}

C_MANTLE = THM["mantle"]
C_CRUST = THM["crust"]
C_S0 = THM["surface_0"]
C_S1 = THM["surface_1"]
C_S2 = THM["surface_2"]
C_FG = THM["fg"]
C_SUB0 = THM["subtext_0"]
C_OV1 = THM["overlay_1"]
C_LAV = THM["lavender"]

BG_MANTLE = bg(C_MANTLE)


def accent_color(name):
    if name and name.startswith("#") and len(name) == 7:
        return name
    return THM.get((name or "lavender").lower(), C_LAV)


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


def center_plain(text, width):
    t = truncate(text, width)
    w = disp_width(t)
    pad_l = (width - w) // 2
    pad_r = width - w - pad_l
    return (" " * pad_l) + t + (" " * pad_r)


def choose_layout(n, term_w, term_h):
    body_w = max(12, term_w - 4)
    body_h = max(4, term_h - 4)

    if n <= 1:
        pref_cols = 1
    elif n <= 4:
        pref_cols = 2
    elif n <= 9:
        pref_cols = 3
    else:
        pref_cols = 4

    gap_x = 2 if body_w >= 44 else 1
    gap_y = 1 if body_h >= 12 else 0

    cols = pref_cols
    while cols > 1 and (body_w - gap_x * (cols - 1)) // cols < 18:
        cols -= 1

    rows_cnt = (n + cols - 1) // cols
    if rows_cnt > 1 and (body_h - gap_y * (rows_cnt - 1)) // rows_cnt < 5:
        for try_cols in range(cols + 1, min(n, 4) + 1):
            if (body_w - gap_x * (try_cols - 1)) // try_cols >= 16:
                cols = try_cols
                rows_cnt = (n + cols - 1) // cols
                if (body_h - gap_y * (rows_cnt - 1)) // rows_cnt >= 5:
                    break

    card_w = min(28, max(12, (body_w - gap_x * (cols - 1)) // cols))
    card_h = min(8, max(3, (body_h - gap_y * (rows_cnt - 1)) // rows_cnt))
    if card_h <= 4 and gap_y > 0 and rows_cnt > 1:
        gap_y = 0
        card_h = min(8, max(3, body_h // rows_cnt))

    grid = []
    for i in range(0, n, cols):
        grid.append(list(range(i, min(i + cols, n))))

    return grid, card_w, card_h, gap_x, gap_y


def render_card_lines(item, idx, card_w, card_h, is_sel):
    inner_w = max(1, card_w - 2)
    accent = accent_color(item.get("accent", "lavender"))
    card_bg = C_S1 if is_sel else C_S0
    border_fg = accent if is_sel else C_S2
    tile_bg = accent if is_sel else C_CRUST
    tile_fg = C_CRUST if is_sel else accent
    idx_fg = accent if is_sel else C_OV1

    b_style = BG_MANTLE + fg(border_fg) + (BOLD if is_sel else "")
    c_bg = bg(card_bg)
    left_b = b_style + "│" + RST
    right_b = RST + b_style + "│" + RST

    top = b_style + "╭" + ("─" * inner_w) + "╮" + RST
    bot = b_style + "╰" + ("─" * inner_w) + "╯" + RST

    def wrap(content):
        return left_b + content + right_b

    def blank_line():
        return wrap(c_bg + (" " * inner_w))

    icon = item.get("icon", "◆")
    icon_art = item.get("icon_art") or []
    art_w = max((disp_width(ln) for ln in icon_art), default=0)
    use_art = bool(icon_art) and art_w <= inner_w - 2
    title = item.get("title", item.get("id", ""))

    def meta_line():
        num_str = str(idx + 1) if idx < 9 else ""
        if num_str and disp_width(num_str) + 2 <= inner_w:
            rest = inner_w - 1 - disp_width(num_str)
            return wrap(
                c_bg + " "
                + fg(idx_fg) + (BOLD if is_sel else "") + num_str + RST
                + c_bg + (" " * rest)
            )
        return blank_line()

    def art_line(raw, show_num=False):
        pad_l = (inner_w - art_w) // 2
        pad_r = inner_w - art_w - pad_l
        padded_art = raw + (" " * max(0, art_w - disp_width(raw)))
        if show_num and idx < 9 and pad_l >= 3:
            num_str = str(idx + 1)
            left_part = (
                c_bg + " "
                + fg(idx_fg) + (BOLD if is_sel else "") + num_str + RST
                + c_bg + (" " * (pad_l - 1 - len(num_str)))
            )
        else:
            left_part = c_bg + (" " * pad_l)
        return wrap(
            left_part
            + c_bg + fg(accent) + padded_art + RST
            + c_bg + (" " * pad_r)
        )

    tile_w = 7 if inner_w >= 11 else (5 if inner_w >= 7 else min(3, inner_w))
    tile_pad_l = (inner_w - tile_w) // 2
    tile_pad_r = inner_w - tile_w - tile_pad_l

    def tile_fill_line():
        return wrap(
            c_bg + (" " * tile_pad_l)
            + bg(tile_bg) + (" " * tile_w)
            + c_bg + (" " * tile_pad_r)
        )

    def tile_icon_line():
        return wrap(
            c_bg + (" " * tile_pad_l)
            + bg(tile_bg) + fg(tile_fg) + BOLD + center_plain(icon, tile_w) + RST
            + c_bg + (" " * tile_pad_r)
        )

    def title_line():
        return wrap(c_bg + fg(C_FG) + BOLD + center_plain(title, inner_w) + RST)

    interior_h = max(1, card_h - 2)
    lines = [top]

    if use_art and interior_h >= len(icon_art) + 3:
        lines.append(meta_line())
        for ln in icon_art:
            lines.append(art_line(ln))
        lines.append(blank_line())
        lines.append(title_line())
        while len(lines) < card_h - 1:
            lines.append(blank_line())
    elif use_art and interior_h == len(icon_art) + 2:
        lines.append(meta_line())
        for ln in icon_art:
            lines.append(art_line(ln))
        lines.append(title_line())
    elif use_art and interior_h == len(icon_art) + 1:
        for i, ln in enumerate(icon_art):
            lines.append(art_line(ln, show_num=(i == 0)))
        lines.append(title_line())
    elif interior_h >= 6:
        lines.append(meta_line())
        lines.append(tile_fill_line())
        lines.append(tile_icon_line())
        lines.append(tile_fill_line())
        lines.append(blank_line())
        lines.append(title_line())
        while len(lines) < card_h - 1:
            lines.append(blank_line())
    elif interior_h == 5:
        lines.append(meta_line())
        lines.append(tile_fill_line())
        lines.append(tile_icon_line())
        lines.append(tile_fill_line())
        lines.append(title_line())
    elif interior_h == 4:
        lines.append(meta_line())
        lines.append(tile_icon_line())
        lines.append(blank_line())
        lines.append(title_line())
    elif interior_h == 3:
        lines.append(meta_line())
        lines.append(tile_icon_line())
        lines.append(title_line())
    elif interior_h == 2:
        lines.append(tile_icon_line())
        lines.append(title_line())
    else:
        num_str = f"{idx + 1} " if idx < 9 else ""
        avail = max(1, inner_w - disp_width(num_str) - 2)
        label = truncate(f"{icon} {title}", avail)
        pad = max(0, inner_w - 2 - disp_width(num_str) - disp_width(label))
        lines.append(wrap(
            c_bg + " " + fg(idx_fg) + num_str
            + fg(C_FG) + BOLD + label + RST
            + c_bg + (" " * pad) + " "
        ))
        while len(lines) < card_h - 1:
            lines.append(blank_line())

    lines.append(bot)
    return lines


def build_footer(n, term_w):
    max_num = min(n, 9)
    num_range = f"1-{max_num}" if max_num > 1 else "1"
    full = [
        ("h/j/k/l", " move"),
        ("enter", " open"),
        (num_range, " jump"),
        ("esc", " close"),
    ]
    medium = [
        ("h/j/k/l", " move"),
        ("enter", " open"),
        ("esc", " close"),
    ]
    compact = [
        ("enter", " open"),
        ("esc", " close"),
    ]

    for parts in (full, medium, compact):
        plain = "  ·  ".join(k + v for k, v in parts)
        if disp_width(plain) + 2 <= term_w:
            rendered = []
            for i, (k, v) in enumerate(parts):
                if i > 0:
                    rendered.append(fg(C_OV1) + "  ·  ")
                rendered.append(fg(C_LAV) + k + fg(C_SUB0) + v)
            pad_l = (term_w - disp_width(plain)) // 2
            pad_r = term_w - disp_width(plain) - pad_l
            return BG_MANTLE + (" " * pad_l) + "".join(rendered) + BG_MANTLE + (" " * pad_r) + RST

    plain = truncate("enter · esc", term_w)
    return BG_MANTLE + fg(C_SUB0) + center_plain(plain, term_w) + RST


def render_frame(selected, term_w, term_h):
    grid, card_w, card_h, gap_x, gap_y = choose_layout(len(popups), term_w, term_h)
    rows = [BG_MANTLE + (" " * term_w) + RST for _ in range(term_h)]

    # Header row (0-based row 0)
    left_hdr_plain = "   Home"
    right_hdr_plain = "C-Space m  "
    if term_w >= disp_width(left_hdr_plain) + disp_width(right_hdr_plain) + 2:
        gap = term_w - disp_width(left_hdr_plain) - disp_width(right_hdr_plain)
        rows[0] = (
            BG_MANTLE + "  "
            + fg(C_LAV) + BOLD + "" + RST
            + BG_MANTLE + fg(C_FG) + BOLD + " Home" + RST
            + BG_MANTLE + (" " * gap)
            + fg(C_OV1) + right_hdr_plain + RST
        )
    else:
        hdr = truncate(" Home", max(1, term_w - 2))
        rows[0] = BG_MANTLE + fg(C_LAV) + BOLD + center_plain(hdr, term_w) + RST

    rule = BG_MANTLE + " " + fg(C_S1) + ("─" * max(0, term_w - 2)) + BG_MANTLE + (" " if term_w >= 2 else "") + RST
    if term_h >= 2:
        rows[1] = rule
    if term_h >= 4:
        rows[term_h - 2] = rule
    if term_h >= 3:
        rows[term_h - 1] = build_footer(len(popups), term_w)

    # Card grid centered in body area (0-based rows 2 .. term_h - 3)
    body_top = 2 if term_h >= 4 else 1
    body_h = max(1, (term_h - 2) - body_top) if term_h >= 4 else max(1, term_h - 2)
    grid_h = len(grid) * card_h + max(0, len(grid) - 1) * gap_y
    start_y = body_top + max(0, (body_h - grid_h) // 2)

    hitboxes = []
    for r_idx, row_items in enumerate(grid):
        top_y = start_y + r_idx * (card_h + gap_y)
        row_w = len(row_items) * card_w + max(0, len(row_items) - 1) * gap_x
        start_x = max(0, (term_w - row_w) // 2)

        rendered_cards = [
            render_card_lines(popups[idx], idx, card_w, card_h, idx == selected)
            for idx in row_items
        ]

        for c_idx, idx in enumerate(row_items):
            left_x = start_x + c_idx * (card_w + gap_x)
            # 1-based inclusive coordinates matching SGR mouse events
            hitboxes.append((idx, left_x + 1, top_y + 1, left_x + card_w, top_y + card_h))

        pad_right = max(0, term_w - start_x - row_w)
        for line_i in range(card_h):
            y = top_y + line_i
            if y < body_top or y >= term_h - 2:
                continue
            parts = [BG_MANTLE + (" " * start_x)]
            for c_idx, card_lines in enumerate(rendered_cards):
                if c_idx > 0:
                    parts.append(BG_MANTLE + (" " * gap_x))
                parts.append(card_lines[line_i])
            if pad_right > 0:
                parts.append(BG_MANTLE + (" " * pad_right))
            parts.append(RST)
            rows[y] = "".join(parts)

    out = ["\033[?2026h\033[?25l"]
    for i, line in enumerate(rows):
        out.append(f"\033[{i + 1};1H{line}")
    out.append("\033[?2026l")
    return "".join(out), grid, hitboxes


def pos_in_grid(grid, idx):
    for r, row in enumerate(grid):
        if idx in row:
            return r, row.index(idx)
    return 0, 0


def move_selection(grid, idx, direction):
    r, c = pos_in_grid(grid, idx)
    if direction == "left":
        row = grid[r]
        return row[(c - 1) % len(row)]
    if direction == "right":
        row = grid[r]
        return row[(c + 1) % len(row)]
    if direction == "up":
        nr = (r - 1) % len(grid)
        return grid[nr][min(c, len(grid[nr]) - 1)]
    if direction == "down":
        nr = (r + 1) % len(grid)
        return grid[nr][min(c, len(grid[nr]) - 1)]
    return idx


def hit_test(hitboxes, mx, my):
    for idx, x1, y1, x2, y2 in hitboxes:
        if x1 <= mx <= x2 and y1 <= my <= y2:
            return idx
    return None


# Build direct hotkey map from popup registry (case-insensitive)
hotkey_map = {}
for i, item in enumerate(popups):
    key = item.get("key", "")
    if key:
        hotkey_map[key.lower()] = i
    for alias in item.get("aliases", []):
        if alias:
            hotkey_map[alias.lower()] = i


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
            # Incomplete escape sequence: wait briefly for trailing bytes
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

    selected = 0
    pressed_idx = None
    chosen = None
    buf = ""

    def get_size():
        sz = shutil.get_terminal_size(fallback=(68, 22))
        return max(20, sz.columns), max(8, sz.lines)

    try:
        tty.setraw(stdin_fd)
        os.write(stdout_fd, b"\033[?1049h\033[?25l\033[?1000h\033[?1003h\033[?1006h")

        term_w, term_h = get_size()
        frame, grid, hitboxes = render_frame(selected, term_w, term_h)
        os.write(stdout_fd, frame.encode("utf-8"))

        while True:
            if resized[0]:
                resized[0] = False
                term_w, term_h = get_size()
                frame, grid, hitboxes = render_frame(selected, term_w, term_h)
                os.write(stdout_fd, frame.encode("utf-8"))

            try:
                ready, _, _ = select.select([stdin_fd], [], [], 0.1)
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
                    base_btn = btn & 3
                    if is_motion:
                        if hit is not None:
                            selected = hit
                    elif base_btn == 0 and action == "M":
                        pressed_idx = hit
                        if hit is not None:
                            selected = hit
                    elif base_btn == 0 and action == "m":
                        if hit is not None and hit == pressed_idx:
                            chosen = popups[hit]["id"]
                            done = True
                            break
                        pressed_idx = None
                elif kind == "csi":
                    seq = tok[1]
                    if seq == "\x1b[A":
                        selected = move_selection(grid, selected, "up")
                    elif seq == "\x1b[B":
                        selected = move_selection(grid, selected, "down")
                    elif seq == "\x1b[C":
                        selected = move_selection(grid, selected, "right")
                    elif seq == "\x1b[D":
                        selected = move_selection(grid, selected, "left")
                    elif seq == "\x1b[Z":
                        selected = (selected - 1) % len(popups)
                    elif seq in ("\x1b[H", "\x1b[1~"):
                        selected = 0
                    elif seq in ("\x1b[F", "\x1b[4~"):
                        selected = len(popups) - 1
                elif kind == "ss3":
                    seq = tok[1]
                    if seq == "\x1bOA":
                        selected = move_selection(grid, selected, "up")
                    elif seq == "\x1bOB":
                        selected = move_selection(grid, selected, "down")
                    elif seq == "\x1bOC":
                        selected = move_selection(grid, selected, "right")
                    elif seq == "\x1bOD":
                        selected = move_selection(grid, selected, "left")
                elif kind == "char":
                    ch = tok[1]
                    if ch in ("\x03", "\x04"):
                        done = True
                        break
                    if ch in ("\r", "\n", " "):
                        chosen = popups[selected]["id"]
                        done = True
                        break
                    if ch == "\t":
                        selected = (selected + 1) % len(popups)
                        continue
                    low = ch.lower()
                    if low in hotkey_map:
                        chosen = popups[hotkey_map[low]]["id"]
                        done = True
                        break
                    if "1" <= ch <= "9":
                        idx = int(ch) - 1
                        if idx < len(popups):
                            chosen = popups[idx]["id"]
                            done = True
                            break
                    if ch == "h":
                        selected = move_selection(grid, selected, "left")
                    elif ch == "j":
                        selected = move_selection(grid, selected, "down")
                    elif ch == "k":
                        selected = move_selection(grid, selected, "up")
                    elif ch == "l":
                        selected = move_selection(grid, selected, "right")
                    elif low == "q":
                        done = True
                        break

            if done:
                break

            if selected != prev_selected:
                frame, grid, hitboxes = render_frame(selected, term_w, term_h)
                os.write(stdout_fd, frame.encode("utf-8"))
    finally:
        os.write(stdout_fd, b"\033[?1003l\033[?1002l\033[?1000l\033[?1006l\033[?25h\033[?1049l")
        termios.tcsetattr(stdin_fd, termios.TCSADRAIN, old_tty)

    if chosen:
        with open(choice_file, "w", encoding="utf-8") as f:
            f.write(chosen)


main()
PY

  HOME_POPUPS_JSON="$POPUPS_JSON" \
  THM_BG="$THM_BG" \
  THM_FG="$THM_FG" \
  THM_CRUST="$THM_CRUST" \
  THM_MANTLE="$THM_MANTLE" \
  THM_SURFACE_0="$THM_SURFACE_0" \
  THM_SURFACE_1="$THM_SURFACE_1" \
  THM_SURFACE_2="$THM_SURFACE_2" \
  THM_OVERLAY_0="$THM_OVERLAY_0" \
  THM_OVERLAY_1="$THM_OVERLAY_1" \
  THM_OVERLAY_2="$THM_OVERLAY_2" \
  THM_SUBTEXT_0="$THM_SUBTEXT_0" \
  THM_SUBTEXT_1="$THM_SUBTEXT_1" \
  THM_ROSEWATER="$THM_ROSEWATER" \
  THM_FLAMINGO="$THM_FLAMINGO" \
  THM_PINK="$THM_PINK" \
  THM_MAUVE="$THM_MAUVE" \
  THM_RED="$THM_RED" \
  THM_MAROON="$THM_MAROON" \
  THM_PEACH="$THM_PEACH" \
  THM_YELLOW="$THM_YELLOW" \
  THM_GREEN="$THM_GREEN" \
  THM_TEAL="$THM_TEAL" \
  THM_SKY="$THM_SKY" \
  THM_SAPPHIRE="$THM_SAPPHIRE" \
  THM_BLUE="$THM_BLUE" \
  THM_LAVENDER="$THM_LAVENDER" \
  python3 -c "$tui_py" "$choice_file"
}

run_home() {
  local client="${1:-}" rezoom_pane="${2:-}"
  local choice_file
  choice_file="$(mktemp "${TMPDIR:-/tmp}/tmux-home-choice.XXXXXX")"
  trap 'rm -f "${choice_file:-}"' EXIT

  run_tui "$choice_file" || true

  local chosen_id=""
  if [[ -r "$choice_file" ]]; then
    chosen_id="$(tr -d '[:space:]' < "$choice_file")"
  fi
  rm -f "$choice_file"
  choice_file=""

  local fp="${TMUX_PANE:-}"
  if [[ -n "$fp" ]]; then
    local is_home="" closing=""
    local info
    info="$(tmux display-message -t "$fp" -p "#{@home_popup}${SEP}#{@home_popup_closing}" 2>/dev/null || true)"
    IFS="$SEP" read -r is_home closing <<< "$info"
    if [[ "$is_home" == "1" ]]; then
      if [[ "$closing" == "1" ]]; then
        return 0
      fi
      tmux set-option -p -t "$fp" @home_popup_closing 1 2>/dev/null || true
      if [[ -n "$chosen_id" || -n "$rezoom_pane" ]]; then
        # Run finish outside the floating pane so kill-pane, zoom restore, and the
        # next popup execute strictly in sequence with no nested-overlay conflict.
        local fin_cmd
        printf -v fin_cmd '%q finish %q %q %q %q' "$SCRIPT_PATH" "$fp" "$client" "$chosen_id" "$rezoom_pane"
        tmux run-shell -b "$fin_cmd" 2>/dev/null || true
      fi
      return 0
    fi
  fi

  # Fallback display-popup mode (or direct CLI invocation)
  if [[ -n "$chosen_id" ]]; then
    if [[ -n "${TMUX:-}" ]]; then
      local fin_cmd
      printf -v fin_cmd '%q finish "" %q %q ""' "$SCRIPT_PATH" "$client" "$chosen_id"
      tmux run-shell -b "$fin_cmd" 2>/dev/null || true
    else
      printf '%s\n' "$chosen_id"
    fi
  fi
}

compute_popup_geometry() {
  local ww="$1" wh="$2"
  HOME_POPUPS_JSON="$POPUPS_JSON" python3 - "$ww" "$wh" <<'PY'
import json, math, os, sys

ww, wh = int(sys.argv[1]), int(sys.argv[2])
n = max(1, len(json.loads(os.environ["HOME_POPUPS_JSON"])))

if n <= 1:
    cols = 1
elif n <= 4:
    cols = 2
elif n <= 9:
    cols = 3 if ww >= 96 else 2
else:
    cols = 4 if ww >= 126 else (3 if ww >= 96 else 2)

rows = math.ceil(n / cols)
desired_w = max(62 if n > 1 else 40, cols * 26 + (cols - 1) * 2 + 8)
desired_h = rows * 8 + (rows - 1) * 1 + 6

max_w = max(1, min(ww - 2, (ww * 90) // 100 - 2))
max_h = max(1, min(wh - 2, (wh * 86) // 100 - 2))
w = min(desired_w, max_w)
h = min(desired_h, max_h)
if w < 1:
    w = 1
if h < 1:
    h = 1

x = max(0, (ww - (w + 2)) // 2)
y = max(0, (wh - (h + 2)) // 2)
print(f"{w}\x1f{h}\x1f{x}\x1f{y}")
PY
}

# Open the Home launcher in a floating pane so clicking the top-right icon again
# toggles it off cleanly (modal display-popup discards clicks outside its box).
open_popup() {
  local client="${1:-}"
  local lockdir
  lockdir="$(lock_dir_for_client "$client")"
  acquire_lock "$lockdir" || return 0

  local cur_info
  cur_info="$(client_query "$client" "#{session_id}${SEP}#{window_id}${SEP}#{pane_id}${SEP}#{window_width}${SEP}#{window_height}${SEP}#{window_zoomed_flag}${SEP}#{pane_current_path}${SEP}#{pane_floating_flag}${SEP}#{@session_picker_origin_pane}")"
  if [[ -z "$cur_info" ]]; then
    release_lock
    return 0
  fi

  local cur_sid cur_wid origin_pane ww wh wzoomed origin_path is_floating sp_origin
  IFS="$SEP" read -r cur_sid cur_wid origin_pane ww wh wzoomed origin_path is_floating sp_origin <<< "$cur_info"

  # Close any open Home pane in the current window (toggle off) and clean up stray ones for this client.
  local closed_in_current=0
  local pid pwid pclient
  while IFS="$SEP" read -r pid pwid pclient; do
    [[ -n "$pid" ]] || continue
    if [[ "$pwid" == "$cur_wid" ]]; then
      close_home_pane "$pid"
      closed_in_current=1
    elif [[ -n "$client" && "$pclient" == "$client" ]]; then
      close_home_pane "$pid"
    fi
  done < <(tmux list-panes -a -F "#{pane_id}${SEP}#{window_id}${SEP}#{@home_popup_client}${SEP}#{@home_popup}" 2>/dev/null \
    | awk -F"$SEP" '$4 == "1" { print $1 FS $2 FS $3 }')

  if (( closed_in_current == 1 )); then
    release_lock
    return 0
  fi

  # If another floating pane (such as the session browser) currently has focus,
  # anchor the new floating pane to the underlying non-floating pane instead.
  if [[ "$is_floating" == "1" ]]; then
    if [[ -n "$sp_origin" ]]; then
      origin_pane="$sp_origin"
    else
      local base_pane
      base_pane="$(tmux list-panes -t "$cur_wid" -F "#{pane_id}${SEP}#{pane_floating_flag}" 2>/dev/null \
        | awk -F"$SEP" '$2 != "1" { print $1; exit }')"
      if [[ -n "$base_pane" ]]; then
        origin_pane="$base_pane"
      fi
    fi
  fi

  load_active_theme

  # tmux 3.7 crashes if a floating pane is created on a zoomed window and later killed,
  # so unzoom first and restore zoom on close.
  local rezoom_pane=""
  if [[ "$wzoomed" == "1" ]]; then
    rezoom_pane="$origin_pane"
    tmux resize-pane -Z -t "$origin_pane" 2>/dev/null || true
  fi

  local w h x y
  IFS="$SEP" read -r w h x y <<< "$(compute_popup_geometry "$ww" "$wh")"

  local run_cmd fp=""
  printf -v run_cmd '%q run %q %q' "$SCRIPT_PATH" "$client" "$rezoom_pane"

  fp="$(tmux new-pane \
    -t "$origin_pane" \
    -c "${origin_path:-$HOME}" \
    -P -F '#{pane_id}' \
    -x "$w" -y "$h" -X "$x" -Y "$y" \
    -s "bg=${THM_MANTLE},fg=${THM_FG}" \
    -S "fg=${THM_LAVENDER},bg=${THM_MANTLE}" \
    -R "fg=${THM_SURFACE_1},bg=${THM_MANTLE}" \
    "$run_cmd" 2>/dev/null || true)"

  if [[ -z "$fp" ]]; then
    restore_zoom "$rezoom_pane"
    release_lock
    local pw=$((w + 2)) ph=$((h + 2))
    local popup_args=(
      -x C -y C
      -w "$pw" -h "$ph"
      -b rounded
      -T "#[align=centre,bold]  Home "
      -E
    )
    if [[ -n "$client" ]]; then
      tmux display-popup -c "$client" "${popup_args[@]}" "'$SCRIPT_PATH' run '$client'"
    else
      tmux display-popup "${popup_args[@]}" "'$SCRIPT_PATH' run"
    fi
    return 0
  fi

  local hook_script="${SCRIPT_PATH//\'/\'\\\'\'}"
  local hook_client="${client//\'/\'\\\'\'}"

  tmux \
    set-option -p -t "$fp" @home_popup 1 \; \
    set-option -p -t "$fp" @home_popup_client "$client" \; \
    set-option -p -t "$fp" @home_popup_origin_pane "$origin_pane" \; \
    set-option -p -t "$fp" @home_popup_rezoom "$rezoom_pane" \; \
    set-hook -p -t "$fp" pane-focus-out "run-shell -b \"'${hook_script}' check-focus '${fp}' '${hook_client}'\"" 2>/dev/null || true

  release_lock
}

cmd="${1:-open}"
shift || true

case "$cmd" in
  open|toggle)
    open_popup "${1:-}"
    ;;
  run)
    run_home "${1:-}" "${2:-}"
    ;;
  check-focus)
    check_focus "${1:-}" "${2:-}"
    ;;
  finish)
    finish_home "${1:-}" "${2:-}" "${3:-}" "${4:-}"
    ;;
  *)
    echo "Usage: $0 {open|toggle|run|check-focus|finish}" >&2
    exit 1
    ;;
esac
