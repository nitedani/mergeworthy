---
name: converge
description: "Converging a PR's head before it is ready, in every tier: the design agreed, Loop A, Loop B, Loop A again, the fresh reader, gates and the evidence blocks; batching, running the agents, stacked PRs."
---

# Converge

Working a PR's head to a final state: every check ends clean or closes by ledger (`delegate §Review rounds`), and every PR claim has observed evidence. Called by `pull-request` step 9; when done, return there. Each step ends with its `pr-steps` record, which pre-bash-guard requires before the PR leaves draft or a ready PR gets a push (`merging` step 1). Subagents work read-only or in their own worktrees; only you write the PR branch's history.

## Steps

0. **The shape is agreed and the area is clean.** A new API, protocol or behavior is built only once `design` step 9 wrote its decision. A reshape still pending on the PR head: `finality`. Size the batch first (§Batching).
   Open: §Batching; `finality` · Hook: pre-bash-guard
1. **Loop A: does it break anything?** One verifier per slice (§Running the agents) for the loop's life. Judge each reproduced finding by `code §Earn every line`; you decide each reproduced bug's root-cause fix; an implementer lands it; the same verifier gets the commits. Under each `## Dropped` (add what you saw and leave) or `## Untested claims` line, write `RULED: <candidate>: <ruling>` (a claim's: the text before ` — `): a bug to fix, or why not (main has it too: `RULED: Clipped label: main has it too, from src/a.ts:12`, HEAD's line outside the changed functions). A bug outside the functions this change edits gets its `task §Dispositions`, never re-opening this one. Done when every slice's file ends `NO BUGS`, or its `--ledger` closes it (`delegate §Review rounds`).
   Open: `delegate/verifier.md`; `delegate/implementer.md` · Run: `pr-steps verify <its file>` · Hook: pre-bash-guard
