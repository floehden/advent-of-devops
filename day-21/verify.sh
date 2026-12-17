#!/usr/bin/env bash
# Checks Day 21: creates a project from the template the way GitHub's "Use this template" does
# (the files, one commit, no history), initializes and sets it up, and tests what the template
# promises. Then the page's template, as given. Everything happens in a temporary directory.
#
#   ./verify.sh            # KEEP=1 keeps the temporary directory
#
#   1. The template repository: the page's structure, workflows pinned and least privilege.
#   2. A new project: placeholders, init.sh, setup.sh (twice), all hooks on all files.
#   3. The hooks block a secret, a bad commit message, a lint error, unformatted code, and a push
#      with failing tests or too little coverage. --no-verify skips them; CI's run doesn't.
#   4. The image: builds, runs as non-root on a read-only filesystem, gets healthy, stops on
#      SIGTERM, no fixable HIGH/CRITICAL vulnerabilities.
#   5. The page's template, as given: npm, tests, lint, build, hooks, setup.sh, Dockerfile, CI.
set -uo pipefail
cd "$(dirname "$0")" || exit 1
DAY=$PWD

if [ -t 1 ]; then G=$'\e[32m' R=$'\e[31m' Y=$'\e[33m' N=$'\e[0m'; else G='' R='' Y='' N=''; fi
pass=0 fail=0
ok()  { echo "${G}PASS${N} $*"; pass=$((pass + 1)); }
bad() { echo "${R}FAIL${N} $*"; fail=$((fail + 1)); }
info() { echo "${Y}....${N} $*"; }
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then ok "$d"; else bad "$d"; fi; }
# expect_fail <description> <log file> <regex> <command...>: the command must fail and its output
# must match the regex (so it failed for the expected reason).
expect_fail() {
  local d=$1 log=$2 re=$3; shift 3
  if "$@" >"$log" 2>&1; then bad "$d: it succeeded"
  elif grep -qE "$re" "$log"; then ok "$d"
  else bad "$d: failed, but not with /$re/: $(tail -3 "$log" | tr '\n' ' ')"; fi
}
secs() { echo $(($(date +%s) - $1)); }

for t in git node npm docker pre-commit trivy jq perl; do
  command -v "$t" >/dev/null || { echo "missing: $t"; exit 1; }
done

TMP=$(mktemp -d)
APP_IMG=day21-app:verify PAGE_IMG=day21-page:verify CTR=day21-verify-$$
cleanup() {
  docker rm -f "$CTR" >/dev/null 2>&1
  docker rmi -f "$APP_IMG" "$PAGE_IMG" >/dev/null 2>&1
  if [ "${KEEP:-0}" = 1 ]; then echo "kept: $TMP"; else rm -rf "$TMP"; fi
}
trap cleanup EXIT

# Scratch repositories get their own git configuration: no signing, no global hooksPath.
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=$TMP/gitconfig
git config --global user.name verify
git config --global user.email verify@example.invalid
git config --global init.defaultBranch main
git config --global advice.detachedHead false

# --- 1. the template repository -----------------------------------------------------------------
echo "== The template repository"
T=$DAY/template
# The files a repository created from the template gets: what git would commit.
git -C "$DAY" ls-files -co --exclude-standard template | sed 's#^template/##' >"$TMP/files"

missing=""
for f in .github/workflows/ci.yml .github/workflows/release.yml .github/workflows/security.yml \
  .github/ISSUE_TEMPLATE/bug_report.yml .github/ISSUE_TEMPLATE/feature_request.yml \
  .github/pull_request_template.md .github/dependabot.yml .github/CODEOWNERS \
  .devcontainer/devcontainer.json .vscode/settings.json .vscode/extensions.json \
  docs/ARCHITECTURE.md docs/CONTRIBUTING.md docs/DEPLOYMENT.md scripts/setup.sh scripts/init.sh \
  src/server.js test/app.test.js .dockerignore .editorconfig .gitignore .pre-commit-config.yaml \
  Dockerfile compose.yaml package.json package-lock.json .env.example README.md LICENSE \
  CHANGELOG.md SECURITY.md; do
  grep -qxF "$f" "$TMP/files" || missing="$missing $f"
