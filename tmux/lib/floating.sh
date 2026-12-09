#!/usr/bin/env bash
# Unified tmux floating-pane lifecycle: click-outside-to-close, toggle, zoom-safe open/close,
# child-modal stacking, and display-popup fallback.
# Can be sourced by popup scripts and invoked directly by tmux hooks (check-focus / finish).

FLOATING_LIB_PATH="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"
# shellcheck source=common.sh
source "$(dirname "$FLOATING_LIB_PATH")/common.sh"

FLOATING_LOCK_DIR=""

floating_lock_dir() {
  local client="${1:-default}"
  local safe="${client//[^A-Za-z0-9._-]/_}"
  printf '%s/tmux-floating-lock-%s' "${TMPDIR:-/tmp}" "$safe"
}

floating_acquire_lock() {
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
  FLOATING_LOCK_DIR="$lockdir"
  return 0
}

floating_release_lock() {
  if [[ -n "${FLOATING_LOCK_DIR:-}" ]]; then
    rmdir "$FLOATING_LOCK_DIR" 2>/dev/null || true
    FLOATING_LOCK_DIR=""
  fi
}

floating_restore_zoom() {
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

floating_close() {
  local fp="$1" rezoom_override="${2:-}" skip_zoom="${3:-0}" run_on_close="${4:-1}"
  [[ -n "$fp" ]] || return 0

  local meta pclient rezoom_pane wait_chan on_close reset_ptr
  meta="$(tmux display-message -t "$fp" -p "#{@floating_client}${SEP}#{@floating_rezoom}${SEP}#{@floating_wait_chan}${SEP}#{@floating_on_close}${SEP}#{@floating_reset_pointer}" 2>/dev/null || true)"
  IFS="$SEP" read -r pclient rezoom_pane wait_chan on_close reset_ptr <<< "$meta"
  if [[ -n "$rezoom_override" ]]; then
    rezoom_pane="$rezoom_override"
  fi

  tmux set-option -p -t "$fp" @floating_closing 1 2>/dev/null || true
  tmux kill-pane -t "$fp" 2>/dev/null || true

  # Reset any OSC 22 pointer shape override on the client terminal in case kill-pane interrupted cleanup.
  if [[ "$reset_ptr" == "1" && -n "$pclient" && -w "$pclient" ]]; then
    printf '\033]22;\007' > "$pclient" 2>/dev/null || true
  fi

  if [[ "$run_on_close" == "1" && -n "$on_close" ]]; then
    bash -c "$on_close" >/dev/null 2>&1 || true
  fi

  if [[ -n "$wait_chan" ]]; then
    tmux wait-for -S "$wait_chan" 2>/dev/null || true
  fi

  if [[ "$skip_zoom" != "1" ]]; then
    floating_restore_zoom "$rezoom_pane"
  fi
}

floating_check_focus() {
  local fp="${1:-}" client="${2:-}"
  [[ -n "$fp" ]] || return 0

  local info
  info="$(tmux display-message -t "$fp" -p "#{pane_active}${SEP}#{window_active}${SEP}#{session_id}${SEP}#{window_id}${SEP}#{@floating_closing}${SEP}#{@floating_parent}" 2>/dev/null || true)"
  [[ -n "$info" ]] || return 0

  local pactive wactive psid pwid closing parent_fp
  IFS="$SEP" read -r pactive wactive psid pwid closing parent_fp <<< "$info"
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

  # Keep a parent floating pane open while one of its child modals (e.g. New Session) holds focus.
  local active_info active_pid active_floating active_parent
  active_info="$(tmux display-message -t "$pwid" -p "#{pane_id}${SEP}#{pane_floating_flag}${SEP}#{@floating_parent}" 2>/dev/null || true)"
  IFS="$SEP" read -r active_pid active_floating active_parent <<< "$active_info"
  if [[ "$wactive" == "1" && "$psid" == "$csid" && -n "$active_parent" && "$active_parent" == "$fp" ]]; then
    return 0
  fi

  local lockdir
  lockdir="$(floating_lock_dir "$client")"
  floating_acquire_lock "$lockdir" || return 0
  trap 'floating_release_lock' RETURN

  closing="$(tmux display-message -t "$fp" -p '#{@floating_closing}' 2>/dev/null || true)"
  if [[ "$closing" == "1" ]]; then
    return 0
  fi

  # Re-check active pane under lock in case a child modal just finished opening.
  active_info="$(tmux display-message -t "$pwid" -p "#{pane_id}${SEP}#{pane_floating_flag}${SEP}#{@floating_parent}" 2>/dev/null || true)"
  IFS="$SEP" read -r active_pid active_floating active_parent <<< "$active_info"
  if [[ "$wactive" == "1" && "$psid" == "$csid" && -n "$active_parent" && "$active_parent" == "$fp" ]]; then
    return 0
  fi

  # If this is a child modal and the user clicked outside both the child and its parent,
  # close both; if they clicked back onto the parent, keep the parent open.
  local close_parent=0
  if [[ -n "$parent_fp" ]]; then
    if [[ "$wactive" != "1" || "$psid" != "$csid" || "$active_pid" != "$parent_fp" ]]; then
      close_parent=1
    fi
  fi

  local skip_zoom="${active_floating:-0}"
  if (( close_parent == 1 )); then
    skip_zoom=1
  fi
  floating_close "$fp" "" "$skip_zoom" 1

  if (( close_parent == 1 )); then
    local pclosing
    pclosing="$(tmux display-message -t "$parent_fp" -p '#{@floating_closing}' 2>/dev/null || true)"
    if [[ "$pclosing" != "1" ]]; then
      local cur_float
      cur_float="$(tmux display-message -t "$pwid" -p '#{pane_floating_flag}' 2>/dev/null || echo 0)"
      floating_close "$parent_fp" "" "$cur_float" 1
    fi
  fi
}

# Run cleanup and an optional post-action strictly outside the floating pane so kill-pane,
# zoom restoration, and any next popup/switch-client execute cleanly in sequence.
floating_finish() {
  local fp="${1:-}" client="${2:-}" rezoom_pane="${3:-}" run_on_close="${4:-0}" post_cmd="${5:-}"
  local lockdir
  lockdir="$(floating_lock_dir "$client")"
  floating_acquire_lock "$lockdir" || true

  if [[ -n "$fp" ]]; then
    floating_close "$fp" "$rezoom_pane" 0 "$run_on_close"
  elif [[ -n "$post_cmd" ]]; then
    # Fallback display-popup closes when its inner command exits; pause briefly before opening another overlay.
    sleep 0.05
  fi
  floating_release_lock

  if [[ -n "$post_cmd" ]]; then
    bash -c "$post_cmd" || true
  fi
}

# Schedule clean self-close from inside a floating pane when exiting normally (Enter / Esc).
# Usage: floating_self_close <client> <rezoom_pane> [run_on_close=0] [post_cmd=""]
floating_self_close() {
  local client="${1:-}" rezoom_pane="${2:-}" run_on_close="${3:-0}" post_cmd="${4:-}"
  local fp="${TMUX_PANE:-}"
  if [[ -n "$fp" ]]; then
    local info is_fp closing wait_chan
    info="$(tmux display-message -t "$fp" -p "#{@floating_popup}${SEP}#{@floating_closing}${SEP}#{@floating_wait_chan}" 2>/dev/null || true)"
    IFS="$SEP" read -r is_fp closing wait_chan <<< "$info"
    if [[ "$is_fp" == "1" ]]; then
      [[ "$closing" != "1" ]] || return 0
      tmux set-option -p -t "$fp" @floating_closing 1 2>/dev/null || true
      if [[ "$run_on_close" == "0" ]]; then
        tmux set-option -p -u -t "$fp" @floating_on_close 2>/dev/null || true
      fi
      if [[ -n "$rezoom_pane" || -n "$post_cmd" || "$run_on_close" == "1" || -n "$wait_chan" ]]; then
        local fin_cmd
        printf -v fin_cmd '%q finish %q %q %q %q %q' \
          "$FLOATING_LIB_PATH" "$fp" "$client" "$rezoom_pane" "$run_on_close" "$post_cmd"
        tmux run-shell -b "$fin_cmd" 2>/dev/null || true
      fi
      return 0
    fi
  fi

  # Fallback display-popup mode (or direct CLI invocation)
  if [[ -n "$post_cmd" ]]; then
    if [[ -n "${TMUX:-}" ]]; then
      local fin_cmd
      printf -v fin_cmd '%q finish "" %q "" 0 %q' "$FLOATING_LIB_PATH" "$client" "$post_cmd"
      tmux run-shell -b "$fin_cmd" 2>/dev/null || true
    else
      bash -c "$post_cmd" || true
    fi
  fi
}

# Open (or toggle) a centered floating pane with click-outside-to-close and display-popup fallback.
# The command template may contain {origin} and {rezoom}, which are substituted with shell-quoted values.
floating_open() {
  local kind="" client="" width="" height="" cmd_tpl="" fallback_title=""
  local reset_ptr=0 on_close="" parent_fp="" wait_chan="" no_toggle=0

  while (( $# > 0 )); do
    case "$1" in
      --kind)           kind="$2"; shift 2 ;;
      --client)         client="$2"; shift 2 ;;
      --width)          width="$2"; shift 2 ;;
      --height)         height="$2"; shift 2 ;;
      --cmd)            cmd_tpl="$2"; shift 2 ;;
      --fallback-title) fallback_title="$2"; shift 2 ;;
      --reset-pointer)  reset_ptr=1; shift ;;
      --on-close)       on_close="$2"; shift 2 ;;
      --parent)         parent_fp="$2"; shift 2 ;;
      --wait-chan)      wait_chan="$2"; shift 2 ;;
      --no-toggle)      no_toggle=1; shift ;;
      *)                shift ;;
    esac
  done

  local lockdir
  lockdir="$(floating_lock_dir "$client")"
  floating_acquire_lock "$lockdir" || return 0

  local cur_info
  cur_info="$(client_query "$client" "#{session_id}${SEP}#{window_id}${SEP}#{pane_id}${SEP}#{window_width}${SEP}#{window_height}${SEP}#{window_zoomed_flag}${SEP}#{pane_current_path}${SEP}#{pane_floating_flag}${SEP}#{@floating_origin_pane}${SEP}#{@floating_rezoom}")"
  if [[ -z "$cur_info" ]]; then
    floating_release_lock
    return 0
  fi

  local cur_sid cur_wid origin_pane ww wh wzoomed origin_path is_floating prev_origin prev_rezoom
  IFS="$SEP" read -r cur_sid cur_wid origin_pane ww wh wzoomed origin_path is_floating prev_origin prev_rezoom <<< "$cur_info"

  # Close existing floating panes in the current window (and stray ones of the same kind for this client).
  local toggled_off=0 inherited_rezoom="" inherited_origin=""
  local pid pwid pclient pkind porigin prezoom pparent
  while IFS="$SEP" read -r pid pwid pclient pkind porigin prezoom pparent; do
    [[ -n "$pid" ]] || continue
    if [[ -n "$parent_fp" && "$pid" == "$parent_fp" ]]; then
      inherited_origin="$porigin"
      continue
    fi
    if [[ "$pwid" == "$cur_wid" ]]; then
      if [[ "$pkind" == "$kind" && "$no_toggle" != "1" ]]; then
        floating_close "$pid" "" 0 1
        toggled_off=1
      else
        if [[ -z "$inherited_origin" && -n "$porigin" ]]; then
          inherited_origin="$porigin"
        fi
        if [[ -z "$inherited_rezoom" && -n "$prezoom" ]]; then
          inherited_rezoom="$prezoom"
        fi
        floating_close "$pid" "" 1 1
      fi
    elif [[ -n "$client" && "$pclient" == "$client" && "$pkind" == "$kind" ]]; then
      floating_close "$pid" "" 0 1
    fi
  done < <(tmux list-panes -a -F "#{pane_id}${SEP}#{window_id}${SEP}#{@floating_client}${SEP}#{@floating_kind}${SEP}#{@floating_origin_pane}${SEP}#{@floating_rezoom}${SEP}#{@floating_parent}${SEP}#{@floating_popup}" 2>/dev/null \
    | awk -F"$SEP" '$8 == "1" { print $1 FS $2 FS $3 FS $4 FS $5 FS $6 FS $7 }')

  if (( toggled_off == 1 )); then
    floating_release_lock
    return 0
  fi

  # Anchor to the underlying non-floating pane so switching popups or stacking a child modal
  # never attaches to a dying/floating pane.
  if [[ -n "$inherited_origin" ]]; then
    origin_pane="$inherited_origin"
  elif [[ "$is_floating" == "1" ]]; then
    if [[ -n "$prev_origin" ]]; then
      origin_pane="$prev_origin"
    else
      local base_pane
      base_pane="$(tmux list-panes -t "$cur_wid" -F "#{pane_id}${SEP}#{pane_floating_flag}" 2>/dev/null \
        | awk -F"$SEP" '$2 != "1" { print $1; exit }')"
      if [[ -n "$base_pane" ]]; then
        origin_pane="$base_pane"
      fi
    fi
  fi
  if [[ -n "$origin_pane" ]]; then
    local real_path
    real_path="$(tmux display-message -t "$origin_pane" -p '#{pane_current_path}' 2>/dev/null || true)"
    if [[ -n "$real_path" ]]; then
      origin_path="$real_path"
    fi
  fi

  load_active_theme

  # tmux 3.7 crashes if a floating pane is created on a zoomed window and later killed,
  # so unzoom first and restore zoom on close.
  local rezoom_pane="$inherited_rezoom"
  if [[ -z "$parent_fp" && -z "$rezoom_pane" && "$wzoomed" == "1" ]]; then
    rezoom_pane="$origin_pane"
    tmux resize-pane -Z -t "$origin_pane" 2>/dev/null || true
  fi

  # Resolve percentage or fixed interior width/height (leaving 2 cells each for the 1-cell border).
  local w h
  if [[ "$width" == *% ]]; then
    local pct="${width%\%}"
    w=$(( (ww * pct) / 100 - 2 ))
  else
    w="$width"
  fi
  if [[ "$height" == *% ]]; then
    local pct="${height%\%}"
    h=$(( (wh * pct) / 100 - 2 ))
  else
    h="$height"
  fi
  if (( w > ww - 2 )); then w=$((ww - 2)); fi
  if (( h > wh - 2 )); then h=$((wh - 2)); fi
  if (( w < 1 )); then w=1; fi
  if (( h < 1 )); then h=1; fi

  local x=$(( (ww - (w + 2)) / 2 ))
  local y=$(( (wh - (h + 2)) / 2 ))
  if (( x < 0 )); then x=0; fi
  if (( y < 0 )); then y=0; fi

  local q_origin q_rezoom run_cmd
  printf -v q_origin '%q' "$origin_pane"
  printf -v q_rezoom '%q' "$rezoom_pane"
  run_cmd="${cmd_tpl//\{origin\}/$q_origin}"
  run_cmd="${run_cmd//\{rezoom\}/$q_rezoom}"

  local fp=""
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
    if [[ -z "$parent_fp" ]]; then
      floating_restore_zoom "$rezoom_pane"
    fi
    floating_release_lock
    local pw=$((w + 2)) ph=$((h + 2))
    local popup_args=(-x C -y C -w "$pw" -h "$ph" -b rounded -E)
    if [[ -n "$fallback_title" ]]; then
      popup_args+=(-T "#[align=centre,bold]${fallback_title}")
    fi
    if [[ -n "$client" ]]; then
      tmux display-popup -c "$client" "${popup_args[@]}" "$run_cmd"
    else
      tmux display-popup "${popup_args[@]}" "$run_cmd"
    fi
    return 0
  fi

  local hook_lib="${FLOATING_LIB_PATH//\'/\'\\\'\'}"
  local hook_client="${client//\'/\'\\\'\'}"

  tmux \
    set-option -p -t "$fp" @floating_popup 1 \; \
    set-option -p -t "$fp" @floating_kind "$kind" \; \
    set-option -p -t "$fp" @floating_client "$client" \; \
    set-option -p -t "$fp" @floating_origin_pane "$origin_pane" \; \
    set-option -p -t "$fp" @floating_rezoom "$rezoom_pane" \; \
    set-option -p -t "$fp" @floating_reset_pointer "$reset_ptr" \; \
    set-option -p -t "$fp" @floating_on_close "$on_close" \; \
    set-option -p -t "$fp" @floating_parent "$parent_fp" \; \
    set-option -p -t "$fp" @floating_wait_chan "$wait_chan" \; \
    set-hook -p -t "$fp" pane-focus-out "run-shell -b \"'${hook_lib}' check-focus '${fp}' '${hook_client}'\"" 2>/dev/null || true

  floating_release_lock

  if [[ -n "$wait_chan" ]]; then
    tmux wait-for "$wait_chan" 2>/dev/null || true
  fi
}

# Only run the CLI dispatcher when executed directly (not when sourced).
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  set -euo pipefail
  export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
  cmd="${1:-}"
  shift || true
  case "$cmd" in
    check-focus)
      floating_check_focus "${1:-}" "${2:-}"
      ;;
    finish)
      floating_finish "${1:-}" "${2:-}" "${3:-}" "${4:-0}" "${5:-}"
      ;;
    *)
      echo "Usage: $0 {check-focus|finish}" >&2
      exit 1
      ;;
  esac
fi
