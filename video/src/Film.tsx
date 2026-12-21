import type { ReactNode } from "react";
import { AbsoluteFill, Audio, staticFile, useCurrentFrame } from "remotion";
import { APP, Bubble, Head, Tail, C, Draw, Emblem, Goo, Panel, Pointer, SANS, SERIF, Say, Window, between, clamp, curve, ease, smooth, soft, typed, wobbly } from "./kit";
import { CUTS, LENGTH } from "./cuts";
export { LENGTH };

const Svg = ({ children }: { children: ReactNode }) => <svg width={1920} height={1080} style={{ position: "absolute", inset: 0, overflow: "visible" }}>{children}</svg>;
const mid = (a: number, b: number, k: number) => a + (b - a) * k;
const talk = (t: number, a: number, b: number) => (t < a || t > b ? 0 : clamp(0.55 + 0.32 * Math.sin(t * 17) + 0.22 * Math.sin(t * 29 + 1)) * clamp((t - a) * 8) * clamp((b - t) * 8));

const Intro = ({ t }: { t: number }) => {
  const fall = between(t, 0.1, 0.62), y = mid(-120, 430, fall * fall), hit = t - 0.62, join = smooth(between(t, 0.95, 1.5));
  const r = 74 * (hit < 0 ? 1 : 1 + 0.35 * Math.exp(-5 * hit) * Math.cos(16 * hit)), split = hit > 0 ? soft(hit * 1.1) * (1 - join) : 0;
  const grow = soft((t - 1.15) * 1.25), melt = smooth(between(t, 1.2, 1.75)), settled = between(t, 1.9, 1.95), away = (1 - soft((t - 1.3) * 1.2)) * 26;
  const place = `translate(${960 - 110 * grow},${430 - 110 * grow})scale(${Math.max(0.001, 2.2 * grow)})`;
  return <AbsoluteFill style={{ background: C.paper }}>
    {settled < 1 ? <>
      <Goo id="i1" blur={mid(16, 1.2, melt)} color={C.clay}><circle cx={mid(960 + split * 130, 1002, join)} cy={mid(y, 476, join)} r={melt > 0.8 ? 0 : r * 0.7 * (1 - melt)} /><circle cx={960 + split * 210} cy={y - split * 40 * Math.sin(t * 5)} r={24 * split} /><g transform={place}><Tail away={away} color={C.clay} /></g></Goo>
      <Goo id="i2" blur={mid(16, 1.2, melt)} color={C.ink}><ellipse cx={mid(960 - split * 70, 920, join)} cy={mid(y, 390, join)} rx={r * (hit < 0 ? 0.86 : 1) * (1 - melt)} ry={r * (hit < 0 ? 1.2 : 2 - r / 74) * (1 - melt)} /><circle cx={960 - split * 190} cy={y + split * 30 * Math.sin(t * 6)} r={26 * split} /><g transform={place}><Head color={C.ink} /></g></Goo></> :
      <div style={{ position: "absolute", left: 850, top: 320 }}><Emblem size={220} away={away} /></div>}
    <Say text="Meet Tandem." t={t - 1.6} out={1.0} y={630} size={104} />
    <Say text="A second cursor for your Mac." t={t - 3.0} y={630} size={104} />
  </AbsoluteFill>;
};

