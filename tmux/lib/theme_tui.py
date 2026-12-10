#!/usr/bin/env python3
"""Interactive Theme picker split-pane TUI with live preview for dotfiles/tmux/theme.sh."""

import errno
import os
import select
import shutil
import signal
import subprocess
import sys
import termios
import time
import tty

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from tui import (
    BOLD,
    RST,
    bg,
    disp_width,
    fg,
    fit_plain,
    hit_test,
    is_light,
    load_all_themes,
    read_tokens,
    truncate,
    write_pointer_shape,
)


def _tok(t, key, fallback_key):
    ref = t.get(key, "").strip()
    if ref and ref in t:
        return t[ref]
    return t[fallback_key]


def build_footer(t, n, term_w):
    bg_m = bg(t["THM_MANTLE"])
    c_lav = fg(t["THM_LAVENDER"])
    c_sub = fg(t["THM_SUBTEXT_0"])
    c_ov = fg(t["THM_OVERLAY_1"])
    num_range = f"1-{min(n, 9)}"

    full = [("j/k", " move"), (num_range, " jump"), ("⏎", " keep"), ("esc", " cancel")]
    compact = [("j/k", " move"), ("⏎", " keep"), ("esc", " cancel")]
    tiny = [("⏎", " keep"), ("esc", " cancel")]

    for parts in (full, compact, tiny):
        plain = "  ·  ".join(k + v for k, v in parts)
        if disp_width(plain) + 2 <= term_w:
            rendered = []
            for i, (k, v) in enumerate(parts):
                if i > 0:
                    rendered.append(c_ov + "  ·  ")
                rendered.append(c_lav + k + c_sub + v)
            pad_l = (term_w - disp_width(plain)) // 2
            pad_r = term_w - disp_width(plain) - pad_l
            return bg_m + (" " * pad_l) + "".join(rendered) + bg_m + (" " * pad_r) + RST

    plain = truncate("⏎ keep · esc cancel", term_w)
    pad = max(0, term_w - disp_width(plain))
    return bg_m + c_sub + plain + (" " * pad) + RST


def render_spans(spans, width, canvas_bg):
    out = [canvas_bg]
    used = 0
    for style, text in spans:
        if used >= width:
            break
        piece = truncate(text, width - used)
        out.append(style + piece)
        used += disp_width(piece)
    if used < width:
        out.append(canvas_bg + (" " * (width - used)))
    out.append(RST)
    return "".join(out)


