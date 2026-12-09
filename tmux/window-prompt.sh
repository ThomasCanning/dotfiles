#!/usr/bin/env bash
set -euo pipefail

export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT_PATH="$SCRIPT_DIR/$(basename "${BASH_SOURCE[0]}")"
THEMES_DIR="$SCRIPT_DIR/themes"
STATE_FILE="${XDG_STATE_HOME:-$HOME/.local/state}/tmux-theme"
SEP=$'\x1f'

client_query() {
  local client="$1" fmt="$2"
  if [[ -n "$client" ]]; then
    tmux display-message -c "$client" -p "$fmt" 2>/dev/null || tmux display-message -p "$fmt" 2>/dev/null || true
  else
    tmux display-message -p "$fmt" 2>/dev/null || true
  fi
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
}

read_input() {
  local hint="$1" initial="$2" placeholder="$3"
  python3 - "$hint" "$initial" "$placeholder" "$THM_MANTLE" "$THM_FG" "$THM_LAVENDER" "$THM_OVERLAY_1" <<'PY'
import os, select, sys, termios, tty

hint, initial, placeholder, bg_hex, fg_hex, acc_hex, mut_hex = sys.argv[1:8]

def rgb(h, bg=False):
    h = h.lstrip("#")
    return f"\033[{48 if bg else 38};2;{int(h[0:2],16)};{int(h[2:4],16)};{int(h[4:6],16)}m"

BG = rgb(bg_hex, True)
FG = rgb(fg_hex)
ACC = rgb(acc_hex)
MUT = rgb(mut_hex)
BOLD = "\033[1m"
RESET = "\033[0m"

tty_fd = open("/dev/tty", "r+b", buffering=0)
fd = tty_fd.fileno()
old = termios.tcgetattr(fd)
buf = list(initial)
pos = len(buf)

def write(s):
    tty_fd.write(s.encode("utf-8"))

def render():
    cols = 48
    try:
        cols = os.get_terminal_size(fd).columns
    except OSError:
        pass
    avail = max(10, cols - 5)
    text = "".join(buf)
    if text:
        scroll = max(0, pos - avail + 1)
        vis = text[scroll : scroll + avail]
        body = f"{FG}{vis}"
        cur_col = 5 + (pos - scroll)
    else:
        vis_ph = placeholder[:avail]
        body = f"{MUT}{vis_ph}"
        cur_col = 5
    vis_hint = hint[: max(10, cols - 3)]
    write(
        f"{BG}{FG}\033[2J\033[H"
        f"\033[2;1H  {BOLD}{ACC}❯ {RESET}{BG}{body}\033[K"
        f"\033[4;1H  {MUT}{vis_hint}{RESET}{BG}\033[K"
        f"\033[2;{cur_col}H"
    )

def read_byte():
    return tty_fd.read(1)

try:
    tty.setraw(fd)
    render()
    while True:
        ch = read_byte()
        if not ch:
            sys.exit(1)
        b = ch[0]
        if b in (13, 10):  # Enter
            sys.stdout.write("".join(buf))
            sys.exit(0)
        elif b in (3, 4):  # Ctrl-C / Ctrl-D
            sys.exit(1)
        elif b == 27:  # Esc or escape sequence
            if not select.select([fd], [], [], 0.03)[0]:
                sys.exit(1)
            nxt = read_byte()
            if nxt == b"[" and select.select([fd], [], [], 0.03)[0]:
                seq = read_byte()
                if seq == b"D" and pos > 0:
                    pos -= 1
                elif seq == b"C" and pos < len(buf):
                    pos += 1
                elif seq == b"H":
                    pos = 0
                elif seq == b"F":
                    pos = len(buf)
                elif seq == b"3" and select.select([fd], [], [], 0.03)[0]:
                    if read_byte() == b"~" and pos < len(buf):
                        buf.pop(pos)
            render()
        elif b in (127, 8):  # Backspace
            if pos > 0:
                buf.pop(pos - 1)
                pos -= 1
                render()
        elif b == 1:  # Ctrl-A
            pos = 0
            render()
        elif b == 5:  # Ctrl-E
            pos = len(buf)
            render()
        elif b == 11:  # Ctrl-K
            del buf[pos:]
            render()
        elif b == 21:  # Ctrl-U
            buf = buf[pos:]
            pos = 0
            render()
        elif b == 23:  # Ctrl-W
            i = pos
            while i > 0 and buf[i - 1] == " ":
                i -= 1
            while i > 0 and buf[i - 1] != " ":
                i -= 1
            del buf[i:pos]
            pos = i
            render()
        elif b >= 32:
            raw = ch
            if b >= 0xC0:
                need = 1 if b < 0xE0 else (2 if b < 0xF0 else 3)
                raw += tty_fd.read(need)
            try:
                s = raw.decode("utf-8")
            except UnicodeDecodeError:
                continue
            for c in s:
                buf.insert(pos, c)
                pos += 1
            render()
finally:
    termios.tcsetattr(fd, termios.TCSADRAIN, old)
    write(RESET)
    tty_fd.close()
PY
}

