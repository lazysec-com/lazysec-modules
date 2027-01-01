#!/bin/bash
# Publishes all modules as one signed package, for servers that have lazysec already: ./release.sh 1.1.0 [--urgent]
# Needs the repository lazysec next to this one, and the signing key. If it stops halfway, run the same command again.
set -euo pipefail
cd "$(dirname "$0")"; repo=lazysec-com/lazysec-modules; key=${LAZYSEC_KEY_FILE:-$HOME/.config/lazysec/release-key}; main=${LAZYSEC_MAIN:-../lazysec}
fail() { echo "STOP: $*" >&2; exit 1; }
yes() { local a; read -r -p "$1 [y/N] " a; [ "$a" = y ] || [ "$a" = yes ]; }
version=${1:-}; urgent=no; case "${2:-}" in '') ;; --urgent) urgent=yes;; *) fail "Unknown option $2";; esac
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "Which version? For example: ./release.sh 1.1.0"
tag="v$version"; signers="$main/install/release-signers"
[ -f "$key" ] && [ -s "$signers" ] || fail "There is no signing key. It is made in the repository lazysec: ./release.sh key"
grep -q "^version = \"$version\"$" package/package.toml || fail "package/package.toml has another version."
[ "$(gh api "repos/$repo" --jq .permissions.push 2>/dev/null)" = true ] || fail "Your GitHub account cannot publish to $repo. Log in with one that can: gh auth login"
[ "$(git branch --show-current)" = main ] && [ -z "$(git status --porcelain)" ] || fail "Commit everything first, on the branch main."
git fetch -q --tags origin; commit=$(git rev-parse HEAD)
[ "$commit" = "$(git rev-parse origin/main)" ] || fail "Push first: GitHub does not have the same commits."
[ "$(gh run list -R $repo --workflow check.yml --commit "$commit" --json conclusion --jq '.[0].conclusion')" = success ] || fail "The checks on GitHub are not green for this commit."
case "$(gh release view "$tag" -R $repo --json isDraft --jq .isDraft 2>/dev/null || true)" in false) fail "$version is published already.";; true) gh release delete "$tag" -R $repo --yes;; esac

here=$PWD; cd "$main"; . ./find-bun.sh; find_bun || fail "Bun 1.5 or newer is missing."; cd "$here"
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
# Exactly what is in this commit, not what lies in the folder.
git archive --prefix=lazysec-modules/ "$commit" $(git ls-files '*/module.toml' '*/rules.toml' '*/samples.toml' package/package.toml) | gzip -n >"$work/lazysec-modules.tar.gz"
mkdir "$work/test"; tar -C "$work/test" -xzf "$work/lazysec-modules.tar.gz"; (cd "$main"; bun packages/worker/src/main.ts test "$work/test/lazysec-modules") || fail "The modules have problems."
echo "New in $version:"; last=$(git describe --tags --abbrev=0 2>/dev/null || true); git log --format='  %s' ${last:+"$last"..}HEAD | head -30
( printf 'lazysec-modules 1\nversion %s\ndate %s\nurgent %s\n' "$version" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$urgent"; cd "$work"; shasum -a 256 lazysec-modules.tar.gz ) >"$work/modules.txt"
echo; cat "$work/modules.txt"; echo
yes "Sign and publish this? Servers will use it $([ $urgent = yes ] && echo 'at once' || echo 'after a day')." || { echo "Nothing was published."; exit 1; }
ssh-keygen -q -Y sign -f "$key" -n lazysec-modules "$work/modules.txt"
ssh-keygen -Y verify -f "$signers" -I lazysec -n lazysec-modules -s "$work/modules.txt.sig" <"$work/modules.txt" >/dev/null || fail "This key is not allowed to sign modules in $signers."
gh release create "$tag" -R $repo --draft --target "$commit" --title "$version" --generate-notes "$work/lazysec-modules.tar.gz" "$work/modules.txt" "$work/modules.txt.sig" >/dev/null
gh release edit "$tag" -R $repo --draft=false --latest >/dev/null
echo "Published modules $version: https://github.com/$repo/releases/tag/$tag"
