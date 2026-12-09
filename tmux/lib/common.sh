#!/usr/bin/env bash
# Shared theme, formatting, tmux query, and fzf helpers for dotfiles/tmux scripts.

TMUX_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
THEMES_DIR="$TMUX_DIR/themes"
STATE_FILE="${XDG_STATE_HOME:-$HOME/.local/state}/tmux-theme"
SEP=$'\x1f'
BROWSE_KEYS="j,k,g,G,q,/,i"

fg_hex() {
  local h="${1#\#}"
  printf '\033[38;2;%d;%d;%dm' "0x${h:0:2}" "0x${h:2:2}" "0x${h:4:2}"
}

load_active_theme() {
  local theme="${1:-}"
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
  C_MAUVE="$(fg_hex "$THM_MAUVE")"
}

# Print the standard fzf --color spec derived from the active theme.
# Pass "0" to omit preview-* tokens (for popups without a preview pane).
fzf_color_spec() {
  local with_preview="${1:-1}"
  local bold_sel="${2:-1}"
  local fg_plus="${THM_FG}:bold"
  if [[ "$bold_sel" == "0" ]]; then
    fg_plus="${THM_FG}"
  fi
  local spec="${BASE_SCHEME}"
  spec+=",bg:${THM_MANTLE},fg:${THM_FG}"
  spec+=",bg+:${THM_SURFACE_1},fg+:${fg_plus}"
  spec+=",gutter:${THM_MANTLE},pointer:${THM_LAVENDER}"
  spec+=",prompt:${THM_LAVENDER}:bold,query:${THM_FG},ghost:${THM_OVERLAY_1}"
  spec+=",hl:${THM_LAVENDER}:bold,hl+:${THM_LAVENDER}:bold"
  spec+=",info:${THM_OVERLAY_1},spinner:${THM_LAVENDER}"
  spec+=",header:${THM_FG},header-border:${THM_SURFACE_1}"
  spec+=",input-border:${THM_SURFACE_1},footer-border:${THM_SURFACE_1},footer:${THM_SUBTEXT_0}"
  if [[ "$with_preview" == "1" ]]; then
    spec+=",preview-bg:#${TERM_BG},preview-fg:#${TERM_FG},preview-border:${THM_SURFACE_1}"
    spec+=",preview-scrollbar:${THM_SURFACE_2}"
  fi
  spec+=",scrollbar:${THM_SURFACE_2}"
  printf '%s' "$spec"
}

client_query() {
  local client="$1" fmt="$2"
  if [[ -n "$client" ]]; then
    tmux display-message -c "$client" -p "$fmt" 2>/dev/null || tmux display-message -p "$fmt" 2>/dev/null || true
  else
    tmux display-message -p "$fmt" 2>/dev/null || true
  fi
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
