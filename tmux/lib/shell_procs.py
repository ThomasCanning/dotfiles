#!/usr/bin/env python3
"""Discover, format, preview, and safely kill running shell processes and listening ports."""

import os
import re
import signal
import subprocess
import sys
import textwrap
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from tui import BOLD, RST, fg, load_active_theme, truncate

SEP = "\x1f"
UL = "\033[4m"
LOCAL_HOSTS = {"*", "0.0.0.0", "::", "[::]", "127.0.0.1", "::1", "[::1]", "localhost"}
SHELL_NAMES = {"zsh", "-zsh", "bash", "-bash", "sh", "-sh", "fish", "-fish", "tcsh", "-tcsh", "csh", "dash", "nu"}
NOISE_NAMES = {"gitstatusd", "gitstatusd-darwin-arm64", "gitstatusd-darwin-x86_64", "caffeinate", "login"}
SEMVER_RE = re.compile(r"^\d+\.\d+\.\d+$")
GUI_PATH_PREFIXES = ("/System/", "/Applications/", "/Library/", "/usr/libexec/")
ANSI_RE = re.compile(r"\x1b\[[0-9;?]*[ -/]*[@-~]|\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)")


def _run(argv):
    try:
        res = subprocess.run(argv, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True, timeout=4)
        return res.stdout if res.returncode == 0 else ""
    except Exception:
        return ""


def _base_cmd(token):
    if not token:
        return ""
    base = os.path.basename(token)
    return base


def _is_shell_binary(args_str):
    parts = args_str.split()
    return bool(parts and _base_cmd(parts[0]) in SHELL_NAMES)


def _is_shell(args_str):
    parts = args_str.split()
    if not parts:
        return False
    base = _base_cmd(parts[0])
    if base not in SHELL_NAMES:
        return False
    # Interactive / login shells only (not `sh -c vite` or `bash script.sh`)
    for tok in parts[1:]:
        if tok in ("-c", "-lc", "-ilc") or not tok.startswith("-"):
            return False
    return True


def _is_claude_proc(args_str):
    parts = args_str.split()
    if not parts:
        return False
    base = _base_cmd(parts[0])
    if base == "claude" or SEMVER_RE.match(base):
        return True
    if "/.claude/" in parts[0] and "claude" in base.lower():
        return True
    return False


def _is_noise_proc(proc):
    stat = proc["stat"]
    if stat.startswith("Z"):
        return True
    parts = proc["args"].split()
    if not parts:
        return True
    base = _base_cmd(parts[0])
    if base in NOISE_NAMES or base.startswith("gitstatusd"):
        return True
    if proc["args"].strip() == "<defunct>":
        return True
    return False


def _is_gui_or_system_app(args_str):
    parts = args_str.split()
    if not parts:
        return True
    exe = parts[0]
    home = os.path.expanduser("~")
    if exe.startswith(GUI_PATH_PREFIXES):
        return True
    if exe.startswith(os.path.join(home, "Library") + "/"):
        return True
    if ".app/Contents/" in exe:
        return True
    return False


def _own_ancestors(procs):
    anc = set()
    pid = os.getpid()
    while pid > 1 and pid not in anc:
        anc.add(pid)
        p = procs.get(pid)
        if not p:
            break
        pid = p["ppid"]
    return anc


def load_tmux_panes():
    fmt = SEP.join([
        "#{pane_pid}",
        "#{pane_id}",
        "#{session_name}",
        "#{window_index}",
        "#{window_name}",
        "#{pane_current_path}",
        "#{pane_floating_flag}",
        "#{pane_tty}",
        "#{@claude_state}",
        "#{pane_current_command}",
    ])
    out = _run(["tmux", "list-panes", "-a", "-F", fmt])
    panes = {}
    for line in out.splitlines():
        parts = line.split(SEP)
        if len(parts) < 10:
            continue
        try:
            pane_pid = int(parts[0])
        except ValueError:
            continue
        tty_short = parts[7].replace("/dev/", "")
        panes[pane_pid] = {
            "pane_pid": pane_pid,
            "pane_id": parts[1],
            "session": parts[2],
            "widx": parts[3],
            "wname": parts[4],
            "path": parts[5],
            "floating": parts[6] == "1",
            "tty": tty_short,
            "claude_state": parts[8],
            "pane_cmd": parts[9],
        }
    return panes