const Lines = ({ rows, y = 0 }: { rows: number[]; y?: number }) => <>{rows.map((w, i) => <i key={i} style={{ position: "absolute", left: 44, top: y + i * 44, width: w, height: 16, borderRadius: 8, background: "#ECE9E0" }} />)}</>;
const Voice = ({ t }: { t: number }) => {
  const small = smooth(between(t, 0.55, 0.95)), said = ["Open", "Notes", "and", "close", "Safari"], go = 2.75;
  const shut = 1 - smooth(between(t, go + 0.18, go + 0.5)), open = t > go ? soft((t - go) * 1.2) : 0, held = t > 0.6 && t < 2.6;
  return <AbsoluteFill style={{ background: C.sage }}>
    <Window x={250} y={230} w={900} h={580} title="Safari" show={shut} style={{ transformOrigin: "50% 110%" }}>
      <div style={{ position: "absolute", left: 44, top: 108, width: 812, height: 250, borderRadius: 16, background: "#E9E5DA", overflow: "hidden" }}><Svg><path d={curve([[-60, 250], [120, 120], [290, 190], [480, 70], [690, 170], [900, 90], [900, 400], [-60, 400]])} fill="#C9D9D2" /><circle cx={640} cy={78} r={30} fill={C.clay} opacity={0.75} /></Svg></div>
      <Lines rows={[620, 740, 480]} y={396} />
    </Window>
    <Window x={mid(900, 560, smooth(between(t, go + 0.35, go + 1)))} y={230} w={800} h={580} title="Notes" show={open} style={{ transformOrigin: "50% 100%" }}>
      <div style={{ padding: "36px 48px", fontFamily: SANS, color: C.ink }}><b style={{ fontSize: 44, letterSpacing: "-.02em" }}>Kitchen notes</b>{["Start the dough the night before", "Weigh the flour, not the cups", "Warm water, not hot", "Save some for Thursday"].map((s) => <p key={s} style={{ fontSize: 30, margin: "30px 0 0", color: "#55534D" }}>{s}</p>)}</div>
    </Window>
    <Panel t={t} small={small} level={talk(t, 0.9, 2.6)} />
    <div style={{ position: "absolute", left: 420, top: 896, width: 104, height: 104, borderRadius: 22, background: C.ivory, boxShadow: held ? "0 2px 0 #b9c6c0" : "0 11px 0 #a9bab3, 0 18px 30px rgba(0,0,0,.12)", transform: `translateY(${held ? 9 : 0}px)`, display: "grid", placeItems: "center", fontFamily: SANS, fontSize: 48, color: C.ink, opacity: ease(between(t, 0.15, 0.5)) * (1 - between(t, 3.3, 3.6)) }}>⌘</div>
    <div style={{ position: "absolute", left: 566, top: 902, fontFamily: SERIF, fontSize: 74, letterSpacing: "-.028em", color: C.ink, opacity: 1 - between(t, 3.3, 3.6) }}>{said.map((w, i) => { const a = ease((t - 1.0 - i * 0.27) / 0.3); return <span key={w} style={{ display: "inline-block", marginRight: ".24em", opacity: a, transform: `translateY(${(1 - a) * 16}px)` }}>{i === 0 ? "“" : ""}{w}{i === 4 ? ".”" : ""}</span>; })}</div>
    <Say text="Hold a key, say it, done." t={t - 3.65} y={902} />
  </AbsoluteFill>;
};

const Ask = ({ t }: { t: number }) => {
  const q = "Where do I turn on Night Shift?", sent = 1.75, busy = t > sent && t < 2.35, r = { x: 1086, y: 624, w: 236, h: 62 };
  const hug = `M${r.x},${r.y - 14}h${r.w}a45,45 0 0 1 0,90h${-r.w}a45,45 0 0 1 0,-90h30`;
  return <AbsoluteFill style={{ background: C.oat }}>
    <Window x={430} y={214} w={1060} h={600} title="Displays" show={soft((t - 0.1) * 1.4)}>
      <div style={{ position: "absolute", left: 0, top: 68, bottom: 0, width: 300, background: "#F7F5EF", borderRight: "1px solid rgba(20,20,19,.07)", fontFamily: SANS, fontSize: 27, color: C.ink, padding: 18, boxSizing: "border-box" }}>{["General", "Appearance", "Displays", "Sound", "Battery", "Keyboard"].map((s) => <div key={s} style={{ padding: "15px 22px", borderRadius: 13, marginBottom: 6, background: s === "Displays" ? "rgba(20,20,19,.08)" : undefined }}>{s}</div>)}</div>
      <div style={{ position: "absolute", left: 336, right: 36, top: 104, fontFamily: SANS, fontSize: 27, color: C.ink }}>
        {[["Brightness", 0.7], ["Text size", 0.45]].map(([s, k]) => <div key={s} style={{ display: "flex", justifyContent: "space-between", alignItems: "center", height: 92, borderBottom: "1px solid rgba(20,20,19,.07)" }}>{s}<span style={{ width: 320, height: 9, borderRadius: 5, background: `linear-gradient(90deg,#B0AEA5 ${+k * 100}%,#E8E6DC 0)` }} /></div>)}
        <div style={{ display: "flex", justifyContent: "space-between", alignItems: "center", height: 92, borderBottom: "1px solid rgba(20,20,19,.07)" }}>Refresh rate<span style={{ color: C.quiet }}>ProMotion</span></div>
      </div>
      <div style={{ position: "absolute", left: r.x - 430 - 20, top: r.y - 214, width: r.w + 40, height: r.h, borderRadius: 14, background: "#F0EEE6", display: "grid", placeItems: "center", fontFamily: SANS, fontSize: 27, color: C.ink }}>Night Shift…</div>
    </Window>
    <Svg><Draw d={hug} p={smooth(between(t, 2.3, 2.85))} halo width={5} /></Svg>
    <Bubble id="a1" lines={["It’s here, under Displays."]} x={1210} y={742} from={[1210, 700]} t={t - 2.75} />
    <Panel t={t} text={t < sent ? typed(q, t, 0.5) : ""} hint={busy ? "Thinking…" : "What should I do?"} busy={busy} />
    <Say text="Ask where, and it circles it." t={t - 3.1} y={902} />
  </AbsoluteFill>;
};

