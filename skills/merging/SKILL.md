---
name: merging
description: "Pushing, saying a PR is ready, merging, stacked PRs' bases."
---

# Merging

Called by `pull-request` steps 7, 11 and 12; when done, return there. Maintainers may push to and merge your branches.

## Steps

1. **Push.** Before any push: fetch; rebase unpushed commits onto the remote branch and re-run the quick gates (`code §Gates`). A draft PR's push waits for them and the approach record; a ready PR's for the five `converge` records too, unless the project file's `## Gates` holds the line `Push: before gates`. Then a sentence after the body's opening says "The gates and reviews still run on <sha>, so changes may follow" until the records land, and so does the reply when the push answers a comment. Push to the PR's head repository by URL, never by a remote's name. Never force-push, except on your own unmerged branch with `--force-with-lease=<branch>:<sha you last pushed>`; never push to a merged branch.
   Run: `git -c user.name=<login> -c user.email=<id>+<login>@users.noreply.github.com commit`; `git rebase origin/<branch>`; `git merge-base --is-ancestor <remote> HEAD`; `gh pr view <N> --json headRepositoryOwner,headRefName` · Record: the push · Hook: pre-bash-guard (author, lease, stash, `pr-steps quick`), pre-skill-gate
2. **Ready check, on the head.** Re-read the whole thread, inline comments included: each maintainer instruction is a checkbox for its PR; tick or do each. `replies-owed.md` has no line for this PR. CI is green, or only workflow approval is pending (§CI limits). Where a review bot comments on the repo's PRs, it reviewed this head as a draft (its trigger, e.g. `@coderabbitai full review`, again after a fix moves the head), each finding settled per `review` step 3. The body is true of the head; a UI change has a screenshot.
   Run: `gh pr checks <N>` · Hook: pre-bash-guard (the five `converge` records, the approach record, `converge` intro; `pr-steps union` for a shared file; the State line)
3. **Say it.** Edit the body without the State line (through `post`), `gh pr ready <N>`, then say once "Ready for review" with the head SHA and CI link. "Reply `merge #<N>` and I'll squash-merge it" only in the user's own repos, and never when the `merge` option is `reviewer` (`task §Files`).
   Open: `post`; `writing §Reports to the user` · Record: the PR's state · Hook: pre-bash-guard
4. **Merge only after the user or a maintainer asks,** in the message they last typed or as a merge or push order: a project file `## Merging` line in a form `docs/mechanisms.md` lists (`- Merge each PR into carry as soon as it is ready`), then their quote; an order from memory or earlier in the session goes there first, replacing one worded otherwise. First retarget PRs based on this branch (`gh pr edit <N> --base <its base>`): deleting the branch closes them. After the squash, merge the new base into each. Before rebasing onto a moved base, note the old base and head for `git range-diff <old-base>..<old-head> <new-base>..HEAD`. The body: a `Co-authored-by: <name> <email>` line per co-author in `gh pr view <N> --json commits` (each commit's `authors` after its first), the agent's too; else empty. An `AGENTS.md` asking another merge form: ask the user.
   Run: `gh pr merge <N> --squash --delete-branch --subject "<PR title> (#<N>)" --body "<those lines>"` · Record: the merged PR · Hook: pre-bash-guard (the form, dependents, a moved base, `--admin`)

### CI limits

`gh run rerun` on an upstream repo needs admin rights: ask a maintainer. Fork PRs get no CI secrets, so those jobs fail. A first-time contributor's fork PR runs no workflow until a maintainer approves it: say ready with "CI waits for workflow approval" and the local gates' exit codes on the head, and tick CI once it ran.
