#!/usr/bin/env python3
"""Generate docs/block_diagram.svg: module hierarchy and datapath of rtl/*.sv.

  boxes   one per instance ("instance : module"), nested in the instance that
          creates it.  A module that has its own registers next to its
          sub-instances (e.g. issue's ID/EX register) gets an extra
          "logic" box for them.
  arrows  connections between boxes, traced bit by bit through the hierarchy
          and through combinational glue: thickness grows with the number of
          bits, 1-bit (control) connections are dashed, the label names the
          driving signals.  clk and rst are not drawn.

The hierarchy and connectivity come from Yosys (read_verilog -sv; hierarchy;
proc) on rtl/*.sv, so the diagram follows the RTL: regenerate it after
changing modules, instances or their connections.

Usage: scripts/gen_block_diagram.py [--top top] [--check] [-o docs/block_diagram.svg]
  --check   exit 1 if the SVG on disk is out of date (do not write)
"""
import argparse
import json
import math
import re
import shutil
import subprocess
import sys
import tempfile
from collections import defaultdict
from html import escape
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
RTL = ROOT / "rtl"

STATEFUL = {"$dff", "$adff", "$sdff", "$dffe", "$adffe", "$sdffe", "$sdffce", "$dffsr",
            "$memrd", "$memrd_v2", "$memwr", "$memwr_v2", "$mem", "$mem_v2"}
GLOBAL_NETS = {"clk", "rst"}
PIPE_TAGS = r"(_if_id|_id_exe|_exe_mem|_mem_wb|_wb_id|_id|_exe|_mem|_wb)?"


# ====================================================================== input
def yosys_netlist(top):
    yosys = shutil.which("yosys") or str(ROOT / "ext" / "oss-cad-suite" / "bin" / "yosys")
    files = " ".join(str(f) for f in sorted(RTL.glob("*.sv")))
    with tempfile.TemporaryDirectory() as tmp:
        # memories are initialised from mem/*.mem relative to the run directory
        (Path(tmp) / "mem").mkdir()
        for name in ("rom.mem", "ram.mem"):
            (Path(tmp) / "mem" / name).write_text("00000000\n")
        out = Path(tmp) / "net.json"
        script = (f"read_verilog -sv -I{RTL / 'headers'} {files}; hierarchy -top {top}; "
                  f"proc; opt_clean; write_json {out}")
        r = subprocess.run([yosys, "-q", "-p", script], cwd=tmp, capture_output=True, text=True)
        if r.returncode:
            raise SystemExit(f"yosys failed:\n{r.stdout}{r.stderr}")
        return json.loads(out.read_text())["modules"]


def source_params():
    """{(module, instance): 'NAME=expr,...'} and source order of instances."""
    params, order = {}, {}
    paren = r"\((?:[^()]|\((?:[^()]|\([^()]*\))*\))*\)"
    inst_re = re.compile(r"\b(\w+)\s*(#\s*" + paren + r")?\s*(\w+)\s*\(")
    for f in sorted(RTL.glob("*.sv")):
        src = re.sub(r"/\*.*?\*/", " ", f.read_text(), flags=re.S)
        src = re.sub(r"//[^\n]*", "", src)
        for m in re.finditer(r"\bmodule\s+(\w+)(.*?)\bendmodule\b", src, flags=re.S):
            mod, body = m.group(1), m.group(2)
            body = body[body.find(";") + 1:]
            for n, im in enumerate(inst_re.finditer(body)):
                inst, p = im.group(3), im.group(2)
                order[(mod, inst)] = n
                if p:
                    p = re.sub(r"\s+", "", p[1:].strip())[1:-1]
                    p = re.sub(r"\.(\w+)\(([^()]*)\)", r"\1=\2", p)
                    p = ",".join(x for x in p.split(",") if not re.fullmatch(r"(\w+)=\1", x))
                    if p:
                        params[(mod, inst)] = p
    return params, order


