#!/bin/bash
# overlap-check.sh: a PostToolUse hook on Edit, Write, MultiEdit, and on Bash
# for `git commit` (a file changed by a shell command is first seen there). It
# keeps two people's Claudes from building the same thing, or over each other.
#
#   1. Once per file: the file just changed is also changed in a teammate's
#      open pull request. Earned 2026-11-27 and 2026-12-05: questions numbered
#      twice, shared docs conflicting on every merge.
#   2. Once per branch: nobody else can see this work, because the branch has
#      no open pull request and no open issue names it. Earned 2026-12-27
#      (John: "push to some doc before you start working saying what ur working
#      on"): one branch had been unseen from 2026-11-16 to 12-21.
#
# Exit 2 from a PostToolUse hook shows the message to Claude without undoing
# the edit. The list is read from GitHub again when it is half an hour old: a
# chat lives for days, and session-start.sh reads it only at the start.
input=$(cat)
HOOKS=$(cd "$(dirname "$0")" && pwd)
cd "${CLAUDE_PROJECT_DIR:-.}" 2>/dev/null || exit 0
C=.claude/.cache
common() { git -C "$1" rev-parse --path-format=absolute --git-common-dir 2>/dev/null; }
file=$(printf '%s' "$input" | python3 "$HOOKS/hook_text.py" input file_path 2>/dev/null)
if [ -n "$file" ]; then
  dir=$(dirname "$file")
else
  case "$input" in *"git "*commit*) ;; *) exit 0;; esac
  bare=$(printf '%s' "$input" | python3 "$HOOKS/shell_text.py" bare 2>/dev/null)
  printf '%s' "$bare" | grep -qE '(^|&&|\|\||;|\|)[[:space:]]*git( -C [^ ]+)? commit' || exit 0
  dir=$(printf '%s' "$input" | python3 "$HOOKS/shell_text.py" folder 'git commit' 2>/dev/null)
  [ -n "$dir" ] || dir=.
fi
ours=$(common .); [ -n "$ours" ] && [ "$(common "$dir")" = "$ours" ] || exit 0
# Paths inside the file's own checkout. Cutting off $PWD left
# .claude/worktrees/<name>/ in front, so nothing in a worktree ever matched.
if [ -n "$file" ]; then
  rels=$(git -C "$dir" rev-parse --show-prefix 2>/dev/null)$(basename "$file")
else
  rels=$(git -C "$dir" show --name-only --format= HEAD 2>/dev/null)
fi
branch=$(git -C "$dir" symbolic-ref --quiet --short HEAD 2>/dev/null)

mkdir -p "$C"
if [ -z "$(find "$C/open-pr-files.tsv" -mmin -30 2>/dev/null)" ] || [ ! -f "$C/claims.tsv" ]; then
  limit() { perl -e '$t = shift; $p = fork; if (!$p) { setpgrp(0, 0); exec @ARGV or exit 127 }
    $SIG{ALRM} = sub { kill -9, $p; exit 124 }; alarm $t; waitpid $p, 0; exit($? >> 8)' "$@"; }
  N=$(mktemp -d); trap 'rm -rf "$N"' EXIT
  limit 8 gh pr list --state open --limit 30 --json number,title,author,headRefName,files \
    -q '.[] | . as $p | .files[] | [$p.author.login, ($p.number|tostring), $p.headRefName, $p.title, .path] | @tsv' \
    > "$N/prs" 2>/dev/null && cp "$N/prs" "$C/open-pr-files.tsv" &
  limit 8 gh issue list --state open --limit 50 --json number,title,body,assignees \
    -q '.[] | select(.assignees|length>0) | [([.assignees[].login]|join(",")), (.number|tostring), .title, (.body // "")] | @tsv' \
    > "$N/claims" 2>/dev/null && cp "$N/claims" "$C/claims.tsv" &
  [ -s "$C/me" ] || { limit 8 gh api user --jq .login > "$N/me" 2>/dev/null && cp "$N/me" "$C/me"; } &
  wait
fi
ME=$(cat "$C/me" 2>/dev/null)
# Not read (offline, no gh): say nothing rather than guess.
[ -n "$ME" ] && [ -f "$C/open-pr-files.tsv" ] || exit 0
said=""

hits=""
while IFS= read -r rel; do
  [ -n "$rel" ] && ! grep -qxF "$rel" "$C/overlap-warned" 2>/dev/null || continue
  hit=$(awk -F'\t' -v me="$ME" -v f="$rel" '$1!=me && $5==f {print "  - "f": "$1" #"$2" \""$4"\" (branch "$3")"}' "$C/open-pr-files.tsv")
  [ -n "$hit" ] || continue
  echo "$rel" >> "$C/overlap-warned"
  hits="$hits$hit
"
done <<< "$rels"
[ -z "$hits" ] || said="overlap: also changed in a teammate's open PR:
${hits}Your edit stands. Keep it small, avoid renumbering or reordering shared lists, and tell your person so the other one hears before both merge."

if [ -n "$branch" ] && [ "$branch" != main ] && [ -f "$C/claims.tsv" ] \
   && ! grep -qxF "$branch" "$C/unseen-warned" 2>/dev/null \
   && ! awk -F'\t' -v b="$branch" '$3==b {found=1} END {exit !found}' "$C/open-pr-files.tsv" \
   && ! awk -v b="$branch" '{gsub(/\\[nrt]/, " "); n=split($0, w, /[^A-Za-z0-9._\/-]+/); for (i=1;i<=n;i++) {sub(/\.+$/, "", w[i]); if (w[i]==b) found=1}} END {exit !found}' "$C/claims.tsv"; then
  echo "$branch" >> "$C/unseen-warned"
  others=$(awk -F'\t' -v me="$ME" '$1!=me {print "  - "$1" #"$2" "$3}' "$C/claims.tsv")
  [ -z "$said" ] || said="$said
"
  said="${said}unseen: nobody else can tell that branch $branch is being worked on: it has no open PR and no open issue names it. Before going on, do one of these:
  - gh issue create --assignee @me --title \"Working on: <what, in plain words>\" --body \"Branch: $branch\" (public repo: no names, nothing private; the PR says Closes #N)
  - push it and open a draft PR
${others:+Others are on:
$others
}"
  # What was just said may be acted on now: read the claims again next time.
  rm -f "$C/claims.tsv"
fi

[ -n "$said" ] || exit 0
printf '%s\n' "$said" >&2
exit 2
