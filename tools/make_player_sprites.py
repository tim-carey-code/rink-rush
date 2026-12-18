#!/usr/bin/env python3
"""Draws the top-down hockey player sprite sheets for Rink Rush.

Original procedural art (no external assets). Run from the repo root:
    python3 tools/make_player_sprites.py
Writes assets/sprites/team0.png and team1.png.

Every frame faces +x (right). The game rotates each sprite to the player's
facing. Coordinates below are world units (same units as sim.gd, a skater's
body radius is 20); a frame covers 96x96 world units at 2 px per unit, with
the player's centre in the middle of the frame.
"""
import math
import os
from PIL import Image, ImageDraw, ImageFilter

FRAME_PX = 192          # one frame on the sheet
WORLD = 96.0            # world units across one frame
SS = 4                  # supersampling factor
K = FRAME_PX / WORLD * SS
C = WORLD / 2.0

SKATER_FRAMES = ["glide", "stride_a", "stride_b", "stride_c", "stride_d",
                 "windup", "follow", "check", "down"]
GOALIE_FRAMES = ["stance", "butterfly", "glove"]

TEAMS = [
    # jersey, dark (pants/helmet/gloves), trim
    {"jersey": (47, 127, 214), "dark": (22, 52, 96), "trim": (245, 247, 250), "accent": (255, 216, 92)},
    {"jersey": (226, 98, 47), "dark": (40, 30, 28), "trim": (245, 247, 250), "accent": (40, 30, 28)},
]
SKATE = (25, 25, 28)
BLADE = (200, 210, 220)
STICK = (34, 34, 38)
TAPE = (250, 250, 250)
SKIN_VISOR = (150, 205, 235)
OUTLINE = (12, 18, 26)


def P(x, y):
    return ((C + x) * K, (C + y) * K)


class Pen:
    def __init__(self):
        self.img = Image.new("RGBA", (int(FRAME_PX * SS), int(FRAME_PX * SS)), (0, 0, 0, 0))
        self.d = ImageDraw.Draw(self.img)

    def ellipse(self, cx, cy, rx, ry, fill, rot=0.0):
        if rot == 0.0:
            x0, y0 = P(cx - rx, cy - ry)
            x1, y1 = P(cx + rx, cy + ry)
            self.d.ellipse([x0, y0, x1, y1], fill=fill)
            return
        pts = []
        for i in range(48):
            a = 2 * math.pi * i / 48
            x, y = rx * math.cos(a), ry * math.sin(a)
            c, s = math.cos(rot), math.sin(rot)
            pts.append(P(cx + x * c - y * s, cy + x * s + y * c))
        self.d.polygon(pts, fill=fill)

    def circle(self, cx, cy, r, fill):
        self.ellipse(cx, cy, r, r, fill)

    def line(self, pts, w, fill, round_ends=True):
        px = [P(x, y) for x, y in pts]
        self.d.line(px, fill=fill, width=max(1, int(w * K)), joint="curve")
        if round_ends:
            for x, y in (pts[0], pts[-1]):
                self.circle(x, y, w / 2.0, fill)

    def poly(self, pts, fill):
        self.d.polygon([P(x, y) for x, y in pts], fill=fill)

    def rect(self, cx, cy, hx, hy, fill, rot=0.0, radius=0.0):
        """Rotated rectangle centred on (cx, cy) with half sizes hx, hy."""
        c, s = math.cos(rot), math.sin(rot)
        pts = []
        if radius <= 0:
            corners = [(-hx, -hy), (hx, -hy), (hx, hy), (-hx, hy)]
        else:
            corners = []
            r = min(radius, hx, hy)
            for (ox, oy, a0) in [(hx - r, hy - r, 0), (-hx + r, hy - r, 90), (-hx + r, -hy + r, 180), (hx - r, -hy + r, 270)]:
                for i in range(7):
                    a = math.radians(a0 + 90 * i / 6)
                    corners.append((ox + r * math.cos(a), oy + r * math.sin(a)))
        for x, y in corners:
            pts.append((cx + x * c - y * s, cy + x * s + y * c))
        self.poly(pts, fill)

    def finish(self):
        """Downsample and add a dark outline so players read on white ice."""
        img = self.img
        alpha = img.split()[3]
        grow = alpha.filter(ImageFilter.MaxFilter(int(1.4 * K) | 1))
        outline = Image.new("RGBA", img.size, OUTLINE + (0,))
        outline.putalpha(grow.point(lambda a: 235 if a > 20 else 0))
        out = Image.alpha_composite(outline, img)
        return out.resize((FRAME_PX, FRAME_PX), Image.LANCZOS)


