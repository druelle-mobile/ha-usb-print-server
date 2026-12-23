#!/bin/bash
# Runs the two apps together, as Home Assistant does, and looks for the printers over mDNS.
# Usage: tests/announcer.sh SERVER_IMAGE ANNOUNCER_IMAGE   (Linux, Docker, AppArmor, free port 631)
set -euo pipefail

server_image=$1
announcer_image=$2
root=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
summary=${GITHUB_STEP_SUMMARY:-/dev/null}
printf '### AirPrint announcer\n\n' >> "$summary"

cleanup() {
    for name in announcer-ci server-ci; do
        echo "::group::Log of $name"
        docker logs $name 2>&1 | tail -n 60 || true
        echo "::endgroup::"
    done
    docker rm -f announcer-ci server-ci > /dev/null 2>&1 || true
}
trap cleanup EXIT
ok() { echo "OK: $*"; echo "- ✅ $*" >> "$summary"; }
fail() { echo "::error::$*"; echo "- ❌ $*" >> "$summary"; exit 1; }
wait_for_log() { # wait_for_log CONTAINER SECONDS TEXT
    for _ in $(seq "$2"); do
        docker logs "$1" > "$tmp/log" 2>&1
        grep -q "$3" "$tmp/log" && return 0
        sleep 1
    done
    fail "not in the log of $1 after $2 s: $3"
}
ask() { python3 "$root/tests/mdns.py" "$1" "$2"; }

interface=$(ip -4 route show default | sed -n 's/.* dev \([^ ]*\).*/\1/p' | head -n 1)
ip=$(ip -4 -o addr show dev "$interface" scope global | awk '{ sub(/\/.*/, "", $4); print $4; exit }')

sudo apparmor_parser -r "$root/usb_print_server/apparmor.txt" "$root/airprint_announcer/apparmor.txt"
mkdir -p "$tmp/server/sys" "$tmp/server/printers" "$tmp/announcer"
# Only the address of the machine is allowed: the announcer must not need more.
echo "{\"allowed_networks\":[\"$ip/32\"]}" > "$tmp/server/options.json"
echo '{"server_port":631}' > "$tmp/announcer/options.json"
cat > "$tmp/usb" <<'END'
#!/bin/sh
[ $# -eq 0 ] && { cat /data/printers/* 2> /dev/null; exit 0; }
cat ${6:+"$6"} > /dev/null
END
chmod 0744 "$tmp/usb"
sudo chown root:root "$tmp/usb"
plug() { # plug PORT SERIAL
    mkdir -p "$tmp/server/sys/$1" "$tmp/server/sys/$1:1.0"
    echo "$2" > "$tmp/server/sys/$1/devnum"
    echo 07 > "$tmp/server/sys/$1:1.0/bInterfaceClass"
    echo "direct usb://Samsung/ML-1670%20Series?serial=$2 \"Samsung ML-1670 Series\" \"\" \"MFG:Samsung;MDL:ML-1670 Series;CMD:SPL;\" \"\"" \
        > "$tmp/server/printers/$1"
}
start_server() {
    docker run -d --name server-ci --init --tmpfs /tmp --security-opt apparmor=usb_print_server \
        -p 631:631 -e SYSUSB=/data/sys -v "$tmp/server:/data" \
        -v "$tmp/usb:/usr/lib/cups/backend/usb:ro" "$server_image" > /dev/null
}

docker run -d --name announcer-ci --init --tmpfs /tmp --network host \
    --security-opt apparmor=airprint_announcer -e CHECK_EVERY=3 \
    -v "$tmp/announcer:/data:ro" "$announcer_image" > /dev/null
wait_for_log announcer-ci 40 'The print server does not answer'
ask _ipp._tcp.local PTR > "$tmp/none" && { cat "$tmp/none"; fail "something is announced without a print server"; }
ok "nothing is announced without a print server"

start_server
wait_for_log server-ci 60 'CUPS started'
plug 1-1 701
wait_for_log announcer-ci 60 'Announced: Samsung ML-1670\.'
docker exec announcer-ci cat /proc/1/attr/current | grep -q '^airprint_announcer (enforce)' \
    || fail "the AppArmor profile is not enforced"
sleep 3
ask _universal._sub._ipp._tcp.local PTR > "$tmp/ptr" || fail "AirPrint finds no printer"
grep -q 'Samsung ML-1670\._ipp\._tcp\.local' "$tmp/ptr" || { cat "$tmp/ptr"; fail "the printer is not announced for AirPrint"; }
ok "AirPrint finds the printer"

ask 'Samsung ML-1670._ipp._tcp.local' TXT > "$tmp/txt" || fail "the printer has no description"
for record in rp=printers/Samsung-ML-1670 image/urf application/pdf URF=V1 UUID= Color=F Duplex=F; do
    grep -q "$record" "$tmp/txt" || { cat "$tmp/txt"; fail "$record is missing from the description"; }
done
ask 'Samsung ML-1670._ipp._tcp.local' SRV > "$tmp/srv" || fail "the printer has no address"
host=$(awk -F '\t' '$2 == "SRV" { split($3, part, " "); print part[2]; exit }' "$tmp/srv")
grep -q "631 $host" "$tmp/srv" || fail "wrong port"
ask "$host" A > "$tmp/a" || fail "$host has no IP address"
[ "$(awk -F '\t' '$2 == "A" { print $3 }' "$tmp/a" | sort -u)" = "$ip" ] \
    || { cat "$tmp/a"; fail "$host must only give $ip, not the Docker addresses"; }
code=$(curl -s -o /dev/null -w '%{http_code}' --resolve "$host:631:$ip" "http://$host:631/printers/Samsung-ML-1670")
[ "$code" = 200 ] || fail "the announced address answers $code"
ok "the announced address leads to the printer ($host)"

plug 1-2 702
wait_for_log announcer-ci 40 'Announced: Samsung ML-1670 (Samsung-ML-1670-2)'
sleep 3
[ "$(ask _universal._sub._ipp._tcp.local PTR | grep -c '_universal.*PTR')" -eq 2 ] || fail "two identical printers are not told apart"
[ "$(docker logs announcer-ci 2>&1 | grep -c 'Announced: Samsung ML-1670\.')" -eq 1 ] || fail "the first printer was announced again"
ok "two identical printers are both announced"

docker rm -f server-ci > /dev/null
wait_for_log announcer-ci 60 'No printer to announce'
sleep 2
ask _universal._sub._ipp._tcp.local PTR > "$tmp/none" && { cat "$tmp/none"; fail "printers are still announced"; }
ok "the announcements stop with the print server"

sudo dmesg | cat > "$tmp/dmesg"
if grep 'apparmor="DENIED"' "$tmp/dmesg" | grep airprint_announcer; then fail "AppArmor denied some accesses"; fi
ok "no AppArmor denial"
docker stop -t 10 announcer-ci > /dev/null
[ "$(docker inspect -f '{{.State.ExitCode}}' announcer-ci)" = 0 ] || fail "the app did not stop cleanly"
ok "clean shutdown"
printf '\n**All tests passed.**\n' >> "$summary"
