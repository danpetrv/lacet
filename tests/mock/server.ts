// Mock of the services the app talks to, for the UI tests. Listens on 127.0.0.1 only.
//   bun tests/mock/server.ts <port>
//
// GitHub releases:
//   GET /<channel>/<file>  ->  $MOCK_DIR/<channel>/<file>   (channels: releases, releases-bad)
//
// Yandex Books (fixtures in tests/mock/fixtures/yandex):
//   GET  /yandex/oauth/authorize?...code_challenge=…   the "phone": remembers the challenge
//   POST /yandex/oauth/token                          code abc123 + the matching verifier, or a refresh
//   GET  /yandex/api/v5/profile/library_cards?page=N  needs Auth-Token: mock-access
//   GET  /yandex/assets/books-covers/<n>/<name>       a PNG made here; 400 if a token comes along
//   GET  /yandex/api/v5/books/book-01/metadata/v4     the test book's description, encrypted
//                                                    (book-05: 403, no subscription)
//   GET  /yandex/api/v5/metadata_secret               the key, base64
//   GET  /yandex/api/v5/profile/library_cards/<card>  one card; PUT changes its progress and state,
//                                                    never its cfi (as at Yandex)
//   POST /yandex/graphql                              ProgressUpdated, Search, RootShowcases, Showcase (and
//                                                    its sectionItemsCursor "s2": a section's next items): the
//                                                    query text compared to the byte with the shared
//                                                    fixture (else 200 + errors, as Yandex's whitelist);
//                                                    ProgressUpdated moves the card's cfi. Search finds
//                                                    only queries with «сад» in them (else nothing)
//   GET  /yandex/api/v5/books/<id>                    a book's card (fixtures books/<id>.json), with its
//                                                    library card if there is one now
//   POST /yandex/api/v5/profile/library_cards         book_uuid + lc[...]: a new card, in the library
//   GET  /yandex/api/v5/authors/author-chekhov/books, /series/series-01/parts  page 1 from fixtures
//   GET  /yandex/api/v5/books/book-2N|3N/metadata/v4  a book found in the catalog: the test book's
//   POST /yandex/test/phone?card=&cfi=&progress=&state=  "read on the phone": the card moves
//                                                    (cfi= empty: the card has no position)
//   GET  /yandex/test/positions                       what ProgressUpdated and the card PUTs brought
//   GET  /yandex/api/v5/documents/doc-01/content?path=  a file of the test book, as it is
//   POST /yandex/test/down, /yandex/test/up           every Yandex route answers 503 while down
//   POST /yandex/test/slow?ms=N                       book files come N ms late (0: at once)
//   GET  /yandex/test/requests                        what came in, for the driver to check
//
// LitRes: /litres/… — see tests/mock/litres.ts.
import { createCipheriv, randomBytes } from "node:crypto";
import { deflateSync } from "node:zlib";
import { litres } from "./litres.ts";

const port = Number(process.argv[2] ?? 18766);
const root = process.env.MOCK_DIR;
if (!root) {
  console.error("MOCK_DIR is not set");
  process.exit(2);
}
const fixtures = `${import.meta.dir}/fixtures`;
const origin = `http://127.0.0.1:${port}`;

const channels = new Set(["releases", "releases-bad"]);

const ACCESS = "mock-access";
const REFRESH = "mock-refresh";
const CODE = "abc123";

const SECRET = randomBytes(32);
const BOOK = `${fixtures}/yandex/book-01`;
const QUERIES: Record<string, string> = {};
for (const op of ["ProgressUpdated", "Search", "RootShowcases", "Showcase"]) {
  QUERIES[op] = await Bun.file(`${fixtures}/yandex/graphql/${op}.graphql`).text();
}
const READ_AT = /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.000\+00:00$/;
const SESSION = /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/;
const CFI = /^\/6\/(\d+)!((?:\/\d+)+:\d+)$/;

type Card = Record<string, unknown> & { uuid: string; book: { uuid: string } };