def skate(pen, x, y, ang=0.0):
    pen.rect(x, y, 7.5, 2.6, SKATE, rot=ang, radius=2.4)
    c, s = math.cos(ang), math.sin(ang)
    pen.line([(x - 8.5 * c, y - 8.5 * s), (x + 8.5 * c, y + 8.5 * s)], 0.9, BLADE)


def stick(pen, hand, heel, toe):
    pen.line([hand, heel], 2.6, STICK)
    pen.line([heel, toe], 3.2, STICK)
    # white tape on the blade
    tx = heel[0] + (toe[0] - heel[0]) * 0.25
    ty = heel[1] + (toe[1] - heel[1]) * 0.25
    pen.line([(tx, ty), toe], 2.6, TAPE)


def shade(col, f):
    return tuple(max(0, min(255, int(c * f))) for c in col[:3])


def leg(pen, team, hip, foot):
    """Pant leg + shin from the hip down to a skate (seen from above)."""
    t = TEAMS[team]
    pen.line([hip, foot], 7.4, OUTLINE)
    pen.line([hip, foot], 6.0, t["dark"])


def arm(pen, team, shoulder, hand):
    t = TEAMS[team]
    pen.line([shoulder, hand], 7.4, OUTLINE)
    pen.line([shoulder, hand], 6.0, shade(t["jersey"], 0.86))
    # white cuff stripe near the glove
    cx = shoulder[0] + (hand[0] - shoulder[0]) * 0.68
    cy = shoulder[1] + (hand[1] - shoulder[1]) * 0.68
    ex = shoulder[0] + (hand[0] - shoulder[0]) * 0.80
    ey = shoulder[1] + (hand[1] - shoulder[1]) * 0.80
    pen.line([(cx, cy), (ex, ey)], 6.0, t["trim"], round_ends=False)
    pen.circle(hand[0], hand[1], 3.6, t["dark"])


def torso(pen, team, dx=0.0, dy=0.0, rot=0.0):
    t = TEAMS[team]
    # shoulders + chest as one rounded shape, jersey colour with a rim shade
    c, s = math.cos(rot), math.sin(rot)
    dark = shade(t["jersey"], 0.72)
    pen.ellipse(dx, dy, 10.5, 16.0, dark, rot)
    for side in (-1, 1):
        sx, sy = 1.0 * c - side * 11.5 * s, 1.0 * s + side * 11.5 * c
        pen.circle(dx + sx, dy + sy, 6.5, dark)
    pen.ellipse(dx + 0.6 * c, dy + 0.6 * s, 9.0, 14.6, t["jersey"], rot)
    for side in (-1, 1):
        sx, sy = 1.6 * c - side * 11.0 * s, 1.6 * s + side * 11.0 * c
        pen.circle(dx + sx, dy + sy, 5.2, t["jersey"])
        # shoulder-pad highlight
        pen.circle(dx + sx + 0.8, dy + sy, 2.6, shade(t["jersey"], 1.18))
    # white yoke stripe across the shoulders (behind the helmet)
    a = (-4.0, -15.0)
    b = (-4.0, 15.0)
    rp = lambda p: (dx + p[0] * c - p[1] * s, dy + p[0] * s + p[1] * c)
    pen.line([rp(a), rp((-6.5, 0.0)), rp(b)], 2.6, t["trim"])


def helmet(pen, team, x, y, rot=0.0):
    t = TEAMS[team]
    pen.circle(x, y, 8.4, t["dark"])
    c, s = math.cos(rot), math.sin(rot)
    # visor across the front
    pts = []
    for i in range(13):
        a = -1.05 + 2.1 * i / 12
        pts.append((x + 8.4 * math.cos(a + rot), y + 8.4 * math.sin(a + rot)))
    for i in range(12, -1, -1):
        a = -0.95 + 1.9 * i / 12
        pts.append((x + 5.4 * math.cos(a + rot), y + 5.4 * math.sin(a + rot)))
    pen.poly(pts, SKIN_VISOR)
    # centre stripe front to back
    pen.line([(x - 6.8 * c, y - 6.8 * s), (x + 3.5 * c, y + 3.5 * s)], 1.8, t["trim"])
    # little highlight
    pen.circle(x - 2.0 * c + 2.5 * s, y - 2.0 * s - 2.5 * c, 1.4, (255, 255, 255, 120))


