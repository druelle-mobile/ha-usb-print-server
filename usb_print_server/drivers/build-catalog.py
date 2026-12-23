#!/usr/bin/env python3
"""Builds the driver catalog while the image is built.

Reads the PPD files of the Alpine driver packages and writes to the output folder:
- ppd/*.ppd.gz: the usable PPD files, slightly adapted;
- filter/*, lib/*: the filters of the driver packages and their own libraries;
- index.tsv: key, display name, file (or "-"), reason when unusable, toner save option.

The key is "make|model" in a simplified form. find-driver simplifies the name reported
by a USB printer in the same way: keep both in step.
"""
import collections
import glob
import gzip
import os
import re
import shutil
import subprocess
import sys
import tempfile

# Filters that do not come from a driver package, see prepare-image.sh.
BASE_FILTERS = {"-", "rastertohp", "gstopxl"}
# hpps only adds HP job accounting and needs Python: PostScript is sent as is instead.
DROPPED_FILTERS = {"hpps"}
NEEDS_PLUGIN = "needs the proprietary HP plugin"
DAMAGED = "its driver file is damaged in HPLIP"


def clean(text):
    text = text.lower().replace("+", " plus ")
    text = re.sub(r"\([^)]*\)", " ", text)
    text = re.sub(r"hewlett[- ]packard", "hp", text)
    text = re.sub(r"^hp-", "hp ", text)
    text = " " + re.sub(r"[ _,;]+", " ", text) + " "
    for word in ("series", "printer", "hpijs"):
        text = text.replace(f" {word} ", " ")
    return text.strip()


def make_key(make, model):
    make = clean(make).split(" ")[0]
    words = clean(model).split(" ")
    while words and words[0] == make:
        words = words[1:]
    model = re.sub(r"[^a-z0-9]", "", "".join(words))
    return f"{make}|{model}" if make and model else None


def attributes(text, name):
    return [v.strip() for v in re.findall(rf'^\*{name}:\s*"([^"]*)"', text, re.M)]


def device_id(text):
    fields = {}
    for value in attributes(text, "1284DeviceID"):
        for part in value.split(";"):
            name, _, content = part.partition(":")
            fields.setdefault(name.strip().upper(), content.strip())
    return (fields.get("MFG") or fields.get("MANUFACTURER"),
            fields.get("MDL") or fields.get("MODEL"))


def drop_option(text, option):
    return re.sub(rf"^\*OpenUI \*{option}[/:].*?^\*CloseUI: \*{option}[^\n]*\n", "", text,
                  flags=re.M | re.S)


def toner_save(text):
    """Returns "Option=Choice" for the toner save setting of this PPD, or ""."""
    for option in ("EconoMode", "brlaserEconomode", "HPEconoMode", "HPPJLEconoMode",
                   "HPPJLEconoMode2", "HPEconomic", "JobEconomode"):
        block = re.search(rf"^\*OpenUI \*{option}[/:].*?^\*CloseUI: \*{option}", text, re.M | re.S)
        if block:
            choices = re.findall(rf"^\*{option} ([^/:\s]+)", block[0], re.M)
            for wanted in ("ON", "On", "True"):
                if wanted in choices:
                    return f"{option}={wanted}"
    return ""


