#!/bin/bash
# The version of a development build (spec §10.274), printed:
# "0.4.0-dev.58 (1ca5f5e)", or "..., changed)" with changes not committed.
# See tool/dev_build.sh.
set -euo pipefail
cd "$(dirname "$0")/.."

branch=$(git rev-parse --abbrev-ref HEAD)
current=$(sed -n 's/^version: *\([0-9]*\)\.\([0-9]*\)\.\([0-9]*\).*/\1 \2 \3/p' pubspec.yaml)
read -r pmajor pminor ppatch <<<"$current"

if [[ $branch =~ ^v([0-9]+)\.([0-9]+)$ ]]; then
  major=${BASH_REMATCH[1]}
  minor=${BASH_REMATCH[2]}
  before="v$major.$((minor - 1))"
  # A checkout of one branch (Gitea's build) has the branch before only
  # as its remote's.
  if ! git rev-parse -q --verify "$before" >/dev/null; then
    for remote in $(git remote); do
      if git rev-parse -q --verify "$remote/$before" >/dev/null; then
        before="$remote/$before"
        break
      fi
    done
  fi
  if [ "$minor" -gt 0 ] && git rev-parse -q --verify "$before" >/dev/null; then
    count=$(git rev-list --count "$(git merge-base HEAD "$before")"..HEAD)
  else
    count=$(git rev-list --count HEAD)
  fi
  if [ "$major.$minor" = "$pmajor.$pminor" ]; then
    next="$major.$minor.$((ppatch + 1))"
  else
    next="$major.$minor.0"
  fi
else
  # Another branch: the next patch after pubspec's, every commit counted.
  count=$(git rev-list --count HEAD)
  next="$pmajor.$pminor.$((ppatch + 1))"
fi

commit=$(git rev-parse --short=7 HEAD)
if git diff --quiet HEAD -- . ':!test_data' 2>/dev/null; then
  echo "$next-dev.$count ($commit)"
else
  echo "$next-dev.$count ($commit, changed)"
fi
