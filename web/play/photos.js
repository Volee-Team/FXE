// The photos under Tara's messages on a clinic's page (20261202000001).
//
// Each is downloaded as the signed-in member, never through a signed URL (one
// works for anyone who has it; the server refuses to make one), kept out of the
// browser's cache, shown from a blob URL, and let go the moment the page it is
// on is redrawn or left: this browser may be another member's next.
import { esc } from "../helpers.js";

export const photosHtml = (paths) => paths?.length
  ? `<div class="photos">${paths.map((p) => `<div class="photo" data-photo-path="${esc(p)}"></div>`).join("")}</div>` : "";

// `alt`: each picture's words.
export function wirePhotos(sb, view, alt) {
  const dialog = document.getElementById("photo"), big = document.getElementById("photo-big");
  let boxes = [], urls = [], page = new AbortController(), opener = null;

  function letGo() {
    page.abort(); page = new AbortController();
    urls.forEach((u) => URL.revokeObjectURL(u));
    boxes = []; urls = [];
    if (dialog.open) dialog.close();
  }
  // Every screen is drawn by replacing what is in <main>.
  new MutationObserver(() => { if (boxes.length && !boxes[0].isConnected) letGo(); }).observe(view, { childList: true });

  function enlarge(button, url) {
    opener = button; big.src = url; big.alt = alt;
    dialog.showModal();
  }
  document.getElementById("photo-close").onclick = () => dialog.close();
  dialog.onclick = (e) => { if (e.target === dialog) dialog.close(); };   // outside it
  dialog.onclose = () => {
    big.removeAttribute("src");
    // An iPhone never gave the tapped photo the focus, so it is put there.
    if (opener?.isConnected) opener.focus({ preventScroll: true });
    opener = null;
  };

  // A missing object is a 404 inside the answer, whatever status carries it.
  const gone = (e) => e?.status === 404 || String(e?.statusCode) === "404" || e?.code === "NoSuchKey";

  async function load(box, again = false) {
    const { signal } = page, path = box.dataset.photoPath;
    try {
      const { data, error } = await sb.storage.from("clinic-photos").download(path, {}, { signal, cache: "no-store", priority: "low" });
      if (signal.aborted) return;
      if (error) throw error;
      const url = URL.createObjectURL(data), img = new Image();
      urls.push(url);
      img.src = url; img.alt = alt;
      await img.decode();
      if (signal.aborted) return;
      const button = document.createElement("button");
      button.type = "button"; button.className = "open"; button.dataset.photo = path;
      button.append(img);
      button.onclick = () => enlarge(button, url);
      box.replaceChildren(button);
    } catch (e) {
      if (signal.aborted) return;
      // "says": read out (place.js) only as the answer to a Try again.
      const says = again ? " says" : "";
      if (gone(e)) { box.innerHTML = `<p class="caption${says}">Photo removed</p>`; return; }
      box.innerHTML = `<p class="caption${says}">Couldn't load this photo.</p><button type="button" class="link underline" data-photo="${esc(path)}">Try again</button>`;
      const retry = box.querySelector("button");
      retry.onclick = () => { retry.disabled = true; load(box, true); };
    }
  }

  // The page just drawn: fetch its photos. Nothing waits for them.
  return () => {
    letGo();
    boxes = [...view.querySelectorAll("[data-photo-path]")];
    for (const box of boxes) load(box);
  };
}