const Work = ({ t }: { t: number }) => {
  const q = "Tell Sam Thursday works", sent = 1.35, reply = "Hi Sam, Thursday works for me. See you then.";
  const ask = smooth(between(t, 4.3, 4.65)) * (1 - smooth(between(t, 5.75, 6.0))), press = clamp(1 - Math.abs(t - 5.6) * 9), gone = t > 6.15;
  const go = smooth(between(t, 1.65, 2.2)), next = smooth(between(t, 3.95, 4.35)), final = smooth(between(t, 5.75, 6.1));
  const px = mid(mid(1500, 1398, go), 1352, next), py = mid(mid(900, 326, go), 716, next), click = clamp(1 - Math.abs(t - 2.3) * 9) + clamp(1 - Math.abs(t - 6.18) * 9);
  const status = t < sent ? "" : t < 1.6 ? "Thinking…" : t < 2.45 ? "Click “Reply”" : t < 4.2 ? "Type “Hi Sam, Thursday works for…”" : t < 5.8 ? "Waiting for you" : t < 6.3 ? "Click “Send”" : "What should I do?";
  const open = soft((t - 2.35) * 1.5), hand = smooth(between(t, 4.75, 5.4));
  return <AbsoluteFill style={{ background: C.heather }}>
    <Window x={430} y={214} w={1060} h={610} title="Mail" show={soft((t - 0.1) * 1.4)}>
      <div style={{ position: "absolute", right: 26, top: 84, padding: "0 26px", lineHeight: "52px", borderRadius: 12, background: click > 0.3 && t < 3 ? "#DDD9CC" : "#F0EEE6", fontFamily: SANS, fontSize: 25, color: C.ink }}>Reply</div>
      <div style={{ position: "absolute", left: 44, top: 96, fontFamily: SANS, color: C.ink, display: "flex", gap: 22 }}><span style={{ width: 72, height: 72, borderRadius: 36, background: C.sage, display: "grid", placeItems: "center", fontSize: 32, fontWeight: 600 }}>S</span><div><b style={{ fontSize: 29 }}>Sam</b><p style={{ margin: "7px 0 0", fontSize: 28, color: "#55534D" }}>Are you free to look at the oven on Thursday?</p></div></div>
      {t > 2.35 ? <div style={{ position: "absolute", left: 44, right: 44, top: 236, height: 326, borderRadius: 18, boxShadow: "inset 0 0 0 2px rgba(20,20,19,.09)", transform: `scaleY(${clamp(open, 0, 1.03)}) translateY(${gone ? -60 * ease((t - 6.15) / 0.45) : 0}px)`, opacity: gone ? 1 - ease((t - 6.15) / 0.4) : 1, transformOrigin: "50% 0", fontFamily: SANS, fontSize: 30, color: C.ink, padding: 32, boxSizing: "border-box" }}>{typed(reply, t, 2.6, 36)}<span style={{ position: "absolute", right: 24, bottom: 24, background: C.ink, color: C.ivory, borderRadius: 14, padding: "0 34px", lineHeight: "62px", fontSize: 27, fontWeight: 500 }}>Send</span></div> : null}
    </Window>
    {t > 1.6 && t < 6.6 ? <div style={{ opacity: clamp((t - 1.6) * 6) * clamp((6.6 - t) * 5) }}><Pointer x={px + final * 0} y={py} press={click} /></div> : null}
    <Panel t={t} text={typed(q, t, 0.4) && t < sent ? typed(q, t, 0.4) : ""} hint={status || "What should I do?"} busy={t > sent && t < 6.35} ask={ask} question="Click “Send” in Mail?" pressed={press} />
    {t > 4.7 && t < 6 ? <svg width={44} height={60} viewBox="0 0 22 30" style={{ position: "absolute", left: mid(1240, 748, hand), top: mid(560, 246, hand), opacity: clamp((t - 4.7) * 8) * clamp((6 - t) * 6), transform: `scale(${1 - press * 0.12})`, transformOrigin: "0 0", filter: "drop-shadow(0 2px 3px rgba(0,0,0,.3))" }}><path d="M2 2v20l5-4.6 3.4 8 3.6-1.5-3.4-7.8H17z" fill="#111" stroke="#fff" strokeWidth={1.7} strokeLinejoin="round" /></svg> : null}
    <Bubble id="w1" lines={["Sent to Sam."]} x={840} y={560} from={[960, 700]} t={t - 6.45} />
    <Say text="It clicks and types for you." t={t - 1.5} out={2.7} y={902} />
    <Say text="And asks before it sends." t={t - 4.6} y={902} />
  </AbsoluteFill>;
};

