#!/bin/bash
set -euo pipefail
[[ ${GITHUB_ACTIONS:-} == true && $GITHUB_REF == refs/heads/main ]]
if [[ -z "${HOMEBREW_TAP_TOKEN:-}" ]]; then
    echo "HOMEBREW_TAP_TOKEN not set; skipping immediate Homebrew tap sync."
    exit 0
fi
umask 077
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
# Authenticate via GIT_ASKPASS so the token never appears in URLs, .git/config or logs.
printf '%s\n' '#!/bin/sh' 'case "$1" in *Username*) printf x-access-token;; *) printf %s "$TAP_TOKEN";; esac' > "$tmp/askpass.sh"
chmod 700 "$tmp/askpass.sh"
export TAP_TOKEN=$HOMEBREW_TAP_TOKEN GIT_ASKPASS=$tmp/askpass.sh GIT_TERMINAL_PROMPT=0
unset HOMEBREW_TAP_TOKEN
git clone --depth 1 https://github.com/nicknisi/homebrew-tap.git "$tmp/tap"
cd "$tmp/tap"
ruby .github/test-knurl.rb
message=$(gh api "repos/$GITHUB_REPOSITORY/releases/tags/${TAG:?}" | ruby .github/update-knurl.rb)
if [[ -z "$message" ]]; then exit 0; fi
ruby -c Formula/knurl.rb
git add Formula/knurl.rb
if [[ -f Casks/knurl.rb ]]; then
    ruby -c Casks/knurl.rb
    git add Casks/knurl.rb
fi
git -c user.name="github-actions[bot]" -c user.email="41898282+github-actions[bot]@users.noreply.github.com" \
    commit -m "$message"
git push origin HEAD:main
