#!/usr/bin/env python3
"""Render the folder/session/window tree rows for dotfiles/tmux/session-picker.sh."""

import os
import sys
import time


def load_set(path):
    res = set()
    if path and os.path.isfile(path):
        try:
            with open(path, "r", encoding="utf-8") as fh:
                for ln in fh:
                    val = ln.rstrip("\n")
                    if val:
                        res.add(val)
        except OSError:
            pass
    return res


def trunc(s, max_len):
    if len(s) <= max_len:
        return s
    if max_len <= 1:
        return s[:max_len]
    return s[: max_len - 1] + "…"


def main():
    (
        cur_sid, cur_wid, search_mode, collapsed_path, expanded_path, list_w_s,
        c_reset, c_bold, c_fg, c_lavender, c_subtext, c_overlay,
        c_red, c_yellow, c_green, c_blue,
    ) = sys.argv[1:17]

    try:
        list_w = max(24, int(list_w_s))
    except ValueError:
        list_w = 44

    sep = "\x1f"
    now = int(time.time())

    sessions = []
    for raw in os.environ.get("RAW_SESSIONS", "").splitlines():
        line = raw.rstrip("\n")
        if not line:
            continue
        parts = line.split(sep)
        if len(parts) < 5:
            parts.extend([""] * (5 - len(parts)))
        act_s, sid, sname, att_s, states = parts[:5]
        if not sid:
            continue
        try:
            act = int(act_s)
        except ValueError:
            act = 0
        try:
            attached = int(att_s)
        except ValueError:
            attached = 0
        sessions.append({
            "act": act,
            "sid": sid,
            "sname": sname,
            "attached": attached,
            "states": states,
        })

    if not sessions:
        return

    win_map = {}
    for raw in os.environ.get("RAW_WINDOWS", "").splitlines():
        line = raw.rstrip("\n")
        if not line:
            continue
        parts = line.split(sep)
        if len(parts) < 6:
            parts.extend([""] * (6 - len(parts)))
        sid, wid, widx_s, wname, wact_s, wstates = parts[:6]
        if not sid or not wid:
            continue
        try:
            widx = int(widx_s)
        except ValueError:
            widx = 0
        win_map.setdefault(sid, []).append({
            "wid": wid,
            "widx": widx,
            "wname": wname,
            "wact": wact_s == "1",
            "states": wstates,
        })
    for wlist in win_map.values():
        wlist.sort(key=lambda w: (w["widx"], w["wid"]))

    collapsed_folders = load_set(collapsed_path)
    temp_uncollapsed = load_set(f"{expanded_path}.uncollapsed" if expanded_path else "")
    expanded_sessions = load_set(expanded_path)

    def rel_short(ts):
        if ts <= 0:
            return "-"
        diff = now - ts
        if diff <= 0:
            return "now"
        if diff < 60:
            return f"{diff}s"
        if diff < 3600:
            return f"{diff // 60}m"
        if diff < 86400:
            return f"{diff // 3600}h"
        if diff < 604800:
            return f"{diff // 86400}d"
        return f"{diff // 604800}w"

    def badge(states):
        if "waiting" in states:
            return f"{c_bold}{c_red}!{c_reset}"
        if "running" in states:
            return f"{c_yellow}⟳{c_reset}"
        if "done" in states:
            return f"{c_green}✓{c_reset}"
        return ""

    def session_dot(s):
        if s["sid"] == cur_sid:
            return f"{c_lavender}● {c_reset}"
        if s["attached"] > 0:
            return f"{c_blue}○ {c_reset}"
        return "  "

    def session_age(s):
        if s["sid"] == cur_sid or s["attached"] > 0:
            return "now"
        return rel_short(s["act"])

    has_badge = any(badge(s["states"]) for s in sessions) or any(
        badge(w["states"]) for wlist in win_map.values() for w in wlist
    )
    badge_reserve = 3 if has_badge else 0
    col_w = max(12, list_w - 7 - badge_reserve)

    if search_mode == "1":
        sessions.sort(key=lambda s: (0 if s["sid"] == cur_sid else 1, -s["act"], s["sname"].lower(), s["sname"]))
        for s in sessions:
            dot = session_dot(s)
            disp = trunc(s["sname"], col_w)
            if "/" in disp:
                pf, pl = disp.rsplit("/", 1)
                if s["sid"] == cur_sid:
                    name_col = f"{c_subtext}{pf}/{c_bold}{c_lavender}{pl}{c_reset}"
                else:
                    name_col = f"{c_subtext}{pf}/{c_fg}{pl}{c_reset}"
            else:
                if s["sid"] == cur_sid:
                    name_col = f"{c_bold}{c_lavender}{disp}{c_reset}"
                else:
                    name_col = f"{c_fg}{disp}{c_reset}"
            spaces = " " * max(2, col_w - len(disp) + 2)
            age_str = f"{session_age(s):>3}"
            b = badge(s["states"])
            b_str = f"  {b}" if b else ""
            print(f"session\t{s['sid']}\t{s['sname']}\t{dot}{name_col}{spaces}{c_overlay}{age_str}{c_reset}{b_str}")

            for w in win_map.get(s["sid"], []):
                wdot = f"{c_lavender}● {c_reset}" if w["wid"] == cur_wid else "  "
                wb = badge(w["states"])
                avail = (col_w + 3) if wb else (list_w - 4)
                loc = f"{s['sname']}:{w['widx']}"
                max_loc = max(10, min(len(loc), avail - 6))
                disp_loc = trunc(loc, max_loc)
                if ":" in disp_loc:
                    p_sess, p_idx = disp_loc.rsplit(":", 1)
                    if "/" in p_sess:
                        pf, pl = p_sess.rsplit("/", 1)
                        loc_col = f"{c_overlay}{pf}/{c_subtext}{pl}{c_overlay}:{p_idx}{c_reset}"
                    else:
                        loc_col = f"{c_subtext}{p_sess}{c_overlay}:{p_idx}{c_reset}"
                else:
                    loc_col = f"{c_subtext}{disp_loc}{c_reset}"
                max_wn = max(4, avail - len(disp_loc) - 2)
                disp_wn = trunc(w["wname"], max_wn)
                if w["wid"] == cur_wid:
                    wn_col = f"{c_bold}{c_lavender}{disp_wn}{c_reset}"
                else:
                    wn_col = f"{c_fg}{disp_wn}{c_reset}"
                if wb:
                    vis_len = 2 + len(disp_loc) + 2 + len(disp_wn)
                    pad = " " * max(2, (col_w + 5) - vis_len + 2)
                    wb_str = f"{pad}{wb}"
                else:
                    wb_str = ""
                print(f"window\t{s['sid']}:{w['wid']}\t{s['sname']}\t{wdot}  {loc_col}  {wn_col}{wb_str}")
        return

    def make_folder(path, label):
        return {"path": path, "label": label, "sessions": [], "folders": {}}

    root = make_folder("", "")
    for s in sessions:
        parts = s["sname"].split("/")
        node = root
        prefix = ""
        for seg in parts[:-1]:
            prefix = f"{prefix}/{seg}" if prefix else seg
            if seg not in node["folders"]:
                node["folders"][seg] = make_folder(prefix, seg)
            node = node["folders"][seg]
        node["sessions"].append((parts[-1], s))

    def finalize_folder(node):
        entries = []
        has_cur = False
        has_att = False
        max_act = 0
        total_sessions = 0
        state_parts = []

        for leaf, s in node["sessions"]:
            is_cur = s["sid"] == cur_sid
            prio = 0 if is_cur else 1
            entries.append((prio, -s["act"], 0, leaf.lower(), leaf, "session", (leaf, s)))
            if is_cur:
                has_cur = True
            if s["attached"] > 0:
                has_att = True
            if s["act"] > max_act:
                max_act = s["act"]
            total_sessions += 1
            if s["states"]:
                state_parts.append(s["states"])

        for child in node["folders"].values():
            finalize_folder(child)
            prio = 0 if child["has_cur"] else 1
            entries.append((prio, -child["max_act"], 1, child["label"].lower(), child["label"], "folder", child))
            if child["has_cur"]:
                has_cur = True
            if child["has_att"]:
                has_att = True
            if child["max_act"] > max_act:
                max_act = child["max_act"]
            total_sessions += child["total_sessions"]
            if child["states"]:
                state_parts.append(child["states"])

        entries.sort(key=lambda e: e[:5])
        node["entries"] = entries
        node["has_cur"] = has_cur
        node["has_att"] = has_att
        node["max_act"] = max_act
        node["total_sessions"] = total_sessions
        node["states"] = " ".join(state_parts)
        path = node["path"]
        node["collapsed"] = bool(path) and (path in collapsed_folders and path not in temp_uncollapsed)

    finalize_folder(root)

    # Reserve width for the relative line-number gutter prepended in browse mode.
    def count_rows(entries):
        n = 0
        for entry in entries:
            kind, data = entry[5], entry[6]
            if kind == "session":
                _, s = data
                n += 1
                if s["sid"] in expanded_sessions:
                    n += len(win_map.get(s["sid"], []))
            else:
                f = data
                n += 1
                if not f["collapsed"]:
                    n += count_rows(f["entries"])
        return n

    total_rows = count_rows(root["entries"])
    num_w = 2 if total_rows < 100 else (3 if total_rows < 1000 else 4)
    list_w = max(20, list_w - (num_w + 1))
    col_w = max(10, list_w - 7 - badge_reserve)

    def emit_windows(sid, sname, tree_prefix):
        wins = win_map.get(sid, [])
        if not wins:
            return
        last_w = len(wins) - 1
        win_badge_budget = col_w + 5
        win_full_budget = list_w - 2
        for wi, w in enumerate(wins):
            w_branch = "└ " if wi == last_w else "├ "
            full_prefix = f"{tree_prefix}{w_branch}"
            idx_prefix = f"{w['widx']} "
            wdot = f"{c_lavender}● {c_reset}" if w["wid"] == cur_wid else "  "
            wb = badge(w["states"])
            budget = win_badge_budget if wb else win_full_budget
            max_wn = max(1, budget - len(full_prefix) - len(idx_prefix))
            disp_wn = trunc(w["wname"], max_wn)
            vis_len = len(full_prefix) + len(idx_prefix) + len(disp_wn)
            if w["wid"] == cur_wid:
                wn_col = f"{c_bold}{c_lavender}{disp_wn}{c_reset}"
            elif w["wact"]:
                wn_col = f"{c_fg}{disp_wn}{c_reset}"
            else:
                wn_col = f"{c_subtext}{disp_wn}{c_reset}"
            if wb:
                pad = " " * max(2, win_badge_budget - vis_len + 2)
                wb_part = f"{pad}{wb}"
            else:
                wb_part = ""
            print(f"window\t{sid}:{w['wid']}\t{sname}\t{wdot}{c_overlay}{full_prefix}{idx_prefix}{c_reset}{wn_col}{wb_part}")

    def emit_entries(entries, depth, cont_prefix):
        last_idx = len(entries) - 1
        for idx, entry in enumerate(entries):
            is_last = idx == last_idx
            if depth == 0:
                full_prefix = ""
                child_cont = ""
            else:
                branch = "└ " if is_last else "├ "
                full_prefix = f"{cont_prefix}{branch}"
                child_cont = f"{cont_prefix}{'  ' if is_last else '│ '}"
            prefix_col = f"{c_overlay}{full_prefix}{c_reset}" if full_prefix else ""

            kind, data = entry[5], entry[6]
            if kind == "session":
                leaf, s = data
                dot = session_dot(s)
                disp = trunc(leaf, max(1, col_w - len(full_prefix)))
                vis_len = len(full_prefix) + len(disp)
                spaces = " " * max(2, col_w - vis_len + 2)
                if s["sid"] == cur_sid:
                    name_col = f"{c_bold}{c_lavender}{disp}{c_reset}"
                else:
                    name_col = f"{c_fg}{disp}{c_reset}"
                age_str = f"{session_age(s):>3}"
                b = badge(s["states"])
                b_str = f"  {b}" if b else ""
                print(f"session\t{s['sid']}\t{s['sname']}\t{dot}{prefix_col}{name_col}{spaces}{c_overlay}{age_str}{c_reset}{b_str}")
                if s["sid"] in expanded_sessions:
                    emit_windows(s["sid"], s["sname"], child_cont)
                continue

            f = data
            fpath = f["path"]
            flabel = f["label"]
            if f["collapsed"]:
                count_tag = f" ({f['total_sessions']})"
                disp_f = trunc(flabel, max(1, col_w - len(full_prefix) - 1 - len(count_tag)))
                vis_len = len(full_prefix) + len(disp_f) + 1 + len(count_tag)
                spaces = " " * max(2, col_w - vis_len + 2)
                if f["has_cur"]:
                    chev = f"{c_lavender}▸ {c_reset}"
                    fname_col = f"{c_bold}{c_lavender}{disp_f}{c_reset}{c_overlay}/{count_tag}{c_reset}"
                elif f["has_att"]:
                    chev = f"{c_blue}▸ {c_reset}"
                    fname_col = f"{c_bold}{c_fg}{disp_f}{c_reset}{c_overlay}/{count_tag}{c_reset}"
                else:
                    chev = f"{c_overlay}▸ {c_reset}"
                    fname_col = f"{c_bold}{c_subtext}{disp_f}{c_reset}{c_overlay}/{count_tag}{c_reset}"
                age = "now" if (f["has_cur"] or f["has_att"]) else rel_short(f["max_act"])
                age_str = f"{age:>3}"
                b = badge(f["states"])
                b_str = f"  {b}" if b else ""
                print(f"folder\t{fpath}\t{fpath}\t{chev}{prefix_col}{fname_col}{spaces}{c_overlay}{age_str}{c_reset}{b_str}")
            else:
                disp_f = trunc(flabel, max(1, col_w - len(full_prefix) - 1))
                chev = f"{c_lavender}▾ {c_reset}" if f["has_cur"] else f"{c_overlay}▾ {c_reset}"
                fname_col = f"{c_bold}{c_subtext}{disp_f}{c_reset}{c_overlay}/{c_reset}"
                print(f"folder\t{fpath}\t{fpath}\t{chev}{prefix_col}{fname_col}")
                emit_entries(f["entries"], depth + 1, child_cont)

    emit_entries(root["entries"], 0, "")


if __name__ == "__main__":
    main()
