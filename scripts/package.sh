#!/bin/sh
# Package the exact binaries that passed make test, then test the extracted copy.
set -eu
version=$(tr -d '\n' < version.txt)
test "$(jq -r '.["."]' .release-please-manifest.json)" = "$version"
for spec in package.blood gui/package.blood; do
    grep -Fq "version: \"$version\" // x-release-please-version" "$spec"
done

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p dist "$tmp/stage" "$tmp/test"
install -m 755 knurl "$tmp/stage/knurl"
install -m 755 gui/knurlgui "$tmp/stage/knurl-gui"
install -m 755 knurl-camera "$tmp/stage/knurl-camera"
cp example.json README.md "$tmp/stage/"
mkdir "$tmp/stage/camera"
cp camera/README.md "$tmp/stage/camera/"
case "$(uname -s)/$(uname -m)" in
    Darwin/arm64)
        target=darwin-arm64
        cp brand/knurl.icns "$tmp/stage/" # Homebrew adds it to the app it builds.
        for binary in "$tmp/stage/knurl" "$tmp/stage/knurl-gui" "$tmp/stage/knurl-camera"; do
            codesign --force --sign - "$binary"
            codesign --verify --strict "$binary"
        done
        ;;
    Linux/aarch64|Linux/x86_64)
        target=linux-$(uname -m)
        if [ "$target" = linux-aarch64 ]; then target=linux-arm64; fi
        install -m 755 knurl-tray "$tmp/stage/knurl-tray"
        cp packaging/knurl.desktop "$tmp/stage/"
        cp brand/icon.svg "$tmp/stage/knurl.svg"
        mkdir "$tmp/stage/lib"
        cp /usr/local/lib/libwgpu_native.so "$tmp/stage/lib/"
        cp "$(dirname "$(command -v blood)")/LICENSE.wgpu-native" "$tmp/stage/lib/"
        patchelf --set-rpath "\$ORIGIN/lib" "$tmp/stage/knurl-gui"
        sh scripts/deb.sh "$tmp/stage" "$tmp/deb" "$version"
        ;;
    *) echo "Unsupported build host" >&2; exit 1 ;;
esac

archive=dist/knurl-$target.tar.gz
COPYFILE_DISABLE=1 tar czf "$archive" -C "$tmp/stage" .
tar xzf "$archive" -C "$tmp/test"
cd "$tmp/test"
test "$(./knurl --version)" = "knurl $version"
./knurl check example.json
./knurl camera list | jq -e 'type == "array"' >/dev/null
if [ "$(uname)" = Linux ]; then
    ldd "$PWD/knurl-gui" | grep -F "libwgpu_native.so => $PWD/lib/"
    export XDG_RUNTIME_DIR="$tmp/runtime"
    mkdir -m 700 "$XDG_RUNTIME_DIR"
    status=0
    timeout 5 xvfb-run -a ./knurl-gui example.json || status=$?
    test "$status" = 124
fi
