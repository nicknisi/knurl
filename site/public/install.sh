#!/bin/sh
# Knurl installer for macOS (Apple Silicon) and Linux (x86_64, arm64).
# Usage:
#   curl -fsSL https://knurl.nisi.dev/install.sh | sh
#   curl -fsSL https://knurl.nisi.dev/install.sh | sh -s -- --version v0.12.0
#   curl -fsSL https://knurl.nisi.dev/install.sh | sh -s -- --cli-only
#
# Never modifies ~/.config/knurl/config.json, grants device permissions,
# starts background services, or enables login startup.
set -eu

REPO="${KNURL_REPO:-nicknisi/knurl}"
VERSION="${KNURL_VERSION:-}"
PREFIX="${KNURL_PREFIX:-$HOME/.local}"
APP_DIR="${KNURL_APP_DIR:-/Applications}"
CLI_ONLY=0

usage() {
    cat <<'EOF'
Install Knurl from verified GitHub Releases.

Usage:
  install.sh [options]

Options:
  --version TAG   Install a specific release tag (for example, v0.12.0)
  --prefix DIR    Install binaries under DIR/bin (default: ~/.local)
  --app-dir DIR   macOS app directory for Knurl.app (default: /Applications)
  --cli-only      macOS: install CLI and editor binaries without Knurl.app
  -h, --help      Show this help message

Environment:
  KNURL_VERSION   Same as --version
  KNURL_PREFIX    Same as --prefix
  KNURL_APP_DIR   Same as --app-dir
EOF
}

say() {
    printf '%s\n' "$*"
}

die() {
    printf 'knurl install: %s\n' "$*" >&2
    exit 1
}

need_cmd() {
    command -v "$1" >/dev/null 2>&1 || die "required command not found: $1"
}

while [ "$#" -gt 0 ]; do
    case "$1" in
        --version)
            [ "$#" -ge 2 ] || die "--version requires a value"
            VERSION="$2"
            shift 2
            ;;
        --version=*)
            VERSION="${1#--version=}"
            shift
            ;;
        --prefix)
            [ "$#" -ge 2 ] || die "--prefix requires a value"
            PREFIX="$2"
            shift 2
            ;;
        --prefix=*)
            PREFIX="${1#--prefix=}"
            shift
            ;;
        --app-dir)
            [ "$#" -ge 2 ] || die "--app-dir requires a value"
            APP_DIR="$2"
            shift 2
            ;;
        --app-dir=*)
            APP_DIR="${1#--app-dir=}"
            shift
            ;;
        --cli-only)
            CLI_ONLY=1
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            die "unknown option: $1 (run with --help for usage)"
            ;;
    esac
done

case "$PREFIX" in
    /*) ;;
    *) die "--prefix must be an absolute path: $PREFIX" ;;
esac

case "$APP_DIR" in
    /*) ;;
    *) die "--app-dir must be an absolute path: $APP_DIR" ;;
esac

need_cmd curl

OS="$(uname -s)"
ARCH="$(uname -m)"

case "$OS/$ARCH" in
    Darwin/arm64)
        PLATFORM="macos"
        ;;
    Darwin/*)
        die "Knurl for macOS requires Apple Silicon (arm64); detected $ARCH"
        ;;
    Linux/x86_64)
        PLATFORM="linux"
        ASSET="knurl-linux-x86_64.tar.gz"
        ;;
    Linux/aarch64|Linux/arm64)
        PLATFORM="linux"
        ASSET="knurl-linux-arm64.tar.gz"
        ;;
    *)
        die "unsupported platform: $OS/$ARCH (supported: macOS arm64, Linux x86_64/arm64)"
        ;;
esac

if [ "$PLATFORM" = "macos" ]; then
    if [ "$CLI_ONLY" -eq 1 ]; then
        ASSET="knurl-darwin-arm64.tar.gz"
        need_cmd tar
    else
        ASSET="Knurl.app.zip"
        need_cmd ditto
        need_cmd codesign
    fi
else
    need_cmd tar
fi

if command -v sha256sum >/dev/null 2>&1; then
    HASH_TOOL="sha256sum"
elif command -v shasum >/dev/null 2>&1; then
    HASH_TOOL="shasum"
else
    die "need sha256sum or shasum to verify downloads"
fi

sha256_file() {
    if [ "$HASH_TOOL" = "sha256sum" ]; then
        sha256sum "$1" | awk '{print tolower($1)}'
    else
        shasum -a 256 "$1" | awk '{print tolower($1)}'
    fi
}

resolve_version() {
    if [ -n "$VERSION" ]; then
        case "$VERSION" in
            v*) ;;
            *) VERSION="v$VERSION" ;;
        esac
    else
        effective="$(curl --proto '=https' --tlsv1.2 -fsSL -o /dev/null -w '%{url_effective}' \
            "https://github.com/$REPO/releases/latest")" || die "could not determine latest Knurl release"
        VERSION="${effective##*/}"
    fi
    case "$VERSION" in
        v[0-9]*.[0-9]*.[0-9]*)
            case "$VERSION" in
                */*|*' '*|*'	'*|*..*|*\\*) die "invalid release tag: $VERSION" ;;
            esac
            ;;
        *)
            die "invalid release tag: $VERSION"
            ;;
    esac
}

lookup_checksum() {
    sums_file="$1"
    target_name="$2"
    awk -v name="$target_name" '
        NF >= 2 {
            file = $2
            sub(/^\*/, "", file)
            if (file == name && length($1) == 64 && $1 ~ /^[0-9a-fA-F]+$/) {
                print tolower($1)
                found = 1
                exit 0
            }
        }
        END { if (!found) exit 1 }
    ' "$sums_file"
}

