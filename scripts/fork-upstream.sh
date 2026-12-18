#!/usr/bin/env bash
# Compare upstream tags in a separate namespace. The fork's own tags move on rebuilds.
set -euo pipefail
upstream=LewisOrton/tailremote
repo=${GITHUB_REPOSITORY:?}
[[ "$repo" == anwarulislam/tailremote && "$GITHUB_REF" == refs/heads/main ]]
git fetch -q --no-tags "https://github.com/$upstream.git" '+refs/tags/v*:refs/upstream/v*'

case "$1" in
  version)
    # A newer release awaiting review must not change the version on our binaries.
    tags=$(gh api --paginate "repos/$upstream/releases?per_page=100" \
      --jq '.[] | select(.draft == false and .prerelease == false) | .tag_name' | sort -Vr)
    for tag in $tags; do
      [[ "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || continue
      if git merge-base --is-ancestor "refs/upstream/$tag^{commit}" HEAD; then
        echo "$tag"
        exit 0
      fi
    done
    echo "No stable upstream release found in the history of main" >&2
    exit 1
    ;;
  sync)
    tag=$(gh api "repos/$upstream/releases/latest" --jq .tag_name)
    [[ "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]
    sha=$(git rev-parse --verify "refs/upstream/$tag^{commit}")
    if git merge-base --is-ancestor "$sha" HEAD; then
      echo "$tag is already included in main."
      exit 0
    fi
    branch="upstream/$tag"
    # Respect closed PRs and never replace a reviewer's conflict resolution.
    existing=$(gh pr list --repo "$repo" --head "$branch" --base main --state all --json url --jq '.[].url')
    if [[ -n "$existing" ]]; then
      echo "$existing"
      exit 0
    fi
    ref=$(git ls-remote --heads origin "refs/heads/$branch")
    if [[ -z "$ref" ]]; then
      git push origin "$sha:refs/heads/$branch"
    elif [[ "${ref%%[[:space:]]*}" != "$sha" ]]; then
      echo "Unexpected commit on $branch. Inspect it before creating the PR." >&2
      exit 1
    fi
    gh pr create --repo "$repo" --head "$branch" --base main \
      --title "Review upstream TailRemote $tag" \
      --body "Upstream [release notes](https://github.com/$upstream/releases/tag/$tag) · [source](https://github.com/$upstream/commit/$sha)

Review the diff, including workflows, and resolve any conflicts with the fork. Use **Create a merge commit** to preserve the upstream tag in the history of main. Merging rebuilds and publishes the fork for $tag."
    ;;
  *) exit 2 ;;
esac
