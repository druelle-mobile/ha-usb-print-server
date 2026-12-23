"""Asks a question over mDNS, as an iPhone looking for printers does.

Usage: mdns.py NAME TYPE   (PTR, SRV, TXT or A), for example mdns.py _ipp._tcp.local PTR
Prints one line per answer: name, type, data. Exits with 1 without any answer.
"""
import socket
import struct
import sys
import time

TYPES = {"A": 1, "PTR": 12, "TXT": 16, "AAAA": 28, "SRV": 33}
NAMES = {number: name for name, number in TYPES.items()}


def read_name(data, at):
    labels, end = [], None
    while True:
        size = data[at]
        if size >= 0xC0:
            end = end or at + 2
            at = (size & 0x3F) << 8 | data[at + 1]
        elif size == 0:
            return ".".join(labels), end or at + 1
        else:
            labels.append(data[at + 1:at + 1 + size].decode())
            at += 1 + size


def answers(data):
    questions, *counts = struct.unpack(">4H", data[4:12])
    at = 12
    for _ in range(questions):
        at = read_name(data, at)[1] + 4
    for _ in range(sum(counts)):
        name, at = read_name(data, at)
        kind, _, _, size = struct.unpack(">HHIH", data[at:at + 10])
        at += 10
        raw, start, at = data[at:at + size], at, at + size
        if kind == 1:
            yield name, "A", socket.inet_ntoa(raw)
        elif kind == 12:
            yield name, "PTR", read_name(data, start)[0]
        elif kind == 33:
            yield name, "SRV", f"{struct.unpack('>H', raw[4:6])[0]} {read_name(data, start + 6)[0]}"
        elif kind == 16:
            texts, i = [], 0
            while i < len(raw):
                texts.append(raw[i + 1:i + 1 + raw[i]].decode())
                i += 1 + raw[i]
            yield name, "TXT", "|".join(texts)
        else:
            yield name, NAMES.get(kind, str(kind)), raw.hex()


def main():
    name, kind = sys.argv[1], TYPES[sys.argv[2]]
    question = b"".join(bytes([len(p.encode())]) + p.encode() for p in name.split(".")) + b"\0"
    query = struct.pack(">6H", 1, 0, 1, 0, 0, 0) + question + struct.pack(">HH", kind, 1)
    found = set()
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
        s.settimeout(0.5)
        for _ in range(3):
            s.sendto(query, ("224.0.0.251", 5353))
            limit = time.time() + 1
            while time.time() < limit:
                try:
                    found |= {a for a in answers(s.recv(9000))}
                except TimeoutError:
                    pass
    for answer in sorted(found):
        print("\t".join(answer))
    sys.exit(0 if any(a[0].lower() == name.lower() and a[1] == sys.argv[2] for a in found) else 1)


main()
