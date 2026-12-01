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
    if (total > max) { await reader.cancel(); return null; }
    chunks.push(value);
  }
  const out = new Uint8Array(total);
  let o = 0;
  for (const c of chunks) { out.set(c, o); o += c.length; }
  return out;
}
