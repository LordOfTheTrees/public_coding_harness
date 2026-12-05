#!/usr/bin/env bash
# harness/agent.sh — the only file that knows which coding-agent CLI you use.
#
# Why it is the only one: the rest of the kit is files and bash. loop.sh names a
# role and a prompt. It does not name Claude, Codex, or Cursor. Swapping tools is
# changing AGENT_CLI, not rewriting the loop.
#
# usage: harness/agent.sh <role> "<prompt>"
# env:   AGENT_CLI = claude | codex | cursor | mock      (default: claude)
#        Model selection is per CLI. CLAUDE_MODEL_<ROLE>, CURSOR_MODEL_<ROLE>,
#        and CODEX_MODEL_<ROLE> apply only to that CLI. MODEL_<ROLE> is a shared
#        override, used when the id belongs to the active CLI. A known id from
#        another CLI is translated (grok-4.7 -> sonnet, composer-2.5 and
#        grok-4.5 -> haiku, and the reverse) or replaced by this CLI's default.
#        Claude defaults: planner/evaluator sonnet, worker/cleaner haiku.
#        Those are aliases Claude Code accepts. claude-4.5-haiku is not one.
#        Cursor defaults: planner/evaluator grok-4.7, worker/cleaner composer-2.5.
#        Codex omits --model unless given a Codex id (gpt-*, codex-*, o1-style).
#        AGENT_PRINT_MODEL=1 prints the resolved model and does not launch a CLI.
#        AGENT_TIMEOUT seconds per run (default 5400 = 90 min)
#
# CLI flags change often. If a run fails instantly, check `<cli> --help` and fix the line below.
# mock exists so the plumbing can be tested with no model and no API key.
set -uo pipefail
ROLE="$1"; PROMPT="$2"
CLI="${AGENT_CLI:-claude}"
TIMEOUT="${AGENT_TIMEOUT:-5400}"

# Family of a model id this harness already knows. Anything else is "custom"
# and is passed through, so a new id still works without an edit here.
model_family() {
  case "$1" in
    grok-*|composer-*) printf '%s\n' cursor ;;
    sonnet|haiku|opus|opusplan|claude-*) printf '%s\n' claude ;;
    gpt-*|codex-*|o[1-9]*) printf '%s\n' codex ;;
    *) printf '%s\n' custom ;;
  esac
}

# Print the id to pass to $1, or nothing when the caller should use the default.
# A matching family and a custom id pass through. Claude Code's haiku alias
# replaces the rejected id claude-4.5-haiku. Known defaults translate both ways
# so an exported MODEL_* from the other CLI still selects the same tier.
adapt_model() {
  local cli="$1" model="$2" family
  [ -n "$model" ] || return 0
  family=$(model_family "$model")
  if [ "$family" = "$cli" ] || [ "$family" = custom ]; then
    if [ "$cli" = claude ] && [ "$model" = claude-4.5-haiku ]; then
      printf '%s' haiku
      return 0
    fi
    printf '%s' "$model"
    return 0
  fi
  case "$cli:$model" in
    claude:grok-4.7) printf '%s' sonnet ;;
    claude:composer-2.5|claude:grok-4.5) printf '%s' haiku ;;
    cursor:sonnet|cursor:opus|cursor:opusplan) printf '%s' grok-4.7 ;;
    cursor:haiku|cursor:claude-4.5-haiku) printf '%s' composer-2.5 ;;
    *) ;;
  esac
}

# Role defaults when no usable id is set. Codex's default is empty: omit the flag.
default_model() {
  local cli="$1" role="$2"
  case "$cli" in
    claude)
      case "$role" in
        planner|evaluator) printf '%s' sonnet ;;
        *) printf '%s' haiku ;;
      esac ;;
    cursor)
      case "$role" in
        planner|evaluator) printf '%s' grok-4.7 ;;
        *) printf '%s' composer-2.5 ;;
      esac ;;
    *) ;;
  esac
}

