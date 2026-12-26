#!/usr/bin/env python3
"""Generate the layered 3D traffic-light artwork used by the Quickshell widget.

Every size variant produces four full-canvas PNG layers:
  body.png, red.png, yellow.png, green.png

The body layer contains the metallic housing, recessed bezels, dark inactive
lenses and glass reflections. Each colour layer contains the lit lens dome,
inner glow, housing spill and outer bloom for that colour. QML stacks the
layers and animates their opacity.

Requires: python3, rsvg-convert (librsvg).
Run from the project root:  python3 tools/generate_assets.py
"""

from __future__ import annotations

import random
import shutil
import subprocess
import sys
from dataclasses import dataclass
from pathlib import Path
from xml.sax.saxutils import escape

ROOT = Path(__file__).resolve().parent.parent
ASSETS = ROOT / "widget" / "assets"

COLORS = {
    "red": {
        "halo": "#ff3a2a",
        "spill": "#ff2b1c",
        "ring": "#ff9a86",
        "core": "#fff1e8",
        "hot": "#ffd0c2",
        "bright": "#ff7a63",
        "main": "#ff2d1c",
        "deep": "#c10e04",
        "edge": "#5a0300",
        "tint": ("#a3271f", "#5a0f0b", "#1a0302"),
    },
    "yellow": {
        "halo": "#ffc233",
        "spill": "#ffb31a",
        "ring": "#ffe9a3",
        "core": "#fffdf0",
        "hot": "#fff4b8",
        "bright": "#ffe05a",
        "main": "#ffbe17",
        "deep": "#d18400",
        "edge": "#6b3a00",
        "tint": ("#a8781a", "#5e410b", "#1c1203"),
    },
    "green": {
        "halo": "#24e584",
        "spill": "#1dd979",
        "ring": "#b6ffd6",
        "core": "#f2fff7",
        "hot": "#c1ffe0",
        "bright": "#63f7a4",
        "main": "#1fe078",
        "deep": "#06a14e",
        "edge": "#034d28",
        "tint": ("#1f9c5e", "#0b5134", "#04180e"),
    },
}


@dataclass(frozen=True)
class Variant:
    name: str
    width: float
    height: float
    pad: float
    radius: float
    bezel: float
    glass: float
    lens_ys: tuple[float, float, float]
    halo: float
    blooms: bool
    scale: int = 3

    @property
    def canvas_w(self) -> float:
        return self.width + 2 * self.pad

    @property
    def canvas_h(self) -> float:
        return self.height + 2 * self.pad

    @property
    def cx(self) -> float:
        return self.width / 2


VARIANTS = (
    Variant(
        name="large",
        width=88,
        height=214,
        pad=36,
        radius=22,
        bezel=27.5,
        glass=22.3,
        lens_ys=(46.0, 107.0, 168.0),
        halo=55.0,
        blooms=True,
    ),
    Variant(
        name="compact",
        width=62,
        height=150,
        pad=28,
        radius=15.5,
        bezel=19.3,
        glass=15.6,
        lens_ys=(33.5, 75.0, 116.5),
        halo=44.0,
        blooms=False,
    ),
)

LENS_ORDER = (("red", 0), ("yellow", 1), ("green", 2))


def f(value: float) -> str:
    text = f"{value:.2f}".rstrip("0").rstrip(".")
    return text if text not in ("-0", "") else "0"


def arc_path(cx: float, cy: float, r: float, start_deg: float, end_deg: float) -> str:
    """Clockwise SVG arc from start angle to end angle (degrees, y down)."""
    import math

    a1 = math.radians(start_deg)
    a2 = math.radians(end_deg)
    x1, y1 = cx + r * math.cos(a1), cy + r * math.sin(a1)
    x2, y2 = cx + r * math.cos(a2), cy + r * math.sin(a2)
    large = 1 if abs(end_deg - start_deg) > 180 else 0
    return f"M {f(x1)} {f(y1)} A {f(r)} {f(r)} 0 {large} 1 {f(x2)} {f(y2)}"


