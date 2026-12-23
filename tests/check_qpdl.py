"""Checks a job for the Samsung ML-1670 against what Samsung's own driver sends, and rebuilds the page.

Usage: check_qpdl.py JOB.spl PAGE.pbm   (needs jbgtopbm from JBIG-KIT)
"""
import subprocess
import sys

job = open(sys.argv[1], "rb").read()
start = job.index(b"@PJL ENTER LANGUAGE = QPDL")
assert job.startswith(b"\x1b%-12345X@PJL"), "no PJL header"
data = job[job.index(b"\n", start) + 1:]

page = data[:17]
assert page[0] == 0 and page[1] == 6 and page[16] == 6, "not a 600 dpi page"
assert page[14:16] == b"\x05\x01", f"QPDL version {page[14]} instead of 5"
assert data[17:33] == bytes.fromhex("13000000231500000000000000000014"), "no JBIG record"
header = data[33:53]
width, _, lines = (int.from_bytes(header[i:i + 4], "big") for i in (4, 8, 12))
assert lines == 128 and header[19] == 0x40, "unexpected JBIG header"
assert data[53:57] == bytes((0, 0, 1, (width >> 8) + 65)), "unexpected end of the JBIG record"

at = 57
bands = {}
while data[at] == 0x0C:
    band = data[at:at + 12]
    assert int.from_bytes(band[2:4], "big") == width // 8 and band[4:8] == b"\x00\x80\x04\x15", band.hex(" ")
    size = int.from_bytes(band[8:12], "big")
    content, total = data[at + 12:at + 8 + size], int.from_bytes(data[at + 8 + size:at + 12 + size], "big")
    assert sum(content) == total, f"wrong checksum in band {band[1]}"
    image = subprocess.run(["jbgtopbm"], input=header + content, capture_output=True, check=True).stdout
    magic, columns, height, pixels = image.split(b"\n", 3)
    assert (magic, int(columns), int(height)) == (b"P4", width, 128), "unexpected image"
    assert len(pixels) == width // 8 * 128, "incomplete image"
    bands[band[1]] = pixels
    at += 12 + size
assert data[at] == 1 and data.rstrip(b"\n").endswith(b"\x1b%-12345X"), "unexpected end of the page"

rows = b"".join(bands.get(n, bytes(width // 8 * 128)) for n in range(max(bands) + 1))
with open(sys.argv[2], "wb") as f:
    f.write(b"P4\n%d %d\n" % (width, len(rows) // (width // 8)) + rows)
black = sum(byte.bit_count() for byte in rows) / (len(rows) * 8)
assert 0.001 < black < 0.6, f"{black:.1%} of the page is black"
print(f"OK: {len(bands)} JBIG bands, {width} pixels wide, {black:.1%} black")