def _build_preview_bar(t, width, c_canvas):
    bar_w = max(0, width - 4)
    if bar_w < 16:
        return None

    transparent = t.get("TMUX_BAR_STYLE") == "transparent"
    bar_bg_hex = t["TERM_BG"] if transparent else t["THM_BG"]
    bar_bg = bg(bar_bg_hex)
    tab_style = t.get("TMUX_TAB_STYLE", "rounded") or "rounded"
    is_palette = t.get("TMUX_TAB_COLORS") == "palette"
    semantic = t.get("TMUX_CLAUDE_SEMANTIC") == "true"
    animate = t.get("TMUX_ANIMATE", "none") or "none"

    pal_raw = [k.strip() for k in t.get("TMUX_TAB_PALETTE", "").split(",") if k.strip()]
    pal = [t[k] for k in pal_raw if k in t]
    if len(pal) < 2:
        pal = [t["THM_TEAL"], t["THM_SKY"], t["THM_MAUVE"], t["THM_PINK"], t["THM_PEACH"]]

    sess_bg_hex = _tok(t, "TMUX_SESSION_BG", "THM_SURFACE_1")
    sess_fg_hex = _tok(t, "TMUX_SESSION_FG", "THM_LAVENDER")
    if is_palette:
        t1_num_bg_hex = pal[0]
        t1_num_fg_hex = t["THM_CRUST"]
        t2_num_bg_hex = t["THM_SURFACE_1"]
        t2_num_fg_hex = pal[1]
    else:
        t1_num_bg_hex = _tok(t, "TMUX_ACTIVE_TAB_COLOR", "THM_LAVENDER")
        t1_num_fg_hex = t["THM_CRUST"]
        t2_num_bg_hex = _tok(t, "TMUX_INACTIVE_TAB_COLOR", "THM_OVERLAY_2")
        t2_num_fg_hex = t["THM_CRUST"]

    home_fg_hex = _tok(t, "TMUX_HOME_COLOR", "THM_SUBTEXT_0")
    run_icon = "⠋" if (semantic and animate != "none") else "⟳"
    run_col = t["THM_YELLOW"] if semantic else t["THM_LAVENDER"]
    done_col = t["THM_GREEN"] if semantic else t["THM_LAVENDER"]

    if tab_style == "slanted":
        lcap, mid, rcap = "", "", ""
    elif tab_style == "basic":
        lcap, mid, rcap = " ", " ", " "
    else:
        lcap, mid, rcap = "", " ", ""

    spans = [(c_canvas, "  ")]
    # Session pill
    if t.get("TMUX_SESSION_BG"):
        if tab_style == "slanted":
            spans.append((bg(sess_bg_hex) + fg(sess_fg_hex) + BOLD, " dev "))
            spans.append((bar_bg + fg(sess_bg_hex), ""))
        elif tab_style == "rounded":
            spans.append((bar_bg + fg(sess_bg_hex), ""))
            spans.append((bg(sess_bg_hex) + fg(sess_fg_hex) + BOLD, "dev"))
            spans.append((bar_bg + fg(sess_bg_hex), ""))
        else:
            spans.append((bg(sess_bg_hex) + fg(sess_fg_hex) + BOLD, " dev "))
    else:
        spans.append((bg(sess_bg_hex) + fg(sess_fg_hex) + BOLD, " dev "))
    spans.append((bar_bg, " "))

    # Active tab 1
    if tab_style == "basic":
        spans.append((bg(t1_num_bg_hex) + fg(t1_num_fg_hex) + BOLD, " 1 "))
        spans.append((bg(t["THM_SURFACE_1"]) + fg(t["THM_FG"]) + BOLD, " app "))
        spans.append((bg(t["THM_SURFACE_1"]) + fg(run_col), run_icon + " "))
    else:
        spans.append((bar_bg + fg(t1_num_bg_hex), lcap))
        spans.append((bg(t1_num_bg_hex) + fg(t1_num_fg_hex) + BOLD, " 1" if tab_style == "slanted" else "1"))
        if tab_style == "slanted":
            spans.append((bg(t["THM_SURFACE_1"]) + fg(t1_num_bg_hex), mid))
        else:
            spans.append((bg(t1_num_bg_hex), mid))
        spans.append((bg(t["THM_SURFACE_1"]) + fg(t["THM_FG"]) + BOLD, " app "))
        spans.append((bg(t["THM_SURFACE_1"]) + fg(run_col), run_icon))
        spans.append((bar_bg + fg(t["THM_SURFACE_1"]), rcap))

    spans.append((bar_bg, " "))

    # Inactive tab 2
    t2_txt_fg = t["THM_SUBTEXT_0"] if is_palette else t["THM_FG"]
    if tab_style == "basic":
        spans.append((bg(t2_num_bg_hex) + fg(t2_num_fg_hex) + BOLD, " 2 "))
        spans.append((bg(t["THM_SURFACE_0"]) + fg(t2_txt_fg), " api "))
        spans.append((bg(t["THM_SURFACE_0"]) + fg(done_col), "✓ "))
    else:
        spans.append((bar_bg + fg(t2_num_bg_hex), lcap))
        spans.append((bg(t2_num_bg_hex) + fg(t2_num_fg_hex) + (BOLD if is_palette else ""), " 2" if tab_style == "slanted" else "2"))
        if tab_style == "slanted":
            spans.append((bg(t["THM_SURFACE_0"]) + fg(t2_num_bg_hex), mid))
        else:
            spans.append((bg(t2_num_bg_hex), mid))
        spans.append((bg(t["THM_SURFACE_0"]) + fg(t2_txt_fg), " api "))
        spans.append((bg(t["THM_SURFACE_0"]) + fg(done_col), "✓"))
        spans.append((bar_bg + fg(t["THM_SURFACE_0"]), rcap))

    # Right-side animation + home icon
    right_spans = []
    if animate == "aurora":
        right_spans.extend([
            (bar_bg + fg(t["THM_GREEN"]), "•"),
            (bar_bg + fg(t["THM_TEAL"]), "•"),
            (bar_bg + fg(t["THM_MAUVE"]), "• "),
        ])
    elif animate == "neon":
        right_spans.extend([
            (bar_bg + fg(t["THM_TEAL"]), "▸"),
            (bar_bg + fg(t["THM_PINK"]), "▸"),
            (bar_bg + fg(t["THM_YELLOW"]), "▸ "),
        ])
    elif animate == "cosmos":
        right_spans.append((bar_bg + fg(t["THM_YELLOW"]), "✦ "))
    right_spans.append((bar_bg + fg(home_fg_hex), " "))

    left_w = sum(disp_width(txt) for _, txt in spans[1:])
    right_w = sum(disp_width(txt) for _, txt in right_spans)
    gap = bar_w - left_w - right_w
    if gap >= 1:
        spans.append((bar_bg, " " * gap))
        spans.extend(right_spans)
        spans.append((c_canvas, "  "))
        return render_spans(spans, width, c_canvas)

    # Compact fallback when preview pane is narrow
    compact_spans = spans[:7]
    used = sum(disp_width(txt) for _, txt in compact_spans[1:])
    if bar_w > used:
        compact_spans.append((bar_bg, " " * (bar_w - used)))
    compact_spans.append((c_canvas, "  "))
    return render_spans(compact_spans, width, c_canvas)


