// The upload's body limit (supabase/functions/clinic-photo-upload/body.ts),
// called directly with a streamed body that has no Content-Length: the case
// the local gateway hides by buffering a chunked request.
//
//   deno test tests/photos/body.test.ts

import { assertEquals } from "jsr:@std/assert@1";
import { DISCARD_LIMIT, discardBody, readAtMost } from "../../supabase/functions/clinic-photo-upload/body.ts";

const MB = 1024 * 1024;

// A body of `chunks` pieces of `size` bytes each, counting how many pieces
// were pulled and whether the reader cancelled it.
function streamed(chunks: number, size: number) {
  const seen = { pulled: 0, cancelled: false };
  const body = new ReadableStream<Uint8Array>({
    pull(c) {
      if (seen.pulled === chunks) { c.close(); return; }
      seen.pulled++;
      c.enqueue(new Uint8Array(size).fill(seen.pulled));
    },
    cancel() { seen.cancelled = true; },
  });
  return { req: new Request("http://x/", { method: "POST", body }), seen };
}

// A refused body is read to its end and dropped: the edge runtime of Supabase
// CLI 2.115 sends no reply while a body is left unread (CI, 2026-12-01: the
// 413 became a 504 after 70 s). Past DISCARD_LIMIT it is cancelled instead,
// so a body that never ends cannot hold the function.
Deno.test("a streamed body past the limit is refused, and read to its end so the reply can go", async () => {
  const { req, seen } = streamed(10, MB); // 10 MB, no Content-Length
  assertEquals(req.headers.get("Content-Length"), null);
  assertEquals(await readAtMost(req, 2 * MB), null);
  assertEquals(seen.pulled, 10);
  assertEquals(seen.cancelled, false);
});

Deno.test("a refused body past 16 MB is cancelled, not read to its end", async () => {
  assertEquals(DISCARD_LIMIT, 16 * MB);
  const { req, seen } = streamed(1000, MB); // 1 GB
  assertEquals(await readAtMost(req, 2 * MB), null);
  assertEquals(seen.cancelled, true);
  assertEquals(seen.pulled <= 18, true, `pulled ${seen.pulled} of 1000 chunks`);
});

Deno.test("a body refused before reading is read to its end, or cancelled past 16 MB", async () => {
  const small = streamed(5, MB);
  await discardBody(small.req);
  assertEquals([small.seen.pulled, small.seen.cancelled], [5, false]);
  const big = streamed(1000, MB);
  await discardBody(big.req);
  assertEquals(big.seen.cancelled, true);
  assertEquals(big.seen.pulled <= 18, true, `pulled ${big.seen.pulled} of 1000 chunks`);
});

Deno.test("a streamed body at the limit is read whole", async () => {
  const { req } = streamed(2, MB);
  const got = await readAtMost(req, 2 * MB);
  assertEquals(got?.length, 2 * MB);
  assertEquals([got![0], got![MB], got![2 * MB - 1]], [1, 2, 2]);
});

Deno.test("one byte over the limit is refused", async () => {
  const { req } = streamed(1, 2 * MB + 1);
  assertEquals(await readAtMost(req, 2 * MB), null);
});
