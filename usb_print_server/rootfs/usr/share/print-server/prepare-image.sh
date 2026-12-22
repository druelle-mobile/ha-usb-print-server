#!/bin/sh
# Runs once, while the image is built. Any error stops the build.
set -eu

here=/usr/share/print-server
lib=/usr/lib/cups

# Windows line endings, in case an editor added some. Never on the compressed driver files.
find "$here" /usr/local/bin /etc/cups /usr/share/cups/mime/print-server.convs \
    -type f ! -path '*/drivers/*' -exec sed -i 's/\r$//' {} +

# --- Keep only what is needed ---------------------------------------------------
keep() {
    dir=$1
    shift
    for f in "$dir"/*; do
        [ -e "$f" ] || [ -L "$f" ] || continue
        needed=no
        for name in "$@"; do
            [ "${f##*/}" = "$name" ] && needed=yes
        done
        [ "$needed" = yes ] || rm -rf "$f"
    done
    for name in "$@"; do
        [ -x "$dir/$name" ] || { echo "Missing: $dir/$name" >&2; exit 1; }
    done
}
keep "$lib/backend" usb
keep "$lib/daemon" cups-exec
keep "$lib/filter" gziptoany pdftopdf gstoraster gstopxl pdftops pstops rastertopdf imagetopdf \
    rastertohp
# Filters of the driver packages. A missing library would only show up while printing.
for f in "$here"/drivers/lib/*; do
    [ -e "$f" ] || continue
    [ ! -e "/usr/lib/${f##*/}" ] || { echo "Library already present: $f" >&2; exit 1; }
    mv "$f" /usr/lib/
done
for f in "$here"/drivers/filter/*; do
    ldd "$f" > /tmp/ldd 2>&1 || true
    if grep -q 'Error' /tmp/ldd; then cat /tmp/ldd >&2; exit 1; fi
    mv "$f" "$lib/filter/"
done
rmdir "$here/drivers/filter" "$here/drivers/lib"
rm /tmp/ldd
keep "$lib/notifier"
keep "$lib/cgi-bin"
keep "$lib/driver"
keep "$lib/monitor"
rm -f /usr/sbin/cups-browsed /etc/cups/cups-browsed.conf /usr/bin/foomatic-rip \
    /usr/bin/driverless /usr/bin/driverless-fax /usr/bin/ippeveprinter

# The only accepted conversions are those in print-server.convs.
find /usr/share/cups/mime -type f ! -name mime.types ! -name print-server.convs -delete

# Raw data would reach the printer unchecked: its type is removed here, and only
# restored by "print-server" when the raw_printing option is on.
types=/usr/share/cups/mime/mime.types
awk -f "$here/strip-raw.awk" "$types" > /tmp/mime.types
if grep -q '^application/vnd.cups-raw' /tmp/mime.types \
    || ! grep -q '^application/vnd.cups-raster' /tmp/mime.types; then
    echo "Could not remove the raw type" >&2
    exit 1
fi
cat /tmp/mime.types > "$types"
rm /tmp/mime.types

# --- Drivers ----------------------------------------------------------------------
# The catalog was built in the first stage of the Dockerfile; the originals are not needed.
rm -rf /usr/share/cups/model /usr/share/cups/drv /usr/share/ppd
[ "$(wc -l < "$here/drivers/index.tsv")" -gt 1000 ] || { echo "Driver catalog too short" >&2; exit 1; }
cut -f 3 "$here/drivers/index.tsv" | sort -u | while read -r file; do
    [ "$file" = - ] || gzip -t "$here/drivers/ppd/$file" || { echo "Damaged: $file" >&2; exit 1; }
done

# --- Permissions ------------------------------------------------------------------
# root must be in lpadmin to administer CUPS over the local socket.
addgroup root lpadmin
chmod 0755 /usr/local/bin/*
chown root:lp /etc/cups/cups-files.conf
chmod 0640 /etc/cups/cups-files.conf
chmod 0644 /usr/share/cups/mime/print-server.convs
