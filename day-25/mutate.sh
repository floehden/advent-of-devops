#!/usr/bin/env bash
# Day 25: break the repository in one way at a time and check that verify.py notices.
#
# Each mutation runs on a throwaway copy of the repository (the files git would commit, nothing
# ignored), so nothing here touches the working tree. A mutation passes when verify.py fails, and
# fails exactly the check that guards against it.
#
# Usage: ./mutate.sh [name ...]   (default: all)
# About 15 seconds.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT=$PWD
VERIFY="python3 -I $ROOT/day-25/verify.py"

if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then G=$'\033[32m' R=$'\033[31m' N=$'\033[0m'; else G='' R='' N=''; fi
NEWEST=$(git ls-files --cached --others --exclude-standard 'blog/*.md' | sort | tail -1)

# name | the check that must fail (a pattern) | what it does
MUTATIONS=(
  "broken-link|relative links point to files in git|delete day-13/REMEDIATION.md, which day-13/README.md links to"
  "ignored-target|relative links point to files in git|link to a file that exists but is ignored by git (it would 404 on GitHub)"
  "broken-anchor|#anchors match a heading|rename the heading Day 13's [Experiments](#experiments) points to"
  "stale-repo-url|full links into this repository|link the newest post to a day folder that doesn't exist on main"
  "missing-section|core sections|remove '## Key concepts' from day-08/README.md"
  "placeholder|no template placeholders|add the page's '[link to your article]' to the root README"
  "not-done|every day is ✅ done|set Day 10 back to 🚧"
  "stale-trigger|trigger path and working-directory|point the Day 24 workflow's paths filter at a renamed folder"
  "no-ai-note|written with AI assistance|remove the AI note from part 1 of the blog"
  "relative-in-post|uses only full URLs|add a relative link to the newest post (it would break on Medium)"
)

mutate() {
  case $1 in
    broken-link) rm day-13/REMEDIATION.md ;;
    ignored-target)
      mkdir -p day-24/.state && echo x >day-24/.state/notes.txt
      printf '\nSee [my notes](.state/notes.txt).\n' >>day-24/README.md ;;
    broken-anchor) sed -i.bak 's/^### Experiments$/### Experiments and measurements/' day-13/README.md ;;
    stale-repo-url) sed -i.bak 's#advent-of-devops/tree/main/day-21)#advent-of-devops/tree/main/day-21-template)#' "$NEWEST" ;;
    missing-section) sed -i.bak '/^## Key concepts/d' day-08/README.md ;;
    placeholder) printf '\nRead my journey: [link to your article]\n' >>README.md ;;
    not-done) sed -i.bak 's#^\(| 10 |.*\)✅ |$#\1🚧 |#' README.md ;;
    stale-trigger) sed -i.bak 's#"day-24/\*\*"#"day-24-harden/**"#' .github/workflows/day-24-harden-config.yml ;;
    no-ai-note) sed -i.bak '/written with AI assistance/d' blog/2026-12-07-advent-of-devops-first-quarter.md ;;
    relative-in-post) printf '\nThe code is in [day-24](../day-24/).\n' >>"$NEWEST" ;;
  esac
  find . -name '*.bak' -delete  # sed -i.bak works on macOS and Linux alike; this is a copy
}

copy() {
  local dst=$1
  git ls-files -z --cached --others --exclude-standard | rsync -a --from0 --files-from=- --ignore-missing-args . "$dst/"
  git -C "$dst" init -q
}

# The tree git would commit: a mutation that leaves it unchanged tests nothing.
tree() { git -C "$1" add -A && git -C "$1" write-tree; }

echo "Baseline"
if ! out=$($VERIFY 2>&1); then
  echo "$out" | grep -E "FAIL|^ {7}" >&2
  echo "${R}verify.py fails without a mutation; fix that first.${N}" >&2
  exit 1
fi
echo "  ${G}PASS${N} verify.py passes on the unchanged repository"

want=("$@")
failed=0 ran=0
echo "Mutations (each must fail exactly its check)"
for m in "${MUTATIONS[@]}"; do
  IFS='|' read -r name pattern what <<<"$m"
  if [ ${#want[@]} -gt 0 ] && [[ " ${want[*]} " != *" $name "* ]]; then continue; fi
  ran=$((ran + 1))
  tmp=$(mktemp -d)
  copy "$tmp"
  before=$(tree "$tmp")
  (cd "$tmp" && mutate "$name")
  if [ "$(tree "$tmp")" = "$before" ]; then
    rm -rf "$tmp"
    failed=$((failed + 1))
    echo "  ${R}FAIL${N} $name: the mutation changed nothing (a pattern that no longer matches?)"
    continue
  fi
  rc=0; out=$($VERIFY --root "$tmp" 2>&1) || rc=$?
  rm -rf "$tmp"
  fails=$(grep -E '^ +(\x1b\[[0-9;]*m)?FAIL' <<<"$out" | sed -E 's/\x1b\[[0-9;]*m//g; s/^ +FAIL //' || true)
  if [ "$rc" -eq 1 ] && [ "$(wc -l <<<"$fails")" -eq 1 ] && grep -qF -- "$pattern" <<<"$fails"; then
    echo "  ${G}PASS${N} $name: $what"
    echo "       -> FAIL $fails"
  else
    failed=$((failed + 1))
    echo "  ${R}FAIL${N} $name: $what"
    echo "       expected exactly one failed check matching '$pattern', got exit $rc and:"
    # shellcheck disable=SC2001  # a multi-line indent, not a substitution
    sed 's/^/       /' <<<"${fails:-(none)}"
  fi
done

echo
if [ "$failed" -gt 0 ]; then
  echo "${R}$failed of $ran mutations not caught.${N}"
  exit 1
fi
echo "${G}All $ran mutations caught.${N}"
