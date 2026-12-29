#!/usr/bin/env bash
# Puts the committed state and the packages in dist/ on GitHub: one commit on top of what is there, and a release that installers find.
# usage: scripts/publish.sh <notes.md> [--push]      Without --push it only prepares and checks (build/publish). Only when the user asks for it.
# Our own history stays here: it names a private mail address. Left out as well: re/ (notes and tools about the game's files) and
# tests/fixtures (made from the game and from real saves).
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"; NOTES="$(realpath "${1:?notes for the release}")"; ROOT="$PWD"
REPO=PreDawnHydra/satellite; O=build/publish
VERSION="$(sed -n 's/^S\.MOD_VERSION = "\(.*\)"/\1/p' src/lua/VotVMP/Scripts/session.lua)"
FILES=(dist/VotVMP-"$VERSION"-windows.exe dist/VotVMP-"$VERSION"-linux.tar.gz dist/update.txt)
[ -z "$(git status --porcelain)" ] || { echo "commit first" >&2; exit 1; }
(cd dist; awk -F'\t' '$1=="windows"||$1=="linux"{print $3"  "$2}' update.txt | sha256sum -c --quiet); grep -qP "^version\t$VERSION$" dist/update.txt
diff -r src/lua/VotVMP/Scripts build/package/payload/mod/Scripts >/dev/null || { echo "dist/ is older than the source: scripts/package.sh" >&2; exit 1; }
rm -rf "$O"; git clone -q "https://github.com/$REPO.git" "$O"
git -C "$O" rm -rq --ignore-unmatch .
git archive HEAD -- . ':!re' ':!tests/fixtures' | tar -x -C "$O"
cd "$O"; git add -A
# nothing of the game's, nothing private
bad="$(git ls-files | grep -iE '\.(pak|sav|uasset|uexp|ucas|utoc|dll|exe|bin|dmp|log)$|^(Game_Files|backups|tools|build|dist)/' || true)"
bad+="$(git grep --cached -nIE '/home/[a-z]|/mnt/[A-Z]|[A-Za-z0-9._]+@(gmail|outlook|hotmail|proton)|gh[pousr]_[A-Za-z0-9]{20}|sk-ant-' -- . ':!third_party' ':!scripts/publish.sh' | grep -v '/home/x/' || true)"
[ -z "$bad" ] || { echo "does not belong on GitHub:"; echo "$bad"; exit 1; } >&2
git config user.name PreDawnHydra; git config user.email 83977114+PreDawnHydra@users.noreply.github.com
if ! git diff --cached --quiet; then git commit -q -m "Version $VERSION${TRAILER:+

$TRAILER}"; fi
git log --format='%h %an <%ae> %s' -3; git show --stat --format= HEAD | tail -1; git ls-files | cut -d/ -f1-2 | sort | uniq -c
[ "${2:-}" = --push ] || { echo "prepared in $O, nothing pushed"; exit 0; }
git push -q origin HEAD:main; cd "$ROOT"
gh release create "v$VERSION" -R "$REPO" --target main --title "Version $VERSION" --notes-file "$NOTES" "${FILES[@]}"
