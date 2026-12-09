#!/usr/bin/env bash
set -euo pipefail

export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT_PATH="$SCRIPT_DIR/$(basename "${BASH_SOURCE[0]}")"
THEMES_DIR="$SCRIPT_DIR/themes"
STATE_FILE="${XDG_STATE_HOME:-$HOME/.local/state}/tmux-theme"
SEP=$'\x1f'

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

client_query() {
  local client="$1" fmt="$2"
  if [[ -n "$client" ]]; then
    tmux display-message -c "$client" -p "$fmt" 2>/dev/null || tmux display-message -p "$fmt" 2>/dev/null || true
  else
    tmux display-message -p "$fmt" 2>/dev/null || true
  fi
}

run_prompt() {
  local kind="$1" sname="$2" total_sessions="$3"
  load_active_theme

  python3 - "$kind" "$sname" "$total_sessions" "$THM_MANTLE" "$THM_FG" "$THM_RED" "$THM_OVERLAY_1" <<'PY'
import os, sys, termios, tty

kind, sname, total_s, bg_hex, fg_hex, red_hex, mut_hex = sys.argv[1:8]
total = int(total_s) if total_s.isdigit() else 1

def rgb(h, bg=False):
    h = h.lstrip("#")
    return f"\033[{48 if bg else 38};2;{int(h[0:2],16)};{int(h[2:4],16)};{int(h[4:6],16)}m"

BG = rgb(bg_hex, True)
FG = rgb(fg_hex)
RED = rgb(red_hex)
MUT = rgb(mut_hex)
BOLD = "\033[1m"
RESET = "\033[0m"

tty_fd = open("/dev/tty", "r+b", buffering=0)
fd = tty_fd.fileno()
old = termios.tcgetattr(fd)

cols = 52
try:
    cols = os.get_terminal_size(fd).columns
except OSError:
    pass

if total <= 1:
    prefix = "Last session "
    suffix = " (tmux will exit)"
else:
    prefix = f"Last {kind} in "
    suffix = ""

max_name = max(6, cols - 4 - len(prefix) - len(suffix) - 2)
disp_name = sname if len(sname) <= max_name else sname[: max_name - 1] + "…"

try:
    tty.setraw(fd)
    msg = (
        f"{BG}{FG}\033[2J\033[H\033[?25l"
        f"\033[2;1H  {FG}{prefix}{BOLD}{RED}'{disp_name}'{RESET}{BG}{MUT}{suffix}\033[K"
        f"\033[4;1H  {FG}Press {BOLD}{RED}y{RESET}{BG}{FG} to kill session · {MUT}any other key cancels\033[K"
    )
    tty_fd.write(msg.encode("utf-8"))
    ch = tty_fd.read(1)
    sys.exit(0 if ch in (b"y", b"Y") else 1)
finally:
    termios.tcsetattr(fd, termios.TCSADRAIN, old)
    tty_fd.write(f"\033[?25h{RESET}".encode("utf-8"))
    tty_fd.close()
PY
}

confirm_kill_session() {
  local kind="$1" client="${2:-}"

  local info sid sname
  info="$(client_query "$client" "#{session_id}${SEP}#{session_name}")"
  IFS="$SEP" read -r sid sname <<< "$info"
  [[ -n "$sid" ]] || return 0

  local total_sessions
  total_sessions="$(tmux list-sessions -F '#{session_id}' 2>/dev/null | wc -l | tr -d '[:space:]')"

  local inner_cmd
  printf -v inner_cmd '%q prompt %q %q %q' "$SCRIPT_PATH" "$kind" "$sname" "$total_sessions"

  local popup_args=(
    -x C -y C
    -w 54 -h 7
    -b rounded
    -T "#[align=centre,bold] Kill Session "
    -E
  )
  local rc=0
  if [[ -n "$client" ]]; then
    tmux display-popup -c "$client" "${popup_args[@]}" "$inner_cmd" || rc=$?
  else
    tmux display-popup "${popup_args[@]}" "$inner_cmd" || rc=$?
  fi
  (( rc == 0 )) || return 0

  # Re-check session count after confirmation and switch to the most recent other session first.
  total_sessions="$(tmux list-sessions -F '#{session_id}' 2>/dev/null | wc -l | tr -d '[:space:]')"
  if (( total_sessions > 1 )); then
    local other
    other="$(tmux list-sessions -F "#{session_activity} #{session_id}" 2>/dev/null | sort -rn | awk -v cur="$sid" '$2 != cur { print $2; exit }' || true)"
    if [[ -n "$other" ]]; then
      if [[ -n "$client" ]]; then
        tmux switch-client -c "$client" -t "$other" \; kill-session -t "$sid" 2>/dev/null || true
      else
        tmux switch-client -t "$other" \; kill-session -t "$sid" 2>/dev/null || true
      fi
      return 0
    fi
  fi
  tmux kill-session -t "$sid" 2>/dev/null || true
}

cmd="${1:-}"
shift || true

case "$cmd" in
  pane)
    confirm_kill_session pane "${1:-}"
    ;;
  window)
    confirm_kill_session window "${1:-}"
    ;;
  prompt)
    run_prompt "${1:-pane}" "${2:-}" "${3:-1}"
    ;;
  *)
    echo "Usage: $0 {pane|window|prompt}" >&2
    exit 1
    ;;
esac
