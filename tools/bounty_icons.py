"""Build the bounty board's monochrome controls and unknown-player portrait.

Run python3 tools/bounty_icons.py. Each icon has a 32 px cell with a clear
gutter. The game tints the antialiased white masks for the current theme.
"""
import math
from pathlib import Path
import struct


def stroke(*points, width=2.65):
    segments = []
    for (x, y), (a, b) in zip(points, points[1:]):
        dx, dy = a - x, b - y
        segments.append((x, y, dx, dy, dx * dx + dy * dy))

    def covers(x, y):
        for a, b, dx, dy, length in segments:
            t = max(0, min(1, ((x - a) * dx + (y - b) * dy) / length))
            if (x - a - t * dx) ** 2 + (y - b - t * dy) ** 2 <= (width / 2) ** 2:
                return True
        return False

    return covers


def ring(cx, cy, radius, width=2.65, start=0, end=360, ratio=1):
    def covers(x, y):
        dx, dy = (x - cx) / ratio, y - cy
        if abs(math.hypot(dx, dy) - radius) > width / 2:
            return False
        return end - start >= 360 or (math.degrees(math.atan2(dy, dx)) - start) % 360 <= end - start

    return covers


# Rows follow Bounty.Widgets in libs/HighgroundKit/bounty/Widgets.lua.
ICONS = (
    # Target, private, organization, shared.
    (ring(16, 16, 9.5), ring(16, 16, 1, 2.5), stroke((3, 16), (9, 16)),
     stroke((23, 16), (29, 16)), stroke((16, 3), (16, 9)), stroke((16, 23), (16, 29))),
    (ring(16, 11, 6, start=180, end=360), stroke((10, 11), (10, 14)), stroke((22, 11), (22, 14)),
     stroke((6, 14), (26, 14), (26, 27), (6, 27), (6, 14)), stroke((16, 19), (16, 22))),
    (stroke((5, 6), (27, 6), (27, 15), (24, 21), (16, 28), (8, 21), (5, 15), (5, 6)),
     stroke((11, 12), (16, 16), (21, 12)), stroke((16, 16), (16, 21))),
    (ring(16, 16, 12), ring(16, 16, 11.6, 5, ratio=0.43), stroke((5, 16), (27, 16))),
    # Gold, wallet, expiry, note.
    (ring(16, 16, 11.6, 3.2), stroke((16, 9), (21, 16), (16, 23), (11, 16), (16, 9))),
    (stroke((27, 20), (27, 26), (5, 26), (5, 10), (27, 10), (27, 16)),
     stroke((5, 10), (21, 4), (21, 9)), stroke((28, 15), (20, 15), (20, 21), (28, 21), (28, 15))),
    (ring(16, 16, 11.5), stroke((16, 9), (16, 16), (21, 19))),
    (stroke((6, 4), (26, 4), (26, 20), (19, 27), (6, 27), (6, 4)), stroke((19, 26), (19, 20), (25, 20)),
     stroke((11, 10), (21, 10)), stroke((11, 15), (18, 15))),
    # Create, claims, import, settings.
    (stroke((5, 16), (27, 16), width=3.8), stroke((16, 5), (16, 27), width=3.8)),
    (stroke((5, 5), (26, 5), (26, 28), (21, 25), (16, 28), (11, 25), (5, 28), (5, 5)),
     stroke((10, 15), (14, 19), (22, 11))),
    (stroke((4, 20), (4, 26), (28, 26), (28, 20)), stroke((16, 4), (16, 19)), stroke((9, 12), (16, 19), (23, 12))),
    (stroke((5, 10), (10, 10)), ring(14, 10, 3.5), stroke((18, 10), (27, 10)),
     stroke((5, 22), (14, 22)), ring(18, 22, 3.5), stroke((22, 22), (27, 22))),
    # Help, refresh, alert tracking, recent encounters.
    (ring(16, 16, 12), ring(16, 13, 4, start=180, end=430),
     stroke((18, 16), (16, 18)), ring(16, 22.5, 0.8, 1.8)),
    (ring(16, 16, 11, start=198, end=333), stroke((26, 5), (26, 12), (19, 12)),
     ring(16, 16, 11, start=18, end=153), stroke((6, 27), (6, 20), (13, 20))),
    (ring(16, 13, 8, start=180, end=360), stroke((8, 13), (8, 18), (5, 22), (27, 22), (24, 18), (24, 13)),
     ring(16, 24, 3, start=0, end=180), stroke((16, 4), (16, 5))),
    (ring(16, 16, 11, start=198, end=520), stroke((4, 6), (4, 13), (11, 13)), stroke((16, 10), (16, 17), (21, 20))),
)