def build_preview_lines(t, original_slug, width, height):
    c_canvas = bg(t["TERM_BG"])
    c_fg = fg(t["TERM_FG"])
    c_acc = fg(t["SWATCH_1"])
    c_sub = fg(t["THM_SUBTEXT_0"])
    c_ov = fg(t["THM_OVERLAY_1"])
    c_s1 = fg(t["THM_SURFACE_1"])
    c_green = fg(t["THM_GREEN"])
    a = [fg(t[f"TERM_ANSI_{i}"]) for i in range(16)]

    blank = c_canvas + (" " * width) + RST
    lines = []

    if height >= 14:
        lines.append(blank)

    mode_lbl = "light" if is_light(t["TERM_BG"]) else "dark"
    title_spans = [
        (c_canvas, "  "),
        (c_canvas + c_acc + BOLD, t["THEME_NAME"]),
        (c_canvas + c_ov, f"  ·  {mode_lbl}"),
    ]
    if t["slug"] == original_slug:
        title_spans.append((c_canvas + c_ov, "  ·  "))
        title_spans.append((c_canvas + c_green, "active"))
    lines.append(render_spans(title_spans, width, c_canvas))

    font_parts = [t["FONT_LABEL"]]
    iterm_font = t.get("ITERM_FONT", "").strip()
    if iterm_font:
        toks = iterm_font.split()
        if toks and toks[-1].isdigit():
            font_parts.append(f"{toks[-1]}pt")
        if t.get("ITERM_LIGATURES") == "true":
            font_parts.append("ligatures")
    else:
        font_parts.append("Default profile")
    lines.append(render_spans(
        [(c_canvas, "  "), (c_canvas + c_sub, " · ".join(font_parts))],
        width, c_canvas,
    ))

    tag = t.get("THEME_TAG", "").strip()
    if tag and height >= 13:
        lines.append(render_spans(
            [(c_canvas, "  "), (c_canvas + c_ov, tag)],
            width, c_canvas,
        ))

    rule_w = max(0, width - 2)
    lines.append(c_canvas + " " + c_s1 + ("─" * rule_w) + c_canvas + (" " if width >= 2 else "") + RST)

    bar_line = _build_preview_bar(t, width, c_canvas)
    if bar_line is not None:
        lines.append(bar_line)

    if height >= 13:
        lines.append(blank)

    lines.append(render_spans([
        (c_canvas, "  "),
        (c_canvas + a[4] + BOLD, "~/dotfiles"),
        (c_canvas, "  "),
        (c_canvas + a[5], "main"),
        (c_canvas + a[2], " ✓"),
    ], width, c_canvas))
    lines.append(render_spans([
        (c_canvas, "  "),
        (c_canvas + c_acc + BOLD, "❯ "),
        (c_canvas + c_fg, "git status --short"),
    ], width, c_canvas))
    lines.append(render_spans([
        (c_canvas, "  "),
        (c_canvas + a[3] + BOLD, "M "),
        (c_canvas + c_fg, "tmux/theme.sh"),
    ], width, c_canvas))
    lines.append(render_spans([
        (c_canvas, "  "),
        (c_canvas + a[5], "fn "),
        (c_canvas + a[4], "pick"),
        (c_canvas + c_fg, "(t) "),
        (c_canvas + a[6], "=> "),
        (c_canvas + a[3], "t "),
        (c_canvas + a[6], "!= "),
        (c_canvas + c_fg, "cur "),
        (c_canvas + a[6], "-> "),
        (c_canvas + a[2], "apply"),
        (c_canvas + c_fg, "(t)"),
    ], width, c_canvas))

    if height >= 12:
        lines.append(blank)

    norm_spans = [(c_canvas, "  ")]
    for i in range(8):
        norm_spans.append((c_canvas + a[i], "██"))
        if i < 7:
            norm_spans.append((c_canvas, " "))
    if width >= 35:
        norm_spans.append((c_canvas + c_ov, "   normal"))
    lines.append(render_spans(norm_spans, width, c_canvas))

    bright_spans = [(c_canvas, "  ")]
    for i in range(8, 16):
        bright_spans.append((c_canvas + a[i], "██"))
        if i < 15:
            bright_spans.append((c_canvas, " "))
    if width >= 35:
        bright_spans.append((c_canvas + c_ov, "   bright"))
    lines.append(render_spans(bright_spans, width, c_canvas))

    while len(lines) < height:
        lines.append(blank)
    return lines[:height]


