#!/bin/bash
# Rebuilds the image with the latest Alpine packages, tries the printer driver packages that
# appeared in Alpine, and opens a pull request if anything changed. Nothing is merged on its own.
# Usage: update.sh          DRY_RUN=1 stops before the commit.
set -euo pipefail
cd "$(dirname "$0")/../.."

app=usb_print_server
list=$app/drivers/packages.tsv
branch=weekly-update
image=weekly-update-test
tmp=$(mktemp -d)
note() { echo "::notice::$*"; }

# One stamp per run: the packages are downloaded again each week, then come from the cache.
stamp=$(date +%s)
build() { docker build --quiet --pull --build-arg "BUILD_VERSION=$stamp" -t $image $app > /dev/null; }

# Printer names that have a driver, and filters, in the current image.
names() {
    docker run --rm --entrypoint cat $image /usr/share/print-server/drivers/index.tsv | awk -F '\t' '$3 != "-"' | wc -l
}
filters() { docker run --rm --entrypoint ls $image /usr/lib/cups/filter | sort; }

mkdir "$tmp/old" "$tmp/new"
cp docs/packages.txt docs/PRINTERS.md "$tmp/old/"
: > "$tmp/tried.md"

build || { echo "::error::The image does not build any more with the current packages."; exit 1; }

# --- New driver packages ---------------------------------------------------------------
python3 .github/weekly/find-drivers.py $app/Dockerfile $list > "$tmp/candidates"
before=$(names)
filters_before=$(filters)
rebuild=no
while IFS=$'\t' read -r package text; do
    echo "Trying $package: $text"
    cp $list "$tmp/list"
    printf 'add\t%s\t%s\n' "$package" "$text" >> $list
    after=$before
    reason=""
    if ! build; then
        reason="the image does not build with it"
    else
        after=$(names)
        mapfile -t added < <(comm -13 <(echo "$filters_before") <(filters))
        if [ "$after" -le "$before" ]; then
            reason="it brings no usable PPD file"
        elif [ ${#added[@]} -gt 0 ] && ! docker run --rm --entrypoint /bin/sh --tmpfs /tmp \
            -v "$PWD/tests/drivers-inside.sh:/test.sh:ro" $image /test.sh filters "${added[@]}"; then
            reason="its drivers do not print the test page"
        fi
    fi
    if [ -z "$reason" ]; then
        echo "- \`$package\` was added: $((after - before)) more printer names." >> "$tmp/tried.md"
        before=$after
        filters_before=$(filters)
        rebuild=no
    else
        cp "$tmp/list" $list
        printf 'skip\t%s\ttried on %s: %s\n' "$package" "$(date +%F)" "$reason" >> $list
        echo "- \`$package\` was tried and set aside: $reason." >> "$tmp/tried.md"
        rebuild=yes   # the image still holds the rejected package
    fi
done < "$tmp/candidates"
[ $rebuild = no ] || build

# --- What changed ------------------------------------------------------------------------
docker build --quiet --pull --build-arg "BUILD_VERSION=$stamp" -t $image-announcer airprint_announcer > /dev/null
{
    docker run --rm --entrypoint /bin/sh $image -c \
        'apk info -v 2> /dev/null; cat /usr/share/print-server/drivers/packages.txt'
    docker run --rm --entrypoint /bin/sh $image-announcer -c 'apk info -v 2> /dev/null'
} | LC_ALL=C sort -u > docs/packages.txt
docker run --rm --entrypoint cat $image /usr/share/print-server/drivers/index.tsv > "$tmp/index.tsv"
python3 docs/printer-list.py "$tmp/index.tsv" > docs/PRINTERS.md
if git diff --quiet; then
    note "Everything is up to date."
    exit 0
fi
cp docs/packages.txt docs/PRINTERS.md "$tmp/new/"
python3 .github/weekly/changes.py "$tmp/old" "$tmp/new" > "$tmp/changes.md"

# The title leads to the next version: "feat" for new printers, "fix" for the rest.
updated=$(sed -n '/^### Updated packages/,/^### /s/^- \([^ ]*\) .* → \(.*\)/\1 \2/p' "$tmp/changes.md")
if grep -q '^### Newly supported printers' "$tmp/changes.md"; then
    title="feat: support more printers"
elif grep -q '^cups ' <<< "$updated"; then
    title="fix: update CUPS to $(sed -n 's/^cups //p' <<< "$updated" | sed 's/-r[0-9]*$//')"
else
    title="fix: update the Alpine packages"
fi
{
    echo "The weekly check found changes in the Alpine packages. They reach users with the next release."
    echo
    if [ -s "$tmp/tried.md" ]; then printf '### Driver packages new in Alpine\n\n'; cat "$tmp/tried.md"; echo; fi
    cat "$tmp/changes.md"
    echo "The CI prints a page with every driver on this branch: merge only if it is green."
    echo "Security fixes are in the package changelogs: <https://security.alpinelinux.org/>."
} > "$tmp/body.md"
echo "Title: $title"
tee -a "${GITHUB_STEP_SUMMARY:-/dev/null}" < "$tmp/body.md"
[ -z "${DRY_RUN:-}" ] || exit 0

# --- Pull request ---------------------------------------------------------------------------
git config user.name 'github-actions[bot]'
git config user.email '41898282+github-actions[bot]@users.noreply.github.com'
git switch -C $branch
git commit -qam "$title"
git push --force origin $branch
if [ -n "$(gh pr list --head $branch --state open --json number -q '.[].number')" ]; then
    gh pr edit $branch --title "$title" --body-file "$tmp/body.md"
else
    gh pr create --base "$BASE" --head $branch --title "$title" --body-file "$tmp/body.md"
fi
# A pull request opened by a workflow does not start the CI on its own.
gh workflow run ci.yml --ref $branch -f all_drivers=true
