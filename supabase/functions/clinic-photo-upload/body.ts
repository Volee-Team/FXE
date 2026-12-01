// Reading an upload's body with a limit (the sql-auditor's second pass,
// 2026-12-01). A request sent chunked has no Content-Length, so counting the
// bytes as they arrive is the only limit that always holds. The local
// gateway buffers a chunked request and forwards it with a Content-Length,
// so tests/photos/run.sh cannot reach this path through it;
// tests/photos/body.test.ts calls it directly.
// The body, or null as soon as it passes max bytes. A chunked request has no
// Content-Length, so the count is the only limit; the stream is cancelled
// rather than drained.
export async function readAtMost(req: Request, max: number): Promise<Uint8Array | null> {
  if (!req.body) return new Uint8Array(0);
  const reader = req.body.getReader();
  const chunks: Uint8Array[] = [];
  let total = 0;
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    total += value.length;
    if (total > max) { await discardRest(reader, total); return null; }
    chunks.push(value);
  }
  const out = new Uint8Array(total);
  let o = 0;
  for (const c of chunks) { out.set(c, o); o += c.length; }
  return out;
}

// How much of a refused body is read and dropped before the reply. The
// edge runtime from Supabase CLI 2.115 (and so, presumably, hosted) sends no
// reply at all while a request body is left unread: an early 413 hung until
// the gateway's 504 (CI, 2026-12-01; reproduced locally, 70 s). Reading the
// rest and dropping it lets the 413 out. Past this many bytes the stream is
// cancelled instead, so a body that never ends cannot hold the function.
export const DISCARD_LIMIT = 16 * 1024 * 1024;

// `seen` is what was already read, so the limit is on the whole body.
async function discardRest(reader: ReadableStreamDefaultReader<Uint8Array>, seen = 0): Promise<void> {
  for (;;) {
    const { done, value } = await reader.read();
    if (done) return;
    seen += value.length;
    if (seen > DISCARD_LIMIT) { await reader.cancel(); return; }
  }
}

// The whole body, read and dropped (up to DISCARD_LIMIT), for a refusal made
// before reading it.
export async function discardBody(req: Request): Promise<void> {
  if (!req.body) return;
  await discardRest(req.body.getReader());
}