def load_processes():
    uid = str(os.getuid())
    out = _run([
        "ps", "-u", uid, "-ww",
        "-o", "pid=,ppid=,pgid=,tty=,stat=,etime=,pcpu=,rss=,args=",
    ])
    procs = {}
    children = {}
    for line in out.splitlines():
        line = line.strip()
        if not line:
            continue
        parts = line.split(None, 8)
        if len(parts) < 9:
            continue
        try:
            pid = int(parts[0])
            ppid = int(parts[1])
            pgid = int(parts[2])
            pcpu = float(parts[6])
            rss_kb = int(parts[7])
        except ValueError:
            continue
        proc = {
            "pid": pid,
            "ppid": ppid,
            "pgid": pgid,
            "tty": parts[3],
            "stat": parts[4],
            "etime": parts[5],
            "pcpu": pcpu,
            "rss_kb": rss_kb,
            "args": parts[8],
        }
        procs[pid] = proc
        children.setdefault(ppid, []).append(pid)
    return procs, children


def load_listening_ports():
    uid = str(os.getuid())
    out = _run(["lsof", "-nP", "-a", "-u", uid, "-iTCP", "-sTCP:LISTEN", "-F", "pn"])
    by_pid = {}
    cur_pid = None
    for line in out.splitlines():
        if not line:
            continue
        tag, val = line[0], line[1:]
        if tag == "p":
            try:
                cur_pid = int(val)
            except ValueError:
                cur_pid = None
        elif tag == "n" and cur_pid is not None:
            # Strip trailing " (LISTEN)" if present
            addr = val.split(" ", 1)[0]
            if ":" not in addr:
                continue
            host, port_s = addr.rsplit(":", 1)
            try:
                port = int(port_s)
            except ValueError:
                continue
            by_pid.setdefault(cur_pid, []).append((host, port))
    return by_pid


def _subtree_pids(root_pid, children):
    visited = []
    stack = [root_pid]
    seen = {root_pid}
    while stack:
        cur = stack.pop()
        visited.append(cur)
        for ch in children.get(cur, ()):
            if ch not in seen:
                seen.add(ch)
                stack.append(ch)
    return visited


def _has_meaningful_descendant(pid, procs, children, ports_by_pid):
    for d in _subtree_pids(pid, children):
        if d == pid:
            continue
        p = procs.get(d)
        if not p or _is_noise_proc(p):
            continue
        if d in ports_by_pid or not _is_shell(p["args"]):
            return True
    return False


def format_cmd(args_str):
    parts = args_str.split()
    if not parts:
        return ""
    first = _base_cmd(parts[0])
    rest = parts[1:]

    # Unwrap `sh -c <cmd>` or `zsh -ilc "<cmd>; exec zsh -l"`
    if first in ("sh", "bash", "zsh") and len(rest) >= 2 and rest[0] in ("-c", "-lc", "-ilc"):
        inner = " ".join(rest[1:]).strip()
        inner = re.sub(r";\s*exec\s+\S*(?:sh|zsh|bash|fish)\b.*$", "", inner).strip()
        if inner:
            return format_cmd(inner)

    # Collapse `node .../node_modules/.bin/vite ...` -> `vite ...`
    if first in ("node", "nodejs", "bun", "deno") and rest:
        script = rest[0]
        if "/node_modules/.bin/" in script or "/node_modules/" in script:
            tool = os.path.basename(script)
            if tool in ("index.js", "cli.js", "bin.js", "main.js"):
                segs = [s for s in script.split("/") if s and s != "node_modules"]
                tool = segs[-2] if len(segs) >= 2 else tool
            return " ".join([tool] + rest[1:])
        if script.startswith("/"):
            return " ".join([first, os.path.basename(script)] + rest[1:])

    # Collapse long Python binary paths (e.g. Homebrew Cellar Python.app)
    if first.lower().startswith("python"):
        label = "python3" if "3" in first else "python"
        cleaned = []
        for idx, tok in enumerate(rest):
            if idx == 0 and tok.startswith("/") and not tok.startswith("-"):
                cleaned.append(os.path.basename(tok))
            else:
                cleaned.append(tok)
        return " ".join([label] + cleaned)

    # Collapse `env FOO=bar cmd ...`
    if first == "env" and rest:
        i = 0
        while i < len(rest) and "=" in rest[i]:
            i += 1
        if i < len(rest):
            return format_cmd(" ".join(rest[i:]))

    return " ".join([first] + rest)


