#!/usr/bin/env bash
# Breaks the template on purpose; verify.sh must then fail. ./mutate.sh restore undoes it.
#
#   ./mutate.sh no-gitleaks       the hooks without gitleaks, as on the page (detect-private-key
#                                 only): a GitHub token gets committed
#   ./mutate.sh no-coverage-gate  npm test without the coverage thresholds
#   ./mutate.sh page-dockerfile   the page's Dockerfile
#   ./mutate.sh restore           back to the saved originals
set -euo pipefail
cd "$(dirname "$0")"

backup() { mkdir -p .mutated; [ -e ".mutated/$(basename "$1")" ] || cp "$1" ".mutated/$(basename "$1")"; }

case "${1:-}" in
  no-gitleaks)
    backup template/.pre-commit-config.yaml
    perl -0pi -e 's{  - repo: https://github.com/gitleaks/gitleaks\n.*?(?=\n  - repo:)}{}s' \
      template/.pre-commit-config.yaml
    ! grep -q gitleaks template/.pre-commit-config.yaml
    ;;
  no-coverage-gate)
    backup template/package.json
    perl -pi -e 's/ --test-coverage-(lines|branches|functions)=80//g' template/package.json
    ! grep -q 'coverage-lines' template/package.json
    ;;
  page-dockerfile)
    backup template/Dockerfile
    cp page/Dockerfile template/Dockerfile
    ;;
  restore)
    [ -d .mutated ] || { echo "nothing to restore"; exit 0; }
    for f in .mutated/* .mutated/.[!.]*; do
      [ -e "$f" ] || continue
      case $(basename "$f") in
        .pre-commit-config.yaml | package.json | Dockerfile) cp "$f" "template/$(basename "$f")" ;;
      esac
    done
    rm -rf .mutated
    echo "restored"
    exit 0
    ;;
  *)
    sed -n '2,9p' "$0" >&2
    exit 2
    ;;
esac
echo "mutated: $1"
