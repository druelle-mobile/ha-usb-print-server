#!/bin/sh
# shellcheck shell=dash
# Runs inside the image, see drivers.sh.
set -u
D=/usr/share/print-server/drivers
failed=0
ok() { echo "OK: $*"; }
bad() { echo "FAILED: $*"; failed=1; }

lookup() {
# expect STATUS DRIVER DEVICE_ID
expect() {
    got=$(find-driver "$3" | cut -f 1,2 | tr '\t' ' ')
    [ "$got" = "$1 $2" ] || bad "$3 gives \"$got\" instead of \"$1 $2\""
}
expect ok 'Samsung ML-1670' 'MFG:Samsung;CMD:SPL,PJL;MDL:ML-1670 Series;CLS:PRINTER;'
expect ok 'HP LaserJet Pro M404-M405' 'MFG:HP;CMD:PJL,PCL;MDL:HP LaserJet Pro M404dn;CLS:PRINTER;'
expect ok 'HP Deskjet 2130 Series' 'MFG:HP;MDL:DeskJet 2130 series;CMD:PCL3GUI,PJL;'
expect ok 'Brother HL-2130 series' 'MFG:Brother;CMD:PJL,HBP;MDL:HL-2130 series;CLS:PRINTER;'
expect unsupported 'HP LaserJet 1020' 'MFG:Hewlett-Packard;MDL:HP LaserJet 1020;CMD:ZJS;'
expect unsupported 'Samsung CLP-310' 'MFG:Samsung;MDL:CLP-310;CMD:SPLC;'
expect none - 'MFG:EPSON;CMD:ESCPL2,BDC,D4;MDL:ET-2710 Series;CLS:PRINTER;'
expect generic 'Generic PCL XL' 'MFG:Kyocera;MODEL:FS-1370DN;COMMAND SET:PCLXL,PCL5E,PJL;'
expect generic 'Generic PostScript' 'MFG:Unknown;MDL:Laser 1;CMD:POSTSCRIPT,PJL;'
expect generic 'Generic PCL' 'MFG:Unknown;MDL:Laser 2;CMD:PCL5E,PJL;'
expect none - 'MFG:Canon;MDL:LBP2900;CMD:CAPT;'
expect none - 'MFG:Unknown;MDL:Inkjet 3;CMD:PCL3GUI,PCL;'
[ $failed -eq 0 ] && ok "typical printers get the expected driver"

# Every printer that a driver claims to support must be found from its own device ID.
n=0
missed=0
for f in "$D"/ppd/*.gz; do
    id=$(gzip -dc "$f" | sed -n 's/^\*1284DeviceID:[^"]*"\([^"]*\)".*/\1/p' | head -n 1 | sed 's/^MMFG:/MFG:/')   # typo in one brlaser PPD
    case "$id" in *MDL:*|*MODEL:*) ;; *) continue ;; esac
    case "$f" in */generic-*) continue ;; esac
    n=$((n + 1))
    case "$(find-driver "$id")" in ok*) ;; *) missed=$((missed + 1)); echo "not found: $id" ;; esac
done
if [ $missed -eq 0 ] && [ $n -gt 800 ]; then ok "$n printers are found from their device ID"
else bad "$missed printers out of $n are not found"; fi
}

# Prints a page with every driver of /tmp/ppd, four at a time.
print_all() {
    export PDF_ONLY=1
    # shellcheck disable=SC2016
    find /tmp/ppd -type f | sort | xargs -P 4 -I{} sh -c \
        'timeout 60 self-test "${1##*/}" "$1" > "/tmp/result-${1##*/}" 2>&1 || echo "$1" >> /tmp/wrong' _ {}
    total=$(find /tmp/ppd -type f | wc -l)
    if [ "$total" -eq 0 ]; then
        bad "no driver to test"
    elif [ -e /tmp/wrong ]; then
        while read -r ppd; do cat "/tmp/result-${ppd##*/}"; done < /tmp/wrong
        bad "these drivers out of $total cannot process the test page: $(sed 's/.*\///' /tmp/wrong | tr '\n' ' ')"
    else
        ok "a test page goes through $total drivers"
    fi
}

# A page through one driver of each kind, plus one in $EVERY of the others.
pages() { # pages THIRD
    mkdir /tmp/ppd
    i=0
    chosen=0
    for f in "$D"/ppd/*.gz; do
        i=$((i + 1))
        gzip -dc "$f" > /tmp/current
        kind=$(sed -n '/^\*cupsFilter:/p; /^\*hpPrinterLanguage:/p; /^\*QPDL QPDLVersion:/p' /tmp/current \
            | sort | md5sum | cut -c 1-32)
        [ -e "/tmp/kind-$kind" ] && [ $((i % EVERY)) -ne 0 ] && continue
        : > "/tmp/kind-$kind"
        chosen=$((chosen + 1))
        [ $((chosen % 3)) -eq "$1" ] || continue
        base=${f##*/}
        mv /tmp/current "/tmp/ppd/${base%.gz}"
    done
    print_all
}

# Twelve drivers that use these filters. Used by the weekly update on new packages.
filters() { # filters NAME...
    mkdir /tmp/all /tmp/ppd
    pattern=$(printf '%s|' "$@")
    for f in "$D"/ppd/*.gz; do
        gzip -dc "$f" > /tmp/current
        base=${f##*/}
        grep -qE "^\*cupsFilter.* (${pattern%|})\"" /tmp/current && mv /tmp/current "/tmp/all/${base%.gz}"
    done
    step=$(($(find /tmp/all -type f | wc -l) / 12 + 1))
    find /tmp/all -type f | sort | awk -v step=$step 'NR % step == 1 || step == 1' \
        | xargs -I{} mv {} /tmp/ppd/
    print_all
}

case "$1" in
    filters) shift; filters "$@" ;;
    lookup) lookup ;;
    pages-*) pages "${1#pages-}" ;;
esac
exit $failed
