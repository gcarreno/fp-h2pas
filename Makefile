LAZBUILD ?= $(shell command -v lazbuild 2>/dev/null)
PROJECT := src/fp_h2pas.lpi
BINARY := bin/fp_h2pas
TEST_PROJECT := tests/fp_h2pas_test_cli.lpi
TEST_BINARY := bin/fp_h2pas_test_cli

.PHONY: all clean build build-test test check-lazbuild

all: build

check-lazbuild:
	@test -n "$(LAZBUILD)" || { echo "lazbuild not found in PATH"; exit 1; }

build: check-lazbuild
	"$(LAZBUILD)" -B --bm=Release "$(PROJECT)"

build-test: check-lazbuild
	"$(LAZBUILD)" -B --bm=Release "$(TEST_PROJECT)"

clean:
	find bin -maxdepth 1 -type f -delete 2>/dev/null || true
	rm -rf bin/lib

test: build build-test
	./"$(TEST_BINARY)"
