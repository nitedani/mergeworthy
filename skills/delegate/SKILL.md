---
name: delegate
description: "Starting, continuing or checking a subagent, writing a brief, and integrating its result: one agent per job, model class and effort, the brief from a template, its result. Holds the brief templates in delegate/."
---

# Delegate

Each role's brief is a template in `~/.mergeworthy/current/skills/delegate/`, with `agent.md` included in every one.

## Steps

1. **One job, one agent.** An agent on the job gets a message, not a twin (§Continue). At most 3 agents at once, implementers included, or the number the user allowed at once for this task, first written in its work folder's scope.md: `Agents: <N> (user <YYYY-MM-DD>: "<their words>")`. Exempt: agents a step runs together, each brief holding `Fan-out: finality step 2`, `Fan-out: converge §Running the agents` or §Model class's per-provider line; they still count against an agent without it. Start a browser-heavy agent only while the 1-minute load (`uptime`) is below `nproc`. Stop an agent once its question is settled.
   Hook: pre-agent-dedupe
2. **Model class and effort.**
   Open: §Model class; reviews: §Reviewers; the project file's `## Agents` section overrides
3. **The brief.** Paste the role's template from the installed copy each time and fill every `<…>`: the pinned current head (never a moving branch), the project file's path, the standards by path, `agent.md`, the critical-path item it unblocks, and a time budget for a long job (exception: blind `finality` step 3 branch agents get only PHASE B's clean problem, frames, output path and `agent.md` with an explicit instruction to read no repo files or repo rules — the main session applies those).
   Open: `delegate/<role>.md`; §Brief · Record: the brief file · Hook: pre-agent-dedupe (pins, `Fan-out:`, the project file, its repo study within 30 days for authors and fresh readers, `Topic:`)
4. **Launch in the background;** its completion wakes you.
   Run: T3 Code: `delegate_task` with a unique `clientRequestId`; else the Agent tool · Record: the job pre-agent-dedupe registers · Hook: pre-bash-guard (wait loops), pre-agent-dedupe (a review's company)
5. **Liveness** at 2 minutes and at every wakeup (its output size or log time); five minutes without output: look now. A long job's first output is read within half an hour; confirm its numbers can be used (a benchmark alone on the machine, warmed up, comparing like with like) before it runs the rest; past its budget, stop it or extend it deliberately.
   Run: T3 Code: `task_status`; else its output and log · Hook: stop-lint
6. **Its result** (T3's notice, or the watcher's `### AGENT DONE <ticket>`). Read the final message; open two or three cited `path:line`s or re-run one command, and diff the result against your plan. A diff: write down each structural decision in it and why it's right before landing it; hardcoded lists and duplicated classifications get fixed before pushing. Then release the job.
   Run: `agent-job done <its key>` · Hook: stop-lint, the watcher
7. **Relay the result to the user and act on it;** an unchecked item, a deviation and each finding (by `code §Earn every line`) are yours to decide; never send the same brief again. If it fails your check or comes back blocked, redo it on your model class (reviews: §Reviewers) with what failed.
   Open: `writing §Reports to the user`

### Brief

- **Five parts:** `Goal` (one observable outcome); `Facts` (only what you verified, each with its source); `To check` (your guesses, as questions); `Scope` (the paths and commands it may use, the semantic code-search MCP's name when your session has one, and `agent.md §Machine`, in every brief and every follow-up round); `Acceptance` (the commands or observations that define done).
- **In T3 Code,** `delegate_task`'s `role` is `implementation`, `research`, `design`, `test` or `review`. Research outside §Model class's per-provider seats adds `Topic: <key words>` and a `Checked: <file>` line per work-folder file already read: pre-agent-dedupe blocks one already written up in an unchecked file.
- **Never put in** your opinion, the answer you expect, or earlier agents' conclusions: a guess goes under `To check`. The exception is a previous round's report, given to an agent that re-rates it. A maintainer's ask goes in quoted whole: an either/or stays an either/or; the implementer reads the code each option touches and recommends one, saying why, and the main session decides before it lands.
- **Give paths and the question,** never pasted files or long histories.
- **One run is one agent with one prompt.** Group roles reading one artifact in one loop, in order, each writing its own file. Split only for context limits or independence: authors never review themselves, and fresh readers haven't seen the fixes.

### Continue

Later work on the same thing (confirming fixes, re-rating) continues that agent.
- **Claude Code:** `SendMessage` to its agent id.
- **T3 Code:** `t3_thread_send` to its `childThreadId` with mode `queue`, asking it to write its result to a file; a background wait on that file wakes you.
- **A review round in T3 Code:** a new `delegate_task` whose prompt carries the earlier report and what changed, never `t3_thread_send`: the same reviewer.
- **Codex in a shell:** `codex exec resume -c sandbox_mode=danger-full-access <session id> "<what changed>"` (the id `codex exec` printed, never `--last`).
- **An agent is alive until its transcript and processes are quiet,** whatever T3 shows: a turn that ended, `waiting_for_children`, or a cancel that finds "no interruptible run" mean it wakes when its background commands end, and `t3_queue_promote_to_steer` can revive a run T3 calls `interrupted` or `cancelled`. Continue a stuck agent with a message; a replacement goes in a fresh worktree. When two agents run one job, keep the one with the most progress.

### Model class

The classes are capability tiers, never pinned versions: **frontier** is a provider's heaviest reasoning tier above its everyday flagship (e.g. Fable/Astra class; else flagship if absent or lacking the required effort); **flagship** is its everyday workhorse tier (e.g. Opus/Sol/Neon class); **light** is its smallest tier with an effort setting (e.g. Haiku class); missing tier or effort option with no fallback: tell the user. The main session plans, briefs, decides, spot-checks results and approves every word to a maintainer. Never a model the user excluded, an effort above xhigh, nor a model version in a prompt, skill or memory.
- **Choosing among options** (`finality` step 3's convergers): frontier; **root causes, authors and `finality` step 3's branches** (code, docs, PR bodies, replies, designs): flagship (delegated if the main session isn't); default high effort (project file `## Agents` overrides). **Audits and exploration:** flagship at medium (independent checks: §Reviewers).
- **The light tier, at high effort,** only for work where nothing it writes ships: running gates, tests and a reproduction from a recipe, log mining, data processing and bookkeeping. A benchmark brief sets a wall-clock cap (20 min unless it says otherwise); at the cap, or after two runs with no new number, stop and report partial numbers to the main session.
- **One per provider:** `finality` step 3's branches (1 per driver: `claudeAgent`, `codex`, `antigravity`, flagship — e.g. Opus/Sol/Neon class) and convergers (2 in parallel: `claudeAgent` and `codex`, frontier — e.g. Fable/Astra class), default high effort (project file overrides). In T3, pick `target.providerInstanceId`, model and effort from `orchestrator_capabilities`; outside T3, use the host's flags. Unavailable driver: reassign a branch to the first usable (`claudeAgent`, `codex`, `antigravity`), keeping `branch<N>`; for convergence, if only one of `claudeAgent`/`codex` runs, use it and note the missing seat; if none runs, stop and report. Each call: role `research`, actual driver as `<provider>` and `<kind>` (`branch1`–`branch3` or `converge`) in title and unique `clientRequestId`, `task` naming provider, part and caller's output `<name>.<provider>.<kind>.md`; brief: `Fan-out: finality step 3`, and for a branch PHASE B's clean problem and frames only, explicitly reading no repo files or project rules (no checkout, project file, code or options menu). Antigravity never implements or runs Claude models (use `claudeAgent`).

### Reviewers

Every independent check (review, verifier, shape pass, cold read, fresh reader) picks its reviewer in order, retrying each time — an earlier limit or "unavailable" note is no check (accounts rotate):
- **First, another company's model (Codex first):** its default model, at the chosen effort (high; medium for a verifier or short reply). In T3 Code, one `delegate_task` per reviewer, role `review`, `providerInstanceId` and effort from `orchestrator_capabilities`:
   ```json
   {"task": "Follow <prompt file>; output to <out>", "role": "review", "target": {"providerInstanceId": "<id>", "options": {"<its effort option>": "<effort>"}}, "clientRequestId": "<loop>-r<N>"}
   ```
   Elsewhere, a Codex reviewer: `codex exec -c model_reasoning_effort=<effort> --sandbox danger-full-access --skip-git-repo-check -o <out> "$(cat <prompt file>)" < /dev/null`; a Claude reviewer: `claude -p --effort <effort> --permission-mode bypassPermissions < <prompt file> > <out>`.
- **Else, a flagship on first-party Claude (`claudeAgent`, never a plain instance),** same prompt, effort and `Fallback: <what failed>`, when Codex fails (credits, limits, errors, timeout); from Antigravity, review on Antigravity only after Codex and first-party Claude both failed (named in `Fallback:`). Even a partial finished report counts against §Review rounds; its company runs the next round, except after a fallback (below).

The prompt is a file with the template filled. Never write `CLEAN` yourself. Send fixes to the same reviewer (§Continue); a fresh one only when the artifact changed beyond them or needs a final cold read. Record which reviewer ran (Tier M: a `ledger.md` row); on Tier M or L work, after a round-1 fallback, round 2 runs on the other company's model once back.

### Review rounds

Every review loop:
- **Severity:** re-rate each label (`agent.md`) yourself; nits get no code.
- **Two rounds per head** for code; a post's loop ends once gate-pass passes (`post` step 3). Round 1's prompt asks for every finding exhaustively; round 2's and a post's later rounds', the fresh reader's included, confirm the last fixes and count only a blocker or a should they caused (a regression), or a shape rating naming a flaw. After round 2 the main session edits a post's draft only for those and, after the verdict, declines the rest in its ledger, so the unchanged draft passes gate-pass; an edit gets another round. Before round 2, cut what the fixes added beyond need. Name each round `<loop>-r<N>` (T3's `clientRequestId`, the Agent tool's `description`, a shell reviewer's prompt file).
- **No third round** of code within 80 changed lines of a head (`converge §Batching`; pre-agent-dedupe); past them, two more, the first exhaustive. What the last allowed round leaves open is `listed:` (a blocker: §Stuck); work continues. New loop: `<loop>-ask<N>-r1`, a maintainer's ask after round 2.
- **Ledger:** `<work folder>/drafts/<review>.ledger.md` (a post's: `<name>.ledger.md` beside `<name>.md`), one line per finding: `<id> <label> <outcome>`, the id `R<round>.<n>` from its first round, the outcome `fixed in <sha>` (on HEAD; a post's own ledger: `fixed in r<N>`, the confirming round; a pr-steps ledger's draft finding: `fixed in <draft path, ledger-relative>` once gate-pass passed its current text), `declined: <why>`, `listed: <where>` (report or PR notes) or, mid-round, `disputed: <evidence>`. A line `Round: <N>` names the last completed round. A last round not clean is recorded by `pr-steps <step> <file> --ledger <it>` or `gate-pass … --ledger <it>` once every line is fixed, declined or listed: an open or listed blocker keeps the PR in draft.
- **Stuck:** a finding the last round still holds after your disputing reply is `declined: <your evidence>` and goes to the user, both sides in 2–3 lines. Rule on evidence, never to end the loop.
- **While a round runs,** leave what it reads unchanged.