def render_frame(themes, original_slug, selected, scroll_top, term_w, term_h):
    t = themes[selected]
    bg_m = bg(t["THM_MANTLE"])
    bg_s1 = bg(t["THM_SURFACE_1"])
    c_fg = fg(t["THM_FG"])
    c_lav = fg(t["THM_LAVENDER"])
    c_ov = fg(t["THM_OVERLAY_1"])
    c_s1 = fg(t["THM_SURFACE_1"])

    rows = [bg_m + (" " * term_w) + RST for _ in range(term_h)]

    count_str = f"  ({selected + 1}/{len(themes)})"
    left_hdr = f"  Themes  ·  live preview{count_str}"
    right_hdr = "C-Space g  "
    if term_w >= disp_width(left_hdr) + disp_width(right_hdr) + 2:
        gap = term_w - disp_width(left_hdr) - disp_width(right_hdr)
        rows[0] = (
            bg_m + "  "
            + c_lav + BOLD + "Themes" + RST
            + bg_m + c_ov + f"  ·  live preview{count_str}"
            + bg_m + (" " * gap)
            + c_ov + right_hdr + RST
        )
    else:
        hdr = truncate("Themes", max(1, term_w - 4))
        rows[0] = bg_m + "  " + c_lav + BOLD + hdr + RST + bg_m + (" " * max(0, term_w - 2 - disp_width(hdr))) + RST

    rule = bg_m + " " + c_s1 + ("─" * max(0, term_w - 2)) + bg_m + (" " if term_w >= 2 else "") + RST
    if term_h >= 2:
        rows[1] = rule
    if term_h >= 4:
        rows[term_h - 2] = rule
    if term_h >= 3:
        rows[term_h - 1] = build_footer(t, len(themes), term_w)

    body_top = 2 if term_h >= 4 else 1
    body_h = max(1, (term_h - 2) - body_top) if term_h >= 4 else max(1, term_h - 2)

    show_preview = term_w >= 56
    if show_preview:
        left_w = min(33, max(24, int(term_w * 0.39)))
        right_w = term_w - left_w - 1
    else:
        left_w = term_w
        right_w = 0

    n = len(themes)
    if n <= body_h:
        scroll_top = 0
        top_pad = 1 if body_h >= n + 2 else 0
        visible_rows = n
    else:
        top_pad = 0
        visible_rows = body_h
        max_scroll = max(0, n - visible_rows)
        if selected < scroll_top:
            scroll_top = selected
        elif selected >= scroll_top + visible_rows:
            scroll_top = selected - visible_rows + 1
        scroll_top = max(0, min(scroll_top, max_scroll))

    has_above = scroll_top > 0
    has_below = (scroll_top + visible_rows) < n

    left_lines = [bg_m + (" " * left_w) + RST for _ in range(body_h)]
    hitboxes = []

    num_w = len(str(n))
    prefix_w = 5 + num_w

    for offset in range(visible_rows):
        idx = scroll_top + offset
        if idx >= n:
            break
        row_i = top_pad + offset
        if row_i >= body_h:
            break
        item = themes[idx]
        is_sel = idx == selected
        is_orig = item["slug"] == original_slug
        r_bg = bg_s1 if is_sel else bg_m
        ptr = (c_lav + "▎") if is_sel else " "
        num_str = f"{idx + 1:>{num_w}}"
        num_style = (c_lav + BOLD) if is_sel else c_ov
        dot = (c_lav + "●") if is_orig else " "

        show_swatches = left_w >= 24
        scroll_ind = ""
        if offset == 0 and has_above:
            scroll_ind = "▲"
        elif offset == visible_rows - 1 and has_below:
            scroll_ind = "▼"

        swatch_w = 5 if show_swatches else 0
        name_budget = max(4, left_w - prefix_w - swatch_w - 1)
        disp_name = fit_plain(item["THEME_NAME"], name_budget)
        name_style = (c_fg + BOLD) if is_sel else c_fg

        if show_swatches:
            sw2 = item.get("SWATCH_2") or item["THM_MAUVE"]
            tail_ch = (c_ov + scroll_ind) if scroll_ind else " "
            sw = (
                " "
                + fg(item["TERM_BG"]) + "█"
                + fg(item["SWATCH_1"]) + "█"
                + fg(sw2) + "█"
                + tail_ch
            )
        else:
            sw = (c_ov + scroll_ind) if scroll_ind else ""

        used = prefix_w + disp_width(disp_name) + (swatch_w if show_swatches else disp_width(scroll_ind))
        trail = " " * max(0, left_w - used)
        left_lines[row_i] = (
            r_bg + ptr + " "
            + num_style + num_str + RST + r_bg + " "
            + dot + r_bg + " "
            + name_style + disp_name + RST + r_bg
            + trail + sw + RST
        )
        hitboxes.append((idx, 1, body_top + row_i + 1, left_w, body_top + row_i + 1))

    if show_preview:
        right_lines = build_preview_lines(t, original_slug, right_w, body_h)
        sep = bg_m + c_s1 + "│" + RST
        for i in range(body_h):
            rows[body_top + i] = left_lines[i] + sep + right_lines[i]
    else:
        for i in range(body_h):
            rows[body_top + i] = left_lines[i]

    out = ["\033[?2026h\033[?25l"]
    for i, line in enumerate(rows):
        out.append(f"\033[{i + 1};1H{line}")
    out.append("\033[?2026l")
    return "".join(out), hitboxes, scroll_top


