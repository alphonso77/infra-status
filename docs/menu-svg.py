#!/usr/bin/env python3
# Draws the README image from the plugin's real output, fed made-up data:
#   python3 docs/menu-svg.py > docs/menu.svg
# docs/menu-model.json is the made-up status; the plugin turns it into SwiftBar
# lines, and this draws those lines as a macOS dark-mode menu.
import os, re, subprocess, sys, tempfile
from xml.sax.saxutils import escape
root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
with tempfile.NamedTemporaryFile("w", suffix=".sh", delete=False) as f:
    f.write(f'#!/bin/sh\ncat "{root}/docs/menu-model.json"\n')
os.chmod(f.name, 0o755)
out = subprocess.run([f"{root}/menubar/infra-status.30s.sh"], capture_output=True, text=True,
                     env={**os.environ, "INFRA_STATUS_BIN": f.name}, check=True).stdout
os.unlink(f.name)

def parse(line):
    text, _, params = line.partition(" | ")
    return text, dict(re.findall(r"(\w+)=(\S+)", params))
lines = out.rstrip("\n").split("\n")
title_text, title_p = parse(lines[0])
items = []  # (kind, text, params, has_submenu)
for line in lines[lines.index("---") + 1:]:
    if line == "---": items.append(["sep", "", {}, False]); continue
    if line.startswith("--"):  # a submenu item: its parent gets an arrow
        if items: items[-1][3] = True
        continue
    text, p = parse(line); items.append(["item", text, p, False])

GREY, WHITE = "#8E8E93", "#E8E8EA"
W, MX, MW, LH, SEP, MTOP = 640, 30, 580, 28, 13, 44
def icon(name, x, y, col):
    if name == "server.rack":
        return (f'<g fill="none" stroke="{col}" stroke-width="1.3"><rect x="{x}" y="{y-11}" width="16" height="12" rx="2.5"/>'
                f'<line x1="{x}" y1="{y-5}" x2="{x+16}" y2="{y-5}"/><line x1="{x+3}" y1="{y-8}" x2="{x+5}" y2="{y-8}"/>'
                f'<line x1="{x+3}" y1="{y-2}" x2="{x+5}" y2="{y-2}"/></g>')
    if name in ("checkmark.circle",):
        return f'<g fill="none" stroke="{col}" stroke-width="1.4"><circle cx="{x+8}" cy="{y-5}" r="7"/><path d="M{x+4.5} {y-5} l2.5 2.5 l4.5 -5"/></g>'
    if name == "circle.slash":
        return f'<g fill="none" stroke="{col}" stroke-width="1.4"><circle cx="{x+8}" cy="{y-5}" r="7"/><line x1="{x+3}" y1="{y}" x2="{x+13}" y2="{y-10}"/></g>'
    return ""
def triangle(x, y, col, bg):  # exclamationmark.triangle.fill, x,y = top point
    return (f'<path d="M{x} {y} L{x+9} {y+15} L{x-9} {y+15} Z" fill="{col}" stroke="{col}" stroke-width="2" stroke-linejoin="round"/>'
            f'<rect x="{x-0.9}" y="{y+4.5}" width="1.8" height="5.5" rx="0.9" fill="{bg}"/><circle cx="{x}" cy="{y+12.3}" r="1" fill="{bg}"/>')
body, y = [], MTOP + 6
for kind, text, p, sub in items:
    if kind == "sep":
        body.append(f'<line x1="{MX+12}" y1="{y+SEP/2}" x2="{MX+MW-12}" y2="{y+SEP/2}" stroke="#55555A"/>'); y += SEP; continue
    size = int(p.get("size", 14)); lh = LH if size >= 13 else 22
    ty = y + lh / 2 + 5
    enabled = sub or "href" in p or "bash" in p
    col = p.get("color") or (WHITE if enabled else GREY)
    x = MX + 14
    if "sfimage" in p:
        body.append(icon(p["sfimage"], x, ty, col)); x += 26
    if len(text) > 72: text = text[:71] + "…"
    body.append(f'<text x="{x}" y="{ty}" fill="{col}" font-size="{size}">{escape(text)}</text>')
    if sub: body.append(f'<path d="M{MX+MW-22} {ty-10} l5 5 l-5 5" fill="none" stroke="{WHITE}" stroke-width="1.6"/>')
    y += lh
MH = y + 8 - MTOP; H = MTOP + MH + 24
bar = ""
if title_p.get("sfimage") == "exclamationmark.triangle.fill":
    bar = triangle(MX + 26, 9, title_p.get("sfcolor", "#E8A317"), "#2A3142") + \
          f'<text x="{MX+40}" y="23" fill="{WHITE}" font-size="13" font-weight="600">{escape(title_text)}</text>'
print(f'''<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" viewBox="0 0 {W} {H}" font-family="-apple-system, BlinkMacSystemFont, 'Segoe UI', Helvetica, Arial, sans-serif">
<title>The infra-status menu, drawn from the plugin's output for made-up machines</title>
<defs><linearGradient id="bg" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#1E3A5F"/><stop offset="1" stop-color="#4A2F5E"/></linearGradient>
<filter id="sh" x="-10%" y="-10%" width="120%" height="130%"><feDropShadow dx="0" dy="8" stdDeviation="10" flood-opacity="0.45"/></filter></defs>
<rect width="{W}" height="{H}" rx="14" fill="url(#bg)"/>
<path d="M0 14 a14 14 0 0 1 14 -14 h{W-28} a14 14 0 0 1 14 14 v20 h-{W} z" fill="#000" opacity="0.28"/>
<rect x="{MX+10}" y="5" width="46" height="24" rx="7" fill="#FFF" opacity="0.18"/>
{bar}
<text x="{W-24}" y="23" fill="{WHITE}" font-size="13" text-anchor="end">Fri 9:41 AM</text>
<rect x="{MX}" y="{MTOP}" width="{MW}" height="{MH}" rx="12" fill="#2B2B2F" stroke="#4E4E54" filter="url(#sh)" opacity="0.97"/>
{chr(10).join(body)}
</svg>''')
