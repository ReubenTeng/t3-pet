#!/usr/bin/env python3
"""Generate built-in pet art assets and preview sheets for T3 Pet.

Uses only the Python standard library (zlib + struct) and produces deterministic,
byte-for-byte identical output on every run.
"""

from __future__ import annotations

import json
import math
import struct
import zlib
from pathlib import Path
from typing import Dict, List, Optional, Sequence, Tuple

REPO_ROOT = Path(__file__).resolve().parents[2]
PETS_DIR = REPO_ROOT / "Sources" / "T3Pet" / "Resources" / "Pets"
DOCS_DIR = REPO_ROOT / "docs"

FRAME_W = 32
FRAME_H = 32

RGBA = Tuple[int, int, int, int]
Grid = List[List[str]]


# ---------------------------------------------------------------------------
# Pure-Python deterministic PNG writer (RGBA, 8-bit, filter 0)
# ---------------------------------------------------------------------------

def _png_chunk(chunk_type: bytes, data: bytes) -> bytes:
    crc = zlib.crc32(chunk_type + data) & 0xFFFFFFFF
    return struct.pack(">I", len(data)) + chunk_type + data + struct.pack(">I", crc)


def write_png(path: Path, width: int, height: int, rgba_rows: Sequence[bytearray]) -> None:
    assert len(rgba_rows) == height
    raw = bytearray()
    for row in rgba_rows:
        assert len(row) == width * 4
        raw.append(0)  # filter type 0 (None)
        raw.extend(row)

    ihdr = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
    idat = zlib.compress(bytes(raw), level=9)
    png = (
        b"\x89PNG\r\n\x1a\n"
        + _png_chunk(b"IHDR", ihdr)
        + _png_chunk(b"IDAT", idat)
        + _png_chunk(b"IEND", b"")
    )
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(png)


def hex_to_rgba(h: str, alpha: int = 255) -> RGBA:
    h = h.lstrip("#")
    return (int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16), alpha)


# ---------------------------------------------------------------------------
# Pixel grid helpers
# ---------------------------------------------------------------------------

def new_grid(w: int = FRAME_W, h: int = FRAME_H, fill: str = ".") -> Grid:
    return [[fill for _ in range(w)] for _ in range(h)]


def clone_grid(g: Grid) -> Grid:
    return [row[:] for row in g]


def put(g: Grid, x: int, y: int, ch: str) -> None:
    if 0 <= y < len(g) and 0 <= x < len(g[0]):
        g[y][x] = ch


def get(g: Grid, x: int, y: int) -> str:
    if 0 <= y < len(g) and 0 <= x < len(g[0]):
        return g[y][x]
    return "."


def stamp(g: Grid, ox: int, oy: int, lines: Sequence[str], skip: str = " ") -> None:
    """Stamp an ASCII pixel map onto grid g at (ox, oy). Spaces are ignored."""
    for dy, line in enumerate(lines):
        for dx, ch in enumerate(line):
            if ch != skip:
                put(g, ox + dx, oy + dy, ch)


def fill_ellipse(
    g: Grid,
    cx: float,
    cy: float,
    rx: float,
    ry: float,
    ch: str,
    y_min: int = 0,
    y_max: int = FRAME_H - 1,
) -> None:
    for y in range(max(0, y_min), min(FRAME_H, y_max + 1)):
        for x in range(FRAME_W):
            dx = (x + 0.5 - cx) / rx
            dy = (y + 0.5 - cy) / ry
            if dx * dx + dy * dy <= 1.0:
                g[y][x] = ch


def add_outline(g: Grid, outline_ch: str = "K", skip_chars: str = ".") -> Grid:
    """Add a crisp 1px 4-neighbor outline around all non-transparent pixels."""
    h = len(g)
    w = len(g[0])
    out = clone_grid(g)
    for y in range(h):
        for x in range(w):
            if g[y][x] in skip_chars:
                for nx, ny in ((x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)):
                    if 0 <= nx < w and 0 <= ny < h and g[ny][nx] not in skip_chars:
                        out[y][x] = outline_ch
                        break
    return out


def shift_grid(g: Grid, dx: int, dy: int) -> Grid:
    out = new_grid(len(g[0]), len(g))
    for y in range(len(g)):
        for x in range(len(g[0])):
            ch = g[y][x]
            if ch != ".":
                put(out, x + dx, y + dy, ch)
    return out


def composite(base: Grid, overlay: Grid) -> Grid:
    out = clone_grid(base)
    for y in range(len(overlay)):
        for x in range(len(overlay[0])):
            if overlay[y][x] != ".":
                out[y][x] = overlay[y][x]
    return out


def render_strip(frames: Sequence[Grid], palette: Dict[str, RGBA]) -> Tuple[int, int, List[bytearray]]:
    assert len(frames) > 0
    width = len(frames) * FRAME_W
    height = FRAME_H
    rows = [bytearray(width * 4) for _ in range(height)]
    for fi, frame in enumerate(frames):
        assert len(frame) == FRAME_H
        for y in range(FRAME_H):
            assert len(frame[y]) == FRAME_W
            row_buf = rows[y]
            for x in range(FRAME_W):
                ch = frame[y][x]
                if ch not in palette:
                    raise ValueError(f"Unknown palette key {ch!r} at frame {fi} ({x},{y})")
                r, g, b, a = palette[ch]
                idx = (fi * FRAME_W + x) * 4
                row_buf[idx] = r
                row_buf[idx + 1] = g
                row_buf[idx + 2] = b
                row_buf[idx + 3] = a
    return width, height, rows


# ---------------------------------------------------------------------------
# Shared floating pixel-art icons (1px outlined for light & dark desktops)
# ---------------------------------------------------------------------------

def draw_bang(g: Grid, x: int, y: int, fill: str = "Y") -> None:
    """Draw a crisp 4x7 outlined exclamation mark '!' with top-left at (x, y)."""
    art = [
        " KK ",
        f"K{fill}{fill}K",
        f"K{fill}{fill}K",
        f"K{fill}{fill}K",
        " KK ",
        f"K{fill}{fill}K",
        " KK ",
    ]
    stamp(g, x, y, art)


def draw_sparkle_big(g: Grid, cx: int, cy: int, fill: str = "Y", core: str = "W") -> None:
    """Draw a 5x5 outlined 4-point sparkle centered at (cx, cy)."""
    art = [
        "  K  ",
        f" K{fill}K ",
        f"K{fill}{core}{fill}K",
        f" K{fill}K ",
        "  K  ",
    ]
    stamp(g, cx - 2, cy - 2, art)


def draw_sparkle_small(g: Grid, cx: int, cy: int, fill: str = "S") -> None:
    """Draw a 3x3 outlined tiny sparkle centered at (cx, cy)."""
    art = [
        " K ",
        f"K{fill}K",
        " K ",
    ]
    stamp(g, cx - 1, cy - 1, art)


def draw_sweat_drop(g: Grid, x: int, y: int, fill: str = "S", hi: str = "W") -> None:
    """Draw a crisp outlined teardrop sweat drop (5x7) at (x, y)."""
    art = [
        "  K  ",
        f" K{fill}K ",
        f"K{hi}{fill}K ",
        f"K{hi}{fill}{fill}K",
        f"K{fill}{fill}{fill}K",
        f" K{fill}K ",
        "  K  ",
    ]
    stamp(g, x, y, art)


def draw_z_big(g: Grid, x: int, y: int, fill: str = "W") -> None:
    """Draw an outlined capital Z (6x6) at (x, y)."""
    z = new_grid(FRAME_W, FRAME_H)
    stamp(
        z,
        x,
        y,
        [
            f"{fill}{fill}{fill}{fill}",
            f"  {fill} ",
            f" {fill}  ",
            f"{fill}{fill}{fill}{fill}",
        ],
    )
    z = add_outline(z, "K")
    for yy in range(FRAME_H):
        for xx in range(FRAME_W):
            if z[yy][xx] != ".":
                g[yy][xx] = z[yy][xx]


def draw_z_small(g: Grid, x: int, y: int, fill: str = "S") -> None:
    """Draw an outlined small z (5x5) at (x, y)."""
    z = new_grid(FRAME_W, FRAME_H)
    stamp(
        z,
        x,
        y,
        [
            f"{fill}{fill}{fill}",
            f" {fill} ",
            f"{fill}{fill}{fill}",
        ],
    )
    z = add_outline(z, "K")
    for yy in range(FRAME_H):
        for xx in range(FRAME_W):
            if z[yy][xx] != ".":
                g[yy][xx] = z[yy][xx]


def draw_dizzy_halo(g: Grid, cx: int, cy: int, phase: int, c1: str = "Y", c2: str = "R") -> None:
    """Draw an outlined dizzy swirl/stars above head."""
    layer = new_grid(FRAME_W, FRAME_H)
    if phase == 0:
        stamp(
            layer,
            cx - 6,
            cy,
            [
                f"  {c1}{c1}    {c2}  ",
                f"{c1}    {c1}{c1}  {c2}{c2}",
                f"  {c2}{c2}   {c1}   ",
            ],
        )
    else:
        stamp(
            layer,
            cx - 6,
            cy,
            [
                f"  {c2}    {c1}{c1}  ",
                f"{c2}{c2}  {c1}{c1}    {c1}",
                f"   {c1}   {c2}{c2}  ",
            ],
        )
    layer = add_outline(layer, "K")
    for yy in range(FRAME_H):
        for xx in range(FRAME_W):
            if layer[yy][xx] != ".":
                g[yy][xx] = layer[yy][xx]


# ===========================================================================
# PET 1: BYTE — Original Pixel-Art Coding Cat (32x32, <= 12 colors)
# ===========================================================================

BYTE_PALETTE: Dict[str, RGBA] = {
    ".": (0, 0, 0, 0),
    "K": hex_to_rgba("#1C1826"),  # 1: crisp deep ink outline / pupils
    "O": hex_to_rgba("#F08C3E"),  # 2: warm tangerine tabby fur
    "D": hex_to_rgba("#C25A24"),  # 3: burnt sienna stripes & shadow
    "L": hex_to_rgba("#FFB86C"),  # 4: soft peach-gold fur highlight
    "W": hex_to_rgba("#FFF5E4"),  # 5: cream belly, paws, muzzle, glint
    "P": hex_to_rgba("#F58FA3"),  # 6: pink inner ears, nose, blush
    "E": hex_to_rgba("#38D9C0"),  # 7: bright cyan-teal eyes
    "B": hex_to_rgba("#4A5D8F"),  # 8: indigo collar & laptop chassis
    "S": hex_to_rgba("#7CE8FF"),  # 9: cyan glow / sweat / sparkle
    "Y": hex_to_rgba("#FFD24C"),  # 10: gold bell / sparkles / '!'
    "R": hex_to_rgba("#FF5C6C"),  # 11: coral alert / dizzy accent
}


def byte_head(
    eye_style: str = "open",
    ear_style: str = "up",
    mouth_style: str = "smile",
    blush: bool = False,
) -> Grid:
    """Build Byte's head centered around x=15..16, y=7..19 (unoutlined interior, then outlined)."""
    g = new_grid()

    # Main head silhouette (x=9..22, y=10..18, cheek tufts at x=8,23 on y=15..16)
    head_shape = [
        "  LLLLLLLLLL  ",  # y=10
        " LOOOOOODDOOL ",  # y=11 (tabby mark)
        " OOOOOOOOOOOO ",  # y=12
        " OOOOOOOOOOOO ",  # y=13
        " OOOOOOOOOOOO ",  # y=14
        "DOOOOOOOOOOOOD",  # y=15 (cheek tuft + stripe)
        "DOOOWWWWWWOOLD",  # y=16
        " OOWWWWWWWWOO ",  # y=17
        "  OOWWWWWWOO  ",  # y=18
    ]
    stamp(g, 8, 10, head_shape)

    # Forehead stripes
    put(g, 13, 10, "D")
    put(g, 15, 10, "D")
    put(g, 16, 10, "D")
    put(g, 18, 10, "D")
    put(g, 15, 11, "D")
    put(g, 16, 11, "D")

    # Ears
    if ear_style == "up":
        left_ear = [
            " O ",
            "OPO",
            "OPO",
            "OOO",
        ]
        right_ear = [
            " O ",
            "OPO",
            "OPO",
            "OOO",
        ]
        stamp(g, 9, 6, left_ear)
        stamp(g, 19, 6, right_ear)
    elif ear_style == "perk":
        stamp(g, 9, 5, [" O ", "OPO", "OPO", "OPO", "OOO"])
        stamp(g, 19, 5, [" O ", "OPO", "OPO", "OPO", "OOO"])
    elif ear_style == "droop":
        # Drooped sad ears folded out to sides
        stamp(g, 6, 10, ["  OO", " OOP", "OO  "])
        stamp(g, 21, 10, ["OO  ", "POO ", "  OO"])
    elif ear_style == "flat":
        # Nervous flattened ears
        stamp(g, 7, 9, ["  OOO", " OPOO"])
        stamp(g, 19, 9, ["OOO  ", "OOPO "])

    # Eyes (left x=11..12, right x=19..20, y=13..15)
    if eye_style == "open":
        stamp(g, 11, 13, ["WK", "KK", "EE"])
        stamp(g, 19, 13, ["WK", "KK", "EE"])
    elif eye_style == "wide":
        stamp(g, 11, 13, ["WK", "KE", "EE"])
        stamp(g, 19, 13, ["WK", "KE", "EE"])
    elif eye_style == "look_left":
        stamp(g, 10, 13, ["KW", "KK", "EE"])
        stamp(g, 18, 13, ["KW", "KK", "EE"])
    elif eye_style == "look_right":
        stamp(g, 12, 13, ["WK", "KK", "EE"])
        stamp(g, 20, 13, ["WK", "KK", "EE"])
    elif eye_style == "blink":
        stamp(g, 11, 14, ["KK"])
        stamp(g, 19, 14, ["KK"])
    elif eye_style == "happy":
        stamp(g, 11, 13, [" K ", "K K"])
        stamp(g, 18, 13, [" K ", "K K"])
    elif eye_style == "dizzy_a":
        stamp(g, 11, 13, ["KR", "RK", "KR"])
        stamp(g, 19, 13, ["RK", "KR", "RK"])
    elif eye_style == "dizzy_b":
        stamp(g, 11, 13, ["RK", "KR", "RK"])
        stamp(g, 19, 13, ["KR", "RK", "KR"])
    elif eye_style == "sleep":
        stamp(g, 11, 14, ["K ", " K"])
        stamp(g, 19, 14, [" K", "K "])

    # Nose & mouth
    put(g, 15, 16, "P")
    put(g, 16, 16, "P")
    if mouth_style == "smile":
        put(g, 14, 17, "K")
        put(g, 17, 17, "K")
    elif mouth_style == "open":
        put(g, 15, 17, "R")
        put(g, 16, 17, "R")
    elif mouth_style == "flat":
        put(g, 14, 17, "K")
        put(g, 15, 17, "K")
        put(g, 16, 17, "K")
        put(g, 17, 17, "K")
    elif mouth_style == "sad":
        put(g, 14, 18, "K")
        put(g, 15, 17, "K")
        put(g, 16, 17, "K")
        put(g, 17, 18, "K")
    elif mouth_style == "wavy":
        put(g, 14, 17, "K")
        put(g, 15, 18, "K")
        put(g, 16, 17, "K")
        put(g, 17, 18, "K")

    if blush:
        put(g, 10, 16, "P")
        put(g, 21, 16, "P")

    return g


