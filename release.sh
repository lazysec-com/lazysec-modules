#!/bin/bash
# Publishes all modules as one signed package, for servers that have lazysec already.
#   ./release.sh            proposes the next version from the commits, and publishes it if you accept
#   ./release.sh 1.3.0      publishes this version
#   ./release.sh --urgent   servers do not wait a day before they use it; also after a version
# Needs the repository lazysec next to this one, and the signing key. If it stops halfway, run the same command again.
set -euo pipefail
cd "$(dirname "$0")"; repo=lazysec-com/lazysec-modules; key=${LAZYSEC_KEY_FILE:-$HOME/.config/lazysec/release-key}; main=${LAZYSEC_MAIN:-../lazysec}
fail() { echo "STOP: $*" >&2; exit 1; }
yes() { local a; read -r -p "$1 [y/N] " a; [ "$a" = y ] || [ "$a" = yes ]; }
[ -f "$main/next-version.sh" ] || fail "The repository lazysec must be next to this one."
. "$main/next-version.sh"; version=; urgent=no; signers="$main/install/release-signers"
for a in "$@"; do case "$a" in --urgent) urgent=yes;; -*) fail "Unknown option $a";; *) [ -z "$version" ] && is_version "$a" || fail "$a is not a version, such as 1.3.0"; version=$a;; esac; done
[ -f "$key" ] && [ -s "$signers" ] || fail "There is no signing key. It is made in the repository lazysec: ./release.sh key"
[ "$(gh api "repos/$repo" --jq .permissions.push 2>/dev/null)" = true ] || fail "Your GitHub account cannot publish to $repo. Log in with one that can: gh auth login"
[ "$(git branch --show-current)" = main ] && [ -z "$(git status --porcelain)" ] || fail "Commit everything first, on the branch main."
git fetch -q --tags origin
git merge-base --is-ancestor origin/main HEAD || fail "GitHub has commits that are not here: git pull"
# Counted from the commit that set the version: it may have gone to servers with a worker, without a release here.
has=$(sed -n 's/^version = "\([0-9.]*\)"$/\1/p' package/package.toml); is_version "$has" || fail "package/package.toml has no version."
set_in=$(git log -1 --format=%H -G'^version = ' -- package/package.toml)
count_up "$has" "$set_in..HEAD" '*.toml' ':!package'
if [ "$next" = "$has" ]; then
  echo "  no changes in the modules"
  [ "$(gh release view "v$has" -R $repo --json isDraft --jq .isDraft 2>/dev/null || true)" != false ] || fail "$has is published already, and there is nothing new since."
fi
echo; echo "Then: save it in package/package.toml if it is new, push to main, and let GitHub check it. Nothing is published before you sign it."
if [ -z "$version" ]; then choose "$has" || { echo "Nothing was changed."; exit 1; }
else [ "$version" = "$next" ] || newer "$version" "$has" || fail "$version must be newer than $has."; yes "Do this for $version?" || { echo "Nothing was changed."; exit 1; }; fi
tag="v$version"
if [ "$has" != "$version" ]; then
  NOW=$version perl -pi -e 's/^version = ".*"$/version = "$ENV{NOW}"/' package/package.toml
  git commit -qm "chore: release $version" -- package/package.toml
fi
commit=$(git rev-parse HEAD)
[ "$commit" = "$(git rev-parse origin/main)" ] || git push -q origin HEAD:main || fail "It could not be pushed. Run the same command again."
checked $repo "$commit" || exit 1
case "$(gh release view "$tag" -R $repo --json isDraft --jq .isDraft 2>/dev/null || true)" in false) fail "$version is published already.";; true) gh release delete "$tag" -R $repo --yes;; esac

here=$PWD; cd "$main"; . ./find-bun.sh; find_bun || fail "Bun 1.5 or newer is missing."; cd "$here"
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
# Exactly what is in this commit, not what lies in the folder.
git archive --prefix=lazysec-modules/ "$commit" $(git ls-files '*/module.toml' '*/rules.toml' '*/samples.toml' package/package.toml) | gzip -n >"$work/lazysec-modules.tar.gz"
mkdir "$work/test"; tar -C "$work/test" -xzf "$work/lazysec-modules.tar.gz"; (cd "$main"; bun packages/worker/src/main.ts test "$work/test/lazysec-modules") || fail "The modules have problems."
( printf 'lazysec-modules 1\nversion %s\ndate %s\nurgent %s\n' "$version" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$urgent"; cd "$work"; shasum -a 256 lazysec-modules.tar.gz ) >"$work/modules.txt"
echo; cat "$work/modules.txt"; echo
yes "Sign and publish this? Servers will use it $([ $urgent = yes ] && echo 'at once' || echo 'after a day')." || { echo "Nothing was published."; exit 1; }
ssh-keygen -q -Y sign -f "$key" -n lazysec-modules "$work/modules.txt"
ssh-keygen -Y verify -f "$signers" -I lazysec -n lazysec-modules -s "$work/modules.txt.sig" <"$work/modules.txt" >/dev/null || fail "This key is not allowed to sign modules in $signers."
gh release create "$tag" -R $repo --draft --target "$commit" --title "$version" --generate-notes "$work/lazysec-modules.tar.gz" "$work/modules.txt" "$work/modules.txt.sig" >/dev/null
gh release edit "$tag" -R $repo --draft=false --latest >/dev/null
echo "Published modules $version: https://github.com/$repo/releases/tag/$tag"
