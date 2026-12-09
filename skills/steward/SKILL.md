---
name: steward
description: "\"steward\", \"run the steward\": one on-demand pass over what GitHub owes, this machine's sessions and the PR metrics, then rule changes from the evidence and a report; only its posts' watcher left running."
---

# Steward

Before posting, `gh-watch-start <S>/live <owner/repo>`, all a pass leaves running. Its folder `<S>` is the first word of `~/.mergeworthy/steward`, else `~/.mergeworthy/work/steward/`. Run every command from `<S>`: where that file names it, that makes you the steward (`rules` step 2). Read only this machine's files, and GitHub through `gh`. Mergeworthy changes, `<S>/inbox.md`'s lines and open nitedani/mergeworthy issues included, ship as PRs (`Closes #N`) you merge once ready, their worktrees inside `<S>` (`rules` steps 3–4, then `pull-request`, never `rules` step 5's push), at most 3 a pass.

## Steps

1. **What came since the last pass:** one watcher round; while a daemon watches `<S>`, its `events.log` past `events.cursor` instead. Watchers in `<S>` except `<S>/live` only log: no 👀, owed reply or wake, but a new nitedani/mergeworthy issue: fix it then. Sort new MAINTAINER REVIEWs in `<S>`'s `events.log` files, and each `sort` line of `steward owed`, by `rules` step 6 (a MAINTAINER COMMITS copy only logs: the PR's session answers it); report the rest under its session or user.
   Run: `steward round <S>`; `steward owed` · Record: each `events.cursor` in `<S>`
2. **The numbers:** first-pass acceptance and corrections per merged PR are the goals; hours to merge and tokens, guardrails.
   Run: `steward metrics <S>` · Record: `<S>/metrics.jsonl`
3. **Why:** the items are the asks `steward metrics` listed, each session log with its owner turns and each feedback memory file `steward sessions <S>` lists, and, from the metrics table, with their threads and sessions, the 3 slowest merges, the 3 with most corrections, each closed one and the 3 last settled with `first_pass` true in `<S>/metrics.jsonl`. Research agents, 5 items each, at most 3 at once, write one line per correction or rework: `<skill-gap|rule-ignored|project-taste|hook-bug> <cause> <path:line or URL> <short quote> <line followed or lacking>`.
   Open: `delegate` §Brief (role research: the items as Facts, this line format as Acceptance, a `Topic:` line, then `delegate/agent.md`) · Record: `<S>/causes-<date>-<agent number>.md`
4. **Change what the evidence shows,** tallying the full window (`frequency × scope × blast radius`, never recency) with the asks' causes first: a cause cited from two sessions or PRs, or a skill-gap any repo would hit, edits the skill line it names; project-taste goes in its project file, no PR; a hook change only for a hook-bug or a written rule a command can check broken in two sessions. One of the pass's 3 PRs is kept for the skill text of the most repeated cause. A removal, at most 2 a pass: a hook or check `steward fired` names as a candidate, or text another skill already says (keep one, point to it). Each PR names the metric it should move (a removal: the one it protects) and quotes short excerpts only, no secret, email or path outside `~`.
   Run: `steward fired` · Record: `<date> <PR URL> fix|removal <metric> <value now> → <expected>` in `<S>/changes.md`
5. **Report** (`writing §Reports to the user`): the metrics table; for each `changes.md` line whose PR merged before the last pass, its metric now against the line's value, proposing a revert when a fix's is no better, a removal's is worse, or a guardrail is worse than on the line's date; hunches without evidence. The last merge, `mergeworthy-update`, `steward done` and the report run in one foreground turn.
   Run: `agent-job done <key>` for each step-3 research agent; `steward done <S> "<summary>"` · Record: `<S>/passes.txt`
