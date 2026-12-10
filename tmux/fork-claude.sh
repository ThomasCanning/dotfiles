#!/usr/bin/env bash
set -euo pipefail

export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "$SCRIPT_DIR/lib/common.sh"

notify_client() {
  local client="$1" msg="$2"
  if [[ -n "$client" ]]; then
    tmux display-message -c "$client" -- "$msg" 2>/dev/null || true
  else
    tmux display-message -- "$msg" 2>/dev/null || true
  fi
}

# Fallback lookup in ~/.claude/sessions/*.json when pane options aren't populated yet
# (e.g. a Claude pane started before the SessionStart hook was installed).
lookup_session_file() {
  local target_pane="$1" target_ppid="$2"
  python3 - "$target_pane" "$target_ppid" <<'PY'
import glob, json, os, subprocess, sys

target_pane = sys.argv[1]
target_ppid = int(sys.argv[2]) if sys.argv[2].isdigit() else 0
sess_dir = os.path.expanduser("~/.claude/sessions")
if not os.path.isdir(sess_dir):
    sys.exit(0)

ppid_map = None

def is_descendant(pid, ancestor):
    global ppid_map
    if ancestor <= 0 or pid <= 0:
        return False
    if ppid_map is None:
        ppid_map = {}
        try:
            out = subprocess.check_output(["ps", "-eo", "pid=,ppid="], text=True)
            for line in out.splitlines():
                parts = line.split()
                if len(parts) == 2 and parts[0].isdigit() and parts[1].isdigit():
                    ppid_map[int(parts[0])] = int(parts[1])
        except Exception:
            pass
    cur = pid
    seen = set()
    while cur > 1 and cur not in seen:
        if cur == ancestor:
            return True
        seen.add(cur)
        cur = ppid_map.get(cur, 0)
    return False

best = None
suffix = "." + target_pane if target_pane else ""
for path in glob.glob(os.path.join(sess_dir, "*.json")):
    try:
        with open(path, "r", encoding="utf-8") as fh:
            data = json.load(fh)
    except Exception:
        continue
    pid = data.get("pid")
    sid = data.get("sessionId")
    if not isinstance(pid, int) or not isinstance(sid, str) or not sid:
        continue
    try:
        os.kill(pid, 0)
    except OSError:
        continue
    tmux_ref = data.get("tmux") or ""
    matched = bool(suffix and isinstance(tmux_ref, str) and tmux_ref.endswith(suffix))
    if not matched and target_ppid:
        matched = is_descendant(pid, target_ppid)
    if not matched:
        continue
    score = (
        1 if data.get("kind") == "interactive" else 0,
        data.get("updatedAt") or 0,
        data.get("startedAt") or 0,
    )
    if best is None or score > best[0]:
        cwd = data.get("cwd") if isinstance(data.get("cwd"), str) else ""
        best = (score, sid, cwd)

if best is not None:
    print(f"{best[1]}\x1f{best[2]}")
PY
}

resolve_pane_id() {
  local client="${1:-}" explicit_pane="${2:-}"
  if [[ -n "$explicit_pane" ]]; then
    printf '%s' "$explicit_pane"
    return
  fi

  local pane_id
  pane_id="$(client_query "$client" '#{?#{pane_floating_flag},#{@floating_origin_pane},#{pane_id}}')"
  if [[ -z "$pane_id" ]]; then
    local wid=""
    if [[ -n "$client" ]]; then
      wid="$(client_query "$client" '#{window_id}')"
    fi
    if [[ -n "$wid" ]]; then
      pane_id="$(tmux list-panes -t "$wid" -F '#{pane_floating_flag} #{pane_id}' 2>/dev/null | awk '$1 == 0 { print $2; exit }')"
    else
      pane_id="$(tmux list-panes -F '#{pane_floating_flag} #{pane_id}' 2>/dev/null | awk '$1 == 0 { print $2; exit }')"
    fi
  fi
  printf '%s' "$pane_id"
}