2. **Loop B: is it good code?** After Loop A, one agent in one prompt, each into its own file: first the reviewer brief, then the shape pass (cut what shouldn't exist, reshape what stays, rate every file and function old ⇒ new). You decide which findings land (`code §Earn every line`); an implementer lands them commit by commit, gates after each, and the same agent re-rates (`delegate §Continue`). A bug its review finds gets its `task §Dispositions`; once one is fixed, Loop A re-checks that slice as a new loop, `<slice>-recheck-r1`. OWNER-DECISION rows go in the PR body's decision blocks (`writing §Forms`) or your report. Done when its shape report lists every file, function and piece of logic old ⇒ new with the ✅ coverage list, high and justified, and ends `CLEAN`, or its `--ledger` closes it (`delegate §Review rounds`).
   Open: `delegate/reviewer.md`, `delegate/shape.md`, `delegate/implementer.md` · Run: `pr-steps shape <its shape report>` · Hook: pre-bash-guard
3. **Loop A again, on Loop B's commits.** Continue the Loop A verifier with them as a new loop, `<slice>-reverify-r1`.
   Open: `delegate/verifier.md` §After refactors · Run: `pr-steps reverify <its file>` (`NO BUGS`, or `NO LOOP B COMMITS`) · Hook: pre-bash-guard
4. **The fresh reader, with the maintainer's eyes.** Merge `origin/<base>` into the branch, resolve, rerun the gates; write `drafts/<pr>/pr-body.md` by `pull-request §Body` (`pull-request` step 10 finishes it) and pass `post-lint --kind pr`. Then a new agent, in `delegate §Reviewers`' order. Send accepted findings to step 1 or 2 (`<slice>-fresh-r1`), update the project file and study with "New to the study" and fix "Stale in the project file" (`rules` step 6's TASTE + open-PR sweep). If code is unchanged and every finding is `declined: <why>`, close with the round-1 ledger and skip round 2; else a new reader runs round 2. `pr-body.md` findings pass `post` step 3, with no new reader, before `--ledger`. Done when its report names the maintainer and says `MERGE AS IS: yes`, or its `--ledger` closes it (`delegate §Review rounds`).
   Open: `delegate/fresh-reader.md` · Run: `git fetch origin && git merge origin/<base>`; `pr-steps fresh <work folder>/drafts/fresh.report.md`; the reader's body verdict, in `<work folder>/drafts/<pr>/pr-body.review.out` (its task: `output to <the report> and <it>`), counts as `post` step 3 for the body's gate · Hook: pre-bash-guard
5. **Gates and body.** A light-tier agent runs every gate CI runs, and the heavy lanes, on the final head. CI green, or only workflow approval pending (`merging §CI limits`). The body's evidence blocks (§Evidence blocks), then the body loop's next round, `post` step 3's fast form, on the final body. Where `finality` ran, its closure (`finality` step 7) comes last. Optional owner recommendations don't block; approval the entry conditions require does.
   Open: `code §Gates`; §Evidence blocks; `post` step 3 · Run: `pr-steps gates <the log>` · Hook: pre-bash-guard

### Small fix

A change of at most 60 lines outside tests, docs (any `.md`), lockfiles and build output, with a test the base fails and the head passes (a maintainer removing those: a reproduction; docs or whole-line comments alone: a commit's `Cold-read: <rules step 4's report>` trailer), replaces steps 1–4 with one agent: `delegate/small-review.md` on the pushed head, recorded by `pr-steps small <its report>`; then step 5. Each blocker or should: a fix and round 2 (`delegate §Continue`); each `## Outside this change` line: its `task §Dispositions`.

### Batching

- **Batch:** let the work land (every commit a review round or a maintainer's ask produces), each pushed when `merging` step 1 allows, then converge the whole PR once before `ready`.
- **Carry the pass:** a change to the PR's own diff of 80 lines or fewer, only in test paths, `.md` files and build output, gets the quick gates and lanes it touches; its loop records say `carries the pass of <sha>`, with no new loops or reader. After a maintainer asks for one, the shape pass runs and records instead, on the unchanged head too. Anything else gets the loops on the PR diff from its merge-base, then one fresh read.
- **The shape pass goes stale** past 80 changed lines since its last full pass (tests, lockfiles and build output excluded; the watcher's `### SHAPE STALE`): a fresh agent runs it on the whole diff before the next "Done" reply.

### Running the agents

- **Loop A and Loop B get separate agents,** except a Tier S PR under ~300 lines, where one agent runs both.
- **A long list of Loop B findings** goes to one implementer in its own worktree, taking the slices one after the other. Review its diff before cherry-picking; cherry-pick onto the PR branch, run the full gates and the lanes the changes touch.
- **Slices:** a diff over about 1500 lines is split (`delegate/verifier.md` §Slices); each slice gets its own verifier, and an implementer only when the slices don't fit one context; one Loop B agent covers the whole PR in one shape report (step 2).
- **What they read:** the head's code in full at the brief's pinned SHAs. A finality graph is only an index.
- **A new loop agent,** given the last report, once its context passes about 100k tokens. A changed decision in `decisions/*.md` goes to the running agent.
- **A maintainer's commits are owner code** (`code §Owner code and authority`).

### Stacked PRs

When a feature PR also fixes the base code it builds on:
- **Bugs the feature doesn't need fixed** get their `task §Dispositions`: a PR of their own only where it allows one.
- **Bugs the feature needs fixed** go into a stack, only when the bottom PR builds alone on `main` and `gh stack` can link the two; otherwise they stay in the feature PR, one commit per bug.
- **Finality's reshaping commits of base code** go in the bottom PR, before its fixes, when the fixes need the new shape; otherwise they're one refactoring PR of their own that the bottom PR depends on.
- **Bottom PR (base `main`):** the fixes, one bug per commit, each proven by a repro that fails on `main` (kept as a test only per `code §Tests`). Where the feature fixed a bug in several steps, the bottom PR carries only what they amount to. A fix belongs here if it's a bug on `main` by itself; it stays in the top PR if its failure needs the feature's code.
- **Top PR (base: the bottom PR's branch):** the feature, containing the bottom through merge commits, never a rebase. Link them: `gh stack link <bottom> <top>`.
- **After every merge of the bottom into the top:** feature code keeps the top's version, specs get the union of their tests; check every test name of the bottom's specs still exists in the top (merges silently drop tests); check the top's "Files changed" shows only feature lines. When the stack moves a fix, move its mention in the bodies too.
- **Splitting a PR:** write `<work folder>/split-<N>.md`, one line per capability of the old PR → the split PR carrying it; each split PR's fresh reader checks it so nothing is silently dropped.

### Evidence blocks

Enough to prove each step ran: one collapsed block per step above, plus an Approach block (the candidates and ratings, linking a gist of `approach.md`), its runs newest first, each naming its head. In a PR body, each `<summary>` starts with a title whose block post-lint neither counts nor lints: Approach, Loop A, Loop B, Refactor pass, Fresh read or Gates (in a repo with a `Language:` line, that language's, in `hooks/post_words.py`). Each says what ran and what came of it, names a finding that changed the PR or says nothing was worth changing, and links the full output in a gist: how many passes ran and what each found, then the commits, what stays below the bar and why, then one line per item, grouped by area. Claim only what ran on that head. A private repo's PR gets no gist: each block holds its full output.
