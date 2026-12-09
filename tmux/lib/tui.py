"""Shared terminal, color, Unicode layout, input, and theme helpers for tmux TUIs."""

import os
import re
import select
import unicodedata

RST = "\033[0m"
BOLD = "\033[1m"
SGR_MOUSE_RE = re.compile(r"^\x1b\[<(\d+);(\d+);(\d+)([Mm])")
CSI_RE = re.compile(r"^\x1b\[[0-9;?]*[A-Za-z~]")
SS3_RE = re.compile(r"^\x1bO[A-Za-z]")

_KV_RE = re.compile(r'^([A-Z0-9_]+)="([^"]*)"$')

TMUX_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
THEMES_DIR = os.path.join(TMUX_DIR, "themes")
STATE_FILE = os.path.join(
    os.environ.get("XDG_STATE_HOME") or os.path.join(os.path.expanduser("~"), ".local", "state"),
    "tmux-theme",
)


def hex_rgb(value):
    h = value.lstrip("#")
    return int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16)


def fg(color):
    r, g, b = hex_rgb(color)
    return f"\033[38;2;{r};{g};{b}m"


def bg(color):
    r, g, b = hex_rgb(color)
    return f"\033[48;2;{r};{g};{b}m"


def is_light(hex_color):
    r, g, b = hex_rgb(hex_color)
    return (r * 299 + g * 587 + b * 114) / 1000 > 128


def parse_theme_file(path, slug=None):
    data = {}
    if slug is not None:
        data["slug"] = slug
    with open(path, "r", encoding="utf-8") as fh:
        for line in fh:
            m = _KV_RE.match(line.strip())
            if m:
                data[m.group(1)] = m.group(2)
    return data


def load_active_theme(override=None):
    slug = override or ""
    if not slug or not os.path.isfile(os.path.join(THEMES_DIR, f"{slug}.sh")):
        slug = "coolnight"
        if os.path.isfile(STATE_FILE):
            try:
                saved = open(STATE_FILE, "r", encoding="utf-8").read().strip()
                if saved and os.path.isfile(os.path.join(THEMES_DIR, f"{saved}.sh")):
                    slug = saved
            except OSError:
                pass
    return parse_theme_file(os.path.join(THEMES_DIR, f"{slug}.sh"), slug=slug)


def load_all_themes(slugs):
    items = []
    for slug in slugs:
        path = os.path.join(THEMES_DIR, f"{slug}.sh")
        if os.path.isfile(path):
            items.append(parse_theme_file(path, slug=slug))
    return items


def char_width(ch):
    if unicodedata.combining(ch):
        return 0
    return 2 if unicodedata.east_asian_width(ch) in ("W", "F") else 1


def disp_width(text):
    return sum(char_width(ch) for ch in text)


def truncate(text, max_w):
    if max_w <= 0:
        return ""
    if disp_width(text) <= max_w:
        return text
    if max_w == 1:
        return "…"
    out = []
    w = 0
    for ch in text:
        cw = char_width(ch)
        if w + cw > max_w - 1:
            break
        out.append(ch)
        w += cw
    return "".join(out) + "…"


def fit_plain(text, width):
    t = truncate(text, width)
    return t + (" " * max(0, width - disp_width(t)))


def center_plain(text, width):
    t = truncate(text, width)
    w = disp_width(t)
    pad_l = (width - w) // 2
    pad_r = width - w - pad_l
    return (" " * pad_l) + t + (" " * pad_r)


def hit_test(hitboxes, mx, my):
    for idx, x1, y1, x2, y2 in hitboxes:
        if x1 <= mx <= x2 and y1 <= my <= y2:
            return idx
    return None


def read_tokens(fd, buf):
    tokens = []
    while buf:
        if buf[0] == "\x1b":
            m = SGR_MOUSE_RE.match(buf)
            if m:
                tokens.append(("mouse", int(m.group(1)), int(m.group(2)), int(m.group(3)), m.group(4)))
                buf = buf[m.end():]
                continue
            m = CSI_RE.match(buf)
            if m:
                tokens.append(("csi", m.group(0)))
                buf = buf[m.end():]
                continue
            m = SS3_RE.match(buf)
            if m:
                tokens.append(("ss3", m.group(0)))
                buf = buf[m.end():]
                continue
            # Incomplete escape sequence: wait briefly for trailing bytes
            if len(buf) == 1 or (buf.startswith("\x1b[") and len(buf) < 24):
                r, _, _ = select.select([fd], [], [], 0.025)
                if r:
                    chunk = os.read(fd, 1024).decode("utf-8", errors="ignore")
                    if chunk:
                        buf += chunk
                        continue
            if buf == "\x1b":
                tokens.append(("esc",))
                buf = ""
            else:
                buf = buf[1:]
        else:
            tokens.append(("char", buf[0]))
            buf = buf[1:]
    return tokens, buf


def write_pointer_shape(stdout_fd, shape, in_tmux):
    # OSC 22 sets the host terminal mouse pointer (default=arrow, pointer=hand, ""=reset).
    osc = f"\033]22;{shape}\007"
    seq = f"\033Ptmux;\033{osc}\033\\" if in_tmux else osc
    os.write(stdout_fd, seq.encode("ascii"))