const Sheet = ({ x, y, w, h, title, show, children }: { x: number; y: number; w: number; h: number; title: string; show: number; children?: ReactNode }) => show <= 0 ? null : (
  <div style={{ position: "absolute", left: x, top: y, width: w, height: h, borderRadius: 32, background: C.ivory, boxShadow: "0 0 0 1px rgba(0,0,0,.08), 0 2px 4px rgba(0,0,0,.08), 0 12px 34px rgba(0,0,0,.15)", opacity: clamp(show * 1.5), transform: `scale(${0.94 + 0.06 * show})` }}>
    <div style={{ position: "absolute", left: 36, top: 30, fontFamily: APP, fontWeight: 600, fontSize: 32, color: C.ink }}>{title}</div>
    <svg width={40} height={40} style={{ position: "absolute", right: 20, top: 20 }}><circle cx={20} cy={20} r={20} fill="rgba(20,20,19,.08)" /><path d="M14 14l12 12M26 14L14 26" stroke={C.quiet} strokeWidth={2.6} strokeLinecap="round" /></svg>
    {children}
  </div>);
const Label = ({ x, y, s, o = 1, size = 28 }: { x: number; y: number; s: string; o?: number; size?: number }) => <text x={x} y={y} textAnchor="middle" fontFamily={APP} fontWeight={500} fontSize={size} fill={C.ink} opacity={o}>{s}</text>;
const Notes = ({ show = 1 }: { show?: number }) => <Window x={250} y={214} w={1420} h={620} title="Notes" show={show}><div style={{ padding: "34px 46px", fontFamily: SANS, color: C.ink }}><b style={{ fontSize: 42, letterSpacing: "-.02em" }}>Geography</b><div style={{ position: "relative" }}><div style={{ position: "absolute", left: -44, top: 46 }}><Lines rows={[420, 480, 360, 450, 300, 470, 380, 250]} /></div></div></div></Window>;