def byte_body(
    pose: str = "sit",
    tail_phase: int = 0,
    wave_arm: Optional[str] = None,
) -> Grid:
    """Build Byte's body + collar + paws + tail (unoutlined interior)."""
    g = new_grid()

    if pose == "sit":
        body = [
            "  BBBBBBBB  ",  # y=19 collar
            " OOBBYYBBOO ",  # y=20 collar bell
            " OOWWWWWWOOL",  # y=21
            "DOOWWWWWWOOD",  # y=22
            " OOWWWWWWOOL",  # y=23
            "DOOWWWWWWOOD",  # y=24
            " OOWWWWWWOOL",  # y=25
            " OOWWWWWWOOL",  # y=26
            " OWWWOOOWWWO",  # y=27 paws
            "  WWW  WWW  ",  # y=28
        ]
        stamp(g, 10, 19, body)
        # Paw toe ticks
        put(g, 13, 28, "D")
        put(g, 18, 28, "D")
    elif pose == "crouch":
        body = [
            "  BBBBBBBB  ",  # y=20
            " OOBBYYBBOO ",  # y=21
            "DOOWWWWWWOOD",  # y=22
            " OOWWWWWWOOL",  # y=23
            "DOOWWWWWWOOD",  # y=24
            " OOWWWWWWOOL",  # y=25
            " OWWWOOOWWWO",  # y=26
            " OWWWOOOWWWO",  # y=27
            "  WWW  WWW  ",  # y=28
        ]
        stamp(g, 10, 20, body)
    elif pose == "jump":
        body = [
            "  BBBBBBBB  ",  # y=19
            "WOOBBYYBBOOW",  # y=20 raised arms!
            "WWOWWWWWOWWW",  # y=21
            "  OOWWWWOOL ",  # y=22
            "  DOOWWWOOD ",  # y=23
            "  OOWWWWOOL ",  # y=24
            "  OOWWWWOOL ",  # y=25
            "  WW    WW  ",  # y=26 dangling happy feet
            "  WW    WW  ",  # y=27
        ]
        stamp(g, 10, 19, body)
    elif pose == "jump_high":
        body = [
            "W BBBBBBBB W",  # y=19 paws super high!
            "WOOBBYYBBOOW",  # y=20
            " OOOWWWWOOO ",  # y=21
            "  OOWWWWOOL ",  # y=22
            "  DOOWWWOOD ",  # y=23
            "  OOWWWWOOL ",  # y=24
            "  WW    WW  ",  # y=25
            "  WW    WW  ",  # y=26
        ]
        stamp(g, 10, 19, body)

    # Optional waving paw (on viewer's left / cat's right), kept cleanly separated from cheek
    if wave_arm == "left":
        stamp(g, 4, 15, ["WW", "WW", "OO", " OO", "  OO"])
    elif wave_arm == "up":
        stamp(g, 5, 12, ["WW", "WW", "OO", "OO", " OO", "  OO"])
    elif wave_arm == "right":
        stamp(g, 6, 13, ["WW", "WW", "OO", "OO", " OO"])

    # Tail on right side (x=22..28)
    if tail_phase == 0:
        stamp(
            g,
            22,
            20,
            [
                "   WW ",
                "  OOW ",
                "  DOO ",
                "  OO  ",
                " DOO  ",
                "OO    ",
                "OO    ",
            ],
        )
    elif tail_phase == 1:
        stamp(
            g,
            22,
            19,
            [
                "    WW",
                "   OOW",
                "   DOO",
                "  OO  ",
                " DOO  ",
                "OO    ",
                "OO    ",
            ],
        )
    elif tail_phase == 2:
        stamp(
            g,
            22,
            21,
            [
                "  WW  ",
                " OOW  ",
                "  DOO ",
                "  OO  ",
                " DOO  ",
                "OO    ",
            ],
        )
    elif tail_phase == 3:
        # Excited upright tail
        stamp(
            g,
            22,
            18,
            [
                "   WW ",
                "  OOW ",
                "  DO  ",
                "  OO  ",
                "  DO  ",
                " OO   ",
                "OO    ",
            ],
        )

    return g


def build_byte_idle() -> List[Grid]:
    frames: List[Grid] = []
    # 4 frames: neutral -> inhale -> blink -> neutral-soft
    configs = [
        ("open", "up", "smile", False, 0, 0, 0),
        ("open", "up", "smile", False, 1, 0, -1),
        ("blink", "up", "smile", True, 2, 0, 0),
        ("open", "up", "smile", False, 1, 0, 0),
    ]
    for eye, ear, mouth, blush, tail, hdx, hdy in configs:
        body = byte_body("sit", tail_phase=tail)
        head = shift_grid(byte_head(eye, ear, mouth, blush), hdx, hdy)
        g = add_outline(composite(body, head), "K")
        # Add clean chin separation pixels so head reads over collar
        put(g, 12, 19 + hdy, "K")
        put(g, 19, 19 + hdy, "K")
        frames.append(g)
    return frames


def build_byte_running() -> List[Grid]:
    """6 frames: Byte eagerly typing on a tiny glowing laptop!"""
    frames: List[Grid] = []
    for f in range(6):
        # Cat sits slightly right (dx=+2) facing left toward tiny laptop (tail stays inside x<=30)
        head_dy = -1 if f in (1, 4) else 0
        eye = "look_left"
        body = shift_grid(byte_body("sit", tail_phase=3 if f % 2 == 0 else 0), 2, 0)
        head = shift_grid(byte_head(eye, "up", "smile", False), 2, head_dy)
        cat = composite(body, head)

        # Typing paws reaching left toward laptop keyboard
        if f % 2 == 0:
            stamp(cat, 9, 23, ["WW", "OO"])
            stamp(cat, 11, 25, ["WW", "OO"])
        else:
            stamp(cat, 9, 25, ["WW", "OO"])
            stamp(cat, 11, 23, ["WW", "OO"])

        cat = add_outline(cat, "K")

        # Tiny laptop on the left (cols 1..13, rows 20..28)
        lap = new_grid()
        c1 = "W" if f % 3 == 0 else "Y"
        c2 = "Y" if f % 2 == 0 else "W"
        screen = [
            "BBB     ",     # y=20
            "BSSSB   ",     # y=21
            f"BS{c1}{c1}SB  ",  # y=22
            f" BS{c2}SSB ",  # y=23
            f" BSS{c1}SB ",  # y=24
            "  BSSSB ",     # y=25
            "  BBBBBBBBB",  # y=26 keyboard deck
            "   BBBBBBBB",  # y=27
            "   DDDDDDDD",  # y=28 base shadow
        ]
        stamp(lap, 1, 20, screen)
        put(lap, 6 + (f % 3), 26, "S")
        put(lap, 9 - (f % 2), 26, "W")
        lap = add_outline(lap, "K")

        frame = composite(cat, lap)

        # Tiny floating code sparks above laptop screen
        spark_y = 14 + (f % 3)
        if f in (0, 2, 4):
            draw_sparkle_small(frame, 5 + (f % 2), spark_y, "S")
        else:
            draw_sparkle_small(frame, 7 - (f % 2), spark_y - 1, "Y")

        frames.append(frame)
    return frames


def build_byte_needs_input() -> List[Grid]:
    """4 frames: Byte waves a paw eagerly with '!' bobbing above head."""
    frames: List[Grid] = []
    waves = ["left", "up", "right", "up"]
    bang_ys = [0, 1, 0, 1]
    for f in range(4):
        body = shift_grid(byte_body("sit", tail_phase=3 if f % 2 == 0 else 0, wave_arm=waves[f]), 2, 1)
        head = shift_grid(byte_head("wide", "up", "open" if f % 2 == 0 else "smile", True), 2, 1)
        g = add_outline(composite(body, head), "K")
        # Clean outline separation between waving arm and cheek
        for sy in range(15, 20):
            if get(g, 9, sy) in ("O", "W", "D"):
                put(g, 9, sy, "K")
        draw_bang(g, 16, bang_ys[f], "Y")
        frames.append(g)
    return frames


def build_byte_ready() -> List[Grid]:
    """6 frames: Happy celebratory jump with twinkling sparkles!"""
    frames: List[Grid] = []
    # (pose, y_shift, eye, ear, mouth, tail)
    steps = [
        ("crouch", 0, "happy", "up", "smile", 2),
        ("jump", -2, "happy", "perk", "open", 3),
        ("jump_high", -4, "happy", "perk", "open", 3),
        ("jump_high", -3, "happy", "perk", "open", 1),
        ("jump", -1, "happy", "up", "smile", 0),
        ("sit", 0, "happy", "up", "smile", 1),
    ]
    for f, (pose, dy, eye, ear, mouth, tail) in enumerate(steps):
        body = shift_grid(byte_body(pose, tail_phase=tail), 0, dy)
        head_dy = dy + (1 if pose == "crouch" else 0)
        head = shift_grid(byte_head(eye, ear, mouth, True), 0, head_dy)
        g = add_outline(composite(body, head), "K")

        # Sparkles!
        if f == 1:
            draw_sparkle_small(g, 5, 11, "Y")
            draw_sparkle_small(g, 26, 9, "S")
        elif f == 2:
            draw_sparkle_big(g, 5, 7, "Y", "W")
            draw_sparkle_big(g, 26, 6, "S", "W")
            draw_sparkle_small(g, 15, 2, "Y")
        elif f == 3:
            draw_sparkle_small(g, 5, 6, "S")
            draw_sparkle_big(g, 26, 8, "Y", "W")
            draw_sparkle_big(g, 4, 15, "S", "W")
        elif f == 4:
            draw_sparkle_small(g, 6, 9, "Y")
            draw_sparkle_small(g, 25, 12, "S")
        elif f == 5:
            draw_sparkle_small(g, 25, 8, "Y")

        frames.append(g)
    return frames


def build_byte_blocked() -> List[Grid]:
    """2 frames: Sad/dizzy Byte with drooped ears and alternating dizzy swirl."""
    frames: List[Grid] = []
    for f in range(2):
        dx = -1 if f == 0 else 1
        body = byte_body("crouch", tail_phase=2)
        head = shift_grid(
            byte_head("dizzy_a" if f == 0 else "dizzy_b", "droop", "sad", False),
            dx,
            1,
        )
        g = add_outline(composite(body, head), "K")
        draw_dizzy_halo(g, 15 + dx, 4, f, "Y", "R")
        frames.append(g)
    return frames


def build_byte_warning() -> List[Grid]:
    """2 frames: Worried Byte with flattened ears and a sliding cyan sweat drop."""
    frames: List[Grid] = []
    for f in range(2):
        body = byte_body("sit", tail_phase=2 if f == 0 else 0)
        head = byte_head("look_right" if f == 0 else "wide", "flat", "wavy", False)
        g = add_outline(composite(body, head), "K")
        # Sweat drop on upper-right side of head sliding down 2px
        draw_sweat_drop(g, 24, 7 + f * 2, "S", "W")
        # Subtle gold caution glint on upper-left
        draw_sparkle_small(g, 5, 8 + f, "Y")
        frames.append(g)
    return frames


def build_byte_sleeping() -> List[Grid]:
    """2 frames: Curled-up cozy loaf cat with slow breathing and drifting zZz."""
    frames: List[Grid] = []
    for f in range(2):
        g = new_grid()
        dy = -1 if f == 1 else 0  # subtle 1px breathing rise on back

        # Curled loaf body (cols 5..24, rows 19..28)
        loaf = [
            "    LLLLLLLLLL    ",  # y=19
            "  LLOOOOOOOOOOLL  ",  # y=20
            " LOOODDOOOODDOOOL ",  # y=21 tabby stripes
            " OOOODDOOOODDOOOO ",  # y=22
            " OOOOOOOOOOOOOOOO ",  # y=23
            " OOOOOOOOOOOWWWOO ",  # y=24 tucked tail/paws
            " OOOOWWWWWWWWWWOO ",  # y=25
            "  OOWWWWWWWWWWWOO ",  # y=26
            "   WWWWWWWWWWWW   ",  # y=27
        ]
        stamp(g, 5, 20 + dy, loaf)

        # Curled sleeping head resting on left-front (cols 6..18, rows 17..25)
        shead = [
            "  O     O  ",  # y=17 tiny ears
            " OPO   OPO ",  # y=18
            " LOOOOOOOL ",  # y=19
            " OODDOODDO ",  # y=20
            " OOOOOOOOO ",  # y=21
            " OOKKOOKKO ",  # y=22 closed eyes
            " OOWWPPWWO ",  # y=23 nose + muzzle
            "  OOWWWWOO ",  # y=24
        ]
        stamp(g, 5, 17, shead)
        # Blush
        put(g, 6, 23, "P")
        put(g, 14, 23, "P")

        # Keep ground flat at y=28
        for x in range(8, 22):
            put(g, x, 28, "W" if 9 <= x <= 20 else "O")

        g = add_outline(g, "K")

        # Floating Zzz on upper right
        if f == 0:
            draw_z_small(g, 19, 11, "S")
            draw_z_big(g, 24, 5, "W")
        else:
            draw_z_small(g, 20, 9, "S")
            draw_z_big(g, 25, 3, "W")

        frames.append(g)
    return frames


# ===========================================================================
# PET 2: BLOB — Original Pixel-Art Jelly Slime (32x32, <= 12 colors)
# ===========================================================================

BLOB_PALETTE: Dict[str, RGBA] = {
    ".": (0, 0, 0, 0),
    "K": hex_to_rgba("#181C30"),  # 1: crisp deep midnight navy outline
    "M": hex_to_rgba("#48B8F0"),  # 2: main cerulean-aqua slime
    "D": hex_to_rgba("#2474BC"),  # 3: cobalt lower jelly shade
    "H": hex_to_rgba("#8CE2FF"),  # 4: icy sky top highlight
    "W": hex_to_rgba("#F4FBFF"),  # 5: glossy specular shine / glint / Zzz
    "C": hex_to_rgba("#5CF0D2"),  # 6: glowing mint-teal inner gel core
    "P": hex_to_rgba("#FF88AA"),  # 7: rosy blush / happy mouth
    "Y": hex_to_rgba("#FFD24C"),  # 8: gold sparkles / '!'
    "R": hex_to_rgba("#FF5C6C"),  # 9: coral dizzy accent
    "G": hex_to_rgba("#3D4663"),  # 10: subtle dark shade / motion accent
}


def make_slime_body(
    cx: float,
    bottom_y: int,
    rx: float,
    ry: float,
    tilt: float = 0.0,
    eye_style: str = "open",
    mouth_style: str = "smile",
    blush: bool = True,
    eye_dx: int = 0,
    eye_dy: int = 0,
    arm: Optional[str] = None,
) -> Grid:
    """Draw an original glossy jelly slime with squash-and-stretch geometry."""
    g = new_grid()
    cy = bottom_y - ry * 0.48

    # Pass 1: fill silhouette (flattened slightly at the bottom like real jelly!)
    for y in range(2, FRAME_H - 1):
        for x in range(1, FRAME_W - 1):
            if y > bottom_y:
                continue
            # Tilt shifts top rows horizontally
            norm_h = max(0.0, (bottom_y - y) / max(1.0, ry * 1.48))
            local_cx = cx + tilt * norm_h
            dx = (x + 0.5 - local_cx) / rx
            if y >= cy:
                # Wider stable base
                dy = (y + 0.5 - cy) / (ry * 0.58)
            else:
                # Smooth dome top
                dy = (y + 0.5 - cy) / (ry * 0.98)
            # Slight superellipse softness at bottom
            dist = (abs(dx) ** 2.1) + (abs(dy) ** 2.0)
            if dist <= 1.0:
                g[y][x] = "M"

    # Optional pseudopod waving arm (before shading/outline)
    if arm == "left":
        stamp(g, int(cx - rx) - 3, bottom_y - int(ry) - 1, ["HH ", "MMM", " MM", "  M"])
    elif arm == "up":
        stamp(g, int(cx - rx) - 2, bottom_y - int(ry) - 4, ["HH", "MM", "MM", " MM", "  M"])
    elif arm == "right":
        stamp(g, int(cx - rx) - 1, bottom_y - int(ry) - 3, ["HH", "MM", "MM", "MM"])

    # Pass 2: inner jelly shading (bottom shadow D, inner core C, top highlight H)
    for y in range(2, FRAME_H - 1):
        for x in range(1, FRAME_W - 1):
            if g[y][x] != "M":
                continue
            # Top edge highlight
            if get(g, x, y - 1) == "." or get(g, x, y - 2) == ".":
                if y < cy + 1:
                    g[y][x] = "H"
            # Bottom shadow band
            if y >= bottom_y - 2:
                g[y][x] = "D"
            elif y >= bottom_y - 3 and (get(g, x - 1, y) == "." or get(g, x + 1, y) == "."):
                g[y][x] = "D"

    # Inner glowing mint core near lower center
    core_cy = bottom_y - max(3.5, ry * 0.38)
    for y in range(2, FRAME_H - 1):
        for x in range(1, FRAME_W - 1):
            if g[y][x] == "M":
                dx = (x + 0.5 - cx) / max(2.0, rx * 0.45)
                dy = (y + 0.5 - core_cy) / max(1.5, ry * 0.28)
                if dx * dx + dy * dy <= 1.0:
                    g[y][x] = "C"

    # Specular gloss crescent on upper-left
    gx = int(round(cx - rx * 0.48 + tilt * 0.65))
    gy = int(round(bottom_y - ry * 1.15))
    for ox, oy in ((0, 0), (1, -1), (2, -1), (0, 1)):
        if get(g, gx + ox, gy + oy) in ("M", "H", "C"):
            put(g, gx + ox, gy + oy, "W")
    if get(g, gx - 1, gy + 3) in ("M", "H", "C"):
        put(g, gx - 1, gy + 3, "W")

    # Face placement
    fx = int(round(cx + tilt * 0.3)) + eye_dx
    fy = int(round(bottom_y - ry * 0.62)) + eye_dy
    ex_l = fx - 4
    ex_r = fx + 3

    if eye_style == "open":
        stamp(g, ex_l, fy, ["WK", "KK"])
        stamp(g, ex_r, fy, ["WK", "KK"])
    elif eye_style == "profile":
        stamp(g, fx + 1, fy - 1, ["WK", "KK", " K"])
        stamp(g, fx - 2, fy + 1, ["PP"])
    elif eye_style == "wide":
        stamp(g, ex_l, fy - 1, ["WK", "KK", "KK"])
        stamp(g, ex_r, fy - 1, ["WK", "KK", "KK"])
    elif eye_style == "focused":
        stamp(g, ex_l, fy, ["KK", "WK"])
        stamp(g, ex_r, fy, ["KK", "WK"])
    elif eye_style == "blink":
        stamp(g, ex_l, fy + 1, ["KK"])
        stamp(g, ex_r, fy + 1, ["KK"])
    elif eye_style == "happy":
        stamp(g, ex_l, fy, [" K ", "K K"])
        stamp(g, ex_r - 1, fy, [" K ", "K K"])
    elif eye_style == "dizzy_a":
        stamp(g, ex_l, fy, ["KR", "RK"])
        stamp(g, ex_r, fy, ["RK", "KR"])
    elif eye_style == "dizzy_b":
        stamp(g, ex_l, fy, ["RK", "KR"])
        stamp(g, ex_r, fy, ["KR", "RK"])
    elif eye_style == "sleep":
        stamp(g, ex_l, fy + 1, ["KK"])
        stamp(g, ex_r, fy + 1, ["KK"])

    # Blush
    if blush:
        put(g, ex_l - 2, fy + 2, "P")
        put(g, ex_l - 1, fy + 2, "P")
        put(g, ex_r + 2, fy + 2, "P")
        put(g, ex_r + 3, fy + 2, "P")

    # Mouth
    if mouth_style == "smile":
        put(g, fx - 1, fy + 2, "K")
        put(g, fx, fy + 3, "K")
        put(g, fx + 1, fy + 2, "K")
    elif mouth_style == "open":
        stamp(g, fx - 1, fy + 2, ["KPK", " P "])
    elif mouth_style == "tiny":
        put(g, fx, fy + 2, "K")
    elif mouth_style == "sad":
        put(g, fx - 1, fy + 3, "K")
        put(g, fx, fy + 2, "K")
        put(g, fx + 1, fy + 3, "K")
    elif mouth_style == "wavy":
        put(g, fx - 1, fy + 2, "K")
        put(g, fx, fy + 3, "K")
        put(g, fx + 1, fy + 2, "K")
        put(g, fx + 2, fy + 3, "K")

    return add_outline(g, "K")