def shared_defs(v: Variant) -> str:
    w, h, r = v.width, v.height, v.radius
    inner_x, inner_y, inner_w, inner_h = 4.5, 4.5, w - 9.0, h - 9.0
    inner_r = r - 4.0
    parts: list[str] = []

    parts.append(
        f"""
    <clipPath id="clipHousing">
      <rect x="0" y="0" width="{f(w)}" height="{f(h)}" rx="{f(r)}" ry="{f(r)}"/>
    </clipPath>
    <clipPath id="clipPanel">
      <rect x="{f(inner_x)}" y="{f(inner_y)}" width="{f(inner_w)}" height="{f(inner_h)}" rx="{f(inner_r)}" ry="{f(inner_r)}"/>
    </clipPath>
    <clipPath id="clipCanvas">
      <rect x="0" y="0" width="{f(v.canvas_w)}" height="{f(v.canvas_h)}"/>
    </clipPath>
"""
    )

    for color, index in LENS_ORDER:
        cy = v.lens_ys[index]
        parts.append(
            f"""
    <clipPath id="clipLens-{color}">
      <circle cx="{f(v.cx)}" cy="{f(cy)}" r="{f(v.glass)}"/>
    </clipPath>
"""
        )

    # Blur filters. Kept modest so they fade out before the canvas edge.
    parts.append(
        """
    <filter id="blurShadow" x="-40%" y="-40%" width="180%" height="190%">
      <feGaussianBlur stdDeviation="7.2"/>
    </filter>
    <filter id="blurShadowWide" x="-50%" y="-50%" width="200%" height="210%">
      <feGaussianBlur stdDeviation="3.6"/>
    </filter>
    <filter id="blurSoft" x="-60%" y="-60%" width="220%" height="220%">
      <feGaussianBlur stdDeviation="3.2"/>
    </filter>
    <filter id="blurTiny" x="-40%" y="-40%" width="180%" height="180%">
      <feGaussianBlur stdDeviation="0.65"/>
    </filter>
    <filter id="blurHalo" x="-30%" y="-30%" width="160%" height="160%">
      <feGaussianBlur stdDeviation="1.6"/>
    </filter>
    <filter id="blurArc" x="-40%" y="-40%" width="180%" height="180%">
      <feGaussianBlur stdDeviation="0.35"/>
    </filter>
"""
    )

    # Metal gradients.
    parts.append(
        """
    <linearGradient id="gRim" x1="0.06" y1="0" x2="0.94" y2="1">
      <stop offset="0" stop-color="#b3bfce"/>
      <stop offset="0.13" stop-color="#65707d"/>
      <stop offset="0.32" stop-color="#2b313a"/>
      <stop offset="0.55" stop-color="#0e1115"/>
      <stop offset="0.78" stop-color="#242a33"/>
      <stop offset="0.92" stop-color="#5b6674"/>
      <stop offset="1" stop-color="#95a2b3"/>
    </linearGradient>
    <linearGradient id="gBody" x1="0.12" y1="0" x2="0.88" y2="1">
      <stop offset="0" stop-color="#343c47"/>
      <stop offset="0.20" stop-color="#20262e"/>
      <stop offset="0.48" stop-color="#12161c"/>
      <stop offset="0.76" stop-color="#0b0e12"/>
      <stop offset="0.93" stop-color="#171c23"/>
      <stop offset="1" stop-color="#282f39"/>
    </linearGradient>
    <linearGradient id="gSheen" x1="0" y1="0" x2="1" y2="1">
      <stop offset="0" stop-color="#ffffff" stop-opacity="0.13"/>
      <stop offset="0.26" stop-color="#ffffff" stop-opacity="0.035"/>
      <stop offset="0.55" stop-color="#ffffff" stop-opacity="0"/>
      <stop offset="1" stop-color="#d7e4f7" stop-opacity="0.05"/>
    </linearGradient>
    <linearGradient id="gEdgeHi" x1="0" y1="0" x2="0.72" y2="1">
      <stop offset="0" stop-color="#ffffff" stop-opacity="0.62"/>
      <stop offset="0.28" stop-color="#ffffff" stop-opacity="0.12"/>
      <stop offset="0.62" stop-color="#ffffff" stop-opacity="0"/>
      <stop offset="1" stop-color="#e5eefc" stop-opacity="0.24"/>
    </linearGradient>
    <linearGradient id="gPanelLineHi" x1="0" y1="0" x2="1" y2="0">
      <stop offset="0" stop-color="#ffffff" stop-opacity="0"/>
      <stop offset="0.2" stop-color="#ffffff" stop-opacity="0.17"/>
      <stop offset="0.8" stop-color="#ffffff" stop-opacity="0.17"/>
      <stop offset="1" stop-color="#ffffff" stop-opacity="0"/>
    </linearGradient>
    <linearGradient id="gBezel" x1="0.1" y1="0.05" x2="0.9" y2="0.95">
      <stop offset="0" stop-color="#c4cedb"/>
      <stop offset="0.14" stop-color="#7a8593"/>
      <stop offset="0.37" stop-color="#313843"/>
      <stop offset="0.60" stop-color="#11151a"/>
      <stop offset="0.82" stop-color="#2a313b"/>
      <stop offset="1" stop-color="#7d8999"/>
    </linearGradient>
    <linearGradient id="gBezelInner" x1="0.85" y1="0.9" x2="0.15" y2="0.1">
      <stop offset="0" stop-color="#8d99a9"/>
      <stop offset="0.32" stop-color="#3f4752"/>
      <stop offset="0.70" stop-color="#15191f"/>
      <stop offset="1" stop-color="#05070a"/>
    </linearGradient>
    <linearGradient id="gBezelHighlight" x1="0.05" y1="0.05" x2="0.8" y2="0.85">
      <stop offset="0" stop-color="#ffffff" stop-opacity="0.85"/>
      <stop offset="0.28" stop-color="#ffffff" stop-opacity="0.16"/>
      <stop offset="0.6" stop-color="#ffffff" stop-opacity="0"/>
      <stop offset="1" stop-color="#e8f0ff" stop-opacity="0.26"/>
    </linearGradient>
    <radialGradient id="gScrew" cx="0.36" cy="0.32" r="0.72">
      <stop offset="0" stop-color="#b9c4d2"/>
      <stop offset="0.4" stop-color="#58626f"/>
      <stop offset="0.8" stop-color="#1a1e24"/>
      <stop offset="1" stop-color="#07090c"/>
    </radialGradient>
    <radialGradient id="gGlass" cx="0.5" cy="0.42" r="0.64">
      <stop offset="0" stop-color="#1d242d"/>
      <stop offset="0.42" stop-color="#0b0e12"/>
      <stop offset="0.80" stop-color="#050608"/>
      <stop offset="1" stop-color="#020304"/>
    </radialGradient>
    <radialGradient id="gGlassVignette" cx="0.5" cy="0.48" r="0.52">
      <stop offset="0.52" stop-color="#000000" stop-opacity="0"/>
      <stop offset="0.82" stop-color="#000000" stop-opacity="0.20"/>
      <stop offset="1" stop-color="#000000" stop-opacity="0.62"/>
    </radialGradient>
    <radialGradient id="gGlassSheen" cx="0.32" cy="0.24" r="0.55">
      <stop offset="0" stop-color="#ffffff" stop-opacity="0.15"/>
      <stop offset="0.5" stop-color="#ffffff" stop-opacity="0.03"/>
      <stop offset="1" stop-color="#ffffff" stop-opacity="0"/>
    </radialGradient>
"""
    )

    for color in COLORS:
        c = COLORS[color]
        tint_a, tint_b, tint_c = c["tint"]
        parts.append(
            f"""
    <radialGradient id="tint-{color}" cx="0.5" cy="0.42" r="0.64">
      <stop offset="0" stop-color="{tint_a}" stop-opacity="0.72"/>
      <stop offset="0.52" stop-color="{tint_b}" stop-opacity="0.52"/>
      <stop offset="1" stop-color="{tint_c}" stop-opacity="0.34"/>
    </radialGradient>
    <radialGradient id="halo-{color}" cx="0.5" cy="0.5" r="0.5">
      <stop offset="0" stop-color="{c['halo']}" stop-opacity="0.58"/>
      <stop offset="0.26" stop-color="{c['halo']}" stop-opacity="0.34"/>
      <stop offset="0.52" stop-color="{c['halo']}" stop-opacity="0.14"/>
      <stop offset="0.78" stop-color="{c['halo']}" stop-opacity="0.04"/>
      <stop offset="1" stop-color="{c['halo']}" stop-opacity="0"/>
    </radialGradient>
    <radialGradient id="lens-{color}" cx="0.5" cy="0.43" r="0.64">
      <stop offset="0" stop-color="{c['core']}"/>
      <stop offset="0.085" stop-color="{c['hot']}"/>
      <stop offset="0.22" stop-color="{c['bright']}"/>
      <stop offset="0.46" stop-color="{c['main']}"/>
      <stop offset="0.76" stop-color="{c['deep']}"/>
      <stop offset="1" stop-color="{c['edge']}"/>
    </radialGradient>
    <radialGradient id="lensVignette-{color}" cx="0.5" cy="0.46" r="0.52">
      <stop offset="0.55" stop-color="#000000" stop-opacity="0"/>
      <stop offset="0.84" stop-color="#000000" stop-opacity="0.15"/>
      <stop offset="1" stop-color="#000000" stop-opacity="0.46"/>
    </radialGradient>
    <radialGradient id="spill-{color}" cx="0.5" cy="0.5" r="0.5">
      <stop offset="0" stop-color="{c['spill']}" stop-opacity="0.42"/>
      <stop offset="0.55" stop-color="{c['spill']}" stop-opacity="0.16"/>
      <stop offset="1" stop-color="{c['spill']}" stop-opacity="0"/>
    </radialGradient>
"""
        )

    return "\n".join(parts)


