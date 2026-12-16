# Tmux Configuration Architecture

This directory (`~/dotfiles/tmux/`) is the source of truth for the tmux setup, its floating popup UIs, theming, and Claude Code integration. Keep this doc focused on contracts and invariants rather than listing every current feature or binding.

## Layout & External Links

- `~/dotfiles/tmux/.tmux.conf` — main config, symlinked to `~/.tmux.conf`
- `~/dotfiles/tmux/*.sh` — standalone executable popup/action scripts
- `~/dotfiles/tmux/lib/` — shared bash helpers (`common.sh`, `floating.sh`), fast fzf helpers, and Python TUIs (`tui.py`, `prompt_tui.py`, etc.)
- `~/dotfiles/tmux/themes/*.sh` — unified tmux + iTerm2 palettes
- `~/dotfiles/tmux/iterm2-profiles.json` — generated and gitignored, symlinked to `~/Library/Application Support/iTerm2/DynamicProfiles/tmux-themes.json`
- `~/.tmux/` — TPM plugins only (`~/.tmux/plugins/`), plus `~/.tmux/CLAUDE.md` symlinked here
- `~/.claude/hooks/tmux-claude-state.sh` — sets `@claude_state` on Claude panes, wired in `~/.claude/settings.json`
- `~/.zshrc` — auto-attaches or starts tmux outside VS Code
- `~/dotfiles/bin/sync.sh` — macOS LaunchAgent (`com.tcanning.dotfiles-sync.plist`) runs `git add -A`, commits, rebases, and pushes every 30 minutes. Avoid leaving scratch files or broken half-edits in `~/dotfiles`.

## Environment & Portability Rules

- **Targets**: tmux `3.7b` (experimental `tmux new-pane` floating panes), `fzf 0.75+`, and stdlib-only `python3` (no third-party packages).
- **PATH in tmux scripts**: Every executable script invoked via `run-shell` must start with `export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"` so Homebrew tools are always found.
- **Bash 3.2 compatibility**: Keep all bash scripts compatible with macOS `/bin/bash` (3.2) — no associative arrays (`declare -A`), `mapfile`/`readarray`, `${var,,}`, or namerefs. Fzf callbacks run under `export SHELL="/bin/bash"` and hot-path helpers use `#!/bin/bash` to avoid zsh/Homebrew startup latency.

## Floating Popup Lifecycle (`lib/floating.sh`)

All interactive popups and modals should source `lib/floating.sh` (which sources `lib/common.sh`) and go through `floating_open` and `floating_self_close`.

- **Client targeting**: Bindings in `.tmux.conf` must pass `"#{client_tty}"` via `run-shell -b`. Inside scripts, query the client with `client_query "$client" "<fmt>"` using `$SEP` (`\x1f`) as delimiter.
- **Zoom-crash invariant**: tmux 3.7 crashes if a floating pane is created on a zoomed window and later killed. `floating_open` handles this by unzooming before creating the pane, substituting `{origin}` and `{rezoom}` into `--cmd`, and restoring zoom on close. Never spawn floating panes directly with `tmux new-pane` outside `floating_open`.
- **Post-close actions**: Any action that switches clients, opens another popup, mutates windows/sessions, or displays a message after closing must be passed as `post_cmd` to `floating_self_close "$client" "$rezoom_pane" "$run_on_close" "$post_cmd"`. This runs `floating.sh finish` outside the dying pane under the per-client mkdir lock.
- **Resolving the underlying pane**: While a floating pane is open, `#{pane_id}` and `#{pane_current_path}` point to the popup itself. Check `#{pane_floating_flag}` and resolve `#{@floating_origin_pane}` (or fall back to the first non-floating pane in the window).
- **Stacked child modals**: Open a modal on top of an existing floating pane with `--parent "$parent_fp" --wait-chan "$chan" --no-toggle` and an `EXIT` trap signaling `tmux wait-for -S "$chan"`. `floating.sh check-focus` keeps the parent open while its child has focus and closes both on an outside click. When triggering a child modal from fzf inside a floating pane, use `execute-silent` (keeping the parent visible) and fall back to `execute` in `display-popup` mode.
- **Killing the host window/session**: Before killing a window or session that hosts the active floating pane (or its parent), set `@floating_closing 1` on both pane and parent so `pane-focus-out` hooks do not race the teardown. When killing multiple sessions, kill non-host sessions first so SIGHUP does not abort the loop.
- **Display-popup fallback**: Always preserve fallback compatibility (`--fallback-title`) when `tmux new-pane` is unavailable.

## UI Patterns & Shared Libraries

Pick whichever pattern fits a new feature:

1. **fzf-based browser / searchable list** (for lists, trees, and live previews):
   - Use `load_active_theme` and `fzf_color_spec` from `lib/common.sh`.
   - Export `SHELL="/bin/bash"` before invoking `fzf`.
   - Follow the two-mode **Browse / Search** convention: start with `--no-input` and vim motions (`j/k/g/G/q`), switch to Search mode on `/` or `i` (`hide-header+show-input+unbind(...)`), and on `Esc` either return to Browse mode when `FZF_INPUT_STATE == enabled` or `abort` otherwise.
   - For live background updates without moving focus, run `fzf --listen=<unix-sock>` with a background poller cleaned up via `trap`.
   - Structure scripts with subcommands (`open|toggle`, `run`, plus helper subcommands invoked by fzf `--preview` and `--bind` `transform` actions).