def build_blob_idle() -> List[Grid]:
    """4 frames: gentle squash-and-stretch breathing + blink."""
    return [
        make_slime_body(16.0, 28, rx=9.6, ry=10.5, eye_style="open", mouth_style="smile"),
        make_slime_body(16.0, 28, rx=8.8, ry=11.8, eye_style="open", mouth_style="smile"),
        make_slime_body(16.0, 28, rx=10.5, ry=9.4, eye_style="blink", mouth_style="smile"),
        make_slime_body(16.0, 28, rx=9.4, ry=10.8, eye_style="open", mouth_style="smile"),
    ]


def build_blob_running() -> List[Grid]:
    """6 frames: energetic squash-and-stretch elastic hop with motion droplets."""
    frames: List[Grid] = []
    # (cx, bottom_y, rx, ry, tilt, eye, mouth, droplet_pos)
    steps = [
        (16.0, 28, 11.2, 8.2, 1.5, "focused", "tiny", None),
        (17.0, 26, 8.2, 12.2, 2.5, "focused", "open", (5, 25)),
        (17.5, 23, 8.8, 9.6, 1.0, "wide", "open", (4, 22)),
        (16.5, 26, 8.4, 11.6, -1.0, "focused", "tiny", (6, 19)),
        (15.5, 28, 12.0, 7.6, -1.5, "happy", "smile", (26, 18)),
        (15.5, 28, 8.8, 11.4, -0.5, "open", "smile", None),
    ]
    for f, (cx, by, rx, ry, tilt, eye, mouth, drop) in enumerate(steps):
        g = make_slime_body(cx, by, rx, ry, tilt=tilt, eye_style=eye, mouth_style=mouth, eye_dx=1)
        if drop is not None:
            dx, dy = drop
            d = new_grid()
            stamp(d, dx, dy, ["HM", "MM"])
            d = add_outline(d, "K")
            g = composite(g, d)
        # Clean spaced speed droplets when airborne
        if f in (1, 2):
            s = new_grid()
            stamp(s, 3, 14 + f, ["HH"])
            s = add_outline(s, "K")
            g = composite(g, s)
        frames.append(g)
    return frames


def build_blob_needs_input() -> List[Grid]:
    """4 frames: tall bouncing slime waving a pseudopod arm + '!' above head."""
    frames: List[Grid] = []
    arms = ["left", "up", "right", "up"]
    rys = [11.2, 12.2, 11.0, 12.0]
    rxs = [9.2, 8.6, 9.4, 8.8]
    bang_ys = [1, 0, 1, 0]
    for f in range(4):
        g = make_slime_body(
            17.0,
            28,
            rx=rxs[f],
            ry=rys[f],
            eye_style="wide",
            mouth_style="open" if f % 2 == 0 else "smile",
            arm=arms[f],
        )
        draw_bang(g, 15, bang_ys[f], "Y")
        frames.append(g)
    return frames


def build_blob_ready() -> List[Grid]:
    """6 frames: celebratory springy jump with sparkles!"""
    frames: List[Grid] = []
    steps = [
        (28, 11.6, 7.8, "happy", "smile"),
        (25, 8.0, 12.2, "happy", "open"),
        (22, 9.0, 10.2, "happy", "open"),
        (23, 9.4, 9.8, "happy", "open"),
        (26, 8.2, 11.8, "happy", "smile"),
        (28, 11.0, 8.4, "happy", "smile"),
    ]
    for f, (by, rx, ry, eye, mouth) in enumerate(steps):
        g = make_slime_body(16.0, by, rx=rx, ry=ry, eye_style=eye, mouth_style=mouth)
        if f == 1:
            draw_sparkle_small(g, 5, 12, "Y")
            draw_sparkle_small(g, 26, 10, "C")
        elif f == 2:
            draw_sparkle_big(g, 5, 7, "Y", "W")
            draw_sparkle_big(g, 26, 6, "C", "W")
            draw_sparkle_small(g, 16, 2, "Y")
        elif f == 3:
            draw_sparkle_big(g, 26, 9, "Y", "W")
            draw_sparkle_small(g, 5, 6, "C")
            draw_sparkle_big(g, 4, 15, "C", "W")
        elif f == 4:
            draw_sparkle_small(g, 6, 10, "Y")
            draw_sparkle_small(g, 25, 13, "C")
        elif f == 5:
            draw_sparkle_small(g, 25, 9, "Y")
        frames.append(g)
    return frames


def build_blob_blocked() -> List[Grid]:
    """2 frames: slumped dizzy slime with alternating swirl halo."""
    frames: List[Grid] = []
    for f in range(2):
        tilt = -1.5 if f == 0 else 1.5
        g = make_slime_body(
            16.0,
            28,
            rx=11.4,
            ry=8.4,
            tilt=tilt,
            eye_style="dizzy_a" if f == 0 else "dizzy_b",
            mouth_style="sad",
            blush=False,
        )
        draw_dizzy_halo(g, 16 + (0 if f == 0 else 1), 6, f, "Y", "R")
        frames.append(g)
    return frames


def build_blob_warning() -> List[Grid]:
    """2 frames: nervous jittering slime with a big sliding sweat drop."""
    frames: List[Grid] = []
    for f in range(2):
        cx = 15.0 if f == 0 else 16.0
        g = make_slime_body(
            cx,
            28,
            rx=9.2,
            ry=10.6 if f == 0 else 10.0,
            eye_style="wide",
            mouth_style="wavy",
            blush=False,
            eye_dx=1,
        )
        draw_sweat_drop(g, 24, 9 + f * 2, "H", "W")
        draw_sparkle_small(g, 5, 10 + f, "Y")
        frames.append(g)
    return frames


def build_blob_sleeping() -> List[Grid]:
    """2 frames: melted cozy jelly puddle with slow breathing and drifting zZz."""
    frames: List[Grid] = []
    for f in range(2):
        ry = 7.4 if f == 0 else 8.2
        rx = 12.2 if f == 0 else 11.8
        g = make_slime_body(
            14.5,
            28,
            rx=rx,
            ry=ry,
            eye_style="sleep",
            mouth_style="tiny",
            blush=True,
            eye_dy=0,
        )
        if f == 0:
            draw_z_small(g, 20, 12, "C")
            draw_z_big(g, 25, 6, "W")
        else:
            draw_z_small(g, 21, 10, "C")
            draw_z_big(g, 26, 4, "W")
        frames.append(g)
    return frames


# ===========================================================================
# PET 3: TEE — Original Terminal ASCII Creature (7 lines x 14 cols per frame)
# ===========================================================================

TEE_WIDTH = 14
TEE_HEIGHT = 7


def norm_ascii_frame(lines: Sequence[str]) -> List[str]:
    assert len(lines) == TEE_HEIGHT, f"Expected {TEE_HEIGHT} lines, got {len(lines)}"
    out: List[str] = []
    for line in lines:
        assert "\t" not in line, f"Tab found in ASCII frame: {line!r}"
        assert len(line) <= TEE_WIDTH, f"Line exceeds {TEE_WIDTH} cols ({len(line)}): {line!r}"
        out.append(line.ljust(TEE_WIDTH))
    return out


TEE_STATES: Dict[str, List[List[str]]] = {
    "idle": [
        norm_ascii_frame([
            "              ",
            "     _||_     ",
            "   .------.   ",
            "  /| o  o |\\  ",
            "   |  __  |   ",
            "   '------'   ",
            "    _|  |_    ",
        ]),
        norm_ascii_frame([
            "              ",
            "     .||.     ",
            "   .------.   ",
            "  (| o  o |)  ",
            "   |  --  |   ",
            "   '------'   ",
            "    _|  |_    ",
        ]),
        norm_ascii_frame([
            "              ",
            "     _||_     ",
            "   .------.   ",
            "  /| -  - |\\  ",
            "   |  __  |   ",
            "   '------'   ",
            "    _|  |_    ",
        ]),
        norm_ascii_frame([
            "              ",
            "     .||.     ",
            "   .------.   ",
            "  (| o  o |)  ",
            "   |  __  |   ",
            "   '------'   ",
            "    _|  |_    ",
        ]),
    ],
    "running": [
        norm_ascii_frame([
            "      *       ",
            "     _||_     ",
            "   .------.   ",
            "  /| >  > |\\  ",
            "   |-[..]-|   ",
            "   '[#===]'   ",
            "    _|  |_    ",
        ]),
        norm_ascii_frame([
            "       +      ",
            "     .||.     ",
            "   .------.   ",
            "  (| o  > |)  ",
            "   |-[::]-|   ",
            "   '[=#==]'   ",
            "    _|  |_    ",
        ]),
        norm_ascii_frame([
            "     +        ",
            "     _||_     ",
            "   .------.   ",
            "  /| >  o |\\  ",
            "   |-[..]-|   ",
            "   '[==#=]'   ",
            "    _|  |_    ",
        ]),
        norm_ascii_frame([
            "        *     ",
            "     .||.     ",
            "   .------.   ",
            "  (| >  > |)  ",
            "   |-[::]-|   ",
            "   '[===#]'   ",
            "    _|  |_    ",
        ]),
        norm_ascii_frame([
            "     *        ",
            "     _||_     ",
            "   .------.   ",
            "  /| o  o |\\  ",
            "   |-[..]-|   ",
            "   '[==#=]'   ",
            "    _|  |_    ",
        ]),
        norm_ascii_frame([
            "       *      ",
            "     .||.     ",
            "   .------.   ",
            "  (| >  > |)  ",
            "   |-[::]-|   ",
            "   '[=#==]'   ",
            "    _|  |_    ",
        ]),
    ],
    "needs_input": [
        norm_ascii_frame([
            "     ( ! )    ",
            "              ",
            "   .------.   ",
            " \\ | O  O |   ",
            "  \\|  __  |\\  ",
            "   '------'   ",
            "    _|  |_    ",
        ]),
        norm_ascii_frame([
            "      ! !     ",
            "   .------.   ",
            " \\ | O  O | / ",
            "  \\|  oo  |/  ",
            "   '------'   ",
            "    /|  |\\    ",
            "              ",
        ]),
        norm_ascii_frame([
            "     ( ! )    ",
            "              ",
            "   .------.   ",
            "   | O  O | / ",
            "  /|  __  |/  ",
            "   '------'   ",
            "    _|  |_    ",
        ]),
        norm_ascii_frame([
            "      ! !     ",
            "   .------.   ",
            " \\ | O  O | / ",
            "  \\|  oo  |/  ",
            "   '------'   ",
            "    /|  |\\    ",
            "              ",
        ]),
    ],
    "ready": [
        norm_ascii_frame([
            "              ",
            "     _||_     ",
            "   .------.   ",
            "  (| ^  ^ |)  ",
            "   |  vv  |   ",
            "   '------'   ",
            "    _|  |_    ",
        ]),
        norm_ascii_frame([
            "  *  _||_  +  ",
            "   .------.   ",
            " \\ | ^  ^ | / ",
            "  \\|  ww  |/  ",
            "   '------'   ",
            "    /|  |\\    ",
            "              ",
        ]),
        norm_ascii_frame([
            " + .------. * ",
            " \\ | ^  ^ | / ",
            "  \\|  vv  |/  ",
            " * '------' + ",
            "    /    \\    ",
            "              ",
            "              ",
        ]),
        norm_ascii_frame([
            " * .------. + ",
            " \\ | ^  ^ | / ",
            "  \\|  ww  |/  ",
            " + '------' * ",
            "    /|  |\\    ",
            "              ",
            "              ",
        ]),
        norm_ascii_frame([
            "  +  _||_  *  ",
            "   .------.   ",
            " \\ | ^  ^ | / ",
            "  \\|  vv  |/  ",
            "   '------'   ",
            "    _|  |_    ",
            "              ",
        ]),
        norm_ascii_frame([
            "           *  ",
            "     _||_     ",
            "   .------.   ",
            "  (| ^  ^ |)  ",
            "   |  __  |   ",
            "   '------'   ",
            "    _|  |_    ",
        ]),
    ],
    "blocked": [
        norm_ascii_frame([
            "    ~ @ ~     ",
            "     _||_     ",
            "   .------.   ",
            "  /| @  @ |\\  ",
            "   |  ~~  |   ",
            "   '------'   ",
            "    _|  |_    ",
        ]),
        norm_ascii_frame([
            "    @ ~ @     ",
            "     .||.     ",
            "   .------.   ",
            "  /| x  x |\\  ",
            "   |  ..  |   ",
            "   '------'   ",
            "    _|  |_    ",
        ]),
    ],
    "warning": [
        norm_ascii_frame([
            "              ",
            "     _||_  o  ",
            "   .------.   ",
            "  (|  o  o|)  ",
            "   |  ~~  |   ",
            "   '------'   ",
            "    _|  |_    ",
        ]),
        norm_ascii_frame([
            "              ",
            "     _||_  '  ",
            "   .------.o  ",
            "  (|  O  O|)  ",
            "   |  ~~  |   ",
            "   '------'   ",
            "    _|  |_    ",
        ]),
    ],
    "sleeping": [
        norm_ascii_frame([
            "          z   ",
            "              ",
            "     _||_     ",
            "   .------.   ",
            "  (| -  - |)  ",
            "   |  ..  |   ",
            "   '------'   ",
        ]),
        norm_ascii_frame([
            "          zZ  ",
            "         z    ",
            "     .||.     ",
            "   .------.   ",
            "  (| -  - |)  ",
            "   |  oo  |   ",
            "   '------'   ",
        ]),
    ],
}


# ---------------------------------------------------------------------------
# Minimal crisp 5x7 bitmap font for preview labels & rendering Tee on PNG
# ---------------------------------------------------------------------------

