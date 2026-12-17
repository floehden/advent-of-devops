#!/usr/bin/env bash
# From a fresh clone to a working setup: dependencies, git hooks, .env, tests. Safe to run again.
set -euo pipefail
cd "$(dirname "$0")/.."

fail() { echo "✗ $*" >&2; exit 1; }

command -v git >/dev/null || fail "git is required"
git rev-parse --git-dir >/dev/null 2>&1 || fail "not a git repository: clone the repository instead of downloading it"
command -v node >/dev/null || fail "Node.js $(cat .nvmrc) is required (e.g. via nvm, fnm or brew)"
node_major=$(node -p 'process.versions.node.split(".")[0]')
[ "$node_major" -ge 22 ] || fail "Node.js 22 or later is required, found $(node --version)"

if [ -f scripts/init.sh ]; then
  echo "! A new project from the template? Run scripts/init.sh first (CI fails until then)." >&2
fi

echo "→ Installing dependencies (npm ci)"
npm ci --no-audit --no-fund

# pre-commit runs from its own environment. `pip install` into the system Python fails on
# current macOS (Homebrew) and Debian/Ubuntu (PEP 668, "externally-managed-environment").
if ! command -v pre-commit >/dev/null; then
  echo "→ Installing pre-commit"
  if command -v uv >/dev/null; then
    uv tool install pre-commit
  elif command -v pipx >/dev/null; then
    pipx install pre-commit
  elif command -v brew >/dev/null; then
    brew install pre-commit
  else
    fail "pre-commit is required: https://pre-commit.com/#install (uv, pipx or brew)"
  fi
  export PATH="$HOME/.local/bin:$PATH"
  command -v pre-commit >/dev/null || fail "pre-commit installed but not on PATH; add ~/.local/bin to PATH"
fi

if [ -n "$(git config core.hooksPath || true)" ]; then
  fail "git's core.hooksPath is set ($(git config core.hooksPath)), so pre-commit can't install its hooks. Unset it, e.g. git config --unset core.hooksPath (also check --global)"
fi

echo "→ Installing git hooks (pre-commit, commit-msg, pre-push) and their tools"
pre-commit install --install-hooks

if [ ! -f .env ]; then
  cp .env.example .env
  echo "→ Created .env from .env.example"
fi

echo "→ Running the tests"
npm test >/dev/null 2>&1 || { npm test; fail "tests failed"; }

cat <<'MSG'
✓ Ready.
  npm run dev      start with reload on http://localhost:3000
  npm test         tests with coverage
  docker compose up --build    the container image
MSG
