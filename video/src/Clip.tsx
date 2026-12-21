import { AbsoluteFill, Audio, interpolate, staticFile, useCurrentFrame } from "remotion";
import { C, wobbly, smooth } from "./kit";
import { CUTS } from "./cuts";
import { End, scenes } from "./Film";

const CARD = 3;
/** How long one scene plays before the closing card. */
export const clipLength = (scene: number) => CUTS[scene + 1] - CUTS[scene] + 0.35 + CARD;
/** One feature on its own, for a short post. */
export const Clip = ({ scene }: { scene: number }) => {
  const f = useCurrentFrame(), t = f / 60, long = clipLength(scene), cut = long - CARD, Scene = scenes[scene], p = smooth((t - cut) / 0.75);
  return <AbsoluteFill style={{ background: C.paper, WebkitFontSmoothing: "antialiased" }}>
    <Audio src={staticFile("audio/tandem.wav")} startFrom={Math.round(CUTS[scene] * 60)} volume={(n) => interpolate(n / 60, [0, 0.25, cut - 0.2, cut + 0.5], [0, 1, 1, 0], { extrapolateLeft: "clamp", extrapolateRight: "clamp" })} />
    <Audio src={staticFile("audio/tandem.wav")} startFrom={Math.round((CUTS[7] + 2.4) * 60)} volume={(n) => interpolate(n / 60, [cut - 0.05, cut + 0.3, long - 0.6, long], [0, 1, 1, 0], { extrapolateLeft: "clamp", extrapolateRight: "clamp" })} />
    <Scene t={t + 0.05} />
    {t > cut ? <AbsoluteFill style={p < 1 ? { clipPath: `path("${wobbly(960, 540, 14 + p * 1500, t, 0.09 * (1 - p * 0.5))}")` } : undefined}><End t={t - cut + 2.45} /></AbsoluteFill> : null}
  </AbsoluteFill>;
};
