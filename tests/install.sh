#!/bin/bash
# Automated tests for site/public/install.sh using local stubbed fixtures (no network).
set -euo pipefail

SCRIPT="$PWD/site/public/install.sh"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# Helper to compute sha256 portably.
hash_of() {
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$1" | awk '{print $1}'
    else
        shasum -a 256 "$1" | awk '{print $1}'
    fi
}

# Build fake release fixtures in $tmp/releases/v0.12.0/
rel="$tmp/releases/v0.12.0"
mkdir -p "$rel"

# 1. Fake Linux x86_64 tarball
lin_stage="$tmp/lin-stage"
mkdir -p "$lin_stage/lib"
for bin in knurl knurl-gui knurl-camera knurl-tray; do
    printf '#!/bin/sh\necho "%s 0.12.0"\n' "$bin" > "$lin_stage/$bin"
    chmod 755 "$lin_stage/$bin"
done
printf 'fake-wgpu' > "$lin_stage/lib/libwgpu_native.so"
printf '[Desktop Entry]\nName=Knurl\n' > "$lin_stage/knurl.desktop"
printf '<svg/>' > "$lin_stage/knurl.svg"
tar czf "$rel/knurl-linux-x86_64.tar.gz" -C "$lin_stage" .
tar czf "$rel/knurl-linux-arm64.tar.gz" -C "$lin_stage" .

# 2. Fake macOS CLI tarball
mac_cli_stage="$tmp/mac-cli-stage"
mkdir -p "$mac_cli_stage"
for bin in knurl knurl-gui knurl-camera; do
    printf '#!/bin/sh\necho "%s 0.12.0"\n' "$bin" > "$mac_cli_stage/$bin"
    chmod 755 "$mac_cli_stage/$bin"
done
tar czf "$rel/knurl-darwin-arm64.tar.gz" -C "$mac_cli_stage" .

# 3. Fake macOS Knurl.app.zip (ad-hoc signed on macOS so codesign --verify passes)
mac_app_stage="$tmp/mac-app-stage"
mkdir -p "$mac_app_stage/Knurl.app/Contents/MacOS"
cat > "$mac_app_stage/Knurl.app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.github.nicknisi.knurl.camera</string>
<key>CFBundleExecutable</key><string>KnurlDesktop</string>
<key>CFBundleName</key><string>Knurl</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.12.0</string>
</dict></plist>
PLIST
for bin in KnurlDesktop knurl knurl-gui; do
    printf '#!/bin/sh\necho "%s 0.12.0"\n' "$bin" > "$mac_app_stage/Knurl.app/Contents/MacOS/$bin"
    chmod 755 "$mac_app_stage/Knurl.app/Contents/MacOS/$bin"
done
if [[ $(uname -s) == Darwin ]]; then
    codesign --force --deep --sign - "$mac_app_stage/Knurl.app"
    ditto -c -k --keepParent "$mac_app_stage/Knurl.app" "$rel/Knurl.app.zip"
else
    printf 'not-tested-on-linux' > "$rel/Knurl.app.zip"
fi

# Generate SHA256SUMS
(
    cd "$rel"
    for f in knurl-linux-x86_64.tar.gz knurl-linux-arm64.tar.gz knurl-darwin-arm64.tar.gz Knurl.app.zip; do
        printf '%s  %s\n' "$(hash_of "$f")" "$f"
    done
) > "$rel/SHA256SUMS"

# Stub curl and uname wrapper directory
stub_bin="$tmp/stub-bin"
mkdir -p "$stub_bin"

cat > "$stub_bin/curl" <<'STUB'
#!/bin/sh
set -eu
out=""
write_url=0
url=""
while [ "$#" -gt 0 ]; do
    case "$1" in
        -o) out="$2"; shift 2 ;;
        -w) write_url=1; shift 2 ;;
        --proto|--tlsv1.2|-fsSL|-fsSI)
            if [ "$1" = "--proto" ]; then shift 2; else shift; fi ;;
        http*|https*) url="$1"; shift ;;
        *) shift ;;
    esac
done
if [ "$write_url" -eq 1 ]; then
    printf 'https://github.com/nicknisi/knurl/releases/tag/v0.12.0'
    exit 0
fi
name="${url##*/}"
src="$TEST_RELEASE_DIR/$name"
[ -f "$src" ] || exit 22
if [ -n "$out" ]; then
    cp "$src" "$out"
