#!/bin/sh
# Claude Code PostToolUse hook (.claude/settings.json): after Claude edits
# or writes a test checklist (docs/test_checklists/), a copy goes to the
# owner's OneDrive (owner, 2026-11-30), where the owner reads and fills it
# in on any device. Does nothing for other files, or on a machine without
# that folder. With no argument, copies every checklist.
dest="$HOME/Library/CloudStorage/OneDrive-Personal/test_data/check_lists"
[ -d "$HOME/Library/CloudStorage/OneDrive-Personal" ] || exit 0
repo=$(cd "$(dirname "$0")/.." && pwd)

copy() {
  mkdir -p "$dest" 2>/dev/null && cp -p "$1" "$dest/" 2>/dev/null && return 0
  echo "checklist_copy_hook: could not copy $(basename "$1") to $dest" \
    "(macOS may need to allow this app access to OneDrive)" >&2
  return 1
}

if [ "$1" = "--all" ]; then
  status=0
  for f in "$repo"/docs/test_checklists/*; do
    [ -f "$f" ] && { copy "$f" || status=1; }
  done
  exit $status
fi

f=$(jq -r '.tool_input.file_path // empty' 2>/dev/null)
case "$f" in
  */docs/test_checklists/*)
    [ -f "$f" ] && { copy "$f" || exit 1; }
    ;;
esac
exit 0
