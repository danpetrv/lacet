// LitRes, as much of it as the app uses (fixtures in tests/mock/fixtures/litres). Mounted under
// /litres by server.ts:
//   POST /litres/api/auth/login-available            {login} -> request-session-id header
//   POST /litres/api/auth/login                      {login,password} with the anonymous session:
//                                                    reader@example.com / secret-pass, else 401
//   GET  /litres/api/users/me                        the subscription (is_active as the test sets it)
//   GET  /litres/api/users/me/arts[/in-progress|/finished]?limit=  the lists, in pages (next_page)
//   GET  /litres/api/arts/<id>                       a book's card (art-<id>.json if there is one)
//   GET  /litres/api/search?q=&types=text_book&limit=&offset=[&only_litres_subscription_arts=true]
//                                                    finds only queries with «сад» in them: with the
//                                                    filter search-sub.json, without search-all.json
//   GET  /litres/api/arts/personal-recommendations, /arts?o=new|popular&…, /authors/501/arts,
//        /series/701/arts                            the showcase and lists, from fixtures
//   GET  /litres/api/wishlist/arts                   «Отложено»; PUT/DELETE /wishlist/arts/<id> change it
//   GET/POST /litres/api/users/me/arts/<id>/fb3/autobookmark  as LitRes keeps positions: POST needs
//                                                    id, version, created_at (422), version = ours+1
//                                                    (409 + the server's), same place twice (400)
//   GET  /litres/site/download_book_subscr/<id>/<file>/<name>.fb3   SID cookie; 403 when the book is
//   GET  /litres/site/download_book/<id>/<file>/<name>.fb3          not to be had (or not bought)
//   GET  /litres/cdn/pub/c/cover_415/<id>.jpg, cover/<id>.jpg      a PNG made here; no session
// Every API request needs Session-Id = the live session, else 403 SESSION_INVALID.
// Test hooks:
//   POST /litres/test/subscription?active=0|1        the subscription ends / comes back
//   POST /litres/test/edition?file=N                 9001's current file (90012: a new edition, one
//                                                    paragraph more at the start of chapter 5)
//   POST /litres/test/phone?art=&xpointer=&percent=  "read on the phone": the position moves
//   POST /litres/test/expire                         the session ends (the app signs in again)
//   POST /litres/test/password?value=                the password changes (signing in again fails)
//   GET  /litres/test/positions                      the positions POSTed by the app
//   GET  /litres/test/requests                       what came in (method, path), for the driver
//   POST /litres/test/down, /litres/test/up          every LitRes route answers 503 while down
//   POST /litres/test/positions_off, …/positions_on  position writes answer 503 meanwhile
//   POST /litres/test/reset                          everything as at the start
// Nothing here sells: a path with "purchase" in it is a 500 and is noted in requests.

type Art = Record<string, any> & { id: number };
type Png = (n: number, width?: number, height?: number) => Uint8Array;

const LOGIN = "reader@example.com";
const OWNED = new Set([9004]);
const BOOK_DIR = "litres/book";

function fresh() {
  return {
    active: true,
    password: "secret-pass",
    sid: "mock-sid-1",
    sids: 1,
    anon: 0,
    edition: 90011,
    down: false,
    reject: false,
    positions: new Map<number, Record<string, any>>(),
    posted: [] as Record<string, any>[],
    requests: [] as { method: string; path: string }[],
    wished: null as Set<number> | null,
  };
}
let state = fresh();

function json(body: unknown, status = 200, headers: Record<string, string> = {}): Response {
  return new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json", ...headers } });
}

const ok = (data: unknown, pagination?: unknown) =>
  json({ status: 200, error: null, payload: pagination === undefined ? { data } : { data, pagination } });
const fail = (status: number, type: string, extra: Record<string, unknown> = {}) =>
  json({ status, error: { type, title: type, ...extra } }, status);

