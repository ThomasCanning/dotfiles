#!/usr/bin/env bash
set -euo pipefail

export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT_PATH="$SCRIPT_DIR/$(basename "${BASH_SOURCE[0]}")"
THEMES_DIR="$SCRIPT_DIR/themes"
STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}"
STATE_FILE="$STATE_DIR/tmux-theme"
COLLAPSED_FILE="$STATE_DIR/tmux-session-folders-collapsed"

SEP=$'\x1f'

is_folder_collapsed() {
  local folder="$1"
  [[ -n "$folder" && -r "$COLLAPSED_FILE" ]] && grep -Fxq -- "$folder" "$COLLAPSED_FILE"
}

set_folder_collapsed() {
  local folder="$1" collapsed="$2"
  [[ -n "$folder" ]] || return 0
  if [[ "$collapsed" == "1" ]]; then
    mkdir -p "$STATE_DIR"
    if ! is_folder_collapsed "$folder"; then
      printf '%s\n' "$folder" >> "$COLLAPSED_FILE"
    fi
    return 0
  fi
  [[ -r "$COLLAPSED_FILE" ]] || return 0
  local tmp
  tmp="$(mktemp "$STATE_DIR/.tmux-folders.XXXXXX")"
  grep -Fxv -- "$folder" "$COLLAPSED_FILE" > "$tmp" || true
  mv -f "$tmp" "$COLLAPSED_FILE"
}

rename_collapsed_folder() {
  local old_name="$1" new_name="$2"
  [[ -n "$old_name" && -n "$new_name" && -r "$COLLAPSED_FILE" ]] || return 0
  local tmp line updated changed=0
  tmp="$(mktemp "$STATE_DIR/.tmux-folders.XXXXXX")"
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ -n "$line" ]] || continue
    if [[ "$line" == "$old_name" ]]; then
      updated="$new_name"
      changed=1
    elif [[ "$line" == "${old_name}/"* ]]; then
      updated="${new_name}/${line#"${old_name}/"}"
      changed=1
    else
      updated="$line"
    fi
    if ! grep -Fxq -- "$updated" "$tmp" 2>/dev/null; then
      printf '%s\n' "$updated" >> "$tmp"
    fi
  done < "$COLLAPSED_FILE"
  if (( changed == 1 )); then
    mv -f "$tmp" "$COLLAPSED_FILE"
  else
    rm -f "$tmp"
  fi
}

remove_collapsed_folder_tree() {
  local folder="$1"
  [[ -n "$folder" && -r "$COLLAPSED_FILE" ]] || return 0
  local tmp line
  tmp="$(mktemp "$STATE_DIR/.tmux-folders.XXXXXX")"
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ -n "$line" ]] || continue
    if [[ "$line" == "$folder" || "$line" == "${folder}/"* ]]; then
      continue
    fi
    printf '%s\n' "$line" >> "$tmp"
  done < "$COLLAPSED_FILE"
  mv -f "$tmp" "$COLLAPSED_FILE"
}

uncollapse_ancestors() {
  local name="$1"
  while [[ "$name" == */* ]]; do
    name="${name%/*}"
    set_folder_collapsed "$name" 0
  done
}

count_slashes() {
  local s="$1" n=0
  while [[ "$s" == */* ]]; do
    n=$((n + 1))
    s="${s#*/}"
  done
  printf '%d' "$n"
}

is_folder_effectively_collapsed() {
  local expanded_file="$1" folder="$2"
  is_folder_collapsed "$folder" || return 1
  if [[ -n "$expanded_file" && -r "${expanded_file}.uncollapsed" ]] && grep -Fxq -- "$folder" "${expanded_file}.uncollapsed"; then
    return 1
  fi
  return 0
}

remove_temp_uncollapsed() {
  local expanded_file="$1" folder="$2"
  [[ -n "$expanded_file" && -r "${expanded_file}.uncollapsed" ]] || return 0
  local tmp="${expanded_file}.uncollapsed.tmp"
  grep -Fxv -- "$folder" "${expanded_file}.uncollapsed" > "$tmp" || true
  mv -f "$tmp" "${expanded_file}.uncollapsed"
}

is_session_expanded() {
  local expanded_file="$1" sid="$2"
  [[ -n "$sid" && -r "$expanded_file" ]] && grep -Fxq -- "$sid" "$expanded_file"
}

set_session_expanded() {
  local expanded_file="$1" sid="$2" expanded="$3"
  [[ -n "$sid" && -n "$expanded_file" ]] || return 0
  if [[ "$expanded" == "1" ]]; then
    if ! is_session_expanded "$expanded_file" "$sid"; then
      printf '%s\n' "$sid" >> "$expanded_file"
    fi
    return 0
  fi
  [[ -r "$expanded_file" ]] || return 0
  local tmp="${expanded_file}.tmp"
  grep -Fxv -- "$sid" "$expanded_file" > "$tmp" || true
  mv -f "$tmp" "$expanded_file"
}