def screw(v: Variant, x: float, y: float, radius: float) -> str:
    hex_r = radius * 0.48
    pts = []
    import math

    for i in range(6):
        a = math.radians(i * 60 + 30)
        pts.append(f"{f(x + hex_r * math.cos(a))},{f(y + hex_r * math.sin(a))}")
    return f"""
      <g>
        <circle cx="{f(x)}" cy="{f(y + radius * 0.12)}" r="{f(radius + 0.7)}" fill="#000000" opacity="0.55" filter="url(#blurTiny)"/>
        <circle cx="{f(x)}" cy="{f(y)}" r="{f(radius + 0.35)}" fill="#05070a"/>
        <circle cx="{f(x)}" cy="{f(y)}" r="{f(radius)}" fill="url(#gScrew)"/>
        <polygon points="{' '.join(pts)}" fill="#05070a" opacity="0.9"/>
        <circle cx="{f(x)}" cy="{f(y)}" r="{f(radius)}" fill="none" stroke="#ffffff" stroke-opacity="0.22" stroke-width="0.35"/>
      </g>
"""


def lens_base(v: Variant, color: str, index: int) -> str:
    cx = v.cx
    cy = v.lens_ys[index]
    bo = v.bezel
    gl = v.glass
    clip = f"clipLens-{color}"
    r_arc = gl * 0.70
    r_arc2 = gl * 0.78
    return f"""
      <g>
        <!-- recessed well shadow behind the bezel -->
        <circle cx="{f(cx)}" cy="{f(cy + bo * 0.10)}" r="{f(bo + 1.6)}" fill="#000000" opacity="0.62" filter="url(#blurSoft)"/>

        <!-- machined bezel ring -->
        <circle cx="{f(cx)}" cy="{f(cy)}" r="{f(bo)}" fill="url(#gBezel)"/>
        <circle cx="{f(cx)}" cy="{f(cy)}" r="{f(bo - 0.45)}" fill="none" stroke="#05070a" stroke-opacity="0.85" stroke-width="0.9"/>
        <circle cx="{f(cx)}" cy="{f(cy)}" r="{f(bo - 1.5)}" fill="none" stroke="url(#gBezelHighlight)" stroke-width="1.3" filter="url(#blurArc)"/>

        <!-- inner chamfer -->
        <circle cx="{f(cx)}" cy="{f(cy)}" r="{f(gl + gl * 0.155)}" fill="url(#gBezelInner)"/>
        <circle cx="{f(cx)}" cy="{f(cy)}" r="{f(gl + gl * 0.11)}" fill="none" stroke="#ffffff" stroke-opacity="0.22" stroke-width="0.55"/>

        <!-- dark glass lens with inactive colour tint -->
        <circle cx="{f(cx)}" cy="{f(cy)}" r="{f(gl)}" fill="url(#gGlass)"/>
        <circle cx="{f(cx)}" cy="{f(cy)}" r="{f(gl)}" fill="url(#tint-{color})"/>
        <circle cx="{f(cx)}" cy="{f(cy)}" r="{f(gl)}" fill="url(#gGlassVignette)"/>

        <!-- recess shadow cast by the top lip -->
        <g clip-path="url(#{clip})">
          <ellipse cx="{f(cx)}" cy="{f(cy - gl * 0.95)}" rx="{f(gl * 0.96)}" ry="{f(gl * 0.52)}" fill="#000000" opacity="0.58" filter="url(#blurSoft)"/>
          <ellipse cx="{f(cx - gl * 0.22)}" cy="{f(cy - gl * 0.30)}" rx="{f(gl * 0.62)}" ry="{f(gl * 0.46)}" fill="url(#gGlassSheen)"/>
          <!-- curved glass highlights -->
          <path d="{arc_path(cx, cy, r_arc, 198, 252)}" fill="none" stroke="#ffffff" stroke-opacity="0.50" stroke-width="{f(max(1.25, gl * 0.085))}" stroke-linecap="round" filter="url(#blurArc)"/>
          <path d="{arc_path(cx, cy, r_arc2, 282, 304)}" fill="none" stroke="#ffffff" stroke-opacity="0.28" stroke-width="{f(max(0.9, gl * 0.055))}" stroke-linecap="round" filter="url(#blurArc)"/>
          <path d="{arc_path(cx, cy, gl * 0.86, 58, 112)}" fill="none" stroke="#b8c8dc" stroke-opacity="0.16" stroke-width="{f(max(1.0, gl * 0.07))}" stroke-linecap="round" filter="url(#blurTiny)"/>
        </g>
        <circle cx="{f(cx)}" cy="{f(cy)}" r="{f(gl)}" fill="none" stroke="#ffffff" stroke-opacity="0.10" stroke-width="0.65"/>
      </g>
"""


