#!/bin/bash
# Runs the real image with its AppArmor profile and fake USB printers, then prints
# and attempts forbidden accesses from other containers.
# Usage: tests/integration.sh IMAGE   (needs Linux, Docker and AppArmor)
set -euo pipefail

image=$1
root=$(cd "$(dirname "$0")/.." && pwd)
app=printer-ci
ip=192.168.77.10
outside_ip=172.31.77.10
url=ipp://$ip:631/printers/Samsung-ML-1670
tmp=$(mktemp -d)
# Results also go to the summary page of the GitHub run.
summary=${GITHUB_STEP_SUMMARY:-/dev/null}
printf '### Integration tests\n\n' >> "$summary"

cleanup() {
    status=$?
    if [ $status -eq 0 ]; then
        printf '\n**All tests passed.**\n' >> "$summary"
    else
        printf '\n**Stopped here: the remaining checks did not run.** See the job log.\n' >> "$summary"
    fi
    echo "::group::App log"
    docker logs $app 2>&1 | tail -n 150 || true
    echo "::endgroup::"
    docker rm -f $app client intruder > /dev/null 2>&1 || true
    docker network rm home-ci outside-ci > /dev/null 2>&1 || true
    sudo rm -rf "$tmp"
}
trap cleanup EXIT

ok() { echo "OK: $*"; echo "- ✅ $*" >> "$summary"; }
fail() { echo "::error::$*"; echo "- ❌ $*" >> "$summary"; exit 1; }
wait_for_log() { # wait_for_log SECONDS TEXT
    for _ in $(seq "$1"); do
        docker logs $app > "$tmp/log" 2>&1
        grep -q "$2" "$tmp/log" && return 0
        sleep 1
    done
    fail "not in the log after $1 s: $2"
}

