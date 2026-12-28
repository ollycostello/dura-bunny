#!/bin/bash
# Publishes a release: sets the version, builds and signs, commits and tags,
# then creates a GitHub release with dura-bunny.zip. The app's "Check for
# Updates" finds it from there.
#
#   ./release.sh 0.2.0 "What changed"
#
# Needs the GitHub CLI signed in (brew install gh && gh auth login), a clean
# working tree, and a public repo, so the app can download releases.
set -euo pipefail
cd "$(dirname "$0")"

NEW=${1:?usage: ./release.sh <version> ["release notes"]}
NOTES=${2:-"dura-bunny $NEW"}
[[ $NEW =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Use a version like 0.2.0"; exit 1; }
command -v gh >/dev/null || { echo "Needs the GitHub CLI: brew install gh && gh auth login"; exit 1; }
[ -z "$(git status --porcelain --untracked-files=no)" ] || { echo "Commit or stash your changes first."; exit 1; }
git rev-parse -q --verify "refs/tags/v$NEW" >/dev/null && { echo "v$NEW already exists."; exit 1; }

echo "$NEW" >VERSION
git diff --quiet -- VERSION || git commit -m "Release v$NEW" VERSION
bash build.sh
git tag "v$NEW"
git push
git push origin "v$NEW"
gh release create "v$NEW" build/dura-bunny.zip --title "v$NEW" --notes "$NOTES"
echo "Released v$NEW."
