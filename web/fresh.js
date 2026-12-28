// A page left open keeps running the code it was opened with: it reads new
// data, never new code. On 2026-12-27 Tara could not see a waiting sign-up,
// because her page was from before that evening's deploy.
//
// keepFresh() asks the site which version is live. If it is another one than
// the page is running, the page reloads itself, unless the person is in the
// middle of something: then a bar offers Refresh, and nothing they typed is
// lost. Asked as it opens, on coming back to it, and every five minutes.
// With the bar up, the next change of tab reloads (the function it returns).
import { VERSION } from "./version.js";

const TOLD = "fxe.reloadedFor";
const MINUTE = 60_000;

// The fetch both pages give supabase-js, so a reload can wait for a save that
// is on its way: the tap that sent it may be long over (a confirm box, 3G).
let pending = 0;
export const countedFetch = async (...args) => {
  pending++;
  try { return await fetch(...args); } finally { pending--; }
};
// Nothing sent or awaited for a third of a second. False after ten seconds.
async function settled() {
  for (let quiet = 0, i = 0; i < 100; i++) {
    quiet = pending ? 0 : quiet + 1;
    if (quiet > 3) return true;
    await new Promise((r) => setTimeout(r, 100));
  }
  return false;
}

// The import's own address, asked past every cache.
async function liveVersion() {
  try {
    const r = await fetch(new URL("./version.js", import.meta.url), { cache: "no-store", signal: AbortSignal.timeout?.(10_000) });
    return r.ok ? (/VERSION = "([^"]+)"/.exec(await r.text())?.[1] ?? null) : null;
  } catch { return null; }   // offline: ask again later
}

export function keepFresh({ busy }) {
  let asked = 0, asking = false, newer = null, touched = 0;
  for (const what of ["pointerdown", "keydown"]) document.addEventListener(what, () => { touched = Date.now(); }, true);

  const bar = (live) => {
    if (document.getElementById("new-version")) return;
    const el = document.createElement("div");
    el.id = "new-version";
    el.setAttribute("role", "status");
    el.innerHTML = `<span>A new version is available.</span> <button type="button">Refresh</button>`;
    el.querySelector("button").onclick = () => reload(live);
    document.body.append(el);
  };

  const reload = (live) => {
    try { sessionStorage.setItem(TOLD, live); } catch {}   // quiet: with no storage, triedAlready says yes and it only ever offers the bar
    location.reload();
  };

  // Reloaded for this one already and still on the old code (a cache on the way
  // that has not caught up): offer it, never reload in a loop.
  const triedAlready = (live) => {
    try { return sessionStorage.getItem(TOLD) === live; } catch { return true; }
  };

  async function check(returning) {
    if (asking) return;
    asking = true;
    const from = asked = Date.now();
    const live = await liveVersion();
    asking = false;
    if (!live) return;
    if (live === VERSION) { newer = null; document.getElementById("new-version")?.remove(); return; }   // a deploy taken back
    newer = live;
    // Nobody is looking at a hidden page, and someone just coming back has not
    // started anything, unless their first tap is already on its way (the tap
    // that brings a window forward also presses what is under it). In front of
    // someone reading, or after an answer that took seconds, it only offers.
    const quiet = () => (document.hidden || (returning && touched < from - 500 && Date.now() - from < 5000)) && !triedAlready(live) && !busy();
    if (quiet() && await settled() && quiet()) reload(live);
    else bar(live);
  }

  const back = () => { if (!document.hidden && Date.now() - asked > MINUTE / 2) check(true); };
  document.addEventListener("visibilitychange", back);
  window.addEventListener("focus", back);
  // Safari and Chrome bring a page back whole from memory with the Back button.
  window.addEventListener("pageshow", (e) => { if (e.persisted) check(true); });
  setInterval(() => check(false), 5 * MINUTE);
  check(true);

  // Moving to another tab: nothing on the last one is worth keeping.
  return () => {
    if (!newer || triedAlready(newer) || busy()) return false;
    reload(newer);
    return true;
  };
}

// Words someone typed that are still on the screen. Only fields that were
// typed in count: a page fills some boxes itself (the day on Courts, her
// texting number on Juniors), and those would have kept it old for good.
const before = new WeakMap();
const FIELD = "input:not([type=checkbox], [type=radio], [type=hidden]), textarea";
document.addEventListener("focusin", ({ target: f }) => { if (f.matches?.(FIELD) && !before.has(f)) before.set(f, f.value); }, true);
export const typedWords = () => [...document.querySelectorAll(FIELD)]
  .some((f) => before.has(f) && f.value !== before.get(f) && f.offsetParent !== null);
