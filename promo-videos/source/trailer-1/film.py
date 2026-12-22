"""Tandem: a 30 s liquid-ink trailer. python3 film.py stills T... | render OUT.mp4"""
import os, sys, math, subprocess, functools
HERE = os.path.dirname(os.path.abspath(__file__))
import numpy as np, cv2
from PIL import Image, ImageDraw, ImageFont

W, H, FPS, LEN = 1920, 1080, 30, 30.0

def hexc(s): return (int(s[4:6], 16), int(s[2:4], 16), int(s[0:2], 16))
INK, IVORY, PAPER = hexc("141413"), hexc("FAF9F5"), hexc("F0EEE6")
CLAY, SAGE, HEATHER, OAT, NIGHT, QUIET = map(hexc, ["D97757", "BCD1CA", "CBCADB", "E3DACC", "1F1E1D", "6B6860"])

clamp = lambda x, a=0.0, b=1.0: max(a, min(b, x))
ramp = lambda t, a, b: clamp((t - a) / (b - a))
smooth = lambda x: (lambda k: k * k * k * (k * (k * 6 - 15) + 10))(clamp(x))
ease = lambda x: 1 - (1 - clamp(x)) ** 3
spring = lambda t: 0.0 if t <= 0 else 1 - math.exp(-7 * t) * math.cos(10 * t)
mix = lambda a, b, k: a + (b - a) * k

