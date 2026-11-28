#!/usr/bin/env bash
# tests/harness/check.sh — kit regressions.
#
# Model selection is per CLI, the gitignore allowlist keeps common source, and
# every shell script passes bash -n and shellcheck. Run from anywhere:
#   bash tests/harness/check.sh
set -uo pipefail
cd "$(git rev-parse --show-toplevel)" || exit 1

fail=0
tmp=$(mktemp -d)
cleanup() { rm -rf "$tmp"; }
trap cleanup EXIT

ok() { printf 'ok  %s\n' "$1"; }
bad() {
  printf 'FAIL %s\n' "$1"
  fail=1
}

assert_eq() {
  local name="$1" want="$2" got="$3"
  if [ "$got" = "$want" ]; then
    ok "$name"
  else
    printf 'FAIL %s\n  want: [%s]\n  got:  [%s]\n' "$name" "$want" "$got"
    fail=1
  fi
}

assert_has() {
  local name="$1" hay="$2" needle="$3"
  case "$hay" in
    *"$needle"*) ok "$name" ;;
    *)
      printf 'FAIL %s\n  missing [%s] in [%s]\n' "$name" "$needle" "$hay"
      fail=1
      ;;
  esac
}

assert_lacks() {
  local name="$1" hay="$2" needle="$3"
  case "$hay" in
    *"$needle"*)
      printf 'FAIL %s\n  found [%s] in [%s]\n' "$name" "$needle" "$hay"
      fail=1
      ;;
    *) ok "$name" ;;
  esac
}

# Drop every model variable, then apply the NAME=value pairs in "$@".
model_env() {
  env \
    -u MODEL_PLANNER -u MODEL_WORKER -u MODEL_EVALUATOR -u MODEL_CLEANER \
    -u CLAUDE_MODEL_PLANNER -u CLAUDE_MODEL_WORKER \
    -u CLAUDE_MODEL_EVALUATOR -u CLAUDE_MODEL_CLEANER \
    -u CURSOR_MODEL_PLANNER -u CURSOR_MODEL_WORKER \
    -u CURSOR_MODEL_EVALUATOR -u CURSOR_MODEL_CLEANER \
    -u CODEX_MODEL_PLANNER -u CODEX_MODEL_WORKER \
    -u CODEX_MODEL_EVALUATOR -u CODEX_MODEL_CLEANER \
    "$@"
}

run_model() {
  local cli="$1" role="$2"
  shift 2
  model_env "$@" \
    AGENT_PRINT_MODEL=1 AGENT_CLI="$cli" \
    bash harness/agent.sh "$role" ping
}

expect_kept() {
  local path="$1"
  if git check-ignore -q -- "$path"; then
    bad "kept $path"
  else
    ok "kept $path"
  fi
}

expect_ignored() {
  local path="$1"
  if git check-ignore -q -- "$path"; then
    ok "ignored $path"
  else
    bad "ignored $path"
  fi
}

# --- model resolution -------------------------------------------------------

assert_eq "claude worker default" haiku "$(run_model claude worker)"
assert_eq "claude planner default" sonnet "$(run_model claude planner)"
assert_eq "claude evaluator default" sonnet "$(run_model claude evaluator)"
assert_eq "claude cleaner default" haiku "$(run_model claude cleaner)"
assert_eq "cursor worker default" composer-2.5 "$(run_model cursor worker)"
assert_eq "cursor planner default" grok-4.7 "$(run_model cursor planner)"
assert_eq "cursor evaluator default" grok-4.7 "$(run_model cursor evaluator)"
assert_eq "cursor cleaner default" composer-2.5 "$(run_model cursor cleaner)"
assert_eq "codex worker default" "" "$(run_model codex worker)"

assert_eq "composer-2.5 -> haiku" haiku "$(run_model claude worker MODEL_WORKER=composer-2.5)"
assert_eq "grok-4.5 -> haiku" haiku "$(run_model claude worker MODEL_WORKER=grok-4.5)"
assert_eq "grok-4.7 -> sonnet" sonnet "$(run_model claude worker MODEL_WORKER=grok-4.7)"
assert_eq "grok-4.7 planner -> sonnet" sonnet "$(run_model claude planner MODEL_PLANNER=grok-4.7)"
assert_eq "composer on planner -> haiku" haiku "$(run_model claude planner MODEL_PLANNER=composer-2.5)"
assert_eq "rejected claude id -> haiku" haiku "$(run_model claude worker MODEL_WORKER=claude-4.5-haiku)"
assert_eq "namespaced rejected id -> haiku" haiku "$(run_model claude worker CLAUDE_MODEL_WORKER=claude-4.5-haiku)"
assert_eq "full claude id kept" claude-haiku-4-5 "$(run_model claude worker CLAUDE_MODEL_WORKER=claude-haiku-4-5)"
assert_eq "claude keeps haiku" haiku "$(run_model claude worker MODEL_WORKER=haiku)"
assert_eq "claude keeps opus" opus "$(run_model claude planner MODEL_PLANNER=opus)"