def short(m):
    """Yosys parametrised module name -> source module name."""
    return re.sub(r"^\$paramod\$?[^\\]*\\", "", m).split("\\")[0]


# ====================================================================== model
class Node:
    def __init__(self, nid, kind, module="", inst="", params=""):
        self.id, self.kind, self.module, self.inst, self.params = nid, kind, module, inst, params
        self.kids = []
        self.parent = None
        self.x = self.y = self.w = self.h = 0.0
        self.fill = "#f8fafc"
        self.ff = 0
        self.order = 0

    @property
    def container(self):
        return bool(self.kids)

    def labels(self):
        if self.kind == "logic":
            return [f"{self.module} logic", f"{self.ff} FF" if self.ff else "comb."]
        if self.kind == "io":
            return [self.inst]
        head = f"{self.inst} : {self.module}" if self.inst != self.module else self.module
        return [head] + ([f"#({self.params})"] if self.params else [])


def build_model(nl, top):
    params, order = source_params()
    is_user = lambda t: t in nl
    is_leaf = lambda m: not any(is_user(c["type"]) for c in nl[m]["cells"].values())
    has_state = lambda m: any(c["type"] in STATEFUL for c in nl[m]["cells"].values())

    parent = {}

    def find(x):
        root = x
        while parent.get(root, root) != root:
            root = parent[root]
        while parent.get(x, x) != root:
            parent[x], x = root, parent[x]
        return root

    def union(a, b):
        a, b = find(a), find(b)
        if a != b:
            parent[a] = b

    drivers, sinks, feeds = [], [], defaultdict(set)
    nodes = {}

    def netname(m, b):
        best = None
        for n, v in nl[m]["netnames"].items():
            if b in v["bits"] and not v.get("hide_name") and (best is None or len(n) < len(best)):
                best = n
        return best

    def walk(m, path, node):
        mod = nl[m]
        glue = has_state(m)
        logic = None
        if glue and not is_leaf(m):
            logic = Node(path + "/#logic", "logic", module=short(m))
            logic.ff = sum(len(c["connections"].get("Q", [])) for c in mod["cells"].values()
                           if c["type"] in STATEFUL)
            logic.order = 10 ** 6
            nodes[logic.id] = logic
        cells = sorted(mod["cells"].items(),
                       key=lambda kv: (order.get((short(m), kv[0]), 10 ** 5), kv[0]))
        for cname, c in cells:
            t, dirs = c["type"], c.get("port_directions", {})
            if is_user(t):
                cpath = f"{path}/{cname}"
                child = Node(cpath, "inst", short(t), cname, params.get((short(m), cname), ""))
                child.order = order.get((short(m), cname), 10 ** 5)
                child.parent = node
                node.kids.append(child)
                nodes[cpath] = child
                if is_leaf(t):
                    for p, bits in c["connections"].items():
                        for b in bits:
                            if isinstance(b, int):
                                if dirs[p] == "output":
                                    drivers.append(((path, b), cpath, p))
                                else:
                                    sinks.append(((path, b), cpath, p))
                else:
                    for p, bits in c["connections"].items():
                        for b, cb in zip(bits, nl[t]["ports"][p]["bits"]):
                            if isinstance(b, int) and isinstance(cb, int):
                                union((path, b), (cpath, cb))
                    walk(t, cpath, child)
            else:
                ins = [b for p, bits in c["connections"].items() if dirs.get(p) == "input"
                       for b in bits if isinstance(b, int)]
                outs = [b for p, bits in c["connections"].items() if dirs.get(p) == "output"
                        for b in bits if isinstance(b, int)]
                if logic:
                    for b in ins:
                        sinks.append(((path, b), logic.id, netname(m, b)))
                    for b in outs:
                        drivers.append(((path, b), logic.id, netname(m, b)))
                else:                       # combinational glue: transparent
                    for o in outs:
                        feeds[(path, o)].update((path, i) for i in ins)
        if logic:
            logic.parent = node
            node.kids.append(logic)

    root = Node(top, "inst", top, top)
    nodes[top] = root
    walk(top, top, root)
    io = []
    for p, v in nl[top]["ports"].items():
        if p in GLOBAL_NETS:
            continue
        n = Node(f"io/{p}", "io", inst=p)
        n.dir = v["direction"]
        io.append(n)
        nodes[n.id] = n
        for b in v["bits"]:
            if isinstance(b, int):
                (drivers if n.dir == "input" else sinks).append(((top, b), n.id, p))

    src_of = defaultdict(set)
    for key, nid, name in drivers:
        src_of[find(key)].add((nid, name, find(key)))
    fcls = defaultdict(set)
    for o, ins in feeds.items():
        fcls[find(o)].update(find(i) for i in ins)
    memo = {}

    def sources(cls, stack=frozenset()):
        if cls in memo:
            return memo[cls]
        if cls in stack:
            return set()
        s = set(src_of.get(cls, ()))
        for i in sorted(fcls.get(cls, ()), key=str):
            s |= sources(i, stack | {cls})
        memo[cls] = s
        return s

    # edge -> {driver signal name: set of driving bits}
    edges = defaultdict(lambda: defaultdict(set))
    for key, nid, name in sinks:
        for snid, sname, sbit in sources(find(key)):
            if snid != nid:
                edges[(snid, nid)][sname or name or "?"].add(sbit)
    return root, io, nodes, edges


