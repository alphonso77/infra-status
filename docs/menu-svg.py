# Draws the README image: python3 docs/menu-svg.py > docs/menu.svg (the menu, with made-up hosts, in macOS dark mode).
import sys
from xml.sax.saxutils import escape
W=600; MX=40; MW=520
green="#5DC26A"; orange="#F2A33A"; grey="#9C9CA1"; white="#E8E8EA"
items=[
 ("head","Runners · your-account/your-repo: OK, 2/2 online, 1 busy",green),
 ("row","runner-1: online, busy · running ci since 13:44"),
 ("row","runner-2: online, idle · last ci Succeeded at 13:47:25"),
 ("sep",),
 ("head","Mac server: WARN, nightly backup failed",orange),
 ("row","Reachable: up 3d, logged in"),
 ("row","Ollama: 2 models, loaded now: qwen3:4b"),
 ("row","Time Machine: last backup 1h 12m ago"),
 ("sub","nightly backup: failed at 03:15 (exit 1)"),
 ("sep",),
 ("act","Open GitHub Actions"),("act","Watch in Terminal"),("act","ssh my-mac in Terminal"),
 ("act","Refresh now"),("act","infra-status on GitHub"),
]
LH=30; SEP=15; mtop=44; y=mtop+6; out=[]
def server(x,y):
    return (f'<g fill="none" stroke="{grey}" stroke-width="1.3"><rect x="{x}" y="{y-11}" width="16" height="12" rx="2.5"/>'
            f'<line x1="{x}" y1="{y-5}" x2="{x+16}" y2="{y-5}"/><line x1="{x+3}" y1="{y-8}" x2="{x+5}" y2="{y-8}"/><line x1="{x+3}" y1="{y-2}" x2="{x+5}" y2="{y-2}"/></g>')
for it in items:
    if it[0]=="sep":
        ly=y+SEP/2; out.append(f'<line x1="{MX+14}" y1="{ly}" x2="{MX+MW-14}" y2="{ly}" stroke="#55555A"/>'); y+=SEP; continue
    kind,text=it[0],it[1]; ty=y+LH/2+5
    if kind in("row","sub"):
        out.append(server(MX+16,ty)); out.append(f'<text x="{MX+44}" y="{ty}" fill="{grey}">{escape(text)}</text>')
        if kind=="sub": out.append(f'<path d="M{MX+MW-24} {ty-10} l5 5 l-5 5" fill="none" stroke="{grey}" stroke-width="1.6"/>')
    else:
        out.append(f'<text x="{MX+16}" y="{ty}" fill="{it[2] if kind=="head" else white}">{escape(text)}</text>')
    y+=LH
mh=y+8-mtop; H=mtop+mh+26
print(f'''<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" viewBox="0 0 {W} {H}" font-family="-apple-system, BlinkMacSystemFont, 'Segoe UI', Helvetica, Arial, sans-serif" font-size="15">
<title>The infra-status menu: two runners, a Mac server with a failed nightly job, and shortcuts</title>
<defs><linearGradient id="bg" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#1E3A5F"/><stop offset="1" stop-color="#4A2F5E"/></linearGradient>
<filter id="sh" x="-10%" y="-10%" width="120%" height="130%"><feDropShadow dx="0" dy="8" stdDeviation="10" flood-opacity="0.45"/></filter></defs>
<rect width="{W}" height="{H}" rx="14" fill="url(#bg)"/>
<path d="M0 14 a14 14 0 0 1 14 -14 h{W-28} a14 14 0 0 1 14 14 v20 h-{W} z" fill="#000" opacity="0.28"/>
<rect x="{MX+10}" y="5" width="46" height="24" rx="7" fill="#FFF" opacity="0.18"/>
<path d="M{MX+24} 9 L{MX+32} 24 L{MX+16} 24 Z" fill="{orange}"/>
<text x="{MX+36}" y="23" fill="{white}" font-size="13" font-weight="600">1</text>
<text x="{W-24}" y="23" fill="{white}" font-size="13" text-anchor="end">Fri 9:41 AM</text>
<rect x="{MX}" y="{mtop}" width="{MW}" height="{mh}" rx="12" fill="#2B2B2F" stroke="#4E4E54" filter="url(#sh)" opacity="0.97"/>
{chr(10).join(out)}
</svg>''')
