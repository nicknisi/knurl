PREFIX ?= $(HOME)/.local
BIN := $(DESTDIR)$(PREFIX)/bin

.PHONY: all daemon gui camera app camera-app dmg signing-check signed-app notarize tray install install-tray test
all: daemon gui camera

daemon:
	blood build --release --opt z

gui: daemon camera gui/camera_profile.blood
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

gui/camera_profile.blood: camera_profile.blood
	awk 'NR==1 {print "namespace knurlgui"; next} 1' $< > $@

camera/camera_profile.blood: camera_profile.blood
	awk 'NR==1 {print "namespace knurlcam"; next} 1' $< > $@

camera: camera/camera_profile.blood
	cd camera && blood build --release --opt z
	install -m 755 camera/knurlcam knurl-camera

app camera-app: gui
	python3 camera/macos/bundle.py

dmg:
	bash scripts/dmg.sh

signing-check:
	python3 camera/macos/sign.py --check

signed-app:
	python3 camera/macos/sign.py

notarize:
	bash scripts/notarize.sh --keychain-profile "$${KNURL_NOTARY_PROFILE:?Set KNURL_NOTARY_PROFILE to your notarytool profile name}"

tray:
	clang -Os -Wall -Wextra -Werror native/tray.c -o knurl-tray $$(pkg-config --cflags --libs ayatana-appindicator3-0.1)

install-tray: install tray
	install -m 755 knurl-tray "$(BIN)/knurl-tray"
	install -Dm 644 packaging/knurl.desktop "$(DESTDIR)$(PREFIX)/share/applications/knurl.desktop"
	install -Dm 644 brand/icon.svg "$(DESTDIR)$(PREFIX)/share/icons/hicolor/scalable/apps/knurl.svg"

install: all
	install -d "$(BIN)"
	install -m 755 knurl "$(BIN)/knurl"
	install -m 755 gui/knurlgui "$(BIN)/knurl-gui"
	install -m 755 knurl-camera "$(BIN)/knurl-camera"

test: all
	blood check && blood lint && blood test --release
	cd gui && blood check && blood lint && blood test --release
	cd camera && blood check && blood lint && blood test --release
	./knurl check example.json
	sh tests/login.sh
	sh tests/lights.sh
	sh tests/camera.sh
	python3 tests/desktop.py
	python3 -B tests/signing.py
	bash tests/dmg.sh
	bash tests/install.sh
	sh tests/replay.sh
	@set -e; tmp=$$(mktemp -d); trap 'rm -rf "$$tmp"' EXIT; \
	clang -Wall -Wextra -Werror tests/voice.c -o "$$tmp/voice"; "$$tmp/voice"; \
	case "$$(uname)" in \
	  Darwin) clang -Wall -Wextra -Werror tests/fn.m native/job.c -framework AppKit -framework CoreAudio \
	            -framework IOKit -framework CoreGraphics -o "$$tmp/fn"; "$$tmp/fn"; \
	        clang -fobjc-arc -Wall -Wextra -Werror tests/menu.m camera/update.m -framework AppKit -framework Security -o "$$tmp/menu"; "$$tmp/menu" "$$tmp"; \
	        clang -fobjc-arc -Wall -Wextra -Werror tests/update.m camera/update.m -framework Foundation -framework Security -o "$$tmp/update"; "$$tmp/update" "$$tmp"; \
	        clang -fobjc-arc -Wall -Wextra -Werror camera/uvc.m tests/uvc.m -framework Foundation -framework IOKit -o "$$tmp/uvc"; "$$tmp/uvc"; \
	        clang -fobjc-arc -Wall -Wextra -Werror camera/pipeline.m tests/pipeline.m -framework Foundation -framework AppKit \
	            -framework CoreImage -framework CoreVideo -framework Vision -framework ImageIO -o "$$tmp/pipeline"; "$$tmp/pipeline"; \
	        clang -fobjc-arc -Wall -Wextra -Werror -fsyntax-only camera/preview.m; \
	        clang -fobjc-arc -Wall -Wextra -Werror -fsyntax-only gui/preview_mac.m; \
	        clang -fobjc-arc -Wall -Wextra -Werror -fsyntax-only tests/cadence.m; \
	        clang -fobjc-arc -Wall -Wextra -Werror tests/capture.m camera/menu.m camera/update.m camera/uvc.m camera/pipeline.m camera/preview.m \
	            -framework AppKit -framework AVFoundation -framework CoreMedia -framework CoreMediaIO -framework CoreVideo \
	            -framework CoreImage -framework ImageIO -framework Vision -framework IOKit -framework SystemExtensions \
	            -framework QuartzCore -framework Security -o "$$tmp/capture"; "$$tmp/capture"; \
	        xcrun swiftc -swift-version 5 -parse-as-library -D KNURL_TEST camera/macos/Extension.swift tests/frames.swift -o "$$tmp/frames"; \
	        "$$tmp/frames" ;; \
	  Linux) clang -Wall -Wextra -Werror -fsyntax-only native/linux.c gui/preview_stub.c; \
	         clang -Wall -Wextra -Werror tests/frames.c -o "$$tmp/frames"; "$$tmp/frames" ;; \
	esac