# ====================================================================== layout
CHAR_W = 7.2
PAD = 12
TITLE_H = 34
LEAF_H = 40
HGAP = 46            # room for arrows between boxes
VGAP = 26
MAX_ROW_W = 1800
STUB = 14            # straight run out of / into a box
LANE = 6             # spacing between parallel wires

PALETTE = ["#dbeafe", "#dcfce7", "#fef3c7", "#fce7f3", "#ede9fe", "#ccfbf1", "#ffedd5"]
STROKE = {"#dbeafe": "#2563eb", "#dcfce7": "#16a34a", "#fef3c7": "#d97706",
          "#fce7f3": "#db2777", "#ede9fe": "#7c3aed", "#ccfbf1": "#0d9488",
          "#ffedd5": "#ea580c", "#f8fafc": "#64748b"}


def colour(b, fill):
    b.fill = fill
    containers = [k for k in b.kids if k.container]
    choices = [c for c in PALETTE if c != fill]
    for k in b.kids:
        if k.container and len(containers) > 1:
            colour(k, choices[containers.index(k) % len(choices)])
        else:
            colour(k, fill)


def child_of(b, nid):
    """The child of container b that contains node nid (or None)."""
    for k in b.kids:
        if nid == k.id or nid.startswith(k.id + "/"):
            return k
    return None


def sibling_weights(b, edges):
    w = defaultdict(int)
    for (s, d), names in edges.items():
        cs, cd = child_of(b, s), child_of(b, d)
        if cs and cd and cs is not cd:
            w[(cs.id, cd.id)] += len(set().union(*names.values()))
    return w


def order_kids(b, w):
    """Order siblings along the dataflow (greedy feedback-arc heuristic)."""
    rest = sorted(b.kids, key=lambda k: (k.order, k.id))
    out = []
    while rest:
        def score(k):
            inn = sum(w[(o.id, k.id)] for o in rest if o is not k)
            outw = sum(w[(k.id, o.id)] for o in rest if o is not k)
            return (inn > 0, inn - outw)
        k = min(rest, key=score)
        out.append(k)
        rest.remove(k)
    return out


COL_GAP, ROW_GAP, STACK_GAP = 70, 58, 24


