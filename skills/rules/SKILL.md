---
name: rules
description: "A rule, mergeworthy hook or tool failed, can't be followed or was worked around; the user names a failure; a 👎; editing a skill, prompt or rules file; the steward's tick, its MAINTAINER REVIEWs: fix the instance, then the rule, or an issue for the steward."
---

# Rules

## Steps

1. **A named failure** ("why didn't you…?" or "why are you not…?" about something already required, or a 👎): stop, re-read, and fix the instance now (PR, comment, code), cancelling stale runs on the broken head instead of deferring. Trace its transcript (`.jsonl`, T3 thread, Codex or Antigravity log): brief, loaded files, and quote the wrong turn with its log line or T3 thread link and turn ID. A cause read off its report or rule text is a guess; steps 2–5 fix what that turn shows failed. A fault you hit: step 2.
   Record: the fixed artifact · Hook: stop-lint
2. **Whose rule is it?** Another repo's rule (`AGENTS.md`, `CLAUDE.md`, rules files): fix it via `task` and stop. A mergeworthy rule is the steward's (you are the steward if `~/.mergeworthy/steward` `<work folder> <T3 thread id>` names your T3 thread or delegator's, cwd is inside that folder — none declared: `~/.mergeworthy/work/steward` — or `<work folder>/session` names your session): go to step 3, even if a rule existed. Non-stewards: if a gate caught it, stop once fixed; else never wave it off as "my own shortcut, not a missing rule" — file a `nitedani/mergeworthy` issue (`open-issue`) with fault, transcript evidence and proposed fix, and work around it meanwhile. The issue's closing wakes you.
   Record: the issue · Hook: pre-bash-guard (commit or push to mergeworthy from a checkout outside the steward's folder by another session), stop-lint
3. **Fix the mergeworthy rule where it bites.** Find the step (always-on row → skill → step). Search first (`rg`, and semantic search for other wording: `delegate/agent.md` §Code search) and change the text that already covers it, never add beside it; merge any overlap you find. Make exactly the requested operation on exactly the named text; text the user supplied verbatim stays verbatim.
   Open: §Editing · Record: the diff · Hook: pre-skill-gate (an edit to a skill or rules file waits for `rules`)
4. **Cold read:** a fresh agent reads each changed file cold and lists every sentence it can't act on; fix those.
   Open: `delegate §Reviewers`; `delegate/reviewer.md` (cold-read variant) · Record: its report
5. **Ship it.** `tests/all.sh .` exits 0, then commit and push in the same step (`git config core.hooksPath .githooks` makes the pre-push hook enforce it), and confirm CI is green. Run `mergeworthy-update` (every installed copy, the watchers), check its version, and probe the failure again there. Never edit an installed or running copy.
   Run: `tests/all.sh .` · Record: the commit, the CI run · Hook: the pre-push hook
6. **Follow-ups.** The watcher writes a `### MAINTAINER REVIEW` once, to the steward's watch dir while the steward's watcher runs, else to the watch dir that read the PR, whose session sorts it. Within 30 minutes of its time (the steward: its next pass), brief one sort per review (`delegate/followup-sort.md`), then write one line per defect, `<review URL> MISS|TASTE|WORKED|DIRECTION <link or reason>` (a rename: `<PR URL>#rename-<time>`), in your own work folder's `followups-sorted.txt` ("nothing to act on" is no verdict). TASTE and WORKED: the line goes into the project file once the review's words say it; then find each of our open PRs that breaks the line (`gh search prs --author <our login> --state open --repo <repo>` for every repo that maintainer merges or publishes), fix each through `reply`'s instruction row, and list the PRs checked under the line in `followups-sorted.txt`. MISS: steps 2–5. DIRECTION: the line alone.
   Open: `delegate/followup-sort.md`; `task §Project file` · Record: followups-sorted.txt · Hook: stop-lint (30 minutes), gh-watch's T3 re-send

### Editing

- **The minimal delta,** placed at the step where it bites. No rationale, no incident stories, nothing an agent of the main session's model class at medium effort (`delegate §Model class`) does unprompted. Repo facts go only in the project file; method goes only in the skills.
- **Keep the word count flat or lower:** `tests/word-budget` fails when the skills grow past `tests/word-budget.txt`; raising it needs the reason nothing existing could carry the change, in the commit message.
- **Prefer a mechanism to a sentence** when the failure has a detectable trigger or came back after its rule existed: a sentence alone fixes nothing that recurred. A mechanism ships whole, the first time: it starts, restarts after a crash and a reboot, retires when its job is done, and runs one instance per job. Before calling it done, test it by killing it and finishing its job.
- **State the behavior you want** ("write one-line comments"), not only the one you don't. Keep a "never" for hard guardrails, paired with what to do instead.
- **No self-assessed opt-outs** ("skip on small fixes"). A missing precondition is a hard stop.
