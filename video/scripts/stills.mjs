// Frames at the given seconds, for checking.
import { bundle } from "@remotion/bundler"; import { openBrowser, renderStill, selectComposition } from "@remotion/renderer";
const at = process.argv.slice(2).map(Number), serveUrl = await bundle({ entryPoint: "src/index.ts" }), browser = await openBrowser("chrome", { chromiumOptions: { gl: "angle" } });
const composition = await selectComposition({ serveUrl, id: "Tandem", puppeteerInstance: browser });
const t0 = Date.now(); let i = 0; await Promise.all(Array.from({ length: 4 }, async () => { while (i < at.length) { const s = at[i++]; await renderStill({ serveUrl, composition, frame: Math.round(s * 60), output: `out/s${s.toFixed(2).padStart(5, "0")}.jpeg`, imageFormat: "jpeg", scale: 0.4, puppeteerInstance: browser }); } }));
console.log(at.length, "frames", Date.now() - t0, "ms"); await browser.close({ silent: true }); process.exit(0);
