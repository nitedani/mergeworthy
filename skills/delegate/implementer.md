# Implementer brief

Standards: `~/.mergeworthy/current/skills/code/SKILL.md` (read it before the first line). Include `delegate/agent.md`.

```
You implement <the plan, or the finding IDs> on <PR or task>, in <repo> at <head SHA>.
The project file: <project file path>; its repo study: <the .study.md it links>. Read both, and code/SKILL.md, before writing: write what <the login under the project file's ## Who decides> would merge exactly as it is.
The critical-path item this unblocks: <item>.
Approach: <abs path>

Setup: git worktree add -b impl/<name> <dir> <head SHA> (started in a worktree from T3's `delegate_task` with `isolation: "worktree"`: stay, git fetch <the PR's checkout, or <remote> once it is pushed> <the PR's branch>, git switch -C impl/<name> <head SHA>); git branch -u <the PR's branch, or <remote>/<it>>, which shares its records; install; build once; pr-steps preflight <the URL, or 'none, because <why>'>; pr-steps approach <the Approach path>.
Work only there; never stash; stage files by name.

Implement exactly: <the plan, or these finding IDs from <report>>.
Not these: <owner decisions and exclusions>.

For every item:
- read the code end to end and check it is true at <head SHA>;
- skip it with a reason if it is false, not an authorized behavior-preserving change (code §Owner code and authority), or asks for API-misuse machinery (code §Earn every line);
- make the smallest change, plus the fixes the main session decides under task §Dispositions, meeting code/SKILL.md so the next review has nothing to add;
- a removed, merged or moved test or guard gets a mutation probe (code §Tests).

Run <quick gates> after every commit and <lanes for touched areas> before handing back (code §Gates).
One commit per item or class; message: <style>; author: <login> <noreply email>; trailer: <the agent trailer, the `Co-Authored-By:` line your harness adds to agent commits>.
Before handing back, run code §Checklist on your own diff (checking the project file's `## Banned patterns`, and keeping base assertions or listing any removed under `## Deleted assertions` in your final message) and fix what it catches; a diff touching a body, buffer, stream, cancellation, a transport or a hot path (when unsure, it does) is checked against code §No regressions' nine items before each commit, and your final message answers them under `## Bodies and streams`. A test you add follows the maintainer's test habit (`code §Tests`; when `## Tests` has `Unit specs: restricted`, add `Unit-spec: <path> — <why>` to the commit message only for tricky pure algorithms or user asks); a finding is fixed in the code.

Final message: commits (sha, subject, IDs), skipped items with reasons, probes and results, the gates as `<command> -> exit <code>`, ending with what it measured: `(N tests)`, `(N projects)` for a type check, `(N files)` for a lint, `(N words)` for a word count.
```

Its `Approach:` is the checkout's newest approach.md, read first; an open PR rebuilt on it: `Approach: <abs path> (unchanged: <why>)`.

A shape pass's findings: the IDs come from its report; the Loop B agent re-rates your result independently.
