#!/usr/bin/env bash
set -euo pipefail

export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

session_id="${1:-}"
cwd="${2:-$HOME}"

cmd=(tmux new-window -P -F '#{pane_id}' -c "$cwd")
if [[ -n "$session_id" ]]; then
  cmd+=(-t "${session_id}:")
fi

# Start claude inside an interactive login shell so PATH/env match a normal window,
# then drop into a shell when claude exits instead of closing the window.
pane_id="$("${cmd[@]}" 'zsh -ilc "claude; exec zsh -l"')"
[[ -n "$pane_id" ]] || exit 0

# Auto-confirm Claude's startup folder-trust prompt (e.g. in $HOME, where trust is
# never persisted). Exits immediately once Claude's main screen loads or the pane closes.
seen_prompt=0
sent_enter=0
for _ in $(seq 1 80); do
  out="$(tmux capture-pane -p -t "$pane_id" 2>/dev/null)" || exit 0

  if grep -q "Claude Code v" <<< "$out"; then
    exit 0
  fi

  if grep -q "Quick safety check:" <<< "$out" && \
     grep -qE "Yes, (I trust this folder|proceed)" <<< "$out"; then
    # Pause once after first seeing the dialog so early keystrokes aren't dropped,
    # then re-capture on the next tick in case the user already acted.
    if (( seen_prompt == 0 )); then
      seen_prompt=1
      sleep 0.4
      continue
    fi
    if grep -qE '❯[[:space:]]+No,' <<< "$out"; then
      tmux send-keys -t "$pane_id" Down
      sleep 0.1
      continue
    fi
    if grep -qE '❯[[:space:]]+Yes, (I trust this folder|proceed)' <<< "$out"; then
      tmux send-keys -t "$pane_id" Enter
      sent_enter=$((sent_enter + 1))
      if (( sent_enter >= 3 )); then
        exit 0
      fi
      sleep 0.5
      continue
    fi
  fi

  sleep 0.1
done
