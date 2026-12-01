// Removing a JPEG's metadata at the byte level, without decoding the image.
//
// Why: a phone's JPEG carries the place it was taken (EXIF GPS, in APP1),
// and where FXE plays is hidden fact 10 (hard rule 1, decision 10). The
// apps compress before upload, but a client is not where a hidden fact is
// enforced, so the server removes it.
//
// An allowlist (the sql-auditor's second pass, 2026-12-01), so a marker
// nobody thought of is refused rather than passed through:
//   kept     SOI; SOF0-3, 5-7, 9-11, 13-15 (C0-C3, C5-C7, C9-CB, CD-CF);
//            DHT (C4); DAC (CC); DQT (DB); DNL (DC); DRI (DD); SOS (DA) and
//            the scan data after it; RST0-7 (D0-D7) and TEM (01); EOI; and
//            an APP0 only when it is the plain JFIF header: length 16,
//            "JFIF\0", so no thumbnail;
//   dropped  any other APP0 (a JFXX or JFIF thumbnail is a whole JPEG and
//            can carry its own Exif and GPS), APP1-APP15 (EXIF and GPS, XMP,
//            ICC, MPF, maker notes, Photoshop), COM, and everything after
//            the first EOI (MPF's second image, an iPhone's gain map);
//   refused  every other marker, a segment whose length runs past the end
//            or is under 2, a file without FF D8 at the start and FF D9 at
//            the end, and a file without a scan.
//
// Losing the ICC profile (APP2) means a Display P3 photo is read as sRGB:
// colours shift slightly. The apps send sRGB JPEGs, so this costs nothing.
//
// The output is written into one buffer the size of the input (it can only
// shrink), so a file of many tiny segments costs no more memory than one.

const SOI = 0xd8, EOI = 0xd9, SOS = 0xda, APP0 = 0xe0, COM = 0xfe;
const JFIF = [0x4a, 0x46, 0x49, 0x46, 0x00];

function kept(m: number): boolean {
  return (m >= 0xc0 && m <= 0xcf && m !== 0xc8) // SOFn, DHT C4, DAC CC; not JPG C8
    || m === 0xdb || m === 0xdc || m === 0xdd || m === SOS;
}

function metadata(m: number): boolean {
  return (m >= 0xe0 && m <= 0xef) || m === COM;
}

function standalone(m: number): boolean {
  return m === 0x01 || (m >= 0xd0 && m <= 0xd7); // TEM, RST0..RST7
}

function plainJfif(b: Uint8Array, i: number, len: number): boolean {
  if (len !== 16) return false;
  for (let k = 0; k < JFIF.length; k++) if (b[i + 4 + k] !== JFIF[k]) return false;
  return true;
}

export function stripJpegMetadata(b: Uint8Array): Uint8Array | null {
  const n = b.length;
  // Only the start is checked here: the loop below needs an EOI and stops at
  // the first, so bytes after it (padding, a camera's trailer) are dropped
  // rather than refused (review 2026-12-01).
  if (n < 4 || b[0] !== 0xff || b[1] !== SOI) return null;
  const out = new Uint8Array(n);
  let o = 0;
  const copy = (from: number, to: number) => { out.set(b.subarray(from, to), o); o += to - from; };
  copy(0, 2);
  let i = 2, sawSos = false;
  while (i < n) {
    if (b[i] !== 0xff) return null;
    while (i + 1 < n && b[i + 1] === 0xff) i++; // fill bytes before a marker
    if (i + 1 >= n) return null;
    const m = b[i + 1];
    if (m === EOI) {
      copy(i, i + 2);
      return sawSos ? out.subarray(0, o) : null; // anything after EOI is dropped
    }
    if (standalone(m)) { copy(i, i + 2); i += 2; continue; }
    if (!kept(m) && !metadata(m)) return null;
    if (i + 4 > n) return null;
    const len = (b[i + 2] << 8) | b[i + 3];
    if (len < 2 || i + 2 + len > n) return null;
    if (kept(m) || (m === APP0 && plainJfif(b, i, len))) copy(i, i + 2 + len);
    i += 2 + len;
    if (m === SOS) {
      sawSos = true;
      // Scan data runs to the next marker that is not a stuffed byte (FF 00)
      // or a restart (FF D0..D7). Progressive JPEGs then carry more tables
      // and another SOS, which the loop above reads as usual, so an APPn
      // placed between scans is removed too.
      let j = i;
      while (j + 1 < n && !(b[j] === 0xff && b[j + 1] !== 0x00 && !(b[j + 1] >= 0xd0 && b[j + 1] <= 0xd7))) j++;
      if (j + 1 >= n) return null;
      copy(i, j);
      i = j;
    }
  }
  return null; // ran out without an EOI
}
