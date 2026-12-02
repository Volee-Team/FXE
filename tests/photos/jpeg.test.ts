// The byte-level metadata strip (supabase/functions/clinic-photo-upload/jpeg.ts)
// on the shapes a real file can take that the 16x16 test image does not:
// fill bytes, stuffed bytes and restart markers inside scan data, a
// progressive file with an APPn between scans, and broken files.
//
//   deno test tests/photos/jpeg.test.ts
//
// Expected bytes are written out by hand from the JPEG rules, not produced
// by the function.

import { assertEquals } from "jsr:@std/assert@1";
import { stripJpegMetadata } from "../../supabase/functions/clinic-photo-upload/jpeg.ts";

const B = (...xs: number[]) => new Uint8Array(xs);
const SOI = [0xff, 0xd8], EOI = [0xff, 0xd9];
// A plain JFIF APP0: length 16, "JFIF\0", version 1.1, no units, density
// 1x1, no thumbnail. The only APP0 that is kept.
const APP0 = [0xff, 0xe0, 0x00, 0x10, 0x4a, 0x46, 0x49, 0x46, 0x00, 0x01, 0x01, 0x00, 0x00, 0x01, 0x00, 0x01, 0x00, 0x00];
const APP1 = [0xff, 0xe1, 0x00, 0x06, 0x45, 0x78, 0x69, 0x66]; // "Exif"
const COM = [0xff, 0xfe, 0x00, 0x03, 0x47];                  // "G"
const DQT = [0xff, 0xdb, 0x00, 0x03, 0x01];
const SOS = [0xff, 0xda, 0x00, 0x03, 0x01];

Deno.test("APP1 and COM go, APP0 and the tables stay", () => {
  const input = B(...SOI, ...APP0, ...APP1, ...COM, ...DQT, ...SOS, 0x11, 0x22, ...EOI);
  assertEquals(stripJpegMetadata(input), B(...SOI, ...APP0, ...DQT, ...SOS, 0x11, 0x22, ...EOI));
});

Deno.test("every APPn from APP1 to APP15 goes", () => {
  const apps = [];
  for (let m = 0xe1; m <= 0xef; m++) apps.push(0xff, m, 0x00, 0x03, 0x00);
  const input = B(...SOI, ...APP0, ...apps, ...SOS, 0x01, ...EOI);
  assertEquals(stripJpegMetadata(input), B(...SOI, ...APP0, ...SOS, 0x01, ...EOI));
});

Deno.test("scan data keeps stuffed FF 00 and restart markers", () => {
  const scan = [0x12, 0xff, 0x00, 0x34, 0xff, 0xd0, 0x56, 0xff, 0xd7, 0x78];
  const input = B(...SOI, ...SOS, ...scan, ...EOI);
  assertEquals(stripJpegMetadata(input), B(...SOI, ...SOS, ...scan, ...EOI));
});

Deno.test("an APP1 between two progressive scans goes", () => {
  const input = B(...SOI, ...SOS, 0x01, ...APP1, ...DQT, ...SOS, 0x02, ...EOI);
  assertEquals(stripJpegMetadata(input), B(...SOI, ...SOS, 0x01, ...DQT, ...SOS, 0x02, ...EOI));
});

Deno.test("fill bytes before a marker are skipped, the marker read", () => {
  const input = B(...SOI, 0xff, 0xff, ...APP1, ...SOS, 0x01, ...EOI);
  assertEquals(stripJpegMetadata(input), B(...SOI, ...SOS, 0x01, ...EOI));
});

Deno.test("everything after the first EOI goes (MPF's second image)", () => {
  const input = B(...SOI, ...SOS, 0x01, ...EOI, ...SOI, ...APP1, ...SOS, 0x02, ...EOI);
  assertEquals(stripJpegMetadata(input), B(...SOI, ...SOS, 0x01, ...EOI));
});

Deno.test("bytes after the EOI are dropped, not refused (padding, a camera trailer)", () => {
  // Zero padding, then a trailer ending "SEFT" as a Samsung original's does.
  const input = B(...SOI, ...SOS, 0x01, ...EOI, 0x00, 0x00, 0x00, 0x53, 0x45, 0x46, 0x54);
  assertEquals(stripJpegMetadata(input), B(...SOI, ...SOS, 0x01, ...EOI));
});

