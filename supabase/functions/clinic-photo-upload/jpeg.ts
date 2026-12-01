// Removing a JPEG's metadata at the byte level, without decoding the image.
//
// Why: a phone's JPEG carries the place it was taken (EXIF GPS, in APP1),
// and where FXE plays is hidden fact 10 (hard rule 1, decision 10). The
// apps compress before upload, but a client is not where a hidden fact is
// enforced, so the server removes it.
//
// What is kept: every marker that describes the image (SOF, DQT, DHT, DRI,
// SOS and the entropy-coded data after each SOS, restart markers) and APP0
// (JFIF: density and version, nothing about a place). What is removed:
// APP1 to APP15 (EXIF and its GPS block, XMP, ICC profiles, MPF, maker
// notes, Photoshop IRB) and COM (free text). Anything after the end-of-image
// marker is dropped as well: that is where MPF puts secondary images (an
// iPhone's gain map), which carry their own EXIF.
//
// Losing the ICC profile (APP2) means a Display P3 photo is read as sRGB:
// colours shift slightly. The apps send sRGB JPEGs, so this costs nothing.
//
// Returns null for anything that is not a well-formed JPEG: no FF D8 at the
// start, no FF D9 at the end, a segment that runs past the end, no SOS.

const SOI = 0xd8, EOI = 0xd9, SOS = 0xda, APP0 = 0xe0, COM = 0xfe;

function standalone(m: number): boolean {
  return m === 0x01 || (m >= 0xd0 && m <= 0xd7); // TEM, RST0..RST7
}

export function stripJpegMetadata(b: Uint8Array): Uint8Array | null {
  const n = b.length;
  if (n < 4 || b[0] !== 0xff || b[1] !== SOI || b[n - 2] !== 0xff || b[n - 1] !== EOI) return null;
  const out: Uint8Array[] = [b.subarray(0, 2)];
  let i = 2, sawSos = false;
  while (i < n) {
    if (b[i] !== 0xff) return null;
    while (i + 1 < n && b[i + 1] === 0xff) i++; // fill bytes before a marker
    if (i + 1 >= n) return null;
    const m = b[i + 1];
    if (m === EOI) {
      out.push(b.subarray(i, i + 2));
      return sawSos ? concat(out) : null; // anything after EOI is dropped
    }
    if (m === SOI || m === 0x00) return null;
    if (standalone(m)) { out.push(b.subarray(i, i + 2)); i += 2; continue; }
    if (i + 4 > n) return null;
    const len = (b[i + 2] << 8) | b[i + 3];
    if (len < 2 || i + 2 + len > n) return null;
    const metadata = (m > APP0 && m <= 0xef) || m === COM;
    if (!metadata) out.push(b.subarray(i, i + 2 + len));
    i += 2 + len;
    if (m === SOS) {
      sawSos = true;
      // Entropy-coded data runs to the next marker that is not a stuffed
      // byte (FF 00) or a restart (FF D0..D7). Progressive JPEGs then carry
      // more tables and another SOS, which the loop above reads as usual,
      // so an APPn placed between scans is removed too.
      let j = i;
      while (j + 1 < n && !(b[j] === 0xff && b[j + 1] !== 0x00 && !(b[j + 1] >= 0xd0 && b[j + 1] <= 0xd7))) j++;
      if (j + 1 >= n) return null;
      out.push(b.subarray(i, j));
      i = j;
    }
  }
  return null; // ran out without an EOI
}

function concat(parts: Uint8Array[]): Uint8Array {
  const total = parts.reduce((s, p) => s + p.length, 0);
  const r = new Uint8Array(total);
  let o = 0;
  for (const p of parts) { r.set(p, o); o += p.length; }
  return r;
}
