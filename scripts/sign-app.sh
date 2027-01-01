#!/bin/bash
# Trusted macOS release runner only. No signing secrets enter pull request jobs.
set -euo pipefail
[[ ${GITHUB_ACTIONS:-} == true && $GITHUB_REF == refs/heads/main && $RUNNER_OS == macOS ]]
umask 077
tmp=$(mktemp -d)
chain=$tmp/knurl.keychain-db
trap 'security delete-keychain "$chain" >/dev/null 2>&1 || :; rm -rf "$tmp"' EXIT
password=$(openssl rand -hex 24)
security create-keychain -p "$password" "$chain"
security unlock-keychain -p "$password" "$chain"
security list-keychains -d user -s "$chain"
printf %s "${KNURL_CERT_P12:?}" | base64 -D > "$tmp/cert.p12"
security import "$tmp/cert.p12" -k "$chain" -P "${KNURL_CERT_PASSWORD:?}" -T /usr/bin/codesign
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$password" "$chain" >/dev/null
export KNURL_APP_PROFILE=$tmp/host.provisionprofile KNURL_EXTENSION_PROFILE=$tmp/extension.provisionprofile
printf %s "${KNURL_APP_PROFILE_B64:?}" | base64 -D > "$KNURL_APP_PROFILE"
printf %s "${KNURL_EXTENSION_PROFILE_B64:?}" | base64 -D > "$KNURL_EXTENSION_PROFILE"
printf '%s\n' "${KNURL_NOTARY_KEY:?}" > "$tmp/notary.p8"
unset KNURL_CERT_P12 KNURL_CERT_PASSWORD KNURL_NOTARY_KEY KNURL_APP_PROFILE_B64 KNURL_EXTENSION_PROFILE_B64
python3 camera/macos/bundle.py
ditto -c -k --keepParent dist/Knurl.app "$tmp/app.zip"
xcrun notarytool submit "$tmp/app.zip" --wait --key "$tmp/notary.p8" \
    --key-id "${KNURL_NOTARY_KEY_ID:?}" --issuer "${KNURL_NOTARY_ISSUER:?}"
xcrun stapler staple dist/Knurl.app
xcrun stapler validate dist/Knurl.app
spctl --assess --type execute dist/Knurl.app
ditto -c -k --keepParent dist/Knurl.app dist/Knurl.app.zip
