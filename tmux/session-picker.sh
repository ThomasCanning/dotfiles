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
  local ts="$1"
  local now diff
  now="$(date +%s)"
  diff=$((now - ts))
  if (( diff < 60 )); then
    printf 'just now'
  elif (( diff < 3600 )); then
    printf '%dm ago' $((diff / 60))
  elif (( diff < 86400 )); then
    printf '%dh ago' $((diff / 3600))
  else
    printf '%dd ago' $((diff / 86400))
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
  local mode="$1"
  local title="Sessions"
  if [[ "$mode" == "windows" ]]; then
    title="Windows"
  fi
  printf '%s%s%s%s  %s·  / search%s' \
    "$C_BOLD" "$C_LAVENDER" "$title" "$C_RESET" \
    "$C_OVERLAY" "$C_RESET"
}

footer_text() {
  local mode="$1" search="${2:-0}"
  local toggle_col="windows  "
  if [[ "$mode" == "windows" ]]; then
    toggle_col="sessions "
  fi
  if [[ "$search" == "1" ]]; then
    printf '%s⏎%s switch   %stab%s %s %sesc%s browse\n%s^n%s new     %s^r%s rename     %s^x%s kill' \
      "$C_LAVENDER" "$C_SUBTEXT" \
      "$C_LAVENDER" "$C_SUBTEXT" "$toggle_col" \
      "$C_LAVENDER" "$C_SUBTEXT" \
      "$C_LAVENDER" "$C_SUBTEXT" \
      "$C_LAVENDER" "$C_SUBTEXT" \
      "$C_LAVENDER" "$C_SUBTEXT"
    return
  fi
  printf '%sj/k%s move   %s/%s search   %stab%s %s\n%s^n%s new     %s^r%s rename  %s^x%s kill  %sq%s quit' \
    "$C_LAVENDER" "$C_SUBTEXT" \
    "$C_LAVENDER" "$C_SUBTEXT" \
    "$C_LAVENDER" "$C_SUBTEXT" "$toggle_col" \
    "$C_LAVENDER" "$C_SUBTEXT" \
    "$C_LAVENDER" "$C_SUBTEXT" \
    "$C_LAVENDER" "$C_SUBTEXT" \
    "$C_LAVENDER" "$C_SUBTEXT"
}

