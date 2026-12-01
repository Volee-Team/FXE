// clinic-photo-purge: the nightly removal of old clinic photos
// (John, 2026-12-01: photos go 90 days after their clinic ends; "yeah 90
// days works"). The message text stays, and so does photo_paths on the
// message, so the apps can show "Photo removed" where a photo was.
//
// POST with "Authorization: Bearer <PHOTO_PURGE_TOKEN>", from the nightly
// retention job in .github/workflows/backup.yml. The token is a random
// value made once and kept in two places: this function's secret
// (supabase secrets set PHOTO_PURGE_TOKEN=<value>) and the GitHub Actions
// secret of the same name. It is not the service role key (the sql-auditor,
// 2026-12-01): that key opens the whole database, so it never leaves the
// platform; this token can do one thing, remove expired photos. Compared in
// constant time; an unset or empty token refuses everyone. JWT verification
// is off at the gateway (config.toml): the token is not a JWT. The service
// role the platform injects is used only inside, by the client in
// _shared/supabase.ts.
//
// Which photos: public.expired_clinic_photos(), service_role only, every
// object in clinic-photos whose clinic ended more than 90 days ago (sent or
// not). Removed through the Storage API (storage.from().remove), never by a
// SQL delete on storage.objects, which would leave the file behind and which
// storage.protect_delete refuses.
//
// Answers: 200 { removed }, 401 not_authorized, 405, 500.
// Pinned by tests/photos/run.sh (section h) and tests/sql/clinic_photos.sql.

import { admin, json } from "../_shared/supabase.ts";

Deno.serve(async (req) => { try { return await handle(req); } catch (e) { return json({ error: String((e as Error).message ?? e) }, 500); } });

function timingSafeEqual(a: string, b: string): boolean {
  const x = new TextEncoder().encode(a), y = new TextEncoder().encode(b);
  if (x.length !== y.length) return false;
  let d = 0;
  for (let i = 0; i < x.length; i++) d |= x[i] ^ y[i];
  return d === 0;
}

async function handle(req: Request): Promise<Response> {
  if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405);
  const token = Deno.env.get("PHOTO_PURGE_TOKEN") ?? "";
  const given = (req.headers.get("Authorization") ?? "").replace(/^Bearer /, "");
  if (!token || !timingSafeEqual(given, token)) return json({ error: "not_authorized" }, 401);

  let removed = 0;
  // A few hundred at most on any night; the loop ends when a pass finds none.
  for (let pass = 0; pass < 20; pass++) {
    const { data, error } = await admin.rpc("expired_clinic_photos", { p_limit: 100 });
    if (error) return json({ error: error.message, removed }, 500);
    const names = (data ?? []) as string[];
    if (names.length === 0) break;
    const { error: rmErr } = await admin.storage.from("clinic-photos").remove(names);
    if (rmErr) return json({ error: rmErr.message, removed }, 500);
    removed += names.length;
  }
  return json({ removed });
}
