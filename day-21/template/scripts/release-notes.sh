#!/usr/bin/env bash
# Prints the CHANGELOG.md section of a version: the release notes. Fails if there is none.
#
#   scripts/release-notes.sh 1.2.0 [CHANGELOG.md]
set -euo pipefail
version=${1:?usage: release-notes.sh VERSION [CHANGELOG]}
file=${2:-CHANGELOG.md}

# From "## [VERSION]" to the next "## [" heading or the link references ("[1.2.0]: https://…").
notes=$(awk -v v="$version" '
  /^## \[/ { found = index($0, "[" v "]") > 0; next }
  /^\[[^]]+\]: / { found = 0 }
  found' "$file" | sed -e '/./,$!d')

[ -n "$notes" ] || { echo "no section [$version] in $file" >&2; exit 1; }
printf '%s\n' "$notes"
