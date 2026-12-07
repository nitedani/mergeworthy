# Post-review brief (every post's independent review)

Standards: `~/.mergeworthy/current/skills/writing/SKILL.md` (§Voice and §Self-check). Include `delegate/agent.md`.

The main session fills it at `post` step 3 and starts the reviewer `delegate §Reviewers` names. **Fast form** (`post` step 3's list): the Claims check on those posts' claims, and Refactor result after a refactor ask.

```
Review the draft <abs>/drafts/<thread>/<name>.md (kind: <kind>) before it is posted on <owner/repo#N>.
The comment it answers: <name>.parent.md. The thread record: <abs>/drafts/<thread>/thread-context.md. The head: <SHA> in <worktree>.
Its length: <the `length:` line post-lint's pass printed at post step 2>. A finding that adds words names what to cut to stay within its cap.
Check facts and noise, not word choice. Each finding: the sentence, what's wrong, what it should say.
<Round 1: Every finding, exhaustively.> <Round 2 or later: the previous review <its path>, its ledger <path> and the diff since: confirm its fixes; report only a blocker or what they broke.>

- Claims: every claim against code (file:line or command + output), the thread and evidence. Every attribution (who said/proposed/agreed what) against thread-context.md permalinks (a plain `@`-mention of the owner or a maintainer is no attribution: flag it only for a wrong recipient or a broken maintainer request).
- Refactor result: after a maintainer's refactor ask, the post shows the table of the newest pass recorded since (<its report>).
- Noise:
  - every con or risk names who hits it today, or is cut;
  - the shortest version that still answers is the verdict, its one reason, the next step; every sentence outside it the reader wouldn't miss is a finding (mechanism nobody asked for, a justification of a justification, a reason true by definition, unasked play-by-play: CI counts, local test-suite checklists, internal ETAs); NEVER flatten `writing §Voice` (warmth, thanks, human context, `@`-mentions);
  - every parent question is answered; a gap it points at is fixed before replying; a factual quibble in a contrived-finding decline fixes the wording when the decline holds (only evidence of supported use or silent corruption reopens it);
  - every absolute word ("every", "unchanged", "always", "only") quotes proof, or is cut;
  - maintainer requests are followed; links are correct.
- Convergence (design threads): the reply states its author's position and the design's weakest part; a change of position names the new evidence; every open invariant is a stated default or a question only the other side can answer, as few as that allows.
- Opening: from the opening alone, state the problem and, for a PR body, the change; else it's a finding.
- Reader: you have not seen this thread. List every term or sentence you can't understand, and say in one line what the reader is asked to decide. A decision you can't identify, a pronoun with two meanings, a term not yet seen, a sentence to read twice, or a bold label or fragment standing in for a sentence is a finding.

Write the full findings to <abs>/drafts/<thread>/<name>.review.md.
Final message, in <abs>/drafts/<thread>/<name>.review.out too: exactly CLEAN, or the findings.
```
