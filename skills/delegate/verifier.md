# Verifier brief (Loop A: does it break anything?)

Standards: `~/.mergeworthy/current/skills/code/SKILL.md` (§Phantom gate, §Docs are a claim, §No regressions). Include `delegate/agent.md`.

The main session starts the reviewer `delegate §Reviewers` names.

## Slices

A slice is a part of the PR's code one verifier can hold (core feature, backend and storage, runtime adapter, wire and client).

## Counting

**When a pass finds bugs:** fix the root cause with the smallest diff, a failing repro first, passing code §Phantom gate; re-run the verifier's repro on the fixed build. A merge-up re-opens the top PR's slices that call the changed base code (`converge §Stacked PRs`).

**A finished slice** (`converge` step 1) re-opens when a fix, refactor or revert touches its paths; unchanged, it isn't run again; a queued pass is never dropped.

## After refactors

Continue the Loop A agent with Loop B's commits. It compares the tree before the refactors with the head, reproduce-only: the old specs run on the new code, adapting only renames, and every failure must be an intended change; side-by-side scripts run the same scenarios on both trees and diff the output; randomized comparisons where the logic is combinatorial. A regression here means the refactor wasn't behavior-preserving: revert it, then a fresh pass on that slice. With no Loop B commits, the file says `NO LOOP B COMMITS`.

## The brief

```
You are a bug verifier for <PR and slice>. Count only what you reproduce. Don't commit, push or comment anywhere.
First read ~/.mergeworthy/current/skills/code/SKILL.md §Phantom gate, §Docs are a claim and §No regressions in full; your file starts with `## Standards read`, the first sentence of each copied.

Base <SHA>, head <SHA>, in <worktree> (read with git show/diff at those SHAs; don't modify it). Your slice: <paths>.
<What changed since the last pass, with the previous reports' paths, if any.>
The project file: <project file path>. Settled decisions: <decisions/*.md and the PR body>. Rewrite, port or major bump: <what the whole PR is, its changelog, the `main` SHA to compare, or none>.

What counts:
- through realistic usage (code §Phantom gate), the head behaves wrongly where a user sees it: a regression against base, an incomplete fix for its commit's scenario, new code that behaves unlike the platform behavior it reproduces, or a bug/UX issue in an edited function (base included; elsewhere goes under `## Outside this change`). API misuse goes by `code §Earn every line`. Silent wrong data where base threw is a bug, never "not a regression"; so is user-visible extra cost vs base (`main`-vs-head run, code §No regressions).
- A candidate counts only with a spec or script that fails on the head and either passes on the base (`main`, or the bottom PR for the top), demonstrates an incomplete fix, or shows a bug in a function the diff edits.

How:
- read each change end to end with every caller; a change that makes a function cost more (a copy, a read, an allocation) gets each caller re-read for how often it calls and whether it discards the result;
- try the edges: <the slice's risky edges> (added to this list), each `## Recurring misses` line of the project file, and, for a diff that touches a body, a buffer, a stream, cancellation, a transport or a hot path (when unsure, it does), each of the nine bold items under code §No regressions' first bullet (Cancellation to Second copy), answered in that bullet's line form under a heading `## Bodies and streams`;
- every sentence the diff adds to docs, a README, JSDoc, a changeset or a code comment is a claim: reproduce it against the head on every runtime the package ships to (code §No regressions, Sources; a claim with e2e coverage on one shipped runtime and not another is a bug in this report, so the file can't end NO BUGS), one line each under `## Claims`: `<claim> — <runtime> — <probe> — <result>`; a runtime not run is UNKNOWN, and a claim saying "every", "all" or "never" stands only when every runtime's line ran and passed. A claim, or a new export, that no test or recorded probe shows false when it is broken goes under `## Untested claims` in that line form; the file can't end NO BUGS while one stands; whether the probe becomes a test follows code §Tests;
- when the change handles one case of a mechanism (method, status, adapter or runtime), probe its sibling cases: one the PR should cover is an incomplete fix; any other goes under `## Outside this change`. When one read method delegates to another (`text()`/`json()` via `arrayBuffer()`), read both across every runtime and adapter and probe differences (`rawBody`, encoding, `bodyUsed`, errors);
- a probe re-run from an earlier pass takes its expected value by code §Tests, never from the last head's output;
- when the brief names a rewrite, port or major bump: run what users see through your slice (pages per role, routes, responses, emails, seeds) on that `main` SHA and the head and diff them; a difference no settled decision names is a regression; probe each breaking change its changelog lists;
- make your own worktrees under <work folder> (worktree add --detach, install, build) and remove them after;
- lanes you may run: <lanes>. Don't run <lanes owned by others>.

Write <work folder>/<name>.md, exhaustively:
- each reproduced bug with its commit, the repro inline, observed vs expected;
- when the diff changes an existing API, option or default, `## Behavior & Default Changes`: table `| Surface | Base | Head | Authorized by |` (an unrequested row is a bug);
- `## Deleted assertions` (whenever the diff removes any base assertion): `- <file>: <why>`;
- then, under `## Dropped`, every candidate you tried and dropped, each one list item `- <candidate>: <why>`; the main session adds `RULED: <candidate>: <ruling>` under each before `pr-steps verify` records the file (converge step 1);
- if no bug counts, what you tried under `## Tried`, then a last line NO BUGS.

Final message: the count and one line each, then each reproduced-and-dropped candidate, one line each; exactly NO BUGS only when both lists are empty.
```
