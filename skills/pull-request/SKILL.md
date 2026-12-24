---
name: pull-request
description: "A change that will land in a PR, from an issue or not, until it merges: worktree, already fixed?, reproduce, approach rating, build, the draft PR, seeing it in the app, converging it, the body, ready."
---

# Pull request

Run `task` first. A Tier M or L change runs these steps once per PR. With no issue, an issue comment below goes to the work folder and your report.

## Steps

1. **Worktree off the target repo's base** (the project file names it); taking over a PR: §Takeover first. `<remote>` is the target repository's remote (in a fork clone the upstream's, never the fork's). Read the repo's `AGENTS.md` / `CLAUDE.md` and its own `.claude/skills/pull-request/SKILL.md` on `<remote>/<base>`: they govern how the code is written and the implementation steps.
   Run: `git fetch <remote> && git worktree add -b <branch> <work folder>/<branch> <remote>/<base>`
2. **Check you can finish before you start.** Start the app (project file, Running the app: Preflight, then Start; none there: the repo's documented start), then record that a browser loads it; `gh` and its login, and whatever the app needs (containers, the hostname, the secrets, the data). Install whatever doesn't need root. Anything needing root: stop, and your reply starts with the exact commands, in order.
   Run: `pr-steps preflight <its URL>` (or `'none, because <why there is no UI or browser-run code>'`) · Record: the preflight record · Hook: pre-design-gate (edits wait for it), pre-bash-guard (commits wait for it)
3. **Already fixed?** Two minutes, before reading code. A hit is not proof: read the commit and confirm the behavior in today's code (the project file says how a migrated tracker's numbers appear in commits). Ask what already owns this (a semantic `search`, `delegate/agent.md` §Code search): a framework, validation layer or type boundary may guarantee what you are about to guard. Fixed: comment the commit and the current `file:line` on the issue through `post`, recommend closing, and stop. Not fixed: claim it (`gh issue edit <N> --add-assignee @me` where you have triage rights; otherwise step 4's comment is the claim).
   Run: `git log --oneline <remote>/<base> -- <files>`; `gh issue view <N> --json assignees,comments`; `gh pr list --state all --search "<keyword>"`
4. **Reproduce it** in the running app, then comment on the issue what you did and what you saw, with its screenshot or video, through `post`. Can't reproduce: comment what you tried and what happened, and stop. When the cause isn't obvious, build a red loop before a theory: one fast, repeatable command that goes red on the reported symptom (a failing test, a curl, a script that drives the browser), then probe one change at a time. A feature: capture the current state as the before shot and settle what "done" means. A restructure: capture the behavior to keep.
   Open: `evidence` steps 1–4 · Record: the comment
5. **Approach,** before any code or changed approach (effort per `delegate §Model class` and project file). List the problems and web-search prior art. Pick the track first: a new API, protocol or Tier M/L design runs `design` first (reusing its step 4 reports and `decisions/<name>.md` `Source:`); reshaping code runs `finality` steps 2–3 (both: feed Phase A's graph into `design` step 4); else run `finality` step 3 (Phase B) directly — clean problem for blind branches, then traced code, root cause, prior art, invariants, maintainer suggestions and branch lists to the convergers (rating candidates 0–10 per §Rating, including "not building it" and one dropping the shared assumption). A new surface also checks user-code-first ergonomics, symmetry across runtimes/directions, orthogonality against existing APIs, invariants and counterexamples. Settle any split with the decisive probe, always probe the shared assumption, and write `<work folder>/approach.md` (linking the reports): `Basis:` (a person's issue/PR URL, `request: "<user's words>"`, `goal: <cmd> -> <failure>` or `clean-cut: <cmd> -> <error>`), `Root cause: <why, with path:line>` (feature/reshape: `Root cause: none, <what>`), `New surface:` (`code §Shape that gets merged`), `Shared assumption: <it>`, `Probe: <run> -> <result>`, `| Candidate | Rating | Why |` and `Chosen: <candidate>` rated 7+. None 7+ (or all rejected): report why each falls short on the issue (else work folder + user) and stop. Ask the maintainer, else the user, an open product question before building.
   Open: `finality` step 3; §Rating · Run: `pr-steps approach <work folder>/approach.md` · Record: the approach record · Hook: pre-design-gate, pre-bash-guard (edits, commits, PR/MR create, its pushes, ready), pre-agent-dedupe (`Approach:`)
6. **Build.** Brief an implementer on the record (`Approach:`): the smallest diff that finishes the job (schema, API, every call site, every locale). Read its diff against `code §Checklist` and write down each structural decision before landing it. Quick gates after every commit (`code §Gates`). Docs, a README or JSDoc in the diff: `docs` steps 1–4 before the review round. Reshaping code: `finality` step 5. Independent user-visible fixes go by `task §Dispositions`; pieces that depend on each other stack only as `converge §Stacked PRs` says, otherwise one PR with a commit per item.
   Open: `delegate/implementer.md`; `code §Gates`; `delegate` step 6 · Record: commits, `pr-steps quick` · Hook: pre-bash-guard (no collaboration push or `gh pr create` without it)
7. **The draft PR, with the branch's first push.** Title: `<work folder>/drafts/<branch>/title.md`, the squash commit's subject and so the changelog line, in the repo study's merged-title form, in a user's words, linted (`post-lint --kind title`) and reviewed with the body in `post` step 3; a title someone else set stays theirs (the thread record shows who retitled it): change it only after they agree on the PR; otherwise, when the scope changes, rewrite and apply it with `gh pr edit --title "$(cat <that file>)"` through `post`. Body: the problem on `main` under `**State: draft** (<why it's a draft, in plain words>)`, through `post` in its fast form, so CI runs while it converges. Labels per the project file, where you can label.
   Open: `merging` step 1; `post` steps 1–5 with `--kind pr --draft` · Run: `gh pr create --draft --base <base> --title "$(cat <title.md>)"` (GraphQL spent: `gh api repos/<owner>/<repo>/pulls -f title="$(cat <title.md>)" -f head=<branch> -f base=<base> -F body=@<body.md> -F draft=true`) · Record: the PR · Hook: pre-bash-guard (the State line; a `--title` not read from a file), pre-skill-gate
8. **See it in the app.** Capture before in a clean worktree of `<remote>/<base>`; never amend or force-push to fake it. Use it as a user for five minutes around the change, not only the path you fixed, as each role it renders for; give each thing you trip over its disposition (`task §Dispositions`). UI: each touched page at a phone, a tablet and a desktop width, light and dark, with its hover, focus and open states; any console error fails.
   Open: `evidence` steps 2–4 · Run: `git worktree add --detach <work folder>/before <remote>/<base>` · Record: screenshots in the work folder
9. **Converge the head.**
   Open: `converge` steps 0–5 · Record: the five records · Hook: pre-bash-guard
10. **The body.** `drafts/<pr>/pr-body.md` from §Body; feature code (tests, docs, lockfiles and build output excluded) over ~300 changed lines adds the `loc-breakdown` table: write a map file by reading the hunks, one line per feature and range, features in the maintainer's words, and fix it until the tool passes. Upload images and video. Inline comments only per §Inline comments, each its own draft through `post`.
   Open: §Body; `writing §Forms`; `evidence` step 5; `post` with `--kind pr` and `--kind inline` · Run: `loc-breakdown <base>..<head> <map file>` · Record: the body's gate file · Hook: gate-pass, post-lint
11. **Ready.**
   Open: `merging` steps 2–3 · Record: the PR's state · Hook: pre-bash-guard
12. **Until merged,** each event goes through `reply`; after each push, re-check every body claim and caption against its evidence.
   Open: `reply`; `merging` step 4 · Hook: the watcher

### Takeover

Taking over a PR: your own PR, from your fork, supersedes theirs.
- **Disposition first,** from their PR and the base's changes since: MODERNIZE (rebase it), REWORK (the smallest rewrite) or CLOSE (superseded, obsolete or not worth its cost: recommend it with the evidence and stop).
- **Their commits first,** rebased onto the base, authorship and `Co-authored-by:` trailers kept; your fixes are separate commits.
- **Credit:** the body names them and links their PR; a comment there links yours (`post`). Theirs closes or merges only when a maintainer says so.

### Rating

- **Rate as the code's owner, for all its users:** fixing a bug they all share is not a cost.
- **Leave the frame:** invert it, or delete what everyone treats as immovable. When a dependency causes the bug, one candidate stops it at its source, citing the line in that dependency's code that allows it; stopping a behavior ranks above undoing it after the fact.
- **Shared assumptions count once:** candidates sharing an assumption are one.
- **Siblings decide the scope.** Before choosing, check the same failure in the mechanism's other cases (the other methods, statuses, adapters, runtimes; `delegate/agent.md` §Code search). One that fails the same way, in the same mechanism and files, with the title still true, is part of this fix. One that spreads to other modules or needs its own decision gets its `task §Dispositions`. A maintainer's narrowing of this PR ("focus this PR on ...", "later") wins over siblings; a refactor PR changes no behavior.

### Body

```markdown
<What was wrong, in plain sentences.>

| Case | Observed | Expected |
|---|---|---|
| <input> | <what happens> | <what should happen> |

<What changed.>

Closes #N

### What you should see

**1.** <what to look at and what it proves>

| What | Before (<base>) | After (this PR) |
|---|---|---|
| <the step> | ![](/abs/path/01-base.png) | ![](/abs/path/01-head.png) |
```

- `Closes #N` only if the change fixes what the issue reported; otherwise `Refs #N`, leave the issue open, and comment your findings there.
- **What you should see** is the review: numbered items, each a before/after pair (`evidence` step 4) or a request and response, outside any `<details>`, in sequence: the defect's pair first, then what your change could have broken and didn't, each showing base and head the same.
- **Tier M/L feature or architecture PR:** include a Mermaid flow diagram after the summary (reusing `design` step 4 or `finality`'s map).
- **A project file's `PR template:` line** replaces this form: fill its headings in order from this form, tick true checkboxes, and place numbered items under its test heading (else last).
- The evidence blocks of `converge §Evidence blocks` come after it.

### Inline comments

Only where a careful reviewer would want to form their own opinion: a judgment call that could have gone the other way (say what the other way was), something the diff cannot show, a risk you are handing over. Not what the code does; no comments at all is the normal outcome for a small fix. Lines must fall inside the diff.

```bash
gh api repos/<owner>/<repo>/pulls/<N>/comments -F body=@<abs>/drafts/<pr>/<name>.md -f commit_id=<head sha> -f path=<path> -F line=42 -f side=RIGHT
```