list_items() {
  local client="$1" mode_file="$2"
  load_active_theme

  local mode="sessions"
  if [[ -r "$mode_file" ]]; then
    mode="$(tr -d '[:space:]' < "$mode_file")"
  fi

  local cur_sid cur_wid
  cur_sid="$(client_query "$client" '#{session_id}')"
  cur_wid="$(client_query "$client" '#{window_id}')"

  if [[ "$mode" == "windows" ]]; then
    local rows=()
    local max_prefix=10
    local act sid sname wid widx wname wact states
    while IFS="$SEP" read -r act sid sname wid widx wname wact states; do
      [[ -n "$sid" ]] || continue
      local prio=1
      if [[ "$sid" == "$cur_sid" ]]; then
        prio=0
      fi
      # Invert activity so ascending sort puts newest sessions first, while window index stays ascending.
      local inv_act=$((9999999999 - act))
      local prefix="${sname}:${widx}"
      if (( ${#prefix} > max_prefix )); then
        max_prefix="${#prefix}"
      fi
      rows+=("$(printf '%d%s%010d%s%05d%s%s%s%s%s%s%s%s%s%s%s%s%s%s' \
        "$prio" "$SEP" "$inv_act" "$SEP" "$widx" "$SEP" \
        "$sid" "$SEP" "$sname" "$SEP" "$wid" "$SEP" "$widx" "$SEP" "$wname" "$SEP" "$wact" "$SEP" "$states")")
    done < <(tmux list-windows -a -F "#{session_activity}${SEP}#{session_id}${SEP}#{session_name}${SEP}#{window_id}${SEP}#{window_index}${SEP}#{window_name}${SEP}#{window_active}${SEP}#{P:#{@claude_state} }" 2>/dev/null || true)

    if (( ${#rows[@]} == 0 )); then
      return
    fi
    if (( max_prefix > 22 )); then
      max_prefix=22
    fi

    local sorted_row _p _ia _wi
    while IFS="$SEP" read -r _p _ia _wi sid sname wid widx wname wact states; do
      local dot="  "
      if [[ "$wid" == "$cur_wid" ]]; then
        dot="${C_LAVENDER}● ${C_RESET}"
      fi

      local prefix="${sname}:${widx}"
      local disp_prefix
      disp_prefix="$(truncate_str "$prefix" "$max_prefix")"
      local pad=$((max_prefix - ${#disp_prefix} + 2))
      local spaces
      spaces="$(printf '%*s' "$pad" '')"

      local prefix_colored
      if [[ "$disp_prefix" == *:* ]]; then
        local p_sess="${disp_prefix%:*}"
        local p_idx="${disp_prefix##*:}"
        prefix_colored="${C_SUBTEXT}${p_sess}${C_OVERLAY}:${p_idx}${C_RESET}"
      else
        prefix_colored="${C_SUBTEXT}${disp_prefix}${C_RESET}"
      fi

      local badge badge_col
      badge="$(claude_badge "$states")"
      if [[ -n "$badge" ]]; then
        badge_col="${badge} "
      else
        badge_col="  "
      fi

      local name_colored
      if [[ "$wid" == "$cur_wid" ]]; then
        name_colored="${C_BOLD}${C_LAVENDER}${wname}${C_RESET}"
      else
        name_colored="${C_FG}${wname}${C_RESET}"
      fi

      printf 'window\t%s:%s\t%s\t%s%s%s%s%s\n' \
        "$sid" "$wid" "$sname" "$dot" "$prefix_colored" "$spaces" "$badge_col" "$name_colored"
    done < <(printf '%s\n' "${rows[@]}" | LC_ALL=C sort)
    return
  fi

  # Sessions view
  local rows=()
  local max_name=12
  local act sid sname wcount attached states
  while IFS="$SEP" read -r act sid sname wcount attached states; do
    [[ -n "$sid" ]] || continue
    local prio=1
    if [[ "$sid" == "$cur_sid" ]]; then
      prio=0
    fi
    local inv_act=$((9999999999 - act))
    if (( ${#sname} > max_name )); then
      max_name="${#sname}"
    fi
    rows+=("$(printf '%d%s%010d%s%s%s%s%s%s%s%s%s%s' \
      "$prio" "$SEP" "$inv_act" "$SEP" \
      "$sid" "$SEP" "$sname" "$SEP" "$wcount" "$SEP" "$attached" "$SEP" "$states")")
  done < <(tmux list-sessions -F "#{session_activity}${SEP}#{session_id}${SEP}#{session_name}${SEP}#{session_windows}${SEP}#{session_attached}${SEP}#{W:#{P:#{@claude_state} }}" 2>/dev/null || true)

  if (( ${#rows[@]} == 0 )); then
    return
  fi
  if (( max_name > 24 )); then
    max_name=24
  fi

  local _p _ia
  while IFS="$SEP" read -r _p _ia sid sname wcount attached states; do
    local dot="  "
    if [[ "$sid" == "$cur_sid" ]]; then
      dot="${C_LAVENDER}● ${C_RESET}"
    elif (( attached > 0 )); then
      dot="${C_BLUE}○ ${C_RESET}"
    fi

    local disp_name
    disp_name="$(truncate_str "$sname" "$max_name")"
    local pad=$((max_name - ${#disp_name} + 2))
    local spaces
    spaces="$(printf '%*s' "$pad" '')"

    local name_colored
    if [[ "$sid" == "$cur_sid" ]]; then
      name_colored="${C_BOLD}${C_LAVENDER}${disp_name}${C_RESET}"
    else
      name_colored="${C_FG}${disp_name}${C_RESET}"
    fi

    local count_str
    count_str="$(printf '%2sw' "$wcount")"

    local badge badge_str=""
    badge="$(claude_badge "$states")"
    if [[ -n "$badge" ]]; then
      badge_str="  ${badge}"
    fi

    printf 'session\t%s\t%s\t%s%s%s%s%s%s%s\n' \
      "$sid" "$sname" "$dot" "$name_colored" "$spaces" "$C_OVERLAY" "$count_str" "$C_RESET" "$badge_str"
  done < <(printf '%s\n' "${rows[@]}" | LC_ALL=C sort)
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

render_preview() {
  local kind="$1" target="$2" client="${3:-}"
  [[ -n "$target" ]] || return
  load_active_theme

  local cols="${FZF_PREVIEW_COLUMNS:-60}"
  local lines="${FZF_PREVIEW_LINES:-28}"
  local rule
  rule="$(make_rule "$cols")"

  if [[ "$kind" == "window" ]]; then
    local wid="${target#*:}"
    local info
    info="$(tmux display-message -t "$target" -p "#{session_name}${SEP}#{window_index}${SEP}#{window_name}${SEP}#{window_panes}${SEP}#{pane_id}${SEP}#{pane_current_path}${SEP}#{P:#{@claude_state} }" 2>/dev/null || true)"
    [[ -n "$info" ]] || return

    local sname widx wname panes pane_id cur_path states
    IFS="$SEP" read -r sname widx wname panes pane_id cur_path states <<< "$info"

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

    printf ' %s%s%s:%s%s  %s%s%s%s\n' \
      "$C_BOLD" "$C_LAVENDER" "$sname" "$widx" "$C_RESET" \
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

  printf ' %s%s%s%s  %s·  %s %s  ·%s  %s\n' \
    "$C_BOLD" "$C_LAVENDER" "$sname" "$C_RESET" \
    "$C_OVERLAY" "$wcount" "$w_word" "$C_RESET" \
    "$status_str"
  printf '%s%s%s\n' "$C_SURFACE1" "$rule" "$C_RESET"

  local header_lines=2
  local active_pane="" active_widx="" active_wname=""
  local win_rows=()
  local widx wname wact pane_id cur_path states
  while IFS="$SEP" read -r widx wname wact pane_id cur_path states; do
    [[ -n "$widx" ]] || continue
    win_rows+=("${widx}${SEP}${wname}${SEP}${wact}${SEP}${pane_id}${SEP}${cur_path}${SEP}${states}")
    if [[ "$wact" == "1" || -z "$active_pane" ]]; then
      active_pane="$pane_id"
      active_widx="$widx"
      active_wname="$wname"
    fi
  done < <(tmux list-windows -t "$target" -F "#{window_index}${SEP}#{window_name}${SEP}#{window_active}${SEP}#{pane_id}${SEP}#{pane_current_path}${SEP}#{P:#{@claude_state} }" 2>/dev/null || true)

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

BROWSE_KEYS="j,k,g,G,q,/,i"

toggle_mode() {
  local client="$1" mode_file="$2"
  load_active_theme

  local cur="sessions" next="windows"
  if [[ -r "$mode_file" ]]; then
    cur="$(tr -d '[:space:]' < "$mode_file")"
  fi
  if [[ "$cur" == "windows" ]]; then
    next="sessions"
  fi
  printf '%s' "$next" > "$mode_file"

  local search="0" header_vis=""
  if [[ "${FZF_INPUT_STATE:-hidden}" == "enabled" ]]; then
    search="1"
    header_vis="+hide-header"
  fi

  local header prompt ghost footer
  header="$(header_text "$next")"
  if [[ "$next" == "windows" ]]; then
    prompt="Windows ❯ "
    ghost="filter windows..."
  else
    prompt="Sessions ❯ "
    ghost="filter sessions..."
  fi
  footer="$(footer_text "$next" "$search")"

  printf "reload('%s' list '%s' '%s')+change-header(%s)%s+change-prompt(%s)+change-ghost(%s)+change-footer(%s)\n" \
    "$SCRIPT_PATH" "$client" "$mode_file" "$header" "$header_vis" "$prompt" "$ghost" "$footer"
}

enter_search() {
  local mode_file="$1"
  load_active_theme

  local mode="sessions"
  if [[ -r "$mode_file" ]]; then
    mode="$(tr -d '[:space:]' < "$mode_file")"
  fi
  local footer
  footer="$(footer_text "$mode" 1)"

  printf 'hide-header+show-input+unbind(%s)+change-footer(%s)\n' "$BROWSE_KEYS" "$footer"
}

handle_esc() {
  local mode_file="$1"
  if [[ "${FZF_INPUT_STATE:-hidden}" != "enabled" ]]; then
    printf 'abort\n'
    return
  fi
  load_active_theme

  local mode="sessions"
  if [[ -r "$mode_file" ]]; then
    mode="$(tr -d '[:space:]' < "$mode_file")"
  fi
  local footer
  footer="$(footer_text "$mode" 0)"

  printf 'clear-query+hide-input+show-header+rebind(%s)+change-footer(%s)\n' "$BROWSE_KEYS" "$footer"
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
  local client="$1" mode_file="$2" prefill="${3:-}"
  load_active_theme

  local subtitle="Enter to create & switch · Esc to cancel"
  while true; do
    local name
    if ! name="$(read_themed_input "New Session" "$subtitle" "$prefill")"; then
      return 0
    fi
    # Trim leading/trailing spaces
    name="$(printf '%s' "$name" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
    [[ -n "$name" ]] || return 0

    if tmux has-session -t "=$name" 2>/dev/null; then
      subtitle="Session '$name' already exists — choose another name (Esc to cancel)"
      prefill="$name"
      continue
    fi

    tmux new-session -d -s "$name"
    if [[ -n "$client" ]]; then
      tmux switch-client -c "$client" -t "=$name"
    else
      tmux switch-client -t "=$name"
    fi
    : > "${mode_file}.done"
    return 0
  done
}

post_new() {
  local client="$1" mode_file="$2"
  if [[ -f "${mode_file}.done" ]]; then
    printf 'abort\n'
  else
    printf "reload('%s' list '%s' '%s')\n" "$SCRIPT_PATH" "$client" "$mode_file"
  fi
}

prompt_rename() {
  local kind="$1" target="$2" sname="$3"
  [[ -n "$target" ]] || return 0
  load_active_theme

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

  local subtitle="Enter to save · Esc to cancel"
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
    if tmux has-session -t "=$new_name" 2>/dev/null; then
      subtitle="Session '$new_name' already exists — choose another name (Esc to cancel)"
      prefill="$new_name"
      continue
    fi
    tmux rename-session -t "$target" "$new_name" 2>/dev/null || true
    tmux refresh-client -S 2>/dev/null || true
    return 0
  done
}

prompt_kill() {
  local kind="$1" target="$2" sname="$3" client="$4"
  [[ -n "$target" ]] || return 0
  load_active_theme

  if [[ "$kind" == "window" ]]; then
    local sid="${target%%:*}"
    local wid="${target#*:}"
    local winfo swins
    winfo="$(tmux display-message -t "$target" -p "#{window_index}: #{window_name} (#{window_panes} pane#{?#{==:#{window_panes},1},,s})" 2>/dev/null || true)"
    [[ -n "$winfo" ]] || return 0
    swins="$(tmux display-message -t "$sid" -p '#{session_windows}' 2>/dev/null || echo 1)"
    if [[ "$swins" == "1" ]]; then
      winfo="${winfo} · last window in session"
    fi
    if read_confirm_key "Kill window in '$sname'?" "$winfo"; then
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
    local cur_sid
    cur_sid="$(client_query "$client" '#{session_id}')"
    # Switch to the most recently active remaining session before destroying the active one.
    if [[ "$target" == "$cur_sid" ]] && (( total_sessions > 1 )); then
      local other
      other="$(tmux list-sessions -F "#{session_activity} #{session_id}" 2>/dev/null | sort -rn | awk -v cur="$target" '$2 != cur { print $2; exit }' || true)"
      if [[ -n "$other" ]]; then
        if [[ -n "$client" ]]; then
          tmux switch-client -c "$client" -t "$other" 2>/dev/null || true
        else
          tmux switch-client -t "$other" 2>/dev/null || true
        fi
      fi
    fi
    tmux kill-session -t "$target" 2>/dev/null || true
  fi
}

run_picker() {
  local client="${1:-}"
  load_active_theme

  # Avoid zsh startup overhead on every preview / bind command.
  export SHELL="/bin/bash"

  local mode_file
  mode_file="$(mktemp "${TMPDIR:-/tmp}/tmux-session-picker.XXXXXX")"
  PICKER_MODE_FILE="$mode_file"
  trap 'rm -f "${PICKER_MODE_FILE:-}" "${PICKER_MODE_FILE:-}.done"' EXIT
  printf 'sessions' > "$mode_file"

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

  local init_header init_footer
  init_header="$(header_text sessions)"
  init_footer="$(footer_text sessions 0)"

  local selected=""
  selected="$(
    list_items "$client" "$mode_file" | fzf \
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
      --ghost='filter sessions...' \
      --footer="$init_footer" \
      --color="$color_spec" \
      --preview="'$SCRIPT_PATH' preview {1} {2} '$client'" \
      --bind="j:down,k:up,g:first,G:last,q:abort" \
      --bind="/:transform('$SCRIPT_PATH' enter-search '$mode_file')" \
      --bind="i:transform('$SCRIPT_PATH' enter-search '$mode_file')" \
      --bind="esc:transform('$SCRIPT_PATH' handle-esc '$mode_file')" \
      --bind="tab:transform('$SCRIPT_PATH' toggle-mode '$client' '$mode_file')" \
      --bind="ctrl-n:execute('$SCRIPT_PATH' prompt-new '$client' '$mode_file' {q})+transform('$SCRIPT_PATH' post-new '$client' '$mode_file')" \
      --bind="ctrl-r:execute('$SCRIPT_PATH' prompt-rename {1} {2} {3})+reload('$SCRIPT_PATH' list '$client' '$mode_file')" \
      --bind="ctrl-x:execute('$SCRIPT_PATH' prompt-kill {1} {2} {3} '$client')+reload('$SCRIPT_PATH' list '$client' '$mode_file')"
  )" || true

  [[ -n "$selected" ]] || return 0

  local kind target
  IFS=$'\t' read -r kind target _ <<< "$selected"
  [[ -n "$target" ]] || return 0

  if [[ -n "$client" ]]; then
    tmux switch-client -c "$client" -t "$target"
  else
    tmux switch-client -t "$target"
  fi
}

open_popup() {
  local client="${1:-}"
  if ! command -v fzf >/dev/null 2>&1; then
    tmux choose-tree -Zs
    return
  fi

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
}

cmd="${1:-open}"
shift || true

case "$cmd" in
  open)
    open_popup "${1:-}"
    ;;
  run)
    run_picker "${1:-}"
    ;;
  list)
    list_items "${1:-}" "${2:-}"
    ;;
  preview)
    render_preview "${1:-}" "${2:-}" "${3:-}"
    ;;
  toggle-mode)
    toggle_mode "${1:-}" "${2:-}"
    ;;
  enter-search)
    enter_search "${1:-}"
    ;;
  handle-esc)
    handle_esc "${1:-}"
    ;;
  prompt-new)
    prompt_new "${1:-}" "${2:-}" "${3:-}"
    ;;
  post-new)
    post_new "${1:-}" "${2:-}"
    ;;
  prompt-rename)
    prompt_rename "${1:-}" "${2:-}" "${3:-}"
    ;;
  prompt-kill)
    prompt_kill "${1:-}" "${2:-}" "${3:-}" "${4:-}"
    ;;
  *)
    echo "Usage: $0 {open|run|list|preview|toggle-mode|prompt-new|prompt-rename|prompt-kill}" >&2
    exit 1
    ;;
esac