def build():
    size, samples = 128, 4
    data = bytearray(struct.pack("<BBBHHBHHHHBB", 0, 0, 2, 0, 0, 0, 0, 0, size, size, 32, 0x28))
    for y in range(size):
        for x in range(size):
            shapes = ICONS[(y // 32) * 4 + x // 32]
            covered = sum(any(test(x % 32 + (i + 0.5) / samples, y % 32 + (j + 0.5) / samples)
                              for test in shapes) for i in range(samples) for j in range(samples))
            data.extend((255, 255, 255, round(255 * covered / samples ** 2)))
    return bytes(data)


def portrait():
    """A two-tone hood and brass trim, readable even in the small card well."""
    size, samples = 128, 4
    side = size * samples
    pixels = [None] * (side * side)

    def polygon(hex_color, *points):
        rgb = bytes.fromhex(hex_color)
        edges = list(zip(points, (*points[1:], points[0])))
        for row in range(side):
            y = (row + 0.5) / samples
            cuts = sorted(x1 + (x2 - x1) * (y - y1) / (y2 - y1)
                          for (x1, y1), (x2, y2) in edges if (y1 > y) != (y2 > y))
            for left, right in zip(cuts[::2], cuts[1::2]):
                start, end = round(left * samples), round(right * samples)
                base = row * side
                pixels[base + start:base + end] = [rgb] * (end - start)

    def mirror(hex_color, *points):
        polygon(hex_color, *points, *((size - x, y) for x, y in reversed(points)))

    # Outer cloak, folded hood, inner shadow and high collar.
    mirror("e5c28a", (64, 3), (39, 12), (25, 34), (16, 73), (23, 86), (4, 101), (0, 121), (64, 126))
    mirror("623d29", (64, 7), (42, 15), (29, 35), (20, 72), (27, 86), (8, 104), (4, 118), (64, 123))
    mirror("ad7142", (64, 8), (43, 16), (30, 36), (22, 70), (33, 54), (47, 42), (64, 38))
    polygon("cd9254", (64, 8), (43, 16), (30, 36), (26, 54), (45, 28), (62, 18))
    polygon("87512f", (65, 9), (84, 16), (99, 38), (104, 60), (82, 40), (65, 31))
    mirror("eed098", (64, 29), (45, 36), (31, 51), (24, 72), (38, 91), (64, 106))
    mirror("1e1514", (64, 34), (47, 40), (34, 54), (29, 71), (43, 90), (64, 107))
    mirror("412720", (64, 73), (42, 65), (45, 83), (64, 100))
    mirror("75422a", (64, 74), (41, 65), (47, 75), (64, 81))
    mirror("ffdd92", (42, 55), (60, 61), (52, 63), (46, 61))
    mirror("38231d", (21, 73), (48, 96), (64, 105), (64, 123), (6, 118), (8, 105), (30, 87))
    mirror("b5804e", (21, 73), (47, 92), (64, 99), (64, 107), (36, 90))
    mirror("74432b", (33, 90), (53, 105), (13, 114), (19, 102))
    mirror("d4a15b", (32, 90), (39, 96), (9, 109))
    mirror("ebc072", (64, 94), (54, 105), (64, 117))
    mirror("45291b", (64, 100), (59, 105), (64, 111))

    data = bytearray(struct.pack("<BBBHHBHHHHBB", 0, 0, 2, 0, 0, 0, 0, 0, size, size, 32, 0x28))
    for y in range(0, side, samples):
        for x in range(0, side, samples):
            block = [pixels[(y + j) * side + x + i] for j in range(samples) for i in range(samples)]
            filled = [color for color in block if color]
            data.extend(round(sum(c[channel] for c in filled) / len(filled)) if filled else 0
                        for channel in (2, 1, 0))
            data.append(round(255 * len(filled) / len(block)))
    return bytes(data)


if __name__ == "__main__":
    media = Path(__file__).resolve().parents[1] / "libs/HighgroundKit/media"
    (media / "BountyIcons.tga").write_bytes(build())
    (media / "BountyUnknown.tga").write_bytes(portrait())
