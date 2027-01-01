#!/bin/sh
# Builds the fortui library and a program for the browser with LFortran
# (target wasm32-unknown-emscripten) and links it with emcc and the web host.
#   web/build.sh [PROGRAM.f90] [OUTDIR]
# Defaults: the demo (example/web_demo_app.f90, web/example/web_demo.f90) into
# build/web. Needs lfortran and an
# emscripten SDK in EMSDK_PATH (the one LFortran itself uses).
# FORTUI_WEB_SOURCES: further Fortran sources of the application (any order). FORTUI_WEB_JS: further emscripten JavaScript
# libraries. FORTUI_WEB_LDFLAGS: further emcc link flags (e.g. --profiling-funcs).
# FORTUI_WEB_FFLAGS: additional LFortran flags for measured build profiles (--fast is always there).
# FORTUI_WEB_EXPORTS: further exported functions, comma-separated (_name,...).
set -eu
here=$(cd "$(dirname "$0")" && pwd)
top=$(dirname "$here")
caller=$(pwd)
if [ -z "${1:-}" ] && [ -z "${FORTUI_WEB_SOURCES:-}" ]; then
    FORTUI_WEB_SOURCES=$top/example/web_demo_app.f90
fi
prog=${1:-$here/example/web_demo.f90}
prog=$(cd "$(dirname "$prog")" && pwd)/$(basename "$prog")
out=${2:-$top/build/web}
emcc=${EMCC:-${EMSDK_PATH:?set EMSDK_PATH to the emscripten SDK}/upstream/emscripten/emcc}
lf=${LFORTRAN:-lfortran}
runtime=$(dirname "$(command -v "$lf")")/../lib/lfortran_runtime_wasm_emcc.o
flags="--target=wasm32-unknown-emscripten --fast --realloc-lhs-arrays ${FORTUI_WEB_FFLAGS:-}"

rm -rf "$out/obj"
mkdir -p "$out/obj"
cd "$out/obj"
[ -d "$top/build/dependencies" ] || (cd "$top" && fpm build > /dev/null)
# Every source the program needs, in dependency order (web/order.py),
# preprocessed for Emscripten; the program last.
roots=fortui_web
for src in ${FORTUI_WEB_SOURCES:-}; do
    case $src in /*) ;; *) src=$caller/$src ;; esac
    roots=$roots,$src
done
python3 "$here/order.py" "$top" "$roots,$prog" > sources.txt
n=0
while read -r f; do
    n=$((n + 1))
    gfortran -E -cpp -P -D__EMSCRIPTEN__ -DFORTSTD_POSIX -DFORTSTD_WEB "$f" > pre.f90
    "$lf" -c $flags -I "$(dirname "$f")" pre.f90 -o "$n-$(basename "$f" | sed 's/\.[fF]90$//').o"
done < sources.txt
rm -f pre.f90
# The C of FortUI and of the libraries taken; what Emscripten cannot build is left out.
for c in "$top"/src/c/*.c $(sed -n 's|\(.*/build/dependencies/[^/]*\)/.*|\1|p' sources.txt | sort -u | \
    sed 's|$|/src/*.c|;p;s|/src/\*\.c$|/src/c/*.c|'); do
    [ -f "$c" ] || continue
    "$emcc" -c "$c" -o "$(basename "$c" .c)_c.o" 2> /dev/null || echo "skipped $c"
done
js="--js-library $here/fortui_web.js"
for lib in ${FORTUI_WEB_JS:-}; do
    case $lib in /*) ;; *) lib=$caller/$lib ;; esac
    js="$js --js-library $lib"
done
name=$(basename "$prog" .f90)
"$emcc" --target=wasm32-unknown-emscripten -O2 -sALLOW_MEMORY_GROWTH \
    -sSTACK_SIZE=8mb \
    -sEXPORTED_FUNCTIONS=_main,_fortui_web_step,_fortui_web_key,_fortui_web_layer_ptr,_fortui_web_net_deliver${FORTUI_WEB_EXPORTS:+,$FORTUI_WEB_EXPORTS} \
    $js ${FORTUI_WEB_LDFLAGS:-} \
    -o "$out/$name.js" ./*.o "$runtime"
html=$(dirname "$prog")/index.html
if [ -f "$html" ]; then cp "$html" "$out/index.html"; fi
cp "$here/fortui.css" "$out/fortui.css"
echo "$out/$name.js"
