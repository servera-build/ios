# The App Store's header and search result artwork: not the app but the world of its map. Service
# cards in depth over the dotted grid, dashed lines running in to the Servera mark, one line under it.
# Drawn from the app's own colours, icons and mark, rendered with headless Chrome.
# Usage: hero.py [--guides]   writes docs/app-store/artwork/; --guides outlines the safe area
#        hero.py --play <file> <Inter.woff2>   the same world as Google Play's feature graphic, for the Android app
import re
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from PIL import Image

root = Path(__file__).parent.parent.parent
artwork = root / "docs/app-store/artwork"
chrome = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
guides = "--guides" in sys.argv
play = sys.argv[sys.argv.index("--play") + 1:][:2] if "--play" in sys.argv else None
# Apple's typeface is for Apple's platforms.
face = f"@font-face{{font-family:Inter;src:url('{Path(play[1]).resolve().as_uri()}');font-weight:100 900}}" if play else ""

# Apple's sizes and the art safe area of each: x, y, width, height
# (App Store Connect Help, "Creative assets specifications").
canvases = {
    "universal-5244x2950": (5244, 2950, 1921, 660, 1402, 962),
    "header-3840x1646": (3840, 1646, 1097, 493, 1646, 661),
    "search-3840x2560": (3840, 2560, 836, 765, 2168, 1030),
}
if play:
    canvases = {"feature": (4096, 2000, 1148, 620, 1800, 760)}  # four times as large as it is shown
halved = {} if play else {"search-1920x1280": "search-3840x2560"}

# What a card says: icon, name, line under it, disk, and whether requests run along its foot.
# Where it lies: from the middle of the safe area (0, 0) to the edges of the canvas (±1, ±1), and how
# near it is, 0 far to 1 near. No address, price or other company's logo: Apple refuses those here.
cards = [
    ("globe", "web", "", "", True, -0.74, -0.52, 0.62),
    ("box", "api", "", "", True, -0.70, 0.22, 1.00),
    ("database", "postgres", "", "postgres-volume", False, -0.88, 0.86, 0.45),
    ("database", "redis", "", "redis-volume", False, -0.33, 0.95, 0.22),
    ("box", "worker", "", "", False, -0.36, -0.90, 0.14),
    ("archive", "uploads", "", "", False, 0.76, -0.66, 0.55),
    ("braces", "ingest", "Deploying · 0:42", "", False, 0.70, 0.14, 1.00),
    ("database", "events", "", "events-volume", False, 0.90, 0.84, 0.48),
    ("box", "nightly-report", "", "", False, 0.34, -0.93, 0.18),
    ("globe", "docs", "", "", True, 0.36, 0.96, 0.26),
]

# The search result is taller, with little room beside the words: there the near cards lie over and
# under them, and the far ones run off its sides.
places = {
    "search-3840x2560": {
        "web": (-0.66, -0.64), "api": (-0.60, 0.66), "postgres": (-0.89, -0.03), "redis": (-0.22, 0.95), "worker": (-0.22, -0.93),
        "uploads": (0.64, -0.60), "ingest": (0.60, 0.66), "events": (0.90, 0.02), "nightly-report": (0.24, -0.95), "docs": (0.20, 0.93),
    },
    "universal-5244x2950": {"api": (-0.72, 0.10)},
}