def format_etime(etime):
    s = etime.strip()
    days = 0
    if "-" in s:
        d_part, s = s.split("-", 1)
        try:
            days = int(d_part)
        except ValueError:
            days = 0
    parts = s.split(":")
    try:
        nums = [int(x) for x in parts]
    except ValueError:
        return etime
    if len(nums) == 3:
        hrs, mins, secs = nums
    elif len(nums) == 2:
        hrs, mins, secs = 0, nums[0], nums[1]
    else:
        return etime
    if days > 0:
        return f"{days}d {hrs}h"
    if hrs > 0:
        return f"{hrs}h {mins}m"
    if mins > 0:
        return f"{mins}m {secs}s"
    return f"{secs}s"


def format_mem(rss_kb):
    mb = rss_kb / 1024.0
    if mb >= 1024.0:
        return f"{mb / 1024.0:.1f} GB"
    if mb >= 10.0:
        return f"{mb:.0f} MB"
    return f"{mb:.1f} MB"


def _collect_job_info(root_pid, procs, children, ports_by_pid, pane_info=None, skip_pgid=None):
    pids = _subtree_pids(root_pid, children)
    pid_set = set(pids)

    # Also include sibling processes in the same job PGID (handles tools that double-fork).
    root = procs[root_pid]
    pgid = root["pgid"]
    if pgid == root_pid and pgid != skip_pgid:
        for cand_pid, cand in procs.items():
            if cand_pid not in pid_set and cand["pgid"] == pgid and not _is_noise_proc(cand):
                if not _is_shell(cand["args"]):
                    pids.append(cand_pid)
                    pid_set.add(cand_pid)

    sockets = []
    seen_sock = set()
    ports_set = set()
    total_cpu = 0.0
    total_rss = 0
    live_pids = []
    for p_id in pids:
        p = procs.get(p_id)
        if not p or _is_noise_proc(p):
            continue
        live_pids.append(p_id)
        total_cpu += p["pcpu"]
        total_rss += p["rss_kb"]
        for host, port in ports_by_pid.get(p_id, ()):
            ports_set.add(port)
            key = (host, port)
            if key not in seen_sock:
                seen_sock.add(key)
                sockets.append((host, port, p_id))

    ports = sorted(ports_set)
    sockets.sort(key=lambda item: (item[1], item[0]))

    cmd_display = format_cmd(root["args"])
    # If root is a bare wrapper shell (`zsh -ilc ...`) with a single real child, use the child's label.
    if _is_shell(root["args"]) and len(live_pids) > 1:
        for d in live_pids[1:]:
            if not _is_shell(procs[d]["args"]):
                cmd_display = format_cmd(procs[d]["args"])
                break

    return {
        "pid": root_pid,
        "pids": live_pids,
        "ports": ports,
        "sockets": sockets,
        "cpu": total_cpu,
        "rss_kb": total_rss,
        "etime": root["etime"],
        "tty": root["tty"],
        "args": root["args"],
        "cmd": cmd_display,
        "pane": pane_info,
    }


