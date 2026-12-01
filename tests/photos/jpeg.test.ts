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
const APP0 = [0xff, 0xe0, 0x00, 0x04, 0x4a, 0x46];          // 2-byte payload "JF"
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

Deno.test("broken files are refused", () => {
  assertEquals(stripJpegMetadata(B(0x89, 0x50, 0x4e, 0x47)), null);                 // PNG
  assertEquals(stripJpegMetadata(B(...SOI, ...SOS, 0x01)), null);                    // no EOI
  assertEquals(stripJpegMetadata(B(...SOI, ...APP0, ...EOI)), null);                 // no scan
  assertEquals(stripJpegMetadata(B(...SOI, 0xff, 0xe1, 0x40, 0x00, ...EOI)), null);  // segment past the end
  assertEquals(stripJpegMetadata(B(...SOI, 0xff, 0xe1, 0x00, 0x01, ...SOS, 0x01, ...EOI)), null); // length under 2
  assertEquals(stripJpegMetadata(B(...SOI, 0x00, ...SOS, 0x01, ...EOI)), null);      // not a marker
});
