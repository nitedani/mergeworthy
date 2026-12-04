---
name: finality
description: "The finality pass, for code that has drifted through many patches, a design thread that has drifted over many rounds, being stuck with every option costing something ruled out, or a request for the ideal design: map, imagine, hunt phantom fixes, converge, close."
---

# Finality

Converges code or a design to the final state that will need no rewrite. `delegate/finality.md` supplies each phase's prompt by role. Called by `converge` step 0 (remaining phases), `design` steps 4 (step 3), 5 and 7 (steps 2–3), and `pull-request` steps 5 (step 3; reshape: steps 2–3) and 6 (step 5); when done, return to the calling step.

## Steps

1. **When:** run it unasked when the work reshapes existing code rather than changing what it does, or a change meant to be small can't be made cleanly because the area has taken too many patches; when you're stuck (every option costs something the user ruled out, or two fixes in the same area haven't held), before bringing options to the user; when someone asks for the ideal design (brainstorming, "in a perfect world", the pinnacle); when a design thread has drifted (three or more rounds of proposals, or replies answering only the latest idea), before the next reply.
2. **Phase A, map:** one mapper for all subsystems when they fit one context, else one per subsystem in parallel, each brief naming its own on a line `Subsystem: <name and paths>`; fresh-context agents (role `research`, `Fan-out: finality step 2`), never the author's.
   Open: `delegate/finality.md` (PHASE A) · Record: `<work folder>/finality/<name>-map-<subsystem>.md` each
3. **Phase B, imagine.** You write the clean problem and its 6–9 frames first (PHASE B — no checkout, project file, current design, file names or options menu); 3 blind branch agents in parallel, `branch1`–`branch3`, then up to two converging agents in parallel from different providers (`delegate §Model class` and its availability fallbacks) with CONVERGE's real context and every branch's frame-labeled lists. The main session applies CONVERGE's decision and stop rules (running any decisive probe before deciding).
   Open: `delegate/finality.md` (PHASE B) · Record: in `<work folder>/finality/` (or the caller's folder): `<name>.<provider>.branch<N>.md`, `<name>.<provider>.converge.md`, and for a drift or reshape pass `<name>-pinnacle.md` (`Pinnacle: <the design>`, `Plan:`, then one numbered line per step) · Run (drift or reshape pass on a branch): `pr-steps finality <that file>` · Hook: pre-bash-guard (a code file's 6th change since review waits for it)
4. **Phase B½, hunt phantom fixes:** when Phase A produced a graph, the adopted converger (else the first available convergence seat in provider order) runs the graph queries; the implementer owns instrumenting guards, running the full suite and e2e, and the removals.
   Open: `delegate/finality.md` (PHASE B½); `code §Removal gate` · Record: `<work folder>/finality/<name>-phantoms.md`: suspects, counters, removals
5. **Phase C, converge:** behavior-preserving, revert-ready commits through an implementer, gates after each.
   Open: `delegate/implementer.md` · Record: commits
6. **The deliverable is the short design doc**, posted through `post` (a gist counts) unless the repo keeps design docs; in a design thread, then `design` step 7's WIP update.
   Open: `post` · Record: the doc's link or repo path
7. **Owner-Safe closure,** last in `converge` step 5: it needs the reviewer's and the shape pass's evidence.
   Open: `delegate/finality.md` (the closure paragraph and its header's glossary) · Record: `<work folder>/finality/<name>-closure.md`
