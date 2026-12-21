import { loadFont } from "@remotion/google-fonts/SourceSerif4";
import { continueRender, delayRender, staticFile } from "remotion";
import type { CSSProperties, ReactNode } from "react";

export const { fontFamily: SERIF } = loadFont("normal", { weights: ["400", "500"], subsets: ["latin"] });
export const APP = "TandemWords", SANS = "-apple-system, BlinkMacSystemFont, 'Helvetica Neue', sans-serif";
const wait = delayRender("app font");
new FontFace(APP, `url(${staticFile("fonts/NewYork.ttf")})`, { weight: "400 1000" }).load().then((f) => { (document.fonts as unknown as Set<FontFace>).add(f); continueRender(wait); });

export const C = { ink: "#141413", ivory: "#FAF9F5", night: "#1F1E1D", clay: "#D97757", quiet: "#6B6860", line: "#87857C", paper: "#F0EEE6", oat: "#E3DACC", sage: "#BCD1CA", heather: "#CBCADB" };
/** One point in the app is two pixels here. */
export const U = 2;
export const clamp = (x: number, a = 0, b = 1) => Math.min(b, Math.max(a, x));
export const ease = (x: number) => { const t = clamp(x); return 1 - (1 - t) ** 3; };
export const smooth = (x: number) => { const t = clamp(x); return t * t * t * (t * (t * 6 - 15) + 10); };
/** The spring the app's bubbles use. */
export const spring = (t: number) => (t <= 0 ? 0 : 1 - Math.exp(-9 * t) * Math.cos(15 * t));
export const soft = (t: number) => (t <= 0 ? 0 : 1 - Math.exp(-7 * t) * Math.cos(8 * t));
export const between = (t: number, a: number, b: number) => clamp((t - a) / (b - a));
export const typed = (s: string, t: number, start: number, cps = 30) => s.slice(0, Math.max(0, Math.floor((t - start) * cps)));

// The mark, with the same geometry as Emblem.swift.
const at = (u: number, v: number) => [7.5225 + (v - u) * 0.70710678 * 1.07463, 7.5225 - (u + v) * 0.70710678 * 1.07463];
const FRONT = [at(0, 0), at(-54, 34), at(-40, 0), at(-54, -34)];
const back = (away: number) => { const s = (22 * Math.hypot(34, 14)) / 34 + away; return [at(-54 - s, 34), at(-40 - s, 0), at(-54 - s, -34)]; };
const pts = (p: number[][]) => p.map((q) => q.join(",")).join(" ");
const W = 14 * 1.07463;
export const Emblem = ({ size, away = 0, front = C.ink, tail = C.clay, style }: { size: number; away?: number; front?: string; tail?: string; style?: CSSProperties }) => (
  <svg width={size} height={size} viewBox="0 0 100 100" style={{ overflow: "visible", display: "block", ...style }}>
    <polygon points={pts(FRONT)} fill={front} stroke={front} strokeWidth={W} strokeLinejoin="round" />
    <polyline points={pts(back(away))} fill="none" stroke={tail} strokeWidth={W} strokeLinejoin="round" strokeLinecap="round" />
  </svg>
);
export const Head = ({ color }: { color: string }) => <polygon points={pts(FRONT)} fill={color} stroke={color} strokeWidth={W} strokeLinejoin="round" />;
export const Tail = ({ away, color }: { away: number; color: string }) => <polyline points={pts(back(away))} fill="none" stroke={color} strokeWidth={W} strokeLinejoin="round" strokeLinecap="round" />;
export const Pointer = ({ x, y, press = 0 }: { x: number; y: number; press?: number }) => (
  <svg width={100} height={100} viewBox="0 0 100 100" style={{ position: "absolute", left: x, top: y, width: 38 * U, height: 38 * U, overflow: "visible", transform: `scale(${1 - press * 0.16})`, transformOrigin: "0 0", filter: "drop-shadow(0 2px 5px rgba(0,0,0,.35))" }}>
    <polygon points={pts(FRONT)} fill="#fff" stroke="#fff" strokeWidth={W + 8} strokeLinejoin="round" />
    <polygon points={pts(FRONT)} fill={C.clay} stroke={C.clay} strokeWidth={W} strokeLinejoin="round" />
  </svg>
);