def body_svg(v: Variant) -> str:
    rnd = random.Random(4107 if v.name == "large" else 9203)
    w, h, r, pad = v.width, v.height, v.radius, v.pad
    inner_x, inner_y, inner_w, inner_h = 4.5, 4.5, w - 9.0, h - 9.0
    inner_r = r - 4.0
    uid = f"{v.name}"

    # Brushed metal grain: many hairline horizontal strokes clipped to the face.
    grain: list[str] = []
    count = 230 if v.name == "large" else 160
    for _ in range(count):
        y = rnd.uniform(inner_y + 1, inner_y + inner_h - 1)
        x0 = rnd.uniform(inner_x, inner_x + inner_w * 0.22)
        x1 = rnd.uniform(inner_x + inner_w * 0.78, inner_x + inner_w)
        light = rnd.random() < 0.55
        stroke = "#ffffff" if light else "#000000"
        opacity = rnd.uniform(0.018, 0.065) if light else rnd.uniform(0.04, 0.12)
        width = rnd.uniform(0.28, 0.55)
        grain.append(
            f'<line x1="{f(x0)}" y1="{f(y)}" x2="{f(x1)}" y2="{f(y)}" stroke="{stroke}" stroke-opacity="{opacity:.3f}" stroke-width="{width:.2f}"/>'
        )

    # A few longer, brighter brush streaks.
    for _ in range(9):
        y = rnd.uniform(inner_y + 4, inner_y + inner_h - 4)
        x0 = rnd.uniform(inner_x + 2, inner_x + 16)
        x1 = rnd.uniform(inner_x + inner_w - 20, inner_x + inner_w - 2)
        grain.append(
            f'<line x1="{f(x0)}" y1="{f(y)}" x2="{f(x1)}" y2="{f(y)}" stroke="#ffffff" stroke-opacity="{rnd.uniform(0.04, 0.085):.3f}" stroke-width="{rnd.uniform(0.5, 0.9):.2f}"/>'
        )

    screw_r = 2.25 if v.name == "large" else 1.45
    screw_y = 10.3 if v.name == "large" else 8.1
    screws = screw(v, w / 2, screw_y, screw_r) + screw(v, w / 2, h - screw_y, screw_r)

    lenses = "".join(lens_base(v, color, index) for color, index in LENS_ORDER)

    return f"""<svg xmlns="http://www.w3.org/2000/svg" width="{f(v.canvas_w * v.scale)}" height="{f(v.canvas_h * v.scale)}" viewBox="0 0 {f(v.canvas_w)} {f(v.canvas_h)}">
  <defs>
    {shared_defs(v)}
  </defs>

  <g transform="translate({f(pad)},{f(pad)})">
    <!-- floating shadow (kept inside the padded canvas) -->
    <rect x="8" y="8" width="{f(w - 16)}" height="{f(h - 12)}" rx="{f(r - 5)}" fill="#000000" opacity="0.55" filter="url(#blurShadow)"/>
    <rect x="10" y="7" width="{f(w - 20)}" height="{f(h - 16)}" rx="{f(r - 7)}" fill="#000000" opacity="0.50" filter="url(#blurShadowWide)"/>

    <!-- outer metallic chassis -->
    <rect x="0.6" y="0.6" width="{f(w - 1.2)}" height="{f(h - 1.2)}" rx="{f(r - 0.6)}" fill="#030507" opacity="0.9"/>
    <rect x="0.9" y="0.9" width="{f(w - 1.8)}" height="{f(h - 1.8)}" rx="{f(r - 0.8)}" fill="url(#gRim)"/>

    <!-- inner face plate -->
    <rect x="{f(inner_x)}" y="{f(inner_y)}" width="{f(inner_w)}" height="{f(inner_h)}" rx="{f(inner_r)}" fill="url(#gBody)"/>
    <rect x="{f(inner_x)}" y="{f(inner_y)}" width="{f(inner_w)}" height="{f(inner_h)}" rx="{f(inner_r)}" fill="url(#gSheen)"/>

    <!-- brushed metal grain -->
    <g clip-path="url(#clipPanel)">
      {''.join(grain)}
      <ellipse cx="{f(w * 0.22)}" cy="{f(h * 0.12)}" rx="{f(w * 0.42)}" ry="{f(h * 0.22)}" fill="#ffffff" opacity="0.045" filter="url(#blurSoft)"/>
      <ellipse cx="{f(w * 0.80)}" cy="{f(h * 0.90)}" rx="{f(w * 0.34)}" ry="{f(h * 0.20)}" fill="#9fc0e8" opacity="0.055" filter="url(#blurSoft)"/>
    </g>

    <!-- rim and face highlights -->
    <rect x="1.5" y="1.5" width="{f(w - 3)}" height="{f(h - 3)}" rx="{f(r - 1.5)}" fill="none" stroke="url(#gEdgeHi)" stroke-width="1.35"/>
    <rect x="{f(inner_x + 0.9)}" y="{f(inner_y + 0.9)}" width="{f(inner_w - 1.8)}" height="{f(inner_h - 1.8)}" rx="{f(inner_r - 0.9)}" fill="none" stroke="#000000" stroke-opacity="0.55" stroke-width="0.9"/>
    <rect x="{f(inner_x + 1.4)}" y="{f(inner_y + 1.4)}" width="{f(inner_w - 2.8)}" height="{f(inner_h - 2.8)}" rx="{f(inner_r - 1.4)}" fill="none" stroke="#ffffff" stroke-opacity="0.09" stroke-width="0.6"/>

    <!-- subtle machined seams above and below the faceplate -->
    <line x1="{f(inner_x + 6)}" y1="{f(inner_y + 3.2)}" x2="{f(inner_x + inner_w - 6)}" y2="{f(inner_y + 3.2)}" stroke="url(#gPanelLineHi)" stroke-width="0.55"/>
    <line x1="{f(inner_x + 6)}" y1="{f(inner_y + inner_h - 3.2)}" x2="{f(inner_x + inner_w - 6)}" y2="{f(inner_y + inner_h - 3.2)}" stroke="url(#gPanelLineHi)" stroke-width="0.55" opacity="0.65"/>

    {screws}
    {lenses}
  </g>
</svg>
"""