run_new() {
  local sid="$1" cur_path="${2:-$HOME}" default_name="${3:-}"
  load_active_theme

  local name
  if ! name="$(read_input "Enter for default · Esc to cancel" "" "$default_name")"; then
    return 0
  fi
  name="$(printf '%s' "$name" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"

  if [[ -n "$sid" ]]; then
    if [[ -n "$name" ]]; then
      tmux new-window -t "${sid}:" -c "$cur_path" -n "$name"
    else
      tmux new-window -t "${sid}:" -c "$cur_path"
    fi
  else
    if [[ -n "$name" ]]; then
      tmux new-window -c "$cur_path" -n "$name"
    else
      tmux new-window -c "$cur_path"
    fi
  fi
}

run_rename() {
  local wid="$1" cur_name="${2:-}" default_name="${3:-}"
  [[ -n "$wid" ]] || return 0
  load_active_theme

  local name
  if ! name="$(read_input "Enter to save · clear for auto · Esc" "$cur_name" "$default_name")"; then
    return 0
  fi
  name="$(printf '%s' "$name" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"

  if [[ -z "$name" ]]; then
    tmux set-window-option -t "$wid" automatic-rename on 2>/dev/null || true
    tmux refresh-client -S 2>/dev/null || true
    return 0
  fi
  if [[ "$name" != "$cur_name" ]]; then
    tmux rename-window -t "$wid" "$name" 2>/dev/null || true
    tmux refresh-client -S 2>/dev/null || true
  fi
}

open_popup() {
  local mode="$1" client="${2:-}"

  local title inner_cmd
  if [[ "$mode" == "rename" ]]; then
    local info wid cur_name default_name
    info="$(client_query "$client" "#{window_id}${SEP}#{window_name}${SEP}#{b:pane_current_path}")"
    IFS="$SEP" read -r wid cur_name default_name <<< "$info"
    [[ -n "$wid" ]] || return 0
    title=" Rename Window "
    printf -v inner_cmd '%q run-rename %q %q %q' "$SCRIPT_PATH" "$wid" "$cur_name" "$default_name"
  else
    local info sid cur_path default_name
    info="$(client_query "$client" "#{session_id}${SEP}#{pane_current_path}${SEP}#{b:pane_current_path}")"
    IFS="$SEP" read -r sid cur_path default_name <<< "$info"
    title=" New Window "
    printf -v inner_cmd '%q run-new %q %q %q' "$SCRIPT_PATH" "$sid" "${cur_path:-$HOME}" "$default_name"
  fi

  local popup_args=(
    -x C -y C
    -w 50 -h 7
    -b rounded
    -T "#[align=centre,bold]${title}"
    -E
  )
  if [[ -n "$client" ]]; then
    tmux display-popup -c "$client" "${popup_args[@]}" "$inner_cmd"
  else
    tmux display-popup "${popup_args[@]}" "$inner_cmd"
  fi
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
    run_new "${1:-}" "${2:-$HOME}" "${3:-}"
    ;;
  run-rename)
    run_rename "${1:-}" "${2:-}" "${3:-}"
    ;;
  *)
    echo "Usage: $0 {new|rename|run-new|run-rename}" >&2
    exit 1
    ;;
esac