let n = 0;
/** Shapes that run together where they are close: blur, then keep what is dense. */
export const Goo = ({ blur, color, id, children, style }: { blur: number; color: string; id: string; children: ReactNode; style?: CSSProperties }) => (
  <svg width={1920} height={1080} style={{ position: "absolute", left: 0, top: 0, overflow: "visible", ...style }}>
    <defs><filter id={id} x="-960" y="-540" width="3840" height="2160" filterUnits="userSpaceOnUse" colorInterpolationFilters="sRGB">
      <feGaussianBlur stdDeviation={blur} /><feColorMatrix values="1 0 0 0 0 0 1 0 0 0 0 0 1 0 0 0 0 0 26 -12.5" />
    </filter></defs>
    <g filter={`url(#${id})`} fill={color}>{children}</g>
  </svg>
);

const ctx = () => { const c = document.createElement("canvas").getContext("2d")!; return c; };
let pen: CanvasRenderingContext2D | undefined;
export const measure = (s: string, font: string) => { pen ??= ctx(); pen.font = font; return pen.measureText(s).width; };

/** The reply bubble, ported from Bubble.swift. */
export const Bubble = ({ lines, x, y, from, t, dark = true, id }: { lines: string[]; x: number; y: number; from: [number, number]; t: number; dark?: boolean; id: string }) => {
  if (t <= 0) return null;
  const k = U, font = `${16 * k}px ${APP}`, lh = 23 * k, px = 18 * k, py = 12 * k, total = lines.join("").length;
  const typing = Math.min(1.6, 0.12 + total / 70) * 1.25, settle = 0.55, lead = 0.16;
  const p = clamp((t - lead) / (typing - lead * 0.5)), head = p >= 1 ? total + 5 : p * (total + 5);
  let start = 0;
  const rows = lines.map((s) => { const r = { s, start }; start += s.length; return r; }).filter((r) => r.start < head || r.start === 0);
  const width = Math.max(...rows.map((r) => { const h = head - r.start; if (h >= r.s.length) return measure(r.s, font); const w = Math.floor(h), a = measure(r.s.slice(0, w), font); return a + (measure(r.s.slice(0, w + 1), font) - a) * (h - w); }));
  const opened = rows.slice(1).reduce((a, r) => a + clamp((head - r.start) / 4), 1);
  const bw = Math.max(8 * k, width) + px * 2, bh = opened * lh + py * 2, ended = Math.max(0, t - typing), resting = t >= typing + settle;
  const grown = spring(t), wobble = (ended > 0 ? Math.exp(-7 * ended) : 1) * Math.sin(t * 15) * 2.2 * k;
  const w = Math.max(4, bw * Math.min(1.05, 0.25 + 0.75 * grown) + wobble), h = Math.max(4, bh * grown - wobble);
  const dx = from[0] - x - bw / 2, dy = from[1] - y - bh / 2, far = Math.max(1, Math.hypot(dx, dy));
  const reach = 1 / Math.max(Math.abs(dx / far) / (bw / 2), Math.abs(dy / far) / (bh / 2), 0.001), gone = Math.min(1, t / 0.42);
  const out = Math.min(reach + 34 * k * (1 - gone) - 12 * k * gone, reach + 34 * k);
  const swell = (p < 1 ? Math.min(1, t / 0.2) : Math.exp(-9 * ended)) * Math.max(0, 2 - opened);
  const fill = dark ? C.night : C.ivory, ink = dark ? C.ivory : C.ink;
  return (
    <div style={{ position: "absolute", inset: 0, filter: "drop-shadow(0 1px 3px rgba(0,0,0,.1)) drop-shadow(0 12px 26px rgba(0,0,0,.17))" }}>
      {resting ? <div style={{ position: "absolute", left: x, top: y, width: bw, height: bh, borderRadius: Math.min(20 * k, bh / 2), background: fill, boxShadow: dark ? "inset 0 1px 0 rgba(255,255,255,.2)" : "inset 0 0 0 1px rgba(0,0,0,.06)" }} /> : (
        <Goo id={id} blur={5 * k} color={fill}>
          <rect x={x - wobble / 2} y={y + (bh - h) / 2} width={w} height={h} rx={Math.min(20 * k, h / 2)} />
          <circle cx={x + bw / 2 + (dx / far) * out} cy={y + bh / 2 + (dy / far) * out} r={Math.max(0, 9 * k * Math.sin(Math.PI * Math.min(1, gone * 0.85 + 0.15)))} />
          <circle cx={x + w - 9 * k + 5 * k * swell} cy={y + bh / 2 + Math.sin(t * 9) * 4 * k} r={Math.max(0, Math.min(h * 0.42, 17 * k) * swell)} />
        </Goo>)}
      {rows.map((r) => (
        <div key={r.start} style={{ position: "absolute", left: x + px, top: y + py + lh * lines.indexOf(r.s), font, lineHeight: `${lh}px`, color: ink, whiteSpace: "pre" }}>
          {[...r.s].map((c, i) => <span key={i} style={{ opacity: clamp((head - r.start - i) / 5) }}>{c}</span>)}
        </div>))}
    </div>
  );
};