def active_svg(v: Variant, color: str, index: int, bloom: bool = False) -> str:
    c = COLORS[color]
    cx = v.cx
    cy = v.lens_ys[index]
    gl = v.glass
    bo = v.bezel
    pad = v.pad
    clip = f"clipLens-{color}"
    r_arc = gl * 0.70
    r_arc2 = gl * 0.78

    # Soft reflections on the lens and spill outside it.
    spill_y = cy + bo * 0.68
    bloom_extra = ""
    if bloom:
        bloom_extra = f'''
    <circle cx="{f(cx)}" cy="{f(cy)}" r="{f(v.halo * 1.18)}" fill="url(#halo-{color})" opacity="0.62" filter="url(#blurHalo)"/>
    <circle cx="{f(cx)}" cy="{f(cy)}" r="{f(bo * 1.45)}" fill="{c['halo']}" opacity="0.24" filter="url(#blurSoft)"/>
    <circle cx="{f(cx)}" cy="{f(cy)}" r="{f(gl + gl * 0.22)}" fill="none" stroke="{c['ring']}" stroke-opacity="0.52" stroke-width="{f(max(1.6, gl * 0.08))}" filter="url(#blurSoft)"/>
    <circle cx="{f(cx)}" cy="{f(cy)}" r="{f(gl * 0.42)}" fill="{c['core']}" opacity="0.32" filter="url(#blurSoft)"/>
    '''
    return f"""<svg xmlns="http://www.w3.org/2000/svg" width="{f(v.canvas_w * v.scale)}" height="{f(v.canvas_h * v.scale)}" viewBox="0 0 {f(v.canvas_w)} {f(v.canvas_h)}">
  <defs>
    {shared_defs(v)}
  </defs>

  <g transform="translate({f(pad)},{f(pad)})">
    <!-- ambient bloom halo -->
    <circle cx="{f(cx)}" cy="{f(cy)}" r="{f(v.halo)}" fill="url(#halo-{color})" filter="url(#blurHalo)"/>
    <circle cx="{f(cx)}" cy="{f(cy)}" r="{f(v.halo * 0.62)}" fill="url(#halo-{color})" opacity="0.55"/>
    {bloom_extra}

    <!-- light spilling onto the housing below the bezel -->
    <ellipse cx="{f(cx)}" cy="{f(spill_y)}" rx="{f(bo * 1.02)}" ry="{f(bo * 0.50)}" fill="url(#spill-{color})" filter="url(#blurSoft)"/>

    <!-- inner bezel reflects the lit lens -->
    <circle cx="{f(cx)}" cy="{f(cy)}" r="{f(gl + gl * 0.145)}" fill="none" stroke="{c['halo']}" stroke-opacity="0.36" stroke-width="{f(max(1.2, gl * 0.075))}" filter="url(#blurTiny)"/>
    <circle cx="{f(cx)}" cy="{f(cy)}" r="{f(bo - 1.5)}" fill="none" stroke="{c['ring']}" stroke-opacity="0.34" stroke-width="{f(max(0.8, gl * 0.045))}" filter="url(#blurArc)"/>

    <!-- glowing lens dome -->
    <circle cx="{f(cx)}" cy="{f(cy)}" r="{f(gl)}" fill="url(#lens-{color})"/>
    <circle cx="{f(cx)}" cy="{f(cy)}" r="{f(gl)}" fill="url(#lensVignette-{color})"/>

    <g clip-path="url(#{clip})">
      <!-- hot inner core glow -->
      <ellipse cx="{f(cx)}" cy="{f(cy - gl * 0.08)}" rx="{f(gl * 0.58)}" ry="{f(gl * 0.56)}" fill="{c['core']}" opacity="0.24" filter="url(#blurSoft)"/>
      <!-- recess shadow from the top lip, softened by the light -->
      <ellipse cx="{f(cx)}" cy="{f(cy - gl * 0.98)}" rx="{f(gl * 0.98)}" ry="{f(gl * 0.46)}" fill="#000000" opacity="0.34" filter="url(#blurSoft)"/>

      <!-- domed glass reflections -->
      <ellipse cx="{f(cx - gl * 0.24)}" cy="{f(cy - gl * 0.34)}" rx="{f(gl * 0.44)}" ry="{f(gl * 0.22)}" fill="#ffffff" opacity="0.20" filter="url(#blurSoft)" transform="rotate(-32 {f(cx - gl * 0.24)} {f(cy - gl * 0.34)})"/>
      <path d="{arc_path(cx, cy, r_arc, 198, 252)}" fill="none" stroke="#ffffff" stroke-opacity="0.72" stroke-width="{f(max(1.25, gl * 0.085))}" stroke-linecap="round" filter="url(#blurArc)"/>
      <path d="{arc_path(cx, cy, r_arc2, 282, 304)}" fill="none" stroke="#ffffff" stroke-opacity="0.46" stroke-width="{f(max(0.9, gl * 0.055))}" stroke-linecap="round" filter="url(#blurArc)"/>
      <ellipse cx="{f(cx - gl * 0.30)}" cy="{f(cy - gl * 0.46)}" rx="{f(gl * 0.085)}" ry="{f(gl * 0.06)}" fill="#ffffff" opacity="0.85" filter="url(#blurTiny)"/>

      <!-- soft reflected colour at the bottom of the glass -->
      <path d="{arc_path(cx, cy, gl * 0.84, 58, 118)}" fill="none" stroke="{c['core']}" stroke-opacity="0.20" stroke-width="{f(max(1.1, gl * 0.075))}" stroke-linecap="round" filter="url(#blurSoft)"/>
    </g>

    <circle cx="{f(cx)}" cy="{f(cy)}" r="{f(gl)}" fill="none" stroke="{c['ring']}" stroke-opacity="0.36" stroke-width="0.8"/>
  </g>
</svg>
"""