class Catalog:
    def __init__(self, out, filters):
        self.filters = BASE_FILTERS | filters
        self.out = out
        self.rows = {}  # key -> (rank, display, file, reason, toner)
        self.texts = {}  # display -> (file, text)
        self.count = collections.Counter()
        os.makedirs(f"{out}/ppd", exist_ok=True)

    def add(self, path, name=None):
        data = open(path, "rb").read()
        if path.endswith(".gz"):
            data = gzip.decompress(data)
        base = name or os.path.basename(path).removesuffix(".gz")
        self.add_text(data.decode("latin1").replace("\r\n", "\n").replace("\r", "\n"), base, path)

    @staticmethod
    def readable(path):
        """Checks that the filters can load this PPD file.

        cupstestppd is not used: it rejects many files that CUPS prints with.
        """
        gstoraster = "/usr/lib/cups/filter/gstoraster"
        if not os.path.exists(gstoraster):
            return True
        test = subprocess.run([gstoraster, "1", "user", "title", "1", ""], stdin=subprocess.DEVNULL,
                              capture_output=True, env={"PPD": path, "LC_ALL": "C"})
        if b"Failed to open PPD" in test.stderr:
            print("Unreadable:", path)
            return False
        return True

    def add_text(self, text, base, path=None):
        nick = (attributes(text, "NickName") or attributes(text, "ModelName"))[0]
        make = attributes(text, "Manufacturer")[0]
        model = attributes(text, "ModelName")[0]
        filters = [f.split()[-1] for f in attributes(text, "cupsFilter2?")]

        reason = ""
        # HP does not always say so, but these two languages never work without the plugin.
        if "plugin" in nick.lower() or re.search(r'^\*hpPrinterLanguage: "ljz[jx]stream"', text, re.M):
            reason = NEEDS_PLUGIN
        elif path and not self.readable(path):
            reason = DAMAGED

        text = re.sub(r'^(\*cupsFilter:\s*"application/vnd\.cups-postscript 0) hpps"', r'\1 -"',
                      text, flags=re.M)
        filters = ["-" if f in DROPPED_FILTERS else f for f in filters]
        if not reason and not set(filters) <= self.filters:
            reason = "needs a filter that Alpine does not have"

        # SpliX emulates duplex by hand on printers that have none: confusing over the network.
        if re.search(r'^\*QPDL ManualDuplex: "On"', text, re.M):
            text = drop_option(text, "Duplex")
            text = re.sub(r"^\*QPDL ManualDuplex:.*\n", "", text, flags=re.M)
        if base.startswith("ml16"):  # these trays are 216 mm wide
            text = re.sub(r"^\*(PageSize|PageRegion|ImageableArea|PaperDimension) (A3|Ledger|B4)/.*\n",
                          "", text, flags=re.M)

        display = model if clean(model).split(" ")[0] == clean(make).split(" ")[0] else f"{make} {model}"
        display = re.sub(r"[\t\s]+", " ", display).replace("EPSON ", "Epson ")
        id_make, id_model = device_id(text)
        native = not filters or filters == ["-"]
        # HP marks PostScript as "recommended" on the models that support it.
        rank = 8 if reason else 2 if not native else 0 if "recommended" in nick else 4
        toner = toner_save(text)

        keys = {}
        for weight, (m, names) in enumerate((
                (id_make or make, [id_model] if id_model else []),
                (make, [model] + attributes(text, "ShortNickName")
                 + [p.strip("()") for p in attributes(text, "Product")]))):
            # "LaserJet Pro M404-M405" stands for both models.
            for value in names[:]:
                pair = re.fullmatch(r"(.*[ _])([A-Za-z]+\d+)-([A-Za-z]+\d+)", value)
                if pair:
                    names = names + [pair[1] + pair[2], pair[1] + pair[3]]
            for value in names:
                key = make_key(m, value)
                if key:
                    keys.setdefault(key, rank + weight)
        file = "-" if reason else f"{base}.gz"
        for key, r in keys.items():
            if key not in self.rows or r < self.rows[key][0]:
                self.rows[key] = (r, display, file, reason, toner)
        if not reason:
            self.texts[display] = (base, text)
            with open(f"{self.out}/ppd/{base}.gz", "wb") as f:
                f.write(gzip.compress(text.encode("latin1"), mtime=0))
        self.count["unusable" if reason else (filters or ["-"])[0]] += 1

    def add_generic(self, name, path):
        self.add(path, name=f"{name}.ppd")
        for key in [k for k, v in self.rows.items() if v[2] == f"{name}.ppd.gz"]:
            del self.rows[key]
        display = {"generic-pclxl": "Generic PCL XL", "generic-ps": "Generic PostScript",
                   "generic-pcl": "Generic PCL"}[name]
        self.rows[f"generic|{name.split('-')[1]}"] = (0, display, f"{name}.ppd.gz", "", "")

    def add_aliases(self, path):
        for line in open(path, encoding="utf8"):
            if line.startswith("#") or not line.strip():
                continue
            alias, target, changes = line.rstrip("\n").split("\t")
            base, text = self.texts[target]
            old, new = target.split(" ", 1)[1], alias.split(" ", 1)[1]
            text = re.sub(r"^\*(ModelName|ShortNickName|NickName|Product):.*$",
                          lambda m: m[0].replace(old, new), text, flags=re.M)
            if changes == "jbig":
                text = text.replace("/cupsCompression 17>>", "/cupsCompression 21>>")
                text = re.sub(r'^\*QPDL QPDLVersion: "3"$', '*QPDL QPDLVersion: "5"\n*QPDL PacketSize: "512"',
                              text, flags=re.M)
                if "cupsCompression 21" not in text or "PacketSize" not in text:
                    sys.exit(f"Cannot adapt the {target} driver to JBIG")
            self.add_text(text, re.sub(r"[^a-z0-9]", "", new.lower()) + ".ppd")

    def write(self):
        # The name alone is not enough: several keys may lead to the same driver.
        with open(f"{self.out}/index.tsv", "w", encoding="utf8", newline="\n") as f:
            for key, (_, display, file, reason, toner) in sorted(self.rows.items()):
                f.write("\t".join((key, display, file, reason or "-", toner or "-")) + "\n")