def measure(b, edges):
    """Layered layout: children in dataflow layers, left to right (columns)
    or, if that is too wide, top to bottom (rows)."""
    if b.kind == "logic" or not b.container:
        b.w = max(len(s) for s in b.labels()) * CHAR_W + 2 * PAD
        b.h = LEAF_H + (14 if len(b.labels()) > 1 else 0)
        return
    for k in b.kids:
        measure(k, edges)
    w = sibling_weights(b, edges)
    seq = order_kids(b, w)
    idx = {k.id: n for n, k in enumerate(seq)}
    layer = {}
    for k in seq:                          # longest path over forward edges
        layer[k.id] = max([layer[o.id] + 1 for o in seq[:idx[k.id]] if w[(o.id, k.id)]] or [0])
    layers = [[k for k in seq if layer[k.id] == n] for n in range(max(layer.values()) + 1)]
    layers = [l for l in layers if l]

    def size(cols):
        if cols:
            return (sum(max(k.w for k in l) for l in layers) + COL_GAP * (len(layers) - 1),
                    max(sum(k.h for k in l) + STACK_GAP * (len(l) - 1) for l in layers))
        return (max(sum(k.w for k in l) + COL_GAP * (len(l) - 1) for l in layers),
                sum(max(k.h for k in l) for l in layers) + ROW_GAP * (len(layers) - 1))

    cols = size(True)[0] + 2 * PAD + 24 <= MAX_ROW_W
    b.layers, b.cols = layers, cols
    b.title_h = TITLE_H + (14 if b.params else 0)
    iw, ih = size(cols)
    b.inner_w, b.inner_h = iw, ih
    b.w = max(iw + 2 * PAD + 24, max(len(s) for s in b.labels()) * CHAR_W + 2 * PAD)
    b.h = b.title_h + ih + PAD + 26           # room below for feedback arrows


def place(b, x, y):
    b.x, b.y = x, y
    if not b.container:
        return
    x0 = x + (b.w - b.inner_w) / 2
    y0 = y + b.title_h
    if b.cols:
        cx = x0
        for l in b.layers:
            lw = max(k.w for k in l)
            lh = sum(k.h for k in l) + STACK_GAP * (len(l) - 1)
            cy = y0 + (b.inner_h - lh) / 2
            for k in l:
                place(k, cx + (lw - k.w) / 2, cy)
                cy += k.h + STACK_GAP
            cx += lw + COL_GAP
    else:
        cy = y0
        for l in b.layers:
            lh = max(k.h for k in l)
            lw = sum(k.w for k in l) + COL_GAP * (len(l) - 1)
            cx = x0 + (b.inner_w - lw) / 2
            for k in l:
                place(k, cx, cy + (lh - k.h) / 2)
                cx += k.w + COL_GAP
            cy += lh + ROW_GAP


# ====================================================================== edges
def strip_name(n):
    n = re.sub(r"(_o|_i|_q)$", "", n)
    return re.sub(PIPE_TAGS + "$", "", n) or n


