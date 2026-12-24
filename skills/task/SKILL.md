---
name: task
description: "Load first for any multi-step or GitHub task, and for an `/ai` or `/agent` command: triage, scope, the project file, the watcher, then the skill for the deliverable."
---

# Task

From a request to the skill that delivers it. Each step names what to open or run and what it leaves behind (its record); the hooks named check that record.

## Steps

1. **Read the task and every link in it,** recursively: issues, PRs, review comments, commits, CI. Pull the default branch. Look for open PRs and other sessions' work folders on the same thing.
   Run: `gh issue view`, `gh pr list --state all --search "<keyword>"`, `ls -d ~/.mergeworthy/work/*/ ~/*-work/`
2. **Triage.** Write `Tier: <0|S|M|L>, because <signals>` as line 1 of `<work folder>/scope.md`, and in your first report. Count every PR and repo the work has had so far, not only today's ask: two or more independently maintained repos make it Tier L. Re-triage when the deliverables or open decisions change, and say so.
   Open: §Tiers · Record: scope.md line 1 · Hook: pre-design-gate, pre-bash-guard
3. **Scope.** Write each ask and link as a scope.md checkbox, at the start and whenever the user adds one (a small-PR ask also as `Minimal: <user's words>`); under them, the critical path: the goal's open items, in order. Dropping or deferring one, also when a later instruction seems to replace it, needs the user's OK first: ask in one line whether that item holds. A goal or standing order the user states for a repo also goes, when said, quoted and dated, to its project file's **Maintainer preferences**.
   Open: §Scope · Record: scope.md · Hook: stop-lint, pre-bash-guard
4. **The project file and its study.** Read `~/.mergeworthy/projects/<owner>/<repo>.md`. Missing, or its `## Who decides` links no repo study whose first line `Studied: <ISO date>` is within 30 days: run §Repo study now (it fills the project file's missing sections and keeps its lines), and say so in your report. Else start `project-learn list <the repo's URL> > <work folder>/learn-<repo>.txt` as a background job and go on; when it ends, sort its lines by §Project file, then run its last line's command after `# read whole:`; over 20 lines, or a project file over its cap: `delegate/learn-sort.md`, in the background.
   Open: §Project file; §Repo study · Record: the file · Hook: pre-agent-dedupe (a brief for that repo names it)
5. **The watcher.** Unless the plugin's `watcher` option is `off` (§Files): `gh-watch-start <work folder> <owner/repo>`, then arm the Monitor it prints, if any (one watcher: never T3's `watch_pull_request`). Every thread you open or post in joins it (the hooks add it).
   Record: `threads.txt`, `repos.txt` · Hook: pre-bash-guard (no issue or PR in a repo no watcher covers), stop-lint (nothing waking you after a post)
