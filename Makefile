PREFIX ?= $(HOME)/.local
BIN := $(DESTDIR)$(PREFIX)/bin

.PHONY: all daemon gui install test
all: daemon gui

daemon:
	blood build --release --opt z

gui: daemon
	@mkdir -p gui/generated
	@cp native/job.c gui/generated/job.c
ifeq ($(shell uname -s),Linux)
	@printf '#include <webgpu/webgpu.h>\n#include <webgpu/wgpu.h>\n' | clang -x c -E - >/dev/null || \
	  { echo 'Missing wgpu-native v29 headers. See gui/README.md or use make daemon.' >&2; exit 1; }
endif
	cd gui && blood build --release --opt z
ifeq ($(shell uname -s),Linux)
	@ldd gui/knurlgui | grep -q 'libwgpu_native.so => /' || \
	  { echo 'Missing wgpu-native v29 renderer. See gui/README.md.' >&2; exit 1; }
endif

install: all
	install -d "$(BIN)"
	install -m 755 knurl "$(BIN)/knurl"
	install -m 755 gui/knurlgui "$(BIN)/knurl-gui"

test: all
	blood check && blood lint && blood test --release
	cd gui && blood check && blood lint && blood test --release
	./knurl check example.json
	sh tests/login.sh
	sh tests/lights.sh
	sh tests/replay.sh
	@set -e; tmp=$$(mktemp -d); trap 'rm -rf "$$tmp"' EXIT; \
	clang -Wall -Wextra -Werror tests/voice.c -o "$$tmp/voice"; "$$tmp/voice"; \
	case "$$(uname)" in \
	  Darwin) clang -Wall -Wextra -Werror tests/fn.m native/job.c -framework AppKit -framework CoreAudio \
	            -framework IOKit -framework CoreGraphics -o "$$tmp/fn"; "$$tmp/fn" ;; \
	  Linux) clang -Wall -Wextra -Werror -fsyntax-only native/linux.c ;; \
	esac
