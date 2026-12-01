#!/usr/bin/env python3
"""Test images for tests/photos/run.sh, built with the standard library only.

    python3 tests/photos/make_jpegs.py <dir>

base.jpg      a real 16x16 baseline JPEG (Pillow, quality 80), APP0 JFIF and
              the image's own tables only: what a clean upload stores.
gps.jpg       base.jpg with, after APP0: an APP1 Exif block whose GPS IFD says
              35.2271 N, 80.8431 W (Charlotte), an APP1 XMP block naming a
              place, an APP2 ICC-shaped block, a COM comment, an APP13
              Photoshop block, an APP0 JFXX thumbnail whose own bytes carry
              the Exif GPS block; and an APP1 Exif block again between the
              tables, and trailing bytes after EOI (MPF puts images there).
              Stripped, it must be base.jpg byte for byte.
png.png       a PNG signature and IHDR: refused.
garbage.bin   not an image.
truncated.jpg base.jpg without its EOI.
app0big.jpg   base.jpg plus 17 APP0 segments of 65,533 bytes (about 1.1 MB):
              not the plain JFIF header, so dropped; stored as base.jpg.
bigscan.jpg   base.jpg with 1.1 MB more scan data: all of it image, so over
              1 MB after stripping, and refused.
commeta.jpg   base.jpg plus 23 COM segments of 65,533 bytes (about 1.5 MB):
              all metadata, so it strips to base.jpg and must be stored.
huge.jpg      base.jpg plus 33 COM segments (over 2 MB): refused unread.
"""
import base64, os, struct, sys

BASE = base64.b64decode(
    "/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAYEBQYFBAYGBQYHBwYIChAKCgkJChQODwwQFxQYGBcUFhYaHSUfGhsjHBYWICwgIyYnKSopGR8tMC0oMCUoKSj/2wBDAQcHBwoIChMKChMoGhYaKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCj/wAARCAAQABADASIAAhEBAxEB/8QAHwAAAQUBAQEBAQEAAAAAAAAAAAECAwQFBgcICQoL/8QAtRAAAgEDAwIEAwUFBAQAAAF9AQIDAAQRBRIhMUEGE1FhByJxFDKBkaEII0KxwRVS0fAkM2JyggkKFhcYGRolJicoKSo0NTY3ODk6Q0RFRkdISUpTVFVWV1hZWmNkZWZnaGlqc3R1dnd4eXqDhIWGh4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uHi4+Tl5ufo6erx8vP09fb3+Pn6/8QAHwEAAwEBAQEBAQEBAQAAAAAAAAECAwQFBgcICQoL/8QAtREAAgECBAQDBAcFBAQAAQJ3AAECAxEEBSExBhJBUQdhcRMiMoEIFEKRobHBCSMzUvAVYnLRChYkNOEl8RcYGRomJygpKjU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6goOEhYaHiImKkpOUlZaXmJmaoqOkpaanqKmqsrO0tba3uLm6wsPExcbHyMnK0tPU1dbX2Nna4uPk5ebn6Onq8vP09fb3+Pn6/9oADAMBAAIRAxEAPwDzH/kJ/wDYQ/8ASj/7P/0L/e+9Qoq//wAhP/sIf+lH/wBn/wChf733vov4X+H8v+B+Xpt4+x//2Q=="
)
APP0_END = 2 + 2 + 16  # SOI, then the APP0 marker and its 16 bytes


def seg(marker, payload):
    return bytes([0xFF, marker]) + struct.pack(">H", len(payload) + 2) + payload


def exif_with_gps():
    # Big-endian TIFF: IFD0 with one entry, GPSInfo (0x8825) -> GPS IFD.
    # GPS IFD: LatitudeRef 'N', Latitude 35/1 13/1 3756/100,
    # LongitudeRef 'W', Longitude 80/1 50/1 3516/100.
    tiff = bytearray(b"MM\x00\x2a" + struct.pack(">I", 8))
    ifd0 = 8
    gps = ifd0 + 2 + 12 + 4
    tiff += struct.pack(">H", 1) + struct.pack(">HHII", 0x8825, 4, 1, gps) + struct.pack(">I", 0)
    entries = 4
    data = gps + 2 + entries * 12 + 4
    lat = struct.pack(">IIIIII", 35, 1, 13, 1, 3756, 100)
    lon = struct.pack(">IIIIII", 80, 1, 50, 1, 3516, 100)
    tiff += struct.pack(">H", entries)
    tiff += struct.pack(">HHI", 1, 2, 2) + b"N\x00\x00\x00"
    tiff += struct.pack(">HHII", 2, 5, 3, data)
    tiff += struct.pack(">HHI", 3, 2, 2) + b"W\x00\x00\x00"
    tiff += struct.pack(">HHII", 4, 5, 3, data + 24)
    tiff += struct.pack(">I", 0) + lat + lon
    return b"Exif\x00\x00" + bytes(tiff)


LAT_BYTES = struct.pack(">IIIIII", 35, 1, 13, 1, 3756, 100)


def main(d):
    os.makedirs(d, exist_ok=True)
    head, tail = BASE[:APP0_END], BASE[APP0_END:]
    # Put a second Exif block among the tables, before the first DQT's end:
    # tail starts with DQT; split after the first segment.
    first_len = struct.unpack(">H", tail[2:4])[0] + 2
    t1, t2 = tail[:first_len], tail[first_len:]
    meta = (seg(0xE1, exif_with_gps())
            + seg(0xE1, b"http://ns.adobe.com/xap/1.0/\x00<x:xmpmeta><photoshop:City>FXE court, Charlotte</photoshop:City></x:xmpmeta>")
            + seg(0xE2, b"ICC_PROFILE\x00\x01\x01" + b"\x00" * 64)
            + seg(0xFE, b"Taken at the FXE courts")
            + seg(0xED, b"Photoshop 3.0\x008BIM GPS 35.2271 -80.8431")
            + seg(0xE0, b"JFXX\x00\x10\xff\xd8" + seg(0xE1, exif_with_gps()) + b"\xff\xd9"))
    gps = head + meta + t1 + seg(0xE1, exif_with_gps()) + t2 + b"\xff\xd8\xff\xe1 MPF trailing image GPS"
    # The trailing image must not change where the file ends: end on FF D9.
    gps += b"\xff\xd9"
    files = {
        "base.jpg": BASE,
        "gps.jpg": gps,
        "png.png": b"\x89PNG\r\n\x1a\n" + struct.pack(">I", 13) + b"IHDR" + b"\x00" * 17,
        "garbage.bin": b"this is not a photo" * 10,
        "truncated.jpg": BASE[:-2],
        "app0big.jpg": head + b"".join(seg(0xE0, b"\x00" * 65533) for _ in range(17)) + tail,
        "bigscan.jpg": BASE[:-2] + b"\x11" * (1100 * 1024) + b"\xff\xd9",
        "commeta.jpg": head + b"".join(seg(0xFE, b"c" * 65533) for _ in range(23)) + tail,
        "huge.jpg": head + b"".join(seg(0xFE, b"c" * 65533) for _ in range(33)) + tail,
    }
    for name, b in files.items():
        with open(os.path.join(d, name), "wb") as f:
            f.write(b)
    with open(os.path.join(d, "lat.bin"), "wb") as f:
        f.write(LAT_BYTES)


if __name__ == "__main__":
    main(sys.argv[1])
