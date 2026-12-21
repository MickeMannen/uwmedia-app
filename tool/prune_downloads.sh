#!/bin/bash
# Removes the downloads of old releases on GitHub (owner, 2026-12-21): the
# active series, the highest version there is (0.3), keeps those of its 5
# newest releases, every older series (0.2, 0.1) those of its newest one.
# Only the files go: the release pages, their notes and the tags stay.
#
# Never touched: a release whose tag is not v<number>.<number>.<number>
# (the "deps-*" ones, whose tools every build fetches), a draft, the
# release marked Latest (README and website link to it) and the tag given
# with --keep. A release with no files does not count as one of the 5.
#
#   tool/prune_downloads.sh                  says what would go, removes nothing
#   tool/prune_downloads.sh --delete         removes it (the Release Build does)
#   tool/prune_downloads.sh --keep v0.2.3    leaves this one alone as well
#   tool/prune_downloads.sh --plan <latest>  the choice only: reads GitHub's list
#                                            of releases on stdin (for the test)
#
# Needs jq, and gh signed in (or GH_TOKEN). GITHUB_REPOSITORY names the repo.
set -euo pipefail

ACTIVE=5
OLDER=1
REPO="${GITHUB_REPOSITORY:-MickeMannen/uwmedia-app}"
delete=false
plan=false
keep=''
latest=''
while [ $# -gt 0 ]; do
  case "$1" in
    --delete) delete=true; shift ;;
    --keep) keep="$2"; shift 2 ;;
    --plan) plan=true; latest="$2"; shift 2 ;;
    *) echo "Unknown option: $1" >&2; exit 2 ;;
  esac
done

# One line per file to remove: the tag, the file's id, its name.
choose() {
  jq -r --arg latest "$latest" --arg keep "$keep" \
    --argjson active "$ACTIVE" --argjson older "$OLDER" '
    [.[]
     | select(.draft | not)
     | select(.tag_name | test("^v[0-9]+\\.[0-9]+\\.[0-9]+$"))
     | select(.assets | length > 0)
     | . + {version: (.tag_name[1:] | split(".") | map(tonumber))}]
    | group_by(.version[0:2]) | reverse
    | to_entries[]
    | (if .key == 0 then $active else $older end) as $count
    | (.value | sort_by(.version) | reverse)[$count:][]
    | select(.tag_name != $latest and .tag_name != $keep)
    | .tag_name as $tag
    | .assets[] | "\($tag)\t\(.id)\t\(.name)"'
}

if $plan; then
  choose
  exit 0
fi

# Without the Latest release's name nothing is removed (set -e).
latest=$(gh api "repos/$REPO/releases/latest" --jq .tag_name)
releases=$(gh api --paginate "repos/$REPO/releases?per_page=100" | jq -s add)
old=$(choose <<<"$releases")
if [ -z "$old" ]; then
  echo "No old downloads to remove."
  exit 0
fi
while IFS=$'\t' read -r tag id name; do
  if $delete; then
    gh api -X DELETE "repos/$REPO/releases/assets/$id" </dev/null
    echo "Removed $tag: $name"
  else
    echo "Would remove $tag: $name"
  fi
done <<<"$old"