FONT_5X7: Dict[str, List[str]] = {
    " ": [".....", ".....", ".....", ".....", ".....", ".....", "....."],
    "!": ["..#..", "..#..", "..#..", "..#..", "..#..", ".....", "..#.."],
    "#": [".#.#.", ".#.#.", "#####", ".#.#.", "#####", ".#.#.", ".#.#."],
    "'": ["..#..", "..#..", ".#...", ".....", ".....", ".....", "....."],
    "(": ["...#.", "..#..", ".#...", ".#...", ".#...", "..#..", "...#."],
    ")": [".#...", "..#..", "...#.", "...#.", "...#.", "..#..", ".#..."],
    "*": [".....", "..#..", "#.#.#", ".###.", "#.#.#", "..#..", "....."],
    "+": [".....", "..#..", "..#..", "#####", "..#..", "..#..", "....."],
    ",": [".....", ".....", ".....", ".....", "..#..", "..#..", ".#..."],
    "-": [".....", ".....", ".....", "#####", ".....", ".....", "....."],
    ".": [".....", ".....", ".....", ".....", ".....", "..#..", "..#.."],
    "/": ["....#", "...#.", "...#.", "..#..", ".#...", ".#...", "#...."],
    "0": [".###.", "#..##", "#.#.#", "#.#.#", "##..#", "#...#", ".###."],
    "1": ["..#..", ".##..", "..#..", "..#..", "..#..", "..#..", ".###."],
    "2": [".###.", "#...#", "....#", "..##.", ".#...", "#....", "#####"],
    "3": [".###.", "#...#", "....#", "..##.", "....#", "#...#", ".###."],
    "4": ["...#.", "..##.", ".#.#.", "#..#.", "#####", "...#.", "...#."],
    "5": ["#####", "#....", "####.", "....#", "....#", "#...#", ".###."],
    "6": [".###.", "#....", "####.", "#...#", "#...#", "#...#", ".###."],
    "7": ["#####", "....#", "...#.", "..#..", ".#...", ".#...", ".#..."],
    "8": [".###.", "#...#", "#...#", ".###.", "#...#", "#...#", ".###."],
    "9": [".###.", "#...#", "#...#", ".####", "....#", "...#.", ".##.."],
    ":": [".....", "..#..", "..#..", ".....", "..#..", "..#..", "....."],
    "<": ["...#.", "..#..", ".#...", "#....", ".#...", "..#..", "...#."],
    "=": [".....", ".....", "#####", ".....", "#####", ".....", "....."],
    ">": [".#...", "..#..", "...#.", "....#", "...#.", "..#..", ".#..."],
    "@": [".###.", "#...#", "#.###", "#.#.#", "#.###", "#....", ".###."],
    "A": [".###.", "#...#", "#...#", "#####", "#...#", "#...#", "#...#"],
    "B": ["####.", "#...#", "#...#", "####.", "#...#", "#...#", "####."],
    "C": [".###.", "#...#", "#....", "#....", "#....", "#...#", ".###."],
    "D": ["####.", "#...#", "#...#", "#...#", "#...#", "#...#", "####."],
    "E": ["#####", "#....", "#....", "####.", "#....", "#....", "#####"],
    "F": ["#####", "#....", "#....", "####.", "#....", "#....", "#...."],
    "G": [".###.", "#...#", "#....", "#.###", "#...#", "#...#", ".###."],
    "H": ["#...#", "#...#", "#...#", "#####", "#...#", "#...#", "#...#"],
    "I": [".###.", "..#..", "..#..", "..#..", "..#..", "..#..", ".###."],
    "J": ["..###", "...#.", "...#.", "...#.", "#..#.", "#..#.", ".##.."],
    "K": ["#...#", "#..#.", "#.#..", "##...", "#.#..", "#..#.", "#...#"],
    "L": ["#....", "#....", "#....", "#....", "#....", "#....", "#####"],
    "M": ["#...#", "##.##", "#.#.#", "#.#.#", "#...#", "#...#", "#...#"],
    "N": ["#...#", "##..#", "#.#.#", "#..##", "#...#", "#...#", "#...#"],
    "O": [".###.", "#...#", "#...#", "#...#", "#...#", "#...#", ".###."],
    "P": ["####.", "#...#", "#...#", "####.", "#....", "#....", "#...."],
    "Q": [".###.", "#...#", "#...#", "#...#", "#.#.#", "#..#.", ".##.#"],
    "R": ["####.", "#...#", "#...#", "####.", "#.#..", "#..#.", "#...#"],
    "S": [".####", "#....", "#....", ".###.", "....#", "....#", "####."],
    "T": ["#####", "..#..", "..#..", "..#..", "..#..", "..#..", "..#.."],
    "U": ["#...#", "#...#", "#...#", "#...#", "#...#", "#...#", ".###."],
    "V": ["#...#", "#...#", "#...#", "#...#", ".#.#.", ".#.#.", "..#.."],
    "W": ["#...#", "#...#", "#...#", "#.#.#", "#.#.#", "##.##", "#...#"],
    "X": ["#...#", "#...#", ".#.#.", "..#..", ".#.#.", "#...#", "#...#"],
    "Y": ["#...#", "#...#", ".#.#.", "..#..", "..#..", "..#..", "..#.."],
    "Z": ["#####", "....#", "...#.", "..#..", ".#...", "#....", "#####"],
    "[": [".###.", ".#...", ".#...", ".#...", ".#...", ".#...", ".###."],
    "\\": ["#....", ".#...", ".#...", "..#..", "...#.", "...#.", "....#"],
    "]": [".###.", "...#.", "...#.", "...#.", "...#.", "...#.", ".###."],
    "^": ["..#..", ".#.#.", "#...#", ".....", ".....", ".....", "....."],
    "_": [".....", ".....", ".....", ".....", ".....", ".....", "#####"],
    "a": [".....", ".....", ".###.", "....#", ".####", "#...#", ".####"],
    "b": ["#....", "#....", "####.", "#...#", "#...#", "#...#", "####."],
    "c": [".....", ".....", ".###.", "#....", "#....", "#...#", ".###."],
    "d": ["....#", "....#", ".####", "#...#", "#...#", "#...#", ".####"],
    "e": [".....", ".....", ".###.", "#...#", "#####", "#....", ".###."],
    "f": ["..##.", ".#...", "####.", ".#...", ".#...", ".#...", ".#..."],
    "g": [".....", ".####", "#...#", "#...#", ".####", "....#", ".###."],
    "h": ["#....", "#....", "####.", "#...#", "#...#", "#...#", "#...#"],
    "i": ["..#..", ".....", ".##..", "..#..", "..#..", "..#..", ".###."],
    "k": ["#....", "#....", "#..#.", "#.#..", "##...", "#.#..", "#..#."],
    "l": [".##..", "..#..", "..#..", "..#..", "..#..", "..#..", ".###."],
    "m": [".....", ".....", "##.#.", "#.#.#", "#.#.#", "#.#.#", "#...#"],
    "n": [".....", ".....", "####.", "#...#", "#...#", "#...#", "#...#"],
    "o": [".....", ".....", ".###.", "#...#", "#...#", "#...#", ".###."],
    "p": [".....", "####.", "#...#", "#...#", "####.", "#....", "#...."],
    "r": [".....", ".....", "#.##.", "##..#", "#....", "#....", "#...."],
    "s": [".....", ".....", ".####", "#....", ".###.", "....#", "####."],
    "t": [".#...", ".#...", "####.", ".#...", ".#...", ".#..#", "..##."],
    "u": [".....", ".....", "#...#", "#...#", "#...#", "#..##", ".##.#"],
    "v": [".....", ".....", "#...#", "#...#", ".#.#.", ".#.#.", "..#.."],
    "w": [".....", ".....", "#...#", "#.#.#", "#.#.#", "##.##", "#...#"],
    "x": [".....", ".....", "#...#", ".#.#.", "..#..", ".#.#.", "#...#"],
    "y": [".....", "#...#", "#...#", ".####", "....#", "...#.", ".##.."],
    "z": [".....", ".....", "#####", "...#.", "..#..", ".#...", "#####"],
    "|": ["..#..", "..#..", "..#..", "..#..", "..#..", "..#..", "..#.."],
    "~": [".....", ".....", ".##.#", "#..#.", ".....", ".....", "....."],
}


class Canvas:
    def __init__(self, width: int, height: int, bg: RGBA) -> None:
        self.width = width
        self.height = height
        r, g, b, a = bg
        row = bytearray([r, g, b, a] * width)
        self.rows = [bytearray(row) for _ in range(height)]

    def fill_rect(self, x: int, y: int, w: int, h: int, color: RGBA) -> None:
        r, g, b, a = color
        for yy in range(max(0, y), min(self.height, y + h)):
            row = self.rows[yy]
            for xx in range(max(0, x), min(self.width, x + w)):
                idx = xx * 4
                row[idx] = r
                row[idx + 1] = g
                row[idx + 2] = b
                row[idx + 3] = a

    def stroke_rect(self, x: int, y: int, w: int, h: int, color: RGBA) -> None:
        self.fill_rect(x, y, w, 1, color)
        self.fill_rect(x, y + h - 1, w, 1, color)
        self.fill_rect(x, y, 1, h, color)
        self.fill_rect(x + w - 1, y, 1, h, color)

    def blit_scaled(self, x: int, y: int, frame: Grid, palette: Dict[str, RGBA], scale: int) -> None:
        for fy, row_chars in enumerate(frame):
            for fx, ch in enumerate(row_chars):
                r, g, b, a = palette[ch]
                if a == 0:
                    continue
                self.fill_rect(x + fx * scale, y + fy * scale, scale, scale, (r, g, b, a))

    def draw_text(self, x: int, y: int, text: str, color: RGBA, scale: int = 2) -> None:
        cx = x
        for ch in text:
            glyph = FONT_5X7.get(ch) or FONT_5X7.get(ch.upper()) or FONT_5X7[" "]
            for gy, row in enumerate(glyph):
                for gx, px in enumerate(row):
                    if px == "#":
                        self.fill_rect(cx + gx * scale, y + gy * scale, scale, scale, color)
            cx += 6 * scale


def sport_art(x: int, y: int, art: Sequence[str]) -> Grid:
    layer = new_grid()
    stamp(layer, x, y, art)
    return layer


def sport_layer(g: Grid, x: int, y: int, art: Sequence[str]) -> Grid:
    return composite(g, add_outline(sport_art(x, y, art)))


def sport_dot(g: Grid, x: int, y: int, rx: float, ry: float, color: str) -> None:
    fill_ellipse(g, x + 0.5, y + 0.5, rx, ry, color)


def sport_line(g: Grid, start: Tuple[int, int], end: Tuple[int, int], color: str) -> None:
    x_start, y_start = start
    dx, dy = end[0] - x_start, end[1] - y_start
    steps = max(abs(dx), abs(dy), 1)
    for step in range(steps + 1):
        put(g, x_start + round(dx * step / steps), y_start + round(dy * step / steps), color)


def sport_place(
    layer: Grid, x: int = 15, y: int = 29, *, width: float = 1, height: float = 1,
    angle: int = 0, flip: bool = False, pivot_y: int = 29,
) -> Grid:
    cosine = round(math.cos(math.radians(angle)), 8)
    sine = round(math.sin(math.radians(angle)), 8)
    radius = math.ceil(math.hypot(FRAME_W * width, FRAME_H * height))
    visible = []
    for dy in range(-radius, radius + 1):
        for dx in range(-radius, radius + 1):
            sx = (dx * cosine + dy * sine) / width
            sy = (-dx * sine + dy * cosine) / height
            color = get(layer, 15 + round(-sx if flip else sx), pivot_y + round(sy))
            if color != ".":
                visible.append((dx, dy, color))
    assert visible
    cols, rows, _ = zip(*visible)
    x = min(max(x, 2 - min(cols)), FRAME_W - 3 - max(cols))
    y = min(max(y, 2 - min(rows)), FRAME_H - 3 - max(rows))
    result = new_grid()
    for dx, dy, color in visible:
        put(result, x + dx, y + dy, color)
    return add_outline(result)


def sport_face(g: Grid, eyes: Tuple[int, int], y: int, mouth: int, mood: str, *, beak: bool = False) -> None:
    expression = {
        "alert": ["KK", "WK", "KK"],
        "happy": [" K ", "K K"],
        "dizzy": ["K K", " K ", "K K"],
        "sleep": ["   ", "KKK", "  K"],
        "blink": ["   ", "   ", "KKK"],
        "pant": ["KK", "WK", "KK"],
    }[mood]
    for eye in eyes:
        stamp(g, eye, y, expression)
    if beak:
        stamp(g, mouth - 1, y + 3, ["YOY", " O "] if mood != "pant" else ["YOY", "OKO", " O "])
    elif mood == "happy" or mood == "pant":
        stamp(g, mouth - 1, y + 3, ["KKK", "KRK", " K "])
    elif mood == "dizzy":
        stamp(g, mouth - 1, y + 3, [" K ", "K K"])
    else:
        put(g, mouth, y + 4, "K")


def sport_arm(g: Grid, start: Tuple[int, int], hand: Tuple[int, int], color: str, size: float = 2) -> None:
    left, top = start
    x, y = hand
    for dx, dy in ((0, 0), (1, 0), (0, 1)):
        sport_line(g, (left + dx, top + dy), (x + dx, y + dy), color)
    sport_dot(g, x, y, size, size, color)


def dunk_pose(mood: str = "alert", arms=((8, 22), (22, 21)), stride=0, ears=0, head_drop=0, overhead=False, wipe=False, swept=False) -> Grid:
    g = new_grid()
    sport_dot(g, 22, 24, 2.5, 2.5, "W")
    sport_dot(g, 11 - stride, 27, 3, 1.6, "D")
    sport_dot(g, 18 + stride, 27 - abs(stride), 3, 1.6, "F")
    if overhead:
        for elbow, hand, color in (((7, 15), arms[0], "D"), ((22, 15), arms[1], "F")):
            sport_arm(g, (11 if color == "D" else 19, 21), elbow, color, 1.6)
            sport_arm(g, elbow, hand, color, 1.6)
    else:
        sport_arm(g, (10, 21), arms[0], "D", 1.6)
    stamp(g, 9, 19, [" UUUUUUU ", "UTTTTTTTU", "UTTWTWTTU", "UTTWWTTTU", "UTTTWTTTU", "UTTTTTTUU", " UUUUUUU "])
    head = new_grid()
    if overhead:
        ear = [" FF   ", "FRF   ", "FRRF  ", " FRF  ", " FRRF ", "  FRF ", "  FFF ", "   FFF"]
        stamp(head, 6, 3 + ears, ear)
        stamp(head, 18, 3 - ears, [row[::-1] for row in ear])
    elif swept:
        ear = [" FF      ", "FRRFF    ", " FRRRFF  ", "  FFRRRF ", "    FFRFF", "      FFF"]
        stamp(head, 4, 4 + ears, ear)
        stamp(head, 14, 3 + ears, [row.replace("F", "D") for row in ear])
    elif mood == "dizzy":
        ear = ["      FFF", "    FFRFF", "  FFRRRFF", " FRRRFD  ", "FRRRD    ", "FRRD     ", "FRFD     ", " FD      "]
        stamp(head, 3, 8 + ears, ear)
        stamp(head, 18, 8 + ears, [row[::-1] for row in ear])
    else:
        stamp(head, 9, 3 + ears, [" FF     DD ", "FRF    DRFD", "FRRF   DRFD", "FRRFD  FRFD", "FRRFD FFRFD", " FFRF FFRF ", "  FFFFFFFFF"])
    fill_ellipse(head, 15, 14.5, 7.6, 6.3, "F")
    fill_ellipse(head, 15, 17.5, 6.6, 3.4, "D", y_min=17)
    fill_ellipse(head, 14.5, 17, 5.7, 3.4, "L")
    stamp(head, 10, 10, [" LL", "L  "])
    stamp(head, 9, 16, ["RR         RR"])
    sport_face(head, (10, 17), 13, 14, mood)
    put(head, 14, 16, "R")
    g = composite(g, shift_grid(head, 0, head_drop))
    if overhead:
        for hand in arms:
            sport_dot(g, *hand, 1.6, 1.6, "D")
            put(g, hand[0], hand[1] - 1, "L")
    else:
        if wipe:
            sport_dot(g, *arms[0], 1.6, 1.6, "D")
            put(g, arms[0][0], arms[0][1] - 1, "L")
        sport_arm(g, (20, 22), arms[1], "D" if arms[1][0] < 20 else "F")
    return g