# send TYPE FILE: Print-Job from the allowed network, reply in $tmp/reply
send() {
    docker exec client ipptool -tv -d "filetype=$1" -f "$2" "$url" print-job.test > "$tmp/reply" 2>&1
}
wait_for_output() { # wait_for_output [QUEUE]
    for _ in $(seq 40); do
        docker exec $app test -s "/tmp/output-${1:-Samsung-ML-1670}" && return 0
        sleep 1
    done
    fail "the printer received nothing"
}
# expect_print [QUEUE TEXT MIN_BYTES]: waits for the fake printer, then checks and clears what it received
expect_print() {
    wait_for_output "$@"
    docker exec $app grep -aqE "${2:-LANGUAGE = QPDL}" "/tmp/output-${1:-Samsung-ML-1670}" \
        || fail "the printer did not receive its language"
    size=$(docker exec $app stat -c %s "/tmp/output-${1:-Samsung-ML-1670}")
    [ "$size" -gt "${3:-5000}" ] || fail "the printer received only $size bytes, not a page"
    docker exec $app rm "/tmp/output-${1:-Samsung-ML-1670}"
}
# plug PORT MAKE_AND_MODEL SERIAL DEVICE_ID / unplug PORT: changes the fake USB devices
plug() {
    mkdir -p "$tmp/data/sys/$1" "$tmp/data/sys/$1:1.0"
    echo "$RANDOM" > "$tmp/data/sys/$1/devnum"
    echo 07 > "$tmp/data/sys/$1:1.0/bInterfaceClass"
    model=${2#* }
    echo "direct usb://${2%% *}/${model// /%20}?serial=$3 \"$2\" \"$2\" \"$4\" \"\"" > "$tmp/data/printers/$1"
}
unplug() { rm -r "$tmp/data/sys/$1" "$tmp/data/sys/$1:1.0" "$tmp/data/printers/$1"; }
create_app() { # as Home Assistant does at each start: new container, same /data
    docker create --name $app --init --tmpfs /tmp \
        --security-opt apparmor=usb_print_server \
        --network home-ci --ip $ip -e SYSUSB=/data/sys \
        -v "$tmp/data:/data" -v "$tmp/usb:/usr/lib/cups/backend/usb:ro" "$image" > /dev/null
    docker network connect --ip $outside_ip outside-ci $app
}
apparmor_denials() {
    sudo dmesg | cat > "$tmp/dmesg"
    grep 'apparmor="DENIED"' "$tmp/dmesg" | grep usb_print_server || true
}

# --- Setup ----------------------------------------------------------------------
sudo apparmor_parser -r "$root/usb_print_server/apparmor.txt"
mkdir -p "$tmp/data/sys" "$tmp/data/printers"
echo '{"allowed_networks":["192.168.77.0/24"],"toner_save":true,"driver_overrides":[{"printer":"laser 9","driver":"generic pcl"}],"raw_printing":false,"verbose_log":false}' \
    > "$tmp/data/options.json"

# The fake USB backend lists the plugged printers and stores what they receive.
cat > "$tmp/usb" <<'END'
#!/bin/sh
[ $# -eq 0 ] && { cat /data/printers/* 2> /dev/null; exit 0; }
while [ -e /tmp/blocked ]; do sleep 1; done
# Without a filter (raw data), CUPS passes the file as the 6th argument.
cat ${6:+"$6"} > "/tmp/$PRINTER.tmp" && mv "/tmp/$PRINTER.tmp" "/tmp/output-$PRINTER"
END
chmod 0744 "$tmp/usb"
sudo chown root:root "$tmp/usb"

docker network create --subnet 192.168.77.0/24 home-ci > /dev/null
docker network create --subnet 172.31.77.0/24 outside-ci > /dev/null
create_app
docker start $app > /dev/null

docker run -d --name client --network home-ci alpine:3.24 sleep 900 > /dev/null
docker run -d --name intruder --network outside-ci alpine:3.24 sleep 900 > /dev/null
docker exec client apk add -q --no-cache cups-client ipptool curl
docker exec intruder apk add -q --no-cache curl
docker cp $app:/usr/share/cups/data/default-testpage.pdf "$tmp/page.pdf"
docker cp "$tmp/page.pdf" client:/page.pdf

# --- Startup --------------------------------------------------------------------
wait_for_log 60 'No printer yet'
wait_for_log 120 'Self-test built-in, PDF: OK'
wait_for_log 120 'Self-test built-in, PWG Raster: OK'
ok "the app starts without a printer and its filters work"

plug 1-1 'Samsung ML-1670 Series' Z713 'MFG:Samsung;CMD:SPL,PJL;MDL:ML-1670 Series;CLS:PRINTER;'
wait_for_log 30 'Queue Samsung-ML-1670 ready, driver "Samsung ML-1670"'
wait_for_log 120 'Self-test Samsung-ML-1670, PDF: OK'
ok "a printer plugged in while running is set up on its own"
docker exec $app grep -q 'DefaultEconoMode: ON' /etc/cups/ppd/Samsung-ML-1670.ppd || fail "toner_save has no effect"
docker exec $app grep -q 'DefaultPageSize: A4' /etc/cups/ppd/Samsung-ML-1670.ppd || fail "the paper size is not A4"
ok "the toner and paper options are applied"
docker exec $app /usr/sbin/cupsd -t
ok "cupsd -t"
docker exec $app cat /proc/1/attr/current | grep -q '^usb_print_server (enforce)' \
    || fail "the AppArmor profile is not enforced"
ok "AppArmor is enforced"

# --- Printing from the allowed network --------------------------------------------
docker exec client ipptool -tv "$url" get-printer-attributes.test > "$tmp/attributes" \
    || { cat "$tmp/attributes"; fail "Get-Printer-Attributes refused"; }
for format in application/pdf image/pwg-raster image/urf; do
    grep 'document-format-supported' "$tmp/attributes" | grep -q "$format" || fail "$format not advertised"
done
ok "PDF, PWG and URF are advertised"

docker exec client lp -h $ip:631 -d Samsung-ML-1670 /page.pdf
wait_for_output
docker exec $app cat /tmp/output-Samsung-ML-1670 > "$tmp/ml1670.spl"
python3 "$root/tests/check_qpdl.py" "$tmp/ml1670.spl" "${PAGE_IMAGE:-$tmp/page.pbm}" || fail "the ML-1670 would reject this data"
expect_print
ok "a PDF sent over the network reaches the printer as SPL"

# Positive control: same command as for raw data below, but with an allowed format.
send application/pdf /page.pdf || { cat "$tmp/reply"; fail "PDF refused by Print-Job"; }
wait_for_output
docker exec $app cat /tmp/output-Samsung-ML-1670 > "$tmp/real.spl"
docker cp "$tmp/real.spl" client:/real.spl
expect_print
docker exec -e OUTFORMAT=raster -e FINAL_CONTENT_TYPE=image/pwg-raster $app sh -c \
    '/usr/lib/cups/filter/gstoraster 1 ci page 1 media=iso_a4_210x297mm < /usr/share/cups/data/default-testpage.pdf 2> /dev/null' \
    > "$tmp/page.pwg"
docker cp "$tmp/page.pwg" client:/page.pwg
send image/pwg-raster /page.pwg || { cat "$tmp/reply"; fail "PWG refused"; }
expect_print
ok "a PWG Raster sent over the network reaches the printer as SPL"

# --- Greys ------------------------------------------------------------------------------
check_greys() { # check_greys WHAT
    wait_for_output
    docker exec $app cat /tmp/output-Samsung-ML-1670 > "$tmp/greys.spl"
    expect_print
    python3 "$root/tests/check_qpdl.py" "$tmp/greys.spl" "$tmp/greys.pbm" || fail "unexpected data for $1"
    python3 "$root/tests/greys.py" check "$tmp/greys.pbm" || fail "wrong greys for $1"
}
python3 "$root/tests/greys.py" make "$tmp/greys.pdf"
docker cp "$tmp/greys.pdf" client:/greys.pdf
send application/pdf /greys.pdf || { cat "$tmp/reply"; fail "grey PDF refused"; }
check_greys "a PDF"
docker exec -i -e OUTFORMAT=raster -e FINAL_CONTENT_TYPE=image/pwg-raster $app sh -c \
    '/usr/lib/cups/filter/gstoraster 1 ci page 1 media=iso_a4_210x297mm 2> /dev/null' \
    < "$tmp/greys.pdf" > "$tmp/greys.pwg"
docker cp "$tmp/greys.pwg" client:/greys.pwg
send image/pwg-raster /greys.pwg || { cat "$tmp/reply"; fail "grey PWG refused"; }
check_greys "a PWG Raster"
ok "shapes and images get the same greys, and dark greys stay apart"
python3 "$root/tests/greys.py" photo "$tmp/photo.pdf"
docker cp "$tmp/photo.pdf" client:/photo.pdf
start=$(date +%s)
send application/pdf /photo.pdf || { cat "$tmp/reply"; fail "photo refused"; }
expect_print
ok "a very detailed full-page photo is ready in $(($(date +%s) - start)) s"

# --- Several printers -----------------------------------------------------------------
plug 1-2 'Brother HL-2130 series' B1 'MFG:Brother;CMD:PJL,HBP;MDL:HL-2130 series;CLS:PRINTER;'
plug 1-3 'HP LaserJet 1020' H1 'MFG:Hewlett-Packard;MDL:HP LaserJet 1020;CMD:ZJS;CLS:PRINTER;'
plug 1-4 'Kyocera FS-9999' K1 'MFG:Kyocera;MDL:FS-9999;CMD:PCLXL,PJL;CLS:PRINTER;'
plug 1-5 'Unknown Laser 9' U1 'MFG:Unknown;MDL:Laser 9;CMD:SECRET;CLS:PRINTER;'
plug 1-6 'Samsung ML-1670 Series' Z714 'MFG:Samsung;CMD:SPL,PJL;MDL:ML-1670 Series;CLS:PRINTER;'
# shellcheck disable=SC2016
plug 1-7 'Evil $(touch /tmp/pwned);`id`/../x' E1 'MFG:Evil;MDL:$(touch /tmp/pwned);CMD:PS;'
wait_for_log 40 'Queue Brother-HL-2130 ready, driver "Brother HL-2130 series"'
wait_for_log 40 'HP-LaserJet-1020: not supported, needs the proprietary HP plugin'
wait_for_log 40 'Queue Kyocera-FS-9999 ready, driver "Generic PCL XL"'
wait_for_log 40 'Queue Unknown-Laser-9 ready, driver "Generic PCL"'
wait_for_log 40 'Queue Samsung-ML-1670-2 ready'
wait_for_log 40 'Queue Evil-.* ready, driver "Generic PostScript"'
docker exec $app test ! -e /tmp/pwned || fail "a printer name was run as a command"
ok "known, unknown, unsupported, forced and identical printers are told apart"
for queue in Brother-HL-2130 Kyocera-FS-9999 Unknown-Laser-9 Samsung-ML-1670-2; do
    docker exec client lp -h $ip:631 -d $queue /page.pdf
done
expect_print Brother-HL-2130 'ENTER LANGUAGE ?= ?(HBP|PCL)'
expect_print Kyocera-FS-9999 'HP-PCL XL'
expect_print Unknown-Laser-9 .
expect_print Samsung-ML-1670-2
docker exec $app test ! -e /tmp/output-Samsung-ML-1670 || fail "a job went to the wrong printer"
ok "each printer receives its own jobs, in its own language"
for port in 1-2 1-3 1-4 1-5 1-6 1-7; do unplug $port; done
wait_for_log 40 'Printer disconnected: Brother-HL-2130'
if grep -q 'Printer disconnected: Samsung-ML-1670\.' "$tmp/log"; then fail "the remaining printer is seen as unplugged"; fi
ok "unplugged printers are noticed"

# --- Refusals -----------------------------------------------------------------------
# An ipptool test passes when the server accepts: here it must fail.
printf '\033%%-12345X@PJL ENTER LANGUAGE = QPDL\n' > "$tmp/raw.bin"
docker cp "$tmp/raw.bin" client:/raw.bin
for type in application/octet-stream application/vnd.cups-raw; do
    for file in /raw.bin /real.spl; do
        if send "$type" "$file"; then
            cat "$tmp/reply"
            fail "raw data accepted ($type)"
        fi
        grep -q 'document-format-not-supported' "$tmp/reply" \
            || { cat "$tmp/reply"; fail "unexpected refusal for $type"; }
    done
done
ok "raw data is refused"

if docker exec -i client lpadmin -h $ip:631 -x Samsung-ML-1670 < /dev/null; then
    fail "remote queue deletion accepted"
fi
if docker exec -i client cupsdisable -h $ip:631 Samsung-ML-1670 < /dev/null; then
    fail "remote queue stop accepted"
fi
docker exec $app lpstat -p Samsung-ML-1670 | grep -vq disabled || fail "the queue was changed remotely"
code=$(docker exec client curl -s -o /dev/null -w '%{http_code}' http://$ip:631/admin/)
[ "$code" = 403 ] || fail "/admin/ returns $code instead of 403"
ok "remote administration is refused"

code=$(docker exec intruder curl -s -o /dev/null -w '%{http_code}' http://$outside_ip:631/printers/Samsung-ML-1670)
[ "$code" = 403 ] || fail "a network that is not allowed gets $code instead of 403"
code=$(docker exec client curl -s -o /dev/null -w '%{http_code}' http://$ip:631/printers/Samsung-ML-1670)
[ "$code" != 403 ] || fail "the allowed network is refused too"
ok "a network that is not allowed is refused"

# --- Recovery and shutdown ------------------------------------------------------------
# A job is waiting for the printer when CUPS crashes: it must print afterwards.
docker exec $app touch /tmp/blocked
send application/pdf /page.pdf || { cat "$tmp/reply"; fail "PDF refused"; }
sleep 5
docker exec $app sh -c 'kill -9 $(pidof cupsd)'
docker exec $app pkill -9 -f /usr/lib/cups/ || true
docker exec $app rm /tmp/blocked
wait_for_log 30 'restarting (1/5)'
for _ in $(seq 30); do
    docker exec $app lpstat -p Samsung-ML-1670 > /dev/null 2>&1 && break
    sleep 1
done
docker exec $app lpstat -p Samsung-ML-1670 > /dev/null || fail "the queue did not come back after a crash"
docker logs $app > "$tmp/log" 2>&1
if grep -q 'Unable to queue job' "$tmp/log"; then fail "the queue was forgotten in the crash"; fi
expect_print
ok "CUPS restarts after a crash and prints the waiting job"

if [ -n "$(apparmor_denials)" ]; then
    apparmor_denials | tail -n 40
    fail "AppArmor denied some accesses"
fi
# Positive control: a forbidden access must show up in dmesg, or the check is worthless.
docker exec $app sh -c 'echo x > /opt/forbidden' 2> /dev/null && fail "AppArmor did not block /opt"
[ -n "$(apparmor_denials)" ] || fail "AppArmor denials are not visible, cannot check them"
ok "no AppArmor denial while printing"

docker stop -t 20 $app > /dev/null
[ "$(docker inspect -f '{{.State.ExitCode}}' $app)" = 0 ] || fail "the app did not stop cleanly"
ok "clean shutdown"

# --- Restart and fallback option ----------------------------------------------------------
# Home Assistant creates a new container at each start: only /data remains.
unplug 1-1
docker logs $app 2>&1 | tail -n 150 > "$tmp/first-run.log"
echo "::group::App log, first run"; cat "$tmp/first-run.log"; echo "::endgroup::"
docker rm $app > /dev/null
sudo sed -i 's/"raw_printing":false/"raw_printing":true/' "$tmp/data/options.json"
create_app
docker start $app > /dev/null
wait_for_log 60 'Queue Samsung-ML-1670 ready'
wait_for_log 60 'Queue Brother-HL-2130 ready'
ok "known printers come back after a restart, even unplugged"
for file in /raw.bin /real.spl; do
    send application/octet-stream "$file" || { cat "$tmp/reply"; fail "raw_printing has no effect"; }
    expect_print Samsung-ML-1670 'LANGUAGE = QPDL' 10   # raw.bin is only a header
done
ok "the raw_printing option accepts data from the manufacturer's driver"

docker stop -t 20 $app > /dev/null
docker rm $app > /dev/null
plug 1-1 'Samsung ML-1670 Series' Z713 'MFG:Samsung;CMD:SPL,PJL;MDL:ML-1670 Series;CLS:PRINTER;'
sudo sed -i 's/"raw_printing":true/"raw_printing":false,"forget_missing_printers":true/' "$tmp/data/options.json"
create_app
docker start $app > /dev/null
wait_for_log 60 'Queue Samsung-ML-1670 ready'
[ "$(cut -f 1 "$tmp/data/printers.tsv")" = Samsung-ML-1670 ] || fail "missing printers were not forgotten"
ok "the forget_missing_printers option works"
echo "All tests passed."
