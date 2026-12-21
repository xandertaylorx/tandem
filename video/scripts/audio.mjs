// The whole soundtrack, made from sine waves and noise, so there is nothing to license.
import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
const cuts = JSON.parse(readFileSync(new URL("../src/cuts.ts", import.meta.url), "utf8").match(/CUTS = (\[.*?\])/)[1]);
const length = 51, SR = 48000, N = length * SR, TAU = Math.PI * 2;
const dry = [new Float32Array(N), new Float32Array(N)], wet = new Float32Array(N);
let seed = 7; const rnd = () => ((seed = (seed * 1664525 + 1013904223) >>> 0) / 2147483648 - 1);
const hz = (m) => 440 * 2 ** ((m - 69) / 12);
function add(at, dur, gain, pan, send, f) {
  const a = Math.floor(at * SR), n = Math.floor(dur * SR), l = Math.cos((pan + 1) * Math.PI / 4), r = Math.sin((pan + 1) * Math.PI / 4);
  for (let i = 0; i < n && a + i < N; i++) { if (a + i < 0) continue; const s = f(i / SR) * gain; dry[0][a + i] += s * l; dry[1][a + i] += s * r; wet[a + i] += s * send; }
}
const pluck = (at, m, g = 0.16, pan = 0) => { const f = hz(m); add(at, 2.6, g, pan, 0.55, (t) => Math.min(1, t * 160) * (Math.exp(-2.6 * t) * Math.sin(TAU * f * t) + 0.32 * Math.exp(-5 * t) * Math.sin(TAU * 2 * f * t) + 0.1 * Math.exp(-11 * t) * Math.sin(TAU * 3.01 * f * t))); };
const pad = (at, dur, notes, g = 0.028) => notes.forEach((m, k) => { const f = hz(m); add(at, dur + 1.6, g, k % 2 ? 0.5 : -0.5, 0.5, (t) => Math.min(1, t / 1.5) * Math.min(1, Math.max(0, (dur + 1.6 - t) / 1.6)) * (Math.sin(TAU * f * t + 0.6 * Math.sin(t * 0.9 + k)) + 0.5 * Math.sin(TAU * f * 1.003 * t) + 0.18 * Math.sin(TAU * 2 * f * t))); });
const bass = (at, m, g = 0.13) => { const f = hz(m); add(at, 1.9, g, 0, 0.08, (t) => Math.min(1, t * 60) * Math.exp(-1.9 * t) * (Math.sin(TAU * f * t) + 0.25 * Math.sin(TAU * 2 * f * t))); };
const drop = (at, g = 0.2, up = 1, pan = 0) => { let ph = 0; add(at, 0.3, g, pan, 0.5, (t) => { ph += TAU * (330 * up + 620 * up * Math.min(1, t / 0.07)) / SR; return Math.min(1, t * 400) * Math.exp(-20 * t) * Math.sin(ph); }); };
const tick = (at, g = 0.035, pan = 0) => { let y = 0; add(at, 0.03, g, pan, 0.12, (t) => { const x = rnd(); y += 0.45 * (x - y); return Math.exp(-190 * t) * (y + 0.4 * Math.sin(TAU * 1900 * t)); }); };
const click = (at, g = 0.1) => { tick(at, g); tick(at + 0.075, g * 0.6); };
const swell = (at, g = 0.05) => { let y = 0, z = 0; add(at - 0.12, 1.0, g, 0, 0.6, (t) => { const e = Math.sin(Math.PI * Math.min(1, t / 1.0)) ** 2, k = 0.02 + 0.09 * e; y += k * (rnd() - y); z += k * (y - z); return e * z * 7; }); };
const pen = (at, dur, g = 0.03) => { let y = 0, z = 0; add(at, dur, g, 0.2, 0.15, (t) => { const x = rnd(); y += 0.3 * (x - y); z += 0.05 * (y - z); return Math.sin(Math.PI * t / dur) * (0.7 + 0.3 * Math.sin(t * 40)) * (y - z); }); };
const chime = (at, notes, g = 0.11) => notes.forEach((m, i) => pluck(at + i * 0.085, m, g, (i - 1) * 0.3));

