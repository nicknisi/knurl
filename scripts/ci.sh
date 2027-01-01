#!/bin/sh
set -eu
compiler=$(mktemp -d)
trap 'rm -rf "$compiler"' EXIT
sh scripts/ci-setup.sh "$compiler"
export PATH="$compiler:$PATH" BLOOD_CPU=generic
make test
if [ "$(uname)" = Darwin ]; then
    python3 camera/macos/bundle.py
else
    make tray
    sh tests/tray.sh
fi
sh scripts/package.sh
