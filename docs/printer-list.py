#!/usr/bin/env python3
"""Writes the list of printers from the driver catalog of the image.

Usage: printer-list.py index.tsv > PRINTERS.md
The CI builds the up-to-date list on every run ("printers" artifact).
"""
import collections
import re
import sys

BRANDS = {"hp": "HP"}
# HP has too many models for a single list.
FAMILIES = ("Color LaserJet", "LaserJet", "Business Inkjet", "DesignJet", "DeskJet", "Envy", "OfficeJet",
            "PageWide", "PhotoSmart", "PSC", "Smart Tank", "Tango")


def natural(name):
    return [int(p) if p.isdigit() else p for p in re.split(r"(\d+)", name.lower())]


def tidy(model):
    model = re.sub(r"\s+(series|printer|ps3?|postscript.*)$", "", model, flags=re.I)
    model = re.sub(r"^ColorLaserJet", "Color LaserJet", model)
    for family in FAMILIES:
        model = re.sub(rf"^{family}\b", family, model, flags=re.I)
    return re.sub(r"\b[a-z](?=\d)", lambda m: m[0].upper(), model)


def write_models(models, families):
    left = sorted(models, key=natural)
    if families:
        for family in FAMILIES:
            mine = [m for m in left if m.startswith(family)]
            left = [m for m in left if m not in mine]
            if mine:
                print(f"#### {family}\n")
                write_models(mine, False)
        print("#### Others\n")
    for model in left:
        print(f"- {model}")
    print()


def main():
    supported = collections.defaultdict(dict)
    unsupported = collections.defaultdict(lambda: collections.defaultdict(dict))
    for line in open(sys.argv[1], encoding="utf8"):
        key, name, file, reason, _ = line.rstrip("\n").split("\t")
        make = key.split("|")[0]
        if make == "generic" or name.endswith("DEVICES"):
            continue
        brand, _, model = name.partition(" ")
        brand = BRANDS.get(make, brand)
        model = tidy(model)
        target = supported[brand] if file != "-" else unsupported[brand][reason]
        target.setdefault(model.lower(), model)
    for brand, reasons in unsupported.items():
        for models in reasons.values():
            for model in set(models) & set(supported[brand]):
                del models[model]

    total = sum(len(m) for m in supported.values())
    print("# Printers\n")
    print("Generated from the driver catalog by [printer-list.py](printer-list.py): do not edit.\n")
    print(f"{total} models have a driver. Models of the same family often work too: if yours is close to one")
    print("of these but is not recognised, see [Forcing a driver](../README.md#forcing-a-driver).")
    print("Printers of any brand that speak PCL XL, PostScript or PCL 5 use a generic driver.\n")
    print("A driver being listed does not mean that it was tried on the real printer. Confirmed on paper so far:")
    print("Samsung ML-1674 (ML-1670 series).\n")
    print("| Brand | Models |\n| --- | --- |")
    brands = sorted(b for b in supported if supported[b])
    for brand in brands:
        print(f"| [{brand}](#{brand.lower()}) | {len(supported[brand])} |")
    print("\n## Supported\n")
    for brand in brands:
        print(f"### {brand}\n")
        write_models(supported[brand].values(), brand == "HP")
    print("## Not supported\n")
    for brand in sorted(unsupported):
        for reason, models in sorted(unsupported[brand].items()):
            if models:
                print(f"### {brand}: {reason}\n")
                write_models(models.values(), False)


main()