// Music: a slow turn through four warm chords, 80 beats a minute.
const beat = 0.75, bar = beat * 4, chords = [[50, 57, 61, 64, 66], [47, 54, 57, 62, 66], [43, 55, 59, 62, 66], [45, 52, 57, 61, 64]], order = [0, 2, 3, 1, 4, 2];
for (let b = 0; b * bar < length - 4; b++) {
  const c = chords[b % 4], at = 1.35 + b * bar; pad(at - 0.6, bar, c.slice(1).map((m) => m)); if (b > 0) { bass(at, c[0] - 12); bass(at + beat * 2.5, c[0] - 12, 0.07); }
  const busy = b > 0 && b < 15; for (let i = 0; i < (busy ? 6 : 3); i++) pluck(at + i * beat * (busy ? 0.5 : 1) + (i > 3 && busy ? beat * 0.5 : 0), c[order[i] % 5] + 12, (busy ? 0.07 : 0.085) * (0.8 + 0.2 * ((i * 7) % 3)), Math.sin(b * 3 + i) * 0.5);
}
// What happens on screen.
const [intro, voice, ask, work, draw, game, models, end] = cuts;
cuts.slice(1).forEach((t) => swell(t, 0.06));
const keys = (at, n, cps) => { for (let i = 0; i < n; i++) if (i % 2 === 0 || i % 5 === 1) tick(at + i / cps, 0.03 + 0.012 * ((i * 7) % 3), ((i * 3) % 5) / 10 - 0.2); };
drop(intro + 0.6, 0.26, 0.6); drop(intro + 0.85, 0.12, 1.1, 0.4); chime(intro + 1.35, [74, 78, 81], 0.12);
click(voice + 0.6, 0.12); click(voice + 2.6, 0.08); drop(voice + 2.78, 0.16, 0.7); chime(voice + 3.05, [69, 74], 0.09);
keys(ask + 0.5, 30, 30); pen(ask + 2.3, 0.55, 0.05); drop(ask + 2.78, 0.2);
keys(work + 0.4, 23, 30); click(work + 2.3); keys(work + 2.6, 44, 36); drop(work + 4.35, 0.12, 0.8); click(work + 5.6, 0.12); click(work + 6.18); drop(work + 6.48, 0.2); chime(work + 6.6, [74, 81], 0.09);
keys(draw + 0.3, 30, 34); for (let i = 0; i < 4; i++) { drop(draw + 1.72 + i * 0.24, 0.12, 0.8 + i * 0.13); pen(draw + 1.9 + i * 0.24, 0.35, 0.03); }
keys(draw + 3.5, 26, 36); for (let i = 0; i < 4; i++) pluck(draw + 4.85 + i * 0.12, 81 - i * 3, 0.09); keys(draw + 6.4, 19, 34); pen(draw + 7.3, 0.6, 0.05); pen(draw + 7.9, 0.5, 0.04); pen(draw + 8.3, 0.45, 0.03);
[[0.75, 1], [1.1, 0], [1.75, 1], [2.1, 0], [2.65, 1], [3.0, 0], [3.6, 1]].forEach(([t, x], i) => { pen(game + t, 0.24, 0.05); pluck(game + t, x ? 62 + [0, 0, 4, 0, 7, 0, 12][i] : 57, 0.1, x ? 0.2 : -0.2); });
drop(game + 4.02, 0.2); chime(game + 4.05, [74, 78, 81, 86], 0.1);
for (let i = 0; i < 6; i++) drop(models + 0.5 + i * 0.13, 0.12, 0.7 + i * 0.09, i % 2 ? 0.4 : -0.4); drop(models + 3.75, 0.22, 0.45); swell(models + 3.0, 0.05);
drop(end + 0.4, 0.16, 0.6); chime(end + 2.95, [62, 69, 74, 78, 81], 0.11);

// A small warm room.
const room = (spread) => { const combs = [1557, 1617, 1491, 1422, 1277, 1356].map((n) => ({ b: new Float32Array(n + spread), i: 0, s: 0 })), all = [556, 441, 341].map((n) => ({ b: new Float32Array(n + spread), i: 0 }));
  return (x) => { let o = 0; for (const c of combs) { const y = c.b[c.i]; c.s = y * 0.65 + c.s * 0.35; c.b[c.i] = x + c.s * 0.84; c.i = (c.i + 1) % c.b.length; o += y; } for (const a of all) { const y = a.b[a.i]; a.b[a.i] = o + y * 0.5; a.i = (a.i + 1) % a.b.length; o = y - o * 0.5; } return o / 6; }; };
const rooms = [room(0), room(23)]; let peak = 0;
for (let i = 0; i < N; i++) { const t = i / SR, fade = Math.min(1, (length - t) / 2.2) ; for (const c of [0, 1]) { const s = Math.tanh((dry[c][i] + rooms[c](wet[i]) * 0.55) * 1.15) * Math.max(0, fade); dry[c][i] = s; peak = Math.max(peak, Math.abs(s)); } }
const out = Buffer.alloc(44 + N * 4); out.write("RIFF", 0); out.writeUInt32LE(36 + N * 4, 4); out.write("WAVEfmt ", 8); out.writeUInt32LE(16, 16); out.writeUInt16LE(1, 20); out.writeUInt16LE(2, 22); out.writeUInt32LE(SR, 24); out.writeUInt32LE(SR * 4, 28); out.writeUInt16LE(4, 32); out.writeUInt16LE(16, 34); out.write("data", 36); out.writeUInt32LE(N * 4, 40);
for (let i = 0; i < N; i++) for (const c of [0, 1]) out.writeInt16LE(Math.round(dry[c][i] / peak * 0.8 * 32767), 44 + i * 4 + c * 2);
mkdirSync(new URL("../public/audio/", import.meta.url), { recursive: true }); writeFileSync(new URL("../public/audio/tandem.wav", import.meta.url), out); console.log("peak before level", peak.toFixed(2));
