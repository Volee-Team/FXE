// clinic-photo-upload: Tara adds a photo for a clinic's message board
// (20261202000001). The one way a photo enters the clinic-photos bucket:
// no client role may insert into it (the upload policy was dropped).
//
// POST <jpeg bytes>  ?clinic_id=<uuid>  with Tara's JWT.
//
//   * The caller must be an admin: is_admin(), asked AS the caller, so the
//     database decides, not a claim in the token.
//   * The body must be a JPEG (FF D8 ... FF D9) made only of the markers
//     jpeg.ts allows; every APPn but a plain JFIF APP0, and every COM
//     segment, is removed at the byte level: a phone's EXIF carries GPS,
//     and where FXE plays is hidden fact 10.
//   * After that it must be at most 1 MB (the bucket's own limit too). The
//     body is read as a stream and the read stops at the first byte past
//     2 MB, with or without a Content-Length: the apps send about 1600 px,
//     and metadata never makes up a megabyte.
//   * Written with the service role to <clinic id, lower case>/<uuid>.jpg,
//     never over an existing object; the answer is that path, which Tara's
//     app then passes to send_clinic_message.
//
// Answers: 200 { path }, 400 bad_clinic, 401 not_authenticated,
// 403 not_authorized, 404 no_such_clinic, 405, 413 too_large, 415 not_jpeg,
// 500 upload_failed. Pinned by tests/photos/run.sh.

import { admin, json } from "../_shared/supabase.ts";
import { withCors } from "../_shared/cors.ts";
import { createClient } from "npm:@supabase/supabase-js@2";
import { stripJpegMetadata } from "./jpeg.ts";
import { discardBody, readAtMost } from "./body.ts";

const MAX_STORED = 1024 * 1024;
const MAX_BODY = 2 * 1024 * 1024;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

// withCors: the web admin may upload from the browser (_shared/cors.ts).
Deno.serve(withCors(async (req) => { try { return await handle(req); } catch (e) { return json({ error: String((e as Error).message ?? e) }, 500); } }));

async function handle(req: Request): Promise<Response> {
  if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405);
  const auth = req.headers.get("Authorization") ?? "";
  if (!auth.startsWith("Bearer ")) return json({ error: "not_authenticated" }, 401);

  // The database decides who is an admin. Asked as the caller.
  const asUser = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_ANON_KEY")!, {
    global: { headers: { Authorization: auth } },
    auth: { persistSession: false },
  });
  const { data: user } = await asUser.auth.getUser();
  if (!user?.user) return json({ error: "not_authenticated" }, 401);
  const { data: isAdmin, error: adminErr } = await asUser.rpc("is_admin");
  if (adminErr || isAdmin !== true) return json({ error: "not_authorized" }, 403);

  const clinic = (new URL(req.url).searchParams.get("clinic_id") ?? "").toLowerCase();
  if (!UUID.test(clinic)) return json({ error: "bad_clinic" }, 400);
  const { data: row, error: cErr } = await admin.from("clinics").select("id").eq("id", clinic).maybeSingle();
  if (cErr) return json({ error: cErr.message }, 500);
  if (!row) return json({ error: "no_such_clinic" }, 404);

  const declared = Number(req.headers.get("Content-Length") ?? "0");
  if (declared > MAX_BODY) { await discardBody(req); return json({ error: "too_large" }, 413); }
  const raw = await readAtMost(req, MAX_BODY);
  if (!raw) return json({ error: "too_large" }, 413);

  const clean = stripJpegMetadata(raw);
  if (!clean) return json({ error: "not_jpeg" }, 415);
  if (clean.length > MAX_STORED) return json({ error: "too_large" }, 413);

  const path = `${clinic}/${crypto.randomUUID()}.jpg`;
  const { error: upErr } = await admin.storage.from("clinic-photos")
    .upload(path, clean, { contentType: "image/jpeg", upsert: false });
  if (upErr) return json({ error: "upload_failed", detail: upErr.message }, 500);
  return json({ path });
}

