# dotfiles

My Neovim and tmux config.

- `nvim/` → symlinked to `~/.config/nvim`
- `tmux/.tmux.conf` → symlinked to `~/.tmux.conf`
- `tmux/lib/` → shared bash helpers, floating-pane manager, and Python TUIs used by `tmux/*.sh`
- `tmux/themes/` → 8 unified tmux + iTerm2 palettes
- `bin/sync.sh` → commits and pushes changes every 30 minutes (via a macOS LaunchAgent)

## Setup on a new machine

```sh
git clone https://github.com/ThomasCanning/dotfiles.git ~/dotfiles
ln -s ~/dotfiles/nvim ~/.config/nvim
ln -s ~/dotfiles/tmux/.tmux.conf ~/.tmux.conf

# Prerequisites for tmux popups and plugins
brew install tmux fzf
git clone https://github.com/tmux-plugins/tpm ~/.tmux/plugins/tpm

# Generate and link iTerm2 Dynamic Profiles from tmux/themes/*.sh
~/dotfiles/tmux/theme.sh sync-profiles
```

Then start tmux and press `C-Space I` to install the TPM plugins declared in `.tmux.conf`.

Optional: for Claude Code status badges (`!` / `⟳` / `✓`) in window tabs and `C-Space a`, wire `~/.claude/hooks/tmux-claude-state.sh` in `~/.claude/settings.json`.