const state = {
  challenge: null as string | null,
  down: false,
  slow: 0,
  requests: [] as { method: string; path: string; token: string | null; op?: string }[],
  added: [] as Card[],
  cards: null as Map<string, Card> | null,
  progress: [] as Record<string, unknown>[],
  puts: [] as Record<string, string>[],
};

// Every card of the fixtures, changed by what comes in.
async function cards(): Promise<Map<string, Card>> {
  if (state.cards) return state.cards;
  const all = new Map<string, Card>();
  for (let page = 1; ; page++) {
    const file = Bun.file(`${fixtures}/yandex/library_cards-${page}.json`);
    if (!(await file.exists())) break;
    for (const c of (await file.json()).library_cards as Card[]) all.set(c.uuid, c);
  }
  state.cards = all;
  return all;
}

// The card's form of a position: a range "/6/N!,<start>,<end>" in one spine item.
function cardCfi(start: string, end: string): string | null {
  const a = start.match(CFI);
  const b = end.match(CFI);
  if (!a) return null;
  return `/6/${a[1]}!,${a[2]},${b && b[1] === a[1] ? b[2] : a[2]}`;
}

function whitelist(): Response {
  return json({ errors: [{ message: "Whitelist: query not found" }], data: null });
}

// A fixture with its covers on this server.
async function served(name: string): Promise<any> {
  const text = await Bun.file(`${fixtures}/yandex/${name}`).text();
  return JSON.parse(text.replaceAll("https://api.bookmate.ru/assets/", `${origin}/yandex/assets/`));
}

async function catalog(op: string, vars: Record<string, any>): Promise<Response> {
  const bad = (why: string) => json({ errors: [{ message: `Bad variables: ${why}` }], data: null });
  if (op === "Search") {
    const q = vars?.query;
    if (!q || typeof q.query !== "string" || q.noMisspell !== false) return bad("query");
    if (JSON.stringify(q.types) !== JSON.stringify(["TEXTBOOK", "SERIAL", "SERIES", "AUTHOR"])) return bad("types");
    if (!q.query.toLowerCase().includes("сад")) return json(await served("search-empty.json"));
    if (q.cursor === "") return json(await served("search-1.json"));
    if (q.cursor === "cursor-2") return json(await served("search-2.json"));
    return bad("cursor");
  }
  if (op === "RootShowcases") {
    if (!Array.isArray(vars?.rootShowcaseParamsInput?.notificationFilters)) return bad("notificationFilters");
    return json(await served("showcase-root.json"));
  }
  const p = vars?.showcaseParamsInput;
  if (!p || !Array.isArray(p.contentFilter) || !Array.isArray(p.notificationFilters) || p.isSearch !== false) {
    return bad("showcaseParamsInput");
  }
  if (p.uuid !== "showcase-main") return bad("uuid");
  if (vars.showcaseItemsCursor === "" && vars.sectionItemsCursor === "s2") return json(await served("showcase-1-s2.json"));
  if (vars.sectionItemsCursor !== undefined && vars.sectionItemsCursor !== "") return bad("sectionItemsCursor");
  if (vars.showcaseItemsCursor === "") return json(await served("showcase-1.json"));
  if (vars.showcaseItemsCursor === "sc-2") return json(await served("showcase-2.json"));
  return bad("showcaseItemsCursor");
}

async function graphql(req: Request): Promise<Response> {
  const body = (await req.json().catch(() => null)) as Record<string, any> | null;
  const op = body?.operationName;
  if (!body || typeof op !== "string" || QUERIES[op] === undefined || body.query !== QUERIES[op]) return whitelist();
  const last = state.requests[state.requests.length - 1];
  if (last) last.op = op;
  if (op !== "ProgressUpdated") return catalog(op, body.variables);
  const list = body.variables?.textbookProgresses;
  const p = Array.isArray(list) && list.length === 1 ? list[0] : null;
  const bad = (why: string) => json({ errors: [{ message: `Bad variables: ${why}` }], data: null });
  if (!p) return bad("textbookProgresses");
  if (typeof p.readAt !== "string" || !READ_AT.test(p.readAt)) return bad("readAt");
  if (!Number.isInteger(p.timespent) || p.timespent <= 0) return bad("timespent");
  if (typeof p.sessionId !== "string" || !SESSION.test(p.sessionId)) return bad("sessionId");
  if (p.timezoneId !== "UTC" || p.consumptionType !== "CONSUMPTION") return bad("timezone or type");
  if (p.uuid === "book-01" && p.documentUuid !== "doc-01") return bad("documentUuid");
  const range = p.cfi && cardCfi(String(p.cfi.start), String(p.cfi.end));
  if (!range) return bad("cfi");
  for (const card of (await cards()).values()) {
    if (card.book.uuid === p.uuid) {
      card.cfi = range;
      card.accessed_at = Math.floor(Date.now() / 1000);
    }
  }
  state.progress.push(p);
  return json({ data: { progressUpdated: null } });
}

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json" } });
}

