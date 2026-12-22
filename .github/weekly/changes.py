#!/usr/bin/env python3
"""Describes in Markdown what changed between two folders holding packages.txt and PRINTERS.md.

Usage: changes.py OLD NEW
"""
import re
import sys

SHOWN = 60


def packages(folder):
    lines = open(f"{folder}/packages.txt", encoding="utf8").read().split()
    return dict(re.fullmatch(r"(.+)-(\d[^-]*-r\d+)", line).groups() for line in lines)


def printers(folder):
    brand, found, supported = "", set(), True
    for line in open(f"{folder}/PRINTERS.md", encoding="utf8"):
        if line.startswith("## "):
            supported = line.strip() == "## Supported"
        elif line.startswith("### "):
            brand = line[4:].strip()
        elif line.startswith("- ") and supported:
            found.add(f"{brand} {line[2:].strip()}")
    return found


def show(title, items):
    if items:
        print(f"### {title}\n")
        for item in items[:SHOWN]:
            print(f"- {item}")
        if len(items) > SHOWN:
            print(f"- and {len(items) - SHOWN} more")
        print()


def main():
    old, new = packages(sys.argv[1]), packages(sys.argv[2])
    show("Updated packages", [f"{p} {old[p]} → {new[p]}" for p in sorted(new) if p in old and old[p] != new[p]])
    show("Added packages", [f"{p} {new[p]}" for p in sorted(new) if p not in old])
    show("Removed packages", [f"{p} {old[p]}" for p in sorted(old) if p not in new])
    before, after = printers(sys.argv[1]), printers(sys.argv[2])
    show("Newly supported printers", sorted(after - before))
    show("Printers that are no longer supported", sorted(before - after))


main()