// "2026-11-30T14:24:53+00:00" -> "2026-11-30T17:24:53" (Moscow, as the lists write read_at)
function moscow(iso: string): string {
  return new Date(Date.parse(iso) + 3 * 3600 * 1000).toISOString().slice(0, 19);
}

// The lists' books with what has changed since: the subscription, the edition, positions, the
// wishlist.
function live(a: Art): Art {
  const out = { ...a };
  if (state.wished) out.is_liked = state.wished.has(a.id);
  if (!state.active && !OWNED.has(a.id)) {
    out.art_subscription_status_for_user = "no_subscription";
    out.is_available_with_subscription = false;
  }
  if (a.id === 9001) out.release_file_id = state.edition;
  const pos = state.positions.get(a.id);
  if (pos?.created_at) {
    out.read_at = moscow(pos.created_at);
    if (typeof pos.percent === "number") out.read_percent = Math.floor(pos.percent);
  }
  return out;
}

async function fixture(fixtures: string, name: string): Promise<any> {
  return Bun.file(`${fixtures}/litres/${name}`).json();
}

const LISTS = ["in-progress-1.json", "in-progress-2.json", "arts.json", "finished.json"];
const CATALOG = [
  "wishlist.json",
  "recommended.json",
  "recommended-2.json",
  "showcase-new.json",
  "showcase-popular.json",
  "author-501.json",
  "series-701.json",
];

// Every book the fixtures know: the lists' first, then the catalog's.
async function allArts(fixtures: string): Promise<Map<number, Art>> {
  const all = new Map<number, Art>();
  const add = (a: Art) => {
    if (!all.has(a.id)) all.set(a.id, a);
  };
  for (const f of LISTS) for (const a of (await fixture(fixtures, f)).payload.data as Art[]) add(a);
  for (const f of CATALOG) for (const a of (await fixture(fixtures, f)).payload.data as Art[]) add(a);
  for (const f of ["search-sub.json", "search-all.json"]) {
    for (const x of (await fixture(fixtures, f)).payload.data as { instance: Art }[]) add(x.instance);
  }
  return all;
}

async function wished(fixtures: string): Promise<Set<number>> {
  if (!state.wished) {
    state.wished = new Set(((await fixture(fixtures, "wishlist.json")).payload.data as Art[]).map((a) => a.id));
  }
  return state.wished;
}

async function list(fixtures: string, path: string, url: URL): Promise<Response> {
  const name =
    path === "/api/users/me/arts/in-progress"
      ? url.searchParams.has("after")
        ? "in-progress-2.json"
        : "in-progress-1.json"
      : path === "/api/users/me/arts/finished"
        ? "finished.json"
        : "arts.json";
  const page = await fixture(fixtures, name);
  return ok((page.payload.data as Art[]).map(live), page.payload.pagination);
}

// --- FB3: a ZIP of the fixture book, stored (no compression), made here ---