resolve_claude_info() {
  local pane_id="$1"
  local info
  info="$(tmux display-message -t "$pane_id" -p \
    "#{session_id}${SEP}#{pane_pid}${SEP}#{pane_current_command}${SEP}#{pane_current_path}${SEP}#{@claude_state}${SEP}#{@claude_session_id}${SEP}#{@claude_cwd}" \
    2>/dev/null || true)"
  [[ -n "$info" ]] || return 1

  local tmux_sid pane_pid pane_cmd pane_path claude_state hook_sid hook_cwd
  IFS="$SEP" read -r tmux_sid pane_pid pane_cmd pane_path claude_state hook_sid hook_cwd <<< "$info"

  local cmd_is_claude=0
  if [[ "$pane_cmd" == "claude" || "$pane_cmd" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    cmd_is_claude=1
  fi

  local file_meta="" file_sid="" file_cwd=""
  if (( cmd_is_claude == 0 )) || [[ -z "$hook_sid" || -z "$hook_cwd" ]]; then
    file_meta="$(lookup_session_file "$pane_id" "$pane_pid")"
    if [[ -n "$file_meta" ]]; then
      IFS="$SEP" read -r file_sid file_cwd <<< "$file_meta"
    fi
  fi

  if (( cmd_is_claude == 0 )) && [[ -z "$file_sid" ]]; then
    return 2
  fi

  local sid="${hook_sid:-$file_sid}"
  if [[ -z "$sid" || ! "$sid" =~ ^[A-Za-z0-9._-]+$ ]]; then
    return 3
  fi

  local cwd=""
  if [[ -n "$hook_cwd" && -d "$hook_cwd" ]]; then
    cwd="$hook_cwd"
  elif [[ -n "$file_cwd" && -d "$file_cwd" ]]; then
    cwd="$file_cwd"
  elif [[ -n "$pane_path" && -d "$pane_path" ]]; then
    cwd="$pane_path"
  else
    cwd="$HOME"
  fi

  printf '%s%s%s%s%s%s%s\n' "$tmux_sid" "$SEP" "$sid" "$SEP" "$cwd" "$SEP" "$claude_state"
}

# Auto-confirm Claude's startup folder-trust prompt (e.g. in $HOME, where trust is
# never persisted). Exits immediately once Claude's UI loads or the pane closes.
confirm_trust_prompt() {
  local new_pane="$1"
  local seen_prompt=0 sent_enter=0 out
  for _ in $(seq 1 80); do
    out="$(tmux capture-pane -p -t "$new_pane" 2>/dev/null)" || return 0

    if grep -qE 'Claude Code v|\? for shortcuts' <<< "$out"; then
      return 0
    fi

    if grep -q "Quick safety check:" <<< "$out" && \
       grep -qE "Yes, (I trust this folder|proceed)" <<< "$out"; then
      if (( seen_prompt == 0 )); then
        seen_prompt=1
        sleep 0.4
        continue
      fi
      if grep -qE '❯[[:space:]]+No,' <<< "$out"; then
        tmux send-keys -t "$new_pane" Down
        sleep 0.1
        continue
      fi
      if grep -qE '❯[[:space:]]+Yes, (I trust this folder|proceed)' <<< "$out"; then
        tmux send-keys -t "$new_pane" Enter
        sent_enter=$((sent_enter + 1))
        if (( sent_enter >= 3 )); then
          return 0
        fi
        sleep 0.5
        continue
      fi
    fi

    sleep 0.1
  done
}

fork_into() {
  local mode="$1" client="${2:-}" explicit_pane="${3:-}"
  local pane_id
  pane_id="$(resolve_pane_id "$client" "$explicit_pane")"
  if [[ -z "$pane_id" ]]; then
    notify_client "$client" "Could not determine active tmux pane"
    return 0
  fi

  local resolved="" rc=0
  resolved="$(resolve_claude_info "$pane_id")" || rc=$?
  case "$rc" in
    0) ;;
    2)
      notify_client "$client" "Not a Claude Code pane"
      return 0
      ;;
    3)
      notify_client "$client" "Could not find Claude session ID for this pane"
      return 0
      ;;
    *)
      notify_client "$client" "Could not inspect active tmux pane"
      return 0
      ;;
  esac

  local tmux_sid claude_sid cwd claude_state
  IFS="$SEP" read -r tmux_sid claude_sid cwd claude_state <<< "$resolved"

  local -a cmd
  if [[ "$mode" == "split" ]]; then
    cmd=(tmux split-window -h -P -F '#{pane_id}' -t "$pane_id" -c "$cwd")
  else
    cmd=(tmux new-window -P -F '#{pane_id}' -c "$cwd")
    if [[ -n "$tmux_sid" ]]; then
      cmd+=(-t "${tmux_sid}:")
    fi
  fi

  # Start the forked session inside an interactive login shell so PATH/env match a
  # normal pane, then drop into a shell when Claude exits instead of closing it.
  local new_pane=""
  new_pane="$("${cmd[@]}" -- zsh -ilc 'claude --resume "$1" --fork-session; exec zsh -l' _ "$claude_sid")"
  [[ -n "$new_pane" ]] || return 0

  if [[ "$claude_state" == "running" ]]; then
    notify_client "$client" "Forked Claude conversation (in-flight turn may not be included)"
  fi

  confirm_trust_prompt "$new_pane"
}

cmd="${1:-split}"
shift || true

case "$cmd" in
  split|window)
    fork_into "$cmd" "${1:-}" "${2:-}"
    ;;
  resolve)
    pane_id="$(resolve_pane_id "${1:-}" "${2:-}")"
    [[ -n "$pane_id" ]] || { echo "no pane" >&2; exit 1; }
    resolve_claude_info "$pane_id"
    ;;
  *)
    echo "Usage: $0 {split|window|resolve} [client_tty] [pane_id]" >&2
    exit 1
    ;;
esac