def collect_jobs():
    panes = load_tmux_panes()
    procs, children = load_processes()
    ports_by_pid = load_listening_ports()
    own_anc = _own_ancestors(procs)

    # Mark all descendants of floating tmux panes so popups never list themselves.
    floating_pids = set()
    for p_pid, info in panes.items():
        if info["floating"]:
            floating_pids.update(_subtree_pids(p_pid, children))

    jobs = []
    covered_pids = set(floating_pids) | own_anc

    # Category A: Active jobs running inside non-floating tmux panes.
    for pane_pid, info in panes.items():
        if info["floating"] or pane_pid not in procs:
            continue
        pane_proc = procs[pane_pid]
        direct_children = children.get(pane_pid, ())
        is_claude_wrapper = _is_shell_binary(pane_proc["args"]) and (
            bool(info["claude_state"])
            or _is_claude_proc(info["pane_cmd"])
            or any(c in procs and _is_claude_proc(procs[c]["args"]) for c in direct_children)
        )
        if _is_shell(pane_proc["args"]) or is_claude_wrapper:
            for child_pid in direct_children:
                if child_pid in covered_pids or child_pid not in procs:
                    continue
                child = procs[child_pid]
                if _is_noise_proc(child):
                    continue
                if _is_claude_proc(child["args"]):
                    # Skip Claude Code itself (handled by C-Space a), while letting any
                    # port-listening dev server it spawned surface in Category B below.
                    continue
                if _is_shell(child["args"]) and not _has_meaningful_descendant(child_pid, procs, children, ports_by_pid):
                    continue
                job = _collect_job_info(child_pid, procs, children, ports_by_pid, pane_info=info, skip_pgid=pane_pid)
                jobs.append(job)
                covered_pids.update(job["pids"])
        else:
            if pane_pid in covered_pids or _is_noise_proc(pane_proc) or _is_claude_proc(pane_proc["args"]):
                continue
            job = _collect_job_info(pane_pid, procs, children, ports_by_pid, pane_info=info)
            jobs.append(job)
            covered_pids.update(job["pids"])

    # Category B: Non-tmux / detached / background CLI processes listening on TCP ports.
    pane_pids_set = set(panes.keys())
    claude_pids = {pid for pid, p in procs.items() if _is_claude_proc(p["args"])}
    ext_roots = {}
    for l_pid in sorted(ports_by_pid.keys()):
        if l_pid in covered_pids or l_pid not in procs:
            continue
        lp = procs[l_pid]
        if _is_noise_proc(lp):
            continue
        has_tty = lp["tty"] not in ("??", "-", "")
        if not has_tty and _is_gui_or_system_app(lp["args"]):
            continue
        # Walk upward to group under the top-level CLI job (e.g. `npm run dev` owning `node`).
        top = l_pid
        seen = {top}
        while True:
            parent_pid = procs[top]["ppid"]
            if (
                parent_pid <= 1
                or parent_pid in seen
                or parent_pid in covered_pids
                or parent_pid in pane_pids_set
                or parent_pid in claude_pids
                or parent_pid not in procs
            ):
                break
            parent = procs[parent_pid]
            if _is_shell(parent["args"]) or _is_noise_proc(parent) or _is_gui_or_system_app(parent["args"]):
                break
            top = parent_pid
            seen.add(top)
        ext_roots[top] = True

    for root_pid in ext_roots:
        if root_pid in covered_pids:
            continue
        # If this process lives inside a tmux pane (e.g. a dev server spawned by Claude), link its pane.
        linked_pane = None
        cur = root_pid
        seen = set()
        while cur > 1 and cur not in seen and cur in procs:
            seen.add(cur)
            if cur in panes and not panes[cur]["floating"]:
                linked_pane = panes[cur]
                break
            cur = procs[cur]["ppid"]
        job = _collect_job_info(root_pid, procs, children, ports_by_pid, pane_info=linked_pane)
        if not job["ports"]:
            continue
        jobs.append(job)
        covered_pids.update(job["pids"])

    def sort_key(job):
        has_port = 0 if job["ports"] else 1
        min_port = job["ports"][0] if job["ports"] else 999999
        loc = f"{job['pane']['session']}:{job['pane']['widx']}" if job["pane"] else "~~~"
        return (has_port, min_port, loc, job["pid"])

    jobs.sort(key=sort_key)
    return jobs, procs, children, ports_by_pid


