// Photos on a clinic's message (Tara, 2026-11-23: "able to add pictures to the
// message board for a clinic"; the server's half is 20261202000001).
//
// Kept apart from index.html, as saved-messages.js is. A photo is made ready in
// the browser as she picks it, and uploaded only when she sends: the upload
// function answers with a path, and send_clinic_message takes the paths.

const LONG_SIDE = 1600, MAX_BYTES = 1_000_000;   // the bucket refuses past 1 MB (1,048,576)
const CANT_ADD = "Couldn't add that photo.";
// What an iPhone saves. Safari opens one; Chrome and Firefox cannot.
const IPHONE = "This browser can't open iPhone photos. Use Safari.";
const isHeic = (file) => /^image\/hei[cf]/.test(file.type) || /\.hei[cf]$/i.test(file.name);

// An upright JPEG of any picture this browser can read; it throws on one it
// can't (HEIC in Chrome). Drawn from an <img>, which turns a sideways camera
// photo the right way up. Lower quality first, then smaller, until it fits.
export async function toJpeg(file) {
  const url = URL.createObjectURL(file);
  try {
    const img = new Image();
    img.src = url;
    await img.decode();
    const canvas = document.createElement("canvas"), pen = canvas.getContext("2d");
    for (let scale = Math.min(1, LONG_SIDE / Math.max(img.naturalWidth, img.naturalHeight)); ; scale *= 0.75) {
      canvas.width = Math.max(1, Math.round(img.naturalWidth * scale));
      canvas.height = Math.max(1, Math.round(img.naturalHeight * scale));
      pen.fillStyle = "#FFFFFF";   // a JPEG has no see-through: it would turn black
      pen.fillRect(0, 0, canvas.width, canvas.height);
      pen.imageSmoothingQuality = "high";
      pen.drawImage(img, 0, 0, canvas.width, canvas.height);
      for (const quality of [0.85, 0.7, 0.55, 0.4]) {
        const blob = await new Promise((done) => canvas.toBlob(done, "image/jpeg", quality));
        if (!blob) throw new Error(CANT_ADD);
        if (blob.size <= MAX_BYTES) return blob;
      }
    }
  } finally { URL.revokeObjectURL(url); }
}

// add and picker (the button and the file input behind it), list (container),
// alt (each picture's words), changed() when what would be sent is different
// now, say(text) for the dialog's message line.
export function wireMessagePhotos(sb, { add, picker, list, alt, changed, say }) {
  let photos = [], opening = 0, made = 0, working = Promise.resolve();

  function draw() {
    list.replaceChildren(...photos.map((p) => {
      const box = document.createElement("div"), img = document.createElement("img"), remove = document.createElement("button");
      box.className = "msg-photo";
      img.src = p.url; img.alt = alt;
      remove.type = "button"; remove.className = "small"; remove.textContent = "Remove";
      remove.onclick = () => {
        const i = photos.indexOf(p);
        photos.splice(i, 1);
        URL.revokeObjectURL(p.url);
        changed(); draw();
        (list.querySelectorAll("button")[i] || add).focus();   // the keyboard's place
      };
      box.append(img, remove);
      return box;
    }));
  }

  add.onclick = () => picker.click();
  picker.onchange = () => {
    const files = [...picker.files], mine = opening;
    picker.value = "";   // so the same file can be picked again after Remove
    if (!files.length) return;
    changed(); say("");
    working = working.then(async () => {
      let failed = "";
      for (const file of files) {
        if (mine !== opening) return;
        const blob = await toJpeg(file).catch((e) => { console.error(e); return null; });
        if (mine !== opening) return;   // picked for a message she has closed
        if (!blob) { failed = isHeic(file) ? IPHONE : failed || CANT_ADD; continue; }
        photos.push({ id: ++made, blob, url: URL.createObjectURL(blob), path: null, sentAs: null });
        draw();
      }
      if (failed) say(failed);
    });
  };

  const upload = async (clinic, p) => {
    const { data, error } = await sb.functions.invoke(`clinic-photo-upload?clinic_id=${clinic}`,
      { body: p.blob, headers: { "Content-Type": "image/jpeg" } });
    if (data?.path) { p.path = data.path; return; }
    // No answer at all (the browser's own error) reads as that; any refusal is
    // this photo's.
    throw error?.context instanceof Error ? error.context : new Error(CANT_ADD);
  };

  return {
    clear() {
      opening++;
      for (const p of photos) URL.revokeObjectURL(p.url);
      photos = []; draw();
    },
    // Every picture picked so far has been made ready, or has failed.
    ready: () => working,
    picked: () => [...photos],
    // Uploads what is not up yet, then post(paths). `words` is everything else
    // that decides what goes out. A try that failed keeps its paths, so the next
    // one uploads nothing twice. stillYes() is asked once they are all up: false,
    // and it goes nowhere and answers { stopped: true }.
    async send(clinic, picked, words, stillYes, post) {
      // A try that got no answer may have gone out, and a photo goes on one
      // message only. The same message again is the same paths, and photo_in_use
      // then says it did go. Different words need fresh copies.
      for (const p of picked) if (p.sentAs && p.sentAs !== words) p.path = p.sentAs = null;
      // All of them settle before an error is said, or a second try could
      // upload one that was still on its way.
      const failed = (await Promise.allSettled(picked.filter((p) => !p.path).map((p) => upload(clinic, p))))
        .find((r) => r.status === "rejected");
      if (!stillYes()) return { stopped: true };
      if (failed) return { error: failed.reason };
      for (const p of picked) p.sentAs = words;
      const { error } = await post(picked.map((p) => p.path));
      if (!error || error.message === "photo_in_use") return { error: null };
      if (error.code) for (const p of picked) p.sentAs = null;   // refused: it did not go
      if (error.message !== "photo_not_found") return { error };
      for (const p of picked) p.path = null;                     // gone from the server: up again next time
      return { error: new Error(CANT_ADD) };
    },
  };
}