def route(edges, nodes):
    """-> list of (src, dst, path d, label, bits, mid point, colour, title)."""
    ends = defaultdict(list)          # (node id, side) -> [(edge index, other coordinate)]
    plan = []
    for i, ((s, d), names) in enumerate(sorted(edges.items())):
        a, b = nodes[s], nodes[d]
        acx, bcx = a.x + a.w / 2, b.x + b.w / 2
        if b.x >= a.x + a.w - 1:                                  # forward
            sa, sb = "R", "L"
        elif b.x + b.w <= a.x + 1:                                # backward: loop underneath
            sa, sb = "B", "B"
        elif b.y >= a.y + a.h - 1:                                # below
            sa, sb = "B", "T"
        elif b.y + b.h <= a.y + 1:                                # above
            sa, sb = "T", "B"
        else:                                                     # nested / overlapping
            sa, sb = ("R", "L") if acx <= bcx else ("L", "R")
        plan.append((s, d, sa, sb, names))
        ends[(s, sa)].append((i, bcx if sa in "TB" else b.y + b.h / 2))
        ends[(d, sb)].append((i, acx if sb in "TB" else a.y + a.h / 2))

    pos = {}
    for (nid, side), lst in ends.items():
        n = nodes[nid]
        lst.sort(key=lambda t: (t[1], t[0]))
        for k, (i, _) in enumerate(lst):
            f = (k + 1) / (len(lst) + 1)
            if side == "L":
                p = (n.x, n.y + f * n.h)
            elif side == "R":
                p = (n.x + n.w, n.y + f * n.h)
            elif side == "T":
                p = (n.x + f * n.w, n.y)
            else:
                p = (n.x + f * n.w, n.y + n.h)
            pos[(i, nid)] = p

    vec = {"L": (-1, 0), "R": (1, 0), "T": (0, -1), "B": (0, 1)}
    lanes = {"v": [], "h": []}         # occupied (coordinate, lo, hi) per orientation

    def lane(kind, c, lo, hi):
        """Nudge a segment's coordinate so it does not overlap a parallel one."""
        lo, hi = min(lo, hi) - 2, max(lo, hi) + 2
        for k in range(40):
            cand = c + LANE * ((k + 1) // 2) * (1 if k % 2 else -1)
            if not any(abs(cand - oc) < LANE - 0.5 and lo < ohi and olo < hi
                       for oc, olo, ohi in lanes[kind]):
                break
        lanes[kind].append((cand, lo, hi))
        return cand

    # route the longest edges first so short local hops get the nearer lanes
    def span(i):
        s, d = plan[i][0], plan[i][1]
        (x1, y1), (x2, y2) = pos[(i, s)], pos[(i, d)]
        return abs(x2 - x1) + abs(y2 - y1)

    pts_of = {}
    for i in sorted(range(len(plan)), key=lambda i: (span(i), i)):
        s, d, sa, sb, names = plan[i]
        (x1, y1), (x2, y2) = pos[(i, s)], pos[(i, d)]
        (ux, uy), (vx, vy) = vec[sa], vec[sb]
        q1 = (x1 + ux * STUB, y1 + uy * STUB)
        q2 = (x2 + vx * STUB, y2 + vy * STUB)
        if sa in "LR" and sb in "LR":                 # horizontal ends: H-V-H
            xm = lane("v", (q1[0] + q2[0]) / 2, q1[1], q2[1])
            pts = [(x1, y1), (xm, y1), (xm, y2), (x2, y2)]
        elif sa == "B" and sb == "B":                  # feedback: loop underneath
            ym = lane("h", max(q1[1], q2[1]), q1[0], q2[0])
            pts = [(x1, y1), (x1, ym), (x2, ym), (x2, y2)]
        else:                                          # vertical ends: V-H-V
            ym = lane("h", (q1[1] + q2[1]) / 2, q1[0], q2[0])
            pts = [(x1, y1), (x1, ym), (x2, ym), (x2, y2)]
        clean = [pts[0]]
        for p in pts[1:]:
            if abs(p[0] - clean[-1][0]) > 0.05 or abs(p[1] - clean[-1][1]) > 0.05:
                clean.append(p)
        pts_of[i] = clean

    out = []
    for i, (s, d, sa, sb, names) in enumerate(plan):
        pts = pts_of[i]
        path = "M" + " L".join(f"{x:.1f},{y:.1f}" for x, y in pts)
        bez = pts
        bits = len(set().union(*names.values()))
        ranked = sorted(names, key=lambda n: (-len(names[n]), n))
        shown = []
        for n in ranked:
            sn = strip_name(n)
            if sn not in shown:
                shown.append(sn)
        label = ", ".join(shown[:2]) + (f" +{len(shown) - 2}" if len(shown) > 2 else "")
        label += f" [{bits}]"
        title = (f"{s.split('/')[-1]} -> {d.split('/')[-1]}: {bits} bits\n"
                 + "\n".join(f"  {n} ({len(names[n])})" for n in ranked))
        src = nodes[s]
        col = STROKE.get(src.fill, "#64748b") if src.kind != "io" else "#475569"
        out.append((path, label, bits, bez, col, title))
    return out


# ====================================================================== render
def render_box(b, out):
    stroke = STROKE.get(b.fill, "#64748b")
    if b.kind == "io":
        out.append(f'<g><rect x="{b.x:.1f}" y="{b.y:.1f}" width="{b.w:.1f}" height="{b.h:.1f}" '
                   f'rx="{b.h / 2:.1f}" fill="#f1f5f9" stroke="#475569"/>'
                   f'<text x="{b.x + b.w / 2:.1f}" y="{b.y + b.h / 2 + 4:.1f}" text-anchor="middle">'
                   f'{escape(b.inst)}</text></g>')
        return
    dash = ' stroke-dasharray="5 3"' if b.kind == "logic" else ""
    weight = 2 if b.container else 1.2
    fill = "#ffffff" if b.kind == "logic" else b.fill
    out.append(f'<g><title>{escape(b.id)}</title>'
               f'<rect x="{b.x:.1f}" y="{b.y:.1f}" width="{b.w:.1f}" height="{b.h:.1f}" rx="6" '
               f'fill="{fill}" stroke="{stroke}" stroke-width="{weight}"{dash}/>')
    head, *rest = b.labels()
    if b.container:
        tx, ty, anchor = b.x + PAD, b.y + 21, "start"
    else:
        tx, ty, anchor = b.x + b.w / 2, b.y + 25, "middle"
    inst, _, mod = head.partition(" : ")
    if mod:
        out.append(f'<text x="{tx:.1f}" y="{ty:.1f}" text-anchor="{anchor}">'
                   f'<tspan font-weight="bold">{escape(inst)}</tspan>'
                   f'<tspan fill="#475569"> : {escape(mod)}</tspan></text>')
    else:
        style = ' font-style="italic"' if b.kind == "logic" else ' font-weight="bold"'
        out.append(f'<text x="{tx:.1f}" y="{ty:.1f}" text-anchor="{anchor}"{style}>{escape(inst)}</text>')
    for n, s in enumerate(rest):
        out.append(f'<text x="{tx:.1f}" y="{ty + 15 * (n + 1):.1f}" text-anchor="{anchor}" '
                   f'fill="#64748b" font-size="11">{escape(s)}</text>')
    out.append("</g>")


def all_nodes(b):
    yield b
    for k in b.kids:
        yield from all_nodes(k)


def svg(top):
    nl = yosys_netlist(top)
    root, io, nodes, edges = build_model(nl, top)
    colour(root, "#f8fafc")
    measure(root, edges)
    margin, io_w = 16, 0
    for n in io:
        n.w = len(n.inst) * CHAR_W + 2 * PAD
        n.h = 26
        io_w = max(io_w, n.w)
    left = margin + (io_w + HGAP if any(n.dir == "input" for n in io) else 0)
    place(root, left, margin + 56)
    # pins sit level with the boxes they connect to (no overlaps)
    for side, xs in (("input", margin), ("output", left + root.w + HGAP)):
        group = [n for n in io if n.dir == side]
        for n in group:
            ys = [nodes[b if a == n.id else a] for a, b in edges if n.id in (a, b)]
            n.ty = (sum(o.y + o.h / 2 for o in ys) / len(ys) - n.h / 2) if ys else root.y + 40
        y_min = root.y + 30
        for n in sorted(group, key=lambda n: (n.ty, n.id)):
            n.x = xs + (io_w - n.w) / 2
            n.y = max(n.ty, y_min)
            y_min = n.y + n.h + 10
    width = left + root.w + (io_w + HGAP if any(n.dir == "output" for n in io) else 0) + margin
    height = root.y + root.h + margin + 40

    modules = sorted({n.module for n in all_nodes(root) if n.kind == "inst"})
    out = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{width:.0f}" height="{height:.0f}" '
           f'viewBox="0 0 {width:.0f} {height:.0f}" font-family="ui-monospace, Menlo, Consolas, monospace" '
           f'font-size="12" fill="#0f172a">',
           '<rect width="100%" height="100%" fill="#ffffff"/>']
    routed = route(edges, nodes)
    colours = sorted({c for *_, c, _ in routed})
    out.append("<defs>" + "".join(
        f'<marker id="a{c[1:]}" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="9" '
        f'markerHeight="9" markerUnits="userSpaceOnUse" orient="auto-start-reverse"><path d="M0,0 L10,5 L0,10 z" fill="{c}"/></marker>'
        for c in colours) + "</defs>")
    out.append(f'<text x="{margin}" y="{margin + 12}" font-size="14" font-weight="bold">'
               f'RV32-CPU block diagram: module hierarchy and datapath</text>')
    out.append(f'<text x="{margin}" y="{margin + 28}" font-size="11" fill="#64748b">'
               f'Boxes are instance : module ({len(modules)} modules); dashed boxes are a module\'s own '
               f'registers/logic. Arrows are connections labelled driving signals [bits]; dashed = 1 bit.</text>')
    out.append(f'<text x="{margin}" y="{margin + 42}" font-size="11" fill="#64748b">'
               f'Generated from rtl/*.sv (via Yosys) by scripts/gen_block_diagram.py; do not edit. '
               f'clk/rst not shown.</text>')

    boxes = list(all_nodes(root))
    for b in boxes:
        if b.container:
            render_box(b, out)
    for path, label, bits, mid, col, title in routed:
        wdt = 1.0 + 0.55 * math.log2(bits) if bits > 1 else 1.0
        dash = ' stroke-dasharray="4 3"' if bits == 1 else ""
        out.append(f'<path d="{path}" fill="none" stroke="{col}" stroke-opacity="0.75" '
                   f'stroke-width="{wdt:.2f}"{dash} marker-end="url(#a{col[1:]})"><title>'
                   f'{escape(title)}</title></path>')
    for b in boxes:
        if not b.container and b is not root:
            render_box(b, out)
    for n in io:
        render_box(n, out)
    # labels avoid each other and the leaf boxes
    placed = [(b.x, b.y, b.x + b.w, b.y + b.h) for b in boxes + io if not b.container]
    for path, label, bits, bez, col, title in sorted(routed, key=lambda r: -r[2]):
        if bits < 4:
            continue                      # control signals: name on hover only
        lw, lh = len(label) * 5.8, 11
        segs = sorted(zip(bez, bez[1:]),
                      key=lambda st: (st[0][1] != st[1][1],
                                      -abs(st[1][0] - st[0][0]) - abs(st[1][1] - st[0][1])))
        cands = [(a[0] + t * (c[0] - a[0]), a[1] + t * (c[1] - a[1]), a[1] != c[1])
                 for a, c in segs for t in (0.5, 0.3, 0.7, 0.15, 0.85)]
        for mx, my, vert in cands + [cands[0]]:
            if vert:                       # beside a vertical wire, reading left to right
                mx += lw / 2 + 4
                my += lh / 2
            box = (mx - lw / 2, my - lh, mx + lw / 2, my)
            if not any(box[0] < q[2] and q[0] < box[2] and box[1] < q[3] and q[1] < box[3] for q in placed):
                break
        placed.append(box)
        out.append(f'<text x="{mx:.1f}" y="{my - 2:.1f}" text-anchor="middle" font-size="9.5" '
                   f'fill="{col}" stroke="#ffffff" stroke-width="3" paint-order="stroke">'
                   f'{escape(label)}<title>{escape(title)}</title></text>')
    out.append("</svg>")
    return "\n".join(out) + "\n"


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--top", default="top")
    ap.add_argument("-o", "--output", default=str(ROOT / "docs" / "block_diagram.svg"))
    ap.add_argument("--check", action="store_true")
    a = ap.parse_args()
    text = svg(a.top)
    out = Path(a.output)
    if a.check:
        if not out.exists() or out.read_text() != text:
            print(f"{out.relative_to(ROOT)} is out of date: run scripts/gen_block_diagram.py",
                  file=sys.stderr)
            return 1
        return 0
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(text)
    print(f"wrote {out.relative_to(ROOT)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