def draw_skater(team, frame):
    t = TEAMS[team]
    pen = Pen()
    sway = 0.0
    # --- skates and pants ---
    if frame in ("glide", "windup", "follow"):
        skate(pen, 1, -7, 0.05)
        skate(pen, 3, 7, -0.05)
    elif frame == "stride_a":          # left leg pushing back and out
        skate(pen, -15, -15, 0.45)
        leg(pen, team, (-4, -5), (-13, -13))
        skate(pen, 4, 5, -0.05)
        sway = 1.5
    elif frame == "stride_c":          # right leg pushing back and out
        skate(pen, 4, -5, 0.05)
        skate(pen, -15, 15, -0.45)
        leg(pen, team, (-4, 5), (-13, 13))
        sway = -1.5
    elif frame in ("stride_b", "stride_d"):  # legs passing under the body
        skate(pen, -1, -6, 0.1)
        skate(pen, 4, 6, -0.1)
    elif frame == "check":
        skate(pen, -14, -12, 0.3)
        leg(pen, team, (-4, -4), (-12, -11))
        skate(pen, 0, 9, -0.2)
    if frame == "down":
        # sprawled on the ice: legs out to the side, stick knocked loose
        skate(pen, -16, 12, 1.1)
        skate(pen, -6, 20, 0.6)
        stick(pen, (14, -20), (30, -4), (32, 4))
        pen.ellipse(-8, 9, 8, 6, t["dark"], 0.6)
        torso(pen, team, 0, 0, 0.9)
        arm(pen, team, (6, -9), (14, -16))
        arm(pen, team, (-8, 10), (2, 20))
        helmet(pen, team, 6, -6, 0.9)
        return pen.finish()

    pen.ellipse(-3 + (0 if frame != "check" else -2), sway * 0.5, 7.5, 11.5, t["dark"])

    # --- stick, arms, torso, helmet per pose ---
    if frame == "windup":
        rot = 0.35                       # shoulders open up, stick pulled back
        stick(pen, (2, 13), (-14, 28), (-18, 21))
        torso(pen, team, -1, 1, rot)
        arm(pen, team, (-3, 12), (2, 13))
        arm(pen, team, (5, -10), (-3, 17))
        helmet(pen, team, 3, 0, 0.2)
    elif frame == "follow":
        rot = -0.35                      # shoulders turned through the shot
        stick(pen, (9, 3), (27, -10), (28, -19))
        torso(pen, team, 1, -1, rot)
        arm(pen, team, (6, 10), (9, 3))
        arm(pen, team, (-2, -12), (15, -4))
        helmet(pen, team, 4, -1, -0.2)
    elif frame == "check":
        rot = -0.5                       # lead shoulder driving forward
        stick(pen, (2, 12), (16, 18), (19, 12))
        torso(pen, team, 3, 0, rot)
        arm(pen, team, (9, -8), (10, 4))
        arm(pen, team, (-3, 13), (4, 13))
        helmet(pen, team, 6, -1, -0.3)
    else:
        stick(pen, (5, 11), (22, 8), (24, -2))
        torso(pen, team, 0, sway, 0.0)
        arm(pen, team, (2, 12.5 + sway), (5, 11))
        arm(pen, team, (3, -11.5 + sway), (14, 9))
        helmet(pen, team, 3, sway * 0.7, 0.0)
    return pen.finish()


def goalie_pad(pen, team, x, y, hx, hy, rot=0.0):
    t = TEAMS[team]
    pen.rect(x, y, hx, hy, t["trim"], rot, radius=2.5)
    c, s = math.cos(rot), math.sin(rot)
    # two team-colour bands across each pad
    for f in (-0.35, 0.35):
        ox, oy = x - f * hy * s, y + f * hy * c
        pen.rect(ox, oy, hx * 0.92, 1.2, t["jersey"], rot)


