#!/usr/bin/env bash
set -euo pipefail
[[ "$GITHUB_REPOSITORY" == anwarulislam/tailremote && "$GITHUB_REF" == refs/heads/main ]]
export GH_REPO=$GITHUB_REPOSITORY
tag=$1
[[ "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]
v=${tag#v}
title=$(gh api "repos/LewisOrton/tailremote/releases/tags/$tag" --jq '.name // .tag_name')
for suffix in arm64.dmg arm64.zip arm64.tar.xz windows-x64.zip windows-x64-setup.exe; do
  test -s "release-artifacts/TailRemote-$v-$suffix"
done
test -s "release-artifacts/tailremote-$v-1-x86_64.pkg.tar.zst"
(cd release-artifacts && sha256sum -c SHA256SUMS.txt)
(cd latest-aliases && sha256sum -c -- *.sha256)

# Only the head of main can publish. Build jobs may finish out of order.
head=$(git ls-remote origin refs/heads/main)
if [[ "${head%%[[:space:]]*}" != "$GITHUB_SHA" ]]; then
  echo "Skipping superseded build $GITHUB_SHA"
  exit 0
fi

cat > release-notes.txt <<NOTES
**Unofficial build of the anwarulislam/tailremote fork.** Includes the phone cursor magnifier and opt-in macOS shortcut forwarding.

Built from [$GITHUB_SHA](https://github.com/$GITHUB_REPOSITORY/commit/$GITHUB_SHA) with [upstream $tag](https://github.com/LewisOrton/tailremote/releases/tag/$tag). The macOS app is ad hoc signed without notarization. Windows builds are unsigned. These packages use the upstream version number and are refreshed on pushes to main. See SHA256SUMS.txt for the current build.
NOTES

# Only advance a published tag belonging to this workflow, and only fast-forward.
ref="refs/tags/$tag"
old=$(git ls-remote origin "$ref")
old=${old%%[[:space:]]*}
exists=false
if body=$(gh release view "$tag" --json body --jq .body 2>/dev/null); then
  [[ "$body" == *"Unofficial build of the anwarulislam/tailremote fork."* ]] || {
    echo "Refusing to replace a release created outside the fork workflow" >&2
    exit 1
  }
  exists=true
fi
if [[ -n "$old" && "$old" != "$GITHUB_SHA" ]]; then
  [[ "$exists" == true ]]
  git merge-base --is-ancestor "$old" "$GITHUB_SHA"
fi
if [[ "$old" != "$GITHUB_SHA" ]]; then
  git push --force-with-lease="$ref:$old" origin "$GITHUB_SHA:$ref"
fi
if [[ "$exists" == true ]]; then
  gh release upload "$tag" release-artifacts/* latest-aliases/* --clobber
  gh release edit "$tag" --title "$title" --notes-file release-notes.txt --draft=false --latest
else
  gh release create "$tag" release-artifacts/* latest-aliases/* --verify-tag \
    --title "$title" --notes-file release-notes.txt --latest
fi