else
    cat "$src"
fi
STUB
chmod 755 "$stub_bin/curl"

REAL_UNAME="$(command -v uname)"
cat > "$stub_bin/uname" <<STUB
#!/bin/sh
case "\${1:-}" in
    -s) printf '%s\\n' "\${FAKE_OS:-\$("$REAL_UNAME" -s)}" ;;
    -m) printf '%s\\n' "\${FAKE_ARCH:-\$("$REAL_UNAME" -m)}" ;;
    *) "$REAL_UNAME" "\$@" ;;
esac
STUB
chmod 755 "$stub_bin/uname"

export TEST_RELEASE_DIR="$rel"

# Test 1: --help works without network
sh "$SCRIPT" --help | grep -Fq "Install Knurl"

# Test 2: Linux x86_64 install
lin_prefix="$tmp/linux-install"
PATH="$stub_bin:$PATH" FAKE_OS=Linux FAKE_ARCH=x86_64 sh "$SCRIPT" --prefix "$lin_prefix" >/dev/null
test -L "$lin_prefix/bin/knurl"
test -L "$lin_prefix/bin/knurl-gui"
test -L "$lin_prefix/bin/knurl-camera"
test -L "$lin_prefix/bin/knurl-tray"
test -f "$lin_prefix/lib/knurl/lib/libwgpu_native.so"
test -f "$lin_prefix/share/applications/knurl.desktop"
test -f "$lin_prefix/share/icons/hicolor/scalable/apps/knurl.svg"
test "$("$lin_prefix/bin/knurl")" = "knurl 0.12.0"

# Test 3: Linux arm64 install (aarch64)
lin_arm_prefix="$tmp/linux-arm-install"
PATH="$stub_bin:$PATH" FAKE_OS=Linux FAKE_ARCH=aarch64 sh "$SCRIPT" --version 0.12.0 --prefix "$lin_arm_prefix" >/dev/null
test "$("$lin_arm_prefix/bin/knurl")" = "knurl 0.12.0"

# Test 4: macOS arm64 --cli-only
mac_cli_prefix="$tmp/mac-cli-install"
PATH="$stub_bin:$PATH" FAKE_OS=Darwin FAKE_ARCH=arm64 sh "$SCRIPT" --cli-only --prefix "$mac_cli_prefix" >/dev/null
test -x "$mac_cli_prefix/bin/knurl"
test -x "$mac_cli_prefix/bin/knurl-gui"
test -x "$mac_cli_prefix/bin/knurl-camera"
test "$("$mac_cli_prefix/bin/knurl")" = "knurl 0.12.0"

# Test 5: macOS arm64 full Knurl.app install (run natively on Darwin)
if [[ $(uname -s) == Darwin ]]; then
    mac_prefix="$tmp/mac-app-prefix"
    mac_apps="$tmp/Applications"
    mkdir -p "$mac_apps"
    PATH="$stub_bin:$PATH" FAKE_OS=Darwin FAKE_ARCH=arm64 \
        sh "$SCRIPT" --prefix "$mac_prefix" --app-dir "$mac_apps" >/dev/null
    test -d "$mac_apps/Knurl.app"
    test -L "$mac_prefix/bin/knurl"
    test -L "$mac_prefix/bin/knurl-gui"
    test "$("$mac_prefix/bin/knurl")" = "knurl 0.12.0"
fi

# Test 6: macOS Intel rejected cleanly
if PATH="$stub_bin:$PATH" FAKE_OS=Darwin FAKE_ARCH=x86_64 sh "$SCRIPT" --prefix "$tmp/bad" 2>/dev/null; then
    echo "expected macOS x86_64 to fail" >&2
    exit 1
fi

# Test 7: Tampered archive rejected by SHA-256 verification
tampered="$tmp/tampered"
cp -R "$rel" "$tampered"
printf 'corrupted' >> "$tampered/knurl-linux-x86_64.tar.gz"
if TEST_RELEASE_DIR="$tampered" PATH="$stub_bin:$PATH" FAKE_OS=Linux FAKE_ARCH=x86_64 \
    sh "$SCRIPT" --prefix "$tmp/tamper-install" 2>/dev/null; then
    echo "expected tampered archive to fail SHA-256 verification" >&2
    exit 1
fi
test ! -e "$tmp/tamper-install/bin/knurl"

echo "install.sh tests passed"