# Namespaced var wins. Else the shared MODEL_<ROLE>. Foreign ids are adapted
# or replaced by the default, so a value exported for another CLI is not passed.
resolve_model() {
  local role="$1" cli="$2"
  local role_lc role_up ns_var shared_var model adapted
  role_lc=$(printf '%s' "$role" | tr '[:upper:]' '[:lower:]')
  role_up=$(printf '%s' "$role_lc" | tr '[:lower:]' '[:upper:]')
  case "$cli" in
    claude) ns_var="CLAUDE_MODEL_${role_up}" ;;
    cursor) ns_var="CURSOR_MODEL_${role_up}" ;;
    codex) ns_var="CODEX_MODEL_${role_up}" ;;
    *) ns_var="" ;;
  esac
  model=""
  if [ -n "$ns_var" ] && [ -n "${!ns_var:-}" ]; then
    model="${!ns_var}"
  else
    shared_var="MODEL_${role_up}"
    model="${!shared_var:-}"
  fi
  if [ -z "$model" ]; then
    default_model "$cli" "$role_lc"
    return 0
  fi
  adapted=$(adapt_model "$cli" "$model")
  if [ -n "$adapted" ]; then
    printf '%s' "$adapted"
    return 0
  fi
  default_model "$cli" "$role_lc"
}

MODEL=$(resolve_model "$ROLE" "$CLI")
if [ "${AGENT_PRINT_MODEL:-}" = 1 ]; then
  printf '%s\n' "$MODEL"
  exit 0
fi

# The flag is the only channel. Strip harness model variables so an id exported
# for another CLI cannot ride along in the child environment.
unset MODEL_PLANNER MODEL_WORKER MODEL_EVALUATOR MODEL_CLEANER
unset CLAUDE_MODEL_PLANNER CLAUDE_MODEL_WORKER CLAUDE_MODEL_EVALUATOR CLAUDE_MODEL_CLEANER
unset CURSOR_MODEL_PLANNER CURSOR_MODEL_WORKER CURSOR_MODEL_EVALUATOR CURSOR_MODEL_CLEANER
unset CODEX_MODEL_PLANNER CODEX_MODEL_WORKER CODEX_MODEL_EVALUATOR CODEX_MODEL_CLEANER

# portable timeout (macOS has no `timeout` unless coreutils is installed as gtimeout)
if command -v timeout >/dev/null; then T="timeout $TIMEOUT"
elif command -v gtimeout >/dev/null; then T="gtimeout $TIMEOUT"
else T=""; fi

case "$CLI" in
  claude)
    # Claude Code headless mode. Skip-permissions = run ONLY in a container/VM.
    # Word-splitting on $T is intentional: it is empty or "timeout <seconds>".
    # shellcheck disable=SC2086
    exec $T claude -p "$PROMPT" --dangerously-skip-permissions ${MODEL:+--model "$MODEL"} ;;
  codex)
    # OpenAI Codex CLI non-interactive mode, sandboxed to the workspace.
    # shellcheck disable=SC2086
    exec $T codex exec --full-auto ${MODEL:+-m "$MODEL"} "$PROMPT" ;;
  cursor)
    # Cursor CLI (binary may be `agent` or `cursor-agent` depending on version).
    # --force lets it actually write files in print mode.
    # --trust is required in print mode; otherwise the CLI waits for a prompt
    # the harness cannot answer. --model is the id resolved above.
    # shellcheck disable=SC2086
    exec $T agent -p --force --trust ${MODEL:+--model "$MODEL"} "$PROMPT" ;;
  mock)
    # Fake agent for testing the plumbing without calling a model.
    exec "$(dirname "$0")/mock_agent.sh" "$ROLE" "$PROMPT" ;;
  *)
    echo "Unknown AGENT_CLI=$CLI" >&2; exit 2 ;;
esac