CARD_SPECS = {
    "card-tooltip": {"width": 268, "height": 150},
    "card-menu": {"width": 256, "height": 380},
}
CARD_PAD_X = 24
CARD_PAD_TOP = 22
CARD_PAD_BOTTOM = 26
CARD_RADIUS = 16


def card_svg(width: int, height: int) -> str:
    canvas_w = width + CARD_PAD_X * 2
    canvas_h = height + CARD_PAD_TOP + CARD_PAD_BOTTOM
    x, y = CARD_PAD_X, CARD_PAD_TOP
    return f"""<svg xmlns="http://www.w3.org/2000/svg" width="{canvas_w}" height="{canvas_h}" viewBox="0 0 {canvas_w} {canvas_h}">
  <defs>
    <filter id="shadowWide" x="-30%" y="-30%" width="160%" height="170%">
      <feGaussianBlur stdDeviation="7"/>
    </filter>
    <filter id="shadowTight" x="-20%" y="-20%" width="140%" height="150%">
      <feGaussianBlur stdDeviation="2.4"/>
    </filter>
    <linearGradient id="glass" x1="0.1" y1="0" x2="0.75" y2="1">
      <stop offset="0" stop-color="#1d2531" stop-opacity="0.965"/>
      <stop offset="0.42" stop-color="#121821" stop-opacity="0.972"/>
      <stop offset="1" stop-color="#0a0e14" stop-opacity="0.98"/>
    </linearGradient>
    <radialGradient id="topGlow" cx="0.22" cy="0" r="0.9">
      <stop offset="0" stop-color="#ffffff" stop-opacity="0.10"/>
      <stop offset="0.45" stop-color="#ffffff" stop-opacity="0.025"/>
      <stop offset="1" stop-color="#ffffff" stop-opacity="0"/>
    </radialGradient>
    <linearGradient id="border" x1="0" y1="0" x2="1" y2="1">
      <stop offset="0" stop-color="#ffffff" stop-opacity="0.30"/>
      <stop offset="0.32" stop-color="#ffffff" stop-opacity="0.10"/>
      <stop offset="0.66" stop-color="#ffffff" stop-opacity="0.055"/>
      <stop offset="1" stop-color="#dbe9ff" stop-opacity="0.16"/>
    </linearGradient>
    <linearGradient id="topLine" x1="0" y1="0" x2="1" y2="0">
      <stop offset="0" stop-color="#ffffff" stop-opacity="0"/>
      <stop offset="0.22" stop-color="#ffffff" stop-opacity="0.26"/>
      <stop offset="0.78" stop-color="#ffffff" stop-opacity="0.10"/>
      <stop offset="1" stop-color="#ffffff" stop-opacity="0"/>
    </linearGradient>
    <clipPath id="cardClip">
      <rect x="{x}" y="{y}" width="{width}" height="{height}" rx="{CARD_RADIUS}"/>
    </clipPath>
  </defs>

  <!-- soft floating shadow -->
  <rect x="{x + 1}" y="{y + 5}" width="{width - 2}" height="{height - 1}" rx="{CARD_RADIUS}" fill="#000000" opacity="0.55" filter="url(#shadowWide)"/>
  <rect x="{x}" y="{y + 2}" width="{width}" height="{height}" rx="{CARD_RADIUS}" fill="#000000" opacity="0.46" filter="url(#shadowTight)"/>

  <!-- dark glass panel -->
  <rect x="{x}" y="{y}" width="{width}" height="{height}" rx="{CARD_RADIUS}" fill="url(#glass)"/>
  <g clip-path="url(#cardClip)">
    <rect x="{x}" y="{y}" width="{width}" height="{height}" fill="url(#topGlow)"/>
    <rect x="{x + 14}" y="{y + 1}" width="{width - 28}" height="1" fill="url(#topLine)"/>
    <rect x="{x}" y="{y + height - 1}" width="{width}" height="1" fill="#000000" opacity="0.35"/>
  </g>
  <rect x="{x + 0.5}" y="{y + 0.5}" width="{width - 1}" height="{height - 1}" rx="{CARD_RADIUS - 0.5}" fill="none" stroke="url(#border)" stroke-width="1"/>
</svg>
"""


