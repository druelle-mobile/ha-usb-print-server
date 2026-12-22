#!/usr/bin/env python3
"""Prints the printer driver packages of Alpine that drivers/packages.tsv does not mention.

Usage: find-drivers.py DOCKERFILE PACKAGES_TSV
Each line: package, description (tab separated).
"""
import io
import re
import sys
import tarfile
import urllib.request

DESCRIPTION = re.compile(r"\b(printers?|printing|cups)\b", re.I)
DRIVER = re.compile(r"\b(drivers?|ppd|filters?)\b", re.I)
KNOWN_NAMES = re.compile(r"^(foo2zjs|ptouch|rastertozebra|c2esp|min12xxw|cnijfilter|captdriver|carps)", re.I)
SIDE_PACKAGES = re.compile(r"-(doc|dev|lang|libs|static|dbg|openrc|systemd|pyc|samples)$")
NOT_DRIVERS = re.compile(r"^(cups|cups-.*|libcups.*|libppd.*|tuned-ppd|sane-.*|system-config-printer.*)$")


def main():
    release = re.search(r"^FROM alpine:(\d+\.\d+)", open(sys.argv[1], encoding="utf8").read(), re.M)[1]
    known = {line.split("\t")[1] for line in open(sys.argv[2], encoding="utf8") if line.count("\t") >= 2}
    for repository in ("main", "community"):
        url = f"https://dl-cdn.alpinelinux.org/alpine/v{release}/{repository}/x86_64/APKINDEX.tar.gz"
        with urllib.request.urlopen(url, timeout=60) as answer:
            index = tarfile.open(fileobj=io.BytesIO(answer.read()), mode="r:gz").extractfile("APKINDEX")
        for entry in index.read().decode("utf8").split("\n\n"):
            fields = dict(line.split(":", 1) for line in entry.split("\n") if ":" in line)
            name, text = fields.get("P", ""), fields.get("T", "")
            if not name or name in known or SIDE_PACKAGES.search(name) or NOT_DRIVERS.match(name):
                continue
            if KNOWN_NAMES.match(name) or (DESCRIPTION.search(text) and DRIVER.search(text)):
                print(f"{name}\t{re.sub(r'[^ -~]', '', text)}")


main()
