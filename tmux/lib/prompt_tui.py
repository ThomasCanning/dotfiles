#!/usr/bin/env python3
"""Shared single-line text input and confirmation prompts for dotfiles/tmux popups."""

import os
import select
import sys
import termios
import tty

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from tui import BOLD, RST, bg, fg, load_active_theme, truncate


def run_input(title, hint, initial, placeholder, is_err=False):
    thm = load_active_theme()
    c_bg = bg(thm["THM_MANTLE"])
    c_fg = fg(thm["THM_FG"])
    c_acc = fg(thm["THM_LAVENDER"])
    c_mut = fg(thm["THM_OVERLAY_1"])
    c_s1 = fg(thm["THM_SURFACE_1"])
    c_hint = fg(thm["THM_RED"]) if is_err else c_mut

    tty_fd = open("/dev/tty", "r+b", buffering=0)
    fd = tty_fd.fileno()
    old = termios.tcgetattr(fd)
    buf = list(initial)
    pos = len(buf)

    def write(s):
        tty_fd.write(s.encode("utf-8"))

    def render():
        cols, lines = 48, 7
        try:
            sz = os.get_terminal_size(fd)
            cols, lines = sz.columns, sz.lines
        except OSError:
            pass

        avail = max(10, cols - 5)
        text = "".join(buf)
        if text:
            scroll = max(0, pos - avail + 1)
            vis = text[scroll : scroll + avail]
            body = f"{c_fg}{vis}"
            cur_col = 5 + (pos - scroll)
        else:
            body = f"{c_mut}{truncate(placeholder, avail)}"
            cur_col = 5
        vis_hint = truncate(hint, max(10, cols - 3))

        # Inside a floating pane (>= 7 interior rows), draw the unified header + divider.
        # Inside a compact 5-row display-popup fallback (whose border already holds the title), omit header.
        if title and lines >= 7:
            rule = "─" * max(0, cols - 2)
            vis_title = truncate(title.strip(), max(10, cols - 4))
            write(
                f"{c_bg}{c_fg}\033[2J\033[H"
                f"\033[1;1H  {BOLD}{c_acc}{vis_title}{RST}{c_bg}\033[K"
                f"\033[2;1H {c_s1}{rule}{c_bg}\033[K"
                f"\033[4;1H  {BOLD}{c_acc}❯ {RST}{c_bg}{body}\033[K"
                f"\033[6;1H  {c_hint}{vis_hint}{RST}{c_bg}\033[K"
                f"\033[4;{cur_col}H"
            )
        else:
            write(
                f"{c_bg}{c_fg}\033[2J\033[H"
                f"\033[2;1H  {BOLD}{c_acc}❯ {RST}{c_bg}{body}\033[K"
                f"\033[4;1H  {c_hint}{vis_hint}{RST}{c_bg}\033[K"
                f"\033[2;{cur_col}H"
            )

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
            if b in (13, 10):
                sys.stdout.write("".join(buf))
                sys.exit(0)
            elif b in (3, 4):
                sys.exit(1)
            elif b == 27:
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
            elif b in (127, 8):
                if pos > 0:
                    buf.pop(pos - 1)
                    pos -= 1
                    render()
            elif b == 1:
                pos = 0
                render()
            elif b == 5:
                pos = len(buf)
                render()
            elif b == 11:
                del buf[pos:]
                render()
            elif b == 21:
                buf = buf[pos:]
                pos = 0
                render()
            elif b == 23:
                i = pos
                while i > 0 and buf[i - 1] == " ":
                    i -= 1
                while i > 0 and buf[i - 1] != " ":
                    i -= 1
                del buf[i:pos]
                pos = i
                render()
            elif b >= 32:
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
        write(RST)
        tty_fd.close()


def run_confirm(title, prefix, em, suffix, action_label):
    thm = load_active_theme()
    c_bg = bg(thm["THM_MANTLE"])
    c_fg = fg(thm["THM_FG"])
    c_red = fg(thm["THM_RED"])
    c_mut = fg(thm["THM_OVERLAY_1"])
    c_s1 = fg(thm["THM_SURFACE_1"])

    tty_fd = open("/dev/tty", "r+b", buffering=0)
    fd = tty_fd.fileno()
    old = termios.tcgetattr(fd)

    cols, lines = 52, 7
    try:
        sz = os.get_terminal_size(fd)
        cols, lines = sz.columns, sz.lines
    except OSError:
        pass

    if em:
        max_em = max(6, cols - 4 - len(prefix) - len(suffix))
        disp_em = truncate(em, max_em)
        body_line = f"{c_fg}{prefix}{BOLD}{c_red}{disp_em}{RST}{c_bg}{c_mut}{suffix}"
    else:
        body_line = f"{c_mut}{truncate(prefix + suffix, max(10, cols - 4))}"

    hint_line = f"{c_fg}Press {BOLD}{c_red}y{RST}{c_bg}{c_fg} to {action_label} · {c_mut}any other key cancels"

    try:
        tty.setraw(fd)
        if title and lines >= 7:
            rule = "─" * max(0, cols - 2)
            vis_title = truncate(title.strip(), max(10, cols - 4))
            msg = (
                f"{c_bg}{c_fg}\033[2J\033[H\033[?25l"
                f"\033[1;1H  {BOLD}{c_red}{vis_title}{RST}{c_bg}\033[K"
                f"\033[2;1H {c_s1}{rule}{c_bg}\033[K"
                f"\033[4;1H  {body_line}\033[K"
                f"\033[6;1H  {hint_line}\033[K"
            )
        else:
            msg = (
                f"{c_bg}{c_fg}\033[2J\033[H\033[?25l"
                f"\033[2;1H  {body_line}\033[K"
                f"\033[4;1H  {hint_line}\033[K"
            )
        tty_fd.write(msg.encode("utf-8"))
        ch = tty_fd.read(1)
        sys.exit(0 if ch in (b"y", b"Y") else 1)
    finally:
        termios.tcsetattr(fd, termios.TCSADRAIN, old)
        tty_fd.write(f"\033[?25h{RST}".encode("utf-8"))
        tty_fd.close()


if __name__ == "__main__":
    mode = sys.argv[1] if len(sys.argv) > 1 else ""
    if mode == "input":
        title = sys.argv[2] if len(sys.argv) > 2 else ""
        hint = sys.argv[3] if len(sys.argv) > 3 else ""
        initial = sys.argv[4] if len(sys.argv) > 4 else ""
        placeholder = sys.argv[5] if len(sys.argv) > 5 else ""
        is_err = (sys.argv[6] if len(sys.argv) > 6 else "0") == "1"
        run_input(title, hint, initial, placeholder, is_err)
    elif mode == "confirm":
        title = sys.argv[2] if len(sys.argv) > 2 else ""
        prefix = sys.argv[3] if len(sys.argv) > 3 else ""
        em = sys.argv[4] if len(sys.argv) > 4 else ""
        suffix = sys.argv[5] if len(sys.argv) > 5 else ""
        action = sys.argv[6] if len(sys.argv) > 6 else "confirm"
        run_confirm(title, prefix, em, suffix, action)
    else:
        sys.exit(2)
