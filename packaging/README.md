# Releasing Knurl

The [release workflow](../.github/workflows/ci.yml) packages the tested macOS and Linux archives, `amd64` and `arm64` Debian packages and an x86-64 Arch package. Release Please proposes a version bump. Merging that PR publishes the checked files and `SHA256SUMS`. Building a PR doesn't publish anything.

For a local Linux build run `sh scripts/ci.sh` inside a disposable Debian trixie container. The Arch step runs `bash scripts/arch.sh` as a non-root user inside `archlinux:base-devel` with the repo as the working directory, `dist/` writable and networking disabled. It uses the already built `dist/knurl-linux-x86_64.tar.gz` and pins its SHA-256 in the recipe. Do not publish artifacts from a feature branch under the previous version.

## macOS app and cask

The unsigned build check is always run. To ship the integrated app, first set up the two [Apple identifiers, certificates and profiles](../camera/README.md#building-the-signed-host). Use a Developer ID Application identity and matching Developer ID provisioning profiles. Set these in the Knurl repository's GitHub Actions settings:

| Visibility | Names | Values |
| --- | --- | --- |
| Variables | `KNURL_TEAM_ID`, `KNURL_SIGN_IDENTITY` | Team ID and exact identity name |
| Variables | `KNURL_NOTARY_KEY_ID`, `KNURL_NOTARY_ISSUER` | App Store Connect API key ID and issuer UUID |
| Secrets | `KNURL_CERT_P12`, `KNURL_CERT_PASSWORD` | Base64 PKCS#12 certificate with private key, and the export password |
| Secrets | `KNURL_APP_PROFILE_B64`, `KNURL_EXTENSION_PROFILE_B64` | Base64 host and extension provisioning profiles |
| Secret | `KNURL_NOTARY_KEY` | Multiline .p8 key contents, not Base64 |

Set the variable `KNURL_SIGNED_APP=true` **last**. Preserve the `chore(main): release ` prefix on release commits. On a release push, the macOS runner signs the nested executables, extension and app, submits to Apple, staples and verifies the result, and builds and notarizes both `Knurl.app.zip` and `Knurl.dmg`. Missing signatures or a missing ZIP or DMG block publication when signing is enabled. The [tap updater](https://github.com/nicknisi/homebrew-tap) generates `Casks/knurl.rb` only for a published `Knurl.app.zip` with a release digest. A CLI-only release leaves the previous cask alone. Set the `HOMEBREW_TAP_TOKEN` secret (scoped to `nicknisi/homebrew-tap` Contents: write) to push formula and cask updates immediately on release instead of waiting for the scheduled tap poll.

## Arch User Repository

The GitHub release includes the pacman package, `PKGBUILD` and `SRCINFO` even without AUR access. Confirm that you control `knurl-bin` on the AUR and that the repository is dedicated to the generated recipe before enabling sync. Set the `AUR_SSH_KEY` secret to a dedicated private key registered with that account, and `AUR_KNOWN_HOSTS` to a verified OpenSSH host entry for `aur.archlinux.org`. Set the variable `KNURL_PUBLISH_AUR=true` last. The workflow pushes the recipe and `.SRCINFO` without force only after the corresponding GitHub artifacts are public.

## Website (Cloudflare Workers Static Assets)

Pushes to `main` (and manual runs on `main`) deploy `site/dist` via `site/wrangler.jsonc` to Cloudflare Workers Static Assets at `https://knurl.nisi.dev` when Cloudflare credentials are configured:

| Visibility | Names | Values |
| --- | --- | --- |
| Secret | `CLOUDFLARE_API_TOKEN` | API token using the **Edit Cloudflare Workers** template (Workers Scripts: Edit, Zone DNS: Edit, Workers Routes: Edit for `nisi.dev`) |
| Secret or Variable | `CLOUDFLARE_ACCOUNT_ID` | Cloudflare Account ID |

Once `nisi.dev` is active as a Cloudflare zone, the first `wrangler deploy` automatically creates the `knurl-site` Worker, uploads `site/dist`, and provisions the `knurl.nisi.dev` custom domain, DNS record, and TLS certificate. Pull request jobs never access Cloudflare secrets.
