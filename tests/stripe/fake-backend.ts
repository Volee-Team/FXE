// The two servers an edge function talks to, in memory: enough of PostgREST
// for the filters these functions send, and whatever the test says Stripe or
// Apple answers. It lets a test run the real index.ts with no Docker and
// produce what the mocks in run.sh cannot: a charge Stripe takes on the spot,
// an outage, two calls at once. The filters themselves are proved against the
// real PostgREST by run.sh; an operator missing here throws, never matches.

type Row = Record<string, unknown>;
export type Backend = {
  db: Record<string, Row[]>;
  writes: { table: string; id: unknown; patch: Row }[];
  /** Requests to anything but Supabase, in order: "POST /v1/refunds". */
  calls: string[];
  outside: (req: Request, url: URL) => Response | Promise<Response>;
  isAdmin: boolean;
  /** A table whose every request the database refuses. */
  broken?: string;
};

export const SUPABASE = "http://supabase.fake";
const answer = (body: unknown, status = 200, headers: Record<string, string> = {}) =>
  new Response(status === 204 ? null : JSON.stringify(body), { status, headers: { "content-type": "application/json", ...headers } });

// Commas outside parentheses and quotes.
function split(s: string): string[] {
  const out: string[] = []; let depth = 0, quoted = false, cur = "";
  for (const c of s) {
    if (c === '"') quoted = !quoted;
    if (!quoted && c === "(") depth++;
    if (!quoted && c === ")") depth--;
    if (c === "," && depth === 0 && !quoted) { out.push(cur); cur = ""; } else cur += c;
  }
  return [...out, cur];
}

function test(row: Row, column: string, expr: string): boolean {
  if (expr.startsWith("not.")) {
    const inner = expr.slice(4);
    // SQL: NOT of an unknown is unknown, so a null matches neither.
    if (!inner.startsWith("is.") && (row[column] ?? null) === null) return false;
    return !test(row, column, inner);
  }
  const dot = expr.indexOf("."), op = expr.slice(0, dot), want = expr.slice(dot + 1).replace(/^"(.*)"$/, "$1");
  const have = row[column] ?? null;
  if (op === "is") return want === "null" ? have === null : String(have) === want;
  if (have === null) return false;
  switch (op) {
    case "eq": return String(have) === want;
    case "neq": return String(have) !== want;
    case "lt": return String(have) < want;
    case "lte": return String(have) <= want;
    case "gt": return String(have) > want;
    case "gte": return String(have) >= want;
    case "like": return want.endsWith("*") && String(have).startsWith(want.slice(0, -1));
    default: throw new Error(`fake PostgREST: no operator ${op}`);
  }
}

function logic(row: Row, term: string): boolean {
  const group = /^(and|or)\((.*)\)$/.exec(term);
  if (!group) return test(row, term.slice(0, term.indexOf(".")), term.slice(term.indexOf(".") + 1));
  const parts = split(group[2]).map((t) => logic(row, t));
  return group[1] === "and" ? parts.every(Boolean) : parts.some(Boolean);
}

async function postgrest(b: Backend, req: Request, url: URL): Promise<Response> {
  const table = url.pathname.replace("/rest/v1/", "");
  if (table === "rpc/is_admin") return answer(b.isAdmin);
  if (table === b.broken) return answer({ code: "XX000", message: `relation "${table}" is on fire` }, 500);
  const rows = b.db[table] ??= [];
  const single = (req.headers.get("accept") ?? "").includes("vnd.pgrst.object");
  // Read before the filter runs: from here on, one request is one step.
  const body = req.method === "POST" || req.method === "PATCH" ? await req.json() : null;
  if (req.method === "POST") {
    const added: Row[] = [];
    for (const r of Array.isArray(body) ? body : [body]) {
      const key = url.searchParams.get("on_conflict");
      if (key && rows.some((x) => x[key] === r[key])) continue;
      const row = { id: crypto.randomUUID(), ...r };
      rows.push(row); added.push(row); b.writes.push({ table, id: row.id, patch: r });
    }
    return answer(added, 201);
  }
  let hit = rows.filter((row) => [...url.searchParams].every(([k, v]) =>
    ["select", "order", "limit", "columns"].includes(k) ? true
      : k === "or" ? logic(row, `or${v}`) : test(row, k, v)));
  const order = url.searchParams.get("order")?.split(".")[0];
  if (order) hit = hit.toSorted((x, y) => String(x[order]).localeCompare(String(y[order])));
  hit = hit.slice(0, Number(url.searchParams.get("limit") ?? Infinity));
  if (req.method === "DELETE") { b.db[table] = rows.filter((r) => !hit.includes(r)); return answer(null, 204); }
  if (req.method === "PATCH") {
    for (const row of hit) { Object.assign(row, body); b.writes.push({ table, id: row.id, patch: body }); }
  }
  // Copies: a caller that holds a row must not see later writes to it.
  if (req.method === "HEAD") return new Response(null, { headers: { "content-range": `*/${hit.length}` } });
  if (single) return hit.length === 1 ? answer({ ...hit[0] }) : answer({ code: "PGRST116", message: "not one row", details: `${hit.length} rows` }, 406);
  return answer(hit.map((r) => ({ ...r })));
}

/** Points fetch at the fake and hands back an index.ts's handler. */
export async function serve(b: Backend, path: string): Promise<(req: Request) => Promise<Response>> {
  globalThis.fetch = async (input: RequestInfo | URL, init?: RequestInit) => {
    const req = new Request(input, init), url = new URL(req.url);
    if (url.origin !== SUPABASE) { b.calls.push(`${req.method} ${url.pathname}`); return await b.outside(req, url); }
    if (url.pathname === "/auth/v1/user") return answer({ id: "tara", aud: "authenticated" });
    return await postgrest(b, req, url);
  };
  Deno.env.set("SUPABASE_URL", SUPABASE);
  Deno.env.set("SUPABASE_SERVICE_ROLE_KEY", "service");
  Deno.env.set("SUPABASE_ANON_KEY", "anon");
  let handler: ((req: Request) => Promise<Response>) | null = null;
  const real = Deno.serve;
  // deno-lint-ignore no-explicit-any
  (Deno as any).serve = (h: any) => { handler = h; return {}; };
  try { await import(new URL(path, import.meta.url).href); } finally { Deno.serve = real; }
  if (!handler) throw new Error(`${path} served nothing`);
  return handler;
}

export const reply = answer;
export function eq(actual: unknown, expected: unknown, what = "") {
  const a = JSON.stringify(actual), e = JSON.stringify(expected);
  if (a !== e) throw new Error(`${what ? what + ": " : ""}expected ${e}, got ${a}`);
}
