#!/usr/bin/env bash
set -euo pipefail

export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT_PATH="$SCRIPT_DIR/$(basename "${BASH_SOURCE[0]}")"
NAV_SCRIPT="$SCRIPT_DIR/lib/session_nav.sh"
# shellcheck source=lib/floating.sh
source "$SCRIPT_DIR/lib/floating.sh"

STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}"
COLLAPSED_FILE="$STATE_DIR/tmux-session-folders-collapsed"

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
    printf "Name cannot start with '/' · Esc to cancel"
    return 1
  fi
  if [[ "$name" == */ ]]; then
    printf "Add a name after '%s' · Esc" "$name"
    return 1
  fi
  if [[ "$name" == */* ]]; then
    local slashes
    slashes="$(count_slashes "$name")"
    if (( slashes > 2 )); then
      printf "Max 3 nesting levels (2 '/') · Esc"
      return 1
    fi
    local rest="$name" seg trimmed
    while [[ "$rest" == */* ]]; do
      seg="${rest%%/*}"
      rest="${rest#*/}"
      trimmed="$(printf '%s' "$seg" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
      if [[ -z "$trimmed" ]]; then
        printf "Empty folder segment not allowed · Esc"
        return 1
      fi
    done
    trimmed="$(printf '%s' "$rest" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
    if [[ -z "$trimmed" ]]; then
      printf "Empty folder segment not allowed · Esc"
      return 1
    fi
  fi
  return 0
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

list_items_raw() {
  local client="$1" expanded_file="$2" search="${3:-0}"
  load_active_theme

  local cur_sid cur_wid
  cur_sid="$(client_query "$client" '#{session_id}')"
  cur_wid="$(client_query "$client" '#{window_id}')"

  local raw_sessions raw_windows=""
  raw_sessions="$(tmux list-sessions -F "#{session_activity}${SEP}#{session_id}${SEP}#{session_name}${SEP}#{session_attached}${SEP}#{W:#{P:#{@claude_state} }}" 2>/dev/null || true)"
  if [[ -z "$raw_sessions" ]]; then
    if [[ "$search" == "0" && -n "$expanded_file" ]]; then
      : > "${expanded_file}.items"
    fi
    return
  fi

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

  if [[ "$search" == "0" && -n "$expanded_file" ]]; then
    local tmp="${expanded_file}.items.tmp"
    RAW_SESSIONS="$raw_sessions" RAW_WINDOWS="$raw_windows" python3 "$SCRIPT_DIR/lib/session_tree.py" \
        "$cur_sid" "$cur_wid" "$search" "$COLLAPSED_FILE" "$expanded_file" "$list_w" \
        "$C_RESET" "$C_BOLD" "$C_FG" "$C_LAVENDER" "$C_SUBTEXT" "$C_OVERLAY" \
        "$C_RED" "$C_YELLOW" "$C_GREEN" "$C_BLUE" > "$tmp"
    mv -f "$tmp" "${expanded_file}.items"
    cat "${expanded_file}.items"
  else
    RAW_SESSIONS="$raw_sessions" RAW_WINDOWS="$raw_windows" python3 "$SCRIPT_DIR/lib/session_tree.py" \
        "$cur_sid" "$cur_wid" "$search" "$COLLAPSED_FILE" "$expanded_file" "$list_w" \
        "$C_RESET" "$C_BOLD" "$C_FG" "$C_LAVENDER" "$C_SUBTEXT" "$C_OVERLAY" \
        "$C_RED" "$C_YELLOW" "$C_GREEN" "$C_BLUE"
  fi
}

list_items() {
  local client="$1" expanded_file="$2" search="${3:-0}" pos="${4:-1}"
  if [[ "$search" == "1" ]]; then
    list_items_raw "$client" "$expanded_file" 1
    return
  fi
  if [[ -n "$expanded_file" ]]; then
    list_items_raw "$client" "$expanded_file" 0 >/dev/null
    "$NAV_SCRIPT" render "$expanded_file" "$pos"
  else
    load_active_theme
    list_items_raw "$client" "" 0 | \
      C_RESET="$C_RESET" C_BOLD="$C_BOLD" C_LAVENDER="$C_LAVENDER" C_OVERLAY="$C_OVERLAY" \
      "$NAV_SCRIPT" render - "$pos"
  fi
}

