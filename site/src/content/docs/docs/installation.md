---
title: Installation
description: Install Knurl on macOS (Apple Silicon) or Linux using the DMG, hosted install script, Homebrew, Debian/Ubuntu packages, Arch packages, mise, or release archives.
---

Choose **one** installation method so you do not end up running two copies of Knurl at once. No Blood compiler is required for prebuilt releases.

Installing Knurl never creates or overwrites `~/.config/knurl/config.json`, grants device permissions, starts a manager, or enables login startup.

## Hosted install script (macOS & Linux)

The hosted installer detects your platform, resolves the latest GitHub Release, verifies the download against `SHA256SUMS`, and installs the binaries cleanly:

```sh
curl -fsSL https://knurl.nisi.dev/install.sh | sh
```

You can inspect the script directly at [`/install.sh`](/install.sh) before running it.

### What the install script does

- **macOS 15+ (Apple Silicon):** Downloads and SHA-256 verifies `Knurl.app.zip`, verifies its Apple Developer ID signature with `codesign --verify --deep --strict`, installs `/Applications/Knurl.app`, and symlinks `knurl` and `knurl-gui` into `~/.local/bin`.
- **Linux (x86-64 and ARM64):** Downloads and SHA-256 verifies `knurl-linux-<arch>.tar.gz`, extracts binaries and `lib/libwgpu_native.so` into `~/.local/lib/knurl`, symlinks `knurl`, `knurl-gui`, `knurl-camera`, and `knurl-tray` into `~/.local/bin`, and installs the desktop entry and icon under `~/.local/share/`.

### Installer options

Pass flags with `sh -s --`:

```sh
# Pin a specific release
curl -fsSL https://knurl.nisi.dev/install.sh | sh -s -- --version v0.12.0

# macOS: install standalone CLI and editor without Knurl.app
curl -fsSL https://knurl.nisi.dev/install.sh | sh -s -- --cli-only

# Custom install prefix or macOS Applications folder
curl -fsSL https://knurl.nisi.dev/install.sh | sh -s -- --prefix /usr/local --app-dir /Applications
```

Environment equivalents: `KNURL_VERSION`, `KNURL_PREFIX`, and `KNURL_APP_DIR`.

## macOS 15+ (Apple Silicon)

The signed **Knurl.app** bundles the menu bar app, CLI (`knurl`), native editor (`knurl-gui`), and the Core Media I/O Camera Extension together. Keep `Knurl.app` in `/Applications` if you use Knurl Camera.

### Direct DMG or App download

1. Download **`Knurl.dmg`** (or **`Knurl.app.zip`** on releases prior to DMG packaging) from [GitHub Releases](https://github.com/nicknisi/knurl/releases/latest).
2. Open the DMG and drag **Knurl.app** into **Applications**.
3. Launch **Knurl** from Applications. Settings opens automatically on launch, and the menu bar icon stays available for camera setup, light toggles, and in-app updates.
4. Optional: link the bundled CLI into your `PATH`:

```sh
mkdir -p ~/.local/bin
ln -sfn /Applications/Knurl.app/Contents/MacOS/knurl ~/.local/bin/knurl
ln -sfn /Applications/Knurl.app/Contents/MacOS/knurl-gui ~/.local/bin/knurl-gui
```

### In-app updates

Signed `Knurl.app` installs check GitHub Releases directly from the menu bar (**Check for Updates**) or Settings. When an update is available, Knurl downloads `Knurl.app.zip` and `SHA256SUMS` over HTTPS, verifies the SHA-256 checksum and matching Apple Developer ID team identifier, swaps the app bundle atomically, and relaunches.

### Homebrew (macOS)

For the signed app bundle (required for the Core Media I/O Camera Extension), install the **cask**:

```sh
brew install --cask nicknisi/tap/knurl
```

If you only want the CLI, standalone editor, and ad-hoc menu bar bundle without the camera extension, install the **formula** instead (do not install both):

```sh
# On Homebrew versions requiring tap trust, inspect the formula first:
brew trust --formula nicknisi/tap/knurl
brew install nicknisi/tap/knurl
```

Update later with `brew upgrade --cask nicknisi/tap/knurl` (or `brew upgrade nicknisi/tap/knurl`). After a formula upgrade, save and close Settings, then pick **Restart into Knurl** from the menu bar. If you enabled login startup, rerun `knurl login on` or `knurl login desktop` if the executable path changed.

## Linux

Linux release binaries require **glibc 2.36+** for the CLI and camera helper, and **glibc 2.38+** for `knurl-gui`.

- **Arch Linux** and **Ubuntu 24.04** meet both requirements.
- **Debian 12** can run `knurl` and `knurl-camera`, not `knurl-gui`.
- **Ubuntu 22.04** ships an older glibc than the prebuilt binaries require.

The editor bundles `libwgpu_native.so`, and still needs a Vulkan driver, Wayland or XCB, `xkbcommon`, HarfBuzz, Fontconfig, and FreeType. Headless servers only need the `knurl` binary.

### Ubuntu and Debian (`.deb`)

Download `knurl_<version>_amd64.deb` (or `arm64`) and `SHA256SUMS` from [GitHub Releases](https://github.com/nicknisi/knurl/releases/latest), verify the checksum, then install:

```sh
grep 'knurl_.*_amd64.deb$' SHA256SUMS | sha256sum -c -
sudo apt install ./knurl_<version>_amd64.deb
```

On headless servers, pass `--no-install-recommends` to skip desktop dependencies. An example config is installed at `/usr/share/knurl/example.json`.

### Arch Linux (`pacman` and AUR)

Download `knurl-bin-<version>-1-x86_64.pkg.tar.zst` and verify against `SHA256SUMS`:

```sh
grep 'knurl-bin-.*pkg.tar.zst$' SHA256SUMS | sha256sum -c -
sudo pacman -U ./knurl-bin-<version>-1-x86_64.pkg.tar.zst
```

Install `libayatana-appindicator` if you want the optional StatusNotifierItem tray (`knurl desktop`). Run `pacman -Qi knurl-bin` to list all optional dependencies. Each release also publishes `PKGBUILD` and `SRCINFO` assets.

### `mise`

```sh
mise use -g github:nicknisi/knurl@latest
# Upgrade later:
mise upgrade github:nicknisi/knurl
```

If mise's minimum release age hides a newly published version, specify the exact tag (for example `github:nicknisi/knurl@0.12.0`).

### Manual archive download

| Platform | Archive | Notes |
| --- | --- | --- |
| macOS 15+, Apple Silicon (signed app) | `Knurl.dmg`, `Knurl.app.zip` | Signed & notarized; includes Camera Extension |
| macOS 15+, Apple Silicon (CLI) | `knurl-darwin-arm64.tar.gz` | Ad-hoc signed CLI, editor, and camera helper |
| Linux x86-64 | `knurl-linux-x86_64.tar.gz` | Keep binaries next to the extracted `lib/` folder |
| Linux ARM64 | `knurl-linux-arm64.tar.gz` | Keep binaries next to the extracted `lib/` folder |

Always download `SHA256SUMS` from the same release and verify before extracting:

```sh
# macOS
grep '  knurl-darwin-arm64.tar.gz$' SHA256SUMS | shasum -a 256 -c -

# Linux
grep '  knurl-linux-x86_64.tar.gz$' SHA256SUMS | sha256sum -c -
```