def main():
    choice_file, original_slug, script_path, client = sys.argv[1:5]
    slugs = sys.argv[5:]
    themes = load_all_themes(slugs)
    if not themes:
        return

    stdin_fd = sys.stdin.fileno()
    stdout_fd = sys.stdout.fileno()
    old_tty = termios.tcgetattr(stdin_fd)
    resized = [False]

    def on_winch(_signum, _frame):
        resized[0] = True

    signal.signal(signal.SIGWINCH, on_winch)

    selected = next((i for i, it in enumerate(themes) if it["slug"] == original_slug), 0)
    scroll_top = 0
    last_previewed = original_slug
    pending_at = None
    active_proc = None
    chosen = None
    pressed_idx = None
    buf = ""
    in_tmux = bool(os.environ.get("TMUX"))
    pane_id = os.environ.get("TMUX_PANE", "")
    cur_pointer = None

    def set_pointer(shape):
        nonlocal cur_pointer
        if shape == cur_pointer:
            return
        cur_pointer = shape
        write_pointer_shape(stdout_fd, shape, in_tmux)

    def get_size():
        sz = shutil.get_terminal_size(fallback=(86, 23))
        return max(24, sz.columns), max(10, sz.lines)

    def maybe_dispatch_preview(force=False):
        nonlocal active_proc, last_previewed, pending_at
        if active_proc is not None:
            if active_proc.poll() is None:
                return
            active_proc = None
        want = themes[selected]["slug"]
        if want == last_previewed:
            pending_at = None
            return
        if not force and (pending_at is None or time.monotonic() < pending_at):
            return
        pending_at = None
        last_previewed = want
        argv = [script_path, "preview", want, client, pane_id]
        active_proc = subprocess.Popen(
            argv,
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )

    try:
        tty.setraw(stdin_fd)
        os.write(stdout_fd, b"\033[?1049h\033[?25l\033[?1000h\033[?1003h\033[?1006h")
        set_pointer("default")

        term_w, term_h = get_size()
        frame, hitboxes, scroll_top = render_frame(themes, original_slug, selected, scroll_top, term_w, term_h)
        os.write(stdout_fd, frame.encode("utf-8"))

        while True:
            maybe_dispatch_preview()

            if resized[0]:
                resized[0] = False
                term_w, term_h = get_size()
                frame, hitboxes, scroll_top = render_frame(themes, original_slug, selected, scroll_top, term_w, term_h)
                os.write(stdout_fd, frame.encode("utf-8"))

            timeout = 0.04 if (pending_at is not None or active_proc is not None) else 0.15
            try:
                ready, _, _ = select.select([stdin_fd], [], [], timeout)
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
            instant_preview = False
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
                    if btn == 64 and action == "M":
                        selected = (selected - 1) % len(themes)
                    elif btn == 65 and action == "M":
                        selected = (selected + 1) % len(themes)
                    elif is_motion:
                        set_pointer("pointer" if hit is not None else "default")
                    elif (btn & 3) == 0 and action == "M":
                        pressed_idx = hit
                    elif (btn & 3) == 0 and action == "m":
                        if hit is not None and hit == pressed_idx:
                            if hit == selected:
                                chosen = themes[hit]["slug"]
                                done = True
                                break
                            selected = hit
                            instant_preview = True
                        pressed_idx = None
                elif kind == "csi":
                    seq = tok[1]
                    if seq in ("\x1b[A", "\x1b[Z"):
                        selected = (selected - 1) % len(themes)
                    elif seq == "\x1b[B":
                        selected = (selected + 1) % len(themes)
                    elif seq == "\x1b[5~":
                        selected = max(0, selected - 5)
                    elif seq == "\x1b[6~":
                        selected = min(len(themes) - 1, selected + 5)
                    elif seq in ("\x1b[H", "\x1b[1~"):
                        selected = 0
                    elif seq in ("\x1b[F", "\x1b[4~"):
                        selected = len(themes) - 1
                elif kind == "ss3":
                    seq = tok[1]
                    if seq == "\x1bOA":
                        selected = (selected - 1) % len(themes)
                    elif seq == "\x1bOB":
                        selected = (selected + 1) % len(themes)
                elif kind == "char":
                    ch = tok[1]
                    if ch in ("\x03", "\x04", "q", "Q"):
                        done = True
                        break
                    if ch in ("\r", "\n", " "):
                        chosen = themes[selected]["slug"]
                        done = True
                        break
                    if ch in ("j", "\t", "n"):
                        selected = (selected + 1) % len(themes)
                    elif ch in ("k", "p"):
                        selected = (selected - 1) % len(themes)
                    elif ch == "g":
                        selected = 0
                    elif ch == "G":
                        selected = len(themes) - 1
                    elif "1" <= ch <= "9":
                        idx = int(ch) - 1
                        if idx < len(themes):
                            if idx == selected:
                                chosen = themes[idx]["slug"]
                                done = True
                                break
                            selected = idx
                            instant_preview = True

            if done:
                break

            if selected != prev_selected:
                frame, hitboxes, scroll_top = render_frame(themes, original_slug, selected, scroll_top, term_w, term_h)
                os.write(stdout_fd, frame.encode("utf-8"))
                if instant_preview:
                    pending_at = time.monotonic()
                    maybe_dispatch_preview(force=True)
                else:
                    pending_at = time.monotonic() + 0.12
    finally:
        if active_proc is not None:
            try:
                active_proc.wait(timeout=3)
            except Exception:
                pass
        set_pointer("")
        os.write(stdout_fd, b"\033[?1003l\033[?1002l\033[?1000l\033[?1006l\033[?25h\033[?1049l")
        termios.tcsetattr(stdin_fd, termios.TCSADRAIN, old_tty)

    with open(choice_file, "w", encoding="utf-8") as fh:
        fh.write(f"{chosen or ''}\n{last_previewed}\n")


if __name__ == "__main__":
    main()
