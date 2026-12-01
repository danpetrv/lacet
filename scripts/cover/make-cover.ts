// Renders the cover of the «Ляссе» shortcut among the Kindle's books (a 500x750 PNG) and
// puts it into its shortcut as "# Icon: data:image/png;base64,..." (cover: scriptlet/pereplet.sh,
// books: scriptlet/pereplet-books.sh).
//   bun scripts/cover/make-cover.ts [variant] [--png out.png]
// Variants live in scripts/cover/<variant>.svg; PT Serif (OFL) is in scripts/cover/fonts.
import { Resvg } from "@resvg/resvg-js";

const here = import.meta.dir;
const args = process.argv.slice(2);
const pngAt = args.indexOf("--png");
const pngOut = pngAt >= 0 ? args[pngAt + 1] : undefined;
const variant = args.find((a, i) => !a.startsWith("--") && !(pngAt >= 0 && i === pngAt + 1)) ?? "cover";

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
  // Each variant is its own shortcut: cover.svg -> pereplet.sh («Ляссе»), books.svg ->
  // pereplet-books.sh («Книги», made from pereplet.sh with its own name).
  const scripts: Record<string, { file: string; name?: string }> = {
    cover: { file: "pereplet.sh" },
    books: { file: "pereplet-books.sh", name: "Книги" },
  };
  const target = scripts[variant] ?? { file: `pereplet-${variant}.sh` };
  const base = `${here}/../../scriptlet/pereplet.sh`;
  const script = `${here}/../../scriptlet/${target.file}`;
  const lines = (await Bun.file(target.file === "pereplet.sh" ? script : base).text()).split("\n");
  if (target.name) {
    const at = lines.findIndex((l) => l.startsWith("# Name:"));
    if (at >= 0) lines[at] = `# Name: ${target.name}`;
  }
  const icon = `# Icon: data:image/png;base64,${Buffer.from(png).toString("base64")}`;
  const at = lines.findIndex((l) => l.startsWith("# Icon:"));
  if (at >= 0) lines[at] = icon;
  else lines.splice(lines.findIndex((l) => l.startsWith("# Author:")) + 1, 0, icon);
  await Bun.write(script, lines.join("\n"));
  console.log(`icon of ${png.length} bytes written into scriptlet/${target.file}`);
}
