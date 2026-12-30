#!/bin/sh
# Builds the shared library and tests the C interface and the Python package
# with the headless backend.
set -eu
cd "$(dirname "$0")/.."
sh bindings/build.sh
lib=$PWD/build/capi/lib
"${CC:-cc}" -std=c99 -Wall -Wextra -Werror -pedantic -Iinclude bindings/c/test_capi.c \
    -o build/capi/test_capi -L"$lib" -lfortui -Wl,-rpath,"$lib"
export FORTUI_HEADLESS=1
build/capi/test_capi
PYTHONDONTWRITEBYTECODE=1 FORTUI_LIB=$lib/libfortui.so PYTHONPATH=bindings/python \
    python3 -m unittest discover -s bindings/python -p 'test_*.py'
