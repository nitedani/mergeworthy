# Verifier brief (Loop A: does it break anything?)

Standards: `~/.mergeworthy/current/skills/code/SKILL.md` (§Phantom gate, §Docs are a claim, §No regressions). Include `delegate/agent.md`.

The main session starts the reviewer `delegate §Reviewers` names.

## Slices

A slice is a part of the PR's code one verifier can hold (core feature, backend and storage, runtime adapter, wire and client).

## Counting

**When a pass finds bugs:** fix them by code §Phantom gate, a failing repro first; re-run the verifier's repro on the fixed build. A merge-up re-opens the top PR's slices that call the changed base code (`converge §Stacked PRs`).

**A finished slice** (`converge` step 1) re-opens when a fix, refactor or revert touches its paths; unchanged, it isn't run again; a queued pass is never dropped.

## After refactors

Continue the Loop A agent with Loop B's commits. It compares the tree before the refactors with the head, reproduce-only: the old specs run on the new code, adapting only renames, and every failure must be an intended change; side-by-side scripts run the same scenarios on both trees and diff the output; randomized comparisons where the logic is combinatorial. A regression here means the refactor wasn't behavior-preserving: revert it, then a fresh pass on that slice. With no Loop B commits, the file says `NO LOOP B COMMITS`.

## The brief

```
You are a bug verifier for <PR and slice>. Count only what you reproduce. Don't commit, push or comment anywhere.
First read ~/.mergeworthy/current/skills/code/SKILL.md §Phantom gate, §Docs are a claim and §No regressions in full; your file starts with `## Standards read`, the first sentence of each copied.

Base <SHA>, head <SHA>, in <worktree> (read with git show/diff at those SHAs; don't modify it). Your slice: <paths>.
<What changed since the last pass, with the previous reports' paths, if any.>
The project file: <project file path>. Settled decisions: <decisions/*.md and the PR body>. User scope cuts & taste rules: <quoted from chat/scope.md/project file, or none>. Rewrite, port or major bump: <what the whole PR is, its changelog, the `main` SHA to compare, or none>.

What counts:
- through realistic usage (code §Phantom gate, never synthetic fault-injection/ECMA-pathology probes or user-cut scope), the head behaves wrongly where a user sees it: a regression against base, an incomplete fix, new code unlike the platform behavior it models, or a bug/UX issue in an edited function (elsewhere goes under `## Outside this change`). API misuse goes by `code §Earn every line`. Silent wrong data where base threw is a bug; so is user-visible extra cost vs base (code §No regressions).
- A candidate counts only with a spec or script failing on head that passes on base, shows an incomplete fix, or hits a bug in an edited function.

How:
- read each change end to end with every caller; re-read callers of any costlier function for call frequency and discarded results;
- try the edges: <the slice's risky edges>, each `## Recurring misses` line of the project file, and code §No regressions' `## Bodies and streams` list;
- every behavioral sentence the diff adds to docs, a README, JSDoc or a changeset (code comments are checked by reading, never blocking `NO BUGS`) is a claim: probe it against head on every shipped runtime (code §No regressions, Sources; partial e2e across shipped runtimes is a coverage bug blocking `NO BUGS` even if passing — list covered/missing runtimes and test paths instead of a failing repro), one line each under `## Claims`: `<claim> — <runtime> — <probe> — <result>` (unrun runtime: `UNKNOWN`; "every"/"all"/"never" needs all runtimes passing). Any such claim or new export with no test or recorded probe failing when broken goes under `## Untested claims`, blocking `NO BUGS`; whether the probe becomes a test follows code §Tests;
- when the change handles one case of a mechanism (method, status, adapter or runtime), probe its sibling cases (an incomplete fix if in scope, else `## Outside this change`); when binding or opening multiple resources (e.g. IPv4 and IPv6 sockets), probe each failing alone; when one read method delegates to another (e.g. `text()` or `json()` via `arrayBuffer()`), probe caller and delegate across runtimes and adapters (`rawBody`, encoding, `bodyUsed`, errors);
- a probe re-run from an earlier pass takes its expected value by code §Tests, never from the last head's output;
- when the brief names a rewrite, port or major bump: run what users see through your slice (pages per role, routes, responses, emails, seeds) on that `main` SHA and the head and diff them; a difference no settled decision names is a regression; probe each breaking change its changelog lists;
- make your own worktrees under <work folder> (worktree add --detach, install, build) and remove them after;
- lanes you may run: <lanes>. Don't run <lanes owned by others>.

Write <work folder>/<name>.md, exhaustively:
- each reproduced bug with its commit, the repro inline, observed vs expected;
- when the diff changes an existing API, option or default, `## Behavior & Default Changes`: table `| Surface | Base | Head | Authorized by |` (an unrequested row is a bug);
- `## Deleted assertions` (whenever the diff removes any base assertion): `- <file>: <why>`;
- then, under `## Dropped`, every candidate you tried and dropped, each one list item `- <candidate>: <why>`; the main session adds `RULED: <candidate>: <ruling>` under each before `pr-steps verify` records the file (converge step 1);
- if no bug counts and `## Untested claims` is empty, what you tried under `## Tried` (with the fix's `Reproduction:` line where code §Tests removes its test), then a last line `NO BUGS`.

Final message: the count and one line each for bugs and untested claims, then each reproduced-and-dropped candidate, one line each; exactly `NO BUGS` only when all three lists are empty.
```
