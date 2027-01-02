---
title: Packaging & Releases
description: How Knurl cuts releases via Release Please, signs and notarizes Knurl.app.zip and Knurl.dmg, and syncs Homebrew, Debian, and Arch packages.
---

Knurl automates cross-platform builds, checksums, Apple notarization, Homebrew tap updates, and Linux package creation through `.github/workflows/ci.yml`.

## Release cadence

Use **Conventional Commits** on `main`:

- `fix:` bumps the patch version.
- `feat:` bumps the minor version.
- `!` or a `BREAKING CHANGE:` footer bumps the minor version prior to `1.0` (major afterward).

**Release Please** opens and maintains a single release PR updating `version.txt`, `.release-please-manifest.json`, `package.blood`, `gui/package.blood`, `main.blood`, and `CHANGELOG.md`. Merging that PR triggers the release pipeline automatically; no manual tag is required.

## Release artifacts

Every release build compiles, runs `make test`, and packages verified artifacts across three GitHub Actions runners (`macos-15`, `ubuntu-24.04`, `ubuntu-24.04-arm`):

- `Knurl.dmg` - Signed and Apple-notarized drag-to-Applications disk image (macOS Apple Silicon)
- `Knurl.app.zip` - Signed and Apple-notarized app archive used by the in-app updater and Homebrew cask
- `knurl-darwin-arm64.tar.gz` - Ad-hoc signed macOS CLI + editor archive
- `knurl-linux-x86_64.tar.gz` and `knurl-linux-arm64.tar.gz` - Linux archives with bundled `lib/libwgpu_native.so`
- `knurl_<version>_amd64.deb` and `knurl_<version>_arm64.deb` - Debian/Ubuntu packages
- `knurl-bin-<version>-1-x86_64.pkg.tar.zst`, `PKGBUILD`, and `SRCINFO` - Arch Linux packages
- `SHA256SUMS` - SHA-256 digests verified before the draft release is published

## Signed and notarized macOS builds

To build an installable `Knurl.app` with an activatable Core Media I/O Camera Extension, provision two explicit Apple App IDs under the same team:

| Target | Bundle identifier | Capabilities |
| --- | --- | --- |
| Host app | `com.github.nicknisi.knurl.camera` | System Extension installation, Camera, App Groups |
| Extension | `com.github.nicknisi.knurl.camera.extension` | App Sandbox, App Groups |

Share the App Group `<TEAM_ID>.com.github.nicknisi.knurl.camera` across both Developer ID provisioning profiles.

### Local signing and notarization

On a Mac with your Developer ID Application certificate and provisioning profiles installed in the login keychain:

```sh
make signing-check          # read-only verification of local identity and profiles
make signed-app             # builds and signs dist/Knurl.app
KNURL_NOTARY_PROFILE=your-profile make notarize
```

`scripts/notarize.sh` submits `Knurl.app` to `xcrun notarytool`, staples and validates the bundle, creates `dist/Knurl.app.zip`, builds `dist/Knurl.dmg` via `scripts/dmg.sh`, signs the DMG with your Developer ID identity, submits and staples `dist/Knurl.dmg`, and checks Gatekeeper assessment with `spctl`.

### Automated CI signing

Configure these GitHub Actions settings on `nicknisi/knurl` (set `KNURL_SIGNED_APP=true` last):

| Visibility | Names | Value |
| --- | --- | --- |
| Variables | `KNURL_TEAM_ID`, `KNURL_SIGN_IDENTITY` | Apple Team ID and exact Developer ID identity |
| Variables | `KNURL_NOTARY_KEY_ID`, `KNURL_NOTARY_ISSUER` | App Store Connect API key ID and issuer UUID |
| Secrets | `KNURL_CERT_P12`, `KNURL_CERT_PASSWORD` | Base64 PKCS#12 cert + private key and export password |
| Secrets | `KNURL_APP_PROFILE_B64`, `KNURL_EXTENSION_PROFILE_B64` | Base64 Developer ID provisioning profiles |
| Secret | `KNURL_NOTARY_KEY` | Raw multiline `.p8` key contents (not Base64) |

Pull request builds never receive signing secrets.

## Homebrew tap and AUR sync

- **Homebrew tap:** When `HOMEBREW_TAP_TOKEN` (scoped to `nicknisi/homebrew-tap` `Contents: write`) is configured, `scripts/tap.sh` updates `Formula/knurl.rb` and `Casks/knurl.rb` right after the release goes live.
- **Arch User Repository:** When `AUR_SSH_KEY`, `AUR_KNOWN_HOSTS`, and `KNURL_PUBLISH_AUR=true` are configured, `scripts/aur.sh` pushes the verified `PKGBUILD` and `.SRCINFO` to `knurl-bin` on the AUR after public release publication.

## Website deployment

The website and documentation live in `site/` (Astro + Starlight) and deploy automatically to **Cloudflare Pages** at `https://knurl.nisi.dev` on pushes to `main` via `.github/workflows/ci.yml`.

Build locally with:

```sh
cd site
npm ci
npm run build
```

`site/public/_headers` configures Cloudflare Pages to serve `/install.sh` as `text/plain; charset=utf-8`.

### One-time Cloudflare Pages setup

1. In Cloudflare Dashboard, create a **Pages** project (Direct Upload) named `knurl` (or another name and set the GitHub Actions variable `CLOUDFLARE_PAGES_PROJECT`).
2. Under that Pages project's **Custom domains**, add `knurl.nisi.dev`.
3. In your DNS provider for `nisi.dev` (currently Namecheap), add a `CNAME` record for host `knurl` pointing to `<project>.pages.dev` (for example, `knurl.pages.dev`).
4. In GitHub repository **Settings > Secrets and variables > Actions**, add:
   - Secret `CLOUDFLARE_API_TOKEN` (Cloudflare API token with **Cloudflare Pages: Edit** permission)
   - Secret or variable `CLOUDFLARE_ACCOUNT_ID` (your Cloudflare Account ID)
   - Optional variable `CLOUDFLARE_PAGES_PROJECT` (defaults to `knurl`)

Pull request jobs build and validate `site/` without accessing Cloudflare credentials. Once the secrets are set, every push to `main` (or manual workflow run) deploys `site/dist/` automatically.