def render(svg: str, png: Path) -> None:
    png.parent.mkdir(parents=True, exist_ok=True)
    result = subprocess.run(
        ["rsvg-convert", "--format=png", "--output", str(png)],
        input=svg.encode("utf-8"),
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
    )
    if result.returncode != 0:
        raise RuntimeError(f"rsvg-convert failed for {png}: {result.stderr.decode('utf-8', 'replace')}")


def main() -> int:
    if shutil.which("rsvg-convert") is None:
        print("error: rsvg-convert is required (install librsvg)", file=sys.stderr)
        return 1
    for variant in VARIANTS:
        out_dir = ASSETS / variant.name
        src_dir = out_dir / "svg"
        src_dir.mkdir(parents=True, exist_ok=True)
        body = body_svg(variant)
        (src_dir / "body.svg").write_text(body, encoding="utf-8")
        render(body, out_dir / "body.png")
        for color, index in LENS_ORDER:
            svg = active_svg(variant, color, index)
            (src_dir / f"{color}.svg").write_text(svg, encoding="utf-8")
            render(svg, out_dir / f"{color}.png")
        bloom_svg = active_svg(variant, "green", 2, bloom=True)
        (src_dir / "green-bloom.svg").write_text(bloom_svg, encoding="utf-8")
        render(bloom_svg, out_dir / "green-bloom.png")
        print(f"generated {variant.name}: {variant.canvas_w:g}x{variant.canvas_h:g} logical @ {variant.scale}x")
    for name, spec in CARD_SPECS.items():
        svg = card_svg(spec["width"], spec["height"])
        src_dir = ASSETS / "svg"
        src_dir.mkdir(parents=True, exist_ok=True)
        (src_dir / f"{name}.svg").write_text(svg, encoding="utf-8")
        render(svg, ASSETS / f"{name}.png")
        print(f"generated {name}: {spec['width']}x{spec['height']} card")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