# Enforce 1 to 3 nesting levels (session, folder/session, or folder/sub/session).
# Prints reason and returns 1 if invalid.
validate_session_name() {
  local name="$1"
  if [[ "$name" == /* ]]; then
    printf "Name cannot start with '/' (Esc to cancel)"
    return 1
  fi
  if [[ "$name" == */ ]]; then
    printf "Enter a session name after '%s' (Esc to cancel)" "$name"
    return 1
  fi
  if [[ "$name" == */* ]]; then
    local slashes
    slashes="$(count_slashes "$name")"
    if (( slashes > 2 )); then
      printf "At most 2 '/' allowed (max 3 levels) — Esc to cancel"
      return 1
    fi
    local rest="$name" seg trimmed
    while [[ "$rest" == */* ]]; do
      seg="${rest%%/*}"
      rest="${rest#*/}"
      trimmed="$(printf '%s' "$seg" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
      if [[ -z "$trimmed" ]]; then
        printf "Empty folder or session segment not allowed (Esc to cancel)"
        return 1
      fi
    done
    trimmed="$(printf '%s' "$rest" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
    if [[ -z "$trimmed" ]]; then
      printf "Empty folder or session segment not allowed (Esc to cancel)"
      return 1
    fi
  fi
  return 0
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

  local h="${THM_MANTLE#\#}"
  local r=$((16#${h:0:2})) g=$((16#${h:2:2})) b=$((16#${h:4:2}))
  local lum=$(( (r * 299 + g * 587 + b * 114) / 1000 ))
  if (( lum > 128 )); then
    BASE_SCHEME="light"
  else
    BASE_SCHEME="dark"
  fi

  C_RESET=$'\033[0m'
  C_BOLD=$'\033[1m'
  C_FG="$(fg_hex "$THM_FG")"
  C_LAVENDER="$(fg_hex "$THM_LAVENDER")"
  C_SUBTEXT="$(fg_hex "$THM_SUBTEXT_0")"
  C_OVERLAY="$(fg_hex "$THM_OVERLAY_1")"
  C_SURFACE1="$(fg_hex "$THM_SURFACE_1")"
  C_RED="$(fg_hex "$THM_RED")"
  C_YELLOW="$(fg_hex "$THM_YELLOW")"
  C_GREEN="$(fg_hex "$THM_GREEN")"
  C_BLUE="$(fg_hex "$THM_BLUE")"
  C_BG_MANTLE="$(bg_hex "$THM_MANTLE")"
}

fg_hex() {
  local h="${1#\#}"
  printf '\033[38;2;%d;%d;%dm' "0x${h:0:2}" "0x${h:2:2}" "0x${h:4:2}"
}

bg_hex() {
  local h="${1#\#}"
  printf '\033[48;2;%d;%d;%dm' "0x${h:0:2}" "0x${h:2:2}" "0x${h:4:2}"
}

claude_badge() {
  local states="$1"
  if [[ "$states" == *"waiting"* ]]; then
    printf '%s%s!%s' "$C_BOLD" "$C_RED" "$C_RESET"
  elif [[ "$states" == *"running"* ]]; then
    printf '%s⟳%s' "$C_YELLOW" "$C_RESET"
  elif [[ "$states" == *"done"* ]]; then
    printf '%s✓%s' "$C_GREEN" "$C_RESET"
  fi
}

claude_pill() {
  local states="$1"
  if [[ "$states" == *"waiting"* ]]; then
    printf '%s%s! waiting%s' "$C_BOLD" "$C_RED" "$C_RESET"
  elif [[ "$states" == *"running"* ]]; then
    printf '%s⟳ running%s' "$C_YELLOW" "$C_RESET"
  elif [[ "$states" == *"done"* ]]; then
    printf '%s✓ done%s' "$C_GREEN" "$C_RESET"
  fi
}

shorten_path() {
  local p="$1" max="$2"
  if [[ "$p" == "$HOME" ]]; then
    p="~"
  elif [[ "$p" == "$HOME/"* ]]; then
    p="~/${p#$HOME/}"
  fi
  if (( ${#p} <= max )); then
    printf '%s' "$p"
    return
  fi
  if (( max <= 3 )); then
    printf '%s' "${p:0:$max}"
    return
  fi
  # Prefer keeping whole trailing path segments (…/parent/leaf) when they fit.
  local tail="" rest="$p" seg candidate
  while [[ "$rest" == */* ]]; do
    seg="${rest##*/}"
    rest="${rest%/*}"
    if [[ -n "$tail" ]]; then
      candidate="${seg}/${tail}"
    else
      candidate="$seg"
    fi
    if (( ${#candidate} + 2 <= max )); then
      tail="$candidate"
    else
      break
    fi
  done
  if [[ -n "$tail" ]]; then
    printf '…/%s' "$tail"
    return
  fi
  local leaf="${p##*/}"
  printf '…/%s…' "${leaf:0:$((max - 3))}"
}

truncate_str() {
  local s="$1" max="$2"
  if (( ${#s} <= max )); then
    printf '%s' "$s"
  elif (( max <= 1 )); then
    printf '%s' "${s:0:$max}"
  else
    printf '%s…' "${s:0:$((max - 1))}"
  fi
}

relative_time() {
  local ts="${1:-0}"
  if [[ -z "$ts" || "$ts" == "0" ]]; then
    printf 'unknown'
    return
  fi
  local now diff
  now="$(date +%s)"
  diff=$((now - ts))
  if (( diff < 60 )); then
    printf 'just now'
  elif (( diff < 3600 )); then
    printf '%dm ago' $((diff / 60))
  elif (( diff < 86400 )); then
    printf '%dh ago' $((diff / 3600))
  elif (( diff < 604800 )); then
    printf '%dd ago' $((diff / 86400))
  else
    printf '%dw ago' $((diff / 604800))
  fi
}

relative_time_short() {
  local ts="${1:-0}" now="$2"
  if [[ -z "$ts" || "$ts" == "0" ]]; then
    printf '-'
    return
  fi
  local diff=$((now - ts))
  if (( diff <= 0 )); then
    printf 'now'
  elif (( diff < 60 )); then
    printf '%ds' "$diff"
  elif (( diff < 3600 )); then
    printf '%dm' $((diff / 60))
  elif (( diff < 86400 )); then
    printf '%dh' $((diff / 3600))
  elif (( diff < 604800 )); then
    printf '%dd' $((diff / 86400))
  else
    printf '%dw' $((diff / 604800))
  fi
}

make_rule() {
  local width="$1"
  local rule=""
  local chunk="────────────────────────────────────────"
  while (( ${#rule} < width )); do
    rule="${rule}${chunk}"
  done
  printf '%s' "${rule:0:$width}"
}

client_query() {
  local client="$1" fmt="$2"
  if [[ -n "$client" ]]; then
    tmux display-message -c "$client" -p "$fmt" 2>/dev/null || tmux display-message -p "$fmt" 2>/dev/null || true
  else
    tmux display-message -p "$fmt" 2>/dev/null || true
  fi
}

header_text() {
  printf '%s%sSessions%s  %s·  / search%s' \
    "$C_BOLD" "$C_LAVENDER" "$C_RESET" \
    "$C_OVERLAY" "$C_RESET"
}

footer_text() {
  local search="${1:-0}"
  if [[ "$search" == "1" ]]; then
    printf '%s⏎%s switch   %sesc%s browse\n%s^n%s new     %s^r%s rename  %s^x%s kill' \
      "$C_LAVENDER" "$C_SUBTEXT" \
      "$C_LAVENDER" "$C_SUBTEXT" \
      "$C_LAVENDER" "$C_SUBTEXT" \
      "$C_LAVENDER" "$C_SUBTEXT" \
      "$C_LAVENDER" "$C_SUBTEXT"
    return
  fi
  printf '%sj/k%s move  %sh/l%s fold   %stab%s all   %s/%s find\n%s^n%s new    %s^r%s rename  %s^x%s kill   %sq%s quit' \
    "$C_LAVENDER" "$C_SUBTEXT" \
    "$C_LAVENDER" "$C_SUBTEXT" \
    "$C_LAVENDER" "$C_SUBTEXT" \
    "$C_LAVENDER" "$C_SUBTEXT" \
    "$C_LAVENDER" "$C_SUBTEXT" \
    "$C_LAVENDER" "$C_SUBTEXT" \
    "$C_LAVENDER" "$C_SUBTEXT" \
    "$C_LAVENDER" "$C_SUBTEXT"
}

list_items() {
  local client="$1" expanded_file="$2" search="${3:-0}"
  load_active_theme

  local cur_sid cur_wid
  cur_sid="$(client_query "$client" '#{session_id}')"
  cur_wid="$(client_query "$client" '#{window_id}')"

  local raw_sessions raw_windows=""
  raw_sessions="$(tmux list-sessions -F "#{session_activity}${SEP}#{session_id}${SEP}#{session_name}${SEP}#{session_attached}${SEP}#{W:#{P:#{@claude_state} }}" 2>/dev/null || true)"
  [[ -n "$raw_sessions" ]] || return

  # Only query all windows when searching or when at least one session is expanded.
  if [[ "$search" == "1" || ( -n "$expanded_file" && -s "$expanded_file" ) ]]; then
    raw_windows="$(tmux list-windows -a -F "#{session_id}${SEP}#{window_id}${SEP}#{window_index}${SEP}#{window_name}${SEP}#{window_active}${SEP}#{P:#{@claude_state} }" 2>/dev/null || true)"
  fi

  local inner_cols="${FZF_COLUMNS:-}"
  if [[ -z "$inner_cols" ]]; then
    local tty_cols=""
    tty_cols="$(stty size </dev/tty 2>/dev/null | awk '{print $2}' || true)"
    if [[ -z "$tty_cols" && -n "${TMUX_PANE:-}" ]]; then
      tty_cols="$(tmux display-message -t "$TMUX_PANE" -p '#{pane_width}' 2>/dev/null || true)"
    fi
    if [[ -n "$tty_cols" && "$tty_cols" -gt 2 ]]; then
      inner_cols=$((tty_cols - 2))
    fi
  fi
  # Match fzf's 42% left pane (opposite right:58%:border-line) minus pointer, gutter, and scrollbar.
  local list_w=44
  if [[ -n "$inner_cols" && "$inner_cols" -gt 10 ]]; then
    list_w=$(( (inner_cols * 42) / 100 - 4 ))
    if (( list_w < 24 )); then list_w=24; fi
  fi

  RAW_SESSIONS="$raw_sessions" RAW_WINDOWS="$raw_windows" python3 - \
      "$cur_sid" "$cur_wid" "$search" "$COLLAPSED_FILE" "$expanded_file" "$list_w" \
      "$C_RESET" "$C_BOLD" "$C_FG" "$C_LAVENDER" "$C_SUBTEXT" "$C_OVERLAY" \
      "$C_RED" "$C_YELLOW" "$C_GREEN" "$C_BLUE" <<'PY'
import os, sys, time

(
    cur_sid, cur_wid, search_mode, collapsed_path, expanded_path, list_w_s,
    C_RESET, C_BOLD, C_FG, C_LAVENDER, C_SUBTEXT, C_OVERLAY,
    C_RED, C_YELLOW, C_GREEN, C_BLUE,
) = sys.argv[1:17]

try:
    list_w = max(24, int(list_w_s))
except ValueError:
    list_w = 44

SEP = "\x1f"
now = int(time.time())

sessions = []
for raw in os.environ.get("RAW_SESSIONS", "").splitlines():
    line = raw.rstrip("\n")
    if not line:
        continue
    parts = line.split(SEP)
    if len(parts) < 5:
        parts.extend([""] * (5 - len(parts)))
    act_s, sid, sname, att_s, states = parts[:5]
    if not sid:
        continue
    try:
        act = int(act_s)
    except ValueError:
        act = 0
    try:
        attached = int(att_s)
    except ValueError:
        attached = 0
    sessions.append({
        "act": act,
        "sid": sid,
        "sname": sname,
        "attached": attached,
        "states": states,
    })

if not sessions:
    sys.exit(0)

win_map = {}
for raw in os.environ.get("RAW_WINDOWS", "").splitlines():
    line = raw.rstrip("\n")
    if not line:
        continue
    parts = line.split(SEP)
    if len(parts) < 6:
        parts.extend([""] * (6 - len(parts)))
    sid, wid, widx_s, wname, wact_s, wstates = parts[:6]
    if not sid or not wid:
        continue
    try:
        widx = int(widx_s)
    except ValueError:
        widx = 0
    win_map.setdefault(sid, []).append({
        "wid": wid,
        "widx": widx,
        "wname": wname,
        "wact": wact_s == "1",
        "states": wstates,
    })
for wlist in win_map.values():
    wlist.sort(key=lambda w: (w["widx"], w["wid"]))

def load_set(path):
    res = set()
    if path and os.path.isfile(path):
        try:
            with open(path, "r", encoding="utf-8") as fh:
                for ln in fh:
                    val = ln.rstrip("\n")
                    if val:
                        res.add(val)
        except OSError:
            pass
    return res

collapsed_folders = load_set(collapsed_path)
temp_uncollapsed = load_set(f"{expanded_path}.uncollapsed" if expanded_path else "")
expanded_sessions = load_set(expanded_path)

def trunc(s, max_len):
    if len(s) <= max_len:
        return s
    if max_len <= 1:
        return s[:max_len]
    return s[: max_len - 1] + "…"

def rel_short(ts):
    if ts <= 0:
        return "-"
    diff = now - ts
    if diff <= 0:
        return "now"
    if diff < 60:
        return f"{diff}s"
    if diff < 3600:
        return f"{diff // 60}m"
    if diff < 86400:
        return f"{diff // 3600}h"
    if diff < 604800:
        return f"{diff // 86400}d"
    return f"{diff // 604800}w"

def badge(states):
    if "waiting" in states:
        return f"{C_BOLD}{C_RED}!{C_RESET}"
    if "running" in states:
        return f"{C_YELLOW}⟳{C_RESET}"
    if "done" in states:
        return f"{C_GREEN}✓{C_RESET}"
    return ""

def session_dot(s):
    if s["sid"] == cur_sid:
        return f"{C_LAVENDER}● {C_RESET}"
    if s["attached"] > 0:
        return f"{C_BLUE}○ {C_RESET}"
    return "  "

def session_age(s):
    if s["sid"] == cur_sid or s["attached"] > 0:
        return "now"
    return rel_short(s["act"])

has_badge = any(badge(s["states"]) for s in sessions) or any(
    badge(w["states"]) for wlist in win_map.values() for w in wlist
)
badge_reserve = 3 if has_badge else 0
col_w = max(12, list_w - 7 - badge_reserve)

if search_mode == "1":
    sessions.sort(key=lambda s: (0 if s["sid"] == cur_sid else 1, -s["act"], s["sname"].lower(), s["sname"]))
    for s in sessions:
        dot = session_dot(s)
        disp = trunc(s["sname"], col_w)
        if "/" in disp:
            pf, pl = disp.rsplit("/", 1)
            if s["sid"] == cur_sid:
                name_col = f"{C_SUBTEXT}{pf}/{C_BOLD}{C_LAVENDER}{pl}{C_RESET}"
            else:
                name_col = f"{C_SUBTEXT}{pf}/{C_FG}{pl}{C_RESET}"
        else:
            if s["sid"] == cur_sid:
                name_col = f"{C_BOLD}{C_LAVENDER}{disp}{C_RESET}"
            else:
                name_col = f"{C_FG}{disp}{C_RESET}"
        spaces = " " * max(2, col_w - len(disp) + 2)
        age_str = f"{session_age(s):>3}"
        b = badge(s["states"])
        b_str = f"  {b}" if b else ""
        print(f"session\t{s['sid']}\t{s['sname']}\t{dot}{name_col}{spaces}{C_OVERLAY}{age_str}{C_RESET}{b_str}")

        for w in win_map.get(s["sid"], []):
            wdot = f"{C_LAVENDER}● {C_RESET}" if w["wid"] == cur_wid else "  "
            wb = badge(w["states"])
            avail = (col_w + 3) if wb else (list_w - 4)
            loc = f"{s['sname']}:{w['widx']}"
            max_loc = max(10, min(len(loc), avail - 6))
            disp_loc = trunc(loc, max_loc)
            if ":" in disp_loc:
                p_sess, p_idx = disp_loc.rsplit(":", 1)
                if "/" in p_sess:
                    pf, pl = p_sess.rsplit("/", 1)
                    loc_col = f"{C_OVERLAY}{pf}/{C_SUBTEXT}{pl}{C_OVERLAY}:{p_idx}{C_RESET}"
                else:
                    loc_col = f"{C_SUBTEXT}{p_sess}{C_OVERLAY}:{p_idx}{C_RESET}"
            else:
                loc_col = f"{C_SUBTEXT}{disp_loc}{C_RESET}"
            max_wn = max(4, avail - len(disp_loc) - 2)
            disp_wn = trunc(w["wname"], max_wn)
            if w["wid"] == cur_wid:
                wn_col = f"{C_BOLD}{C_LAVENDER}{disp_wn}{C_RESET}"
            else:
                wn_col = f"{C_FG}{disp_wn}{C_RESET}"
            if wb:
                vis_len = 2 + len(disp_loc) + 2 + len(disp_wn)
                pad = " " * max(2, (col_w + 5) - vis_len + 2)
                wb_str = f"{pad}{wb}"
            else:
                wb_str = ""
            print(f"window\t{s['sid']}:{w['wid']}\t{s['sname']}\t{wdot}  {loc_col}  {wn_col}{wb_str}")
    sys.exit(0)

# Browse mode: recursive folder -> session -> expanded windows tree
def make_folder(path, label):
    return {
        "path": path,
        "label": label,
        "sessions": [],
        "folders": {},
    }

root = make_folder("", "")
for s in sessions:
    parts = s["sname"].split("/")
    node = root
    prefix = ""
    for seg in parts[:-1]:
        prefix = f"{prefix}/{seg}" if prefix else seg
        if seg not in node["folders"]:
            node["folders"][seg] = make_folder(prefix, seg)
        node = node["folders"][seg]
    node["sessions"].append((parts[-1], s))

def finalize_folder(node):
    entries = []
    has_cur = False
    has_att = False
    max_act = 0
    total_sessions = 0
    state_parts = []

    for leaf, s in node["sessions"]:
        is_cur = s["sid"] == cur_sid
        prio = 0 if is_cur else 1
        entries.append((prio, -s["act"], 0, leaf.lower(), leaf, "session", (leaf, s)))
        if is_cur:
            has_cur = True
        if s["attached"] > 0:
            has_att = True
        if s["act"] > max_act:
            max_act = s["act"]
        total_sessions += 1
        if s["states"]:
            state_parts.append(s["states"])

    for child in node["folders"].values():
        finalize_folder(child)
        prio = 0 if child["has_cur"] else 1
        entries.append((prio, -child["max_act"], 1, child["label"].lower(), child["label"], "folder", child))
        if child["has_cur"]:
            has_cur = True
        if child["has_att"]:
            has_att = True
        if child["max_act"] > max_act:
            max_act = child["max_act"]
        total_sessions += child["total_sessions"]
        if child["states"]:
            state_parts.append(child["states"])

    entries.sort(key=lambda e: e[:5])
    node["entries"] = entries
    node["has_cur"] = has_cur
    node["has_att"] = has_att
    node["max_act"] = max_act
    node["total_sessions"] = total_sessions
    node["states"] = " ".join(state_parts)
    path = node["path"]
    node["collapsed"] = bool(path) and (path in collapsed_folders and path not in temp_uncollapsed)

finalize_folder(root)

def emit_windows(sid, sname, tree_prefix):
    wins = win_map.get(sid, [])
    if not wins:
        return
    last_w = len(wins) - 1
    win_badge_budget = col_w + 5
    win_full_budget = list_w - 2
    for wi, w in enumerate(wins):
        w_branch = "└ " if wi == last_w else "├ "
        full_prefix = f"{tree_prefix}{w_branch}"
        idx_prefix = f"{w['widx']} "
        wdot = f"{C_LAVENDER}● {C_RESET}" if w["wid"] == cur_wid else "  "
        wb = badge(w["states"])
        budget = win_badge_budget if wb else win_full_budget
        max_wn = max(1, budget - len(full_prefix) - len(idx_prefix))
        disp_wn = trunc(w["wname"], max_wn)
        vis_len = len(full_prefix) + len(idx_prefix) + len(disp_wn)
        if w["wid"] == cur_wid:
            wn_col = f"{C_BOLD}{C_LAVENDER}{disp_wn}{C_RESET}"
        elif w["wact"]:
            wn_col = f"{C_FG}{disp_wn}{C_RESET}"
        else:
            wn_col = f"{C_SUBTEXT}{disp_wn}{C_RESET}"
        if wb:
            pad = " " * max(2, win_badge_budget - vis_len + 2)
            wb_part = f"{pad}{wb}"
        else:
            wb_part = ""
        print(f"window\t{sid}:{w['wid']}\t{sname}\t{wdot}{C_OVERLAY}{full_prefix}{idx_prefix}{C_RESET}{wn_col}{wb_part}")

def emit_entries(entries, depth, cont_prefix):
    last_idx = len(entries) - 1
    for idx, entry in enumerate(entries):
        is_last = idx == last_idx
        if depth == 0:
            full_prefix = ""
            child_cont = ""
        else:
            branch = "└ " if is_last else "├ "
            full_prefix = f"{cont_prefix}{branch}"
            child_cont = f"{cont_prefix}{'  ' if is_last else '│ '}"
        prefix_col = f"{C_OVERLAY}{full_prefix}{C_RESET}" if full_prefix else ""

        kind, data = entry[5], entry[6]
        if kind == "session":
            leaf, s = data
            dot = session_dot(s)
            disp = trunc(leaf, max(1, col_w - len(full_prefix)))
            vis_len = len(full_prefix) + len(disp)
            spaces = " " * max(2, col_w - vis_len + 2)
            if s["sid"] == cur_sid:
                name_col = f"{C_BOLD}{C_LAVENDER}{disp}{C_RESET}"
            else:
                name_col = f"{C_FG}{disp}{C_RESET}"
            age_str = f"{session_age(s):>3}"
            b = badge(s["states"])
            b_str = f"  {b}" if b else ""
            print(f"session\t{s['sid']}\t{s['sname']}\t{dot}{prefix_col}{name_col}{spaces}{C_OVERLAY}{age_str}{C_RESET}{b_str}")
            if s["sid"] in expanded_sessions:
                emit_windows(s["sid"], s["sname"], child_cont)
            continue

        f = data
        fpath = f["path"]
        flabel = f["label"]
        if f["collapsed"]:
            count_tag = f" ({f['total_sessions']})"
            disp_f = trunc(flabel, max(1, col_w - len(full_prefix) - 1 - len(count_tag)))
            vis_len = len(full_prefix) + len(disp_f) + 1 + len(count_tag)
            spaces = " " * max(2, col_w - vis_len + 2)
            if f["has_cur"]:
                chev = f"{C_LAVENDER}▸ {C_RESET}"
                fname_col = f"{C_BOLD}{C_LAVENDER}{disp_f}{C_RESET}{C_OVERLAY}/{count_tag}{C_RESET}"
            elif f["has_att"]:
                chev = f"{C_BLUE}▸ {C_RESET}"
                fname_col = f"{C_BOLD}{C_FG}{disp_f}{C_RESET}{C_OVERLAY}/{count_tag}{C_RESET}"
            else:
                chev = f"{C_OVERLAY}▸ {C_RESET}"
                fname_col = f"{C_BOLD}{C_SUBTEXT}{disp_f}{C_RESET}{C_OVERLAY}/{count_tag}{C_RESET}"
            age = "now" if (f["has_cur"] or f["has_att"]) else rel_short(f["max_act"])
            age_str = f"{age:>3}"
            b = badge(f["states"])
            b_str = f"  {b}" if b else ""
            print(f"folder\t{fpath}\t{fpath}\t{chev}{prefix_col}{fname_col}{spaces}{C_OVERLAY}{age_str}{C_RESET}{b_str}")
        else:
            disp_f = trunc(flabel, max(1, col_w - len(full_prefix) - 1))
            if f["has_cur"]:
                chev = f"{C_LAVENDER}▾ {C_RESET}"
            else:
                chev = f"{C_OVERLAY}▾ {C_RESET}"
            fname_col = f"{C_BOLD}{C_SUBTEXT}{disp_f}{C_RESET}{C_OVERLAY}/{C_RESET}"
            print(f"folder\t{fpath}\t{fpath}\t{chev}{prefix_col}{fname_col}")
            emit_entries(f["entries"], depth + 1, child_cont)

emit_entries(root["entries"], 0, "")
PY
}

capture_trimmed() {
  local pane_id="$1" max_lines="$2"
  (( max_lines > 0 )) || return
  tmux capture-pane -ep -t "$pane_id" 2>/dev/null | awk -v max="$max_lines" '
    {
      lines[NR] = $0
      plain = $0
      gsub(/\033\[[0-9;?]*[ -\/]*[@-~]/, "", plain)
      gsub(/\033\][^\007\033]*(\007|\033\\)/, "", plain)
      if (plain ~ /[^[:space:]]/) last = NR
    }
    END {
      if (last == 0) exit
      start = last - max + 1
      if (start < 1) start = 1
      for (i = start; i <= last; i++) print lines[i]
      printf "\033[0m"
    }
  '
}

# Resolve a window's underlying pane when the floating picker is active in that window.
resolve_real_pane() {
  local wtarget="$1" pane_id="$2" cur_path="$3" is_picker="$4" origin_pane="$5"
  if [[ "$is_picker" != "1" ]]; then
    printf '%s%s%s\n' "$pane_id" "$SEP" "$cur_path"
    return
  fi
  if [[ -n "$origin_pane" ]]; then
    local opath
    opath="$(tmux display-message -t "$origin_pane" -p '#{pane_current_path}' 2>/dev/null || true)"
    if [[ -n "$opath" ]]; then
      printf '%s%s%s\n' "$origin_pane" "$SEP" "$opath"
      return
    fi
  fi
  local fallback
  fallback="$(tmux list-panes -t "$wtarget" -F "#{pane_id}${SEP}#{pane_current_path}${SEP}#{@session_picker}" 2>/dev/null \
    | awk -F"$SEP" '$3 != "1" { print $1 FS $2; exit }' || true)"
  if [[ -n "$fallback" ]]; then
    printf '%s\n' "$fallback"
  else
    printf '%s%s%s\n' "$pane_id" "$SEP" "$cur_path"
  fi
}

render_preview() {
  local kind="$1" target="$2" client="${3:-}"
  [[ -n "$target" ]] || return
  load_active_theme

  local cols="${FZF_PREVIEW_COLUMNS:-60}"
  local lines="${FZF_PREVIEW_LINES:-28}"
  local rule
  rule="$(make_rule "$cols")"

  if [[ "$kind" == "folder" ]]; then
    local cur_sid
    cur_sid="$(client_query "$client" '#{session_id}')"

    local sess_rows=()
    local total_wins=0 max_act=0 has_cur=0 has_att=0 max_leaf=8
    local act sid sname wcount attached pane_id widx wname cur_path states wid is_picker origin_pane
    while IFS="$SEP" read -r act sid sname wcount attached pane_id widx wname cur_path states wid is_picker origin_pane; do
      [[ -n "$sid" && "$sname" == "${target}/"* ]] || continue
      if [[ "$is_picker" == "1" ]]; then
        IFS="$SEP" read -r pane_id cur_path < <(resolve_real_pane "$wid" "$pane_id" "$cur_path" "$is_picker" "$origin_pane")
      fi
      local leaf="${sname#"${target}/"}"
      local prio=1
      if [[ "$sid" == "$cur_sid" ]]; then
        prio=0
        has_cur=1
      fi
      if (( ${attached:-0} > 0 )); then
        has_att=1
      fi
      if (( ${act:-0} > max_act )); then
        max_act="${act:-0}"
      fi
      total_wins=$((total_wins + ${wcount:-0}))
      if (( ${#leaf} > max_leaf )); then
        max_leaf="${#leaf}"
      fi
      local inv_act=$((9999999999 - ${act:-0}))
      local inv_pad
      inv_pad="$(printf '%010d' "$inv_act")"
      sess_rows+=("${prio}${SEP}${inv_pad}${SEP}${act}${SEP}${sid}${SEP}${leaf}${SEP}${wcount}${SEP}${attached}${SEP}${pane_id}${SEP}${widx}${SEP}${wname}${SEP}${cur_path}${SEP}${states}")
    done < <(tmux list-sessions -F "#{session_activity}${SEP}#{session_id}${SEP}#{session_name}${SEP}#{session_windows}${SEP}#{session_attached}${SEP}#{pane_id}${SEP}#{window_index}${SEP}#{window_name}${SEP}#{pane_current_path}${SEP}#{W:#{P:#{@claude_state} }}${SEP}#{window_id}${SEP}#{@session_picker}${SEP}#{@session_picker_origin_pane}" 2>/dev/null || true)

    local total_sess="${#sess_rows[@]}"
    if (( total_sess == 0 )); then
      return
    fi

    local s_word="sessions" w_word="windows"
    if (( total_sess == 1 )); then s_word="session"; fi
    if (( total_wins == 1 )); then w_word="window"; fi

    local status_str
    if (( has_cur == 1 )); then
      status_str="${C_GREEN}current${C_RESET}"
    elif (( has_att == 1 )); then
      status_str="${C_BLUE}attached${C_RESET}"
    else
      status_str="${C_OVERLAY}$(relative_time "$max_act")${C_RESET}"
    fi

    local target_styled
    if [[ "$target" == */* ]]; then
      target_styled="${C_SUBTEXT}${target%/*}/${C_BOLD}${C_LAVENDER}${target##*/}${C_OVERLAY}/${C_RESET}"
    else
      target_styled="${C_BOLD}${C_LAVENDER}${target}${C_OVERLAY}/${C_RESET}"
    fi

    printf ' %s  %s·  %d %s  ·  %d %s  ·%s  %s\n' \
      "$target_styled" \
      "$C_OVERLAY" "$total_sess" "$s_word" "$total_wins" "$w_word" "$C_RESET" \
      "$status_str"
    printf '%s%s%s\n' "$C_SURFACE1" "$rule" "$C_RESET"

    local header_lines=2
    local max_leaf_w=$((cols / 3))
    if (( max_leaf_w < 10 )); then max_leaf_w=10; fi
    if (( max_leaf > max_leaf_w )); then max_leaf="$max_leaf_w"; fi

    local now
    now="$(date +%s)"
    local max_show=6 shown=0
    local lead_pane="" lead_leaf="" lead_widx="" lead_wname=""
    local _p _ia leaf
    while IFS="$SEP" read -r _p _ia act sid leaf wcount attached pane_id widx wname cur_path states; do
      if [[ -z "$lead_pane" ]]; then
        lead_pane="$pane_id"
        lead_leaf="$leaf"
        lead_widx="$widx"
        lead_wname="$wname"
      fi
      if (( shown >= max_show )); then
        continue
      fi
      if (( total_sess > max_show && shown == max_show - 1 )); then
        local rem=$((total_sess - shown))
        printf '   %s+%d more sessions%s\n' "$C_OVERLAY" "$rem" "$C_RESET"
        header_lines=$((header_lines + 1))
        shown="$max_show"
        continue
      fi

      local dot="  " name_style="$C_FG"
      if [[ "$sid" == "$cur_sid" ]]; then
        dot="${C_LAVENDER}● ${C_RESET}"
        name_style="${C_BOLD}${C_LAVENDER}"
      elif (( ${attached:-0} > 0 )); then
        dot="${C_BLUE}○ ${C_RESET}"
      fi

      local disp_leaf
      disp_leaf="$(truncate_str "$leaf" "$max_leaf")"
      local pad=$((max_leaf - ${#disp_leaf} + 2))
      local pad_spaces
      pad_spaces="$(printf '%*s' "$pad" '')"

      local age_raw
      if [[ "$sid" == "$cur_sid" ]] || (( ${attached:-0} > 0 )); then
        age_raw="now"
      else
        age_raw="$(relative_time_short "$act" "$now")"
      fi
      local age_str
      age_str="$(printf '%3s' "$age_raw")"

      local badge badge_plain_len=0 badge_part=""
      badge="$(claude_badge "$states")"
      if [[ -n "$badge" ]]; then
        badge_part="  ${badge}"
        badge_plain_len=3
      fi

      local w_str="${wcount}w"
      local used=$(( 1 + 2 + max_leaf + 2 + ${#w_str} + 2 + ${#age_str} + badge_plain_len + 2 ))
      local path_part=""
      local path_budget=$((cols - used - 1))
      if (( path_budget >= 10 )); then
        local short_p
        short_p="$(shorten_path "$cur_path" "$path_budget")"
        path_part="  ${C_OVERLAY}${short_p}${C_RESET}"
      fi

      printf ' %s%s%s%s%s%s%sw  %s%s%s%s\n' \
        "$dot" "$name_style" "$disp_leaf" "$C_RESET" "$pad_spaces" \
        "$C_OVERLAY" "$wcount" "$age_str" "$C_RESET" "$badge_part" "$path_part"
      shown=$((shown + 1))
      header_lines=$((header_lines + 1))
    done < <(printf '%s\n' "${sess_rows[@]}" | LC_ALL=C sort)

    if [[ -n "$lead_pane" ]]; then
      local label=" $(truncate_str "${lead_leaf} · ${lead_widx} · ${lead_wname}" $((cols - 8))) "
      local tail_len=$((cols - 2 - ${#label}))
      if (( tail_len < 2 )); then tail_len=2; fi
      local tail_rule
      tail_rule="$(make_rule "$tail_len")"
      printf '%s──%s%s%s%s%s%s%s\n' \
        "$C_SURFACE1" "$C_RESET" "$C_OVERLAY" "$label" "$C_RESET" "$C_SURFACE1" "$tail_rule" "$C_RESET"
      header_lines=$((header_lines + 1))

      local avail=$((lines - header_lines - 1))
      if (( avail < 4 )); then avail=4; fi
      capture_trimmed "$lead_pane" "$avail"
    fi
    return
  fi

  if [[ "$kind" == "window" ]]; then
    local wid="${target#*:}"
    local info
    info="$(tmux display-message -t "$target" -p "#{session_name}${SEP}#{window_index}${SEP}#{window_name}${SEP}#{window_panes}${SEP}#{pane_id}${SEP}#{pane_current_path}${SEP}#{P:#{@claude_state} }${SEP}#{@session_picker}${SEP}#{@session_picker_origin_pane}" 2>/dev/null || true)"
    [[ -n "$info" ]] || return

    local sname widx wname panes pane_id cur_path states is_picker origin_pane
    IFS="$SEP" read -r sname widx wname panes pane_id cur_path states is_picker origin_pane <<< "$info"
    if [[ "$is_picker" == "1" ]]; then
      if (( panes > 1 )); then
        panes=$((panes - 1))
      fi
      IFS="$SEP" read -r pane_id cur_path < <(resolve_real_pane "$target" "$pane_id" "$cur_path" "$is_picker" "$origin_pane")
    fi

    local pill meta=""
    pill="$(claude_pill "$states")"
    if [[ -n "$pill" ]]; then
      meta="  ${C_OVERLAY}·${C_RESET}  ${pill}"
    fi
    if (( panes > 1 )); then
      meta="${meta}  ${C_OVERLAY}·  ${panes} panes${C_RESET}"
    fi

    local short_p
    short_p="$(shorten_path "$cur_path" $((cols - 2)))"

    local sname_styled
    if [[ "$sname" == */* ]]; then
      sname_styled="${C_SUBTEXT}${sname%/*}/${C_BOLD}${C_LAVENDER}${sname##*/}${C_RESET}"
    else
      sname_styled="${C_BOLD}${C_LAVENDER}${sname}${C_RESET}"
    fi

    printf ' %s%s:%s%s  %s%s%s%s\n' \
      "$sname_styled" "$C_BOLD$C_LAVENDER" "$widx" "$C_RESET" \
      "$C_FG" "$wname" "$C_RESET" "$meta"
    printf ' %s%s%s\n' "$C_OVERLAY" "$short_p" "$C_RESET"
    printf '%s%s%s\n' "$C_SURFACE1" "$rule" "$C_RESET"

    local avail=$((lines - 4))
    if (( avail < 4 )); then avail=4; fi
    capture_trimmed "$pane_id" "$avail"
    return
  fi

  # Session preview
  local cur_sid
  cur_sid="$(client_query "$client" '#{session_id}')"

  local info
  info="$(tmux display-message -t "$target" -p "#{session_name}${SEP}#{session_windows}${SEP}#{session_attached}${SEP}#{session_activity}" 2>/dev/null || true)"
  [[ -n "$info" ]] || return

  local sname wcount attached activity
  IFS="$SEP" read -r sname wcount attached activity <<< "$info"

  local w_word="windows"
  if [[ "$wcount" == "1" ]]; then
    w_word="window"
  fi

  local status_str
  if [[ "$target" == "$cur_sid" ]]; then
    status_str="${C_GREEN}current${C_RESET}"
  elif (( attached > 0 )); then
    status_str="${C_BLUE}attached${C_RESET}"
  else
    status_str="${C_OVERLAY}$(relative_time "$activity")${C_RESET}"
  fi

  local sname_styled
  if [[ "$sname" == */* ]]; then
    sname_styled="${C_SUBTEXT}${sname%/*}/${C_BOLD}${C_LAVENDER}${sname##*/}${C_RESET}"
  else
    sname_styled="${C_BOLD}${C_LAVENDER}${sname}${C_RESET}"
  fi

  printf ' %s  %s·  %s %s  ·%s  %s\n' \
    "$sname_styled" \
    "$C_OVERLAY" "$wcount" "$w_word" "$C_RESET" \
    "$status_str"
  printf '%s%s%s\n' "$C_SURFACE1" "$rule" "$C_RESET"

  local header_lines=2
  local active_pane="" active_widx="" active_wname=""
  local win_rows=()
  local wid widx wname wact pane_id cur_path states is_picker origin_pane
  while IFS="$SEP" read -r wid widx wname wact pane_id cur_path states is_picker origin_pane; do
    [[ -n "$widx" ]] || continue
    if [[ "$is_picker" == "1" ]]; then
      IFS="$SEP" read -r pane_id cur_path < <(resolve_real_pane "$wid" "$pane_id" "$cur_path" "$is_picker" "$origin_pane")
    fi
    win_rows+=("${widx}${SEP}${wname}${SEP}${wact}${SEP}${pane_id}${SEP}${cur_path}${SEP}${states}")
    if [[ "$wact" == "1" || -z "$active_pane" ]]; then
      active_pane="$pane_id"
      active_widx="$widx"
      active_wname="$wname"
    fi
  done < <(tmux list-windows -t "$target" -F "#{window_id}${SEP}#{window_index}${SEP}#{window_name}${SEP}#{window_active}${SEP}#{pane_id}${SEP}#{pane_current_path}${SEP}#{P:#{@claude_state} }${SEP}#{@session_picker}${SEP}#{@session_picker_origin_pane}" 2>/dev/null || true)

  local total_wins="${#win_rows[@]}"
  local max_show=6
  local shown=0 row
  if (( total_wins > 0 )); then
    for row in "${win_rows[@]}"; do
      IFS="$SEP" read -r widx wname wact pane_id cur_path states <<< "$row"
      if (( shown >= max_show )); then
        break
      fi
      if (( total_wins > max_show && shown == max_show - 1 )); then
        local rem=$((total_wins - shown))
        printf '   %s+%d more windows%s\n' "$C_OVERLAY" "$rem" "$C_RESET"
        header_lines=$((header_lines + 1))
        break
      fi

      local ptr=" " name_style="$C_FG"
      if [[ "$wact" == "1" ]]; then
        ptr="${C_LAVENDER}▸${C_RESET}"
        name_style="${C_BOLD}${C_FG}"
      fi

      local badge badge_plain_len=0 badge_part=""
      badge="$(claude_badge "$states")"
      if [[ -n "$badge" ]]; then
        badge_part=" ${badge}"
        badge_plain_len=2
      fi

      local max_name_w=$((cols / 2))
      if (( max_name_w < 14 )); then max_name_w=14; fi
      local disp_wname
      disp_wname="$(truncate_str "$wname" "$max_name_w")"

      local used=$(( 1 + 1 + 1 + ${#widx} + 2 + ${#disp_wname} + badge_plain_len + 2 ))
      local path_part=""
      local path_budget=$((cols - used - 1))
      if (( path_budget >= 10 )); then
        local short_p
        short_p="$(shorten_path "$cur_path" "$path_budget")"
        path_part="  ${C_OVERLAY}${short_p}${C_RESET}"
      fi

      printf ' %s %s%s%s  %s%s%s%s%s\n' \
        "$ptr" "$C_OVERLAY" "$widx" "$C_RESET" \
        "$name_style" "$disp_wname" "$C_RESET" "$badge_part" "$path_part"
      shown=$((shown + 1))
      header_lines=$((header_lines + 1))
    done
  fi

  if [[ -n "$active_pane" ]]; then
    local label=" ${active_widx} · $(truncate_str "$active_wname" $((cols - 12))) "
    local tail_len=$((cols - 2 - ${#label}))
    if (( tail_len < 2 )); then tail_len=2; fi
    local tail_rule
    tail_rule="$(make_rule "$tail_len")"
    printf '%s──%s%s%s%s%s%s%s\n' \
      "$C_SURFACE1" "$C_RESET" "$C_OVERLAY" "$label" "$C_RESET" "$C_SURFACE1" "$tail_rule" "$C_RESET"
    header_lines=$((header_lines + 1))

    local avail=$((lines - header_lines - 1))
    if (( avail < 4 )); then avail=4; fi
    capture_trimmed "$active_pane" "$avail"
  fi
}

BROWSE_KEYS="j,k,h,l,g,G,q,/,i,space"

find_item_pos() {
  local client="$1" expanded_file="$2" want_kind="$3" want_target="$4"
  local pos
  pos="$(list_items "$client" "$expanded_file" 0 | WANT_KIND="$want_kind" WANT_TARGET="$want_target" awk -F'\t' '
    $1 == ENVIRON["WANT_KIND"] && $2 == ENVIRON["WANT_TARGET"] { print NR; exit }
  ')"
  printf '%s' "${pos:-1}"
}

current_session_pos() {
  local client="$1" expanded_file="$2"
  local cur_info cur_sid cur_sname
  cur_info="$(client_query "$client" "#{session_id}${SEP}#{session_name}")"
  IFS="$SEP" read -r cur_sid cur_sname <<< "$cur_info"
  if [[ -z "$cur_sid" ]]; then
    printf '1'
    return
  fi
  local list_out pos
  list_out="$(list_items "$client" "$expanded_file" 0)"
  pos="$(printf '%s\n' "$list_out" | WANT_SID="$cur_sid" awk -F'\t' '$1 == "session" && $2 == ENVIRON["WANT_SID"] { print NR; exit }')"
  if [[ -z "$pos" && "$cur_sname" == */* ]]; then
    local anc="$cur_sname"
    while [[ -z "$pos" && "$anc" == */* ]]; do
      anc="${anc%/*}"
      pos="$(printf '%s\n' "$list_out" | WANT_TARGET="$anc" awk -F'\t' '$1 == "folder" && $2 == ENVIRON["WANT_TARGET"] { print NR; exit }')"
    done
  fi
  printf '%s' "${pos:-1}"
}

enter_search() {
  local client="$1" expanded_file="$2"
  load_active_theme

  local footer
  footer="$(footer_text 1)"

  printf "hide-header+show-input+unbind(%s)+change-footer(%s)+reload('%s' list '%s' '%s' 1)\n" \
    "$BROWSE_KEYS" "$footer" "$SCRIPT_PATH" "$client" "$expanded_file"
}

handle_esc() {
  local client="$1" expanded_file="$2"
  if [[ "${FZF_INPUT_STATE:-hidden}" != "enabled" ]]; then
    printf 'abort\n'
    return
  fi
  load_active_theme

  local footer pos
  footer="$(footer_text 0)"
  pos="$(current_session_pos "$client" "$expanded_file")"

  printf "clear-query+hide-input+show-header+rebind(%s)+change-footer(%s)+reload-sync('%s' list '%s' '%s' 0)+pos(%s)\n" \
    "$BROWSE_KEYS" "$footer" "$SCRIPT_PATH" "$client" "$expanded_file" "$pos"
}

handle_enter() {
  local kind="${1:-}" target="${2:-}" client="${3:-}" expanded_file="${4:-}"

  if [[ "$kind" == "folder" && -n "$target" ]]; then
    if is_folder_effectively_collapsed "$expanded_file" "$target"; then
      set_folder_collapsed "$target" 0
    else
      remove_temp_uncollapsed "$expanded_file" "$target"
      set_folder_collapsed "$target" 1
    fi
    local pos
    pos="$(find_item_pos "$client" "$expanded_file" "folder" "$target")"
    printf "reload-sync('%s' list '%s' '%s' 0)+pos(%s)\n" \
      "$SCRIPT_PATH" "$client" "$expanded_file" "$pos"
    return
  fi

  if [[ "$kind" == "session" || "$kind" == "window" ]]; then
    printf 'accept\n'
  fi
}

tree_action() {
  local dir="$1" kind="${2:-}" target="${3:-}" name="${4:-}" client="${5:-}" expanded_file="${6:-}"

  # In Search mode, Left/Right arrows move the input cursor normally.
  if [[ "${FZF_INPUT_STATE:-hidden}" == "enabled" ]]; then
    if [[ "$dir" == "left" ]]; then
      printf 'backward-char\n'
    elif [[ "$dir" == "right" ]]; then
      printf 'forward-char\n'
    fi
    return
  fi

  case "$dir" in
    toggle-all)
      local all_sids=()
      local all_expanded=1
      local sid sn anc
      while IFS="$SEP" read -r sid sn; do
        [[ -n "$sid" ]] || continue
        all_sids+=("$sid")
        if ! is_session_expanded "$expanded_file" "$sid"; then
          all_expanded=0
        fi
        anc="$sn"
        while [[ "$anc" == */* ]]; do
          anc="${anc%/*}"
          if is_folder_effectively_collapsed "$expanded_file" "$anc"; then
            all_expanded=0
            break
          fi
        done
      done < <(tmux list-sessions -F "#{session_id}${SEP}#{session_name}" 2>/dev/null || true)

      (( ${#all_sids[@]} > 0 )) || return 0

      if (( all_expanded == 1 )); then
        : > "$expanded_file"
        rm -f "${expanded_file}.uncollapsed"
      else
        printf '%s\n' "${all_sids[@]}" > "$expanded_file"
        if [[ -r "$COLLAPSED_FILE" ]]; then
          cp -f "$COLLAPSED_FILE" "${expanded_file}.uncollapsed"
        fi
      fi

      local want_kind="$kind" want_target="$target"
      if [[ "$kind" == "window" && -n "$target" ]] && (( all_expanded == 1 )); then
        want_kind="session"
        want_target="${target%%:*}"
      fi

      local new_list pos=""
      new_list="$(list_items "$client" "$expanded_file" 0)"
      if [[ -n "$want_kind" && -n "$want_target" ]]; then
        pos="$(printf '%s\n' "$new_list" | WANT_KIND="$want_kind" WANT_TARGET="$want_target" awk -F'\t' '
          $1 == ENVIRON["WANT_KIND"] && $2 == ENVIRON["WANT_TARGET"] { print NR; exit }
        ')"
      fi
      if [[ -z "$pos" && "$name" == */* ]]; then
        anc="$name"
        while [[ -z "$pos" && "$anc" == */* ]]; do
          anc="${anc%/*}"
          pos="$(printf '%s\n' "$new_list" | WANT_TARGET="$anc" awk -F'\t' '
            $1 == "folder" && $2 == ENVIRON["WANT_TARGET"] { print NR; exit }
          ')"
        done
      fi
      pos="${pos:-1}"

      printf "reload-sync('%s' list '%s' '%s' 0)+pos(%s)\n" \
        "$SCRIPT_PATH" "$client" "$expanded_file" "$pos"
      ;;
    toggle)
      if [[ "$kind" == "folder" && -n "$target" ]]; then
        if is_folder_effectively_collapsed "$expanded_file" "$target"; then
          set_folder_collapsed "$target" 0
        else
          remove_temp_uncollapsed "$expanded_file" "$target"
          set_folder_collapsed "$target" 1
        fi
        local pos
        pos="$(find_item_pos "$client" "$expanded_file" "folder" "$target")"
        printf "reload-sync('%s' list '%s' '%s' 0)+pos(%s)\n" \
          "$SCRIPT_PATH" "$client" "$expanded_file" "$pos"
      elif [[ "$kind" == "session" && -n "$target" ]]; then
        if is_session_expanded "$expanded_file" "$target"; then
          set_session_expanded "$expanded_file" "$target" 0
        else
          set_session_expanded "$expanded_file" "$target" 1
        fi
        local pos
        pos="$(find_item_pos "$client" "$expanded_file" "session" "$target")"
        printf "reload-sync('%s' list '%s' '%s' 0)+pos(%s)\n" \
          "$SCRIPT_PATH" "$client" "$expanded_file" "$pos"
      fi
      ;;
    left)
      if [[ "$kind" == "window" && -n "$target" ]]; then
        local parent_sid="${target%%:*}"
        local pos
        pos="$(find_item_pos "$client" "$expanded_file" "session" "$parent_sid")"
        printf 'pos(%s)\n' "$pos"
      elif [[ "$kind" == "session" && -n "$target" ]]; then
        if is_session_expanded "$expanded_file" "$target"; then
          set_session_expanded "$expanded_file" "$target" 0
          local pos
          pos="$(find_item_pos "$client" "$expanded_file" "session" "$target")"
          printf "reload-sync('%s' list '%s' '%s' 0)+pos(%s)\n" \
            "$SCRIPT_PATH" "$client" "$expanded_file" "$pos"
        elif [[ "$name" == */* ]]; then
          local parent="${name%/*}"
          local pos
          pos="$(find_item_pos "$client" "$expanded_file" "folder" "$parent")"
          printf 'pos(%s)\n' "$pos"
        fi
      elif [[ "$kind" == "folder" && -n "$target" ]]; then
        if ! is_folder_effectively_collapsed "$expanded_file" "$target"; then
          remove_temp_uncollapsed "$expanded_file" "$target"
          set_folder_collapsed "$target" 1
          local pos
          pos="$(find_item_pos "$client" "$expanded_file" "folder" "$target")"
          printf "reload-sync('%s' list '%s' '%s' 0)+pos(%s)\n" \
            "$SCRIPT_PATH" "$client" "$expanded_file" "$pos"
        elif [[ "$target" == */* ]]; then
          local parent="${target%/*}"
          local pos
          pos="$(find_item_pos "$client" "$expanded_file" "folder" "$parent")"
          printf 'pos(%s)\n' "$pos"
        fi
      fi
      ;;
    right)
      if [[ "$kind" == "folder" && -n "$target" ]]; then
        if is_folder_effectively_collapsed "$expanded_file" "$target"; then
          set_folder_collapsed "$target" 0
          local pos
          pos="$(find_item_pos "$client" "$expanded_file" "folder" "$target")"
          printf "reload-sync('%s' list '%s' '%s' 0)+pos(%s)\n" \
            "$SCRIPT_PATH" "$client" "$expanded_file" "$pos"
        else
          printf 'down\n'
        fi
      elif [[ "$kind" == "session" && -n "$target" ]]; then
        if ! is_session_expanded "$expanded_file" "$target"; then
          set_session_expanded "$expanded_file" "$target" 1
          local pos
          pos="$(find_item_pos "$client" "$expanded_file" "session" "$target")"
          printf "reload-sync('%s' list '%s' '%s' 0)+pos(%s)\n" \
            "$SCRIPT_PATH" "$client" "$expanded_file" "$pos"
        else
          printf 'down\n'
        fi
      fi
      ;;
  esac
}

post_mutate() {
  local client="$1" expanded_file="$2"
  local search="0"
  if [[ "${FZF_INPUT_STATE:-hidden}" == "enabled" ]]; then
    search="1"
  fi
  printf "reload('%s' list '%s' '%s' '%s')\n" "$SCRIPT_PATH" "$client" "$expanded_file" "$search"
}

# Editable single-line prompt painted on the active theme background; returns 1 on Esc / Ctrl-C.
read_themed_input() {
  local title="$1" subtitle="$2" initial="${3:-}"
  python3 - "$title" "$subtitle" "$initial" "$THM_MANTLE" "$THM_FG" "$THM_LAVENDER" "$THM_OVERLAY_1" <<'PY'
import select, sys, termios, tty

title, subtitle, initial, bg_hex, fg_hex, acc_hex, mut_hex = sys.argv[1:8]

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
    text = "".join(buf)
    write(
        f"{BG}{FG}\033[2J\033[H\n"
        f"  {BOLD}{ACC}{title}{RESET}{BG}\n"
        f"  {MUT}{subtitle}{RESET}{BG}\n\n"
        f"  {BOLD}{ACC}❯ {RESET}{BG}{FG}{text}\033[K"
    )
    back = len(buf) - pos
    if back > 0:
        write(f"\033[{back}D")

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
            # Handle multi-byte UTF-8 sequences cleanly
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

read_confirm_key() {
  local title="$1" detail="$2"
  python3 - "$title" "$detail" "$THM_MANTLE" "$THM_FG" "$THM_RED" "$THM_OVERLAY_1" <<'PY'
import sys, termios, tty

title, detail, bg_hex, fg_hex, red_hex, mut_hex = sys.argv[1:7]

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

try:
    tty.setraw(fd)
    msg = (
        f"{BG}{FG}\033[2J\033[H\n"
        f"  {BOLD}{RED}{title}{RESET}{BG}\n"
        f"  {MUT}{detail}{RESET}{BG}\n\n"
        f"  {FG}Press {BOLD}{RED}y{RESET}{BG}{FG} to confirm, any other key to cancel...{RESET}{BG}"
    )
    tty_fd.write(msg.encode("utf-8"))
    ch = tty_fd.read(1)
    sys.exit(0 if ch in (b"y", b"Y") else 1)
finally:
    termios.tcsetattr(fd, termios.TCSADRAIN, old)
    tty_fd.write(RESET.encode("utf-8"))
    tty_fd.close()
PY
}

prompt_new() {
  local client="$1" mode_file="$2" kind="${3:-}" target="${4:-}" item_name="${5:-}" query="${6:-}"
  load_active_theme

  local prefill=""
  if [[ -n "$query" ]]; then
    prefill="$query"
  elif [[ "$kind" == "folder" && -n "$target" ]]; then
    prefill="${target}/"
  elif [[ ( "$kind" == "session" || "$kind" == "window" ) && "$item_name" == */* ]]; then
    prefill="${item_name%/*}/"
  fi

  local subtitle="Enter to create & switch · use folder/name to nest · Esc to cancel"
  while true; do
    local name
    if ! name="$(read_themed_input "New Session" "$subtitle" "$prefill")"; then
      return 0
    fi
    name="$(printf '%s' "$name" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
    [[ -n "$name" ]] || return 0

    local err
    if ! err="$(validate_session_name "$name")"; then
      subtitle="$err"
      prefill="$name"
      continue
    fi

    if tmux has-session -t "=$name" 2>/dev/null; then
      subtitle="Session '$name' already exists — choose another name (Esc to cancel)"
      prefill="$name"
      continue
    fi

    tmux new-session -d -s "$name"
    uncollapse_ancestors "$name"
    printf '=%s' "$name" > "${mode_file}.target"
    return 0
  done
}

post_new() {
  local client="$1" mode_file="$2"
  if [[ -f "${mode_file}.target" ]]; then
    printf 'abort\n'
  else
    post_mutate "$client" "$mode_file"
  fi
}

prompt_rename() {
  local kind="$1" target="$2" sname="$3"
  [[ -n "$target" ]] || return 0
  load_active_theme

  if [[ "$kind" == "folder" ]]; then
    local child_sids=() child_leaves=()
    local max_rel_slashes=0 rel rel_slashes
    local sid sn
    while IFS="$SEP" read -r sid sn; do
      [[ -n "$sid" && "$sn" == "${target}/"* ]] || continue
      rel="${sn#"${target}/"}"
      child_sids+=("$sid")
      child_leaves+=("$rel")
      rel_slashes="$(count_slashes "$rel")"
      if (( rel_slashes > max_rel_slashes )); then
        max_rel_slashes="$rel_slashes"
      fi
    done < <(tmux list-sessions -F "#{session_id}${SEP}#{session_name}" 2>/dev/null || true)

    local count="${#child_sids[@]}"
    (( count > 0 )) || return 0

    local subtitle="Renames all ${count} sessions in ${target}/ · Esc to cancel"
    if (( count == 1 )); then
      subtitle="Renames 1 session in ${target}/ · Esc to cancel"
    fi
    local prefill="$target"
    while true; do
      local new_folder
      if ! new_folder="$(read_themed_input "Rename Folder '${target}/'" "$subtitle" "$prefill")"; then
        return 0
      fi
      new_folder="$(printf '%s' "$new_folder" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
      if [[ -z "$new_folder" || "$new_folder" == "$target" ]]; then
        return 0
      fi
      if [[ "$new_folder" == /* ]]; then
        subtitle="Folder path cannot start with '/' (Esc to cancel)"
        prefill="$new_folder"
        continue
      fi
      if [[ "$new_folder" == */ ]]; then
        subtitle="Folder path cannot end with '/' (Esc to cancel)"
        prefill="$new_folder"
        continue
      fi

      local seg_err=0 rest="$new_folder" seg trimmed
      while [[ "$rest" == */* ]]; do
        seg="${rest%%/*}"
        rest="${rest#*/}"
        trimmed="$(printf '%s' "$seg" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
        if [[ -z "$trimmed" ]]; then
          seg_err=1
          break
        fi
      done
      if (( seg_err == 0 )); then
        trimmed="$(printf '%s' "$rest" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
        if [[ -z "$trimmed" ]]; then
          seg_err=1
        fi
      fi
      if (( seg_err == 1 )); then
        subtitle="Empty folder segment not allowed (Esc to cancel)"
        prefill="$new_folder"
        continue
      fi

      local new_slashes
      new_slashes="$(count_slashes "$new_folder")"
      if (( new_slashes + 1 + max_rel_slashes > 2 )); then
        if (( max_rel_slashes > 0 )); then
          subtitle="Folder has subfolders — new name cannot contain '/' (Esc to cancel)"
        else
          subtitle="At most 3 nesting levels allowed (Esc to cancel)"
        fi
        prefill="$new_folder"
        continue
      fi

      local i collision=""
      for (( i = 0; i < count; i++ )); do
        local candidate="${new_folder}/${child_leaves[$i]}"
        if tmux has-session -t "=$candidate" 2>/dev/null; then
          collision="$candidate"
          break
        fi
      done
      if [[ -n "$collision" ]]; then
        subtitle="Session '$collision' already exists — choose another name (Esc to cancel)"
        prefill="$new_folder"
        continue
      fi

      for (( i = 0; i < count; i++ )); do
        tmux rename-session -t "${child_sids[$i]}" "${new_folder}/${child_leaves[$i]}" 2>/dev/null || true
      done
      rename_collapsed_folder "$target" "$new_folder"
      # Uncollapse destination parent when moving a folder under a different parent.
      if [[ "$new_folder" == */* ]]; then
        local old_parent="" new_parent="${new_folder%/*}"
        if [[ "$target" == */* ]]; then
          old_parent="${target%/*}"
        fi
        if [[ "$new_parent" != "$old_parent" ]]; then
          uncollapse_ancestors "$new_folder"
        fi
      fi
      tmux refresh-client -S 2>/dev/null || true
      return 0
    done
  fi

  if [[ "$kind" == "window" ]]; then
    local wid="${target#*:}"
    local cur_wname
    cur_wname="$(tmux display-message -t "$target" -p '#{window_name}' 2>/dev/null || true)"
    [[ -n "$cur_wname" ]] || return 0

    local new_name
    if ! new_name="$(read_themed_input "Rename Window (${sname})" "Enter to save · Esc to cancel" "$cur_wname")"; then
      return 0
    fi
    new_name="$(printf '%s' "$new_name" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
    if [[ -n "$new_name" && "$new_name" != "$cur_wname" ]]; then
      tmux rename-window -t "$wid" "$new_name" 2>/dev/null || true
      tmux refresh-client -S 2>/dev/null || true
    fi
    return 0
  fi

  local subtitle="Enter to save · folder/name to group · Esc to cancel"
  local prefill="$sname"
  while true; do
    local new_name
    if ! new_name="$(read_themed_input "Rename Session '$sname'" "$subtitle" "$prefill")"; then
      return 0
    fi
    new_name="$(printf '%s' "$new_name" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
    if [[ -z "$new_name" || "$new_name" == "$sname" ]]; then
      return 0
    fi
    local err
    if ! err="$(validate_session_name "$new_name")"; then
      subtitle="$err"
      prefill="$new_name"
      continue
    fi
    if tmux has-session -t "=$new_name" 2>/dev/null; then
      subtitle="Session '$new_name' already exists — choose another name (Esc to cancel)"
      prefill="$new_name"
      continue
    fi
    tmux rename-session -t "$target" "$new_name" 2>/dev/null || true
    uncollapse_ancestors "$new_name"
    tmux refresh-client -S 2>/dev/null || true
    return 0
  done
}

prompt_kill() {
  local kind="$1" target="$2" sname="$3" client="$4"
  [[ -n "$target" ]] || return 0
  load_active_theme

  if [[ "$kind" == "folder" ]]; then
    local folder_sids=() folder_leaves=()
    local total_sessions=0 total_wins=0
    local sid sn wc
    while IFS="$SEP" read -r sid sn wc; do
      [[ -n "$sid" ]] || continue
      total_sessions=$((total_sessions + 1))
      if [[ "$sn" == "${target}/"* ]]; then
        folder_sids+=("$sid")
        folder_leaves+=("${sn#"${target}/"}")
        total_wins=$((total_wins + ${wc:-0}))
      fi
    done < <(tmux list-sessions -F "#{session_id}${SEP}#{session_name}${SEP}#{session_windows}" 2>/dev/null || true)

    local fcount="${#folder_sids[@]}"
    (( fcount > 0 )) || return 0

    local s_word="sessions" w_word="windows"
    if (( fcount == 1 )); then s_word="session"; fi
    if (( total_wins == 1 )); then w_word="window"; fi

    local names_preview="" i
    for (( i = 0; i < fcount && i < 3; i++ )); do
      if [[ -n "$names_preview" ]]; then names_preview+=", "; fi
      names_preview+="${folder_leaves[$i]}"
    done
    if (( fcount > 3 )); then
      names_preview+=", +$((fcount - 3)) more"
    fi

    local detail="${fcount} ${s_word} (${names_preview}) · ${total_wins} ${w_word}"
    if (( fcount >= total_sessions )); then
      detail="${detail} · last sessions (tmux will detach)"
    fi

    if read_confirm_key "Kill folder '${target}/'?" "$detail"; then
      local cur_sid fp_sid=""
      cur_sid="$(client_query "$client" '#{session_id}')"
      if [[ -n "${TMUX_PANE:-}" ]]; then
        fp_sid="$(tmux display-message -t "$TMUX_PANE" -p '#{session_id}' 2>/dev/null || true)"
      fi
      local cur_in_folder=0 fp_in_folder=0
      for sid in "${folder_sids[@]}"; do
        if [[ "$sid" == "$cur_sid" ]]; then
          cur_in_folder=1
        fi
        if [[ -n "$fp_sid" && "$sid" == "$fp_sid" ]]; then
          fp_in_folder=1
        fi
      done
      local other=""
      if (( cur_in_folder == 1 && total_sessions > fcount )); then
        other="$(tmux list-sessions -F "#{session_activity}${SEP}#{session_id}${SEP}#{session_name}" 2>/dev/null \
          | sort -t"$SEP" -k1,1rn \
          | FOLDER_PREFIX="${target}/" awk -F"$SEP" 'index($3, ENVIRON["FOLDER_PREFIX"]) != 1 { print $2; exit }' || true)"
      fi
      # Kill sessions that do not host the floating picker first so SIGHUP cannot cut the loop short.
      for sid in "${folder_sids[@]}"; do
        if [[ -n "$fp_sid" && "$sid" == "$fp_sid" ]]; then
          continue
        fi
        if [[ "$sid" == "$cur_sid" && -n "$other" ]]; then
          if [[ -n "$client" ]]; then
            tmux switch-client -c "$client" -t "$other" 2>/dev/null || true
          else
            tmux switch-client -t "$other" 2>/dev/null || true
          fi
        fi
        tmux kill-session -t "$sid" 2>/dev/null || true
      done
      remove_collapsed_folder_tree "$target"
      tmux refresh-client -S 2>/dev/null || true
      if (( fp_in_folder == 1 )); then
        tmux set-option -p -t "$TMUX_PANE" @session_picker_closing 1 2>/dev/null || true
        if [[ -n "$other" ]]; then
          if [[ -n "$client" ]]; then
            tmux switch-client -c "$client" -t "$other" \; kill-session -t "$fp_sid" 2>/dev/null || true
          else
            tmux switch-client -t "$other" \; kill-session -t "$fp_sid" 2>/dev/null || true
          fi
        else
          tmux kill-session -t "$fp_sid" 2>/dev/null || true
        fi
      fi
    fi
    return 0
  fi

  if [[ "$kind" == "window" ]]; then
    local sid="${target%%:*}"
    local wid="${target#*:}"
    local wraw widx wname wpanes is_picker winfo swins
    wraw="$(tmux display-message -t "$target" -p "#{window_index}${SEP}#{window_name}${SEP}#{window_panes}${SEP}#{@session_picker}" 2>/dev/null || true)"
    [[ -n "$wraw" ]] || return 0
    IFS="$SEP" read -r widx wname wpanes is_picker <<< "$wraw"
    if [[ "$is_picker" == "1" ]] && (( wpanes > 1 )); then
      wpanes=$((wpanes - 1))
    fi
    local pword="panes"
    if [[ "$wpanes" == "1" ]]; then
      pword="pane"
    fi
    winfo="${widx}: ${wname} (${wpanes} ${pword})"
    swins="$(tmux display-message -t "$sid" -p '#{session_windows}' 2>/dev/null || echo 1)"
    if [[ "$swins" == "1" ]]; then
      winfo="${winfo} · last window in session"
    fi
    if read_confirm_key "Kill window in '$sname'?" "$winfo"; then
      local fp_wid=""
      if [[ -n "${TMUX_PANE:-}" ]]; then
        fp_wid="$(tmux display-message -t "$TMUX_PANE" -p '#{window_id}' 2>/dev/null || true)"
      fi
      if [[ -n "$fp_wid" && "$wid" == "$fp_wid" ]]; then
        tmux set-option -p -t "$TMUX_PANE" @session_picker_closing 1 2>/dev/null || true
      fi
      tmux kill-window -t "$wid" 2>/dev/null || true
    fi
    return 0
  fi

  local wcount total_sessions
  wcount="$(tmux display-message -t "$target" -p '#{session_windows}' 2>/dev/null || echo 1)"
  total_sessions="$(tmux list-sessions -F '#{session_id}' 2>/dev/null | wc -l | tr -d '[:space:]')"

  local detail="${wcount} window"
  if [[ "$wcount" != "1" ]]; then
    detail="${wcount} windows"
  fi
  if (( total_sessions <= 1 )); then
    detail="${detail} · last session (tmux will detach)"
  fi

  if read_confirm_key "Kill session '$sname'?" "$detail"; then
    local cur_sid fp_sid=""
    cur_sid="$(client_query "$client" '#{session_id}')"
    if [[ -n "${TMUX_PANE:-}" ]]; then
      fp_sid="$(tmux display-message -t "$TMUX_PANE" -p '#{session_id}' 2>/dev/null || true)"
    fi
    if [[ -n "$fp_sid" && "$target" == "$fp_sid" ]]; then
      tmux set-option -p -t "$TMUX_PANE" @session_picker_closing 1 2>/dev/null || true
    fi
    # Switch to the most recently active remaining session before destroying the active one.
    if [[ "$target" == "$cur_sid" ]] && (( total_sessions > 1 )); then
      local other
      other="$(tmux list-sessions -F "#{session_activity} #{session_id}" 2>/dev/null | sort -rn | awk -v cur="$target" '$2 != cur { print $2; exit }' || true)"
      if [[ -n "$other" ]]; then
        if [[ -n "$client" ]]; then
          tmux switch-client -c "$client" -t "$other" \; kill-session -t "$target" 2>/dev/null || true
        else
          tmux switch-client -t "$other" \; kill-session -t "$target" 2>/dev/null || true
        fi
        return 0
      fi
    fi
    tmux kill-session -t "$target" 2>/dev/null || true
  fi
}

run_picker() {
  local client="${1:-}" origin_pane="${2:-}" rezoom_pane="${3:-}"
  load_active_theme

  # Tag the floating pane before fzf's initial preview runs so previews resolve the underlying pane.
  if [[ -n "${TMUX_PANE:-}" ]]; then
    tmux \
      set-option -p -t "$TMUX_PANE" @session_picker 1 \; \
      set-option -p -t "$TMUX_PANE" @session_picker_origin_pane "$origin_pane" \; \
      set-option -p -t "$TMUX_PANE" @session_picker_rezoom "$rezoom_pane" 2>/dev/null || true
  fi

  # Avoid zsh startup overhead on every preview / bind command.
  export SHELL="/bin/bash"

  local expanded_file
  expanded_file="$(mktemp "${TMPDIR:-/tmp}/tmux-session-picker.XXXXXX")"
  PICKER_STATE_FILE="$expanded_file"
  trap 'rm -f "${PICKER_STATE_FILE:-}" "${PICKER_STATE_FILE:-}.tmp" "${PICKER_STATE_FILE:-}.target" "${PICKER_STATE_FILE:-}.uncollapsed" "${PICKER_STATE_FILE:-}.uncollapsed.tmp"' EXIT

  local color_spec
  color_spec="${BASE_SCHEME}"
  color_spec+=",bg:${THM_MANTLE},fg:${THM_FG}"
  color_spec+=",bg+:${THM_SURFACE_1},fg+:${THM_FG}:bold"
  color_spec+=",gutter:${THM_MANTLE},pointer:${THM_LAVENDER}"
  color_spec+=",prompt:${THM_LAVENDER}:bold,query:${THM_FG},ghost:${THM_OVERLAY_1}"
  color_spec+=",hl:${THM_LAVENDER}:bold,hl+:${THM_LAVENDER}:bold"
  color_spec+=",info:${THM_OVERLAY_1},spinner:${THM_LAVENDER}"
  color_spec+=",header:${THM_FG},header-border:${THM_SURFACE_1}"
  color_spec+=",input-border:${THM_SURFACE_1},footer-border:${THM_SURFACE_1},footer:${THM_SUBTEXT_0}"
  color_spec+=",preview-bg:#${TERM_BG},preview-fg:#${TERM_FG},preview-border:${THM_SURFACE_1}"
  color_spec+=",preview-scrollbar:${THM_SURFACE_2},scrollbar:${THM_SURFACE_2}"

  local init_header init_footer init_list cur_info cur_sid cur_sname init_pos
  init_header="$(header_text)"
  init_footer="$(footer_text 0)"
  init_list="$(list_items "$client" "$expanded_file" 0)"
  cur_info="$(client_query "$client" "#{session_id}${SEP}#{session_name}")"
  IFS="$SEP" read -r cur_sid cur_sname <<< "$cur_info"
  init_pos="$(printf '%s\n' "$init_list" | WANT_SID="$cur_sid" awk -F'\t' '$1 == "session" && $2 == ENVIRON["WANT_SID"] { print NR; exit }')"
  if [[ -z "$init_pos" && "$cur_sname" == */* ]]; then
    local anc="$cur_sname"
    while [[ -z "$init_pos" && "$anc" == */* ]]; do
      anc="${anc%/*}"
      init_pos="$(printf '%s\n' "$init_list" | WANT_TARGET="$anc" awk -F'\t' '$1 == "folder" && $2 == ENVIRON["WANT_TARGET"] { print NR; exit }')"
    done
  fi
  init_pos="${init_pos:-1}"

  local selected=""
  selected="$(
    { if [[ -n "$init_list" ]]; then printf '%s\n' "$init_list"; fi; } | fzf \
      --sync \
      --ansi \
      --no-input \
      --delimiter=$'\t' \
      --with-nth=4.. \
      --layout=reverse \
      --border=none \
      --padding=0,1 \
      --header-first \
      --header="$init_header" \
      --header-border=line \
      --input-border=line \
      --footer-border=line \
      --preview-window='right:58%:border-line' \
      --info=inline-right \
      --gutter=' ' \
      --pointer='▎' \
      --prompt='Sessions ❯ ' \
      --ghost='filter sessions & windows...' \
      --footer="$init_footer" \
      --color="$color_spec" \
      --preview="'$SCRIPT_PATH' preview {1} {2} '$client'" \
      --bind="start:pos($init_pos)" \
      --bind="resize:transform('$SCRIPT_PATH' post-mutate '$client' '$expanded_file')" \
      --bind="j:down,k:up,g:first,G:last,q:abort" \
      --bind="enter:transform('$SCRIPT_PATH' handle-enter {1} {2} '$client' '$expanded_file')" \
      --bind="tab:transform('$SCRIPT_PATH' tree-action toggle-all {1} {2} {3} '$client' '$expanded_file')" \
      --bind="space:transform('$SCRIPT_PATH' tree-action toggle {1} {2} {3} '$client' '$expanded_file')" \
      --bind="h:transform('$SCRIPT_PATH' tree-action left {1} {2} {3} '$client' '$expanded_file')" \
      --bind="left:transform('$SCRIPT_PATH' tree-action left {1} {2} {3} '$client' '$expanded_file')" \
      --bind="l:transform('$SCRIPT_PATH' tree-action right {1} {2} {3} '$client' '$expanded_file')" \
      --bind="right:transform('$SCRIPT_PATH' tree-action right {1} {2} {3} '$client' '$expanded_file')" \
      --bind="/:transform('$SCRIPT_PATH' enter-search '$client' '$expanded_file')" \
      --bind="i:transform('$SCRIPT_PATH' enter-search '$client' '$expanded_file')" \
      --bind="esc:transform('$SCRIPT_PATH' handle-esc '$client' '$expanded_file')" \
      --bind="ctrl-n:execute('$SCRIPT_PATH' prompt-new '$client' '$expanded_file' {1} {2} {3} {q})+transform('$SCRIPT_PATH' post-new '$client' '$expanded_file')" \
      --bind="ctrl-r:execute('$SCRIPT_PATH' prompt-rename {1} {2} {3})+transform('$SCRIPT_PATH' post-mutate '$client' '$expanded_file')" \
      --bind="ctrl-x:execute('$SCRIPT_PATH' prompt-kill {1} {2} {3} '$client')+transform('$SCRIPT_PATH' post-mutate '$client' '$expanded_file')"
  )" || true

  local target="" sname=""
  if [[ -r "${expanded_file}.target" ]]; then
    target="$(cat "${expanded_file}.target")"
  elif [[ -n "$selected" ]]; then
    local kind=""
    IFS=$'\t' read -r kind target sname _ <<< "$selected"
    if [[ "$kind" == "folder" ]]; then
      target=""
    fi
  fi

  # Expand the target session's ancestor folders so it is visible when the browser opens next.
  if [[ -n "$target" && "$sname" == */* ]]; then
    uncollapse_ancestors "$sname"
  fi

  local fp="${TMUX_PANE:-}"
  if [[ -n "$fp" ]]; then
    local closing
    closing="$(tmux display-message -t "$fp" -p '#{@session_picker_closing}' 2>/dev/null || true)"
    if [[ "$closing" == "1" ]]; then
      return 0
    fi
    tmux set-option -p -t "$fp" @session_picker_closing 1 2>/dev/null || true
  fi

  if [[ -n "$rezoom_pane" && -n "$fp" ]]; then
    # Restore zoom from outside the pane so resize-pane -Z runs only after the floating pane is gone.
    local fin_cmd
    printf -v fin_cmd '%q finish %q %q %q %q' "$SCRIPT_PATH" "$fp" "$client" "$target" "$rezoom_pane"
    tmux run-shell -b "$fin_cmd" 2>/dev/null || true
    return 0
  fi

  if [[ -n "$target" ]]; then
    if [[ -n "$client" ]]; then
      tmux switch-client -c "$client" -t "$target"
    else
      tmux switch-client -t "$target"
    fi
  fi
}

LOCK_DIR=""

lock_dir_for_client() {
  local client="${1:-default}"
  local safe="${client//[^A-Za-z0-9._-]/_}"
  printf '%s/tmux-session-picker-lock-%s' "${TMPDIR:-/tmp}" "$safe"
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

close_picker_pane() {
  local fp="$1" rezoom_override="${2:-}"
  local rezoom_pane="$rezoom_override"
  if [[ -z "$rezoom_pane" && -n "$fp" ]]; then
    rezoom_pane="$(tmux display-message -t "$fp" -p '#{@session_picker_rezoom}' 2>/dev/null || true)"
  fi
  if [[ -n "$fp" ]]; then
    tmux set-option -p -t "$fp" @session_picker_closing 1 2>/dev/null || true
    tmux kill-pane -t "$fp" 2>/dev/null || true
  fi
  restore_zoom "$rezoom_pane"
}

check_focus() {
  local fp="${1:-}" client="${2:-}"
  [[ -n "$fp" ]] || return 0

  local info
  info="$(tmux display-message -t "$fp" -p "#{pane_active}${SEP}#{window_active}${SEP}#{session_id}${SEP}#{@session_picker_closing}" 2>/dev/null || true)"
  [[ -n "$info" ]] || return 0

  local pactive wactive psid closing
  IFS="$SEP" read -r pactive wactive psid closing <<< "$info"
  [[ "$closing" != "1" ]] || return 0

  local csid=""
  if [[ -n "$client" ]]; then
    csid="$(tmux display-message -c "$client" -p '#{session_id}' 2>/dev/null || true)"
  else
    csid="$psid"
  fi

  # Outer terminal focus loss (such as Cmd-Tab) triggers pane-focus-out while the picker
  # stays active in the client's current window, so keep it open in that case.
  if [[ "$pactive" == "1" && "$wactive" == "1" && "$psid" == "$csid" ]]; then
    return 0
  fi

  local lockdir
  lockdir="$(lock_dir_for_client "$client")"
  acquire_lock "$lockdir" || return 0
  closing="$(tmux display-message -t "$fp" -p '#{@session_picker_closing}' 2>/dev/null || true)"
  if [[ "$closing" != "1" ]]; then
    close_picker_pane "$fp"
  fi
  release_lock
}

finish_picker() {
  local fp="${1:-}" client="${2:-}" target="${3:-}" rezoom_pane="${4:-}"
  local lockdir
  lockdir="$(lock_dir_for_client "$client")"
  acquire_lock "$lockdir" || true

  close_picker_pane "$fp" "$rezoom_pane"
  if [[ -n "$target" ]]; then
    if [[ -n "$client" ]]; then
      tmux switch-client -c "$client" -t "$target" 2>/dev/null || true
    else
      tmux switch-client -t "$target" 2>/dev/null || true
    fi
  fi
  release_lock
}

# Toggle the session browser in a floating pane so status-bar clicks can dismiss it.
# Modal display-popup overlays discard clicks outside the popup box.
open_popup() {
  local client="${1:-}"
  if ! command -v fzf >/dev/null 2>&1; then
    tmux choose-tree -Zs
    return
  fi

  local lockdir
  lockdir="$(lock_dir_for_client "$client")"
  acquire_lock "$lockdir" || return 0

  local cur_info
  cur_info="$(client_query "$client" "#{session_id}${SEP}#{window_id}${SEP}#{pane_id}${SEP}#{window_width}${SEP}#{window_height}${SEP}#{window_zoomed_flag}${SEP}#{pane_current_path}")"
  if [[ -z "$cur_info" ]]; then
    release_lock
    return 0
  fi

  local cur_sid cur_wid origin_pane ww wh wzoomed origin_path
  IFS="$SEP" read -r cur_sid cur_wid origin_pane ww wh wzoomed origin_path <<< "$cur_info"

  # Close any open picker pane in the current window (toggle off) and clean up stray ones for this client.
  local closed_in_current=0
  local pid pwid pclient
  while IFS="$SEP" read -r pid pwid pclient; do
    [[ -n "$pid" ]] || continue
    if [[ "$pwid" == "$cur_wid" ]]; then
      close_picker_pane "$pid"
      closed_in_current=1
    elif [[ -n "$client" && "$pclient" == "$client" ]]; then
      close_picker_pane "$pid"
    fi
  done < <(tmux list-panes -a -F "#{pane_id}${SEP}#{window_id}${SEP}#{@session_picker_client}${SEP}#{@session_picker}" 2>/dev/null \
    | awk -F"$SEP" '$4 == "1" { print $1 FS $2 FS $3 }')

  if (( closed_in_current == 1 )); then
    release_lock
    return 0
  fi

  load_active_theme

  # tmux 3.7 crashes if a floating pane is created on an already-zoomed window and later killed,
  # so unzoom first and restore zoom on close.
  local rezoom_pane=""
  if [[ "$wzoomed" == "1" ]]; then
    rezoom_pane="$origin_pane"
    tmux resize-pane -Z -t "$origin_pane" 2>/dev/null || true
  fi

  # Centered 82% x 76% interior size, leaving 2 cells each for the 1-cell border.
  local w=$(( (ww * 82) / 100 - 2 ))
  local h=$(( (wh * 76) / 100 - 2 ))
  if (( w > ww - 2 )); then w=$((ww - 2)); fi
  if (( h > wh - 2 )); then h=$((wh - 2)); fi
  if (( w < 1 )); then w=1; fi
  if (( h < 1 )); then h=1; fi
  local x=$(( (ww - (w + 2)) / 2 ))
  local y=$(( (wh - (h + 2)) / 2 ))
  if (( x < 0 )); then x=0; fi
  if (( y < 0 )); then y=0; fi

  local run_cmd fp=""
  printf -v run_cmd '%q run %q %q %q' "$SCRIPT_PATH" "$client" "$origin_pane" "$rezoom_pane"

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
    local popup_args=(
      -x C -y C
      -w 82% -h 76%
      -b rounded
      -T "#[align=centre,bold] Session Browser "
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
    set-option -p -t "$fp" @session_picker 1 \; \
    set-option -p -t "$fp" @session_picker_client "$client" \; \
    set-option -p -t "$fp" @session_picker_origin_pane "$origin_pane" \; \
    set-option -p -t "$fp" @session_picker_rezoom "$rezoom_pane" \; \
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
    run_picker "${1:-}" "${2:-}" "${3:-}"
    ;;
  check-focus)
    check_focus "${1:-}" "${2:-}"
    ;;
  finish)
    finish_picker "${1:-}" "${2:-}" "${3:-}" "${4:-}"
    ;;
  list)
    list_items "${1:-}" "${2:-}" "${3:-0}"
    ;;
  preview)
    render_preview "${1:-}" "${2:-}" "${3:-}"
    ;;
  enter-search)
    enter_search "${1:-}" "${2:-}"
    ;;
  handle-esc)
    handle_esc "${1:-}" "${2:-}"
    ;;
  handle-enter)
    handle_enter "${1:-}" "${2:-}" "${3:-}" "${4:-}"
    ;;
  tree-action|folder-action)
    tree_action "${1:-}" "${2:-}" "${3:-}" "${4:-}" "${5:-}" "${6:-}"
    ;;
  prompt-new)
    prompt_new "${1:-}" "${2:-}" "${3:-}" "${4:-}" "${5:-}" "${6:-}"
    ;;
  post-new)
    post_new "${1:-}" "${2:-}"
    ;;
  post-mutate)
    post_mutate "${1:-}" "${2:-}"
    ;;
  prompt-rename)
    prompt_rename "${1:-}" "${2:-}" "${3:-}"
    ;;
  prompt-kill)
    prompt_kill "${1:-}" "${2:-}" "${3:-}" "${4:-}"
    ;;
  *)
    echo "Usage: $0 {open|toggle|run|check-focus|finish|list|preview|enter-search|handle-esc|handle-enter|tree-action|prompt-new|post-new|post-mutate|prompt-rename|prompt-kill}" >&2
    exit 1
    ;;
esac
