#!/usr/bin/env python3
"""Generate built-in pet art assets (Byte, Blob, Tee) and preview sheets for T3 Pet.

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

STATE_FPS = {
    "idle": 4,
    "running": 10,
    "needs_input": 8,
    "ready": 10,
    "blocked": 3,
    "warning": 4,
    "sleeping": 2,
}

EXPECTED_COUNTS = {
    "idle": 4,
    "running": 6,
    "needs_input": 4,
    "ready": 6,
    "blocked": 2,
    "warning": 2,
    "sleeping": 2,
}


def validate_palette(name: str, frames_by_state: Dict[str, List[Grid]], palette: Dict[str, RGBA]) -> None:
    used = set()
    for state, frames in frames_by_state.items():
        assert len(frames) == EXPECTED_COUNTS[state], f"{name}.{state} count mismatch"
        for frame in frames:
            for row in frame:
                for ch in row:
                    if ch != ".":
                        used.add(ch)
    assert len(used) <= 12, f"{name} uses {len(used)} colors (> 12): {used}"


def write_sprite_pet(
    pet_id: str,
    pet_name: str,
    frames_by_state: Dict[str, List[Grid]],
    palette: Dict[str, RGBA],
) -> None:
    validate_palette(pet_id, frames_by_state, palette)
    pet_dir = PETS_DIR / pet_id
    pet_dir.mkdir(parents=True, exist_ok=True)

    states_json: Dict[str, object] = {}
    for state in STATE_ORDER:
        frames = frames_by_state[state]
        w, h, rows = render_strip(frames, palette)
        filename = f"{state}.png"
        write_png(pet_dir / filename, w, h, rows)
        states_json[state] = {
            "frames": filename,
            "count": len(frames),
            "fps": STATE_FPS[state],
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
    sprite_section_h = section_hdr_h + len(STATE_ORDER) * (cell + gap)
    tee_section_h = section_hdr_h + len(STATE_ORDER) * (tee_card_h + gap)
    height = pad * 2 + sprite_section_h * 2 + tee_section_h + 24

    bg = hex_to_rgba("#80848C")  # mid-grey background
    card_border = hex_to_rgba("#646870")
    term_bg = hex_to_rgba("#181B22")
    label_fg = hex_to_rgba("#F5F7FA")
    sub_fg = hex_to_rgba("#E0E4EC")
    hdr_bg = hex_to_rgba("#383C46")

    canvas = Canvas(width, height, bg)
    y = pad

    for title, states_dict, palette in (
        ("BYTE - PIXEL CAT (32X32 @ 4X)", byte_states, BYTE_PALETTE),
        ("BLOB - PIXEL SLIME (32X32 @ 4X)", blob_states, BLOB_PALETTE),
    ):
        canvas.fill_rect(pad, y, width - pad * 2, 28, hdr_bg)
        canvas.draw_text(pad + 10, y + 7, title, label_fg, scale=2)
        y += section_hdr_h
        for state in STATE_ORDER:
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


def main() -> None:
    byte_states = {
        "idle": build_byte_idle(),
        "running": build_byte_running(),
        "needs_input": build_byte_needs_input(),
        "ready": build_byte_ready(),
        "blocked": build_byte_blocked(),
        "warning": build_byte_warning(),
        "sleeping": build_byte_sleeping(),
    }
    blob_states = {
        "idle": build_blob_idle(),
        "running": build_blob_running(),
        "needs_input": build_blob_needs_input(),
        "ready": build_blob_ready(),
        "blocked": build_blob_blocked(),
        "warning": build_blob_warning(),
        "sleeping": build_blob_sleeping(),
    }

    write_sprite_pet("byte", "Byte", byte_states, BYTE_PALETTE)
    write_sprite_pet("blob", "Blob", blob_states, BLOB_PALETTE)
    write_ascii_pet()
    write_tee_preview_txt()
    write_preview_png(byte_states, blob_states)
    print("Generated byte, blob, tee, docs/pets-preview.png, and docs/pets-preview-tee.txt")


if __name__ == "__main__":
    main()