2. **Custom Python raw-TTY TUI** (for card grids, custom layouts, or rich mouse interaction):
   - Reuse `lib/tui.py` for theme loading, 24-bit `fg`/`bg` escapes, Unicode-safe `disp_width`/`truncate`/`fit_plain`/`center_plain`, `read_tokens`, `hit_test`, and `write_pointer_shape`.
   - Use alternate screen (`?1049h`), synchronized updates (`?2026h`/`?2026l`), SGR mouse (`?1000h`/`?1003h`/`?1006h`), `SIGWINCH` handling, and a `finally` block restoring terminal state.
   - Write the chosen result to a temp file and let the bash wrapper dispatch `post_cmd` via `floating_self_close`.
   - If the TUI uses OSC 22 (`write_pointer_shape`), pass `--reset-pointer` to `floating_open` so abrupt `kill-pane` resets the cursor on the outer client TTY.

3. **Single-line input & confirmation modals**:
   - Reuse `lib/prompt_tui.py` (`input` or `confirm`, or via `window-prompt.sh read-input`). It writes all UI to `/dev/tty` so stdout only emits the entered text, and omits its internal title bar below 7 interior rows to fit `display-popup`.

## Theming & `.tmux.conf` Invariants

- **Single source of truth**: `themes/*.sh` defines both tmux `@thm_*` tokens (`THM_*` **with** leading `#`) and terminal/iTerm2 colors (`TERM_*` **without** leading `#`), plus `ITERM_PROFILE`, `ITERM_FONT`, `ITERM_LIGATURES`, and `SWATCH_1`.
- **Strict parser contract**: Theme files are both sourced by bash and parsed by `lib/tui.py` with `^([A-Z0-9_]+)="([^"]*)"$`. Use plain double-quoted `KEY="VALUE"` lines with no shell interpolation or inline comments.
- **TPM ordering in `.tmux.conf`**: Define `status-left` and `status-right` **before** `run '~/.tmux/plugins/tpm/tpm'` so `tmux-continuum` can prepend its autosave hook. Run `theme.sh apply --silent` **after** TPM. `theme.sh apply` re-sources `~/.tmux/plugins/tmux/catppuccin_tmux.conf` to rebuild `-F` styles and intentionally leaves `status-right` untouched.
- **Status-bar clicks**: When binding a status-bar click to toggle a popup, bind `MouseDown1*`, `SecondClick1*`, and `TripleClick1*` together so rapid clicks toggle instead of being swallowed as multi-clicks.

## Claude Code Integration Contract

- `~/.claude/hooks/tmux-claude-state.sh` sets pane-local `@claude_state` to `running`, `waiting`, `done`, or unsets it on `clear`. It must always `exit 0` so a Stop hook never prevents Claude from stopping.
- Urgency precedence across status tabs and popups is always `waiting (!)` > `running (⟳)` > `done (✓)`. Reuse `claude_badge` / `claude_pill` from `lib/common.sh` when rendering state.
- Claude Code reports its semver version as `pane_current_command`, so window naming uses `#{b:pane_current_path}` and Claude pane detection checks `@claude_state`, semver command names, and Claude spinner/sparkle pane titles.

## Persistence Conventions

- **Persistent user state**: Store under `${XDG_STATE_HOME:-$HOME/.local/state}/tmux-<name>` (atomic updates via `mktemp` + `mv -f`).
- **Ephemeral popup state**: Use `mktemp` under `${TMPDIR:-/tmp}` and always clean up in an `EXIT HUP TERM` trap.

## Checklist When Adding Features

- **New popup**: Create an executable script in `~/dotfiles/tmux/` using `lib/floating.sh`, add its binding in `.tmux.conf`, and optionally append a card entry (including its `shortcut`) to `DEFAULT_POPUPS_JSON` in `home.sh` (grid layout, sizing, and hotkeys adapt automatically).
- **Keybinding change**: Update `.tmux.conf`, `cheatsheet.sh` (or the card's `shortcut` in `home.sh` for popups), and any popup header that displays its own shortcut.
- **Theme change**: Edit or add `themes/<slug>.sh`, update `THEMES=(...)` in `theme.sh` if adding/removing, and run `~/dotfiles/tmux/theme.sh sync-profiles` to regenerate `iterm2-profiles.json`.

## Verification

Run these checks after changes:

```sh
/bin/bash -n ~/dotfiles/tmux/<changed>.sh
python3 -m py_compile ~/dotfiles/tmux/lib/<changed>.py
tmux source-file ~/.tmux.conf           # after editing .tmux.conf
~/dotfiles/tmux/theme.sh sync-profiles  # after editing themes/*.sh or theme.sh
```
