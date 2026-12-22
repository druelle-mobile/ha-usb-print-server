#!/bin/bash
# Tests the weekly update without publishing anything: as if two driver packages had just
# appeared in Alpine, one that works and one that does not.
# Usage: tests/weekly.sh   (Linux and Docker; changes files of the working copy)
set -euo pipefail
cd "$(dirname "$0")/.."
list=usb_print_server/drivers/packages.tsv
old=$(sed -n 's/^version: "\(.*\)"/\1/p' usb_print_server/config.yaml)
fail() { echo "::error::$*"; exit 1; }

sed -i '/\t\(brlaser\|epson-inkjet-printer-escpr\)\t/d' $list
sed -i 's/^cups-2.*/cups-2.4.20-r0/' docs/packages.txt
git config user.name ci && git config user.email ci@example.org
sed -i '/^### Brother$/,/^### /{/^- /d}' docs/PRINTERS.md
git commit -qam "Pretend that drivers are missing"

DRY_RUN=1 .github/weekly/update.sh | tee /tmp/weekly.md

grep -qP '^add\tbrlaser\t' $list || fail "a working driver package was not added"
grep -qP '^skip\tepson-inkjet-printer-escpr\ttried on .*do not print' $list || fail "a driver that prints nothing was not set aside"
grep -q 'cups 2.4.20-r0 → ' /tmp/weekly.md || fail "the CUPS update is not described"
grep -q '^- Brother HL-2130' /tmp/weekly.md || fail "the new printers are not described"
new=$(sed -n 's/^version: "\(.*\)"/\1/p' usb_print_server/config.yaml)
if [ "$new" = "$old" ] || [ "$(printf '%s\n' "$old" "$new" | sort -V | tail -n 1)" != "$new" ]; then
    fail "the version went from $old to $new"
fi
python3 tests/check_config.py
git diff --stat
echo "The weekly update works."