const Draws = ({ t }: { t: number }) => {
  const steps = [["Evaporation", 1220, 386], ["Clouds", 1470, 536], ["Rain", 1220, 686], ["Rivers", 970, 536]] as const, a = t - 1.55, b = t - 4.6, c = t - 7.3;
  const q = t < 1.4 ? typed("Draw how the water cycle works", t, 0.3, 34) : t > 3.5 && t < 4.45 ? typed("Now chart my monthly costs", t, 3.5, 36) : t > 6.4 && t < 7.15 ? typed("And sketch me a mug", t, 6.4, 34) : "";
  const offA = 1 - smooth(between(t, 4.4, 4.6)), offB = 1 - smooth(between(t, 7.0, 7.2)), bars = [["Rent", 900], ["Food", 300], ["Travel", 140], ["Fun", 85]] as const;
  const arcs = ["M1338,394Q1448,420 1466,484", "M1466,588Q1448,652 1338,680", "M1102,680Q992,652 974,588", "M974,484Q992,420 1102,394"], heads = [[1466, 484, 75], [1338, 680, 166], [974, 588, 256], [1102, 394, -14]];
  const busy = (t > 1.4 && t < 1.7) || (t > 4.45 && t < 4.75) || (t > 7.15 && t < 7.45);
  return <AbsoluteFill style={{ background: C.paper }}>
    <Notes show={soft((t - 0.05) * 1.4)} />
    {a > 0 && offA > 0 ? <div style={{ opacity: offA }}><Sheet x={820} y={244} w={800} h={526} title="The water cycle" show={ease(a / 0.25)} /><Svg>
      {arcs.map((d, i) => { const p = smooth((a - 0.35 - i * 0.24) / 0.35), [x, y, r] = heads[i]; return <g key={d}><Draw d={d} p={p} color={C.line} width={3.6} />{p > 0.95 ? <path d="M-15,-10L0,0L-15,10" transform={`translate(${x},${y})rotate(${r})`} fill="none" stroke={C.line} strokeWidth={3.6} strokeLinecap="round" strokeLinejoin="round" /> : null}</g>; })}
      {steps.map(([s, x, y], i) => { const p = a - 0.15 - i * 0.24, k = soft(p * 1.5); return p > 0 ? <g key={s} transform={`translate(${x},${y})scale(${k})`} opacity={clamp(p * 6)}><rect x={-106} y={-40} width={212} height={80} rx={22} fill="#F3DFD5" stroke={C.clay} strokeWidth={2.8} /><Label x={0} y={10} s={s} size={30} /></g> : null; })}</Svg></div> : null}
    {b > 0 && offB > 0 ? <div style={{ opacity: offB }}><Sheet x={850} y={226} w={770} h={510} title="Monthly costs" show={ease(b / 0.25)} /><Svg><path d="M886,660H1584" stroke={C.line} strokeWidth={2.4} />
      {bars.map(([s, v], i) => { const g = soft((b - 0.2 - i * 0.12) * 1.3), h = (v / 900) * 290 * g, x = 974 + i * 174; return b > 0.2 + i * 0.12 ? <g key={s}><path d={`M${x - 54},660v${-Math.max(0, h - 16)}q0,-16 16,-16h76q16,0 16,16v${Math.max(0, h - 16)}z`} fill="#F3DFD5" stroke={C.clay} strokeWidth={2.8} /><Label x={x} y={644 - h} s={`£${v}`} o={clamp((b - 0.4 - i * 0.12) * 5)} /><Label x={x} y={702} s={s} /></g> : null; })}</Svg></div> : null}
    {c > 0 ? <Mug t={c} /> : null}
    <Panel t={t} text={q} hint={busy ? "Thinking…" : "What should I do?"} busy={busy} />
    <Say text="It draws to explain." t={t - 1.6} out={2.7} y={902} /><Say text="It plots your numbers." t={t - 4.6} out={2.5} y={902} /><Say text="Or just for fun." t={t - 7.4} y={902} />
  </AbsoluteFill>;
};
const Mug = ({ t }: { t: number }) => {
  const shape = (d: string, fill: string, at: number) => { const p = smooth((t - at) / 0.4); return p > 0 ? <g key={d}><path d={d} fill={fill} opacity={ease((t - at - 0.12) / 0.3)} /><Draw d={d} p={p} color={C.ink} width={5} /></g> : null; };
  return <Svg><g transform="translate(1010,246)">
    {shape(curve([[20, 440], [90, 408], [210, 398], [330, 408], [400, 440], [330, 472], [210, 482], [90, 472]]), "#fff", 0)}
    {shape("M346,200C450,170 470,340 322,352L330,312C404,306 398,222 340,244Z", C.clay, 0.2)}
    {shape("M56,150C66,260 82,350 110,410C130,450 290,450 310,410C338,350 354,260 364,150Z", C.clay, 0.35)}
    {shape(curve([[56, 150], [100, 118], [210, 106], [320, 118], [364, 150], [320, 182], [210, 194], [100, 182]]), "#FBF1DC", 0.55)}
    {shape(curve([[86, 152], [120, 132], [210, 124], [300, 132], [334, 152], [300, 172], [210, 180], [120, 172]]), "#8A6242", 0.7)}
    {[140, 210, 280].map((x, i) => { const s = Math.sin(t * 3 + i) * 7; return <Draw key={x} d={curve([[x, 84], [x + 16 + s, 60], [x - 10 - s, 32], [x + 14 + s, 6], [x, -16]], false)} p={smooth((t - 0.9 - i * 0.1) / 0.4)} color={C.line} width={6} />; })}
  </g></Svg>;
};