def _port_url(host, port):
    h = (host or "").strip()
    if not h or h in LOCAL_HOSTS:
        h = "localhost"
    elif ":" in h and not h.startswith("["):
        h = f"[{h}]"
    scheme = "https" if port == 443 else "http"
    if (scheme == "http" and port == 80) or (scheme == "https" and port == 443):
        return f"{scheme}://{h}"
    return f"{scheme}://{h}:{port}"


def _primary_url(job):
    if not job["sockets"]:
        return ""
    host, port, _ = job["sockets"][0]
    return _port_url(host, port)


def _osc8(url, text):
    if not url:
        return text
    return f"\033]8;;{url}\033\\{text}\033]8;;\033\\"


def _port_badge_plain(ports):
    if not ports:
        return "—"
    if len(ports) == 1:
        return f":{ports[0]}"
    return f":{ports[0]} +{len(ports) - 1}"


def _loc_plain(job):
    if job["pane"]:
        return f"{job['pane']['session']}:{job['pane']['widx']}"
    if job["tty"] not in ("??", "-", ""):
        return job["tty"]
    return "detached"


def _shorten_path(p, max_len):
    home = os.path.expanduser("~")
    if p == home:
        p = "~"
    elif p.startswith(home + "/"):
        p = "~/" + p[len(home) + 1:]
    if len(p) <= max_len:
        return p
    if max_len <= 3:
        return p[:max_len]
    segs = p.split("/")
    tail = ""
    for seg in reversed(segs):
        cand = f"{seg}/{tail}" if tail else seg
        if len(cand) + 2 <= max_len:
            tail = cand
        else:
            break
    if tail:
        return f"…/{tail}"
    return f"…/{segs[-1][:max(1, max_len - 3)]}…"


def _theme_colors():
    t = load_active_theme()
    return {
        "fg": fg(t["THM_FG"]),
        "lav": fg(t["THM_LAVENDER"]),
        "sub": fg(t["THM_SUBTEXT_0"]),
        "ov": fg(t["THM_OVERLAY_1"]),
        "s1": fg(t["THM_SURFACE_1"]),
        "red": fg(t["THM_RED"]),
        "yel": fg(t["THM_YELLOW"]),
        "grn": fg(t["THM_GREEN"]),
        "teal": fg(t["THM_TEAL"]),
        "blue": fg(t["THM_BLUE"]),
    }


def cmd_header():
    c = _theme_colors()
    jobs, _, _, _ = collect_jobs()
    n_ports = sum(1 for j in jobs if j["ports"])
    n_total = len(jobs)
    counts = []
    if n_ports:
        counts.append(f"{c['grn']}● {n_ports} port{'s' if n_ports != 1 else ''}{RST}")
    if n_total:
        counts.append(f"{c['sub']}{n_total} running{RST}")
    if counts:
        print(f"{BOLD}{c['lav']}Processes{RST}  {'  '.join(counts)}  {c['ov']}·  / search{RST}")
    else:
        print(f"{BOLD}{c['lav']}Processes{RST}  {c['ov']}·  / search{RST}")