6. **Prior art and precedent.** Tier M or L, or any new API: research into `<work folder>/prior-art.md` (at least 10 searches and 20 pages read, relevant code and docs of each user-named project in full, peers and upstream at pinned versions; before concluding "none exists", search outside the vendor's repo for third-party packages); use their approach where it fits. Before a release, migration, or task done 5+ times before: `<work folder>/precedent.md` from up to 5 recent instances (messages, bumps, tags, commands, order) and follow their common sequence; if none exist, they conflict, or you deviate, ask with a recommendation.
   Record: prior-art.md, precedent.md · Hook: pre-design-gate (Tier M/L: no code before prior-art.md)
7. **Tier L: the umbrella issue** and its Decisions comment, before the first PR, through `post` with `--kind tracker`; write `owner/repo N` to `<work folder>/umbrella.txt`.
   Open: §Umbrella · Record: umbrella.txt · Hook: post-lint `--kind tracker`; the watcher's `### TRACKER STALE`
8. **Memory.** Work that spans a compaction or a day: `memory-prep init <work folder> <T3 thread id>` once, from your checkout (the id from `t3_thread_list`; skip outside T3 Code).
   Record: memory.md · Hook: session-memory, stop-lint
9. **Go to the deliverable's skill:** a change or a takeover → `pull-request`; a design question or proposal → `design`; a comment to answer → `reply`; a review of someone else's PR → `review`; an issue → `open-issue`; docs alone → `docs`; a plain answer or research (Tier 0) → answer it by `writing §Reports to the user`. Each agent and PR you start names the critical-path item it unblocks (`delegate` step 3).
   Hook: pre-skill-gate
10. **Finish:** the final report walks scope.md's checkboxes.
   Open: `writing §Reports to the user`

### Tiers

| Tier | Signals | Records |
|---|---|---|
| **0: Answer** | An answer, research or a review; nothing to change. | scope.md |
| **S: Single fix** | One bounded fix in one repo, expected behavior already clear. | scope.md; the PR body is the record of what the loops found, true of the final head |
| **M: Feature or set** | A new capability, a changed public contract, several change units, or open behavior questions. | scope.md, ledger.md, prior-art.md, decisions/*.md |
| **L: Program** | Changes across two or more independently maintained repos. | Tier M, plus the umbrella issue |

The tier changes the records, never the steps: every PR runs `converge`, a small fix by its §Small fix.

### Scope

- **User decisions stay decided.** Mark a setting or design the user decided where it lives (`# user decision <date>: <what, why>`); a session that never saw the decision reads the marker, not the chat. If you find a problem with it, keep it and report the problem with evidence. If a recorded decision turns out not to work, ask with the blocker's evidence and your recommendation before building the alternative.
- **A broken premise** (e.g. "one PR per item" when the items depend on each other): say so with a recommendation before acting.
- **Read an instruction for its purpose, not its letter:** restate in your next reply what it covers and the nearest thing it leaves out ("reference" is not "import"), and ask only when that edge isn't clear.

### Files

The work folder (`~/.mergeworthy/work/<task>/`, the task's checkouts inside) holds, each with the step that writes it:
- `scope.md` (steps 2–3); `ledger.md`, Tier M: one row per event (time | unit | event | head SHA | result): each pass, round, fix with its commits, gate run with its exit code, push and CI result; answer every status question from it, skipped steps included.
- `drafts/<thread>/` (`post` step 1); `maps/`, `decisions/` (settled decisions only), `design/` (`design`); `prior-art.md`, `precedent.md` (step 6); `memory.md` (step 8).
- The watcher's files: `events.log` and your `events.cursor` (`reply` step 1), `threads.txt`, `repos.txt`, `umbrella.txt`, and `waiting-on.txt`: each thing a PR of yours waits on, as `<owner/repo#N> -> <dependent>: <what to do>`, also in that PR's notes table.
- **The owed lists,** each cleared only by the thing named:
  - `replies-owed.md`: every comment you answer (the watcher writes it). Cleared by `done: <reply URL> <what changed>`, or `done: 👍 <comment URL>` for a reaction alone; a holding reply makes it `holding: <reply URL> <ETA as an ISO time>`; while a drafter works, `drafting: <comment URL> <ETA>`.
  - `proposals-open.md`: every "OK?" you ask, and every promise you post as `PROMISED <thread>: <what> (<draft file name>)`. Each new maintainer comment is checked against it first. Cleared by the commit or link that delivers it.
  - `questions-owed.md`: each user question that needs work, with an ETA. Cleared by `done: <where you answered it>`.
  - `defects-open.md`: each unfixed defect in an open PR's own diff, as `<owner/repo#N>: <the defect>`; before its next push or ready, also a row of its body's notes table (`writing §Forms`): Note `<the defect>`, Kind bug, Blocks merge yes. Cleared by rewriting the line `fixed in <sha>: <the line>`, and the row's Next `fixed in <sha>`.
  - **A promised time** (an ETA, a PROMISED line's time) may move once. At the second, push what exists, marked not final, and say what remains, never a new time.
- Log and artifact names include a unique pass ID; never overwrite another pass's file.
- **Deleted when done:** disk-sweep's `w-done` (`docs/mechanisms.md`) removes it once the thread `t3-thread` names (else `t3-gone`) is deleted in T3; a settled or archived thread keeps it; with none or an open one, 8 days after `retired` (none with the watcher off) if only watcher files changed. Live processes/agents, edits within a day, or borrowed worktrees keep it (`~/.mergeworthy/work-kept.md`). It never deletes a `~/*-work/` folder, and never runs off Linux.

The plugin's options (`/plugin` → mergeworthy → Configure options; an environment variable `MERGEWORTHY_<KEY>` wins): `badge` (`on`, `off`, or `auto`: only when the posting account is not a bot), `merge` (`reviewer`: never merge yourself), `watcher` (`off`: no watcher).

### Project file

`~/.mergeworthy/projects/<owner>/<repo>.md`, the one per-repo file: how the repo works and what its maintainers taught you, beyond its `AGENTS.md` / `CLAUDE.md`. Default branch: `<base>`. Keep each section to what an agent would get wrong; delete an empty one; update an entry instead of adding a near-duplicate, and delete one a later change contradicts. At most 2500 words (`wc -w`), since every agent reads it whole. Past that, pre-agent-dedupe refuses briefs but `delegate/learn-sort.md`'s: condense it by the rules above, moving quotes into the study (§Repo study). Only step 4 runs `project-learn mark`.
- **Gates:** the commands that must exit 0 before a PR, where to run them and how long they take. Locales, if any. `Push: before gates` when a maintainer asked for pushes before the gates (`merging` step 1).
- **What already guarantees things:** validation layers, generated type shields, authorizers, schema constraints, each with its file and function.
- **Security surfaces:** what is publicly reachable, how auth is checked per call, rate limiting, where admin actions and secrets live, which changes are a team decision.
- **Issue tracker:** anything that makes `git log --grep <issue>` miss (a migrated tracker, different numbering in commits).
- **PR conventions:** labels, title format, required reviewers, changeset or changelog expectations, `Language: hu` for non-English posts.
- **Feature-scale precedent:** how bigger changes have landed before, with an example.
- **Running the app:** *Preflight*: one command checking all prerequisites plus non-root install commands. *Start*: an isolated copy disturbing nobody (compose override with dynamic ports) and readiness check. *Drive it*: URLs, test accounts, seed data, navigation. *Stop*: full teardown, after aborts too.
- **Who decides:** who merges PRs and who wrote most of each area, linking the repo study.
- **Docs voice** (`docs` step 1), **Agents** (a model class every agent for this repo uses; `Effort: <effort>` sets launches' `effort` (Codex: `reasoningEffort`)), **Conventions**, **Maintainer preferences**, **Recurring misses**, **What worked**: each line citing its evidence by short ref (`SHORT_REF`, bin/project-learn): an issue or PR `#N`, a GitLab merge request `!N`, then `/c<id>` comment, `/r<id>` inline comment, `/v<id>` review, `/n<id>` GitLab note (the URL fragment's number); a commit by its sha (7+); `owner/repo` in front for another repo's; the full links go in the study (`rules` step 6). A chat goal or order cites its transcript path and line instead.

### Repo study

Writes a missing project file from the repo's own record, every line quoted or linked:
- **The base and the gates:** the base branch from `gh repo view --json defaultBranchRef`; the gates from the CI workflows and package scripts; running the app from the README and contributing guide.
- **What already guarantees things, the security surfaces:** one `code_research` per section (`delegate/agent.md` §Code search), else read the code.
- **Who decides:** who merged the last 100 PRs and who wrote most of each area (`gh pr list --state merged --limit 100 --json number,author,mergedBy`; `git shortlog -sn origin/<base> -- <area>`).
- **What they ask for:** every review and comment those people left on the last 30 merged or closed outside PRs (`gh api repos/<owner>/<repo>/pulls/<N>/comments`, `gh pr view <N> --comments`), and what they said or did on our badged PRs and issues and in their reviews of others' PRs (`project-learn list <the repo's URL> --since <YYYY-MM-DD, 60 days ago>`; don't run the `mark` line it ends with), sorted into what they ask for, cut and rewrite, each cited, into the project file's sections.
- **The forms they merge:** the last 10 merged PR titles and the last 5 changesets or changelog entries, quoted, with the form each follows; their PR and bug-report issue templates as ``PR template: <path from the root>: `<heading>`, …`` (every heading, in order; a YAML form's fields as `### <label>`) and `Issue template:` alike, else `none`.
- The full study (the data and every quote) goes to `~/.mergeworthy/projects/<owner>/<repo>.study.md`, first line `Studied: <ISO date>`, then a `Learned: <time>` line that only `project-learn mark` writes, linked from `## Who decides`; the main session adds each fresh reader's "New to the study" lines to it (`converge` step 4).

### Umbrella

An issue titled `Tracking: <goal>`, plus one live **Decisions comment** on it, both edited in place through `post` (`--kind tracker`). Every line has a source link. Use the issue the user names, or turn the program's own issue (an audit, a plan) into the umbrella; open a new one only when neither exists. Every PR opened after it goes on it in the same step.
- **Body.** One sentence on what it tracks and what has to land, then `All decisions made so far: <Decisions comment link> (kept up to date).` Then sections by theme, each a checkbox list, one line per PR or issue: `- [x] owner/repo#N (merged, released in X): <what a user hit on main>. <why it's needed here>`. States: merged, not yet released, ready for review, in review, closed (struck through, with why). Work with no PR yet gets its own line saying what it waits on. Problems found later join the section their kind belongs to; never a section per round. No tables; long content goes in its own comment, linked.
- **Decisions comment.** `## Decisions`, then `Every decision so far, with its source. Kept up to date by editing this comment; the newest statement wins.`, then `### Process and requirements`, `### Agreed` and `### Open` (each open item with your recommendation). Each line ends with who said it and the link. No PR states.
- **Update both in the same step as every event.** A new decision strikes through, with its link, every older entry it replaces. A forward-looking line ("waiting on Y") names the event that removes it; remove it when that fires. Program-wide status lives only here; a PR body keeps only its own notes table. When a decision replaces a design, update every surface that still describes the old one (code, tests, types, docs, open PR bodies) in the same step.

### Dispositions

One disposition per defect. One a user or maintainer reported, one the goal's run fails on, the user asks for, or a clean-cut bug is fixed: in the code this change edits (the functions it changes), here, as its own commit (until then a line in `defects-open.md`); outside it, a PR opened now (on the umbrella if there is one), or an issue (`open-issue`) only when there's no umbrella and the defect is unrelated. A clean-cut bug is one a user hits in ordinary use, plainly wrong (a crash, an error, a wrong result), with a small fix at its cause, in the user's own repo or one whose project file asks for such PRs. A self-found defect (one we found ourselves that isn't clean-cut: an edge case, hardening, "could be better", a change argued into a fix) is fixed the same way, in the code this change edits; outside it, it is one line in the report to the user (what, where), and no commit, PR, issue or scope.md item, unless it is a gap in how an API the goal ships behaves (an unguaranteed order, lifetime, silent loss, missing wait or asymmetry): that is a critical-path item in scope.md with a finality pass, wherever its code lives, never excused by `main` or a workaround. One that changes what users see in a repo the user doesn't own, and the owner's product decision, are decision blocks as `code §Owner code and authority` says.
- **"A separate PR" means started now,** alongside. A PR that replaces another closes the old one, with a link, in the same step.
- **Upstream:** find the fix and where it belongs; PR it, else an issue. A declared support range (`engines`, peers) is its maintainer's: change it only on a `Basis:` (`pull-request` step 5), as a request; else state its cost in our PR.
- **A sibling of the defect this change fixes** (`pull-request §Rating`) is fixed in it, a public API change included, stated in the PR.

### Drive

Each time you are woken (a Monitor event, an agent's notice, or the scheduled check), the first critical-path item of scope.md (Tier L: the umbrella) is the only work until it is done or waits on someone else: the code, the PR, or the reply that converges its thread. Only then side work starts, and only what the user asked for, a reported defect or a clean-cut bug (§Dispositions); back to the critical path when it moves.
- **Never stall.** While any wait exceeds 10 minutes, at least one other item of the user's is in flight; if none exists, say why. A long job gets a Monitor on its failure signals (its process exiting, errors, no progress), not only a completion notice.
- **A hold names the signal that lifts it** (a usage limit's reset time, a release) and a Monitor on it; when it fires, resume without asking. Re-arming the watcher's Monitor doesn't count as resuming the held work. After a usage limit, resume each agent it stopped through its own thread.
- **A tool result saying the user doesn't want the action,** with no message from the user after it (only a notification), is the harness cancelling the call: re-run it.
- A pending task whose condition is met is done now.
