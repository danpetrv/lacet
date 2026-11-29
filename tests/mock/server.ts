// Mock of the services the app talks to, for the UI tests. For now: GitHub releases.
//   bun tests/mock/server.ts <port>
//   GET /<channel>/<file>  ->  $MOCK_DIR/<channel>/<file>   (channels: releases, releases-bad)
// Listens on 127.0.0.1 only.
const port = Number(process.argv[2] ?? 18766);
const root = process.env.MOCK_DIR;
if (!root) {
  console.error("MOCK_DIR is not set");
  process.exit(2);
}

const channels = new Set(["releases", "releases-bad"]);

Bun.serve({
  hostname: "127.0.0.1",
  port,
  async fetch(req: Request) {
    const url = new URL(req.url);
    const [, channel, name, ...rest] = url.pathname.split("/");
    if (req.method !== "GET" || !channels.has(channel ?? "") || !name || rest.length > 0 || name.includes("..")) {
      return new Response("not found", { status: 404 });
    }
    const file = Bun.file(`${root}/${channel}/${name}`);
    if (!(await file.exists())) {
      return new Response("not found", { status: 404 });
    }
    return new Response(file);
  },
});

console.log(`mock server on 127.0.0.1:${port}`);
