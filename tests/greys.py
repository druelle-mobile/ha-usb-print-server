"""Checks the greys sent to the Samsung ML-1670: shapes and images alike, with dark greys kept apart.

Usage: greys.py make PAGE.pdf      writes a page of grey squares
       greys.py photo PAGE.pdf     writes a page filled with a very detailed grey image
       greys.py check PAGE.pbm     measures them in the page rebuilt by check_qpdl.py
"""
import random
import sys
import zlib

# Grey asked for (% of black): ink expected, as chosen on paper.
INK = {100: 100, 95: 75, 90: 69, 85: 64, 80: 61, 70: 52, 60: 42, 50: 34, 40: 27, 25: 16, 10: 6, 0: 0}
TOP, SIDE, STEP = 60, 36, 40    # points; first row: shapes, second row: grey images
SCALE = 600 / 72


def write_pdf(path, page, *more):
    objects = [b"<</Type/Catalog/Pages 2 0 R>>", b"<</Type/Pages/Kids[3 0 R]/Count 1>>",
               b"<</Type/Page/Parent 2 0 R/MediaBox[0 0 595 842]/Contents 4 0 R/Resources<<%s>>>>"
               % (b"/XObject<</I 5 0 R>>" if more else b""),
               b"<</Length %d>>stream\n%s\nendstream" % (len(page), page), *more]
    data, offsets = b"%PDF-1.4\n", []
    for n, content in enumerate(objects, 1):
        offsets.append(len(data))
        data += b"%d 0 obj\n%s\nendobj\n" % (n, content)
    table = b"".join(b"%010d 00000 n \n" % offset for offset in offsets)
    data += b"xref\n0 %d\n0000000000 65535 f \n%strailer<</Size %d/Root 1 0 R>>\nstartxref\n%d\n%%%%EOF\n" % (
        len(objects) + 1, table, len(objects) + 1, len(data))
    with open(path, "wb") as f:
        f.write(data)


def photo(path):
    width, height = 2480, 3508    # A4 at 300 dpi
    pixels = zlib.compress(random.Random(1).randbytes(width * height), 1)
    write_pdf(path, b"q 595 0 0 842 0 0 cm /I Do Q", b"<</Type/XObject/Subtype/Image/Width %d/Height %d"
              b"/ColorSpace/DeviceGray/BitsPerComponent 8/Filter/FlateDecode/Length %d>>stream\n%s\nendstream"
              % (width, height, len(pixels), pixels))


def make(path):
    page = b"0 g 50 50 495 742 re 52 52 491 738 re f*\n"
    for n, black in enumerate(INK):
        x, white = 58 + STEP * n, 1 - black / 100
        page += b"%.3f g %d %d %d %d re f\n" % (white, x, 842 - TOP - SIDE, SIDE, SIDE)
        page += b"q %d 0 0 %d %d %d cm BI /W 8 /H 8 /CS /G /BPC 8 /F /AHx ID %s> EI Q\n" % (
            SIDE, SIDE, x, 842 - TOP - STEP - SIDE, (b"%02x" % round(255 * white)) * 64)
    write_pdf(path, page)


def check(path):
    magic, size, pixels = open(path, "rb").read().split(b"\n", 2)
    width, height = map(int, size.split())
    assert magic == b"P4"
    stride = width // 8
    rows = [int.from_bytes(pixels[y * stride:(y + 1) * stride], "big") for y in range(height)]

    def ink(x, y, w, h):
        mask = (1 << w) - 1
        return 100 * sum((row >> (width - x - w) & mask).bit_count() for row in rows[y:y + h]) / (w * h)

    # The frame starts 50 points from the top and left edges of the paper.
    top = next(y for y in range(height) if rows[y].bit_count() > width * 0.7)
    left = next(x for x in range(width) if ink(x, top + 100, 1, 1000) == 100)
    wrong = []
    for line, kind in enumerate(("shape", "image")):
        measured = []
        for n, (black, expected) in enumerate(INK.items()):
            x = left + int((8 + STEP * n + 6) * SCALE)
            y = top + int((TOP - 50 + STEP * line + 6) * SCALE)
            measured.append(ink(x, y, 192, 192))
            if abs(measured[-1] - expected) > 2:
                wrong.append(f"{kind} at {black} %: {measured[-1]:.1f} % of ink instead of {expected}")
        print(f"{kind}s: " + " ".join(f"{value:.1f}" for value in measured))
    assert not wrong, "; ".join(wrong)


{"make": make, "photo": photo, "check": check}[sys.argv[1]](sys.argv[2])