const crcTable = new Uint32Array(256).map((_, k) => {
  let c = k;
  for (let i = 0; i < 8; i++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
  return c >>> 0;
});
function crc32(data: Uint8Array): number {
  let c = 0xffffffff;
  for (const b of data) c = crcTable[(c ^ b) & 0xff]! ^ (c >>> 8);
  return (c ^ 0xffffffff) >>> 0;
}

function zip(files: [string, Uint8Array][]): Uint8Array {
  const enc = new TextEncoder();
  const locals: Uint8Array[] = [];
  const centrals: Uint8Array[] = [];
  let offset = 0;
  for (const [name, data] of files) {
    const n = enc.encode(name);
    const crc = crc32(data);
    const local = new Uint8Array(30 + n.length);
    const lv = new DataView(local.buffer);
    lv.setUint32(0, 0x04034b50, true);
    lv.setUint16(4, 20, true);
    lv.setUint16(6, 0x0800, true); // UTF-8 names
    lv.setUint32(14, crc, true);
    lv.setUint32(18, data.length, true);
    lv.setUint32(22, data.length, true);
    lv.setUint16(26, n.length, true);
    local.set(n, 30);
    const central = new Uint8Array(46 + n.length);
    const cv = new DataView(central.buffer);
    cv.setUint32(0, 0x02014b50, true);
    cv.setUint16(4, 20, true);
    cv.setUint16(6, 20, true);
    cv.setUint16(8, 0x0800, true);
    cv.setUint32(16, crc, true);
    cv.setUint32(20, data.length, true);
    cv.setUint32(24, data.length, true);
    cv.setUint16(28, n.length, true);
    cv.setUint32(42, offset, true);
    central.set(n, 46);
    locals.push(local, data);
    centrals.push(central);
    offset += local.length + data.length;
  }
  const size = centrals.reduce((s, c) => s + c.length, 0);
  const end = new Uint8Array(22);
  const ev = new DataView(end.buffer);
  ev.setUint32(0, 0x06054b50, true);
  ev.setUint16(8, files.length, true);
  ev.setUint16(10, files.length, true);
  ev.setUint32(12, size, true);
  ev.setUint32(16, offset, true);
  const parts = [...locals, ...centrals, end];
  const out = new Uint8Array(parts.reduce((s, p) => s + p.length, 0));
  let at = 0;
  for (const p of parts) {
    out.set(p, at);
    at += p.length;
  }
  return out;
}

const NEW_PARAGRAPH = "<p>Абзац нового издания: его не было в первом.</p>";

async function fb3(fixtures: string, file: number): Promise<Uint8Array> {
  const dir = `${fixtures}/${BOOK_DIR}`;
  const names = [
    "[Content_Types].xml",
    "_rels/.rels",
    "fb3/description.xml",
    "fb3/_rels/description.xml.rels",
    "fb3/_rels/body.xml.rels",
    "fb3/body.xml",
    "fb3/img/pic.png",
  ];
  const files: [string, Uint8Array][] = [];
  for (const name of names) {
    let data = new Uint8Array(await Bun.file(`${dir}/${name}`).arrayBuffer());
    if (name === "fb3/body.xml" && file !== 90011) {
      // The new edition: a paragraph more right after chapter 5's subtitle.
      const text = new TextDecoder().decode(data).replace("<subtitle>* * *</subtitle>", `<subtitle>* * *</subtitle>\n        ${NEW_PARAGRAPH}`);
      data = new TextEncoder().encode(text);
    }
    files.push([name, data]);
  }
  return zip(files);
}

// --- positions ---

async function autobookmark(req: Request, id: number): Promise<Response> {
  const now = state.positions.get(id) ?? null;
  if (req.method === "POST" && state.reject) return new Response("unavailable", { status: 503 });
  if (req.method === "GET") {
    if (!now) return fail(404, "NotFound");
    return ok(now);
  }
  const body = (await req.json().catch(() => null)) as Record<string, any> | null;
  if (!body) return fail(422, "ParamValidationError");
  const missing = ["id", "version", "created_at"].filter((k) => body[k] === undefined || body[k] === null);
  if (missing.length > 0) return fail(422, "ParamValidationError", { error_descriptions: missing });
  if (typeof body.xpointer !== "string" || !/^\/1(\/\d+)*\/\d+\.\d+$/.test(body.xpointer)) {
    return fail(422, "ParamValidationError", { error_descriptions: ["xpointer"] });
  }
  if (body.is_epub !== false || typeof body.device_name !== "string" || typeof body.percent !== "number") {
    return fail(422, "ParamValidationError", { error_descriptions: ["is_epub, device_name or percent"] });
  }
  if (Number.isNaN(Date.parse(body.created_at))) return fail(422, "ParamValidationError");
  const version = now?.version ?? 0;
  if (body.version !== version + 1) {
    return json({ error: { type: "AutoBookmarkConflictVersion" }, payload: { data: now } }, 409);
  }
  if (now && now.xpointer === body.xpointer) {
    return fail(400, "BadEndpointUsage", { detail: `Auto bookmark for art ${id} for user 1 is doubled` });
  }
  const next = {
    id: now?.id ?? body.id,
    version: body.version,
    device_name: body.device_name,
    created_at: body.created_at,
    xpointer: body.xpointer,
    is_epub: false,
    server_time: new Date().toISOString().slice(0, 19),
    percent: body.percent,
  };
  state.positions.set(id, next);
  state.posted.push({ art: id, ...body });
  return ok(next);
}

function phone(url: URL): Response {
  const id = Number(url.searchParams.get("art"));
  const now = state.positions.get(id);
  const next = {
    id: now?.id ?? "phone-" + id,
    version: (now?.version ?? 0) + 1,
    device_name: "iPhone 17",
    created_at: new Date().toISOString().slice(0, 19) + "+00:00",
    xpointer: url.searchParams.get("xpointer") ?? "",
    is_epub: false,
    server_time: new Date().toISOString().slice(0, 19),
    percent: Number(url.searchParams.get("percent") ?? 0),
  };
  state.positions.set(id, next);
  return ok(next);
}

// --- search ---

async function search(fixtures: string, url: URL): Promise<Response> {
  const q = url.searchParams;
  if (q.get("types") !== "text_book") return fail(422, "ParamValidationError");
  const filtered = q.get("only_litres_subscription_arts") === "true";
  const name = !(q.get("q") ?? "").toLowerCase().includes("сад")
    ? "search-empty.json"
    : filtered
      ? "search-sub.json"
      : "search-all.json";
  const page = await fixture(fixtures, name);
  const data = (page.payload.data as { type: string; instance: Art }[]).map((x) => ({ ...x, instance: live(x.instance) }));
  return json({ status: 200, error: null, payload: { ...page.payload, data } });
}

// --- the server ---

export async function litres(req: Request, url: URL, path: string, fixtures: string, png: Png): Promise<Response> {
  if (path.startsWith("/test/")) {
    const q = url.searchParams;
    if (path === "/test/reset") state = fresh();
    else if (path === "/test/subscription") state.active = q.get("active") !== "0";
    else if (path === "/test/edition") state.edition = Number(q.get("file") ?? 90011);
    else if (path === "/test/phone") return phone(url);
    else if (path === "/test/expire") state.sid = `mock-sid-${++state.sids}`;
    else if (path === "/test/password") state.password = q.get("value") ?? "";
    else if (path === "/test/positions") return json(state.posted);
    else if (path === "/test/requests") return json(state.requests);
    else if (path === "/test/down" || path === "/test/up") state.down = path === "/test/down";
    else if (path === "/test/positions_off" || path === "/test/positions_on") state.reject = path === "/test/positions_off";
    else return new Response("not found", { status: 404 });
    return json({ active: state.active, edition: state.edition });
  }
  state.requests.push({ method: req.method, path: path + url.search });
  if (path.includes("purchase")) return new Response("never", { status: 500 });
  if (state.down) return new Response("unavailable", { status: 503 });

  const cover = path.match(/^\/cdn\/pub\/c\/(cover_415|cover)\/(\d+)\.jpg$/);
  if (cover) {
    if (req.headers.get("session-id") || req.headers.get("cookie")) return new Response("no session here", { status: 400 });
    const n = Number(cover[2]);
    const big = cover[1] === "cover";
    return new Response(big ? png(n, 600, 900) : png(n), { headers: { "content-type": "image/png" } });
  }

  const dl = path.match(/^\/site\/(download_book_subscr|download_book)\/(\d+)\/(\d+)\/[^/]+\.fb3$/);
  if (dl) {
    const cookie = req.headers.get("cookie") ?? "";
    const id = Number(dl[2]);
    const file = Number(dl[3]);
    const html = (s: number) => new Response("<html>no</html>", { status: s, headers: { "content-type": "text/html" } });
    if (cookie !== `SID=${state.sid}`) return html(403);
    const art = (await allArts(fixtures)).get(id);
    if (!art || art.art_type !== 0) return html(404);
    const subscribed = live(art).art_subscription_status_for_user === "active_subscription";
    if (dl[1] === "download_book" ? !OWNED.has(id) : !subscribed) return html(403);
    return new Response(await fb3(fixtures, id === 9001 ? file : 90011), {
      headers: { "content-type": "application/fb3" },
    });
  }

  if (!path.startsWith("/api/")) return new Response("not found", { status: 404 });

  if (path === "/api/auth/login-available" && req.method === "POST") {
    const body = (await req.json().catch(() => null)) as Record<string, any> | null;
    if (!body?.login) return fail(422, "ParamValidationError");
    return json(
      { status: 200, error: null, payload: { data: { available: body.login !== LOGIN } } },
      200,
      { "request-session-id": `anon-${++state.anon}` },
    );
  }
  if (path === "/api/auth/login" && req.method === "POST") {
    const anon = req.headers.get("session-id") ?? "";
    const body = (await req.json().catch(() => null)) as Record<string, any> | null;
    if (!anon.startsWith("anon-")) return fail(403, "PermissionMissing");
    if (body?.login !== LOGIN || body?.password !== state.password) return fail(401, "Unauthorized");
    return ok({ sid: state.sid });
  }

  if (req.headers.get("app-id") !== "115") return fail(400, "BadRequest");
  if (req.headers.get("session-id") !== state.sid) return fail(403, "PermissionMissing", { code: "SESSION_INVALID" });

  if (path === "/api/users/me") {
    const me = await fixture(fixtures, "me.json");
    me.payload.data.subscription.is_active = state.active;
    return json(me);
  }
  if (path === "/api/users/me/arts" || path === "/api/users/me/arts/in-progress" || path === "/api/users/me/arts/finished") {
    return list(fixtures, path, url);
  }
  await wished(fixtures);
  if (path === "/api/search") return search(fixtures, url);
  const pages: Record<string, string> = {
    "/api/arts/personal-recommendations": url.searchParams.get("offset") === "20" ? "recommended-2.json" : "recommended.json",
    "/api/authors/501/arts": "author-501.json",
    "/api/series/701/arts": "series-701.json",
  };
  if (path === "/api/arts" && url.searchParams.get("only_litres_subscription_arts") === "true") {
    const o = url.searchParams.get("o");
    if (o === "new" || o === "popular") pages["/api/arts"] = `showcase-${o}.json`;
  }
  if (pages[path]) {
    const page = await fixture(fixtures, pages[path]!);
    return ok((page.payload.data as Art[]).map(live), page.payload.pagination);
  }
  if (path === "/api/wishlist/arts" && req.method === "GET") {
    const all = await allArts(fixtures);
    const data = [...state.wished!].map((id) => all.get(id)).filter((a): a is Art => !!a);
    return ok(data.map(live), { next_page: null, previous_page: null });
  }
  const wish = path.match(/^\/api\/wishlist\/arts\/(\d+)$/);
  if (wish && (req.method === "PUT" || req.method === "DELETE")) {
    const id = Number(wish[1]);
    if (!(await allArts(fixtures)).has(id)) return fail(404, "NotFound");
    if (req.method === "PUT") state.wished!.add(id);
    else state.wished!.delete(id);
    return new Response(null, { status: 204 });
  }
  const one = path.match(/^\/api\/arts\/(\d+)$/);
  if (one) {
    const id = Number(one[1]);
    const card = Bun.file(`${fixtures}/litres/art-${id}.json`);
    const a = (await card.exists()) ? ((await card.json()).payload.data as Art) : (await allArts(fixtures)).get(id);
    return a ? ok(live(a)) : fail(404, "NotFound");
  }
  const bm = path.match(/^\/api\/users\/me\/arts\/(\d+)\/fb3\/autobookmark$/);
  if (bm) return autobookmark(req, Number(bm[1]));
  return fail(404, "NotFound");
}
