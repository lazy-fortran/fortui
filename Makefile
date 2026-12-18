FPM ?= fpm
FC = gfortran
SHELL := /bin/bash
PREFIX ?= $(HOME)/.local
TERM_ENV = FPM_FFLAGS="$${FPM_FFLAGS:-} -cpp -DENABLE_TERM=1" \
	FPM_CFLAGS="$${FPM_CFLAGS:-} -DENABLE_TERM=1" \
	FPM_LDFLAGS="$${FPM_LDFLAGS:-} -lutil -lpthread"

.PHONY: all build test build-term test-term shared test-bindings install clean help

all: build

build:
	$(FPM) build

test:
	FORTUI_HEADLESS=1 $(FPM) test

build-term:
	$(TERM_ENV) $(FPM) build

# Headless tests plus the terminal emulator against real programs on a
# pseudo-terminal (libvterm).
test-term:
	FORTUI_HEADLESS=1 $(TERM_ENV) $(FPM) test

# One shared library for C and other languages (include/fortui.h): the
# position-independent release archive, exporting only the header's functions;
# the archive contributes what they use, as for a program.
CAPI = build/capi
shared:
	$(FPM) install --profile release --prefix $(CAPI) > /dev/null
	grep -o 'fortui_[a-z0-9_]*(' include/fortui.h | tr -d '(' | sort -u > $(CAPI)/declared
	{ echo '{ global:'; sed 's/$$/;/' $(CAPI)/declared; echo 'local: *; };'; } > $(CAPI)/fortui.map
	cd $(CAPI) && ar x lib/libfortui.a src_fortui_capi.f90.o
	$(FC) -shared -o $(CAPI)/lib/libfortui.so -Wl,--version-script=$(CAPI)/fortui.map \
		$(CAPI)/src_fortui_capi.f90.o $(CAPI)/lib/libfortui.a -lpthread
	nm -D --defined-only $(CAPI)/lib/libfortui.so | awk '{print $$3}' | sort > $(CAPI)/exported
	diff $(CAPI)/declared $(CAPI)/exported || { nm $(CAPI)/src_fortui_capi.f90.o | grep -w fortui_init; \
		echo 'libfortui.so must export exactly the functions of fortui.h'; exit 1; }

test-bindings: shared
	$(CC) -std=c99 -Wall -Wextra -Werror -pedantic -Iinclude bindings/c/test_capi.c \
		-o $(CAPI)/test_capi -L$(CAPI)/lib -lfortui -Wl,-rpath,$(abspath $(CAPI)/lib)
	FORTUI_HEADLESS=1 $(CAPI)/test_capi
	PYTHONDONTWRITEBYTECODE=1 FORTUI_LIB=$(abspath $(CAPI)/lib/libfortui.so) PYTHONPATH=bindings/python \
		python3 -m unittest discover -s bindings/python -p 'test_*.py'

install:
	$(FPM) install --prefix "$(PREFIX)"

clean:
	$(FPM) clean --skip

help:
	@echo "build       the library: headless, terminal and graphical backends"
	@echo "test        semantic tests and the graphical backend offscreen (Vulkan or CPU)"
	@echo "shared      build/capi/lib/libfortui.so for C and other languages"
	@echo "test-bindings  the C interface and the Python package (headless)"
	@echo "install     library and modules under PREFIX"