assert_eq "haiku on cursor -> composer-2.5" composer-2.5 "$(run_model cursor worker MODEL_WORKER=haiku)"
assert_eq "sonnet on cursor -> grok-4.7" grok-4.7 "$(run_model cursor planner MODEL_PLANNER=sonnet)"
assert_eq "opus on cursor -> grok-4.7" grok-4.7 "$(run_model cursor worker MODEL_WORKER=opus)"
assert_eq "cursor keeps composer-2.5" composer-2.5 "$(run_model cursor worker MODEL_WORKER=composer-2.5)"
assert_eq "cursor keeps grok-4.5" grok-4.5 "$(run_model cursor worker MODEL_WORKER=grok-4.5)"
assert_eq "cursor keeps grok-4.7" grok-4.7 "$(run_model cursor planner MODEL_PLANNER=grok-4.7)"

assert_eq "codex keeps gpt" gpt-5.2 "$(run_model codex worker MODEL_WORKER=gpt-5.2)"
assert_eq "codex drops composer" "" "$(run_model codex worker MODEL_WORKER=composer-2.5)"
assert_eq "codex drops haiku" "" "$(run_model codex worker MODEL_WORKER=haiku)"
assert_eq "codex namespace wins" gpt-5.2 "$(run_model codex worker CODEX_MODEL_WORKER=gpt-5.2 MODEL_WORKER=haiku)"

assert_eq "claude drops gpt" haiku "$(run_model claude worker MODEL_WORKER=gpt-5.2)"
assert_eq "cursor drops gpt" grok-4.7 "$(run_model cursor planner MODEL_PLANNER=gpt-5.2)"
assert_eq "custom id on claude" my-finetune "$(run_model claude worker MODEL_WORKER=my-finetune)"
assert_eq "custom id on cursor" my-finetune "$(run_model cursor worker MODEL_WORKER=my-finetune)"

assert_eq "claude namespace composer adapted" haiku "$(run_model claude worker CLAUDE_MODEL_WORKER=composer-2.5)"
assert_eq "cursor namespace haiku adapted" composer-2.5 "$(run_model cursor worker CURSOR_MODEL_WORKER=haiku)"
assert_eq "other composer id uses worker default" haiku "$(run_model claude worker MODEL_WORKER=composer-2.5-fast)"
assert_eq "claude namespace beats shared" opus \
  "$(run_model claude worker CLAUDE_MODEL_WORKER=opus CURSOR_MODEL_WORKER=composer-2.5 MODEL_WORKER=composer-2.5)"
assert_eq "cursor namespace beats shared" composer-2.5 \
  "$(run_model cursor worker CLAUDE_MODEL_WORKER=opus CURSOR_MODEL_WORKER=composer-2.5 MODEL_WORKER=haiku)"
assert_eq "shared haiku stays on claude" haiku \
  "$(run_model claude worker MODEL_WORKER=haiku MODEL_PLANNER=sonnet)"
assert_eq "shared haiku becomes composer on cursor" composer-2.5 \
  "$(run_model cursor worker MODEL_WORKER=haiku MODEL_PLANNER=sonnet)"

if grep -nE 'MODEL_(PLANNER|EVALUATOR|WORKER|CLEANER):=' harness/loop.sh; then
  bad "loop.sh assigns MODEL_* defaults"
else
  ok "loop.sh leaves model defaults to agent.sh"
fi

# The flag the CLI actually receives, and a clean environment.
bin="$tmp/bin"
mkdir -p "$bin"
for name in claude agent codex; do
  cat > "$bin/$name" << 'EOF'
#!/bin/sh
printf 'env_worker=%s\n' "${MODEL_WORKER-unset}"
printf 'env_claude_worker=%s\n' "${CLAUDE_MODEL_WORKER-unset}"
printf 'args=%s\n' "$*"
EOF
  chmod +x "$bin/$name"
