#!/bin/sh
# Compiles the SpliX filters with JBIG support, which the Alpine package leaves out and which
# recent Samsung printers need. Runs in its own stage of the Dockerfile; result in /out.
set -eu

fetch() { # fetch FILE SHA256 URL...
    file=$1
    sum=$2
    shift 2
    for url in "$@"; do
        wget -q -T 30 -O "$file" "$url" && echo "$sum  $file" | sha256sum -c - && return 0
    done
    echo "Cannot download $file" >&2
    exit 1
}

mkdir -p /build /out
cd /build
fetch jbigkit.tar.gz de7106b6bfaf495d6865c7dd7ac6ca1381bd12e0d81405ea81e7f2167263d932 \
    https://www.cl.cam.ac.uk/~mgk25/jbigkit/download/jbigkit-2.1.tar.gz \
    https://deb.debian.org/debian/pool/main/j/jbigkit/jbigkit_2.1.orig.tar.gz
fetch splix.tar.xz 533946d57897bf62a2cf8f74e488258e11fa0c55028fad43ada24c5686f38a06 \
    https://github.com/OpenPrinting/splix/releases/download/2.0.1/splix-2.0.1.tar.xz
tar -xzf jbigkit.tar.gz
tar -xJf splix.tar.xz

make -C jbigkit-2.1/libjbig CC=gcc CFLAGS='-O2 -fPIC' libjbig85.a
cd splix-2.0.1
export CPLUS_INCLUDE_PATH=/build/jbigkit-2.1/libjbig LIBRARY_PATH=/build/jbigkit-2.1/libjbig
make
find . -type f \( -name rastertoqpdl -o -name pstoqpdl \) -exec install -m 755 {} /out/ \;
[ -x /out/rastertoqpdl ] && [ -x /out/pstoqpdl ]
# This message only exists when JBIG is compiled in.
grep -q 'Band encoded with type=0x15' /out/rastertoqpdl
