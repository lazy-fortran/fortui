#!/bin/sh
# One shared library for C and other languages, build/capi/lib/libfortui.so:
# the release archive, exporting only the functions of include/fortui.h.
set -eu
cd "$(dirname "$0")/.."
out=build/capi
fpm install --profile release --prefix $out > /dev/null
grep -o 'fortui_[a-z0-9_]*(' include/fortui.h | tr -d '(' | LC_ALL=C sort -u > $out/declared
{ echo '{ global:'; sed 's/$/;/' $out/declared; echo 'local: *; };'; } > $out/fortui.map
(cd $out && ar x lib/libfortui.a src_fortui_capi.f90.o)
"${FC:-gfortran}" -shared -o $out/lib/libfortui.so -Wl,--version-script=$out/fortui.map \
    $out/src_fortui_capi.f90.o $out/lib/libfortui.a -lpthread
nm -D --defined-only $out/lib/libfortui.so | awk '{print $3}' | LC_ALL=C sort > $out/exported
if ! diff $out/declared $out/exported; then
    nm $out/src_fortui_capi.f90.o | grep -w fortui_init
    echo 'libfortui.so must export exactly the functions of fortui.h'
    exit 1
fi