done

run_cli() {
  local cli="$1" role="$2"
  shift 2
  model_env "$@" \
    PATH="$bin:$PATH" AGENT_TIMEOUT=15 AGENT_CLI="$cli" \
    bash harness/agent.sh "$role" ping
}

out=$(run_cli claude worker MODEL_WORKER=composer-2.5 CLAUDE_MODEL_WORKER=claude-4.5-haiku)
assert_has "claude argv uses haiku" "$out" "--model haiku"
assert_lacks "claude argv skips rejected id" "$out" "claude-4.5-haiku"
assert_lacks "claude argv skips composer-2.5" "$out" "composer-2.5"
assert_has "claude child unsets MODEL_WORKER" "$out" "env_worker=unset"
assert_has "claude child unsets CLAUDE_MODEL_WORKER" "$out" "env_claude_worker=unset"

out=$(run_cli cursor worker MODEL_WORKER=haiku)
assert_has "cursor argv uses composer-2.5" "$out" "--model composer-2.5"
assert_lacks "cursor argv skips haiku" "$out" "--model haiku"
assert_has "cursor child unsets MODEL_WORKER" "$out" "env_worker=unset"

out=$(run_cli claude worker CLAUDE_MODEL_WORKER=opus MODEL_WORKER=composer-2.5)
assert_has "claude argv uses namespaced opus" "$out" "--model opus"

out=$(run_cli codex worker MODEL_WORKER=composer-2.5)
assert_lacks "codex argv omits -m" "$out" "-m"
assert_has "codex argv is exec" "$out" "exec --full-auto ping"
assert_has "codex child unsets MODEL_WORKER" "$out" "env_worker=unset"

# --- allowlist --------------------------------------------------------------

expect_kept "app.py"
expect_kept "src/pkg/app.py"
expect_kept "tests/test_app.py"
expect_kept "cmd/api/main.go"
expect_kept "src/lib.rs"
expect_kept "src/main.ts"
expect_kept "ui/App.tsx"
expect_kept "src/main.js"
expect_kept "src/View.jsx"
expect_kept "harness/agent.sh"
expect_kept "tests/harness/check.sh"
expect_kept "tests/acceptance/README.md"
expect_kept "templates/SPEC.md"
expect_kept ".env.example"
expect_kept "README.md"

expect_ignored "notes.txt"
expect_ignored "package.json"
expect_ignored "pyproject.toml"
expect_ignored "go.mod"
expect_ignored "Cargo.toml"
expect_ignored "SPEC.md"
expect_ignored ".env"
expect_ignored ".venv/lib/mod.py"
expect_ignored "src/.venv/mod.py"
expect_ignored "__pycache__/mod.py"
expect_ignored "src/__pycache__/mod.py"
expect_ignored "node_modules/left-pad/index.js"
expect_ignored "dist/bundle.js"
expect_ignored ".factory/notes.py"
expect_ignored ".factory/PROGRESS.md"

# --- docs -------------------------------------------------------------------

for needle in \
  'CLAUDE_MODEL_<ROLE>' \
  'CURSOR_MODEL_<ROLE>' \
  'CODEX_MODEL_<ROLE>' \
  'MODEL_<ROLE>' \
  haiku \
  sonnet \
  composer-2.5 \
  grok-4.7
do
  if grep -q -F "$needle" README.md; then
    ok "README has $needle"
  else
    bad "README has $needle"
  fi
done

if grep -q -F 'claude-4.5-haiku' README.md harness/loop.sh .env.example; then
  bad "docs still name claude-4.5-haiku"
else
  ok "docs use the haiku alias"
fi

# --- syntax and shellcheck --------------------------------------------------

for f in harness/*.sh scripts/*.sh tests/harness/*.sh; do
  if bash -n "$f"; then
    ok "bash -n $f"
  else
    bad "bash -n $f"
  fi
done

if ! command -v shellcheck >/dev/null 2>&1; then
  bad "shellcheck missing"
elif shellcheck harness/*.sh scripts/*.sh tests/harness/*.sh; then
  ok "shellcheck"
else
  bad "shellcheck"
fi

cleanup
if [ "$fail" -eq 0 ]; then
  printf 'OK harness checks\n'
  exit 0
fi
printf 'FAILED harness checks\n'
exit 1