const Mic = ({ on }: { on?: boolean }) => (
  <svg width={30} height={36} viewBox="0 0 15 18" fill="none" stroke={on ? C.ivory : C.quiet} strokeWidth={1.2} strokeLinecap="round"><rect x="4.7" y="1" width="5.6" height="9.4" rx="2.8" fill={on ? C.ivory : "none"} /><path d="M2 8.2c0 3.2 2.2 5 5.5 5s5.5-1.8 5.5-5M7.5 13.4v3M4.8 16.4h5.4" /></svg>
);
const shadow = "0 1px 2px rgba(0,0,0,.06), 0 12px 40px rgba(0,0,0,.14), 0 0 0 1px rgba(20,20,19,.07)";
export const Bars = ({ level, on }: { level: number; on: boolean }) => (
  <div style={{ display: "flex", gap: 5, alignItems: "center", height: 36 }}>
    {[0.5, 0.8, 1, 0.7, 0.45].map((s, i) => <i key={i} style={{ width: 6, borderRadius: 3, background: on ? C.clay : C.quiet, opacity: on ? 1 : 0.5, height: 6 + 30 * clamp(level) * s }} />)}
  </div>
);
/** The panel at the top of the screen. `small` runs from the full bar (0) to the voice bubble (1). */
export const Panel = ({ t, text = "", hint = "What should I do?", busy, small = 0, level = 0, ask = 0, question, pressed = 0, y = 52 }: { t: number; text?: string; hint?: string; busy?: boolean; small?: number; level?: number; ask?: number; question?: string; pressed?: number; y?: number }) => {
  const w = 760 - (760 - 152) * small, h = 96 - 24 * small + 156 * ask, away = busy ? (1 - Math.cos(t * 5.2)) * 6 : level * 13;
  return (
    <div style={{ position: "absolute", left: 960 - w / 2, top: y, width: w, height: h, borderRadius: Math.min(48, h / 2), background: C.ivory, boxShadow: shadow, overflow: "hidden" }}>
      <div style={{ position: "absolute", left: 24, top: 48 - 12 * small - 20, padding: 1 }}><Emblem size={38} away={away} /></div>
      <div style={{ position: "absolute", right: 24, top: 18, opacity: clamp(small * 3 - 2) }}><Bars level={level} on={level > 0} /></div>
      <div style={{ opacity: clamp(1 - small * 3) }}>
        <div style={{ position: "absolute", left: 88, top: 0, lineHeight: "94px", fontFamily: APP, fontSize: 32, color: text ? C.ink : C.quiet, whiteSpace: "pre" }}>{text || hint}{text && !busy ? <span style={{ borderRight: `2.5px solid ${C.clay}`, marginLeft: 3, opacity: Math.sin(t * 7) > -0.3 ? 1 : 0 }} /> : null}</div>
        <div style={{ position: "absolute", right: busy ? 90 : 32, top: 30 }}><Mic /></div>
        {busy ? <div style={{ position: "absolute", right: 18, top: 20, width: 56, height: 56, borderRadius: 28, background: C.clay, display: "grid", placeItems: "center" }}><i style={{ width: 17, height: 17, borderRadius: 3, background: C.ivory }} /></div> : null}
      </div>
      {ask > 0 ? <div style={{ position: "absolute", left: 88, top: 90, opacity: clamp(ask * 2 - 1) }}>
        <div style={{ fontFamily: APP, fontSize: 30, color: C.ink, lineHeight: "46px" }}>{question}</div>
        <div style={{ display: "flex", gap: 12, marginTop: 20, fontFamily: SANS, fontSize: 26, fontWeight: 500 }}>
          <span style={{ background: C.ink, color: C.ivory, borderRadius: 30, padding: "0 28px", lineHeight: "60px", opacity: 1 - pressed * 0.3, transform: `scale(${1 - pressed * 0.04})` }}>Go ahead</span>
          <span style={{ background: "rgba(20,20,19,.06)", color: C.ink, borderRadius: 30, padding: "0 28px", lineHeight: "60px" }}>Don’t</span>
        </div></div> : null}
    </div>
  );
};

