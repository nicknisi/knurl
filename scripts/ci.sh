#!/bin/sh
set -eu
compiler=$(mktemp -d)
trap 'rm -rf "$compiler"' EXIT
sh scripts/ci-setup.sh "$compiler"
export PATH="$compiler:$PATH" BLOOD_CPU=generic
make test
sh scripts/package.sh
