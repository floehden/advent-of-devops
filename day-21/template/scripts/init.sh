#!/usr/bin/env bash
# Run once in a repository created from the template. Replaces the placeholders with the new
# repository's owner and name, sets the license year, removes the template notes from the
# README, and deletes itself. Review with `git diff`, then commit.
#
#   scripts/init.sh                # owner/name from the git remote "origin"
#   scripts/init.sh my-org/my-api  # or given
set -euo pipefail
cd "$(dirname "$0")/.."

fail() { echo "✗ $*" >&2; exit 1; }

slug=${1:-}
if [ -z "$slug" ]; then
  url=$(git remote get-url origin 2>/dev/null) || fail "no remote 'origin'; pass owner/name"
  slug=$(printf '%s' "$url" | sed -E 's#\.git$##; s#/$##; s#^.*[:/]([^/:]+/[^/]+)$#\1#')
fi

owner=${slug%%/*}
name=${slug#*/}
[[ $owner =~ ^[A-Za-z0-9-]+$ && $name =~ ^[A-Za-z0-9._-]+$ ]] ||
  fail "expected owner/name, got '$slug'"
[ "$name" != "project-template" ] || fail "this is the template itself; nothing to do"
package=$(printf '%s' "$name" | tr '[:upper:]' '[:lower:]')

placeholders='template[-]owner|project[-]template'
files=$(git grep -lE "$placeholders" -- . ':!scripts/init.sh' || true)
[ -n "$files" ] || fail "no placeholders found; already initialized?"

for f in $files; do
  OWNER=$owner NAME=$name PACKAGE=$package perl -pi -e '
    s{ghcr\.io/template-owner/project-template}{ghcr.io/\L$ENV{OWNER}/$ENV{NAME}\E}g;
    s{template-owner/project-template}{$ENV{OWNER}/$ENV{NAME}}g;
    s{template-owner}{$ENV{OWNER}}g;
    s{project-template}{$ENV{PACKAGE}}g;
  ' "$f"
done

YEAR=$(date +%Y) perl -pi -e 's/^Copyright \(c\) \d{4}/Copyright (c) $ENV{YEAR}/' LICENSE
perl -0pi -e 's/<!-- template:start -->.*?<!-- template:end -->\n*//s' README.md

rm -- "$0"

if left=$(git grep -nE "$placeholders" -- .); then
  fail "placeholders left:
$left"
fi

echo "✓ Initialized as $owner/$name (package $package). Changed:"
git status --short
echo "Review (git diff), adjust .github/CODEOWNERS for a team, then:"
echo "  git commit -am 'chore: initialize from template' && ./scripts/setup.sh"
