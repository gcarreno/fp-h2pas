LAZBUILD ?= $(shell command -v lazbuild 2>/dev/null)
PROJECT := src/fp_h2pas.lpi
BINARY := bin/fp_h2pas
TEST_PROJECT := tests/fp_h2pas_test_cli.lpi
TEST_BINARY := bin/fp_h2pas_test_cli
VERSION ?= $(shell git describe --tags --abbrev=0 2>/dev/null || echo v0.0.0)
DIST_DIR := dist
DIST_BASENAME := fp-h2pas-$(VERSION)-linux-x86_64
DIST_ARCHIVE := $(DIST_DIR)/$(DIST_BASENAME).tar.gz
DIST_CHECKSUM := $(DIST_ARCHIVE).sha256

.PHONY: all clean build build-test test dist check-lazbuild check-binary

all: build

check-lazbuild:
	@test -n "$(LAZBUILD)" || { echo "lazbuild not found in PATH"; exit 1; }

check-binary:
	@test -f "$(BINARY)" || { echo "$(BINARY) not found; run make build first"; exit 1; }

build: check-lazbuild
	"$(LAZBUILD)" -B --bm=Release "$(PROJECT)"

build-test: check-lazbuild
	"$(LAZBUILD)" -B --bm=Release "$(TEST_PROJECT)"

dist: check-binary
	mkdir -p "$(DIST_DIR)"
	tar -czf "$(DIST_ARCHIVE)" \
		LICENSE \
		README.md \
		"$(BINARY)"
	sha256sum "$(DIST_ARCHIVE)" > "$(DIST_CHECKSUM)"

clean:
	find bin -maxdepth 1 -type f -delete 2>/dev/null || true
	rm -rf bin/lib
	rm -rf "$(DIST_DIR)"

test: build build-test
	./"$(TEST_BINARY)"
