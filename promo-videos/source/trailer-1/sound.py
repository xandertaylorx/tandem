"""Soundtrack: soft pad, felt plucks, water drops and pours, all synthesised."""
import numpy as np, wave
SR, LEN = 48000, 30.0
N = int(SR * LEN); L = np.zeros(N); R = np.zeros(N); rng = np.random.default_rng(1)
def add(t, s, g=1.0, pan=0.0):
    i = int(t * SR); n = min(len(s), N - i)
    if n <= 0: return
    L[i:i+n] += s[:n] * g * (1 - max(0, pan)); R[i:i+n] += s[:n] * g * (1 + min(0, pan))
T = lambda d: np.arange(int(d * SR)) / SR
hz = lambda m: 440 * 2 ** ((m - 69) / 12)
def pluck(m, d=1.6):
    t = T(d); f = hz(m)
    return (np.sin(2*np.pi*f*t) + .28*np.sin(4*np.pi*f*t)*np.exp(-t*7) + .09*np.sin(6*np.pi*f*t)*np.exp(-t*12)) * np.exp(-t*3.4) * np.minimum(1, t/.006)
def pad(ms, d):
    t = T(d); s = 0
    for m in ms:
        for det in (-.07, .07):
            s = s + np.sin(2*np.pi*hz(m+det)*t) + .12*np.sin(4*np.pi*hz(m+det)*t)
    env = np.minimum(1, t/1.2) * np.minimum(1, (d-t)/1.2)
    return s * env / (2*len(ms))
def drop(f=420, d=.22):
    t = T(d); ph = 2*np.pi*np.cumsum(f*(1+2.2*(t/d)**2))/SR
    return np.sin(ph) * np.exp(-t*20) * np.minimum(1, t/.004)
def pour(d=.8):
    t = T(d); n = rng.standard_normal(len(t))
    k = 120; n = np.convolve(n, np.ones(k)/k, 'same'); n = np.convolve(n, np.ones(40)/40, 'same')
    return n / np.abs(n).max() * np.sin(np.pi*t/d) ** 3
def thump():
    t = T(.5); return np.sin(2*np.pi*np.cumsum(90*np.exp(-t*9)+42)/SR) * np.exp(-t*9) * np.minimum(1, t/.003)
# Dmaj9 - Bm7 - Gmaj7 - A, one chord every 3.75 s
chords = [[50,57,61,64],[47,54,57,62],[43,50,54,59],[45,52,57,61]]
for i in range(8):
    add(i*3.75, pad(chords[i % 4], min(4.6, LEN - i*3.75)), .16)
arp = [0, 2, 3, 1, 2, 3, 1, 2]
for k in range(int((26.5 - 4.5) / .5)):
    t = 4.5 + k*.5; c = chords[int(t // 3.75) % 4]
    add(t, pluck(c[arp[k % 8]] + 12), .075 if k % 2 == 0 else .05, .35 if k % 2 else -.35)
    if k % 4 == 0: add(t, thump(), .2); add(t, pluck(c[0] - 12, 1.2), .09)
add(.85, thump(), .55); add(.85, drop(300), .35)
for i, t in enumerate([1.0, 1.12, 1.27]): add(t, drop(520 + 160*i), .14, (-1)**i * .4)
for t, m in [(2.35, 74), (2.45, 78), (2.55, 81), (2.7, 85)]: add(t, pluck(m), .1)
for t in [4.3, 9.0, 13.7, 19.3, 22.9, 26.6]:
    add(t, pour(.9), .26); add(t + .05, drop(240, .3), .2)
add(6.75, drop(380), .5)
for i in range(6): add(6.8 + i*.05, drop(600 + 110*i), .08, (-1)**i * .6)
add(6.95, pluck(86), .16); add(7.05, pluck(90), .12)
add(10.9, drop(330, .3), .3)
add(12.35, thump(), .5); add(12.35, drop(700, .1), .25); add(12.45, pluck(81), .14); add(12.55, pluck(86), .12)
for i in range(4): add(16.25 + i*.2 + .05, drop(440 + 70*i), .22, [0, .5, 0, -.5][i])
for i, t in enumerate([19.45, 20.45, 21.35]): add(t, pluck([74, 78, 81][i]), .18); add(t, drop(420 + 90*i), .2)
for i in range(6): add(23.2 + i*.12, drop(480 + 60*i), .15, (-1)**i * .5)
add(25.5, thump(), .35)
for t, m in [(27.3, 74), (27.42, 78), (27.54, 81), (27.66, 85), (28.2, 86)]: add(t, pluck(m, 2.3), .13)
# a little room around it
for x in (L, R):
    dry = x.copy()
    for ms, g in [(97, .22), (151, .16), (233, .12), (347, .08)]:
        n = int(ms*SR/1000); x[n:] += dry[:-n]*g
fade = np.minimum(1, (LEN - np.arange(N)/SR) / 1.2)
a = np.stack([L*fade, R*fade], 1); a *= .84 / np.abs(a).max()
w = wave.open('sound.wav', 'wb'); w.setnchannels(2); w.setsampwidth(2); w.setframerate(SR); w.writeframes((a*32767).astype('<i2').tobytes()); w.close()