def draw_goalie(team, frame):
    t = TEAMS[team]
    pen = Pen()
    if frame == "butterfly":
        goalie_pad(pen, team, 8, -22, 5.5, 13, 0.12)
        goalie_pad(pen, team, 8, 22, 5.5, 13, -0.12)
    else:
        goalie_pad(pen, team, 14, -8, 5.5, 7.0)
        goalie_pad(pen, team, 14, 8, 5.5, 7.0)
    # goalie stick: wide paddle held by the blocker (+y side)
    if frame == "butterfly":
        pen.line([(10, 18), (25, 4)], 3.4, STICK)
        pen.line([(25, 4), (26, -9)], 4.0, STICK)
        pen.line([(25.5, -2), (26, -9)], 3.4, TAPE)
    else:
        pen.line([(10, 20), (23, 10)], 3.4, STICK)
        pen.line([(23, 10), (24, -5)], 4.0, STICK)
        pen.line([(23.5, 2), (24, -5)], 3.4, TAPE)
    # chest protector under the jersey
    pen.ellipse(-1, 0, 13.0, 19.0, shade(t["jersey"], 0.72))
    for side in (-1, 1):
        pen.circle(0, side * 14.0, 8.0, shade(t["jersey"], 0.72))
    pen.ellipse(-0.4, 0, 11.6, 17.6, t["jersey"])
    for side in (-1, 1):
        pen.circle(0.6, side * 13.6, 6.8, t["jersey"])
        pen.circle(1.4, side * 13.6, 3.0, shade(t["jersey"], 1.18))
    pen.line([(-6, -18), (-8.5, 0), (-6, 18)], 3.0, t["trim"])
    # blocker (+y) and catching glove (-y)
    pen.line([(0, 15), (8, 20)], 8.4, OUTLINE)
    pen.line([(0, 15), (8, 20)], 7.0, shade(t["jersey"], 0.86))
    pen.rect(10, 22, 6.0, 4.0, t["trim"], 0.5, radius=1.5)
    pen.rect(10, 22, 4.6, 2.6, t["jersey"], 0.5, radius=1.0)
    gx, gy = (14, -15) if frame == "glove" else (8, -21)
    pen.line([(0, -15), (gx - 2, gy + 2)], 8.4, OUTLINE)
    pen.line([(0, -15), (gx - 2, gy + 2)], 7.0, shade(t["jersey"], 0.86))
    pen.circle(gx, gy, 7.2, t["trim"])
    pen.circle(gx + 1.2, gy, 4.4, t["jersey"])
    pen.line([(gx + 1.2, gy - 4.0), (gx + 1.2, gy + 4.0)], 0.8, t["trim"], round_ends=False)
    pen.line([(gx - 2.8, gy), (gx + 5.2, gy)], 0.8, t["trim"], round_ends=False)
    # mask: white with a cage at the front and a team stripe
    pen.circle(3, 0, 8.6, t["trim"])
    pen.line([(-5, 0), (6, 0)], 2.2, t["jersey"])
    for a in (-0.7, -0.25, 0.25, 0.7):
        pen.line([(3 + 4.5 * math.cos(a), 4.5 * math.sin(a)), (3 + 8.8 * math.cos(a), 8.8 * math.sin(a))], 0.9, (60, 60, 66))
    pen.line([(9.5, -5.5), (11.6, 0), (9.5, 5.5)], 0.9, (60, 60, 66), round_ends=False)
    return pen.finish()


def main():
    root = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "assets", "sprites")
    os.makedirs(root, exist_ok=True)
    cols = max(len(SKATER_FRAMES), len(GOALIE_FRAMES))
    for team in (0, 1):
        sheet = Image.new("RGBA", (cols * FRAME_PX, 2 * FRAME_PX), (0, 0, 0, 0))
        for i, f in enumerate(SKATER_FRAMES):
            sheet.paste(draw_skater(team, f), (i * FRAME_PX, 0))
        for i, f in enumerate(GOALIE_FRAMES):
            sheet.paste(draw_goalie(team, f), (i * FRAME_PX, FRAME_PX))
        path = os.path.join(root, "team%d.png" % team)
        sheet.save(path, optimize=True)
        print("wrote", os.path.normpath(path))


if __name__ == "__main__":
    main()
