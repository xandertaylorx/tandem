import { Composition } from "remotion";
import { Clip, clipLength } from "./Clip";
import { Film, LENGTH } from "./Film";
const clips = { Voice: 1, Ask: 2, Work: 3, Draw: 4, Game: 5, Models: 6 };
export const Root = () => <>
  <Composition id="Tandem" component={Film} width={1920} height={1080} fps={60} durationInFrames={Math.round(LENGTH * 60)} />
  {Object.entries(clips).map(([id, scene]) => <Composition key={id} id={id} component={Clip} defaultProps={{ scene }} width={1920} height={1080} fps={60} durationInFrames={Math.round(clipLength(scene) * 60)} />)}
</>;
