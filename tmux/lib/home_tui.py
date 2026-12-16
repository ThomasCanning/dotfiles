#!/usr/bin/env python3
"""Home launcher card-grid TUI for dotfiles/tmux/home.sh."""

import errno
import json
import os
import select
import shutil
import signal
import sys
import termios
import tty

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from tui import (
    BOLD,
    RST,
    bg,
    center_plain,
    disp_width,
    fg,
    hit_test,
    load_active_theme,
    read_tokens,
    truncate,
)


def choose_layout(n, term_w, term_h, max_card_h=8):
    body_w = max(12, term_w - 4)
    body_h = max(4, term_h - 4)

    if n <= 1:
        pref_cols = 1
    elif n <= 4:
        pref_cols = 2
    elif n <= 9:
        pref_cols = 3
    else:
        pref_cols = 4

    gap_x = 2 if body_w >= 44 else 1
    gap_y = 1 if body_h >= 12 else 0

    cols = pref_cols
    while cols > 1 and (body_w - gap_x * (cols - 1)) // cols < 18:
        cols -= 1

    rows_cnt = (n + cols - 1) // cols
    if rows_cnt > 1 and (body_h - gap_y * (rows_cnt - 1)) // rows_cnt < 5:
        for try_cols in range(cols + 1, min(n, 4) + 1):
            if (body_w - gap_x * (try_cols - 1)) // try_cols >= 16:
                cols = try_cols
                rows_cnt = (n + cols - 1) // cols
                if (body_h - gap_y * (rows_cnt - 1)) // rows_cnt >= 5:
                    break

    card_w = min(28, max(12, (body_w - gap_x * (cols - 1)) // cols))
    card_h = min(max_card_h, max(3, (body_h - gap_y * (rows_cnt - 1)) // rows_cnt))
    if card_h <= 4 and gap_y > 0 and rows_cnt > 1:
        gap_y = 0
        card_h = min(max_card_h, max(3, body_h // rows_cnt))

    grid = [list(range(i, min(i + cols, n))) for i in range(0, n, cols)]
    return grid, card_w, card_h, gap_x, gap_y


def pos_in_grid(grid, idx):
    for r, row in enumerate(grid):
        if idx in row:
            return r, row.index(idx)
    return 0, 0


def move_selection(grid, idx, direction):
    r, c = pos_in_grid(grid, idx)
    if direction == "left":
        row = grid[r]
        return row[(c - 1) % len(row)]
    if direction == "right":
        row = grid[r]
        return row[(c + 1) % len(row)]
    if direction == "up":
        nr = (r - 1) % len(grid)
        return grid[nr][min(c, len(grid[nr]) - 1)]
    if direction == "down":
        nr = (r + 1) % len(grid)
        return grid[nr][min(c, len(grid[nr]) - 1)]
    return idx


def main():
    choice_file = sys.argv[1]
    popups = json.loads(os.environ["HOME_POPUPS_JSON"])
    if not popups:
        return

    raw_thm = load_active_theme(os.environ.get("HOME_THEME") or None)
    thm = {
        k[4:].lower(): v
        for k, v in raw_thm.items()
        if k.startswith("THM_") and v.startswith("#") and len(v) == 7
    }

    c_mantle = thm["mantle"]
    c_crust = thm["crust"]
    c_s0 = thm["surface_0"]
    c_s1 = thm["surface_1"]
    c_s2 = thm["surface_2"]
    c_fg = thm["fg"]
    c_sub0 = thm["subtext_0"]
    c_ov1 = thm["overlay_1"]
    c_lav = thm["lavender"]
    bg_mantle = bg(c_mantle)

    def accent_color(name):
        if name and name.startswith("#") and len(name) == 7:
            return name
        return thm.get((name or "lavender").lower(), c_lav)

    def render_card_lines(item, idx, card_w, card_h, is_sel):
        inner_w = max(1, card_w - 2)
        accent = accent_color(item.get("accent", "lavender"))
        card_bg = c_s1 if is_sel else c_s0
        border_fg = accent if is_sel else c_s2
        tile_bg = accent if is_sel else c_crust
        tile_fg = c_crust if is_sel else accent
        idx_fg = accent if is_sel else c_ov1

        b_style = bg_mantle + fg(border_fg) + (BOLD if is_sel else "")
        c_bg = bg(card_bg)
        left_b = b_style + "│" + RST
        right_b = RST + b_style + "│" + RST
        top = b_style + "╭" + ("─" * inner_w) + "╮" + RST
        bot = b_style + "╰" + ("─" * inner_w) + "╯" + RST

        def wrap(content):
            return left_b + content + right_b

        def blank_line():
            return wrap(c_bg + (" " * inner_w))

        icon = item.get("icon", "◆")
        icon_art = item.get("icon_art") or []
        art_w = max((disp_width(ln) for ln in icon_art), default=0)
        use_art = bool(icon_art) and art_w <= inner_w - 2
        title = item.get("title", item.get("id", ""))
        shortcut = item.get("shortcut", "")
        extra = 1 if shortcut else 0

        def meta_line():
            num_str = str(idx + 1) if idx < 9 else ""
            if num_str and disp_width(num_str) + 2 <= inner_w:
                rest = inner_w - 1 - disp_width(num_str)
                return wrap(
                    c_bg + " "
                    + fg(idx_fg) + (BOLD if is_sel else "") + num_str + RST
                    + c_bg + (" " * rest)
                )
            return blank_line()

        def art_line(raw, show_num=False):
            pad_l = (inner_w - art_w) // 2
            pad_r = inner_w - art_w - pad_l
            padded_art = raw + (" " * max(0, art_w - disp_width(raw)))
            if show_num and idx < 9 and pad_l >= 3:
                num_str = str(idx + 1)
                left_part = (
                    c_bg + " "
                    + fg(idx_fg) + (BOLD if is_sel else "") + num_str + RST
                    + c_bg + (" " * (pad_l - 1 - len(num_str)))
                )
            else:
                left_part = c_bg + (" " * pad_l)
            return wrap(
                left_part
                + c_bg + fg(accent) + padded_art + RST
                + c_bg + (" " * pad_r)
            )

        tile_w = 7 if inner_w >= 11 else (5 if inner_w >= 7 else min(3, inner_w))
        tile_pad_l = (inner_w - tile_w) // 2
        tile_pad_r = inner_w - tile_w - tile_pad_l

        def tile_fill_line():
            return wrap(
                c_bg + (" " * tile_pad_l)
                + bg(tile_bg) + (" " * tile_w)
                + c_bg + (" " * tile_pad_r)
            )

        def tile_icon_line():
            return wrap(
                c_bg + (" " * tile_pad_l)
                + bg(tile_bg) + fg(tile_fg) + BOLD + center_plain(icon, tile_w) + RST
                + c_bg + (" " * tile_pad_r)
            )

        def title_line():
            return wrap(c_bg + fg(c_fg) + BOLD + center_plain(title, inner_w) + RST)

        def shortcut_line():
            return wrap(c_bg + fg(c_sub0) + center_plain(shortcut, inner_w) + RST)

        interior_h = max(1, card_h - 2)
        lines = [top]

        if use_art and interior_h >= len(icon_art) + 3 + extra:
            lines.append(meta_line())
            for ln in icon_art:
                lines.append(art_line(ln))
            lines.append(blank_line())
            lines.append(title_line())
            if shortcut:
                lines.append(shortcut_line())
            while len(lines) < card_h - 1:
                lines.append(blank_line())
        elif use_art and interior_h == len(icon_art) + 2 + extra:
            lines.append(meta_line())
            for ln in icon_art:
                lines.append(art_line(ln))
            lines.append(title_line())
            if shortcut:
                lines.append(shortcut_line())
        elif use_art and interior_h == len(icon_art) + 1 + extra:
            for i, ln in enumerate(icon_art):
                lines.append(art_line(ln, show_num=(i == 0)))
            lines.append(title_line())
            if shortcut:
                lines.append(shortcut_line())
        elif interior_h >= 6 + extra:
            lines.append(meta_line())
            lines.append(tile_fill_line())
            lines.append(tile_icon_line())
            lines.append(tile_fill_line())
            lines.append(blank_line())
            lines.append(title_line())
            if shortcut:
                lines.append(shortcut_line())
            while len(lines) < card_h - 1:
                lines.append(blank_line())
        elif interior_h == 5 + extra:
            lines.append(meta_line())
            lines.append(tile_fill_line())
            lines.append(tile_icon_line())
            lines.append(tile_fill_line())
            lines.append(title_line())
            if shortcut:
                lines.append(shortcut_line())
        elif interior_h == 5 and shortcut:
            lines.append(meta_line())
            lines.append(tile_icon_line())
            lines.append(blank_line())
            lines.append(title_line())
            lines.append(shortcut_line())
        elif interior_h == 4:
            lines.append(meta_line())
            lines.append(tile_icon_line())
            if not shortcut:
                lines.append(blank_line())
            lines.append(title_line())
            if shortcut:
                lines.append(shortcut_line())
        elif interior_h == 3:
            if not shortcut:
                lines.append(meta_line())
            lines.append(tile_icon_line())
            lines.append(title_line())
            if shortcut:
                lines.append(shortcut_line())
        elif interior_h == 2:
            lines.append(tile_icon_line())
            lines.append(title_line())
        else:
            num_str = f"{idx + 1} " if idx < 9 else ""
            avail = max(1, inner_w - disp_width(num_str) - 2)
            label = truncate(f"{icon} {title}", avail)
            pad = max(0, inner_w - 2 - disp_width(num_str) - disp_width(label))
            lines.append(wrap(
                c_bg + " " + fg(idx_fg) + num_str
                + fg(c_fg) + BOLD + label + RST
                + c_bg + (" " * pad) + " "
            ))
            while len(lines) < card_h - 1:
                lines.append(blank_line())

        lines.append(bot)
        return lines

    def build_footer(n, term_w):
        max_num = min(n, 9)
        num_range = f"1-{max_num}" if max_num > 1 else "1"
        full = [("h/j/k/l", " move"), ("enter", " open"), (num_range, " jump"), ("esc", " close")]
        medium = [("h/j/k/l", " move"), ("enter", " open"), ("esc", " close")]
        compact = [("enter", " open"), ("esc", " close")]

        for parts in (full, medium, compact):
            plain = "  ·  ".join(k + v for k, v in parts)
            if disp_width(plain) + 2 <= term_w:
                rendered = []
                for i, (k, v) in enumerate(parts):
                    if i > 0:
                        rendered.append(fg(c_ov1) + "  ·  ")
                    rendered.append(fg(c_lav) + k + fg(c_sub0) + v)
                pad_l = (term_w - disp_width(plain)) // 2
                pad_r = term_w - disp_width(plain) - pad_l
                return bg_mantle + (" " * pad_l) + "".join(rendered) + bg_mantle + (" " * pad_r) + RST

        plain = truncate("enter · esc", term_w)
        return bg_mantle + fg(c_sub0) + center_plain(plain, term_w) + RST

    max_card_h = 9 if any(p.get("shortcut") for p in popups) else 8

    def render_frame(selected, term_w, term_h):
        grid, card_w, card_h, gap_x, gap_y = choose_layout(len(popups), term_w, term_h, max_card_h)
        rows = [bg_mantle + (" " * term_w) + RST for _ in range(term_h)]

        left_hdr_plain = "   Home"
        right_hdr_plain = "C-Space m  "
        if term_w >= disp_width(left_hdr_plain) + disp_width(right_hdr_plain) + 2:
            gap = term_w - disp_width(left_hdr_plain) - disp_width(right_hdr_plain)
            rows[0] = (
                bg_mantle + "  "
                + fg(c_lav) + BOLD + "" + RST
                + bg_mantle + fg(c_fg) + BOLD + " Home" + RST
                + bg_mantle + (" " * gap)
                + fg(c_ov1) + right_hdr_plain + RST
            )
        else:
            hdr = truncate(" Home", max(1, term_w - 2))
            rows[0] = bg_mantle + fg(c_lav) + BOLD + center_plain(hdr, term_w) + RST

        rule = bg_mantle + " " + fg(c_s1) + ("─" * max(0, term_w - 2)) + bg_mantle + (" " if term_w >= 2 else "") + RST
        if term_h >= 2:
            rows[1] = rule
        if term_h >= 4:
            rows[term_h - 2] = rule
        if term_h >= 3:
            rows[term_h - 1] = build_footer(len(popups), term_w)

        body_top = 2 if term_h >= 4 else 1
        body_h = max(1, (term_h - 2) - body_top) if term_h >= 4 else max(1, term_h - 2)
        grid_h = len(grid) * card_h + max(0, len(grid) - 1) * gap_y
        start_y = body_top + max(0, (body_h - grid_h) // 2)

        hitboxes = []
        for r_idx, row_items in enumerate(grid):
            top_y = start_y + r_idx * (card_h + gap_y)
            row_w = len(row_items) * card_w + max(0, len(row_items) - 1) * gap_x
            start_x = max(0, (term_w - row_w) // 2)

            rendered_cards = [
                render_card_lines(popups[idx], idx, card_w, card_h, idx == selected)
                for idx in row_items
            ]

            for c_idx, idx in enumerate(row_items):
                left_x = start_x + c_idx * (card_w + gap_x)
                hitboxes.append((idx, left_x + 1, top_y + 1, left_x + card_w, top_y + card_h))

            pad_right = max(0, term_w - start_x - row_w)
            for line_i in range(card_h):
                y = top_y + line_i
                if y < body_top or y >= term_h - 2:
                    continue
                parts = [bg_mantle + (" " * start_x)]
                for c_idx, card_lines in enumerate(rendered_cards):
                    if c_idx > 0:
                        parts.append(bg_mantle + (" " * gap_x))
                    parts.append(card_lines[line_i])
                if pad_right > 0:
                    parts.append(bg_mantle + (" " * pad_right))
                parts.append(RST)
                rows[y] = "".join(parts)

        out = ["\033[?2026h\033[?25l"]
        for i, line in enumerate(rows):
            out.append(f"\033[{i + 1};1H{line}")
        out.append("\033[?2026l")
        return "".join(out), grid, hitboxes

    hotkey_map = {}
    for i, item in enumerate(popups):
        key = item.get("key", "")
        if key:
            hotkey_map[key.lower()] = i
        for alias in item.get("aliases", []):
            if alias:
                hotkey_map[alias.lower()] = i

    stdin_fd = sys.stdin.fileno()
    stdout_fd = sys.stdout.fileno()
    old_tty = termios.tcgetattr(stdin_fd)
    resized = [False]

    def on_winch(_signum, _frame):
        resized[0] = True

    signal.signal(signal.SIGWINCH, on_winch)

    selected = 0
    pressed_idx = None
    chosen = None
    buf = ""

    def get_size():
        sz = shutil.get_terminal_size(fallback=(68, 22))
        return max(20, sz.columns), max(8, sz.lines)

    try:
        tty.setraw(stdin_fd)
        os.write(stdout_fd, b"\033[?1049h\033[?25l\033[?1000h\033[?1003h\033[?1006h")

        term_w, term_h = get_size()
        frame, grid, hitboxes = render_frame(selected, term_w, term_h)
        os.write(stdout_fd, frame.encode("utf-8"))

        while True:
            if resized[0]:
                resized[0] = False
                term_w, term_h = get_size()
                frame, grid, hitboxes = render_frame(selected, term_w, term_h)
                os.write(stdout_fd, frame.encode("utf-8"))

            try:
                ready, _, _ = select.select([stdin_fd], [], [], 0.1)
            except (InterruptedError, OSError) as exc:
                if getattr(exc, "errno", None) == errno.EINTR:
                    continue
                break

            if not ready:
                continue

            try:
                raw = os.read(stdin_fd, 4096)
            except OSError as exc:
                if exc.errno == errno.EINTR:
                    continue
                break

            if not raw:
                break

            buf += raw.decode("utf-8", errors="ignore")
            tokens, buf = read_tokens(stdin_fd, buf)

            prev_selected = selected
            done = False

            for tok in tokens:
                kind = tok[0]
                if kind == "esc":
                    done = True
                    break
                if kind == "mouse":
                    _, btn, mx, my, action = tok
                    hit = hit_test(hitboxes, mx, my)
                    is_motion = bool(btn & 32)
                    base_btn = btn & 3
                    if is_motion:
                        if hit is not None:
                            selected = hit
                    elif base_btn == 0 and action == "M":
                        pressed_idx = hit
                        if hit is not None:
                            selected = hit
                    elif base_btn == 0 and action == "m":
                        if hit is not None and hit == pressed_idx:
                            chosen = popups[hit]["id"]
                            done = True
                            break
                        pressed_idx = None
                elif kind == "csi":
                    seq = tok[1]
                    if seq == "\x1b[A":
                        selected = move_selection(grid, selected, "up")
                    elif seq == "\x1b[B":
                        selected = move_selection(grid, selected, "down")
                    elif seq == "\x1b[C":
                        selected = move_selection(grid, selected, "right")
                    elif seq == "\x1b[D":
                        selected = move_selection(grid, selected, "left")
                    elif seq == "\x1b[Z":
                        selected = (selected - 1) % len(popups)
                    elif seq in ("\x1b[H", "\x1b[1~"):
                        selected = 0
                    elif seq in ("\x1b[F", "\x1b[4~"):
                        selected = len(popups) - 1
                elif kind == "ss3":
                    seq = tok[1]
                    if seq == "\x1bOA":
                        selected = move_selection(grid, selected, "up")
                    elif seq == "\x1bOB":
                        selected = move_selection(grid, selected, "down")
                    elif seq == "\x1bOC":
                        selected = move_selection(grid, selected, "right")
                    elif seq == "\x1bOD":
                        selected = move_selection(grid, selected, "left")
                elif kind == "char":
                    ch = tok[1]
                    if ch in ("\x03", "\x04"):
                        done = True
                        break
                    if ch in ("\r", "\n", " "):
                        chosen = popups[selected]["id"]
                        done = True
                        break
                    if ch == "\t":
                        selected = (selected + 1) % len(popups)
                        continue
                    low = ch.lower()
                    if low in hotkey_map:
                        chosen = popups[hotkey_map[low]]["id"]
                        done = True
                        break
                    if "1" <= ch <= "9":
                        idx = int(ch) - 1
                        if idx < len(popups):
                            chosen = popups[idx]["id"]
                            done = True
                            break
                    if ch == "h":
                        selected = move_selection(grid, selected, "left")
                    elif ch == "j":
                        selected = move_selection(grid, selected, "down")
                    elif ch == "k":
                        selected = move_selection(grid, selected, "up")
                    elif ch == "l":
                        selected = move_selection(grid, selected, "right")
                    elif low == "q":
                        done = True
                        break

            if done:
                break

            if selected != prev_selected:
                frame, grid, hitboxes = render_frame(selected, term_w, term_h)
                os.write(stdout_fd, frame.encode("utf-8"))
    finally:
        os.write(stdout_fd, b"\033[?1003l\033[?1002l\033[?1000l\033[?1006l\033[?25h\033[?1049l")
        termios.tcsetattr(stdin_fd, termios.TCSADRAIN, old_tty)

    if chosen:
        with open(choice_file, "w", encoding="utf-8") as fh:
            fh.write(chosen)


if __name__ == "__main__":
    main()