export const Window = ({ x, y, w, h, title, show = 1, children, style }: { x: number; y: number; w: number; h: number; title: string; show?: number; children?: ReactNode; style?: CSSProperties }) => show <= 0.001 ? null : (
  <div style={{ position: "absolute", left: x, top: y, width: w, height: h, borderRadius: 24, background: "#fff", boxShadow: "0 0 0 1px rgba(20,20,19,.08), 0 26px 70px rgba(20,20,19,.13)", overflow: "hidden", transform: `scale(${0.86 + 0.14 * show})`, opacity: clamp(show * 1.6), ...style }}>
    <div style={{ height: 68, display: "flex", alignItems: "center", gap: 13, padding: "0 26px", borderBottom: "1px solid rgba(20,20,19,.07)", fontFamily: SANS, fontWeight: 600, fontSize: 25, color: C.ink }}>
      {[0, 1, 2].map((i) => <i key={i} style={{ width: 20, height: 20, borderRadius: 10, background: "#E4E1D8" }} />)}<span style={{ marginLeft: 16 }}>{title}</span>
    </div>{children}
  </div>
);

/** Words that rise into place one after another. */
export const Say = ({ text, t, out = 99, y = 916, size = 76, color = C.ink, x = 0, w = 1920 }: { text: string; t: number; out?: number; y?: number; size?: number; color?: string; x?: number; w?: number }) => (
  <div style={{ position: "absolute", left: x, width: w, top: y, textAlign: "center", fontFamily: SERIF, fontWeight: 400, fontSize: size, lineHeight: 1.14, letterSpacing: "-0.028em", color, whiteSpace: "pre-wrap" }}>
    {text.split(/(\n)/).map((part, j) => part === "\n" ? <br key={j} /> : part.split(" ").map((word, i) => {
      const a = ease((t - (i + j * 2) * 0.07) / 0.65), b = smooth((t - out) / 0.35);
      return <span key={`${j}${i}`} style={{ display: "inline-block", marginRight: "0.24em", opacity: a * (1 - b), transform: `translateY(${(1 - a) * 34 - b * 18}px)`, filter: a < 1 ? `blur(${(1 - a) * 6}px)` : undefined }}>{word}</span>;
    }))}
  </div>
);

export const curve = (p: number[][], closed = true) => {
  const n = p.length; let d = `M${p[0]}`;
  for (let i = 0; i < (closed ? n : n - 1); i++) { const a = closed ? p[(i + n - 1) % n] : p[Math.max(i - 1, 0)], b = p[i], c = p[(i + 1) % n], e = closed ? p[(i + 2) % n] : p[Math.min(i + 2, n - 1)]; d += `C${b[0] + (c[0] - a[0]) / 6},${b[1] + (c[1] - a[1]) / 6} ${c[0] - (e[0] - b[0]) / 6},${c[1] - (e[1] - b[1]) / 6} ${c}`; }
  return d + (closed ? "Z" : "");
};
export const wobbly = (cx: number, cy: number, r: number, t: number, amount = 0.07) => curve(Array.from({ length: 28 }, (_, i) => { const a = (i / 28) * Math.PI * 2, k = 1 + amount * (Math.sin(a * 3 + t * 5) * 0.6 + Math.sin(a * 5 - t * 4) * 0.4); return [cx + Math.cos(a) * r * k, cy + Math.sin(a) * r * k]; }));
export const Draw = ({ d, p, color = C.clay, width = 5, halo }: { d: string; p: number; color?: string; width?: number; halo?: boolean }) => p <= 0 ? null : (<>
  {halo ? <path d={d} pathLength={1} strokeDasharray={`${p} 2`} fill="none" stroke="rgba(255,255,255,.85)" strokeWidth={width + 6} strokeLinecap="round" /> : null}
  <path d={d} pathLength={1} strokeDasharray={`${p} 2`} fill="none" stroke={color} strokeWidth={width} strokeLinecap="round" strokeLinejoin="round" /></>);