def package_files(here, root):
    """Lists the files of the driver packages."""
    if root:  # test on extracted packages, without apk
        paths = glob.glob(f"{root}/usr/**", recursive=True)
        return sorted(p.replace("\\", "/").removeprefix(root) for p in paths if os.path.isfile(p))
    files = []
    for line in open(f"{here}/packages.tsv", encoding="utf8"):
        if line.startswith("add\t"):
            listing = subprocess.run(["apk", "info", "-qL", line.split("\t")[1].strip()],
                                     check=True, capture_output=True, text=True).stdout
            files += ["/" + f for f in listing.split("\n") if f]
    return sorted(files)


def main():
    out, root = sys.argv[1], (sys.argv[2] if len(sys.argv) > 2 else "")
    here = os.path.dirname(os.path.abspath(__file__))
    files = package_files(here, root)

    filters = {}
    os.makedirs(f"{out}/filter", exist_ok=True)
    os.makedirs(f"{out}/lib", exist_ok=True)
    for path in files:
        name = os.path.basename(path)
        if os.path.dirname(path) == "/usr/lib/cups/filter" and name not in DROPPED_FILTERS:
            filters[name] = path
            shutil.copy2(root + path, f"{out}/filter/{name}")
        elif re.match(r"/usr/lib/[^/]+\.so[.0-9]*$", path):
            shutil.copy2(root + path, f"{out}/lib/{name}")
    catalog = Catalog(out, set(filters))

    ppds = [root + f for f in files if re.search(r"\.ppd(\.gz)?$", f) and "/cupsfilters/" not in f]
    names = {os.path.basename(p) for p in ppds}
    for path in ppds:
        name = os.path.basename(path)
        original = re.sub(r"(fr|pt)(\.ppd)", r"\2", name)
        if original != name and original in names:
            continue  # translated copy
        catalog.add(path)
    with tempfile.TemporaryDirectory() as tmp:
        if not root:
            # hplip also ships its drivers as ready-made PPD files.
            drvs = [f for f in files if f.endswith(".drv") and "/drv/hp/" not in f]
            for number, drv in enumerate(drvs + ["/usr/share/cups/drv/sample.drv"]):
                folder = f"{tmp}/{number}" if drv in drvs else f"{tmp}/sample"
                os.mkdir(folder)
                subprocess.run(["ppdc", "-d", folder, drv], check=True, stdout=subprocess.DEVNULL)
                if drv in drvs:
                    for path in sorted(glob.glob(f"{folder}/*.ppd")):
                        catalog.add(path)
            catalog.add_generic("generic-pcl", f"{tmp}/sample/generpcl.ppd")
            catalog.add_generic("generic-ps", f"{tmp}/sample/generic.ppd")
        catalog.add_generic("generic-pclxl", f"{root}/usr/share/ppd/cupsfilters/pxlmono.ppd")
    catalog.add_aliases(f"{here}/aliases.tsv")
    catalog.write()
    print(f"{len(catalog.rows)} printer names, drivers: {dict(catalog.count)}")


main()