resolve_version
BASE_URL="https://github.com/$REPO/releases/download/$VERSION"

TMP_DIR="$(mktemp -d)"
NEW_APP=""
NEW_LIB=""
cleanup() {
    rm -rf "$TMP_DIR"
    if [ -n "$NEW_APP" ]; then rm -rf "$NEW_APP"; fi
    if [ -n "$NEW_LIB" ]; then rm -rf "$NEW_LIB"; fi
}
trap cleanup EXIT INT TERM

say "Installing Knurl $VERSION ($OS/$ARCH)..."

SUMS_PATH="$TMP_DIR/SHA256SUMS"
curl --proto '=https' --tlsv1.2 -fsSL "$BASE_URL/SHA256SUMS" -o "$SUMS_PATH" ||
    die "failed to download SHA256SUMS for $VERSION"

EXPECTED_SHA="$(lookup_checksum "$SUMS_PATH" "$ASSET")" ||
    die "$ASSET is not listed in SHA256SUMS for $VERSION (try --cli-only or another release)"

ARCHIVE_PATH="$TMP_DIR/$ASSET"
curl --proto '=https' --tlsv1.2 -fsSL "$BASE_URL/$ASSET" -o "$ARCHIVE_PATH" ||
    die "failed to download $ASSET for $VERSION"

ACTUAL_SHA="$(sha256_file "$ARCHIVE_PATH")"
if [ "$ACTUAL_SHA" != "$EXPECTED_SHA" ]; then
    die "SHA-256 verification failed for $ASSET (expected $EXPECTED_SHA, got $ACTUAL_SHA)"
fi
say "Verified SHA-256 checksum for $ASSET."

BIN_DIR="$PREFIX/bin"
mkdir -p "$BIN_DIR"