def cmd_list(cur_pane=""):
    c = _theme_colors()
    jobs, _, _, _ = collect_jobs()
    if not jobs:
        print(f"empty\t\t\t\t\t  {c['ov']}No running processes{RST}")
        return

    port_strs = [_port_badge_plain(j["ports"]) for j in jobs]
    loc_strs = [_loc_plain(j) for j in jobs]
    port_w = max(5, min(10, max(len(s) for s in port_strs)))
    loc_w = max(8, min(18, max(len(s) for s in loc_strs)))

    for job, p_str, l_str in zip(jobs, port_strs, loc_strs):
        url = _primary_url(job)
        if job["ports"]:
            icon = f"{c['grn']}●{RST}"
            p_disp = truncate(p_str, port_w)
            primary_tok = f":{job['ports'][0]}"
            if p_disp.startswith(primary_tok):
                rest = p_disp[len(primary_tok):]
                linked = _osc8(url, f"{BOLD}{UL}{c['teal']}{primary_tok}{RST}")
                rest_col = f"{c['ov']}{rest}{RST}" if rest else ""
                p_col = linked + rest_col + (" " * max(0, port_w - len(p_disp)))
            else:
                p_col = _osc8(url, f"{BOLD}{UL}{c['teal']}{p_disp}{RST}") + (" " * max(0, port_w - len(p_disp)))
        else:
            icon = f"{c['yel']}▸{RST}"
            p_disp = "—"
            p_col = f"{c['ov']}{p_disp}{RST}" + (" " * max(0, port_w - len(p_disp)))

        l_disp = truncate(l_str, loc_w)
        l_pad = " " * max(0, loc_w - len(l_disp))
        if job["pane"] and ":" in l_disp:
            s_part, w_part = l_disp.rsplit(":", 1)
            l_col = f"{c['sub']}{s_part}:{c['ov']}{w_part}{RST}{l_pad}"
        else:
            l_col = f"{c['ov']}{l_disp}{RST}{l_pad}"

        pane_id = job["pane"]["pane_id"] if job["pane"] else ""
        is_cur = bool(cur_pane and pane_id == cur_pane)
        cmd_txt = truncate(job["cmd"], 64)
        if is_cur:
            cmd_col = f"{BOLD}{c['lav']}{cmd_txt}{RST}"
        elif job["ports"]:
            cmd_col = f"{BOLD}{c['fg']}{cmd_txt}{RST}"
        else:
            cmd_col = f"{c['fg']}{cmd_txt}{RST}"

        short_lbl = truncate(job["cmd"], 28)
        if job["ports"]:
            short_lbl = f"{short_lbl} (:{job['ports'][0]})"
        # Strip tabs/newlines from metadata fields
        short_lbl = short_lbl.replace("\t", " ").replace("\n", " ")

        print(f"proc\t{job['pid']}\t{pane_id}\t{short_lbl}\t{url}\t{icon} {p_col}  {l_col}  {cmd_col}")


def cmd_snapshot():
    jobs, _, _, _ = collect_jobs()
    for j in jobs:
        pane_id = j["pane"]["pane_id"] if j["pane"] else ""
        ports = ",".join(str(p) for p in j["ports"])
        print(f"{j['pid']}|{pane_id}|{ports}|{j['cmd']}")


def _proc_cwd(pid):
    out = _run(["lsof", "-a", "-p", str(pid), "-d", "cwd", "-Fn"])
    for line in out.splitlines():
        if line.startswith("n"):
            return line[1:]
    return ""


def _capture_pane_trimmed(pane_id, max_lines):
    if max_lines <= 0 or not pane_id:
        return []
    out = _run(["tmux", "capture-pane", "-ep", "-t", pane_id])
    lines = out.splitlines()
    last = -1
    for i, line in enumerate(lines):
        if ANSI_RE.sub("", line).strip():
            last = i
    if last < 0:
        return []
    start = max(0, last - max_lines + 1)
    return lines[start:last + 1]


def _print_wrapped(text, color, cols, leading_blank=False):
    if leading_blank:
        print()
    width = max(10, cols - 4)
    for line in textwrap.wrap(text, width=width) or [""]:
        print(f"  {color}{line}{RST}")