# Resolve a window's underlying pane when a floating popup is active in that window.
resolve_real_pane() {
  local wtarget="$1" pane_id="$2" cur_path="$3" is_floating="$4" origin_pane="$5"
  if [[ "$is_floating" != "1" ]]; then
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
  fallback="$(tmux list-panes -t "$wtarget" -F "#{pane_id}${SEP}#{pane_current_path}${SEP}#{pane_floating_flag}" 2>/dev/null \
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
    done < <(tmux list-sessions -F "#{session_activity}${SEP}#{session_id}${SEP}#{session_name}${SEP}#{session_windows}${SEP}#{session_attached}${SEP}#{pane_id}${SEP}#{window_index}${SEP}#{window_name}${SEP}#{pane_current_path}${SEP}#{W:#{P:#{@claude_state} }}${SEP}#{window_id}${SEP}#{pane_floating_flag}${SEP}#{@floating_origin_pane}" 2>/dev/null || true)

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
    info="$(tmux display-message -t "$target" -p "#{session_name}${SEP}#{window_index}${SEP}#{window_name}${SEP}#{window_panes}${SEP}#{pane_id}${SEP}#{pane_current_path}${SEP}#{P:#{@claude_state} }${SEP}#{pane_floating_flag}${SEP}#{@floating_origin_pane}" 2>/dev/null || true)"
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
  done < <(tmux list-windows -t "$target" -F "#{window_id}${SEP}#{window_index}${SEP}#{window_name}${SEP}#{window_active}${SEP}#{pane_id}${SEP}#{pane_current_path}${SEP}#{P:#{@claude_state} }${SEP}#{pane_floating_flag}${SEP}#{@floating_origin_pane}" 2>/dev/null || true)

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

BROWSE_KEYS="j,k,h,l,g,G,q,/,i,space,0,1,2,3,4,5,6,7,8,9"

emit_with_clear_count() {
  local expanded_file="$1" actions="${2:-}"
  if [[ -n "$expanded_file" && -s "${expanded_file}.count" ]]; then
    rm -f "${expanded_file}.count"
    load_active_theme
    local ch="change-header($(header_text))"
    if [[ -n "$actions" ]]; then
      printf '%s+%s\n' "$ch" "$actions"
    else
      printf '%s\n' "$ch"
    fi
  elif [[ -n "$actions" ]]; then
    printf '%s\n' "$actions"
  fi
}

find_item_pos() {
  local client="$1" expanded_file="$2" want_kind="$3" want_target="$4"
  local pos
  pos="$(list_items_raw "$client" "$expanded_file" 0 | WANT_KIND="$want_kind" WANT_TARGET="$want_target" awk -F'\t' '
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
  list_out="$(list_items_raw "$client" "$expanded_file" 0)"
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
  rm -f "${expanded_file}.count"

  local header footer
  header="$(header_text)"
  footer="$(footer_text 1)"

  printf "change-header(%s)+hide-header+show-input+unbind(%s)+change-footer(%s)+reload-sync('%s' list '%s' '%s' 1)\n" \
    "$header" "$BROWSE_KEYS" "$footer" "$SCRIPT_PATH" "$client" "$expanded_file"
}

handle_esc() {
  local client="$1" expanded_file="$2"
  if [[ "${FZF_INPUT_STATE:-hidden}" != "enabled" ]]; then
    if [[ -n "$expanded_file" && -s "${expanded_file}.count" ]]; then
      emit_with_clear_count "$expanded_file"
      return
    fi
    printf 'abort\n'
    return
  fi
  load_active_theme
  rm -f "${expanded_file}.count"

  local header footer pos
  header="$(header_text)"
  footer="$(footer_text 0)"
  pos="$(current_session_pos "$client" "$expanded_file")"

  printf "clear-query+wait+hide-input+show-header+change-header(%s)+rebind(%s)+change-footer(%s)+reload-sync('%s' render '%s' '%s')+wait+pos(%s)\n" \
    "$header" "$BROWSE_KEYS" "$footer" "$NAV_SCRIPT" "$expanded_file" "$pos" "$pos"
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
    emit_with_clear_count "$expanded_file" \
      "reload-sync('${NAV_SCRIPT}' render '${expanded_file}' '${pos}')+wait+pos(${pos})"
    return
  fi

  if [[ "$kind" == "session" || "$kind" == "window" ]]; then
    rm -f "${expanded_file}.count"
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

  local actions=""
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

      (( ${#all_sids[@]} > 0 )) || { emit_with_clear_count "$expanded_file"; return 0; }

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
      new_list="$(list_items_raw "$client" "$expanded_file" 0)"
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

      actions="reload-sync('${NAV_SCRIPT}' render '${expanded_file}' '${pos}')+wait+pos(${pos})"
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
        actions="reload-sync('${NAV_SCRIPT}' render '${expanded_file}' '${pos}')+wait+pos(${pos})"
      elif [[ "$kind" == "session" && -n "$target" ]]; then
        if is_session_expanded "$expanded_file" "$target"; then
          set_session_expanded "$expanded_file" "$target" 0
        else
          set_session_expanded "$expanded_file" "$target" 1
        fi
        local pos
        pos="$(find_item_pos "$client" "$expanded_file" "session" "$target")"
        actions="reload-sync('${NAV_SCRIPT}' render '${expanded_file}' '${pos}')+wait+pos(${pos})"
      fi
      ;;
    left)
      if [[ "$kind" == "window" && -n "$target" ]]; then
        local parent_sid="${target%%:*}"
        local pos
        pos="$(find_item_pos "$client" "$expanded_file" "session" "$parent_sid")"
        printf '%d\n' "$pos" > "${expanded_file}.pos"
        actions="pos(${pos})+reload-sync('${NAV_SCRIPT}' render '${expanded_file}' '${pos}')"
      elif [[ "$kind" == "session" && -n "$target" ]]; then
        if is_session_expanded "$expanded_file" "$target"; then
          set_session_expanded "$expanded_file" "$target" 0
          local pos
          pos="$(find_item_pos "$client" "$expanded_file" "session" "$target")"
          actions="reload-sync('${NAV_SCRIPT}' render '${expanded_file}' '${pos}')+wait+pos(${pos})"
        elif [[ "$name" == */* ]]; then
          local parent="${name%/*}"
          local pos
          pos="$(find_item_pos "$client" "$expanded_file" "folder" "$parent")"
          printf '%d\n' "$pos" > "${expanded_file}.pos"
          actions="pos(${pos})+reload-sync('${NAV_SCRIPT}' render '${expanded_file}' '${pos}')"
        fi
      elif [[ "$kind" == "folder" && -n "$target" ]]; then
        if ! is_folder_effectively_collapsed "$expanded_file" "$target"; then
          remove_temp_uncollapsed "$expanded_file" "$target"
          set_folder_collapsed "$target" 1
          local pos
          pos="$(find_item_pos "$client" "$expanded_file" "folder" "$target")"
          actions="reload-sync('${NAV_SCRIPT}' render '${expanded_file}' '${pos}')+wait+pos(${pos})"
        elif [[ "$target" == */* ]]; then
          local parent="${target%/*}"
          local pos
          pos="$(find_item_pos "$client" "$expanded_file" "folder" "$parent")"
          printf '%d\n' "$pos" > "${expanded_file}.pos"
          actions="pos(${pos})+reload-sync('${NAV_SCRIPT}' render '${expanded_file}' '${pos}')"
        fi
      fi
      ;;
    right)
      if [[ "$kind" == "folder" && -n "$target" ]]; then
        if is_folder_effectively_collapsed "$expanded_file" "$target"; then
          set_folder_collapsed "$target" 0
          local pos
          pos="$(find_item_pos "$client" "$expanded_file" "folder" "$target")"
          actions="reload-sync('${NAV_SCRIPT}' render '${expanded_file}' '${pos}')+wait+pos(${pos})"
        else
          actions="down"
        fi
      elif [[ "$kind" == "session" && -n "$target" ]]; then
        if ! is_session_expanded "$expanded_file" "$target"; then
          set_session_expanded "$expanded_file" "$target" 1
          local pos
          pos="$(find_item_pos "$client" "$expanded_file" "session" "$target")"
          actions="reload-sync('${NAV_SCRIPT}' render '${expanded_file}' '${pos}')+wait+pos(${pos})"
        else
          actions="down"
        fi
      fi
      ;;
  esac

  emit_with_clear_count "$expanded_file" "$actions"
}

post_mutate() {
  local client="$1" expanded_file="$2"
  if [[ "${FZF_INPUT_STATE:-hidden}" == "enabled" ]]; then
    rm -f "${expanded_file}.count"
    printf "reload-sync('%s' list '%s' '%s' 1)\n" "$SCRIPT_PATH" "$client" "$expanded_file"
    return
  fi
  local pos="${FZF_POS:-1}"
  emit_with_clear_count "$expanded_file" \
    "reload-sync('${SCRIPT_PATH}' list '${client}' '${expanded_file}' 0 '${pos}')"
}

# Open a child floating pane stacked over the Sessions browser so New Session, Rename,
# and Kill share the exact same widget as C-Space c / C-Space , / safe-kill and close on outside click.
open_modal_child() {
  local client="$1" parent_fp="$2" width="$3" title="$4" inner_cmd="$5"
  local chan="tmux-modal-$$-$RANDOM"
  local wrapped_cmd
  printf -v wrapped_cmd 'trap "tmux wait-for -S %q 2>/dev/null || true" EXIT; %s' "$chan" "$inner_cmd"
  floating_open \
    --kind modal-child \
    --client "$client" \
    --parent "$parent_fp" \
    --wait-chan "$chan" \
    --no-toggle \
    --width "$width" \
    --height 7 \
    --fallback-title "$title" \
    --cmd "$wrapped_cmd"
}

read_confirm_key() {
  local title="$1" detail="$2"
  python3 "$SCRIPT_DIR/lib/prompt_tui.py" confirm "$title" "$detail" "" "" "confirm"
}

prompt_new() {
  local client="$1" mode_file="$2" kind="${3:-}" target="${4:-}" item_name="${5:-}" query="${6:-}"

  local prefill=""
  if [[ -n "$query" ]]; then
    prefill="$query"
  elif [[ "$kind" == "folder" && -n "$target" ]]; then
    prefill="${target}/"
  elif [[ ( "$kind" == "session" || "$kind" == "window" ) && "$item_name" == */* ]]; then
    prefill="${item_name%/*}/"
  fi

  local subtitle="Enter to create · Esc to cancel"
  local is_err=0
  while true; do
    local name
    if ! name="$("$SCRIPT_DIR/window-prompt.sh" read-input "$subtitle" "$prefill" "folder/name to nest" "$is_err" "New Session")"; then
      return 0
    fi
    name="$(printf '%s' "$name" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
    [[ -n "$name" ]] || return 0

    local err
    if ! err="$(validate_session_name "$name")"; then
      subtitle="$err"
      is_err=1
      prefill="$name"
      continue
    fi

    if tmux has-session -t "=$name" 2>/dev/null; then
      subtitle="Session '$name' already exists · Esc"
      is_err=1
      prefill="$name"
      continue
    fi

    tmux new-session -d -s "$name"
    uncollapse_ancestors "$name"
    printf '=%s' "$name" > "${mode_file}.target"
    return 0
  done
}

prompt_new_popup() {
  local client="$1" mode_file="$2" parent_fp="${3:-}" kind="${4:-}" target="${5:-}" item_name="${6:-}" query="${7:-}"
  if [[ -n "$parent_fp" ]]; then
    local inner_cmd
    printf -v inner_cmd '%q prompt-new %q %q %q %q %q %q' \
      "$SCRIPT_PATH" "$client" "$mode_file" "$kind" "$target" "$item_name" "$query"
    open_modal_child "$client" "$parent_fp" 50 " New Session " "$inner_cmd"
  else
    prompt_new "$client" "$mode_file" "$kind" "$target" "$item_name" "$query"
  fi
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

    local subtitle="Renames ${count} sessions · Esc to cancel"
    if (( count == 1 )); then
      subtitle="Renames 1 session · Esc to cancel"
    fi
    local prefill="$target"
    local is_err=0
    while true; do
      local new_folder
      if ! new_folder="$("$SCRIPT_DIR/window-prompt.sh" read-input "$subtitle" "$prefill" "$target" "$is_err" "Rename Folder")"; then
        return 0
      fi
      new_folder="$(printf '%s' "$new_folder" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
      if [[ -z "$new_folder" || "$new_folder" == "$target" ]]; then
        return 0
      fi
      if [[ "$new_folder" == /* ]]; then
        subtitle="Folder cannot start with '/' · Esc"
        is_err=1
        prefill="$new_folder"
        continue
      fi
      if [[ "$new_folder" == */ ]]; then
        subtitle="Folder cannot end with '/' · Esc"
        is_err=1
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
        subtitle="Empty folder segment not allowed · Esc"
        is_err=1
        prefill="$new_folder"
        continue
      fi

      local new_slashes
      new_slashes="$(count_slashes "$new_folder")"
      if (( new_slashes + 1 + max_rel_slashes > 2 )); then
        if (( max_rel_slashes > 0 )); then
          subtitle="Has subfolders — '/' not allowed · Esc"
        else
          subtitle="Max 3 nesting levels allowed · Esc"
        fi
        is_err=1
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
        subtitle="Session '$collision' exists · Esc"
        is_err=1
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
    local winfo cur_wname default_name
    winfo="$(tmux display-message -t "$target" -p "#{window_name}${SEP}#{b:pane_current_path}" 2>/dev/null || true)"
    IFS="$SEP" read -r cur_wname default_name <<< "$winfo"
    [[ -n "$cur_wname" ]] || return 0

    local new_name
    if ! new_name="$("$SCRIPT_DIR/window-prompt.sh" read-input "Enter to save · Esc to cancel" "$cur_wname" "${default_name:-$cur_wname}" 0 "Rename Window")"; then
      return 0
    fi
    new_name="$(printf '%s' "$new_name" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
    if [[ -z "$new_name" ]]; then
      tmux set-window-option -t "$wid" automatic-rename on 2>/dev/null || true
      tmux refresh-client -S 2>/dev/null || true
      return 0
    fi
    if [[ "$new_name" != "$cur_wname" ]]; then
      tmux rename-window -t "$wid" "$new_name" 2>/dev/null || true
      tmux refresh-client -S 2>/dev/null || true
    fi
    return 0
  fi

  local subtitle="Enter to save · Esc to cancel"
  local prefill="$sname"
  local is_err=0
  while true; do
    local new_name
    if ! new_name="$("$SCRIPT_DIR/window-prompt.sh" read-input "$subtitle" "$prefill" "folder/name to group" "$is_err" "Rename Session")"; then
      return 0
    fi
    new_name="$(printf '%s' "$new_name" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
    if [[ -z "$new_name" || "$new_name" == "$sname" ]]; then
      return 0
    fi
    local err
    if ! err="$(validate_session_name "$new_name")"; then
      subtitle="$err"
      is_err=1
      prefill="$new_name"
      continue
    fi
    if tmux has-session -t "=$new_name" 2>/dev/null; then
      subtitle="Session '$new_name' already exists · Esc"
      is_err=1
      prefill="$new_name"
      continue
    fi
    tmux rename-session -t "$target" "$new_name" 2>/dev/null || true
    uncollapse_ancestors "$new_name"
    tmux refresh-client -S 2>/dev/null || true
    return 0
  done
}

prompt_rename_popup() {
  local client="$1" parent_fp="${2:-}" kind="${3:-}" target="${4:-}" sname="${5:-}"
  [[ -n "$target" ]] || return 0
  local title=" Rename Session "
  if [[ "$kind" == "window" ]]; then
    title=" Rename Window "
  elif [[ "$kind" == "folder" ]]; then
    title=" Rename Folder "
  fi
  if [[ -n "$parent_fp" ]]; then
    local inner_cmd
    printf -v inner_cmd '%q prompt-rename %q %q %q' \
      "$SCRIPT_PATH" "$kind" "$target" "$sname"
    open_modal_child "$client" "$parent_fp" 50 "$title" "$inner_cmd"
  else
    prompt_rename "$kind" "$target" "$sname"
  fi
}

mark_closing_panes() {
  local parent_fp="${1:-}"
  if [[ -n "${TMUX_PANE:-}" ]]; then
    tmux set-option -p -t "$TMUX_PANE" @floating_closing 1 2>/dev/null || true
  fi
  if [[ -n "$parent_fp" ]]; then
    tmux set-option -p -t "$parent_fp" @floating_closing 1 2>/dev/null || true
  fi
}

prompt_kill() {
  local kind="$1" target="$2" sname="$3" client="$4" parent_fp="${5:-}"
  [[ -n "$target" ]] || return 0
  load_active_theme

  local host_pane="${parent_fp:-${TMUX_PANE:-}}"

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
      if [[ -n "$host_pane" ]]; then
        fp_sid="$(tmux display-message -t "$host_pane" -p '#{session_id}' 2>/dev/null || true)"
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
        mark_closing_panes "$parent_fp"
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
    local wraw widx wname wpanes winfo swins
    wraw="$(tmux display-message -t "$target" -p "#{window_index}${SEP}#{window_name}" 2>/dev/null || true)"
    [[ -n "$wraw" ]] || return 0
    IFS="$SEP" read -r widx wname <<< "$wraw"
    wpanes="$(tmux list-panes -t "$wid" -F '#{pane_floating_flag}' 2>/dev/null | awk '$1 != "1" { c++ } END { print c+0 }')"
    if (( wpanes < 1 )); then wpanes=1; fi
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
      if [[ -n "$host_pane" ]]; then
        fp_wid="$(tmux display-message -t "$host_pane" -p '#{window_id}' 2>/dev/null || true)"
      fi
      if [[ -n "$fp_wid" && "$wid" == "$fp_wid" ]]; then
        mark_closing_panes "$parent_fp"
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
    if [[ -n "$host_pane" ]]; then
      fp_sid="$(tmux display-message -t "$host_pane" -p '#{session_id}' 2>/dev/null || true)"
    fi
    if [[ -n "$fp_sid" && "$target" == "$fp_sid" ]]; then
      mark_closing_panes "$parent_fp"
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

prompt_kill_popup() {
  local client="$1" parent_fp="${2:-}" kind="${3:-}" target="${4:-}" sname="${5:-}"
  [[ -n "$target" ]] || return 0
  if [[ -n "$parent_fp" ]]; then
    local inner_cmd
    printf -v inner_cmd '%q prompt-kill %q %q %q %q %q' \
      "$SCRIPT_PATH" "$kind" "$target" "$sname" "$client" "$parent_fp"
    open_modal_child "$client" "$parent_fp" 54 " Confirm Kill " "$inner_cmd"
  else
    prompt_kill "$kind" "$target" "$sname" "$client" ""
  fi
}

run_picker() {
  local client="${1:-}" origin_pane="${2:-}" rezoom_pane="${3:-}"
  load_active_theme

  # Tag the floating pane before fzf's initial preview runs so previews resolve the underlying pane.
  if [[ -n "${TMUX_PANE:-}" ]]; then
    tmux \
      set-option -p -t "$TMUX_PANE" @floating_popup 1 \; \
      set-option -p -t "$TMUX_PANE" @floating_origin_pane "$origin_pane" \; \
      set-option -p -t "$TMUX_PANE" @floating_rezoom "$rezoom_pane" 2>/dev/null || true
  fi

  # Avoid zsh startup overhead on every preview / bind command.
  export SHELL="/bin/bash"

  local expanded_file
  expanded_file="$(mktemp "${TMPDIR:-/tmp}/tmux-session-picker.XXXXXX")"
  PICKER_STATE_FILE="$expanded_file"
  trap 'rm -f "${PICKER_STATE_FILE:-}" "${PICKER_STATE_FILE:-}.tmp" "${PICKER_STATE_FILE:-}.target" "${PICKER_STATE_FILE:-}.uncollapsed" "${PICKER_STATE_FILE:-}.uncollapsed.tmp" "${PICKER_STATE_FILE:-}.items" "${PICKER_STATE_FILE:-}.items.tmp" "${PICKER_STATE_FILE:-}.pos" "${PICKER_STATE_FILE:-}.count" "${PICKER_STATE_FILE:-}.env"' EXIT HUP TERM

  local color_spec init_header init_footer init_raw init_list cur_info cur_sid cur_sname init_pos
  color_spec="$(fzf_color_spec 1 1)"
  init_header="$(header_text)"
  init_footer="$(footer_text 0)"

  # Precompute theme escapes and header for session_nav.sh so vim motions skip theme loading.
  {
    printf 'C_RESET=%q\n' "$C_RESET"
    printf 'C_BOLD=%q\n' "$C_BOLD"
    printf 'C_LAVENDER=%q\n' "$C_LAVENDER"
    printf 'C_OVERLAY=%q\n' "$C_OVERLAY"
    printf 'BASE_HEADER=%q\n' "$init_header"
  } > "${expanded_file}.env"

  init_raw="$(list_items_raw "$client" "$expanded_file" 0)"
  cur_info="$(client_query "$client" "#{session_id}${SEP}#{session_name}")"
  IFS="$SEP" read -r cur_sid cur_sname <<< "$cur_info"
  init_pos="$(printf '%s\n' "$init_raw" | WANT_SID="$cur_sid" awk -F'\t' '$1 == "session" && $2 == ENVIRON["WANT_SID"] { print NR; exit }')"
  if [[ -z "$init_pos" && "$cur_sname" == */* ]]; then
    local anc="$cur_sname"
    while [[ -z "$init_pos" && "$anc" == */* ]]; do
      anc="${anc%/*}"
      init_pos="$(printf '%s\n' "$init_raw" | WANT_TARGET="$anc" awk -F'\t' '$1 == "folder" && $2 == ENVIRON["WANT_TARGET"] { print NR; exit }')"
    done
  fi
  init_pos="${init_pos:-1}"
  init_list="$("$NAV_SCRIPT" render "$expanded_file" "$init_pos")"

  local parent_fp="" prompt_action="execute"
  if [[ -n "${TMUX_PANE:-}" ]]; then
    local ff
    ff="$(tmux display-message -t "$TMUX_PANE" -p '#{pane_floating_flag}' 2>/dev/null || echo 0)"
    if [[ "$ff" == "1" ]]; then
      parent_fp="$TMUX_PANE"
      prompt_action="execute-silent"
    fi
  fi

  local selected=""
  selected="$(
    { if [[ -n "$init_list" ]]; then printf '%s\n' "$init_list"; fi; } | fzf \
      --sync \
      --ansi \
      --no-input \
      --delimiter=$'\t' \
      --with-nth=4.. \
      --id-nth=1,2 \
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
      --bind="j:transform('$NAV_SCRIPT' move '$expanded_file' down)" \
      --bind="k:transform('$NAV_SCRIPT' move '$expanded_file' up)" \
      --bind="down:transform('$NAV_SCRIPT' move '$expanded_file' down)" \
      --bind="up:transform('$NAV_SCRIPT' move '$expanded_file' up)" \
      --bind="g:transform('$NAV_SCRIPT' move '$expanded_file' g)" \
      --bind="G:transform('$NAV_SCRIPT' move '$expanded_file' G)" \
      --bind="bspace:transform('$NAV_SCRIPT' bspace '$expanded_file')" \
      --bind="0:transform('$NAV_SCRIPT' digit '$expanded_file' 0)" \
      --bind="1:transform('$NAV_SCRIPT' digit '$expanded_file' 1)" \
      --bind="2:transform('$NAV_SCRIPT' digit '$expanded_file' 2)" \
      --bind="3:transform('$NAV_SCRIPT' digit '$expanded_file' 3)" \
      --bind="4:transform('$NAV_SCRIPT' digit '$expanded_file' 4)" \
      --bind="5:transform('$NAV_SCRIPT' digit '$expanded_file' 5)" \
      --bind="6:transform('$NAV_SCRIPT' digit '$expanded_file' 6)" \
      --bind="7:transform('$NAV_SCRIPT' digit '$expanded_file' 7)" \
      --bind="8:transform('$NAV_SCRIPT' digit '$expanded_file' 8)" \
      --bind="9:transform('$NAV_SCRIPT' digit '$expanded_file' 9)" \
      --bind="q:abort" \
      --bind="focus:bg-transform('$NAV_SCRIPT' focus '$expanded_file')" \
      --bind="enter:transform('$SCRIPT_PATH' handle-enter {1} {2} '$client' '$expanded_file')" \
      --bind="tab:transform('$SCRIPT_PATH' tree-action toggle-all {1} {2} {3} '$client' '$expanded_file')" \
      --bind="space:transform('$SCRIPT_PATH' tree-action toggle {1} {2} {3} '$client' '$expanded_file')" \
      --bind="h:transform('$SCRIPT_PATH' tree-action left {1} {2} {3} '$client' '$expanded_file')" \
      --bind="left:transform('$SCRIPT_PATH' tree-action left {1} {2} {3} '$client' '$expanded_file')" \
      --bind="l:transform('$SCRIPT_PATH' tree-action right {1} {2} {3} '$client' '$expanded_file')" \
      --bind="right:transform('$SCRIPT_PATH' tree-action right {1} {2} {3} '$client' '$expanded_file')" \
      --bind="/:transform('$SCRIPT_PATH' enter-search '$client' '$expanded_file')" \
      --bind="i:transform('$SCRIPT_PATH' enter-search '$client' '$expanded_file')" \
      --bind="esc:transform('$NAV_SCRIPT' esc '$expanded_file' '$SCRIPT_PATH' '$client')" \
      --bind="ctrl-n:${prompt_action}('$SCRIPT_PATH' prompt-new-popup '$client' '$expanded_file' '$parent_fp' {1} {2} {3} {q})+transform('$SCRIPT_PATH' post-new '$client' '$expanded_file')" \
      --bind="ctrl-r:${prompt_action}('$SCRIPT_PATH' prompt-rename-popup '$client' '$parent_fp' {1} {2} {3})+transform('$SCRIPT_PATH' post-mutate '$client' '$expanded_file')" \
      --bind="ctrl-x:${prompt_action}('$SCRIPT_PATH' prompt-kill-popup '$client' '$parent_fp' {1} {2} {3})+transform('$SCRIPT_PATH' post-mutate '$client' '$expanded_file')"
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

  local post_cmd=""
  if [[ -n "$target" ]]; then
    if [[ -n "$client" ]]; then
      printf -v post_cmd 'tmux switch-client -c %q -t %q 2>/dev/null || true' "$client" "$target"
    else
      printf -v post_cmd 'tmux switch-client -t %q 2>/dev/null || true' "$target"
    fi
  fi

  floating_self_close "$client" "$rezoom_pane" 0 "$post_cmd"
}

open_popup() {
  local client="${1:-}"
  if ! command -v fzf >/dev/null 2>&1; then
    tmux choose-tree -Zs
    return
  fi

  local run_cmd
  printf -v run_cmd '%q run %q {origin} {rezoom}' "$SCRIPT_PATH" "$client"
  floating_open \
    --kind sessions \
    --client "$client" \
    --width 82% \
    --height 76% \
    --fallback-title " Session Browser " \
    --cmd "$run_cmd"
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
  list)
    list_items "${1:-}" "${2:-}" "${3:-0}" "${4:-1}"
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
  prompt-new-popup)
    prompt_new_popup "${1:-}" "${2:-}" "${3:-}" "${4:-}" "${5:-}" "${6:-}" "${7:-}"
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
  prompt-rename-popup)
    prompt_rename_popup "${1:-}" "${2:-}" "${3:-}" "${4:-}" "${5:-}"
    ;;
  prompt-kill)
    prompt_kill "${1:-}" "${2:-}" "${3:-}" "${4:-}" "${5:-}"
    ;;
  prompt-kill-popup)
    prompt_kill_popup "${1:-}" "${2:-}" "${3:-}" "${4:-}" "${5:-}"
    ;;
  *)
    echo "Usage: $0 {open|toggle|run|list|preview|enter-search|handle-esc|handle-enter|tree-action|prompt-new|post-new|post-mutate|prompt-rename|prompt-kill}" >&2
    exit 1
    ;;
esac
