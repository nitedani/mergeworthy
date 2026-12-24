---
name: docs
description: "Writing or changing docs a user reads (a docs page, a README, JSDoc, an llms.txt line): the project's docs voice, where the text belongs, the shape, drafting from the closest sibling page, and the docs reader."
---

# Docs

The voice is the project's, never the warm first person of a post.

## Steps

1. **The voice profile:** the project file's `## Docs voice` section (one rule + example page per line), given to every docs author. Missing: read ≥ 8 sibling pages (reference, guide, concept), contributing guide, docs lint and the maintainer's own doc edits (especially what they cut or shorten). Capture opening style, sentence length, notes vs sections, components, links, code-block headers, heading case, section lengths, endings and taboos. Update when later edits contradict a line.
   Run: `git log --author=<maintainer> -p -- docs/ | head -2000` · Record: the `## Docs voice` section
2. **Placement:** where would a user with this task look, and what exists there?
   - Match the kind of page to the content: reference for what a thing is and does, a guide for a task, a concept page for why. Mixing them is the usual fault.
   - A new public thing gets what its siblings have (its own page with its header, a one-line entry in the property list, the index or `llms.txt` line), each as short as its siblings' entries.
   - What another page already says is linked, never repeated. A comparison table gets a row, not a section.
   - A link replaces an explanation, never the code a user copies for their setup: show every case the project's own pages show (each server tab the siblings have), each with working code.
   - A rare case belongs on the page of the thing it concerns, or nowhere.
3. **Draft by imitation, in the shape.** Pick the closest sibling page (same kind, same neighbours in the nav) and the closest section in it; copy its structure, header, sentence order, code block form and note style, and put your content into that frame. Where the frame has no slot for a sentence, the sentence is a candidate for deletion.
   - Lead with the common case and its code, so a reader who stops after the first block has done the task. Details go later, in a `>` note or behind a link, in the order users hit them.
   - Say what a user can act on in plain, idiomatic English (never terse rule-book prose); leave out internals, dependency helpers and defensive edge-case gotchas in guide pages (reference pages may keep them). Never delete or replace an existing conceptual section, diagram (`### How it works`) or a page's main example without the maintainer's OK (the user's, in their own repos), and verify every link and code symbol against head.
   - Describe how it works now, never its history: no "now", "no longer", "instead of", "unlike before". That belongs in the PR.
   - A sentence that says when something applies states its exact condition and one example with real names, in words the docs already use.
   - Keep sections near their siblings' length; one several times longer is probably two pages, or details that don't belong.
   Record: the draft
4. **The docs reader:** a fresh agent with only the rendered page and two sibling pages: can I do the task from this, and which sentences read unlike the siblings or can go? Fix the text from step 3 and run round 2 (`delegate §Review rounds`); what it leaves open goes in the report.
   Open: `delegate/docs-reader.md` · Record: its report
5. **Gates:** the project's docs lint and spellcheck; update `llms.txt` or the index where the project keeps one. In a PR, `converge` covers the docs with the code; docs that disagree with the code: `code §Docs are a claim`.
   Open: the project file's Gates · Record: the gates log