def cmd_preview(kind, pid_s, pane_id, cols_s, lines_s):
    c = _theme_colors()
    cols = max(16, int(cols_s or 60))
    lines = max(10, int(lines_s or 26))

    if kind == "empty" or not pid_s:
        _print_wrapped("No running processes.", c["sub"], cols, leading_blank=True)
        _print_wrapped("Run a command in any pane to see it here.", c["ov"], cols)
        return

    try:
        target_pid = int(pid_s)
    except ValueError:
        return

    jobs, procs, children, ports_by_pid = collect_jobs()
    job = next((j for j in jobs if j["pid"] == target_pid), None)
    if not job:
        _print_wrapped(f"Process {target_pid} is no longer running.", c["ov"], cols, leading_blank=True)
        return

    rule = c["s1"] + ("─" * cols) + RST
    if job["ports"]:
        port_lbl = ", ".join(f":{p}" for p in job["ports"])
        pill = f"{BOLD}{c['grn']}● listening {port_lbl}{RST}"
    else:
        pill = f"{c['yel']}▸ running{RST}"

    title_budget = max(14, cols - 22)
    title = truncate(job["cmd"], title_budget)
    header_lines = []
    header_lines.append(f" {BOLD}{c['lav']}{title}{RST}  {pill}")

    if job["pane"]:
        loc = f"{job['pane']['session']}:{job['pane']['widx']} · {job['pane']['wname']}"
        path_budget = max(10, cols - len(loc) - 8)
        sp = _shorten_path(job["pane"]["path"], path_budget)
        header_lines.append(f" {c['sub']}{loc}{c['ov']}  ·  {sp}{RST}")
    else:
        cwd = _proc_cwd(job["pid"])
        loc = f"tty {job['tty']}" if job["tty"] not in ("??", "-", "") else "detached"
        sp = f"  ·  {_shorten_path(cwd, max(10, cols - len(loc) - 8))}" if cwd else ""
        header_lines.append(f" {c['ov']}{loc}{sp}{RST}")

    if job["sockets"]:
        budget = max(12, cols - 10)
        used = 0
        teal = c["teal"]
        linked_parts = []
        for idx, (host, port, _) in enumerate(job["sockets"]):
            sep = ", " if idx > 0 else ""
            label = f"{host}:{port}"
            surl = _port_url(host, port)
            if used + len(sep) + len(label) > budget:
                rem = budget - used - len(sep)
                if rem >= 4:
                    short = truncate(label, rem)
                    linked_parts.append(f"{sep}{_osc8(surl, f'{UL}{teal}{short}{RST}')}")
                elif idx == 0:
                    short = truncate(label, budget)
                    linked_parts.append(_osc8(surl, f"{UL}{teal}{short}{RST}"))
                break
            linked_parts.append(f"{sep}{_osc8(surl, f'{UL}{teal}{label}{RST}')}")
            used += len(sep) + len(label)
        header_lines.append(f" {c['ov']}Ports:{RST}   {''.join(linked_parts)}")

    proc_cnt = len(job["pids"])
    proc_word = "proc" if proc_cnt == 1 else "procs"
    stats = (
        f"PID {job['pid']}  ·  {proc_cnt} {proc_word}  ·  "
        f"up {format_etime(job['etime'])}  ·  {job['cpu']:.1f}% CPU  ·  {format_mem(job['rss_kb'])}"
    )
    header_lines.append(f" {c['ov']}Stats:{RST}   {c['sub']}{truncate(stats, max(12, cols - 10))}{RST}")

    raw_cmd = truncate(job["args"], max(16, cols - 10))
    header_lines.append(f" {c['ov']}Cmd:{RST}     {c['fg']}{raw_cmd}{RST}")

    # Show up to 4 child processes when a job spawns workers (e.g. npm -> sh -> vite).
    child_ids = [p for p in job["pids"] if p != job["pid"]]
    if child_ids:
        shown = child_ids[:4]
        for idx, cid in enumerate(shown):
            cp = procs.get(cid)
            if not cp:
                continue
            branch = "└─" if (idx == len(shown) - 1 and len(child_ids) <= 4) else "├─"
            cports = sorted({port for _, port in ports_by_pid.get(cid, ())})
            ptag = f" {c['teal']}{','.join(f':{p}' for p in cports)}{RST}" if cports else ""
            ccmd = truncate(format_cmd(cp["args"]), max(12, cols - 20))
            header_lines.append(f" {c['ov']}{branch} {cid}{RST} {c['sub']}{ccmd}{RST}{ptag}")
        if len(child_ids) > 4:
            header_lines.append(f" {c['ov']}└─ … +{len(child_ids) - 4} more{RST}")

    header_lines.append(rule)
    for ln in header_lines:
        print(ln)

    avail = lines - len(header_lines) - 1
    if job["pane"]:
        captured = _capture_pane_trimmed(job["pane"]["pane_id"], avail)
        if captured:
            for ln in captured:
                print(ln)
            print(RST, end="")
    else:
        _print_wrapped("External process (not attached to a tmux pane).", c["ov"], cols, leading_blank=True)
        _print_wrapped("Press x for SIGTERM or X for SIGKILL.", c["ov"], cols)