def kick_pose(mood: str = "alert", arms=((6, 20), (23, 20)), feet=((11, 27), (20, 27))) -> Grid:
    g = new_grid()
    sport_arm(g, (9, 19), arms[0], "D", 1.7)
    sport_arm(g, (20, 19), arms[1], "D", 1.7)
    for x, y in feet:
        stamp(g, x - 2, y - 1, [" YOO ", "YOOOO", " OOO "])
    body = new_grid()
    fill_ellipse(body, 15, 18, 8.7, 10.2, "D")
    fill_ellipse(body, 14, 17, 7.5, 9.3, "F")
    stamp(body, 11, 8, ["  FL  ", " LLLF ", "LFLFFF"])
    fill_ellipse(body, 15, 20, 6.5, 7.3, "L")
    fill_ellipse(body, 12.8, 16.5, 3.9, 4.9, "W")
    fill_ellipse(body, 17.4, 16.5, 3.9, 4.9, "W")
    fill_ellipse(body, 14.5, 21.3, 5.4, 4.1, "W")
    stamp(body, 10, 10, [" LL", "L  "])
    stamp(body, 9, 17, ["RR         RR"])
    sport_face(body, (11, 17), 14, 15, mood, beak=True)
    stamp(body, 11, 22, ["  TTTTTUU", " TTTTUUU "])
    return composite(g, body)


def ace_pose(mood: str = "alert", arms=((8, 22), (22, 20)), stride=0, wag=0, tuck=False) -> Grid:
    g = new_grid()
    tail = sport_art(19, 14 + wag, ["    LLLF  ", "   LLFFFD ", "   FFD DFD", "   FD  DFD", "   FDDDFD ", "  FFFFFD  ", " FFFFD    ", "FFFD      "])
    g = shift_grid([row[::-1] for row in tail], 3, 4) if tuck else tail
    sport_dot(g, 11 - stride, 27, 2.9, 1.8, "D")
    sport_dot(g, 18 + stride, 27 - abs(stride), 2.9, 1.8, "L")
    sport_arm(g, (11, 21), arms[0], "D")
    sport_dot(g, 15, 23, 5.8, 4.5, "F")
    fill_ellipse(g, 15, 24.1, 3.6, 2.8, "L")
    head = new_grid()
    stamp(head, 8, 5, [" F          F ", "FRF        FRF", "FRRF      FRRF", "FRRFF    FFRRF", "FFDFD    FDDFD", "FFDFDFDDFDFDFD"])
    fill_ellipse(head, 15, 14.5, 7.6, 6.5, "D")
    fill_ellipse(head, 14.6, 13.7, 7, 5.5, "F")
    fill_ellipse(head, 11, 17, 3.5, 2.4, "L")
    fill_ellipse(head, 19, 17, 3.5, 2.4, "L")
    fill_ellipse(head, 15, 18.4, 6.4, 2.6, "L")
    stamp(head, 8, 11, ["TTTTTTTTTTTTTU", "UTSSTTTTTTTUTU"])
    stamp(head, 8, 16, [" RR        RR "])
    stamp(head, 10, 13, [" W      W"])
    sport_face(head, (10, 17), 14, 14, mood)
    stamp(head, 13, 16, ["KKK", " K "])
    g = composite(g, head)
    sport_arm(g, (18, 22), arms[1], "F")
    return g


def shred_pose(mood: str = "alert", arms=((7, 21), (23, 21)), tail=0, tuck=0) -> Grid:
    g = sport_art(19, 19 + tail - 3 * tuck, ["     FFF ", "    FDLDF", "    DDDDF", "   LLLDF ", "  DDDLDF ", "DFLDDDF  ", "DDLFFF   "])
    sport_arm(g, (10, 21 - tuck), arms[0], "D")
    sport_dot(g, 15, 22 - tuck, 5.9, 5 - tuck, "F")
    fill_ellipse(g, 15, 23.8 - 2 * tuck, 3.6, 3 - tuck, "L")
    head = new_grid()
    stamp(head, 7, 6, [" DD ", "DURD", "DURDD", "DDDFF"])
    fill_ellipse(head, 15, 14.5, 8.1, 6.7, "F")
    fill_ellipse(head, 15, 17.4, 7.4, 3.6, "L")
    stamp(head, 8, 12, [" NN         N ", "NNNNN   NNNNNN", "DNNNNN NNNNNND", " DNNNN NNNNND ", "  DNN   NND   "])
    stamp(head, 10, 4, ["   TTTTT   ", "  OTTTTTU  ", " OTTTTTTUU ", " TTTTTTUUU ", "TTTTTTUUUUU", "  UUUUUTTTUUUU"])
    stamp(head, 8, 17, ["RR          RR"])
    sport_face(head, (10, 17), 14, 14, mood)
    stamp(head, 14, 16, ["KK"])
    if tuck == 2:
        head = sport_art(7, 10, [
            "     OTOOO", "    OTTTTTU", " DD OTTTTTTUU", "DRDUUUUUTTTUUU", "DDFDFFFFFFFFFFD", " FFDNNFFNNNFFFD",
            " FNNNNFNNNNNFFD", " DNNNNNFNNNNNDD", " RLNNLLLLNNLLRD", " FLLLLLLLLLLLLD", "  FLLLLLLLLLLD", "   DDDDDDDDD",
        ])
        sport_face(head, (10, 17), 16, 14, mood)
        stamp(head, 14, 18, ["KK"])
    else:
        head = shift_grid(head, 0, 2 * tuck)
    g = composite(g, head)
    sport_dot(g, 11 + tuck, 26 - 2 * tuck, 2.8, 1.5, "D")
    sport_dot(g, 19 - tuck, 27 - 2 * tuck, 2.8, 1.5, "F")
    sport_arm(g, (19, 21 - tuck), arms[1], "F")
    return g