# ---------- liquid ----------
HW, HH = W // 2, H // 2
rng = np.random.default_rng(4)
def noise(cell):
    n = rng.random((HH // cell + 14, HW // cell + 14)).astype(np.float32) * 2 - 1
    return cv2.resize(n, None, fx=cell, fy=cell, interpolation=cv2.INTER_CUBIC)
NX, NY = noise(70), noise(70)
GX, GY = np.meshgrid(np.arange(HW, dtype=np.float32), np.arange(HH, dtype=np.float32))

def wob(mask, t, amp):
    if amp <= 0.2: return mask
    ox, oy = int(200 + 190 * math.sin(t * .55)), int(200 + 190 * math.cos(t * .43))
    ox, oy = min(ox, NX.shape[1] - HW), min(oy, NX.shape[0] - HH)
    ox2, oy2 = min(int(200 + 190 * math.cos(t * .61)), NY.shape[1] - HW), min(int(200 + 190 * math.sin(t * .49)), NY.shape[0] - HH)
    mx = GX + NX[oy:oy + HH, ox:ox + HW] * amp
    my = GY + NY[oy2:oy2 + HH, ox2:ox2 + HW] * amp
    return cv2.remap(mask, mx, my, cv2.INTER_LINEAR)

def P(x, y): return (int(round(x * 8)), int(round(y * 8)))   # full-res coords -> half-res, shift=4

class Ink:
    """A half-resolution mask that drops, strokes and boxes are poured into."""
    def __init__(s): s.m = np.zeros((HH, HW), np.uint8)
    def drop(s, x, y, r):
        if r > .8: cv2.circle(s.m, P(x, y), int(r * 8), 255, -1, cv2.LINE_AA, 4)
    def oval(s, x, y, rx, ry, a=0):
        if rx > 1 and ry > 1: cv2.ellipse(s.m, P(x, y), (int(rx * 8), int(ry * 8)), a, 0, 360, 255, -1, cv2.LINE_AA, 4)
    def line(s, pts, w):
        if len(pts) > 1 and w > 1: cv2.polylines(s.m, [np.array([P(*p) for p in pts], np.int32)], False, 255, max(1, int(w / 2)), cv2.LINE_AA, 4)
    def poly(s, pts): cv2.fillPoly(s.m, [np.array([P(*p) for p in pts], np.int32)], 255, cv2.LINE_AA, 4)
    def pill(s, cx, cy, w, h):
        if h < 2: return
        r = h / 2; s.line([(cx - max(0, w / 2 - r), cy), (cx + max(.5, w / 2 - r), cy)], h)

def alpha_of(mask, blur):
    if blur > .4:
        k = blur / 2
        mask = cv2.GaussianBlur(mask, (0, 0), k)
    full = cv2.resize(mask, (W, H), interpolation=cv2.INTER_LINEAR)
    width = max(14.0, min(120.0, 150 / max(blur, 1.0))) if blur > .4 else 255.0
    lut = np.clip((np.arange(256) - 127.5) * (255.0 / width) + 127.5, 0, 255).astype(np.uint8)
    return cv2.LUT(full, lut)

def paint(img, a, color, op=1.0):
    x, y, w, h = cv2.boundingRect(a)
    if not w or op <= 0: return
    roi = img[y:y + h, x:x + w]
    al = a[y:y + h, x:x + w]
    if op < 1: al = cv2.convertScaleAbs(al, alpha=op)
    a3 = cv2.merge([al, al, al])
    fg = cv2.multiply(np.full_like(roi, color), a3, scale=1 / 255)
    bg = cv2.multiply(roi, 255 - a3, scale=1 / 255)
    roi[:] = cv2.add(fg, bg)

def goo(img, ink, color, blur=14, t=0, w=0, op=1.0):
    paint(img, alpha_of(wob(ink.m, t, w), blur), color, op)

# ---------- type ----------
@functools.lru_cache(maxsize=None)
def font(name, size, wght):
    f = ImageFont.truetype(os.path.join(HERE, "..", "fonts", f"{name}.ttf"), size, layout_engine=ImageFont.Layout.RAQM if ImageFont.core.HAVE_RAQM else ImageFont.Layout.BASIC)
    axes = f.get_variation_axes()
    f.set_variation_by_axes([wght if a.get("name") in (b"Weight", "Weight") else clamp(size * .75, a["minimum"], a["maximum"]) for a in axes])
    return f

PAD = 70
@functools.lru_cache(maxsize=None)
def glyphs(s, name, size, wght):
    f = font(name, size, wght)
    l, tp, r, b = f.getbbox(s, anchor="ls")
    asc, desc = f.getmetrics()
    im = Image.new("L", (int(f.getlength(s)) + PAD * 2, asc + desc + PAD * 2), 0)
    ImageDraw.Draw(im).text((PAD, PAD + asc), s, font=f, fill=255, anchor="ls")
    return np.array(im), asc, f.getlength(s)

def stamp(img, m, x, y, color, op):
    h, w = m.shape
    x0, y0, x1, y1 = max(0, x), max(0, y), min(W, x + w), min(H, y + h)
    if x1 <= x0 or y1 <= y0: return
    paint(img[y0:y1, x0:x1], m[y0 - y:y1 - y, x0 - x:x1 - x], color, op)

def words(img, s, cx, base, size, color, t, out=None, name="serif", wght=400, stagger=.085, left=False):
    """Words that condense out of wet ink, one after another, and run off again."""
    if t <= 0: return
    f = font(name, size, wght)
    parts = s.split(" ")
    space = f.getlength(" ")
    total = sum(f.getlength(p) for p in parts) + space * (len(parts) - 1)
    x = cx if left else cx - total / 2
    for i, p in enumerate(parts):
        m, asc, adv = glyphs(p, name, size, wght)
        k = ease((t - i * stagger) / .55)
        gone = smooth((t - out - i * .03) / .35) if out is not None else 0
        q = k * (1 - gone)
        if q > 0:
            g = m
            if q < .995:
                sig = (1 - q) * size * .16
                g = cv2.GaussianBlur(m, (0, 0), max(.3, sig))
                if sig > 1.2:
                    g = cv2.LUT(g, np.clip((np.arange(256) - 100) * 3.2 + 100, 0, 255).astype(np.uint8))
                if q > .65: g = cv2.addWeighted(g, (1 - q) / .35, m, (q - .65) / .35, 0)
            stamp(img, g, int(x - PAD), int(base - asc - PAD + (1 - k) * size * .22 - gone * size * .2), color, clamp(q * 2.2))
        x += adv + space

# ---------- the mark ----------
def mark_pts(away=0.0):
    k = 1.07463; tip = 7.5225
    at = lambda u, v: (tip + (v - u) * .70710678 * k, tip - (u + v) * .70710678 * k)
    front = [at(0, 0), at(-54, 34), at(-40, 0), at(-54, -34)]
    s = 22 * math.hypot(34, 14) / 34 + away
    return front, [at(-54 - s, 34), at(-40 - s, 0), at(-54 - s, -34)], 14 * k

def mark(ink_front, ink_tail, x, y, size, away=0.0, grow=1.0):
    """x,y is the centre of the 100 x 100 square."""
    front, back, wd = mark_pts(away)
    k = size / 100 * grow
    T = lambda p: (x + (p[0] - 50) * k, y + (p[1] - 50) * k)
    fr = [T(p) for p in front]
    ink_front.poly(fr); ink_front.line(fr + fr[:2], wd * k)
    ink_tail.line([T(p) for p in back], wd * k)

def draw_mark(img, x, y, size, t, away=0.0, front=INK, tail=CLAY, blur=1.0, halo=None):
    a, b = Ink(), Ink()
    mark(a, b, x, y, size, away)
    if halo is not None:
        h = cv2.dilate(cv2.bitwise_or(a.m, b.m), cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (int(size * .08) | 1,) * 2))
        paint(img, alpha_of(h, 1), halo)
    goo(img, a, front, blur); goo(img, b, tail, blur)

def bez(p0, p1, p2, p3, a=0.0, b=1.0, n=60):
    out = []
    for i in range(n + 1):
        u = mix(a, b, i / n); v = 1 - u
        out.append(tuple(v**3 * p0[j] + 3 * v*v*u * p1[j] + 3 * v*u*u * p2[j] + u**3 * p3[j] for j in (0, 1)))
    return out

def ground(c): return np.full((H, W, 3), c, np.uint8)

# ---------- scenes (t is local) ----------
def s_birth(t):
    img = ground(PAPER)
    a, b = Ink(), Ink()
    fall = ramp(t, .15, .85); hit = t - .85
    cx, cy = 960, 430
    if hit < 0:
        y = mix(-140, cy, fall * fall)
        a.oval(cx, y, 62, 62 * (1 + .9 * fall)); b.drop(cx + 6, y - 190 * fall, 34 * fall)
        a.drop(cx - 3, y - 110 * fall, 18 * fall)
    else:
        burst = math.sin(math.pi * ramp(hit, 0, .9))
        form = smooth(ramp(t, 1.45, 2.25))
        r = 105 * (1 + .25 * math.exp(-4 * hit) * math.cos(15 * hit)) * (1 - form)
        a.drop(cx - 60 * burst, cy, r); b.drop(cx + 110 * burst, cy + 60 * burst, r * .6)
        for i in range(9):
            an = i * 2.4 + .3; d = (170 + 60 * (i % 3)) * ease(hit / .5) * (1 - smooth(ramp(t, 1.3, 2.0)))
            (a if i % 3 else b).drop(cx + math.cos(an) * d, cy + math.sin(an) * d * .75, (24 - i % 4 * 4) * (1 - ramp(t, 1.5, 2.1)))
        if form > 0:
            mark(a, b, cx, cy, 330, away=90 * (1 - spring(t - 1.7)), grow=form)
    blur = mix(18, 1.0, smooth(ramp(t, 1.8, 2.6)))
    wb = 9 * (1 - ramp(t, 1.6, 2.6))
    goo(img, a, INK, blur, t, wb); goo(img, b, CLAY, blur, t, wb)
    words(img, "Meet your second cursor.", 960, 790, 116, INK, t - 2.35, wght=380)
    words(img, "Tandem, for Mac", 960, 892, 56, QUIET, t - 3.0, name="serifi")
    return img

def s_voice(t):
    img = ground(CLAY)
    said = t > 2.55
    cx, cy = 960, 420
    talk = clamp(ramp(t, .5, .8) * (1 - ramp(t, 2.1, 2.4))) * (.55 + .3 * math.sin(t * 19) + .2 * math.sin(t * 31))
    pop = ramp(t, 2.45, 2.9)
    a = Ink()
    R = 190 * spring((t - .1) * 1.1) * (1 - ease(pop))
    a.drop(cx, cy, R * (1 + .08 * talk))
    for i in range(7):
        an = i / 7 * 2 * math.pi + t * 1.3
        d = R * (.82 + .42 * talk * (.5 + .5 * math.sin(t * 13 + i * 2.1)))
        a.drop(cx + math.cos(an) * d, cy + math.sin(an) * d, R * .27)
    if pop > 0:
        for i in range(14):
            an = i * 2.39996; d = 80 + (380 + 90 * (i % 4)) * ease(pop)
            a.drop(cx + math.cos(an) * d, cy + math.sin(an) * d * .7, (30 - (i % 5) * 4) * (1 - ramp(t, 2.6, 3.4)))
    goo(img, a, IVORY, 16, t * 2.5, 8 + 12 * talk)
    if t < 2.55: draw_mark(img, cx, cy, 170 * min(1, spring(t - .2)) * (1 - ramp(t, 2.4, 2.55)) + 1, t, away=26 * max(0, talk))
    words(img, "“Close Calculator.”", 960, 820, 128, INK, t - .7, out=2.3, name="serifi", stagger=.4)
    if said:
        words(img, "0.15 s", 960, 540, 330, IVORY, t - 2.65, wght=420)
        words(img, "Say it, and it’s done.", 960, 820, 100, INK, t - 3.1)
        words(img, "Simple commands need no model. Measured on an M1 Pro.", 960, 1010, 30, INK, t - 3.4, name="sans", stagger=.02)
    else:
        words(img, "hold right ⌘ and talk" if False else "Hold a key and talk", 960, 955, 42, IVORY, t - .5, out=2.2, name="sans")
    return img

def s_click(t):
    img = ground(NIGHT)
    bx, by = 1180, 470
    path = ((-100, 950), (500, 1040), (420, 120), (bx + 190, by + 40))
    u = smooth(ramp(t, .15, 1.35))
    tr = Ink()
    tail = max(0, u - .42 * (1 - ramp(t, 1.0, 1.7)))
    pts = bez(*path, a=tail, b=max(tail + .001, u))
    for i in range(1, len(pts)):
        tr.line(pts[i - 1:i + 1], 4 + 46 * (i / len(pts)) ** 2 * (1 - ramp(t, 1.2, 1.7)))
    goo(img, tr, CLAY, 9, t, 5)
    press = math.exp(-((t - 3.35) / .09) ** 2)
    btn = Ink()
    grow = spring(t - .5)
    btn.pill(bx, by, 460 * grow * (1 - .08 * press), 170 * grow * (1 + .06 * press))
    if t > 3.4:
        k = ease((t - 3.4) / .9)
        ring = Ink(); cv2.ellipse(ring.m, P(bx, by), (int((250 + 420 * k) * 8), int((110 + 260 * k) * 8)), 0, 0, 360, 255, max(1, int(14 * (1 - k))), cv2.LINE_AA, 4)
        goo(img, ring, CLAY, 3, t, 6, 1 - k)
    goo(img, btn, IVORY, 12, t, 4)
    if t > .8:
        label = "Sent" if t > 3.45 else "Send"
        words(img, label, bx, by + 30, 92, INK, t - (3.45 if t > 3.45 else .8), wght=500)
    # the question drips out of the button before anything is sent
    q = spring(t - 1.9) * (1 - smooth(ramp(t, 3.4, 3.75)))
    if q > 0.02:
        d = Ink()
        d.pill(bx, by + 215 * q, 540 * q, 108 * q); d.drop(bx, by + 110 * q, 26 * (1 - ramp(t, 2.1, 2.6)))
        goo(img, d, CLAY, 12, t, 4)
        words(img, "Go ahead?", bx, by + 215 * q + 17, 52, IVORY, t - 2.15, out=3.3, name="serifi")
    mx, my = pts[-1]
    if t > 2.6:
        k = smooth(ramp(t, 2.6, 3.2)) * (1 - smooth(ramp(t, 3.6, 4.1)))
        mx, my = mix(mx, bx + 300, k), mix(my, by + 180, k)
        if t > 3.25: mx, my = mix(mx, bx + 160, press), mix(my, by + 30, press)
    if u > 0: draw_mark(img, mx + 88, my + 88, 200 * (1 - .14 * press), t, away=50 * (1 - u) + 6 * math.sin(t * 4), front=IVORY if t < .9 else INK, halo=IVORY)
    words(img, "It clicks and types.", 960, 900, 112, IVORY, t - .9, out=1.75)
    words(img, "And asks before it sends.", 960, 900, 112, IVORY, t - 2.45)
    return img

def circle_path(cx, cy, rx, ry, p, start=-2.6, turns=1.08, n=140):
    return [(cx + math.cos(start + 6.283 * turns * p * i / n) * rx * (1 + .035 * math.sin(i / 9)),
             cy + math.sin(start + 6.283 * turns * p * i / n) * ry * (1 + .05 * math.cos(i / 13)) - 14 * i / n) for i in range(n + 1)]

def s_draw(t):
    img = ground(PAPER)
    # first: a hand-drawn ring round a word
    A = 1 - smooth(ramp(t, 2.3, 2.75))
    if A > 0:
        words(img, "Where do I click?", 960, 520, 150, INK, t - .15, out=2.2, wght=380)
        f = font("serif", 150, 380); total = f.getlength("Where do I click?"); x0 = 960 - total / 2
        a = x0 + f.getlength("Where do I "); w = f.getlength("click?")
        p = smooth(ramp(t, .85, 1.65))
        if p > 0:
            pts = circle_path(a + w / 2 - 6, 475, w * .66, 128, p)
            ink = Ink(); ink.line(pts, 15); ink.drop(*pts[-1], 15 * (1 - ramp(t, 1.65, 1.9)) + 6)
            goo(img, ink, CLAY, 3, t, 3, A)
            away = smooth(ramp(t, 1.6, 2.1)); draw_mark(img, mix(pts[-1][0] + 66, a + w + 130, away), mix(pts[-1][1] + 66, 640, away), 150, t, halo=PAPER)
        words(img, "It circles the answer.", 960, 900, 92, INK, t - 1.3, out=2.15)
    # then: the drops of a diagram
    d = t - 2.55
    if d > 0:
        nodes = [("Evaporation", 960, 190), ("Clouds", 1390, 430), ("Rain", 960, 670), ("Rivers", 530, 430)]
        arcs = [((1140, 190), (1290, 200), (1370, 270), (1390, 350)), ((1390, 510), (1370, 600), (1280, 660), (1140, 670)),
                ((780, 670), (630, 660), (550, 600), (530, 510)), ((530, 350), (550, 260), (640, 200), (780, 190))]
        ink = Ink()
        for i, c in enumerate(arcs):
            p = smooth(ramp(d, .25 + i * .2, .65 + i * .2))
            if p > 0:
                pts = bez(*c, b=p); ink.line(pts, 9); ink.drop(*pts[-1], 13)
        goo(img, ink, INK, 3, t, 3)
        blobs = Ink()
        for i, (s, x, y) in enumerate(nodes):
            k = spring(d - .1 - i * .2)
            blobs.pill(x, y, 340 * k, 132 * k)
        goo(img, blobs, CLAY, 14, t * 2, 7)
        for i, (s, x, y) in enumerate(nodes):
            words(img, s, x, y + 19, 58, IVORY, d - .3 - i * .2, wght=500)
        words(img, "It draws to explain.", 960, 920, 112, INK, d - .7)
    return img

def s_teach(t):
    img = ground(SAGE)
    pts = [(420, 560), (960, 330), (1500, 560)]
    c1 = ((420, 560), (560, 330), (760, 300), (960, 330)); c2 = ((960, 330), (1180, 360), (1330, 420), (1500, 560))
    ink, road = Ink(), Ink()
    p1, p2 = smooth(ramp(t, .55, 1.25)), smooth(ramp(t, 1.45, 2.15))
    if p1 > 0: road.line(bez(*c1, b=p1), 16)
    if p2 > 0: road.line(bez(*c2, b=p2), 16)
    goo(img, road, IVORY, 2, t * 1.5, 5)
    ks = [spring(t - .15), spring(t - 1.15), spring(t - 2.05)]
    for (x, y), k in zip(pts, ks): ink.drop(x, y, 112 * k)
    goo(img, ink, IVORY, 22, t * 1.5, 7)
    for i, ((x, y), k) in enumerate(zip(pts, ks)):
        if k > .3: words(img, str(i + 1), x, y + 44, 130, CLAY, t - (.2 + i * .95), wght=500)
    if t > .55:
        pos = bez(*c1, b=p1)[-1] if t < 1.45 else bez(*c2, b=max(.001, p2))[-1]
        draw_mark(img, pos[0] + 150, pos[1] + 130, 150, t, away=8 + 8 * math.sin(t * 5), halo=SAGE)
    words(img, "Or it shows you how,", 960, 850, 112, INK, t - .5)
    words(img, "and waits for you.", 960, 975, 112, INK, t - 1.7, name="serifi")
    return img

def s_models(t):
    img = ground(NIGHT)
    cx, cy = 960, 420
    names = [("Claude", -560, -160, 290), ("ChatGPT", 560, -180, 330), ("Ollama", 640, 120, 300), ("Gemini", -650, 90, 300), ("LM Studio", -340, 290, 360), ("OpenRouter", 370, 290, 390)]
    pull = smooth(ramp(t, 2.6, 3.35))
    ink = Ink(); lab = []
    core = 165 * spring(t) + 40 * pull + 10 * math.sin(t * 3)
    ink.drop(cx, cy, core)
    for i, (s, x, y, w) in enumerate(names):
        k = spring(t - .3 - i * .12)
        px = cx + x * k * (1 - pull) + 14 * math.sin(t * 1.7 + i)
        py = cy + y * k * (1 - pull) + 14 * math.cos(t * 1.5 + i * 2)
        ink.pill(px, py, w * min(k, 1.1) * (1 - .7 * pull), 112 * min(k, 1.1))
        lab.append((s, px, py, i))
    goo(img, ink, IVORY, 24, t, 6)
    for s, px, py, i in lab:
        words(img, s, px, py + 18, 56, INK, t - .55 - i * .12, out=2.3 - .55 - i * .12)
    draw_mark(img, cx, cy, 170 * min(1.05, spring(t - .25)) + 1, t, away=12 + 12 * math.sin(t * 5))
    words(img, "Bring the model you already have.", 960, 900, 96, IVORY, t - .7)
    words(img, "Or run one locally.", 960, 1000, 60, CLAY, t - 1.8, name="serifi")
    return img

def s_end(t):
    img = ground(PAPER)
    a, b = Ink(), Ink()
    g = spring(t * .9)
    mark(a, b, 960, 290, 260, away=110 * (1 - spring(t - .25)), grow=min(1.08, g))
    blur = mix(16, 1.0, smooth(ramp(t, .3, 1.1)))
    goo(img, a, INK, blur, t, 7 * (1 - ramp(t, .2, 1.0))); goo(img, b, CLAY, blur, t, 7 * (1 - ramp(t, .2, 1.0)))
    words(img, "Tandem", 960, 635, 220, INK, t - .7, wght=400)
    words(img, "Free and open source, for Mac.", 960, 740, 62, QUIET, t - 1.15, name="serifi")
    k = spring(t - 1.6)
    if k > 0:
        p = Ink(); p.pill(960, 870, 620 * k, 112 * k); goo(img, p, INK, 8, t, 3)
        words(img, "tandem.crooli.com", 960, 887, 54, IVORY, t - 1.8)
    words(img, "Interface illustrated. An independent project, not affiliated with OpenAI or Anthropic.", 960, 1035, 26, QUIET, t - 2.1, name="sans", stagger=.01)
    return img

# ---------- cuts: each new ground pours in from a point ----------
SCENES = [(0.0, s_birth, None), (4.3, s_voice, (960, 430)), (9.0, s_click, (960, -40)), (13.7, s_draw, (1180, 470)),
          (19.3, s_teach, (960, 1140)), (22.9, s_models, (1500, 560)), (26.6, s_end, (960, 420))]
POUR = .7

def pour(x, y, p, t):
    far = max(math.hypot(x - cx, y - cy) for cx in (0, W) for cy in (0, H))
    r = (far + 140) * (p ** 1.7)
    ink = Ink(); ink.drop(x, y, r)
    for i in range(11):
        an = i * 2.39996 + x; d = r * (1.0 + .16 * math.sin(i * 3 + p * 5))
        ink.drop(x + math.cos(an) * d, y + math.sin(an) * d, (30 + 16 * (i % 4)) * min(1, p * 3))
        ink.drop(x + math.cos(an + .3) * r * .9, y + math.sin(an + .3) * r * .9, r * .14)
    return alpha_of(wob(ink.m, t * 3, 34 * (1 - p * .6)), 20)

def frame(T):
    i = max(k for k, s in enumerate(SCENES) if s[0] <= T + 1e-9)
    start, fn, origin = SCENES[i]
    img = fn(T - start)
    if i and T - start < POUR:
        prev = SCENES[i - 1]
        old = prev[1](T - prev[0])
        a = pour(origin[0], origin[1], (T - start) / POUR, T)
        a3 = cv2.merge([a, a, a])
        img = cv2.add(cv2.multiply(img, a3, scale=1 / 255), cv2.multiply(old, 255 - a3, scale=1 / 255))
    return img

GRAIN = cv2.merge([np.clip(rng.normal(8, 3.2, (H, W)), 0, 16).astype(np.uint8)] * 3)
def finished(T): return cv2.subtract(cv2.add(frame(T), GRAIN), np.full((H, W, 3), 8, np.uint8))

if __name__ == "__main__":
    if sys.argv[1] == "stills":
        tiles = [cv2.resize(finished(float(t)), (640, 360), interpolation=cv2.INTER_AREA) for t in sys.argv[2:]]
        while len(tiles) % 3: tiles.append(np.zeros_like(tiles[0]))
        cv2.imwrite("stills.jpg", np.vstack([np.hstack(tiles[i:i + 3]) for i in range(0, len(tiles), 3)]))
    elif sys.argv[1] == "part":
        a, b, out = int(sys.argv[2]), int(sys.argv[3]), sys.argv[4]
        cv2.setNumThreads(1)
        ff = subprocess.Popen(["ffmpeg", "-v", "error", "-y", "-f", "rawvideo", "-pix_fmt", "bgr24", "-s", f"{W}x{H}", "-r", str(FPS), "-i", "-",
                               "-c:v", "libx264", "-preset", "veryfast", "-crf", "17", "-pix_fmt", "yuv420p", out], stdin=subprocess.PIPE)
        for n in range(a, b): ff.stdin.write(finished(n / FPS).tobytes())
        ff.stdin.close(); sys.exit(ff.wait())
