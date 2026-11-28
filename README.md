# Agent Factory

Author: LordOfTheTrees · [TreePage](https://lordofthetrees.github.io/TreePage/)

Pull requests are welcome. Reviews may be slow.

A stack-agnostic coding harness. Fork it, write a spec, and one bash loop runs a planner, a worker, an evaluator, and a cleaner until the spec is done. The agents can be Claude Code, Codex, or Cursor. A mock agent exercises the plumbing with no model and no API key.

The kit is the loop, the skills, and a blank spec. It does not ship application code or a filled-in product spec. Those stay on your machine.

```
                ┌──────────────── harness/loop.sh (bash, deterministic) ────────────────┐
 SPEC.md ──▶ PLANNER ──▶ task files ──▶ WORKER (branch task/T-00X) ──▶ verify.sh ──▶ EVALUATOR
                 ▲                                                        │fail          │
                 │                       feedback appended to task ◀──────┴──────────────┤
                 │                                                                       │pass
                 └──────────── PROGRESS.md ◀── merge to main ◀────────────────────────────┘
                                                 every 3 merges ──▶ CLEANER ──▶ verify.sh (else revert)
```

## Start here

1. Fork this repository and clone your fork.
2. Copy the blank spec and run setup from the repo root:

   ```bash
   cp templates/SPEC.md SPEC.md
   bash harness/setup.sh
   ```

   `setup.sh` copies the template only when `SPEC.md` is missing, creates the gitignored `.factory/` board, and symlinks skills into `.claude/skills` and `.cursor/skills`.
3. Fill in the spec. In Claude Code or Cursor, say: "Use the spec-interview skill. My idea is: …" Answer its questions. You want 3–7 user stories, each with an acceptance check a tester could observe, plus an explicit out-of-scope list. `SPEC.md` is gitignored.
4. Fill "Stack notes" in `AGENTS.md`. Put the project's real check commands in `scripts/verify.checks` (one per line). A commented TypeScript + Vite example is in `scripts/verify.checks.example`. Commit those on the base branch.
5. Dry-run the plumbing with no model:

   ```bash
   AGENT_CLI=mock MAX_ITERS=10 CLEAN_EVERY=1 bash harness/loop.sh
   ```

   You should see plan, work, one rejection, a retry, merges, cleanup, and then DONE.
6. Run it for real inside a sandbox (a VM, a dev container, or a spare machine), with a spend cap on the agent account:

   ```bash
   AGENT_CLI=claude MAX_ITERS=60 bash harness/loop.sh
   ```

## Requirements

- Git
- Bash
- Python 3 (the loop uses it to read usage-limit messages)
- For a real run, one of: Claude Code (`claude`), Codex CLI (`codex`), or the Cursor CLI (`agent`)
- For a mock run, none of those CLIs
- Whatever tools your own `scripts/verify.checks` commands call, once you add them

Names the harness reads from the environment are listed, without values, in `.env.example`. The loop does not source `.env`. Export the knobs in the shell.

## Optional: Jev (TypeSafe System One) judgments

`harness/jev.sh` sends a state and typed questions to TypeSafe System One and prints the judgment. It does not edit files. You can call it on its own:

```bash
harness/jev.sh test              # one canned request; prints the judgment only
harness/jev.sh < request.json    # raw System One body on stdin; prints JSON
```

`TYPESAFE_API_KEY` comes from the environment, or from that one assignment in a gitignored `.env` when the variable is unset. The key must never be committed. `JEV_MODEL` defaults to `jev-latest`. `TYPESAFE_API_URL` defaults to `https://api.typesafe.ai/v1/systemone`. Anyone who tunes `JEV_CONTINUE_THRESHOLD` can pin a model version, for example `jev-1.14.0`, so the threshold does not drift when the `jev-latest` alias moves.

The loop asks one noul question, "Does this project still need more building to meet the intent in SPEC.md? Y/N.", after a merge, when the planner writes DONE, and when the iteration cap is hit. A noul below `JEV_CONTINUE_THRESHOLD` (default `0.5`) means likely done. Anything at or above it means unfinished. The state is assembled in this order and trimmed from the bottom to `JEV_STATE_TOKEN_BUDGET` (default `24000` tokens, about four characters each, under the 32k state-plus-question limit): `SPEC.md`, the board and the latest evaluator verdict, the latest `verify.sh` result, a code outline, then `git diff --stat` since the previous check. `harness/outline.sh` lists tracked source paths and signatures with doc comments, not function bodies. The outline shows what exists. `scripts/verify.sh` is what says whether it works.

`JEV_MODE` defaults to `log`: the verdict is recorded and the planner's DONE still stops the loop. `enforce` lets Jev affect that stop. `JEV_DONE_AUTHORITY` defaults to `both`.

- `both`: stop only when the planner says DONE and Jev agrees. If the planner says DONE and Jev says unfinished, the planner gets one replan that includes the verdict. A second DONE stops and records the disagreement in `.factory/logs/jev-final.txt`.
- `planner`: Jev only logs. The planner's DONE stops the loop.
- `jev`: Jev decides after each merge. The planner's DONE is advisory. Jev still cannot stop while planned tasks are open.

In every authority, log mode only records the verdict. A missing key or a Jev error falls back to the planner. `JEV_GATE=off` does the same. The check never merges work that failed `scripts/verify.sh`.

Hitting `MAX_ITERS` writes `.factory/logs/jev-final.txt` and prints `likely done` or `unfinished` with the noul. `JEV_EXTEND_ITERS` (default `0`) can grant one extension of that many iterations when mode is `enforce` and Jev says unfinished. The next cap writes another final verdict and does not extend again.

Set `JEV_MOCK_NOUL` (for example `0.2`) to answer without a network call. Mock and CI runs should set it. A mock run that does not set it does not call Jev.

## The loop

Judgment stays in the agent. Mechanics stay in bash.

| Role | When it runs | Reads | Writes |
|---|---|---|---|
| spec-interview | You, once, before the loop | your idea | `SPEC.md`, stack notes in `AGENTS.md`, `scripts/verify.checks` |
| planner | Whenever the todo column is empty | spec, progress, handoffs, reviews | 3–8 task files, a rewritten `PROGRESS.md`, or `DONE` |
| worker | One task at a time, on branch `task/<id>` | that task file | code, tests, a handoff |
| evaluator | After `verify.sh` passes | task, handoff, diff | a review whose first line is `VERDICT: PASS` or `VERDICT: FAIL` |
| cleaner | Every `CLEAN_EVERY` merges (default 3) | the recent diff | small refactors, reverted automatically if checks fail |

`harness/loop.sh` is the only thing that commits, checks out, merges, or pushes. Agents are told not to run git. Pass or fail is the first line of the review file. The loop does not interpret the prose under it.

Three kinds of instructions stay apart so the same board can move between tools:

| Kind | What it is | Where |
|---|---|---|
| Rules | Facts and "never do X" for every agent | `AGENTS.md` (`CLAUDE.md` imports it) |
| Skills | The procedure for one role | `.agents/skills/<role>/SKILL.md` |
| Harness | Steps that must happen the same way every time | `harness/*.sh`, `scripts/verify.sh` |

If a mistake would be catastrophic, or the step is mechanical, it belongs in bash.

## How a run stays portable

1. One rules file. Codex and Cursor read `AGENTS.md`. `CLAUDE.md` contains only `@AGENTS.md`, which Claude Code imports.
2. One skills folder. `.agents/skills/` is the source of truth. Setup symlinks it for interactive sessions. The loop does not depend on that: every prompt says to read `.agents/skills/<role>/SKILL.md`.
3. One adapter. `harness/agent.sh` is the only file that names a vendor CLI. Switch with `AGENT_CLI=claude|codex|cursor|mock`. Model selection follows that CLI.
4. State is files plus git. The board is `.factory/` (gitignored). Stop a run, change `AGENT_CLI`, and continue. Nothing the loop needs lives in a vendor session.

Model selection is per CLI. `CLAUDE_MODEL_<ROLE>`, `CURSOR_MODEL_<ROLE>`, and `CODEX_MODEL_<ROLE>` set the model for that CLI. `<ROLE>` is `PLANNER`, `WORKER`, `EVALUATOR`, or `CLEANER`. A Claude run reads `CLAUDE_MODEL_*`. A Cursor run reads `CURSOR_MODEL_*`. A Codex run reads `CODEX_MODEL_*`.

`MODEL_<ROLE>` is a shared override. The adapter uses it when the id belongs to the active CLI. A known id from another CLI is translated to the counterpart for this CLI:

| Exported id | Claude receives | Cursor receives |
|---|---|---|
| `grok-4.7` | `sonnet` | `grok-4.7` |
| `composer-2.5` | `haiku` | `composer-2.5` |
| `grok-4.5` | `haiku` | `grok-4.5` |
| `sonnet`, `opus` | the same alias | `grok-4.7` |
| `haiku` | `haiku` | `composer-2.5` |

`sonnet` and `haiku` are aliases Claude Code accepts. A namespaced value is chosen first and then adapted the same way, so a Cursor id in `CLAUDE_MODEL_*` becomes the Claude alias above. Any other id from a known family (`grok-*`, `composer-*`, `claude-*`, the aliases above, `gpt-*`, `codex-*`, and `o1`-style ids) is replaced by that role's default on the active CLI. An id outside those families is passed through. Codex keeps its own family. For any other family, Codex omits `--model` and uses its own default.

With nothing set, Claude uses `sonnet` for the planner and evaluator and `haiku` for the worker and cleaner. Cursor uses `grok-4.7` and `composer-2.5` for those roles. Export the per-CLI variables, then change `AGENT_CLI` in the same shell. Each run uses the variables for the CLI it starts.

CLI flags change often. If a run dies instantly, open `.factory/logs/`, check `<cli> --help`, and fix the matching line in `harness/agent.sh`.

## Checks and the tamper gate

`scripts/verify.sh` is the pass/fail gate. A fresh fork passes and prints a notice, because no stack is configured yet:

```bash
./scripts/verify.sh
```

Pass a base ref to also run the tamper check:

```bash
./scripts/verify.sh origin/main
```

Protected paths are `scripts/verify.sh`, `tests/acceptance/`, and `scripts/verify.checks`. A branch that edits them relative to the base ref fails before review. A diff that adds `.skip(`, `.only(`, `xit(`, `xdescribe(`, or `@pytest.mark.skip` fails the same way. Agents may run the script. They may not weaken it.

Project commands live in `scripts/verify.checks`, one per line. Blank lines and `#` comments are ignored. Copy `scripts/verify.checks.example` and uncomment a stack, or write your own. Commit that file on the base branch before the loop starts, so task branches cannot replace it. An unknown base ref is an error. The tamper check does not silently skip.

Human-written acceptance tests belong in `tests/acceptance/`. See `tests/acceptance/README.md`. The kit ships no product tests. Harness regressions (model selection, the source allowlist, and shellcheck) live in `tests/harness/check.sh`. Run `bash tests/harness/check.sh` from the repo root. `shellcheck` has to be on `PATH`.

## What stays out of git

| Path | Why |
|---|---|
| `SPEC.md` | The spec you are writing. `templates/SPEC.md` is the blank form and is tracked. |
| `.factory/` | Tasks, handoffs, reviews, logs, and progress. The loop recreates the board. |
| `.env` | Local secrets and machine-specific variables. `.env.example` lists names only. |

The ignore file is an allowlist. Markdown, `LICENSE`, `harness/`, `scripts/`, `tests/acceptance/`, `tests/harness/`, and the skill symlinks are tracked. Common source is tracked too, so `git add -A` keeps Python (`.py`), Go (`.go`), Rust (`.rs`), TypeScript (`.ts`, `.tsx`), and JavaScript (`.js`, `.jsx`). Manifests such as `package.json`, `pyproject.toml`, `go.mod`, and `Cargo.toml` stay untracked until you un-ignore them. A commented TypeScript + Vite example is in `.gitignore`. `.env`, `.factory/`, `/SPEC.md`, virtualenvs, `__pycache__/`, `node_modules/`, and `dist/` stay ignored.

## Steering while it runs

| Symptom | What to do |
|---|---|
| Tasks bounce between worker and evaluator | The task is too big or too vague. Split it in `.factory/board/todo/`, or add a clearer Notes section. |
| Tasks land in `.factory/board/blocked/` | Read the handoff in `.factory/handoffs/`. Fix `SPEC.md` if the spec contradicts itself, delete the blocked task, and let the planner run again. |
| The evaluator passes broken work | Add the failure as a rule in `.agents/skills/evaluator/SKILL.md`. |
| The same mistake shows up on many tasks | Add one line under "Learnings" in `AGENTS.md`. |
| The agent builds something you did not ask for | Add it to "Out of scope" in `SPEC.md`. |
| The planner stops without DONE | It has questions. Read "Questions for human" in `.factory/PROGRESS.md`. |
| You want an empty board | `bash harness/reset.sh`. Code on the current branch stays. |

Knobs: `MAX_ITERS` (default 40), `MAX_ATTEMPTS` before a task is blocked (3), `CLEAN_EVERY` merges (3), `AGENT_TIMEOUT` seconds per agent run (5400). When a role's log says the account hit a usage limit, the loop sleeps until the reset time printed in that log and runs the same role again. The wait is not a failed attempt.

Check a live run with `tail -f .factory/logs/loop.log` and `cat .factory/PROGRESS.md`.

## Going parallel

Do this only after the single loop runs cleanly. The roles, skills, and task format stay the same. Only the harness changes:

1. One worktree per worker: `git worktree add ../w1 -b task/T-004 main`.
2. One shared board at an absolute path every worktree uses (`FACTORY=/absolute/path/.factory`). A worker claims a task with `mv`. On one filesystem, `mv` is atomic.
3. Separate processes for workers, one or two evaluators, one planner, and one cleaner.
4. Merges stay serialized. Only evaluators merge to the base branch, behind `flock .factory/merge.lock`.
5. Add workers only while tasks stay independent. If several workers fail on the same broken thing, fix the task split first.

The parallel layout is not a script in this repo. The single-agent loop is `harness/loop.sh`.

## Files

```
AGENTS.md                         rules for every agent
CLAUDE.md                         @AGENTS.md, so Claude Code reads the same rules
LICENSE                           MIT
.env.example                      environment names the harness reads, no values
templates/SPEC.md                 blank spec (tracked)
SPEC.md                           your spec (gitignored; setup copies the template)
.agents/skills/*/SKILL.md         spec-interview, planner, worker, evaluator, cleaner
.claude/skills  .cursor/skills    symlinks to .agents/skills
harness/loop.sh                   the orchestrator
harness/agent.sh                  the only vendor adapter (claude / codex / cursor / mock)
harness/jev.sh                    optional TypeSafe client and keep-building check
harness/outline.sh                signatures of tracked source files, no bodies
harness/mock_agent.sh             fake agent for testing the loop
harness/setup.sh  reset.sh        seed the spec and the board; wipe the board
scripts/verify.sh                 tamper check plus the stack hook
scripts/verify.checks.example    commented TypeScript + Vite, Python, Go, and Rust checks
tests/acceptance/                 protected human-written tests (none shipped)
tests/harness/check.sh            kit regressions, including shellcheck
.factory/                         runtime board (gitignored)
```

## License

MIT. Copyright (c) 2026 LordOfTheTrees. See `LICENSE`.