def sport_ball(g: Grid, x: int, y: int, kind: str, shape: str = "round", spin: int = 0, *, outline: bool = True) -> Grid:
    if kind == "basket":
        art = [" YOO ", "OYOKO", "OOOOK", "KKKKO", " OOU "] if spin % 2 else [" YKO ", "OYOKO", "KKKKO", "OKOOU", " OKU "]
        if shape == "flat":
            art = [" YYKO ", "OOKOOO", " KKKU "]
        elif shape == "tall":
            art = [" YO ", "OYKO", "OOKO", "KKKK", "OKOU", " OU "]
    elif kind == "soccer":
        art = [" WKW ", "WWKWW", "KKWWK", "WLKKL", " WLL "] if spin % 2 else [" WWW ", "WKKWK", "WKKWW", "KWWKL", " WLL "]
        if shape == "flat":
            art = [" WKKW ", "KKWWKK", " WWLL "]
    else:
        art = [" YY ", "YWYY", "YYWS", " SY "] if spin % 2 else [" YY ", "YYWY", "YWYS", " SY "]
    width, height = len(art[0]), len(art)
    left = min(max(x - width // 2, 2), FRAME_W - 2 - width)
    top = min(max(y - height // 2, 2), FRAME_H - 2 - height)
    ball = sport_art(left, top, art)
    return composite(g, add_outline(ball) if outline else ball)


def sport_hoop(sway: int = 0) -> Grid:
    g = sport_layer(new_grid(), 27, 6, ["WSN", "WSN", "LSN", "LSN"] + ["  N"] * 20)
    g = sport_layer(g, 22 + sway, 11, ["W W W", " LWL ", " WLW ", "  L  "])
    return sport_layer(g, 21, 10, ["OOOOOOOY"])


def sport_goal(bulge: bool = False) -> Grid:
    net = new_grid()
    for row in range(19, 28):
        for col in range(20, 27):
            if (col + row) % 3 == 0 or row == 27:
                put(net, col, row, "D")
    if bulge:
        stamp(net, 27, 20, ["L  ", "LL ", "LSL", "LWL", "LSL", "LL ", "L  "])
    return sport_layer(add_outline(net), 19, 17, ["WWWWWWWW", "S      S"] + ["L      L"] * 10)


def sport_racket(heading: int) -> Tuple[Grid, int]:
    quarter, diagonal = divmod(heading, 2)
    if diagonal:
        return sport_art(14, 7, ["    TTT ", "   TWLWT", "   TLWLT", "   TWLWT", "    TTT ", "   U    ", "  U     ", " O      ", "O       ", "O       "]), quarter * 90
    return sport_art(13, 6, [" TTT ", "TWLWT", "TLWLT", "TWLWT", " TTT ", "  U  ", "  U  ", "  O  ", "  O  ", "  O  ", "  O  "]), quarter * 90


def sport_trophy(g: Grid, x: int, y: int) -> Grid:
    return sport_layer(g, x - 3, y - 4, ["  YYY  ", "YOWYYOY", "Y YYY Y", " OYOYO ", "  OYO  ", "   Y   ", "  YOO  ", " OOOOO "])


def sport_board(g: Grid, x: int, y: int, angle: int = 0, side: str = "top", spin: int = 0, short: bool = False) -> Grid:
    layer = new_grid()
    span = 5 if short else 7
    face, rail = {"top": ("S", "W"), "bottom": ("R", "T"), "edge": ("T", "W")}[side]
    for wheel in (15 - span + 2, 15 + span - 2):
        stamp(layer, wheel - 1, 16, ["DWD" if spin % 2 else "WDD", " NN"])
    stamp(layer, 15 - span, 13, [face + " " * (span * 2 - 1) + face, face * (span * 2 + 1), rail * (span * 2 + 1)])
    return composite(g, sport_place(layer, x, y, angle=angle, pivot_y=15))


def sport_motion(g: Grid, x: int, y: int, phase: int, *, dust: bool = False, flip: bool = False) -> Grid:
    if dust:
        art = ["  L  ", " LWLS", "LSS  "] if phase % 2 else [" L  L ", "LSS  S"]
    else:
        art = [" SSSS", "   WW", "SSS  "]
    return sport_layer(g, x, min(y + phase % 2, 30 - len(art)), [row[::-1] for row in art] if flip else art)


def sport_zs(g: Grid, phase: int) -> None:
    draw_z_small(g, 21 + phase, 11 - phase)
    draw_z_big(g, 25, 5 - phase)


def sport_confetti(g: Grid, phase: int) -> Grid:
    for x, y, color, drift in ((4, 10, "S", -1), (10, 6, "R", -1), (18, 5, "Y", 1), (22, 8, "S", 1), (26, 5, "R", 1)):
        g = sport_layer(g, x + drift * (phase // 2), y + phase, [color, " " + color] if phase < 4 else [color])
    return g


def sport_sleep(g: Grid, x: int, base: int, art: Sequence[str], phase: int, chest: int) -> Grid:
    breath = (0, 1, 2, 1)[phase]
    if breath:
        art = [*art[:chest], art[chest], *art[chest:]]
    if breath == 2:
        art = [row + (row[-1] if row else "") for row in art]
    g = sport_layer(g, x, base - len(art) + 1, art)
    sport_zs(g, breath)
    return g


def build_dunk(clips: Dict[str, List[Grid]]) -> None:
    clips["walk"] = build_dunk_walk()
    for index, (ball_y, shape, bob, squash) in enumerate((
        (20, "round", -1, 1.02), (23, "tall", 0, 1), (26, "tall", 0, .96),
        (27, "flat", 0, .91), (24, "tall", -1, 1), (21, "round", -1, 1.02),
    )):
        pose = dunk_pose("blink" if index == 3 else "alert", arms=((8, 22), (23, 19 + index // 2)))
        g = sport_place(pose, 13, 29 + bob, height=squash, width=1 / squash)
        clips["idle"].append(sport_ball(g, 25, ball_y, "basket", shape, index))

    for index, (x, lift, ball_x, ball_y, shape) in enumerate((
        (13, 2, 25, 20, "round"), (15, 1, 24, 24, "tall"), (16, 0, 17, 27, "flat"), (17, 2, 10, 24, "tall"),
        (17, 3, 6, 19, "round"), (15, 1, 8, 24, "tall"), (13, 0, 14, 27, "flat"), (12, 1, 20, 24, "tall"),
    )):
        flip = 3 <= index <= 6
        g = sport_motion(new_grid(), 24 if flip else 2, 20 if index == 7 else 23 if index == 3 else 26, index, dust=True, flip=flip)
        height = 1.03 if lift else .91
        hand_x = 15 + round((x - ball_x if flip else ball_x - x) * height) - 2
        hand_y = 29 + round((ball_y - (3 if shape == "round" else 4) - (29 - lift)) / height)
        pose = dunk_pose(arms=((8, 19 + index % 2), (hand_x, min(hand_y, 22))), stride=1 + index % 2, ears=index % 2)
        g = composite(g, sport_place(pose, x, 29 - lift, height=height, width=1 / height, flip=flip))
        clips["running"].append(sport_ball(g, ball_x, ball_y, "basket", shape, index))

    for index, (height, ball_y, hand_y) in enumerate(((.92, 6, 11), (1, 5, 10), (1.04, 4, 9), (1.04, 4, 9), (1, 5, 10), (.92, 6, 11))):
        pose = dunk_pose("happy" if index in (2, 3) else "alert", arms=((11, hand_y), (18, hand_y)), ears=(0, 1, 0, 0, -1, 0)[index], overhead=True)
        g = sport_place(pose, height=height, width=1 / height)
        g = sport_ball(g, 15, ball_y, "basket", spin=index // 2)
        draw_bang(g, 26, (4, 3, 2, 2, 3, 4)[index])
        clips["needs_input"].append(g)

    for index, (x, lift, height, ball_x, ball_y, sway) in enumerate((
        (11, 0, .82, 18, 24, 0), (11, 2, .98, 19, 18, 0), (12, 5, .96, 21, 11, 0), (13, 8, .86, 25, 6, 0),
        (13, 8, .90, 25, 12, 1), (12, 5, .96, 25, 17, 1), (11, 0, .82, 24, 23, 0), (11, 0, .91, 21, 26, 0),
    )):
        width = 1.16 if index in (0, 6) else 1 / height
        g = sport_hoop(sway)
        if index in (3, 4, 5, 6):
            draw_sparkle_big(g, 3, 18 + index % 2)
            draw_sparkle_small(g, 28, 3 + index % 2)
        hand = (15 + round((ball_x - x) / width) - 1, 29 + round((ball_y - 29 + lift + (-2 if index in (0, 6, 7) else 3)) / height))
        pose = dunk_pose("happy", arms=((8, 19), hand), stride=1, ears=(1, 0, 1, 2, 2, 1, 1, 0)[index], swept=True)
        g = composite(g, sport_place(pose, x, 29 - lift, height=height, width=width))
        g = sport_ball(g, ball_x, ball_y, "basket", "flat" if index == 7 else "round", index)
        if index == 4:
            g = sport_layer(g, 21, 10, ["YOOOOOOO"])
        clips["ready"].append(g)

    for index, (ball_x, ball_y, drop) in enumerate(((21, 6, 0), (24, 4, 1), (27, 8, 2), (27, 22, 2), (25, 27, 1), (24, 20, 0))):
        pose = dunk_pose("dizzy", arms=((7, 21), (23, 22)), ears=index % 2, head_drop=drop)
        g = sport_place(pose, 14)
        draw_dizzy_halo(g, 11, 2 + index % 2, index % 2)
        clips["blocked"].append(sport_ball(g, ball_x, ball_y, "basket", "flat" if index == 4 else "round", index))

    for index, hand in enumerate(((7, 21), (7, 15), (10, 11), (7, 15))):
        pose = dunk_pose("pant" if index != 2 else "blink", arms=(hand, (22, 21)), ears=index % 2, wipe=index != 0)
        g = sport_place(pose, 13)
        g = sport_ball(g, 24, 24, "basket")
        draw_sweat_drop(g, 26, (9, 10, 11, 10)[index])
        clips["warning"].append(g)

    for index in range(4):
        g = sport_ball(new_grid(), 15, 27, "basket", "flat")
        clips["sleeping"].append(sport_sleep(g, 5, 25, [
            "         DDDD", "      DDRRRDD", "    DDDRRDDD    FFF", "  FFFFFDDDD    FDDDF",
            "  FFRRRRRFFF  FFDDF", "  FRRRFFFFFF      F", "  FFFFFDDFFFFFFFFDF", "   FFFFFFFFFFFFFFFDD",
            "  FFFFFFFFFFFFFTTTDD", " FFFLFFLFFFFFFTTTTTD", " FLLLLLLLLLLFTTTUTDD", " LKKLLLKLKLLTTTTUDD", " LRKLLLLKLLLFTUUDFW", "  LDLKLLLLLLDDDDWWW", "    DDDDDDDD   DDD",
        ], index, 7))


def kick_slide(x: int, y: int, dizzy: bool, rise: int = 0) -> Grid:
    eye = ["K K", " K ", "K K"] if dizzy else [" K ", "K K", "   "]
    art = [
        "          LFF", "         LFFFFD", "        FFFFFFFFF", "    FFFFFFFFWWWFFD",
        "   FFFFFFFFFWWWWWFD", " ODDFFFFFFFWWWWWWWYO", "YOODDFFFFDDWWWWWWOOO",
        " OODDFFFDDLLLLWWWD", "  ODDDDDLLLLLLLDD", "     DDDDDDDDDD",
    ]
    art[4:4] = [art[4]] * rise
    pose = sport_art(x, y - rise, art)
    stamp(pose, x + 13, y + 4, eye)
    put(pose, x + 11, y + 6, "R")
    return add_outline(pose)


def build_kick(clips: Dict[str, List[Grid]]) -> None:
    clips["walk"] = build_kick_walk()
    for index, (ball_y, toe, bob) in enumerate(((21, 24, 0), (17, 24, -1), (15, 25, -1), (17, 26, 0), (21, 27, 0), (24, 26, 0))):
        pose = kick_pose("blink" if index == 5 else "alert", arms=((7, 21), (23, 17 + index % 2)), feet=((11, 27), (23, toe)))
        height = 1.06 if index in (1, 2) else .94 if index == 5 else 1
        g = sport_place(pose, 14, 29 + bob, height=height, width=1 / height)
        clips["idle"].append(sport_ball(g, 23, ball_y, "soccer", "flat" if index == 5 else "round", index))

    for index, (x, lift, ball_x, ball_y) in enumerate(((13, 0, 24, 26), (14, 1, 26, 24), (15, 2, 28, 25), (14, 1, 27, 26), (12, 0, 24, 26), (12, 1, 25, 24), (13, 2, 27, 24), (13, 1, 26, 25))):
        g = sport_motion(new_grid(), 2, 22, index, dust=index % 4 == 0)
        direction = index % 4
        pose = kick_pose(arms=((6, 15 + direction * 2), (24, 21 - direction * 2)), feet=((9 + direction, 27 - direction), (23 - direction, 24 + direction)))
        height = (.93, 1.02, 1.06, 1.02)[direction]
        g = composite(g, sport_place(pose, x, 29 - lift, height=height, width=1 / height, angle=5))
        clips["running"].append(sport_ball(g, ball_x, ball_y, "soccer", spin=index))

    for index, (wave, height) in enumerate(((0, .92), (2, 1), (4, 1.08), (4, 1.08), (2, 1), (0, .92))):
        pose = kick_pose("happy" if wave > 2 else "alert", arms=((4, 17 - wave), (23, 21)), feet=((11, 27), (22, 25)))
        g = sport_place(pose, 14, height=height, width=1 / height)
        g = sport_ball(g, 24, 26, "soccer", spin=index // 2)
        draw_bang(g, 25, 5 - wave // 2)
        clips["needs_input"].append(g)

    for index, (ball_x, ball_y) in enumerate((
        (19, 26), (21, 21), (24, 20), (25, 23), (25, 26), (23, 27), (21, 26), (20, 26),
    )):
        g = sport_goal(bulge=index in (3, 4))
        if index < 2 or index == 7:
            height = .92 if index == 0 else 1.06 if index == 1 else .80
            pose = kick_pose("happy", arms=((6, 17), (19, 20)), feet=((10, 27), (22, 22 if index == 1 else 26)))
            g = composite(g, sport_place(pose, 10, 29, height=height, width=1.13 if index == 7 else 1 / height))
        else:
            g = sport_motion(g, 2, 26, index, dust=True)
            g = composite(g, kick_slide((2, 3, 4, 3, 2)[index - 2], (18, 19, 20, 20, 19)[index - 2], False, 3 if index in (2, 6) else 0))
        g = sport_ball(g, ball_x, ball_y, "soccer", "flat" if index == 5 else "round", index)
        if 2 <= index <= 4:
            g = sport_layer(g, 27, 18, ["S"] + ["L"] * 10)
        if 2 <= index <= 6:
            g = sport_confetti(g, index - 2)
        clips["ready"].append(g)

    for index, (ball_x, ball_y) in enumerate(((22, 25), (25, 22), (27, 24), (25, 26), (23, 27), (21, 26))):
        g = sport_goal(bulge=index == 2)
        if 2 <= index <= 4:
            g = composite(g, kick_slide(2, 20 if index == 3 else 19, True, 2 if index != 3 else 0))
            draw_dizzy_halo(g, 12, 12 + (index == 3), index % 2)
        else:
            height = .99 if index == 0 else .91 if index == 1 else .80
            pose = kick_pose("dizzy", arms=((5, 18), (22, 16)))
            g = composite(g, sport_place(pose, 11, height=height, width=1 / height, angle=-8 if index == 1 else 0))
            draw_sparkle_small(g, 24, 11 + index % 3)
        g = sport_ball(g, ball_x, ball_y, "soccer", "flat" if index == 4 else "round", index)
        if 1 <= index <= 3:
            g = sport_layer(g, 27, 18, ["S"] + ["L"] * 10)
        clips["blocked"].append(g)

    for index, breath in enumerate((1, .94, .9, .94)):
        g = sport_place(kick_pose("pant", arms=((6, 23), (23, 23))), 14, height=breath, width=1 / breath)
        draw_sweat_drop(g, 25, (10, 11, 12, 11)[index])
        clips["warning"].append(g)

    for index in range(4):
        g = sport_ball(new_grid(), 15, 26, "soccer")
        clips["sleeping"].append(sport_sleep(g, 6, 25, [
            "      LL", "     LFFFFFF", "   FFFFFFFFFFFFFD", "  FFFFFFFFFFFFFFFD", " FFWWWWWWLLFFFFFFFD",
            " FWWWKKKWWLLLLFFFFD", " FWWWWWKWWLLLLDFFFD", "OYWWRWWWWWLLLLDFFDD", " O LLLLLLLLLDDDDDOO", "      DDDD    DOOO",
        ], index, 3))


def ace_racket(g: Grid, x: int, y: int, heading: int, grip: bool = True) -> Grid:
    racket, angle = sport_racket(heading)
    g = composite(g, sport_place(racket, x, y, angle=angle, pivot_y=15))
    return sport_layer(g, x - 1, y, ["FF", "DF"]) if grip else g


def ace_slump(x: int, bottom: int) -> Grid:
    return sport_layer(new_grid(), x, bottom - 14, [
        "   F        F", "  FRF      FRF", "  FRFF    FFRFD", "  FFFFDFFFFFDFD", "  TTTTTTTTTTTTU",
        "  USTTTTTTTTTUU", " FFFFFFFFFFFFFFD", " FLKLKLFLKLKFLFD", " LLLKLLLLLKLLLD",
        " RLKLKLLLKLKLRD", "  LLLLLKKLLLLD", "    LLKLLKLLD", "    DFFLLLFFDD", "  DDLFFLLFFFFDD", " DDDDDLLLLDDDDDD",
    ])


def build_ace(clips: Dict[str, List[Grid]]) -> None:
    clips["walk"] = build_ace_walk()
    for index, (ball_y, racket_y, height) in enumerate(((16, 20, .96), (13, 19, 1), (11, 18, 1.04), (12, 18, 1.04), (15, 19, 1), (18, 20, .96))):
        pose = ace_pose("blink" if index == 5 else "alert", arms=((8, 22), (23, racket_y)), wag=index % 3 - 1, tuck=True)
        g = sport_place(pose, 12, height=height, width=1 / height)
        g = ace_racket(g, 20, racket_y, 2)
        clips["idle"].append(sport_ball(g, 27, ball_y, "tennis", spin=index))

    for index, (x, lift, hand_x, hand_y, heading, ball_x, ball_y) in enumerate((
        (11, 0, 20, 21, 1, 26, 16), (12, 1, 21, 19, 2, 28, 12), (13, 2, 21, 17, 3, 28, 9), (13, 1, 20, 16, 4, 27, 7),
        (12, 0, 18, 18, 4, 25, 8), (11, 1, 18, 19, 3, 24, 10), (11, 2, 19, 19, 2, 24, 13), (11, 1, 20, 20, 1, 25, 16),
    )):
        height = (.92, 1.02, 1.06, 1.02)[index % 4]
        pose = ace_pose(arms=((7, 20), (15 + round((hand_x - x) * height), 29 + round((hand_y - 29 + lift) / height))),
                        stride=index % 3, wag=index % 3 - 1, tuck=True)
        g = sport_motion(new_grid(), min(ball_x - 3, 24), ball_y + 2, index)
        g = composite(g, sport_place(pose, x, 29 - lift, height=height, width=1 / height))
        g = ace_racket(g, hand_x, hand_y, heading)
        clips["running"].append(sport_ball(g, ball_x, ball_y, "tennis", spin=index))

    for index, (ball_y, hand_y, height) in enumerate(((17, 19, .92), (11, 16, 1), (7, 16, 1.08), (6, 16, 1.08), (9, 16, 1), (14, 18, .92))):
        pose = ace_pose("happy" if index in (2, 3) else "alert", arms=((6, hand_y), (22, 22)), wag=index % 2)
        g = sport_place(pose, 16, height=height, width=1 / height)
        g = ace_racket(g, 22, 22, 1)
        g = sport_ball(g, 4, ball_y, "tennis", spin=index)
        draw_bang(g, 26, (5, 4, 3, 3, 4, 5)[index])
        clips["needs_input"].append(g)

    for index, (x, lift, height, hand_x, hand_y, heading) in enumerate((
        (14, 0, .92, 22, 21, 0), (14, 2, 1.03, 22, 17, 1), (15, 4, 1.08, 22, 14, 2), (15, 3, 1.04, 22, 16, 3),
        (14, 0, .86, 22, 21, 3), (14, 1, 1.02, 22, 21, 2), (14, 1, 1.04, 22, 20, 1), (14, 0, .97, 22, 20, 0),
    )):
        trophy_y = (0, 0, 0, 0, 0, 16, 14, 0)[index]
        left_y = 29 + round(((trophy_y + 1 if trophy_y else 19) - 29 + lift) / height)
        pose = ace_pose("happy", arms=((6, left_y), (15 + round((hand_x - x) * height), 29 + round((hand_y - 29 + lift) / height))),
                        stride=index % 2, wag=index % 3 - 1, tuck=True)
        g = sport_place(pose, x, 29 - lift, height=height, width=1 / height)
        g = ace_racket(g, hand_x, hand_y, heading)
        if index < 4:
            ball_x, ball_y = ((25, 10), (24, 5), (26, 9), (28, 16))[index]
            g = sport_ball(sport_motion(g, min(ball_x - 2, 24), ball_y - 3, index), ball_x, ball_y, "tennis", spin=index)
        if trophy_y:
            g = sport_trophy(g, 5, trophy_y - 2)
        elif index in (4, 7):
            draw_sparkle_big(g, 5, 15 if index == 4 else 13)
        if 3 <= index <= 6:
            draw_sparkle_small(g, 28, 6 + index % 2)
        clips["ready"].append(g)

    for index, (ball_x, ball_y) in enumerate(((20, 15), (25, 21), (24, 20), (22, 17), (20, 15), (19, 14))):
        center = ["LSL", "LTL", "LWL", "LTL", "LWL", "LTL", "LWL"]
        if index == 1:
            center[3:6] = [" TL", " WL", "LTL"]
        g = sport_layer(new_grid(), 26, 17, ["WWW", *center, "LSL", "L L", "L L"])
        if index in (0, 1):
            pose = ace_pose("dizzy", arms=((7, 21), (20, 22)), tuck=True)
            g = composite(g, sport_place(pose, 10, height=1 if index == 0 else .93, width=1 if index == 0 else 1.07))
            g = ace_racket(g, 16, 22 + index, 1 if index == 0 else 2)
        else:
            g = composite(g, ace_slump(2, (27, 29, 29, 26)[index - 2]))
            g = ace_racket(g, 16, 27, 2, grip=False)
            draw_dizzy_halo(g, 10, (9, 10, 10, 9)[index - 2], index % 2)
        g = sport_ball(g, ball_x, ball_y, "tennis", spin=index)
        clips["blocked"].append(g)

    for index, height in enumerate((.97, .92, .88, .92)):
        pose = ace_pose("pant", arms=((7, 20), (23, 22)), wag=-1, tuck=True)
        g = sport_place(pose, 13, height=height, width=1 / height)
        g = ace_racket(g, 22, 22, 3)
        draw_sweat_drop(g, 26, (9, 10, 11, 10)[index])
        clips["warning"].append(g)

    for index in range(4):
        g = ace_racket(new_grid(), 11, 27, 2, grip=False)
        clips["sleeping"].append(sport_sleep(g, 5, 25, [
            "     F         LLL", "    FRF   F   LFFFD", "   FRFFF FRF  FFD FD", "  FFFFFFFFFF DFFFFD",
            "  TTTTTTTTTTUFFFFFFFFD", "  FTSTTTTTTFFFFFFFFFFD", " FFFFFFFFFFFLLFFFFFFFD", " LKKLLLLKKLLLLLLLLFFFD",
            " LLKLLKLLKLLLLLLLLFDD", "  LLLLLLKLLLDDDDDDDD", "    DDLLLLLD  DDDDD",
        ], index, 3))


def shred_tumble() -> Grid:
    return sport_layer(new_grid(), 3, 10, [
        "    DDD", "  FDDFF  F", " FFLDDFFFD", " DDDLDDFFF   DD", "  FLDDFFLLFFDDURD",
        "   FFFFFLFFFFFFFD", "   DFFLFFFFFFFDDFF", "   DFLFFFNNFFNNNFT", "    DFFFNKWKNKWKNUT",
        "     DLLNNKNNNKNFTU", "      FLLKLKLKLKTTU", "      FDLLLKKLLTTUU", "        LDLLLLFTUU",
        "          DDDDUU", "            UU",
    ])


def shred_sprawl(bottom: int, rise: bool) -> Grid:
    art = [
        "              TTTO", "             TTTTTU", "         D  OTTTTTUU", "        DRDFFFUUUTTUU",
        "     FFFDDFFFFNNFNNF", "    FLDFDFLFFNKWKNKWKD", "  DFDDDLFFLLLNNKNNKND", " FLDDLLDFFFFLLKLKLKLD",
        " DDDDDDFFFLLDLLLRKKLLD", "   DDFDDDDLLLLLDDDDFF", "     DDDD    DDDD",
    ]
    if rise:
        art.insert(4, art[4])
    return sport_layer(new_grid(), 2, bottom - len(art) + 1, art)


def shred_ride(pose: Grid, x: int, lift: int, height: float, lean: int, tilt: int, side: str, spin: int) -> Grid:
    width = 1.18 if height == .80 else 1 / height
    rider = sport_place(pose, x, 27 - lift if lift else 25, height=height, width=width, angle=lean)
    board = sport_board(new_grid(), x, 22 if lift else 27, tilt, side, spin)
    if lift:
        board_rows = [index for index, row in enumerate(board) if any(pixel != "." for pixel in row)]
        rider_rows = [index for index, row in enumerate(rider) if any(pixel != "." for pixel in row)]
        board_shift = min(30 - board_rows[-1], rider_rows[-1] + 3 - board_rows[0])
        rider_shift = min(0, board_rows[0] + board_shift - rider_rows[-1] - 3)
        assert rider_rows[0] + rider_shift >= 1
        board = shift_grid(board, 0, board_shift)
        rider = shift_grid(rider, 0, rider_shift)
    return composite(board, rider)


def build_shred(clips: Dict[str, List[Grid]]) -> None:
    clips["walk"] = build_shred_walk()
    for index, (x, height, tilt) in enumerate(((14, .96, -8), (15, 1, -4), (16, 1.04, 4), (16, .94, 8), (15, .97, 4), (14, 1.03, -4))):
        pose = shred_pose("blink" if index == 3 else "alert", tail=index % 3 - 1)
        clips["idle"].append(shred_ride(pose, x, 0, height, tilt, tilt, "top", index))

    for index, (x, lift, angle, tilt, side) in enumerate((
        (14, 0, 4, 0, "top"), (15, 0, 7, -7, "top"), (15, 3, 4, -12, "edge"), (16, 6, -5, -7, "bottom"),
        (17, 6, -4, 3, "bottom"), (17, 5, 3, 9, "edge"), (16, 2, 5, 6, "top"), (15, 0, 3, 0, "top"),
    )):
        g = sport_motion(new_grid(), 2, 23 - lift, index, dust=index == 7)
        height = (.97, .88, 1.03, 1.08, 1.08, 1.04, 1.01, .90)[index]
        pose = shred_pose(arms=((6, 17 + index % 3), (24, 17 - index % 3)), tail=index % 2, tuck=2 if lift else 0)
        clips["running"].append(composite(g, shred_ride(pose, x, lift, height, angle, tilt, side, index)))

    for index, (board_x, board_y, tilt, hand_y, height) in enumerate((
        (19, 27, 0, 23, .92), (21, 25, -7, 23, 1), (23, 22, -12, 22, 1.08),
        (23, 20, -8, 20, 1.08), (23, 22, -12, 22, 1), (21, 25, -7, 23, .92),
    )):
        pose = shred_pose("happy" if 2 <= index <= 4 else "alert", arms=((7, 20), (23, hand_y)), tail=-2)
        g = sport_place(pose, 11, 29, height=height, width=1 / height)
        g = sport_board(g, board_x, board_y, tilt, "bottom" if 2 <= index <= 4 else "top", index, short=True)
        draw_bang(g, 25, (5, 4, 3, 3, 4, 5)[index])
        clips["needs_input"].append(g)

    for index, (x, lift, angle, tilt, side) in enumerate((
        (14, 0, -3, 0, "top"), (14, 3, -6, -9, "top"), (15, 5, -7, -12, "edge"), (15, 7, -3, -6, "bottom"),
        (16, 7, 4, 5, "bottom"), (17, 4, 7, 12, "edge"), (16, 0, 0, 0, "top"), (15, 0, 0, 0, "top"),
    )):
        pose = shred_pose("happy", arms=((6, 14 + index % 3), (24, 15)), tail=index % 2, tuck=2 if lift else 0)
        height = (.88, 1.03, 1.06, 1.08, 1.08, 1.03, .80, .94)[index]
        g = shred_ride(pose, x, lift, height, angle, tilt, side, index)
        if index in (1, 2, 3, 4, 5, 6):
            draw_sparkle_big(g, 25 + index % 3, 8 + index % 4)
            draw_sparkle_small(g, 4 + index % 2, 18 - index % 4)
        if index == 6:
            g = sport_motion(g, 3, 27, index, dust=True)
        clips["ready"].append(g)

    for index, (board_x, board_y, tilt, side) in enumerate((
        (17, 27, 8, "top"), (20, 21, 14, "edge"), (23, 13, 5, "bottom"),
        (24, 16, -11, "bottom"), (24, 20, -8, "edge"), (24, 26, 3, "top"),
    )):
        g = sport_board(new_grid(), board_x, board_y, tilt, side, index, short=True)
        if index < 2:
            pose = shred_pose("dizzy", arms=((5, 18), (24, 17)), tail=1, tuck=index)
            height = .96 if index == 0 else 1.06
            g = composite(g, sport_place(pose, 13 - index, 25 - index, height=height, width=1 / height, angle=-8 - index * 5))
            draw_sparkle_big(g, 25, 10 + index)
        elif index == 2:
            g = composite(g, shred_tumble())
            draw_sparkle_small(g, 9, 8)
        else:
            g = composite(g, shred_sprawl(29 if index < 5 else 27, rise=index != 3))
            draw_dizzy_halo(g, 14, 12 if index < 5 else 10, index % 2)
        clips["blocked"].append(g)

    for index, tilt in enumerate((-6, 0, 6, 0)):
        pose = shred_pose("pant", arms=((6, 13 + index), (24, 16 - index)), tail=index % 2)
        height = (.96, .91, .88, .91)[index]
        g = shred_ride(pose, 15, 0, height, -tilt, tilt, "top", index)
        draw_sweat_drop(g, 26, (5, 6, 7, 6)[index])
        clips["warning"].append(g)

    for index in range(4):
        g = sport_board(new_grid(), 15, 27)
        clips["sleeping"].append(sport_sleep(g, 5, 25, [
            "   DDD  TTTO", "  DURD OTTTTU    DDD", "  DDFOTTTTTUU   FDLDF", " FFFFFUUUUTTTUU DDDLDF",
            " FFFFFNFFFFFNNFFLLLDF", " FFFDNNNFFFNNNDDFLLDF", " FFNKKNNFFNKKNNDDLDF", " RLNNKLLLLLNKLLFLDLDF",
            "  LLLLLKKLLLLLFFDDDF", "  DLLLLLLLLLLLDDDDD", "   DDDDDDDDDDDDDD",
        ], index, 3))


WALK_BOB = (0, -1, -2, 0, -1, -2)
WALK_STEPS = ((4, 0), (2, 0), (0, 0), (-3, 0), (-1, 2), (1, 3))


def walk_foot(x: int, phase: int) -> Tuple[int, int]:
    stride, lift = WALK_STEPS[phase % len(WALK_STEPS)]
    return x + stride, 28 - lift


def build_byte_walk() -> List[Grid]:
    frames = []
    for phase, bob in enumerate(WALK_BOB):
        frame = new_grid()
        tail_y = (13, 11, 10, 11, 13, 14)[phase]
        tail_x = (3, 3, 4, 4, 3, 3)[phase]
        sport_line(frame, (tail_x + 1, tail_y + 2), (tail_x + 1, 18 + bob), "D")
        sport_line(frame, (tail_x + 1, 18 + bob), (8, 22 + bob), "O")
        sport_line(frame, (tail_x + 2, 18 + bob), (8, 21 + bob), "D")
        stamp(frame, tail_x, tail_y, [" WW", "WWW", "OO ", "DD "])
        for hip, offset in ((10, 3), (18, 0)):
            foot_x, foot_y = walk_foot(hip, phase + offset)
            sport_arm(frame, (hip, 23 + bob), (foot_x, foot_y), "D", 1.3)
            stamp(frame, foot_x, foot_y, ["LL"])
        sport_dot(frame, 13, 21 + bob, 7 if bob == 0 else 6.5, 4 if bob == 0 else 4.5, "O")
        sport_dot(frame, 14, 23 + bob, 5.5, 2.2, "L")
        stamp(frame, 8, 18 + bob, [" D D", " D D", "  D "])
        for hip, offset in ((10, 0), (18, 3)):
            foot_x, foot_y = walk_foot(hip, phase + offset)
            sport_arm(frame, (hip, 23 + bob), (foot_x, foot_y), "O", 1.3)
            stamp(frame, foot_x, foot_y, ["WW"])
        stamp(frame, 16, 8 + bob, [
            " O     D", "OPO   DPD", "OPOO LDDD", "OOOOLOLLLO", " LODOOOODOO",
            " OOOOOOOOOO", " OODOOOKWOO", " DOOOOOKKOO", " OOOOOOEEWOP",
            "  OOOWWWWWWW", "  DOWWWWWKK", "   OWWWWW", "   BBBBB", "     Y",
        ])
        frames.append(add_outline(frame))
    return frames


def build_blob_walk() -> List[Grid]:
    return [
        make_slime_body(cx, bottom, rx, ry, tilt, eye_style="profile", blush=False, eye_dx=3)
        for cx, bottom, rx, ry, tilt in (
            (16, 28, 10.5, 8.8, 2), (15.5, 28, 9.5, 10.0, 3), (16, 26, 8.8, 11.2, 3),
            (17, 25, 8.6, 11.5, 2), (17.5, 26, 9.0, 10.6, 1), (17, 27, 9.8, 9.4, 1),
        )
    ]


def build_dunk_walk() -> List[Grid]:
    frames = []
    for phase, bob in enumerate(WALK_BOB):
        frame = new_grid()
        sport_dot(frame, 7, 23 + bob, 2.4, 2.4, "W")
        sport_arm(frame, (12, 21 + bob), (8 + (phase + 2) % 3, 22 + bob), "D", 1.6)
        sport_arm(frame, (13, 24 + bob), walk_foot(13, phase + 3), "D", 1.7)
        sport_dot(frame, 13, 22 + bob, 5.4 if bob == 0 else 4.8, 4.3 if bob == 0 else 4.8, "U")
        stamp(frame, 10, 20 + bob, [" TTTTT ", "TTTWTTT", "TTWWWTT", "TTTWTT ", " UTTTU "])
        foot_x, foot_y = walk_foot(13, phase)
        sport_arm(frame, (13, 24 + bob), (foot_x, foot_y), "F", 1.6)
        stamp(frame, foot_x, foot_y, ["LLL"])
        ear_y = 5 + bob + (0, 1, 1, 0, -1, -1)[phase]
        stamp(frame, 9, ear_y, ["      DD", "     DRD", "    DRRD", "   DDRD", "   DDD"])
        stamp(frame, 7, 4 + bob, [" FF", "FRF", "FRRF", " FRRF", "  FRRF", "   FRRF", "    FFF"])
        sport_dot(frame, 14, 14 + bob, 7.1, 6.1, "F")
        stamp(frame, 9, 10 + bob, [" LL", "L"])
        stamp(frame, 15, 12 + bob, ["   WK", "   KK", "   KK", " LLLLLLR", "RLLLLLLL", " LLLLKL", "  LLLL"])
        hand_x, hand_y = ((23, 17), (24, 19), (23, 21), (22, 22), (22, 20), (23, 17))[phase]
        sport_arm(frame, (17, 21 + bob), (hand_x, hand_y), "F", 1.6)
        put(frame, hand_x, hand_y - 1, "L")
        ball_x, ball_y, shape = (
            (26, 20, "round"), (26, 23, "tall"), (27, 26, "tall"),
            (26, 28, "flat"), (25, 25, "tall"), (25, 22, "round"),
        )[phase]
        frames.append(add_outline(sport_ball(frame, ball_x, ball_y, "basket", shape, phase, outline=False)))
    return frames


def build_kick_walk() -> List[Grid]:
    frames = []
    for phase, bob in enumerate(WALK_BOB):
        frame = new_grid()
        for foot_phase, color in ((phase + 3, "O"), (phase, "Y")):
            foot_x, foot_y = walk_foot(15, foot_phase)
            if color == "Y" and phase == 0:
                foot_x += 1
            stamp(frame, foot_x - 1, foot_y - 1, [f" {color}O", f"{color}OOO", " OO"])
        rock = (1, 1, 0, -1, -1, 0)[phase]
        sport_dot(frame, 13 + rock, 19 + bob, 7.6 if bob == 0 else 7.1, 8 if bob == 0 else 8.5, "D")
        sport_dot(frame, 12 + rock, 17 + bob, 6.8, 7.8, "F")
        sport_dot(frame, 15 + rock, 13 + bob, 6.4, 5.5, "F")
        sport_dot(frame, 17 + rock, 19 + bob, 4.7, 6.5, "L")
        sport_dot(frame, 18 + rock, 18 + bob, 3.7, 5, "W")
        stamp(frame, 10 + rock, 8 + bob, [" FLL", "LLLF"])
        stamp(frame, 17 + rock, 11 + bob, ["  LL", " WKW", " WKKW", " WW YY", " R  YOOO", "    OKO"])
        stamp(frame, 13, 23 + bob, ["  TTTTU", " TTTUU"])
        wing_x = (10, 9, 8, 7, 8, 9)[phase]
        sport_arm(frame, (12, 18 + bob), (wing_x, 22 + bob), "D", 1.5)
        put(frame, wing_x, 21 + bob, "F")
        ball_x = (25, 26, 27, 26, 25, 24)[phase]
        frames.append(add_outline(sport_ball(frame, ball_x, 27, "soccer", spin=phase // 2, outline=False)))
    return frames


def build_ace_walk() -> List[Grid]:
    frames = []
    for phase, bob in enumerate(WALK_BOB):
        frame = new_grid()
        wag = (0, -1, -2, -1, 0, 1)[phase]
        stamp(frame, 3, 15 + wag, [" LLLF", "LFFFDF", "FD  DD", "FFD  D", " FDDFF", "  FFFFFF", "    DDFF"])
        sport_arm(frame, (12, 24 + bob), walk_foot(12, phase + 3), "D", 1.6)
        sport_dot(frame, 13, 22 + bob, 5.9 if bob == 0 else 5.4, 4.5 if bob == 0 else 5, "F")
        sport_dot(frame, 16, 23 + bob, 3.4, 3.4, "L")
        foot_x, foot_y = walk_foot(13, phase)
        sport_arm(frame, (14, 24 + bob), (foot_x, foot_y), "F", 1.6)
        stamp(frame, foot_x, foot_y, ["LL"])
        stamp(frame, 14, 6 + bob, [
            "  F     D", " FRF   DRD", " FRRF DFRD", " FFFFDFFFD", " FFFFFFFFFF",
            "TTTTTTTTTTTU", "USTTTTTTTTUU", "FFFFFFFFFFFF", " FFFFLFFWKFL",
            " FFFLLLLKKFL", " DLLLLLLLLFLKK", "  DLLLLLLLLLLK", "   DLLLLLLKL", "    DLLLLLL",
        ])
        racket_y = 5 + bob + (0, 0, 1, 1, 0, -1)[phase]
        stamp(frame, 6, racket_y, [" TTT", "TWLWT", "TLWLT", "TWLWT", " TTTTU"])
        sport_line(frame, (10, racket_y + 4), (19, 19 + bob), "U")
        sport_line(frame, (16, 16 + bob), (20, 20 + bob), "O")
        sport_arm(frame, (16, 23 + bob), (19, 20 + bob), "F", 1.5)
        put(frame, 19, 19 + bob, "L")
        frames.append(add_outline(frame))
    return frames


def build_shred_walk() -> List[Grid]:
    frames = []
    for phase, (hip_x, bob, push_x, push_y) in enumerate((
        (17, 0, 14, 25), (16, 1, 9, 28), (15, 0, 5, 28),
        (16, -1, 7, 26), (17, -1, 10, 23), (18, -1, 13, 24),
    )):
        frame = new_grid()
        stamp(frame, 11, 25, ["S                S", "SSSSSSSSSSSSSSSSSS", "WWWWWWWWWWWWWWWWWW"])
        for wheel_x in (14, 24):
            stamp(frame, wheel_x, 28, ["DWD" if phase % 2 else "WDD", " NN"])
        stamp(frame, hip_x - 13, 15 + bob, [
            " FFF", "FDLDF", "FDDLDF", " FLLDDF", "  FDDDFFF", "   FLLDDFF", "    FDDDFFF", "      FFF",
        ])
        sport_arm(frame, (hip_x, 22 + bob), (push_x, push_y), "D", 1.4)
        stamp(frame, push_x - 1, push_y, ["DFF"])
        sport_arm(frame, (hip_x + 2, 22 + bob), (21, 25), "F", 1.5)
        stamp(frame, 20, 25, ["LLL"])
        sport_dot(frame, hip_x, 20 + bob, 5.6 if bob >= 0 else 5, 4 if bob >= 0 else 4.5, "F")
        sport_dot(frame, hip_x + 2, 21 + bob, 3.3, 2.6, "L")
        stamp(frame, hip_x - 5, 5 + bob, [
            "   OOOO", "  OTTTTTU", " DTTTTTTUU", "DRDTTTTTTUUUU", "DDFUUUUUTTTTTT",
            "FFFFFFFFFFFF", " FFFNNNNFFFF", " FFNNNNNNWKF", " DFFNNNNNKKL", "  FLLNNRLLLLKK",
            "  DLLLLLLLLLLK", "   DLLLLLLLL", "    DDDDDD",
        ])
        hand_x = hip_x + (8, 8, 7, 7, 8, 8)[phase]
        hand_y = (20, 21, 19, 18, 18, 19)[phase] + bob
        sport_arm(frame, (hip_x + 3, 19 + bob), (hand_x, hand_y), "F", 1.6)
        put(frame, hand_x, hand_y - 1, "L")
        frames.append(add_outline(frame))
    return frames


SPORT_PETS = (
    ("Dunk", "BASKETBALL BUNNY", build_dunk, "292037 FCF5FF FFD26F 85DDEF F294B3 E2CBF5 B294CB 34C9B1 197B83 F39B43 586881 F8E7FB"),
    ("Kick", "SOCCER PENGUIN", build_kick, "1E243B FFF6E5 FFD169 86D7F3 F3A0AB 546B98 354568 4DE1CE 238E9B F5914A 637797 C5D8E8"),
    ("Ace", "TENNIS SHIBA", build_ace, "372338 FFF9E9 E4EF72 79D6E9 F29296 F6AA61 C46A46 55CBA1 258F79 E2A447 65446D FFE4C2"),
    ("Shred", "SKATEBOARD RACCOON", build_shred, "231F35 FFF5E9 FFD476 76E5D9 FA858E ADB5CC 63718F FFAD65 B5446F FFD39B 4D5375 E3DDEF"),
)


# ---------------------------------------------------------------------------
# Manifest specs & generation
# ---------------------------------------------------------------------------

STATE_ORDER = [
    "idle",
    "running",
    "needs_input",
    "ready",
    "blocked",
    "warning",
    "sleeping",
]
SPRITE_STATE_ORDER = [*STATE_ORDER, "walk"]
WALK_FPS = 10

STATE_FPS = {
    "idle": 4,
    "running": 10,
    "needs_input": 8,
    "ready": 10,
    "blocked": 3,
    "warning": 4,
    "sleeping": 2,
    "walk": WALK_FPS,
}

EXPECTED_COUNTS = {
    "idle": 4,
    "running": 6,
    "needs_input": 4,
    "ready": 6,
    "blocked": 2,
    "warning": 2,
    "sleeping": 2,
    "walk": 6,
}

SPORT_COUNTS = dict(zip(STATE_ORDER, (6, 8, 6, 8, 6, 4, 4)), walk=EXPECTED_COUNTS["walk"])
SPORT_FPS = dict(zip(STATE_ORDER, (6, 12, 8, 10, 8, 5, 2)), walk=WALK_FPS)


def validate_palette(
    name: str, frames_by_state: Dict[str, List[Grid]], palette: Dict[str, RGBA], counts: Dict[str, int],
) -> None:
    used = set()
    assert set(frames_by_state) == set(SPRITE_STATE_ORDER), f"{name} state mismatch"
    for state, frames in frames_by_state.items():
        assert len(frames) == counts[state], f"{name}.{state} count mismatch"
        for index, frame in enumerate(frames):
            if state == "walk":
                assert all(row[0] == row[-1] == "." for row in frame) and all(
                    pixel == "." for pixel in frame[0] + frame[-1]
                ), (name, state, index)
            for row in frame:
                for ch in row:
                    if ch != ".":
                        used.add(ch)
    assert used <= palette.keys(), f"{name} has unknown colors: {used - palette.keys()}"
    assert len(used) <= 12, f"{name} uses {len(used)} colors (> 12): {used}"


def write_sprite_pet(
    pet_id: str,
    pet_name: str,
    frames_by_state: Dict[str, List[Grid]],
    palette: Dict[str, RGBA],
    counts: Dict[str, int] = EXPECTED_COUNTS,
    fps: Dict[str, int] = STATE_FPS,
) -> None:
    validate_palette(pet_id, frames_by_state, palette, counts)
    pet_dir = PETS_DIR / pet_id
    pet_dir.mkdir(parents=True, exist_ok=True)

    states_json: Dict[str, object] = {}
    for state in SPRITE_STATE_ORDER:
        frames = frames_by_state[state]
        w, h, rows = render_strip(frames, palette)
        filename = f"{state}.png"
        write_png(pet_dir / filename, w, h, rows)
        states_json[state] = {
            "frames": filename,
            "count": len(frames),
            "fps": fps[state],
            "loop": True,
        }

    manifest = {
        "id": pet_id,
        "name": pet_name,
        "kind": "sprite",
        "size": [FRAME_W, FRAME_H],
        "scale": 2,
        "states": states_json,
    }
    (pet_dir / "pet.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")


def write_ascii_pet() -> None:
    pet_dir = PETS_DIR / "tee"
    pet_dir.mkdir(parents=True, exist_ok=True)

    clip_colors = {
        "needs_input": "#FFB020",
        "blocked": "#FF5A5A",
    }

    states_json: Dict[str, object] = {}
    for state in STATE_ORDER:
        frames = TEE_STATES[state]
        assert len(frames) == EXPECTED_COUNTS[state]
        txt = "\n---\n".join("\n".join(frame) for frame in frames) + "\n"
        filename = f"{state}.txt"
        (pet_dir / filename).write_text(txt, encoding="utf-8")
        spec: Dict[str, object] = {
            "frames": filename,
            "count": len(frames),
            "fps": STATE_FPS[state],
            "loop": True,
        }
        if state in clip_colors:
            spec["color"] = clip_colors[state]
        states_json[state] = spec

    manifest = {
        "id": "tee",
        "name": "Tee",
        "kind": "ascii",
        "size": [96, 84],
        "scale": 1,
        "color": "#7CFC9A",
        "states": states_json,
    }
    (pet_dir / "pet.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")


def write_tee_preview_txt() -> None:
    lines: List[str] = [
        "T3 Pet — Tee (ASCII) Preview Sheet",
        "Base color: #7CFC9A | needs_input: #FFB020 | blocked: #FF5A5A",
        "Every frame is 7 lines x 14 columns.",
        "",
    ]
    clip_colors = {"needs_input": "#FFB020", "blocked": "#FF5A5A"}
    for state in STATE_ORDER:
        frames = TEE_STATES[state]
        color = clip_colors.get(state, "#7CFC9A")
        lines.append(f"=== {state} ({len(frames)} frames, {STATE_FPS[state]} fps, color {color}) ===")
        border = "  ".join("+" + "-" * TEE_WIDTH + "+" for _ in frames)
        lines.append(border)
        for r in range(TEE_HEIGHT):
            lines.append("  ".join("|" + frame[r] + "|" for frame in frames))
        lines.append(border)
        lines.append("")
    DOCS_DIR.mkdir(parents=True, exist_ok=True)
    (DOCS_DIR / "pets-preview-tee.txt").write_text("\n".join(lines), encoding="utf-8")


def write_preview_png(
    byte_states: Dict[str, List[Grid]],
    blob_states: Dict[str, List[Grid]],
    sports: Sequence[Tuple[str, Dict[str, List[Grid]], Dict[str, RGBA]]],
) -> None:
    scale = 4
    cell = FRAME_W * scale  # 128
    gap = 8
    label_w = 176
    pad = 24
    max_cols = 6

    tee_char_scale = 2
    tee_card_w = TEE_WIDTH * 6 * tee_char_scale + 12  # 14*12 + 12 = 180 -> wait let's fit 6 cards cleanly!
    # At scale=1 (6x8 per char), 14*6 = 84px wide, 7*9 = 63px tall -> scale=1.5? Or cell_w = 128px with 1px font?
    # Let's check: 6 * 128 + 5 * 8 = 808px for sprite strip area!
    # For Tee with 6 frames in 808px: each card can be 128px wide!
    # With 14 chars in 120px: 8px per char -> wait our font is 5x7, at scale 1 it's 6x8 (84x56), centered inside a 128x96 dark terminal card!
    tee_card_w = cell  # 128
    tee_card_h = 88

    width = pad * 2 + label_w + max_cols * cell + (max_cols - 1) * gap
    section_hdr_h = 36
    sprite_section_h = section_hdr_h + len(SPRITE_STATE_ORDER) * (cell + gap)
    tee_section_h = section_hdr_h + len(STATE_ORDER) * (tee_card_h + gap)
    roster_h = section_hdr_h + cell + 28
    height = pad * 2 + roster_h + sprite_section_h * 2 + tee_section_h + 24

    bg = hex_to_rgba("#80848C")  # mid-grey background
    card_border = hex_to_rgba("#646870")
    term_bg = hex_to_rgba("#181B22")
    label_fg = hex_to_rgba("#F5F7FA")
    sub_fg = hex_to_rgba("#E0E4EC")
    hdr_bg = hex_to_rgba("#383C46")

    canvas = Canvas(width, height, bg)
    y = pad

    canvas.fill_rect(pad, y, width - pad * 2, 28, hdr_bg)
    canvas.draw_text(pad + 10, y + 7, "SPORTS PETS - SEE FULL CONTACT SHEETS", label_fg, scale=2)
    roster_cell = (width - 2 * pad) // len(sports)
    for index, (name, states, palette) in enumerate(sports):
        center = pad + index * roster_cell + roster_cell // 2
        canvas.blit_scaled(center - cell // 2, y + section_hdr_h, states["idle"][0], palette, scale)
        canvas.draw_text(center - len(name) * 6, y + section_hdr_h + cell, name.upper(), label_fg, scale=2)
    y += roster_h

    for title, states_dict, palette in (
        ("BYTE - PIXEL CAT (32X32 @ 4X)", byte_states, BYTE_PALETTE),
        ("BLOB - PIXEL SLIME (32X32 @ 4X)", blob_states, BLOB_PALETTE),
    ):
        canvas.fill_rect(pad, y, width - pad * 2, 28, hdr_bg)
        canvas.draw_text(pad + 10, y + 7, title, label_fg, scale=2)
        y += section_hdr_h
        for state in SPRITE_STATE_ORDER:
            frames = states_dict[state]
            canvas.draw_text(pad + 4, y + 44, state.upper(), label_fg, scale=2)
            canvas.draw_text(
                pad + 4,
                y + 66,
                f"{len(frames)}F  {STATE_FPS[state]}FPS",
                sub_fg,
                scale=2,
            )
            for fi, frame in enumerate(frames):
                fx = pad + label_w + fi * (cell + gap)
                canvas.stroke_rect(fx - 1, y - 1, cell + 2, cell + 2, card_border)
                canvas.blit_scaled(fx, y, frame, palette, scale)
            y += cell + gap
        y += 12

    # Section 3: Tee (ASCII)
    canvas.fill_rect(pad, y, width - pad * 2, 28, hdr_bg)
    canvas.draw_text(pad + 10, y + 7, "TEE - ASCII TERMINAL CREATURE (7X14)", label_fg, scale=2)
    y += section_hdr_h

    tee_colors = {
        "needs_input": hex_to_rgba("#FFB020"),
        "blocked": hex_to_rgba("#FF5A5A"),
    }
    tee_default = hex_to_rgba("#7CFC9A")

    for state in STATE_ORDER:
        frames = TEE_STATES[state]
        fg = tee_colors.get(state, tee_default)
        canvas.draw_text(pad + 4, y + 24, state.upper(), label_fg, scale=2)
        canvas.draw_text(
            pad + 4,
            y + 46,
            f"{len(frames)}F  {STATE_FPS[state]}FPS",
            sub_fg,
            scale=2,
        )
        for fi, frame in enumerate(frames):
            fx = pad + label_w + fi * (tee_card_w + gap)
            canvas.fill_rect(fx, y, tee_card_w, tee_card_h, term_bg)
            canvas.stroke_rect(fx - 1, y - 1, tee_card_w + 2, tee_card_h + 2, card_border)
            # Center 14*6=84px inside 128px -> ox=22, 7*9=63px inside 88px -> oy=13
            for r, line in enumerate(frame):
                canvas.draw_text(fx + 22, y + 13 + r * 9, line, fg, scale=1)
        y += tee_card_h + gap

    write_png(DOCS_DIR / "pets-preview.png", canvas.width, canvas.height, canvas.rows)


def write_sport_preview(name: str, title: str, clips: Dict[str, List[Grid]], palette: Dict[str, RGBA]) -> None:
    scale, pad, gap, label_w, header_h = 3, 16, 6, 156, 32
    cell = FRAME_W * scale
    cols = max(SPORT_COUNTS.values())
    width = 2 * pad + label_w + cols * cell + (cols - 1) * gap
    height = 2 * pad + header_h + len(SPRITE_STATE_ORDER) * (cell + gap) - gap
    canvas = Canvas(width, height, hex_to_rgba("80848C"))
    label_fg = hex_to_rgba("F5F7FA")
    sub_fg = hex_to_rgba("E0E4EC")
    border = hex_to_rgba("646870")
    canvas.fill_rect(pad, pad, width - 2 * pad, 26, hex_to_rgba("383C46"))
    canvas.draw_text(pad + 8, pad + 6, f"{name.upper()} - {title} (32X32 @ 3X)", label_fg)
    for index, state in enumerate(SPRITE_STATE_ORDER):
        y = pad + header_h + index * (cell + gap)
        canvas.draw_text(pad + 4, y + 29, state.upper(), label_fg)
        canvas.draw_text(pad + 4, y + 50, f"{SPORT_COUNTS[state]}F  {SPORT_FPS[state]}FPS", sub_fg)
        for frame_index, frame in enumerate(clips[state]):
            x = pad + label_w + frame_index * (cell + gap)
            canvas.stroke_rect(x - 1, y - 1, cell + 2, cell + 2, border)
            canvas.blit_scaled(x, y, frame, palette, scale)
    write_png(DOCS_DIR / f"pets-preview-{name.lower()}.png", width, height, canvas.rows)


def write_friend_effects() -> None:
    frames = []
    palette = {".": (0, 0, 0, 0), "K": hex_to_rgba("483B53"), "W": hex_to_rgba("FFF5DE"),
               "D": hex_to_rgba("D4BAC6"), "Y": hex_to_rgba("FFCB53"), "R": hex_to_rgba("F56F91")}
    for phase in range(4):
        dust = new_grid()
        for index, (cx, cy, rx, ry) in enumerate(((10, 17, 8, 7), (17, 14, 9, 7), (23, 20, 7, 6), (13, 22, 8, 6))):
            shift = (index + phase) % 3 - 1
            fill_ellipse(dust, cx + shift, cy - shift, rx, ry, "D")
        for cx, cy in ((10, 15), (17, 12), (22, 18), (13, 21)):
            fill_ellipse(dust, cx, cy + phase % 2, 4, 2, "W")
        dust = add_outline(dust)
        draw_sparkle_big(dust, 7 + phase * 2, 7 - phase % 2)
        draw_sparkle_small(dust, 26 - phase, 8 + phase * 2, "Y")
        frames.append(dust)
    for phase in range(4):
        spark = new_grid()
        if phase < 3:
            draw_sparkle_big(spark, 16, 16)
        if phase > 0:
            draw_sparkle_small(spark, 14 - phase * 3, 16 - phase * 2, "Y")
            draw_sparkle_small(spark, 18 + phase * 3, 16 + phase * 2, "Y")
        frames.append(spark)
    heart = (" KK KK ", "KRRKRRK", "KRWRRRK", " KRRRK ", "  KRK  ", "   K   ")
    for phase in range(4):
        hearts = new_grid()
        if phase < 3:
            stamp(hearts, 7 - phase, 17 - phase * 4, heart)
        if phase > 0:
            stamp(hearts, 18 + phase, 18 - phase * 3, heart)
        frames.append(hearts)
    width, height, rows = render_strip(frames, palette)
    write_png(PETS_DIR.parent / "FriendEffects.png", width, height, rows)


def main() -> None:
    byte_states = {
        "idle": build_byte_idle(),
        "running": build_byte_running(),
        "needs_input": build_byte_needs_input(),
        "ready": build_byte_ready(),
        "blocked": build_byte_blocked(),
        "warning": build_byte_warning(),
        "sleeping": build_byte_sleeping(),
        "walk": build_byte_walk(),
    }
    blob_states = {
        "idle": build_blob_idle(),
        "running": build_blob_running(),
        "needs_input": build_blob_needs_input(),
        "ready": build_blob_ready(),
        "blocked": build_blob_blocked(),
        "warning": build_blob_warning(),
        "sleeping": build_blob_sleeping(),
        "walk": build_blob_walk(),
    }

    write_sprite_pet("byte", "Byte", byte_states, BYTE_PALETTE)
    write_sprite_pet("blob", "Blob", blob_states, BLOB_PALETTE)
    write_ascii_pet()
    write_tee_preview_txt()
    sports = []
    for name, title, build, colors in SPORT_PETS:
        palette = {key: hex_to_rgba(color) for key, color in zip("KWYSRFDTUONL", colors.split())}
        palette["."] = (0, 0, 0, 0)
        clips: Dict[str, List[Grid]] = {state: [] for state in SPRITE_STATE_ORDER}
        build(clips)
        for state in STATE_ORDER:
            for index, frame in enumerate(clips[state]):
                assert all(row[0] == row[-1] == "." for row in frame) and all(
                    pixel == "." for pixel in frame[0] + frame[-1]
                ), (name, state, index)
        write_sprite_pet(name.lower(), name, clips, palette, SPORT_COUNTS, SPORT_FPS)
        write_sport_preview(name, title, clips, palette)
        sports.append((name, clips, palette))
    write_preview_png(byte_states, blob_states, sports)
    write_friend_effects()
    print("Generated all seven built-in pets, friend effects, and docs/pets-preview* sheets")


if __name__ == "__main__":
    main()