def icons():
    """The app's icons, as SVG, out of its generated Swift."""
    text = (root / "Servera/Design/Icons.generated.swift").read_text()
    out = {}
    for name in {c[0] for c in cards} | {"hardDrive"}:
        shapes = re.search(rf"case \.{name}: \[(.*)\]\n", text).group(1)
        parts = [f'<path d="{d}"/>' for d in re.findall(r'\.path\("([^"]+)"\)', shapes)]
        parts += [f'<circle cx="{x}" cy="{y}" r="{r}"/>' for x, y, r in re.findall(r"\.circle\(([\d.]+), ([\d.]+), ([\d.]+)\)", shapes)]
        parts += [f'<ellipse cx="{x}" cy="{y}" rx="{a}" ry="{b}"/>' for x, y, a, b in re.findall(r"\.ellipse\(([\d.]+), ([\d.]+), ([\d.]+), ([\d.]+)\)", shapes)]
        parts += [f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{r}"/>' for x, y, w, h, r in re.findall(r"\.rect\(([\d.]+), ([\d.]+), ([\d.]+), ([\d.]+), ([\d.]+)\)", shapes)]
        out[name] = f'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.75" stroke-linecap="round" stroke-linejoin="round">{"".join(parts)}</svg>'
    return out


def mark():
    """The Servera mark, as SVG, out of its generated Swift."""
    source = next(p for p in (root / "Servera").rglob("*.swift") if "enum MarkPaths" in p.read_text())
    halves = re.search(r"halves[^=]*= \[(.*?)\]", source.read_text(), re.S).group(1)
    return '<svg viewBox="3.4 3.4 25.2 25.2" fill="#f5f5f7">' + "".join(f'<path d="{d}"/>' for d in re.findall(r'"([^"]+)"', halves)) + "</svg>"


def pulse(seed):
    """The last hour's requests along the foot of a card."""
    value, points = 0.55, []
    for i in range(41):
        seed = (seed * 1103515245 + 12345) % 2**31
        value = min(1, max(0.25, value + (seed / 2**31 - 0.5) * 0.45))
        points.append(f"{i * 7},{16 - 1 - value * 12:.1f}")
    return f'<svg class="pulse" viewBox="0 0 280 16" preserveAspectRatio="none"><path d="M0,16 L{" ".join(points)} L280,16Z"/></svg>'


def page(name):
    W, H, sx, sy, sw, sh = canvases[name]
    cx, cy = sx + sw / 2, sy + sh / 2
    unit = W / 3840
    glyphs, drawn, lines = icons(), [], []

    # The words: on one line where the safe area is wide enough for it, else on two as on the screenshots.
    stacked = sw / sh < 2
    text = min(sw / 7.6, sh * 0.178) if stacked else min(sw / 14.4, sh * 0.16)
    size = text * (2.35 if stacked else 2.9)

    for i, (icon, title, line, disk, asked, fx, fy, near) in enumerate(cards):
        fx, fy = places.get(name, {}).get(title, (fx, fy))
        scale = unit * (1.55 + 1.35 * near) * (1.12 if H / W > 0.6 else 1)
        w, h = 280 * scale, (113 if disk else 80) * scale
        x = cx + fx * (W - cx if fx > 0 else cx)
        y = cy + fy * (H - cy if fy > 0 else cy)
        # Beside the safe area a card keeps clear of it, and is whole on the canvas.
        air = 70 * unit
        beside = y + h / 2 > sy - air and y - h / 2 < sy + sh + air and abs(fy) < 0.7
        if beside and abs(fx) < 0.85:
            left, right = (air, sx - air) if fx < 0 else (sx + sw + air, W - air)
            fit = min(1, (right - left) / w)
            scale, w, h = scale * fit, w * fit, h * fit
            x = min(max(x, left + w / 2), right - w / 2)
        light = 0.34 + 0.66 * near ** 0.8
        blur = (1 - near) ** 1.4 * 6 * unit
        works = bool(line)
        drawn.append(f'''
<div class="card" style="left:{x - w / 2:.1f}px;top:{y - h / 2:.1f}px;transform:scale({scale:.4f});filter:blur({blur:.1f}px) brightness({light:.2f})">
  {f'<div class="disk">{glyphs["hardDrive"]}<span>{disk}</span></div>' if disk else ""}
  <div class="face">{pulse(i + 7) if asked else ""}
    <div class="icon">{glyphs[icon]}</div>
    <div class="words"><div class="name">{title}</div>{f'<div class="line">{line}</div>' if line else ""}</div>
    <div class="dot{" work" if works else ""}"></div>
  </div>{'<div class="ring"></div>' if works else ""}
</div>''')
        # As on the map: out of the card, one turn with a round corner, and in to the mark, where it fades.
        way, r = (1 if fx < 0 else -1), 34 * unit
        if beside:
            x0, y0 = x + way * w / 2, y - h / 2 + 40 * scale
            turn = sx - air * 0.2 if fx < 0 else sx + sw + air * 0.2
            y1 = cy + fy * sh * 0.34
            y1 = y0 if abs(y1 - y0) < 2 * r else y1  # too little for a turn: straight in
            down = 1 if y1 > y0 else -1
            bend = min(r, abs(y1 - y0) / 2)
            d = (f"M{x0:.0f},{y0:.0f} H{turn - way * bend:.0f} Q{turn:.0f},{y0:.0f} {turn:.0f},{y0 + down * bend:.0f} "
                 f"V{y1 - down * bend:.0f} Q{turn:.0f},{y1:.0f} {turn + way * bend:.0f},{y1:.0f} H{cx:.0f}")
        else:
            y0 = y - h / 2 if fy > 0 else y + h / 2
            y1 = sy + sh + air * 1.3 if fy > 0 else sy - air * 1.3
            up = -1 if fy > 0 else 1
            x1 = cx + fx * sw * 0.30
            bend = min(r, abs(y1 - y0) / 2)
            d = (f"M{x:.0f},{y0:.0f} V{y1 - up * bend:.0f} Q{x:.0f},{y1:.0f} {x + way * bend:.0f},{y1:.0f} "
                 f"H{x1 - way * bend:.0f} Q{x1:.0f},{y1:.0f} {x1:.0f},{y1 + up * bend:.0f} V{cy:.0f}")
        lines.append(f'<path d="{d}" stroke-opacity="{0.10 + 0.24 * near:.2f}"/>')

    # Where the words are, the lines and the grid are gone.
    rx, ry = sw * 0.62, sh * 0.72
    words = ('<span class="lead">Your servers,</span>' + ("<br>" if stacked else " ") + '<span class="point">in your pocket.</span>')
    outline = f'<div style="position:absolute;left:{sx}px;top:{sy}px;width:{sw}px;height:{sh}px;outline:4px solid #ff375f"></div>' if guides else ""
    return f'''<!doctype html><meta charset="utf-8"><style>{face}
html,body{{margin:0;width:{W}px;height:{H}px;background:#000;overflow:hidden;font-family:{"Inter" if play else "-apple-system,system-ui"};-webkit-font-smoothing:antialiased;color:#f5f5f7}}
.grid{{position:absolute;inset:0;background:radial-gradient(circle,#ffffff30 {1.9 * unit:.2f}px,transparent {2.5 * unit:.2f}px) {cx:.0f}px {cy:.0f}px/{48 * unit:.1f}px {48 * unit:.1f}px;
  -webkit-mask:radial-gradient(ellipse {W * 0.56:.0f}px {H * 0.66:.0f}px at {cx:.0f}px {cy:.0f}px,#000 25%,transparent 100%)}}
.lines{{position:absolute;inset:0;fill:none;stroke:#fff;stroke-width:{3 * unit:.2f};stroke-dasharray:{12 * unit:.1f} {12 * unit:.1f};
  -webkit-mask:radial-gradient(ellipse {rx:.0f}px {ry:.0f}px at {cx:.0f}px {cy:.0f}px,transparent 62%,#000 118%)}}
.card{{position:absolute;width:280px;height:80px;transform-origin:0 0}}
.face{{position:absolute;inset:0;border-radius:20px;background:#19191b;box-shadow:0 0 0 1px #ffffff17,0 8px 24px -6px #000c;display:flex;align-items:center;gap:14px;padding:0 20px 0 18px;box-sizing:border-box;overflow:hidden}}
.icon{{width:32px;height:32px;display:flex;align-items:center;justify-content:center;flex:none}} .icon svg{{width:22px;height:22px}}
.words{{flex:1}} .name{{font-size:16px;font-weight:600;letter-spacing:-.16px;line-height:20px;white-space:nowrap}} .line{{font-size:13px;line-height:16px;margin-top:3px;color:#ff9f0a;font-variant-numeric:tabular-nums}}
.dot{{width:8px;height:8px;border-radius:50%;background:#30d158;flex:none}} .dot.work{{background:#ff9f0a}}
.disk{{position:absolute;left:0;right:0;top:60px;height:53px;padding:20px 20px 0;box-sizing:border-box;border-radius:0 0 20px 20px;background:#1c1c1e;display:flex;align-items:center;gap:8px;color:#aeaeb2;font-size:13px}}
.disk svg{{width:14px;height:14px}}
.pulse{{position:absolute;left:0;bottom:0;width:280px;height:16px;fill:#f5f5f712}}
.ring{{position:absolute;inset:-2px;border-radius:22px;padding:2px;background:conic-gradient(from 40deg,transparent 0 48%,#ff9f0a 92%,transparent 93%);
  -webkit-mask:linear-gradient(#000 0 0) content-box,linear-gradient(#000 0 0);-webkit-mask-composite:xor;mask-composite:exclude}}
.glow{{position:absolute;left:{cx:.0f}px;top:{cy - text * (1.1 if stacked else 0.75):.0f}px;width:{size * 4.6:.0f}px;height:{size * 3.4:.0f}px;transform:translate(-50%,-50%);background:radial-gradient(closest-side,#ffffff26,#ffffff0a 50%,transparent)}}
.center{{position:absolute;left:{sx}px;top:{sy}px;width:{sw}px;height:{sh}px;display:flex;flex-direction:column;align-items:center;justify-content:center}}
.center svg{{width:{size:.0f}px;height:{size:.0f}px;filter:drop-shadow(0 0 {30 * unit:.0f}px #ffffff50)}}
.say{{margin-top:{text * 0.62:.0f}px;font-size:{text:.0f}px;line-height:1.16;font-weight:700;letter-spacing:-.022em;white-space:nowrap;text-align:center}} .lead{{color:#86868b}}
</style><div class="grid"></div><svg class="lines" width="{W}" height="{H}">{"".join(lines)}</svg>{"".join(drawn)}
<div class="glow"></div><div class="center">{mark()}<div class="say">{words}</div></div>{outline}'''


def render(name):
    width, height = canvases[name][:2]
    with tempfile.TemporaryDirectory() as folder:
        html, shot = Path(folder) / "page.html", Path(folder) / "page.png"
        html.write_text(page(name))
        subprocess.run([chrome, "--headless=new", "--disable-gpu", "--hide-scrollbars", "--force-device-scale-factor=1", f"--user-data-dir={folder}/profile",
                        f"--window-size={width},{height}", f"--screenshot={shot}", html.as_uri()], check=True, capture_output=True, timeout=90)
        picture = Image.open(shot).convert("RGB")
        if play:
            picture.resize((1024, 500), Image.LANCZOS).save(play[0], optimize=True)
        else:
            picture.save(artwork / f"{name}.png", optimize=True)


artwork.mkdir(parents=True, exist_ok=True)
with ThreadPoolExecutor() as pool:
    list(pool.map(render, canvases))
for small, large in halved.items():
    size = tuple(int(n) for n in small.split("-")[1].split("x"))
    Image.open(artwork / f"{large}.png").resize(size, Image.LANCZOS).save(artwork / f"{small}.png", optimize=True)
for picture in [] if play else sorted(artwork.glob("*.png")):
    print(picture.name, *Image.open(picture).size, Image.open(picture).mode)
