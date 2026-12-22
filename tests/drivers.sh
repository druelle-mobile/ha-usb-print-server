#!/bin/bash
# Checks that printers find the right driver, then prints a page with a sample of drivers.
# Usage: tests/drivers.sh IMAGE PART   (lookup, or pages-0 to pages-2: a third of the pages each)
set -euo pipefail
image=$1
part=$2
# EVERY=1 prints with every driver, 40 (the default) with one in forty.
here=$(cd "$(dirname "$0")" && pwd)
docker run --rm -e "EVERY=${EVERY:-40}" --entrypoint /bin/sh -v "$here/drivers-inside.sh:/test.sh:ro" --tmpfs /tmp "$image" /test.sh "$part" \
    | tee /tmp/drivers.log
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
    { printf '### Drivers (%s)\n\n' "$part"; sed -n 's/^OK: /- ✅ /p; s/^FAILED: /- ❌ /p' /tmp/drivers.log; } >> "$GITHUB_STEP_SUMMARY"
fi