done
if [ -z "$missing" ]; then ok "the page's structure is there ($(wc -l <"$TMP/files" | tr -d ' ') files; plus lock file, Dependabot, CODEOWNERS, SECURITY.md)"
else bad "missing:$missing"; fi

uses=$(grep -hE '^\s*-?\s*uses:' "$T"/.github/workflows/*.yml)
unpinned=$(grep -vcE '@[0-9a-f]{40}( |$)' <<<"$uses")
if [ "$unpinned" = 0 ]; then ok "all $(wc -l <<<"$uses" | tr -d ' ') action references pinned to a commit SHA"
else bad "$unpinned action references not pinned to a commit SHA"; fi

perm_ok() {
  for w in "$T"/.github/workflows/*.yml; do
    grep -qE '^permissions:' "$w" || return 1
    # every checkout without the token persisted in .git/config
    [ "$(grep -c 'actions/checkout@' "$w")" = "$(grep -c 'persist-credentials: false' "$w")" ] || return 1
  done
}
check "every workflow: read-only permissions by default, checkout without persisted credentials" perm_ok

# --- 2. a new project from the template ---------------------------------------------------------
echo "== A new project from the template"
P=$TMP/my-service
mkdir -p "$P"
(cd "$T" && rsync -a --files-from="$TMP/files" . "$P/")
git -C "$P" init -q
git -C "$P" add -A
git -C "$P" commit -qm "Initial commit" # what GitHub creates: the files in one commit
git -C "$P" remote add origin git@github.com:Example-Org/My-Service.git

# The same command as CI's "No template placeholders left" step.
n=$(git -C "$P" grep -nE 'template[-]owner|project[-]template' | wc -l | tr -d ' ')
if [ "$n" -gt 0 ]; then ok "before init.sh, CI's placeholder check fails: $n placeholders"
else bad "no placeholders found before init.sh"; fi

if (cd "$P" && ./scripts/init.sh) >"$TMP/init.log" 2>&1; then ok "init.sh takes owner and name from the remote"
else bad "init.sh failed: $(tail -3 "$TMP/init.log")"; fi
init_ok() {
  ! git -C "$P" grep -qE 'template[-]owner|project[-]template' &&
    [ "$(node -p "require('$P/package.json').name")" = my-service ] &&
    grep -q 'ghcr.io/example-org/my-service:' "$P/docs/DEPLOYMENT.md" &&
    grep -q 'github.com/Example-Org/My-Service/actions' "$P/README.md" &&
    ! grep -q 'template:start' "$P/README.md" &&
    grep -q "Copyright (c) $(date +%Y) Example-Org" "$P/LICENSE" &&
    [ ! -e "$P/scripts/init.sh" ]
}
check "after init.sh: no placeholders; package my-service, image ghcr.io/example-org/my-service (lowercase), badges Example-Org/My-Service; template notes and init.sh gone" init_ok
git -C "$P" commit -qam "chore: initialize from template"

start=$(date +%s)
if (cd "$P" && ./scripts/setup.sh) >"$TMP/setup.log" 2>&1; then ok "setup.sh: dependencies, hooks, .env, tests in $(secs "$start") s"
else bad "setup.sh failed: $(tail -5 "$TMP/setup.log" | tr '\n' ' ')"; fi
hooks_ok() {
  for h in pre-commit commit-msg pre-push; do grep -q 'pre-commit' "$P/.git/hooks/$h" || return 1; done
  [ -f "$P/.env" ] && git -C "$P" check-ignore -q .env && [ -z "$(git -C "$P" status --porcelain)" ]
}
check "hooks installed for commit, commit message and push; .env created and ignored; tree clean" hooks_ok
start=$(date +%s)
if (cd "$P" && ./scripts/setup.sh) >"$TMP/setup2.log" 2>&1; then ok "setup.sh again: $(secs "$start") s"
else bad "setup.sh failed the second time: $(tail -3 "$TMP/setup2.log")"; fi

if (cd "$P" && pre-commit run --all-files) >"$TMP/all.log" 2>&1; then
  ok "all $(grep -cE '\.(Passed|Skipped)$' "$TMP/all.log") hooks pass on all files (what CI runs)"
else bad "pre-commit run --all-files: $(grep -E 'Failed' "$TMP/all.log" | tr '\n' ' ')"; fi

# --- 3. the hooks ------------------------------------------------------------------------------
echo "== The hooks"
cd "$P" || exit 1
# Each scenario starts from the same commit, also when a mutation lets a blocked step through.
BASE=$(git rev-parse HEAD)
reset() { git reset -q --hard "$BASE" && git clean -qfd -e .env; }

# A token that looks real (random, generated now), so no secret-looking string is in this repo.
token="ghp_$(LC_ALL=C tr -dc 'A-Za-z0-9' </dev/urandom | head -c 36)"
printf "export const token = '%s';\n" "$token" >src/token.js
git add src/token.js
expect_fail "a commit with a GitHub token is blocked (gitleaks)" "$TMP/h1.log" 'leaks found' \
  git commit -qm "feat: add token"
git reset -q --soft "$BASE"
if git commit -q --no-verify -m "feat: add token" >/dev/null 2>&1; then
  # The gitleaks hook scans staged changes: after the commit, `run --all-files` finds nothing.
  if pre-commit run gitleaks --all-files >"$TMP/h1b.log" 2>&1; then
    ok "--no-verify skips the hooks, and the gitleaks hook in run --all-files doesn't see the commit (staged changes only)"
  else bad "expected gitleaks --all-files to miss a committed secret"; fi
  expect_fail "CI's history scan finds it (pre-commit run --hook-stage manual gitleaks-history)" \
    "$TMP/h1c.log" 'leaks found' pre-commit run --hook-stage manual gitleaks-history
else bad "commit with --no-verify failed"; fi
reset

echo "// a comment" >>src/config.js
git add src/config.js
expect_fail "the page's checklist commit, 'test', is blocked: not a Conventional Commit" "$TMP/h2.log" \
  'Conventional Commits|conventional' git commit -qm "test"
check "the same change as 'docs: comment in config' is accepted" git commit -qm "docs: comment in config"

printf 'const unused = 1;\n' >>src/app.js
git add src/app.js
expect_fail "a lint error is blocked (eslint)" "$TMP/h3.log" 'no-unused-vars' git commit -qm "fix: x"
reset

printf 'export const add=(a,b)=>a+b\nexport const sub=(a,b)=>a-b\nexport const mul=(a,b)=>a*b\n' >src/add.js
git add src/add.js
expect_fail "unformatted code is blocked and reformatted (prettier)" "$TMP/h4.log" 'files were modified' \
  git commit -qm "feat: add"
fmt_ok() { grep -q 'export const add = (a, b) => a + b;' src/add.js && git add src/add.js && git commit -qm "feat: add"; }
check "after git add, the reformatted file commits" fmt_ok

git init -q --bare "$TMP/remote.git"
git remote add verify "$TMP/remote.git"
push() { git push -q --force verify HEAD:main; } # a scratch remote: no history to keep
# The new module has no tests: function coverage falls to 71%. (No test imports it; it counts
# only because test/sources.test.js loads every source file.)
expect_fail "a push with an untested module is blocked (coverage below 80%)" "$TMP/h5.log" \
  'coverage does not meet threshold' push
reset
sed -i.bak "s/status: 'ok'/status: 'fine'/" src/app.js && rm src/app.js.bak
git commit -qam "fix: status text" >/dev/null 2>&1
expect_fail "a push with a failing test is blocked" "$TMP/h6.log" 'fail [1-9]' push
reset
check "with the tests passing, the push goes through" push
cd "$DAY" || exit 1

# --- 4. the image -------------------------------------------------------------------------------
echo "== The image"
image_checks() {
  no_pm() {
    [ "$(docker image inspect -f '{{.Config.User}}' "$APP_IMG")" = 1000:1000 ] &&
      docker run --rm --entrypoint sh "$APP_IMG" -c '! command -v npm && ! command -v yarn && ! command -v corepack'
  }
  check "runs as user 1000:1000; no npm, yarn or corepack in the image" no_pm

  docker run -d --name "$CTR" --read-only -p 127.0.0.1::3000 "$APP_IMG" >/dev/null
  start=$(date +%s) status=""
  for _ in $(seq 60); do
    status=$(docker inspect -f '{{.State.Health.Status}}' "$CTR" 2>/dev/null)
    [ "$status" = healthy ] && break
    sleep 0.5
  done
  port=$(docker port "$CTR" 3000 | head -1 | sed 's/.*://')
  body=$(curl -fsS "http://127.0.0.1:$port/" 2>/dev/null)
  if [ "$status" = healthy ] && [ "$(jq -r .name <<<"$body")" = my-service ]; then
    ok "with a read-only root filesystem: healthy after $(secs "$start") s; GET / says $(jq -c . <<<"$body")"
  else bad "health: $status, GET /: $body"; fi
  start=$(date +%s)
  docker stop -t 10 "$CTR" >/dev/null
  stop_s=$(secs "$start")
  code=$(docker inspect -f '{{.State.ExitCode}}' "$CTR")
  if [ "$code" = 0 ] && [ "$stop_s" -lt 5 ] && grep -q 'SIGTERM received' <<<"$(docker logs "$CTR" 2>&1)"; then
    ok "docker stop: SIGTERM handled, exit 0 after $stop_s s (not killed after 10)"
  else bad "docker stop: exit $code after $stop_s s"; fi

  vulns() { # <image> [trivy flags]: "HIGH/CRITICAL count"
    local img=$1; shift
    trivy image --quiet --severity HIGH,CRITICAL "$@" --format json "$img" 2>/dev/null |
      jq '[.Results[]?.Vulnerabilities[]?] | length'
  }
  base=$(sed -n 's/^ARG NODE_IMAGE=//p' "$P/Dockerfile")
  n_app=$(vulns "$APP_IMG" --ignore-unfixed)
  n_base=$(vulns "$base")
  if [ "$n_app" = 0 ]; then ok "Trivy: 0 fixable HIGH/CRITICAL in the image (base image node:24-alpine: $n_base, in npm's dependencies)"
  else bad "Trivy: $n_app fixable HIGH/CRITICAL in the image"; fi
}

start=$(date +%s)
if docker build -q -t "$APP_IMG" "$P" >"$TMP/build.log" 2>&1; then
  ok "the image builds ($(secs "$start") s, $(($(docker image inspect -f '{{.Size}}' "$APP_IMG") / 1000000)) MB)"
  image_checks
else bad "docker build, so no image checks: $(grep -E 'ERROR|>>>' "$TMP/build.log" | head -2 | tr '\n' ' ')"; fi

# --- 5. the page's template, as given -----------------------------------------------------------
echo "== The page's template, as given"
Q=$TMP/page-project
mkdir -p "$Q/.github/workflows" "$Q/scripts" "$Q/docs"
cp page/package.json page/Dockerfile "$Q/"
cp page/pre-commit-config.yaml "$Q/.pre-commit-config.yaml"
cp page/README-template.md "$Q/README.md"
cp page/ci.yml page/release.yml "$Q/.github/workflows/"
cp page/setup.sh "$Q/scripts/setup.sh"
cp page/CONTRIBUTING.md "$Q/docs/"
git -C "$Q" init -q
cd "$Q" || exit 1

expect_fail "npm ci (CI's first step) fails: no package-lock.json" "$TMP/p1.log" 'package-lock' npm ci
npm install --no-audit --no-fund >"$TMP/p2.log" 2>&1
deprecated=$(grep -c 'npm warn deprecated' "$TMP/p2.log")
info "npm install: $deprecated deprecation warnings ($(grep -oE 'deprecated (eslint|husky|glob|rimraf|inflight)@[0-9.]+' "$TMP/p2.log" | cut -d' ' -f2 | sort -u | tr '\n' ' '))"
expect_fail "npm test fails: no tests (tests/index.test.js isn't on the page)" "$TMP/p3.log" 'No tests found' npm test
expect_fail "npm run lint fails: ESLint 8 without a configuration" "$TMP/p4.log" \
  "couldn't find a configuration|No files matching" npm run lint
expect_fail "npm run build fails: tsc without a tsconfig.json or a TypeScript file" "$TMP/p5.log" \
  'tsc|TS[0-9]+|Version' npm run build
hooks_path=$(git config core.hooksPath || true)
expect_fail "husky (npm's prepare) set core.hooksPath=$hooks_path, so pre-commit install refuses" \
  "$TMP/p6.log" 'Cowardly refusing' pre-commit install
git config --unset core.hooksPath
echo node_modules/ >.gitignore # the page lists a .gitignore, but doesn't show it
git add -A >/dev/null 2>&1
expect_fail "its pre-commit hooks fail on its own files" "$TMP/p7.log" 'Failed' pre-commit run --all-files
info "failing hooks: $(grep 'Failed$' "$TMP/p7.log" | sed -E 's/\.+Failed$//' | paste -sd, -)"

# setup.sh as on a fresh Debian machine with Node.js and pip (the node:24 image plus python3-pip).
cd "$DAY" || exit 1
rm -rf "$Q/node_modules"
git -C "$Q" config --unset core.hooksPath 2>/dev/null
expect_fail "setup.sh on Debian: pip install pre-commit is refused (PEP 668)" "$TMP/p8.log" \
  'externally-managed-environment' docker run --rm -v "$Q:/src:ro" node:24 bash -c '
    apt-get update -qq >/dev/null && apt-get install -y -qq python3-pip >/dev/null 2>&1
    cp -r /src /w && cd /w && git config --global --add safe.directory /w && bash scripts/setup.sh'

D=$TMP/page-docker
mkdir -p "$D" && cp page/package.json page/Dockerfile "$D/"
expect_fail "docker build fails: npm ci without a lock file" "$TMP/p9.log" 'existing package-lock' \
  docker build --progress=plain -t "$PAGE_IMG" "$D"
(cd "$D" && npm install --package-lock-only --no-audit --no-fund >/dev/null 2>&1)
expect_fail "with a lock file too: npm ci --only=production runs the prepare script, husky isn't installed" \
  "$TMP/p10.log" 'husky: not found' docker build --progress=plain -t "$PAGE_IMG" "$D"

workflow_findings() { # actionlint and zizmor, with my template's hook versions. Without colours:
  # GitHub's runners force them, and escape codes would hide the findings from grep.
  (cd "$Q" && NO_COLOR=1 pre-commit run -c "$T/.pre-commit-config.yaml" "$1" --files .github/workflows/*.yml) 2>&1 |
    perl -pe 's/\e\[[0-9;]*m//g' >"$TMP/$1.log"
}
workflow_findings actionlint
workflow_findings zizmor
z=$(grep -oE '^[0-9]+ findings' "$TMP/zizmor.log" | head -1)
zh=$(grep -oE '[0-9]+ high' "$TMP/zizmor.log" | head -1)
a=$(grep -cE '\[[a-z-]+\]$' "$TMP/actionlint.log")
if grep -qE '^(error|warning)\[' "$TMP/zizmor.log"; then
  ok "zizmor on its workflows: ${z:-?} (${zh:-0 high}): $(grep -oE '^(error|warning)\[[a-z-]+\]' "$TMP/zizmor.log" | sort -u | sed -E 's/.*\[(.*)\]/\1/' | paste -sd, -); actionlint: $a"
else bad "zizmor found nothing in the page's workflows"; fi
trivy_page() { grep -q 'exit-code' <<<"$(grep -A8 'trivy-action' "$Q/.github/workflows/ci.yml")"; }
if trivy_page; then bad "the page's Trivy step has an exit-code"
else ok "its Trivy step has no exit-code: it reports, but never fails the build"; fi

echo
echo "$pass passed, $fail failed"
[ "$fail" = 0 ]
