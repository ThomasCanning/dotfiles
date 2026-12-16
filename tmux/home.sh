#!/usr/bin/env bash
set -euo pipefail

export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT_PATH="$SCRIPT_DIR/$(basename "${BASH_SOURCE[0]}")"
# shellcheck source=lib/floating.sh
source "$SCRIPT_DIR/lib/floating.sh"

# Popup registry: append an entry to add a new button to the Home launcher.
# Grid layout, popup size, keyboard navigation, hotkeys, and mouse hitboxes
# adapt automatically. Accent names map to THM_* tokens (lavender, peach,
# mauve, teal, blue, green, yellow, red, pink, sky, sapphire, flamingo).
# Optional icon_art provides a multi-line block-art icon (icon is the compact fallback).
# Optional shortcut displays the tmux keybinding under the card title.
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
    "shortcut": "C-Space s",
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
    "shortcut": "C-Space a",
    "accent": "peach",
    "cmd": ["{dir}/claude-inbox.sh", "open", "{client}"]
  },
  {
    "id": "processes",
    "icon": "›",
    "icon_art": [
      "▀▄     ",
      "  ▀▄   ",
      "▄▀ ▀▀▀▀"
    ],
    "title": "Processes",
    "shortcut": "C-Space t",
    "accent": "green",
    "cmd": ["{dir}/processes.sh", "open", "{client}"]
  },
  {
    "id": "neovim",
    "icon": "N",
    "icon_art": [
      "██▄  ██",
      "██▀▄ ██",
      "██  ▀██"
    ],
    "title": "Neovim",
    "shortcut": "C-Space v",
    "accent": "sky",
    "cmd": ["{dir}/home.sh", "open-nvim", "{client}"]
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
    "shortcut": "C-Space g",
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
    "shortcut": "C-Space /",
    "accent": "teal",
    "cmd": ["{dir}/cheatsheet.sh", "open", "{client}"]
  }
]
JSON

POPUPS_JSON="${HOME_POPUPS_JSON:-$DEFAULT_POPUPS_JSON}"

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

run_home() {
  local client="${1:-}" rezoom_pane="${2:-}"
  local choice_file
  choice_file="$(mktemp "${TMPDIR:-/tmp}/tmux-home-choice.XXXXXX")"
  trap 'rm -f "${choice_file:-}"' EXIT

  HOME_POPUPS_JSON="$POPUPS_JSON" HOME_THEME="${HOME_THEME:-}" \
    python3 "$SCRIPT_DIR/lib/home_tui.py" "$choice_file" || true

  local chosen_id=""
  if [[ -r "$choice_file" ]]; then
    chosen_id="$(tr -d '[:space:]' < "$choice_file")"
  fi
  rm -f "$choice_file"
  choice_file=""

  local post_cmd=""
  if [[ -n "$chosen_id" ]]; then
    if [[ -n "${TMUX:-}" ]]; then
      printf -v post_cmd '%q launch %q %q' "$SCRIPT_PATH" "$chosen_id" "$client"
    else
      printf '%s\n' "$chosen_id"
      return 0
    fi
  fi

  floating_self_close "$client" "$rezoom_pane" 0 "$post_cmd"
}

compute_popup_size() {
  local ww="$1" wh="$2"
  HOME_POPUPS_JSON="$POPUPS_JSON" python3 - "$ww" "$wh" <<'PY'
import json, math, os, sys

ww, wh = int(sys.argv[1]), int(sys.argv[2])
popups = json.loads(os.environ["HOME_POPUPS_JSON"])
n = max(1, len(popups))
card_h = 9 if any(p.get("shortcut") for p in popups) else 8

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
desired_h = rows * card_h + (rows - 1) * 1 + 6

max_w = max(1, min(ww - 2, (ww * 90) // 100 - 2))
max_h = max(1, min(wh - 2, (wh * 86) // 100 - 2))
print(f"{max(1, min(desired_w, max_w))}\x1f{max(1, min(desired_h, max_h))}")
PY
}

open_nvim() {
  local client="${1:-}"
  local info sid cwd
  info="$(client_query "$client" "#{session_id}${SEP}#{pane_current_path}")"
  IFS="$SEP" read -r sid cwd <<< "$info"
  local cmd=(tmux new-window -c "${cwd:-$HOME}")
  if [[ -n "$sid" ]]; then
    cmd+=(-t "${sid}:")
  fi
  "${cmd[@]}" 'zsh -ilc "nvim .; exec zsh -l"'
}

open_popup() {
  local client="${1:-}"
  local dims ww wh w h
  dims="$(client_query "$client" "#{window_width}${SEP}#{window_height}")"
  IFS="$SEP" read -r ww wh <<< "$dims"
  IFS="$SEP" read -r w h <<< "$(compute_popup_size "${ww:-100}" "${wh:-30}")"

  local run_cmd
  printf -v run_cmd '%q run %q {rezoom}' "$SCRIPT_PATH" "$client"
  floating_open \
    --kind home \
    --client "$client" \
    --width "$w" \
    --height "$h" \
    --fallback-title "  Home " \
    --cmd "$run_cmd"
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
  launch)
    launch_popup_id "${1:-}" "${2:-}"
    ;;
  open-nvim)
    open_nvim "${1:-}"
    ;;
  *)
    echo "Usage: $0 {open|toggle|run|launch|open-nvim}" >&2
    exit 1
    ;;
esac
