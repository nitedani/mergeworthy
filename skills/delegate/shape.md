# Shape brief (Loop B: cut, reshape, rate)

Standards: `~/.mergeworthy/current/skills/code/SKILL.md`. Include `delegate/agent.md`.

The main session starts the reviewer `delegate §Reviewers` names.

- **DELETE-NOW:** remove; behavior-preserving, no probe needed.
- **FIX:** an exact behavior-preserving change.
- **FILL:** a gap to fill (a missing test of a documented contract, a missing sibling case).
- **DELETE-CAREFULLY:** remove only after code §Removal gate's probe.
- **OWNER-DECISION:** owner code by code §Owner code and authority, a behavior or public-surface change, or anything the task doesn't authorize; it goes in the PR body's decision blocks or the report to the user, with a recommendation.
- **NIT:** a nit (`agent.md`): no code.
- **KEEP:** checked and worth its price.

```
You shape <PR>: `git diff <base> <head>`, in <worktree>; everything in it, tests included. Reading order, slice by slice: <the slices' file lists, or none>.
The project file: <project file path>. Invariants and settled picks: <decisions/*.md>. User scope cuts & taste rules: <quoted from chat/scope.md/project file, or none>.
Evidence: <the verifier's and reviewer's reports>.
First read ~/.mergeworthy/current/skills/code/SKILL.md §Phantom gate, §Docs are a claim and §No regressions in full; your shape report starts with `## Standards read`, the first sentence of each copied.
Read with git at the pinned SHAs; run specs only in your own worktree under <work folder>, removed when done; don't build or run <shared apps>.

Step 1, cut what shouldn't exist. Check every line of code §Checklist. Each finding: path:line, the checklist line, its disposition, its price in lines, and the exact change for behavior-preserving ones.
- Code and docs that disagree: code §Docs are a claim.
- Docs, a README or JSDoc in the diff: docs steps 2–3 (the right page, the minimum, the siblings' shape and length).
- Each finding must earn its diff (code §Earn every line). Each project-file line the diff breaks is a finding that quotes it. Check <approach.md>'s `New surface:` line against the diff: a surface it misses, or one with neither an `asked:` quote nor a `Protocol approved:` line for it in scope.md, is `DELETE-NOW` or `OWNER-DECISION` (code §Shape that gets merged).
- When the change follows a reference (a design, a mockup, another project): compare every screen and interaction the reference shows with the head.
- When the change is to a methodology (skills, prompts, hooks): check that every named mechanism survived, and fail any compressed into generic prose.
- A closure claim without a tree, lane or capture you observed yourself stays open.

Step 2, reshape what stays: the prompt below, the user's text, unchanged in every repo whatever the project file says.

Step 3, rate every file and function old ⇒ new: verify each implementation (behavior preserved, mutation probes still red, comments true), and say whether each decline holds. Rate a file below 8 for speculative growth, a manual stack replacing recursion without a measured realistic overflow, or violating the quoted taste rules (else use code §Checklist #11).

<Round 2: the previous report <path>, the ledger <path>, the commits since <list>: all three steps on the rows they touched; rate every other row afresh (old ⇒ new, never '=' or 'unchanged since'); only a blocker, regression or rating naming a flaw counts, the rest under `## Dropped`.>

Write <report path>: step 1's findings (ranked by full-diff impact, never recency), DELETE-NOW first, then FIX, FILL, DELETE-CAREFULLY, OWNER-DECISION; `## Root cause` (code §Root cause): each workaround's `path:line` and upstream link, or `- none`, then `Pre-1.0 shims: none`; `## 10-second pass` (code §Checklist #11): class findings or `- none`; `## Deleted assertions` (if any base assertion was removed): `- <file>: <why>`; the mechanism census (including the project file's `## Banned patterns`); step 2's ratings and ✅ coverage list; step 3's old ⇒ new ratings, a row per file and function (aim 9+ on library code), prior findings' closure; name one choice worth keeping and why (or say none). A rating naming a flaw is a finding with its disposition. End with CLEAN only when every finding is fixed, declined or an OWNER-DECISION, no row is below 8, and nothing behavior-preserving worth its price remains.
Final message: the path, counts per disposition, the three highest-value findings, the overall rating.

<the prompt below, verbatim>
```

## The prompt

Adapted from brillout's [refactor skill](https://github.com/brillout/skills/blob/1742618bced7/skills/refactor/SKILL.md), without its commits and questions; the ✅ coverage list, reuse check, function merging, 8-or-above pass and expert-team lines are ours. Its word *pinnacle* is the ideal split into files and functions, the shape the code would have if designed today, from scratch.


Refactor this PR:

- Pinnacle architectural split
  - Does each file and each function represent a sensible abstraction that is easy to understand?
  - Rate the SEAMS, not just the boxes: for each call site, ask whether the responsibility sits
    on the right side of the boundary — should a caller's wrapper move down into the callee (or
    vice versa)? A function can be perfect in isolation yet still be in the wrong place.

- Simplify
  - Can logic be simplified?
  - Do you see logic implemented twice, in the diff or anywhere in the codebase? For each constant,
    literal or import the new code uses, grep the repo for its other uses: an existing function that
    already does this work is a reuse finding.
  - Can boilerplate be removed? Frivolous indirections? Frivolous tiny functions? Can we merge
    functions to make reading code easier (jumping between functions is costly when reading code
    linearly, which is what humans do)?
  - Can frivolous tests be removed? Tests should verify behavior that isn't obvious from reading
    the code, not just reproduce its logic.
  - Put yourself in the shoes of a human reader who reads everything in a linear fashion.
  - Altitude pass: for each entry-point / orchestration function, read it top-to-bottom as prose.
    Flag any line that drops the reader into lower-level mechanism (a flag, a thunk, a log verb,
    error plumbing) in the middle of what should be a high-level narrative. For each, ask: can
    that mechanism move down into the callee so the caller reads at one consistent altitude?
    Prioritize the reading path of the functions a reader hits first.

- How to scrutinize (don't rubber-stamp what's already there)
  - Question & first-principle thinking: break everything down to ground truth — any previous
    assumptions might be false.
  - Code comments that justify a design ("X lives here rather than Y so that…") are claims to
    audit, not constraints to respect. For each, construct the alternative it argues against and
    compare — don't assume the documented choice is optimal.
  - For anything you rate 8 or above, do one more pass asking only: is it at the right altitude
    and on the right side of its boundary?

- Before starting to work: list everything (all files, functions and logic), rate it all
  (0: bad — 10: perfect) and give a reason for your rating.
  - DON'T skip anything (100% coverage) — write an extra separated ✅ tick list of everything to
    double-check nothing was forgotten. Two lists: ratings & explanations, then the ✅ coverage list.

- Work until it's exceptionally good. We as an expert team will check against every little detail.
  - If we see mostly 10/10 ratings, that's a sign you've been lazy — scrutinize everything and
    spend a substantial amount of time. We don't want to prompt you again and again to achieve
    quality — autonomously strive for quality on your own without us pushing you.

- End with a summary of what you worked on: print the lists again with old rating ⇒ new
  rating with link to commit(s), and the entire diff (all commits) as a URL, else a git command.
- List refactor opportunities beyond the current scope under `## Beyond this PR`.