Deno.test("broken files are refused", () => {
  assertEquals(stripJpegMetadata(B(0x89, 0x50, 0x4e, 0x47)), null);                 // PNG
  assertEquals(stripJpegMetadata(B(...SOI, ...SOS, 0x01)), null);                    // no EOI
  assertEquals(stripJpegMetadata(B(...SOI, ...APP0, ...EOI)), null);                 // no scan
  assertEquals(stripJpegMetadata(B(...SOI, 0xff, 0xe1, 0x40, 0x00, ...EOI)), null);  // segment past the end
  assertEquals(stripJpegMetadata(B(...SOI, 0xff, 0xe1, 0x00, 0x01, ...SOS, 0x01, ...EOI)), null); // length under 2
  assertEquals(stripJpegMetadata(B(...SOI, 0x00, ...SOS, 0x01, ...EOI)), null);      // not a marker
});

Deno.test("an APP0 JFXX thumbnail carrying Exif goes", () => {
  // "JFXX\0", extension code 0x10 (a JPEG thumbnail), whose bytes carry an
  // Exif APP1 of their own.
  const thumb = [0x4a, 0x46, 0x58, 0x58, 0x00, 0x10, ...SOI, ...APP1, ...SOS, 0x01, ...EOI];
  const jfxx = [0xff, 0xe0, 0x00, thumb.length + 2, ...thumb];
  const input = B(...SOI, ...APP0, ...jfxx, ...DQT, ...SOS, 0x11, ...EOI);
  assertEquals(stripJpegMetadata(input), B(...SOI, ...APP0, ...DQT, ...SOS, 0x11, ...EOI));
});

Deno.test("an APP0 longer than 16 goes, even when it says JFIF", () => {
  // JFIF with a 1x1 RGB thumbnail: length 16 + 3.
  const long = [0xff, 0xe0, 0x00, 0x13, 0x4a, 0x46, 0x49, 0x46, 0x00, 0x01, 0x01, 0x00, 0x00, 0x01, 0x00, 0x01, 0x01, 0x01, 0xaa, 0xbb, 0xcc];
  const input = B(...SOI, ...long, ...DQT, ...SOS, 0x11, ...EOI);
  assertEquals(stripJpegMetadata(input), B(...SOI, ...DQT, ...SOS, 0x11, ...EOI));
});

Deno.test("an APP0 of 16 that is not JFIF goes", () => {
  const other = [0xff, 0xe0, 0x00, 0x10, 0x4a, 0x46, 0x49, 0x46, 0x01, 0x01, 0x01, 0x00, 0x00, 0x01, 0x00, 0x01, 0x00, 0x00];
  const input = B(...SOI, ...other, ...SOS, 0x11, ...EOI);
  assertEquals(stripJpegMetadata(input), B(...SOI, ...SOS, 0x11, ...EOI));
});

Deno.test("an unknown marker is refused, not passed through", () => {
  for (const m of [0xf0, 0xc8, 0xde, 0xdf, 0x02, 0xbf]) {
    assertEquals(stripJpegMetadata(B(...SOI, 0xff, m, 0x00, 0x03, 0x00, ...SOS, 0x11, ...EOI)), null, `marker ${m.toString(16)}`);
  }
});

Deno.test("an over-long DQT is refused", () => {
  assertEquals(stripJpegMetadata(B(...SOI, 0xff, 0xdb, 0x00, 0x40, 0x01, ...SOS, 0x11, ...EOI)), null);
});

Deno.test("every allowed marker is kept", () => {
  const keep: number[] = [];
  for (const m of [0xc0, 0xc1, 0xc2, 0xc3, 0xc5, 0xc6, 0xc7, 0xc9, 0xca, 0xcb, 0xcd, 0xce, 0xcf, 0xc4, 0xcc, 0xdb, 0xdd, 0xdc]) {
    keep.push(0xff, m, 0x00, 0x03, 0x07);
  }
  const input = B(...SOI, ...APP0, ...keep, 0xff, 0x01, ...SOS, 0x11, ...EOI);
  assertEquals(stripJpegMetadata(input), input);
});

Deno.test("2 MB of restart markers does not blow up", () => {
  const n = 2 * 1024 * 1024;
  const body = new Uint8Array(n + 4);
  body.set(SOI, 0);
  for (let i = 2; i < n + 2; i += 2) { body[i] = 0xff; body[i + 1] = 0xd0; }
  body.set(EOI, n + 2);
  assertEquals(stripJpegMetadata(body), null); // no scan: refused, quickly
  const scan = new Uint8Array(n + 9);
  scan.set([...SOI, ...SOS], 0);
  for (let i = 7; i < n + 7; i += 2) { scan[i] = 0xff; scan[i + 1] = 0xd0; }
  scan.set(EOI, n + 7);
  assertEquals(stripJpegMetadata(scan)?.length, scan.length); // all scan data: kept whole
});