const Game = ({ t }: { t: number }) => {
  const moves = [["X", 0, 0, 0.75], ["O", 1, 1, 1.1], ["X", 2, 2, 1.75], ["O", 0, 2, 2.1], ["X", 2, 0, 2.65], ["O", 1, 0, 3.0], ["X", 2, 1, 3.6]] as const, said = [["“Top left.”", 0.3, 0.95], ["“Bottom right.”", 1.35, 2.0], ["“Bottom left.”", 2.3, 2.9], ["“Bottom middle.”", 3.2, 3.95]] as const;
  const x0 = 726, y0 = 262, s = 156;
  return <AbsoluteFill style={{ background: C.clay }}>
    <Sheet x={680} y={164} w={560} h={600} title="Noughts and crosses" show={ease((t - 0.05) / 0.3)} />
    <Svg>{[1, 2].map((i) => <g key={i}><Draw d={`M${x0 + s * i},${y0}v${s * 3}`} p={smooth((t - 0.15) / 0.4)} color={C.line} width={4} /><Draw d={`M${x0},${y0 + s * i}h${s * 3}`} p={smooth((t - 0.25) / 0.4)} color={C.line} width={4} /></g>)}
      {moves.map(([m, r, c, at], i) => { const x = x0 + s * (c + 0.5), y = y0 + s * (r + 0.5), k = 38, p = t - at; return m === "X" ? <g key={i}><Draw d={`M${x - k},${y - k}L${x + k},${y + k}`} p={ease(p / 0.2)} color={C.ink} width={9} /><Draw d={`M${x + k},${y - k}L${x - k},${y + k}`} p={ease((p - 0.12) / 0.2)} color={C.ink} width={9} /></g> : <Draw key={i} d={`M${x},${y - k}a${k},${k} 0 1 1 -0.1,0`} p={ease(p / 0.35)} width={9} />; })}</Svg>
    <Panel t={t} small={1} level={said.reduce((a, [, b, c]) => a + talk(t, b, c - 0.2), 0)} y={52} />
    <Bubble id="g1" lines={["You win! The bottom row is yours."]} x={1272} y={600} from={[1236, 670]} t={t - 4.0} dark={false} />
    {said.map(([w, a, b]) => t > a && t < b + 0.1 ? <div key={w} style={{ position: "absolute", width: 1920, top: 846, textAlign: "center", fontFamily: SERIF, fontSize: 84, letterSpacing: "-.028em", color: C.ivory, opacity: ease((t - a) / 0.2) * (1 - between(t, b - 0.05, b + 0.1)) }}>{w}</div> : null)}
    <Say text="You can play it, too." t={t - 4.1} y={860} color={C.ivory} size={84} />
  </AbsoluteFill>;
};

