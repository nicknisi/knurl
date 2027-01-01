#!/bin/bash
set -euo pipefail
[[ ${GITHUB_ACTIONS:-} == true && $GITHUB_REF == refs/heads/main ]]
umask 077
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
printf '%s\n' "${AUR_SSH_KEY:?}" > "$tmp/key"
printf '%s\n' "${AUR_KNOWN_HOSTS:?}" > "$tmp/hosts"
unset AUR_SSH_KEY
export GIT_SSH_COMMAND="ssh -o IdentitiesOnly=yes -o BatchMode=yes -o StrictHostKeyChecking=yes -o UserKnownHostsFile=$tmp/hosts -i $tmp/key"
git clone ssh://aur@aur.archlinux.org/knurl-bin.git "$tmp/aur"
cp dist/PKGBUILD "$tmp/aur/PKGBUILD"
cp dist/SRCINFO "$tmp/aur/.SRCINFO"
git -C "$tmp/aur" add PKGBUILD .SRCINFO
if git -C "$tmp/aur" diff --cached --quiet; then exit 0; fi
git -C "$tmp/aur" -c user.name=github-actions -c user.email=41898282+github-actions[bot]@users.noreply.github.com \
    commit -m "knurl-bin $(<version.txt)"
git -C "$tmp/aur" push origin HEAD:master