def _pid_alive(pid):
    try:
        os.kill(pid, 0)
        return True
    except ProcessLookupError:
        return False
    except PermissionError:
        return True


def cmd_kill(pid_s, mode="TERM"):
    try:
        target_pid = int(pid_s)
    except ValueError:
        return
    if target_pid <= 1:
        return

    panes = load_tmux_panes()
    procs, children = load_processes()
    own_anc = _own_ancestors(procs)

    if target_pid not in procs or target_pid in own_anc:
        return
    target = procs[target_pid]
    # Never kill an interactive login shell that owns a tmux pane.
    if target_pid in panes and _is_shell(target["args"]):
        return

    # Collect target subtree (leaves first so parents don't immediately respawn children).
    pids = _subtree_pids(target_pid, children)
    pid_set = set(pids)

    pane_shell_pids = {p for p in panes if p in procs and _is_shell(procs[p]["args"])}
    pgid = target["pgid"]
    if pgid == target_pid and pgid not in pane_shell_pids:
        for cand_pid, cand in procs.items():
            if cand_pid not in pid_set and cand["pgid"] == pgid and cand_pid not in own_anc:
                if cand_pid not in pane_shell_pids:
                    pids.append(cand_pid)
                    pid_set.add(cand_pid)

    safe_pids = [p for p in reversed(pids) if p > 1 and p not in own_anc and p not in pane_shell_pids]
    if not safe_pids:
        return

    sig = signal.SIGKILL if mode.upper() == "KILL" else signal.SIGTERM
    for p in safe_pids:
        try:
            os.kill(p, sig)
        except OSError:
            pass

    deadline = time.monotonic() + (0.35 if sig == signal.SIGKILL else 0.65)
    sent_int = False
    while time.monotonic() < deadline:
        alive = [p for p in safe_pids if _pid_alive(p)]
        if not alive:
            return
        # Some Node/Python dev servers ignore SIGTERM until SIGINT arrives.
        if sig == signal.SIGTERM and not sent_int and (deadline - time.monotonic()) < 0.30:
            sent_int = True
            for p in alive:
                try:
                    os.kill(p, signal.SIGINT)
                except OSError:
                    pass
        time.sleep(0.05)


def main():
    if len(sys.argv) < 2:
        sys.exit(1)
    cmd = sys.argv[1]
    if cmd == "header":
        cmd_header()
    elif cmd == "list":
        cmd_list(sys.argv[2] if len(sys.argv) > 2 else "")
    elif cmd == "snapshot":
        cmd_snapshot()
    elif cmd == "preview":
        args = sys.argv[2:] + ["", "", "", "60", "26"]
        cmd_preview(args[0], args[1], args[2], args[3], args[4])
    elif cmd == "kill":
        cmd_kill(sys.argv[2] if len(sys.argv) > 2 else "", sys.argv[3] if len(sys.argv) > 3 else "TERM")
    else:
        sys.exit(1)


if __name__ == "__main__":
    main()
