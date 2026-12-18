#!/usr/bin/env bash
# Exercise the release lifecycle against local remotes, without GitHub credentials.
set -euo pipefail
scripts=$(cd "$(dirname "$0")/../scripts" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
export PATH="$tmp:$PATH" GITHUB_REPOSITORY=anwarulislam/tailremote GITHUB_REF=refs/heads/main
git init -q --bare fork
git init -q --bare upstream
git init -q -b main work
cd work
git config user.name test
git config user.email test@example.invalid
git config "url.file://$tmp/upstream.insteadOf" https://github.com/LewisOrton/tailremote.git
git remote add origin "$tmp/fork"
git commit -qm base --allow-empty
git tag v2.2.0
git checkout -qb newer
git commit -qm upstream --allow-empty
git tag v2.3.0
git push -q "$tmp/upstream" --tags
git checkout -q main
git commit -qm fork --allow-empty
git push -q origin main
cat > "$tmp/gh" <<'MOCK'
#!/usr/bin/env bash
set -eu
case "$1 $2" in
  "api --paginate") printf '%s\n' v2.2.0 v2.3.0 ;;
  "api repos/LewisOrton/tailremote/releases/latest") echo v2.3.0 ;;
  "api repos/LewisOrton/tailremote/releases/tags/v2.2.0") echo 'TailRemote v2.2.0' ;;
  "pr list") if test -f pr; then echo pr; fi ;;
  "pr create") [[ "$*" == *"--head upstream/v2.3.0 --base main"* ]]; echo opened >> pr ;;
  "release view") cat release ;;
  "release create"|"release edit") [[ "$*" == *"--title TailRemote v2.2.0"* ]]; cp release-notes.txt release; echo "$2" >> log ;;
  "release upload") [[ "$*" == *--clobber* ]]; echo upload >> log ;;
  *) exit 2 ;;
esac
MOCK
chmod +x "$tmp/gh"
[[ $("$scripts/fork-upstream.sh" version) == v2.2.0 ]]
"$scripts/fork-upstream.sh" sync
"$scripts/fork-upstream.sh" sync
[[ $(cat pr) == opened && $(git rev-parse origin/upstream/v2.3.0) == $(git rev-parse v2.3.0) ]]
mkdir release-artifacts latest-aliases
for suffix in arm64.dmg arm64.zip arm64.tar.xz windows-x64.zip windows-x64-setup.exe; do
  echo artifact > "release-artifacts/TailRemote-2.2.0-$suffix"
done
echo artifact > release-artifacts/tailremote-2.2.0-1-x86_64.pkg.tar.zst
(cd release-artifacts && sha256sum * > SHA256SUMS.txt)
(cd latest-aliases && echo artifact > app && sha256sum app > app.sha256)
export GITHUB_SHA
GITHUB_SHA=$(git rev-parse HEAD)
"$scripts/publish-fork.sh" v2.2.0
git commit -qm rebuild --allow-empty
git push -q origin main
"$scripts/publish-fork.sh" v2.2.0
[[ $(cat log) == create ]]
GITHUB_SHA=$(git rev-parse HEAD)
"$scripts/publish-fork.sh" v2.2.0
[[ $(cat log) == $'create\nupload\nedit' && $(git --git-dir=../fork rev-parse v2.2.0) == "$GITHUB_SHA" ]]
git merge -q --no-edit origin/upstream/v2.3.0
[[ $("$scripts/fork-upstream.sh" version) == v2.3.0 ]]
"$scripts/fork-upstream.sh" sync
echo 'Fork release lifecycle passed'