function base64url(bytes: ArrayBuffer): string {
  return Buffer.from(bytes).toString("base64").replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

async function s256(verifier: string): Promise<string> {
  return base64url(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(verifier)));
}

// A grey PNG with a darker band whose place depends on n, so covers tell apart on screen.
function png(n: number, width = 200, height = 300): Uint8Array {
  const crcTable = new Uint32Array(256).map((_, k) => {
    let c = k;
    for (let i = 0; i < 8; i++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
    return c >>> 0;
  });
  const crc = (data: Uint8Array) => {
    let c = 0xffffffff;
    for (const b of data) c = crcTable[(c ^ b) & 0xff]! ^ (c >>> 8);
    return (c ^ 0xffffffff) >>> 0;
  };
  const chunk = (type: string, data: Uint8Array) => {
    const out = new Uint8Array(12 + data.length);
    const view = new DataView(out.buffer);
    view.setUint32(0, data.length);
    out.set(new TextEncoder().encode(type), 4);
    out.set(data, 8);
    view.setUint32(8 + data.length, crc(out.subarray(4, 8 + data.length)));
    return out;
  };
  const ihdr = new Uint8Array(13);
  const hv = new DataView(ihdr.buffer);
  hv.setUint32(0, width);
  hv.setUint32(4, height);
  ihdr.set([8, 0, 0, 0, 0], 8); // 8-bit greyscale
  const raw = new Uint8Array((width + 1) * height);
  const band = 40 + ((n * 37) % (height - 100));
  for (let y = 0; y < height; y++) {
    const shade = y >= band && y < band + 50 ? 60 : 200 - Math.floor((y / height) * 60);
    raw.fill(shade, y * (width + 1) + 1, (y + 1) * (width + 1));
  }
  const parts = [
    new Uint8Array([137, 80, 78, 71, 13, 10, 26, 10]),
    chunk("IHDR", ihdr),
    chunk("IDAT", new Uint8Array(deflateSync(raw))),
    chunk("IEND", new Uint8Array(0)),
  ];
  const out = new Uint8Array(parts.reduce((s, p) => s + p.length, 0));
  let at = 0;
  for (const p of parts) {
    out.set(p, at);
    at += p.length;
  }
  return out;
}

// AES-256-CBC with a fresh IV in front, as a JSON array of bytes: how Yandex sends them.
function encrypted(plain: Buffer): number[] {
  const iv = randomBytes(16);
  const c = createCipheriv("aes-256-cbc", SECRET, iv);
  return [...Buffer.concat([iv, c.update(plain), c.final()])];
}

async function metadata(): Promise<unknown> {
  const read = async (p: string) => Buffer.from(await Bun.file(`${BOOK}/${p}`).arrayBuffer());
  return {
    document_uuid: "doc-01",
    opf: encrypted(await read("OEBPS/content.opf")),
    container: encrypted(await read("META-INF/container.xml")),
    ncx: encrypted(await read("OEBPS/toc.ncx")),
  };
}

// The last page of the fixtures with cards on it: the cards added here go at its end (the app
// stops at the first empty page, as at Yandex).
async function lastFullPage(): Promise<number> {
  let last = 1;
  for (let page = 1; ; page++) {
    const file = Bun.file(`${fixtures}/yandex/library_cards-${page}.json`);
    if (!(await file.exists())) return last;
    if (((await file.json()).library_cards as Card[]).length > 0) last = page;
  }
}

// The fixtures' pages, the cards added here at the end of the last full one.
async function cardsPage(page: number): Promise<unknown> {
  const file = Bun.file(`${fixtures}/yandex/library_cards-${page}.json`);
  if (!(await file.exists())) return { library_cards: [] };
  // The fixtures name the real cover host; here the covers come from this server.
  const text = (await file.text()).replaceAll("https://api.bookmate.ru/assets/", `${origin}/yandex/assets/`);
  const all = await cards();
  const page_ = JSON.parse(text) as { library_cards: Card[] };
  for (const c of page_.library_cards) {
    const now = all.get(c.uuid);
    if (now) for (const k of ["progress", "cfi", "state", "accessed_at"]) c[k] = now[k];
  }
  if (page === (await lastFullPage())) page_.library_cards.push(...state.added);
  return page_;
}

async function yandex(req: Request, url: URL, path: string): Promise<Response> {
  const token = req.headers.get("auth-token");
  if (!path.startsWith("/test/")) state.requests.push({ method: req.method, path: path + url.search, token });
  if (path === "/test/down" || path === "/test/up") {
    state.down = path === "/test/down";
    return json({ down: state.down });
  }
  if (path === "/test/requests") return json(state.requests);
  if (path === "/test/positions") return json({ progress: state.progress, puts: state.puts });
  if (path === "/test/phone") {
    const card = (await cards()).get(url.searchParams.get("card") ?? "");
    if (!card) return json({ error: "no card" }, 404);
    const q = url.searchParams;
    if (q.has("cfi")) card.cfi = q.get("cfi") || null; // empty: no position yet
    if (q.has("progress")) card.progress = Number(q.get("progress"));
    if (q.has("state")) card.state = q.get("state");
    card.accessed_at = Math.floor(Date.now() / 1000);
    return json({ library_card: card });
  }
  if (path === "/test/slow") {
    state.slow = Number(url.searchParams.get("ms") ?? 0);
    return json({ slow: state.slow });
  }
  if (state.down) return new Response("unavailable", { status: 503 });

  if (path === "/oauth/authorize" && req.method === "GET") {
    if (url.searchParams.get("code_challenge_method") !== "S256") return new Response("S256 only", { status: 400 });
    state.challenge = url.searchParams.get("code_challenge");
    return new Response(`<html><body>Код подтверждения: ${CODE}</body></html>`, {
      headers: { "content-type": "text/html; charset=utf-8" },
    });
  }
  if (path === "/oauth/token" && req.method === "POST") {
    const form = new URLSearchParams(await req.text());
    if (form.has("client_secret")) return json({ error: "invalid_client" }, 400);
    if (form.get("grant_type") === "authorization_code") {
      const verifier = form.get("code_verifier") ?? "";
      const ok = form.get("code") === CODE && state.challenge !== null && (await s256(verifier)) === state.challenge;
      if (!ok) return json({ error: "invalid_grant", error_description: "Code has expired" }, 400);
      state.challenge = null;
      return new Response(Bun.file(`${fixtures}/yandex/token.json`));
    }
    if (form.get("grant_type") === "refresh_token" && form.get("refresh_token") === REFRESH) {
      return new Response(Bun.file(`${fixtures}/yandex/token.json`));
    }
    return json({ error: "invalid_grant" }, 400);
  }
  if (path.startsWith("/assets/")) {
    if (token !== null) return new Response("no tokens here", { status: 400 });
    const n = Number(path.match(/c(\d+)-/)?.[1] ?? 0);
    return new Response(png(n), { headers: { "content-type": "image/png" } });
  }
  if (path === "/graphql" && req.method === "POST") {
    if (token !== ACCESS) return json({ error: "unauthorized" }, 401);
    return graphql(req);
  }
  if (path.startsWith("/api/v5/")) {
    if (token !== ACCESS) return json({ error: "unauthorized" }, 401);
    const one = path.match(/^\/api\/v5\/profile\/library_cards\/([^/]+)$/);
    if (one) {
      const card = (await cards()).get(decodeURIComponent(one[1]!));
      if (!card) return json({ error: "not found" }, 404);
      if (req.method === "PUT") {
        const form = Object.fromEntries(new URLSearchParams(await req.text()));
        state.puts.push({ card: card.uuid, ...form });
        if (form["lc[progress]"] !== undefined) card.progress = Number(form["lc[progress]"]);
        if (form["lc[state]"] !== undefined) card.state = form["lc[state]"];
        return json({ library_card: card });
      }
      if (req.method === "GET") return json({ library_card: card });
    }
    if (path === "/api/v5/profile/library_cards" && req.method === "GET") {
      return json(await cardsPage(Number(url.searchParams.get("page") ?? 1)));
    }
    if (path === "/api/v5/profile/library_cards" && req.method === "POST") {
      const form = Object.fromEntries(new URLSearchParams(await req.text()));
      const id = form.book_uuid ?? "";
      const file = Bun.file(`${fixtures}/yandex/books/${id}.json`);
      if (!(await file.exists())) return json({ error: "not found" }, 404);
      const book = (await served(`books/${id}.json`)).book;
      if (book.can_be_read === false) return json({ error: "no subscription" }, 403);
      const all = await cards();
      for (const c of all.values()) if (c.book.uuid === id) return json({ library_card: c });
      const card: Card = {
        uuid: `card-${id}`,
        state: form["lc[state]"] ?? "pending",
        progress: Number(form["lc[progress]"] ?? 0),
        cfi: null,
        public: form["lc[public]"] === "true",
        is_in_child_library: false,
        accessed_at: Math.floor(Date.now() / 1000),
        book: { ...book, library_card_uuid: undefined, in_library: undefined },
      };
      all.set(card.uuid, card);
      state.added.push(card);
      return json({ library_card: card }, 201);
    }
    const info = path.match(/^\/api\/v5\/books\/([^/]+)$/);
    if (info && req.method === "GET") {
      const id = decodeURIComponent(info[1]!);
      if (!(await Bun.file(`${fixtures}/yandex/books/${id}.json`).exists())) return json({ error: "not found" }, 404);
      const b = await served(`books/${id}.json`);
      for (const c of (await cards()).values()) {
        if (c.book.uuid === id) {
          b.book.library_card_uuid = c.uuid;
          b.book.in_library = true;
        }
      }
      return json(b);
    }
    if (path === "/api/v5/authors/author-chekhov/books" || path === "/api/v5/series/series-01/parts") {
      if (url.searchParams.get("page") !== "1") return json({ books: [], parts: [] });
      return json(await served(path.includes("authors") ? "authors-chekhov-books.json" : "series-01-parts.json"));
    }
    if (path === "/api/v5/metadata_secret") return json({ secret: SECRET.toString("base64") });
    if (path === "/api/v5/books/book-05/metadata/v4") return json({ error: "no subscription" }, 403);
    if (path === "/api/v5/books/book-01/metadata/v4" || /^\/api\/v5\/books\/book-[23]\d\/metadata\/v4$/.test(path)) {
      return json(await metadata());
    }
    if (path === "/api/v5/documents/doc-01/content") {
      const file = url.searchParams.get("path") ?? "";
      if (!file || file.split("/").includes("..") || file.startsWith("/")) return new Response("bad path", { status: 400 });
      if (state.slow > 0) await Bun.sleep(state.slow);
      const f = Bun.file(`${BOOK}/${file}`);
      if (!(await f.exists())) return new Response("not found", { status: 404 });
      return new Response(f);
    }
  }
  return new Response("not found", { status: 404 });
}

Bun.serve({
  hostname: "127.0.0.1",
  port,
  async fetch(req: Request) {
    const url = new URL(req.url);
    if (url.pathname.startsWith("/yandex/")) return yandex(req, url, url.pathname.slice("/yandex".length));
    if (url.pathname.startsWith("/litres/")) return litres(req, url, url.pathname.slice("/litres".length), fixtures, png);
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