if [ "$PLATFORM" = "macos" ] && [ "$CLI_ONLY" -eq 0 ]; then
    STAGE_DIR="$TMP_DIR/app-stage"
    mkdir -p "$STAGE_DIR"
    ditto -xk "$ARCHIVE_PATH" "$STAGE_DIR"
    [ -d "$STAGE_DIR/Knurl.app" ] || die "archive did not contain Knurl.app"
    codesign --verify --deep --strict "$STAGE_DIR/Knurl.app" ||
        die "Knurl.app failed code signature verification"

    if [ ! -d "$APP_DIR" ]; then
        mkdir -p "$APP_DIR" 2>/dev/null ||
            die "cannot create $APP_DIR (re-run with sudo, choose --app-dir, or install Knurl.dmg)"
    fi
    if [ ! -w "$APP_DIR" ]; then
        die "$APP_DIR is not writable (re-run with sudo, pass --app-dir ~/Applications, or drag from Knurl.dmg)"
    fi

    DEST_APP="$APP_DIR/Knurl.app"
    NEW_APP="$APP_DIR/.Knurl.app.new.$$"
    OLD_APP="$APP_DIR/.Knurl.app.prev.$$"
    rm -rf "$NEW_APP" "$OLD_APP"
    ditto "$STAGE_DIR/Knurl.app" "$NEW_APP"
    if [ -e "$DEST_APP" ]; then
        mv "$DEST_APP" "$OLD_APP"
    fi
    if ! mv "$NEW_APP" "$DEST_APP"; then
        if [ -e "$OLD_APP" ]; then
            mv "$OLD_APP" "$DEST_APP" || true
        fi
        die "failed to move Knurl.app into $APP_DIR"
    fi
    NEW_APP=""
    rm -rf "$OLD_APP"

    ln -sfn "$DEST_APP/Contents/MacOS/knurl" "$BIN_DIR/knurl"
    ln -sfn "$DEST_APP/Contents/MacOS/knurl-gui" "$BIN_DIR/knurl-gui"

    say "Installed $DEST_APP"
    say "Linked CLI and editor in $BIN_DIR (knurl, knurl-gui)"
elif [ "$PLATFORM" = "macos" ]; then
    STAGE_DIR="$TMP_DIR/cli-stage"
    mkdir -p "$STAGE_DIR"
    tar xzf "$ARCHIVE_PATH" -C "$STAGE_DIR"
    install -m 755 "$STAGE_DIR/knurl" "$BIN_DIR/knurl"
    install -m 755 "$STAGE_DIR/knurl-gui" "$BIN_DIR/knurl-gui"
    install -m 755 "$STAGE_DIR/knurl-camera" "$BIN_DIR/knurl-camera"
    say "Installed CLI binaries in $BIN_DIR (knurl, knurl-gui, knurl-camera)"
else
    LIB_DIR="$PREFIX/lib/knurl"
    NEW_LIB="$PREFIX/lib/.knurl.new.$$"
    OLD_LIB="$PREFIX/lib/.knurl.prev.$$"
    rm -rf "$NEW_LIB" "$OLD_LIB"
    mkdir -p "$NEW_LIB"
    tar xzf "$ARCHIVE_PATH" -C "$NEW_LIB"

    if [ -e "$LIB_DIR" ]; then
        mv "$LIB_DIR" "$OLD_LIB"
    fi
    if ! mv "$NEW_LIB" "$LIB_DIR"; then
        if [ -e "$OLD_LIB" ]; then
            mv "$OLD_LIB" "$LIB_DIR" || true
        fi
        die "failed to install files into $LIB_DIR"
    fi
    NEW_LIB=""
    rm -rf "$OLD_LIB"

    for bin in knurl knurl-gui knurl-camera knurl-tray; do
        if [ -x "$LIB_DIR/$bin" ]; then
            ln -sfn "$LIB_DIR/$bin" "$BIN_DIR/$bin"
        fi
    done

    if [ -f "$LIB_DIR/knurl.desktop" ]; then
        mkdir -p "$PREFIX/share/applications"
        cp "$LIB_DIR/knurl.desktop" "$PREFIX/share/applications/knurl.desktop"
    fi
    if [ -f "$LIB_DIR/knurl.svg" ]; then
        mkdir -p "$PREFIX/share/icons/hicolor/scalable/apps"
        cp "$LIB_DIR/knurl.svg" "$PREFIX/share/icons/hicolor/scalable/apps/knurl.svg"
    fi

    say "Installed Knurl in $LIB_DIR and linked binaries in $BIN_DIR"
fi

case ":${PATH:-}:" in
    *":$BIN_DIR:"*) ;;
    *)
        say ""
        say "Add $BIN_DIR to your PATH to run knurl from any shell:"
        say "  export PATH=\"$BIN_DIR:\$PATH\""
        ;;
esac

say ""
say "Next steps:"
if [ "$PLATFORM" = "macos" ] && [ "$CLI_ONLY" -eq 0 ]; then
    say "  open \"$APP_DIR/Knurl.app\"     # Launch menu bar app and Settings"
fi
say "  knurl --version             # Verify the installed CLI"
say "  knurl run                   # Interactive first-time device setup"
say ""
say "Knurl did not touch ~/.config/knurl/config.json, grant permissions, or enable login startup."