const Models = ({ t }: { t: number }) => {
  const names = [["Claude", -560, -150, 250], ["ChatGPT", 540, -170, 290], ["Gemini", -640, 60, 260], ["Ollama", 620, 50, 260], ["OpenRouter", -400, 250, 350], ["LM Studio", 390, 250, 320]] as const, pull = smooth(between(t, 3.0, 3.9));
  const place = names.map(([s, x, y, w], i) => { const k = soft((t - 0.45 - i * 0.13) * 1.2), a = k * (1 - pull); return { s, w: w * (1 - pull * 0.6) * clamp(k), x: 960 + x * a + Math.sin(t * 1.6 + i) * 9, y: 430 + y * a + Math.cos(t * 1.4 + i * 2) * 9, o: clamp((t - 0.7 - i * 0.13) * 5) * (1 - clamp(pull * 3)) }; });
  const r = 150 + 14 * Math.sin(t * 2.2) + pull * 18 * Math.sin(t * 14) * Math.exp(-3 * Math.max(0, t - 3.8));
  return <AbsoluteFill style={{ background: C.night }}>
    <Goo id="m1" blur={20} color={C.ivory}><circle cx={960} cy={430} r={r * soft((t - 0.1) * 1.2)} />{place.map((p) => p.w > 6 ? <rect key={p.s} x={p.x - p.w / 2} y={p.y - 48} width={p.w} height={96} rx={48} /> : null)}</Goo>
    {place.map((p) => <div key={p.s} style={{ position: "absolute", left: p.x - 250, width: 500, top: p.y - 30, textAlign: "center", fontFamily: SERIF, fontSize: 46, lineHeight: "58px", letterSpacing: "-.02em", color: C.ink, opacity: p.o }}>{p.s}</div>)}
    <div style={{ position: "absolute", left: 960 - 68, top: 430 - 68, transform: `scale(${soft((t - 0.25) * 1.2)})` }}><Emblem size={136} away={(1 - Math.cos(t * 5.2)) * 5} /></div>
    <Say text="Use the model you already have." t={t - 0.6} out={2.6} y={846} size={84} color={C.ivory} />
    <Say text="Or a local one, on your Mac." t={t - 3.4} y={846} size={84} color={C.ivory} />
  </AbsoluteFill>;
};

export const End = ({ t }: { t: number }) => {
  const up = smooth(between(t, 2.5, 3.1));
  return <AbsoluteFill style={{ background: C.paper }}>
    <div style={{ position: "absolute", left: 960 - 95, top: 250 - 10 * up, transform: `scale(${soft((t - 0.35) * 1.2)})` }}><Emblem size={190} away={(1 - soft(t - 0.5)) * 34} /></div>
    <Say text={"An open-source take\non ChatGPT’s Skydive."} t={t - 0.55} out={2.0} y={520} size={104} />
    <Say text="Tandem" t={t - 2.95} y={500} size={150} />
    <Say text="Free and open source, for Mac." t={t - 3.2} y={690} size={56} color={C.quiet} />
    <div style={{ position: "absolute", width: 1920, top: 800, display: "flex", justifyContent: "center", opacity: ease((t - 3.5) / 0.4), transform: `scale(${0.8 + 0.2 * soft((t - 3.5) * 1.2)})` }}><span style={{ background: C.ink, color: C.ivory, borderRadius: 60, padding: "0 54px", lineHeight: "104px", fontFamily: SERIF, fontSize: 50, letterSpacing: "-.01em" }}>tandem.crooli.com</span></div>
    <div style={{ position: "absolute", width: 1920, top: 1008, textAlign: "center", fontFamily: SANS, fontSize: 25, color: C.quiet, opacity: ease((t - 3.7) / 0.5) }}>Interface recreated, sequences shortened. An independent project, not affiliated with OpenAI, Anthropic, Google or Apple.</div>
  </AbsoluteFill>;
};

export const scenes = [Intro, Voice, Ask, Work, Draws, Game, Models, End];
/** Where each new colour wells up from. */
const from = [[960, 540], [960, 430], [960, 90], [960, 90], [1210, 770], [1230, 500], [960, 500], [960, 430]];
export const Film = () => {
  const now = useCurrentFrame() / 60;
  return <AbsoluteFill style={{ background: C.paper, WebkitFontSmoothing: "antialiased" }}>
    <Audio src={staticFile("audio/tandem.wav")} />
    {scenes.map((Scene, i) => {
      const t = now - CUTS[i], end = (CUTS[i + 1] ?? LENGTH) + 0.8;
      if (t < 0 || now > end) return null;
      const p = i === 0 ? 1 : smooth(t / 0.75), [x, y] = from[i];
      return <AbsoluteFill key={i} style={p < 1 ? { clipPath: `path("${wobbly(x, y, 14 + p * 1500, now, 0.09 * (1 - p * 0.5))}")` } : undefined}><Scene t={t} /></AbsoluteFill>;
    })}
  </AbsoluteFill>;
};
