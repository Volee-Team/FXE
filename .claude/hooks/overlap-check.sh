#!/bin/bash
# overlap-check.sh: a PostToolUse hook on Edit, Write and MultiEdit.
#
# Warns Claude, once per file per session, when the file it just changed is
# also changed in a teammate's open pull request (the list session-start.sh
# cached from `gh pr list`). Exit 2 from a PostToolUse hook shows the message
# to Claude without undoing the edit: the edit may be right, but whoever
# merges second resolves a conflict, so it is worth a word with the other
# person first. Earned 2026-11-27 and 2026-12-05: questions numbered twice,
# shared docs conflicting on every merge.
input=$(cat)
cd "${CLAUDE_PROJECT_DIR:-.}" 2>/dev/null || exit 0
CACHE=.claude/.cache/open-pr-files.tsv
[ -s "$CACHE" ] || exit 0
ME=$(cat .claude/.cache/me 2>/dev/null)
file=$(printf '%s' "$input" | python3 -c 'import json,sys; print(json.load(sys.stdin).get("tool_input",{}).get("file_path",""))' 2>/dev/null)
[ -n "$file" ] || exit 0
rel=${file#"$PWD"/}
grep -qxF "$rel" .claude/.cache/overlap-warned 2>/dev/null && exit 0
hits=$(awk -F'\t' -v me="$ME" -v f="$rel" '$1!=me && $5==f {print $1" #"$2" \""$4"\" (branch "$3")"}' "$CACHE")
[ -n "$hits" ] || exit 0
echo "$rel" >> .claude/.cache/overlap-warned
{
  echo "overlap: $rel is also changed in a teammate's open PR:"
  printf '%s\n' "$hits" | sed 's/^/  - /'
  echo "Your edit stands. Keep it small, avoid renumbering or reordering shared lists, and tell Alex so John hears before both merge."
} >&2
exit 2
