// Renders the cover of the «Переплёт» shortcut among the Kindle's books (a 500x750 PNG) and
// puts it into scriptlet/pereplet.sh as "# Icon: data:image/png;base64,...".
//   bun scripts/cover/make-cover.ts [variant] [--png out.png]
// Variants live in scripts/cover/<variant>.svg; PT Serif (OFL) is in scripts/cover/fonts.
import { Resvg } from "@resvg/resvg-js";

const here = import.meta.dir;
const args = process.argv.slice(2);
const pngAt = args.indexOf("--png");
const pngOut = pngAt >= 0 ? args[pngAt + 1] : undefined;
const variant = args.find((a, i) => !a.startsWith("--") && i !== pngAt + 1) ?? "cover";

const svg = await Bun.file(`${here}/${variant}.svg`).text();
const png = new Resvg(svg, {
  fitTo: { mode: "width", value: 500 },
  font: {
    fontFiles: [`${here}/fonts/PTSerif-Bold.ttf`, `${here}/fonts/PTSerif-Regular.ttf`],
    loadSystemFonts: false,
    defaultFontFamily: "PT Serif",
  },
})
  .render()
  .asPng();

if (pngOut) {
  await Bun.write(pngOut, png);
  console.log(`wrote ${pngOut} (${png.length} bytes)`);
} else {
  const script = `${here}/../../scriptlet/pereplet.sh`;
  const lines = (await Bun.file(script).text()).split("\n");
  const icon = `# Icon: data:image/png;base64,${Buffer.from(png).toString("base64")}`;
  const at = lines.findIndex((l) => l.startsWith("# Icon:"));
  if (at >= 0) lines[at] = icon;
  else lines.splice(lines.findIndex((l) => l.startsWith("# Author:")) + 1, 0, icon);
  await Bun.write(script, lines.join("\n"));
  console.log(`icon of ${png.length} bytes written into scriptlet/pereplet.sh`);
}
