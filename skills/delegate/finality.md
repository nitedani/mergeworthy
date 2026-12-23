# Finality prompt (map, imagine, hunt, converge, close)

Standards: `~/.mergeworthy/current/skills/code/SKILL.md` §Deep modules, §Phantom gate, §Removal gate. Include `delegate/agent.md`.

The prompt below, filled by role (`finality` step 2 sends PHASE A to mappers; step 3 sends DIVERGE's verbatim instruction and frames to branches, and CONVERGE plus real context to convergers; use the opening drift paragraph only for an existing accreted feature). Its words:
- **The orchestrator** is the main session: it starts every agent the prompt names (the mappers, `finality` step 3's branch agents and converging agents); each agent does its share itself, without starting agents.
- **§A, the shared node schema** is the per-function field list under PHASE A.
- **§B** is PHASE B; **§B½** is PHASE B½; Phase C is the implementer's (`delegate/implementer.md`).
- **§Closure** is the Owner-Safe closure paragraph at the end. *Every SETTLED decision propagated to its named surfaces*: every decision in `<work folder>/decisions/*.md` reached every place that describes it (code, tests, types, docs, PR bodies). *Owning lanes, mutations, reference captures, clean-tree scope*: the lanes that own the changed code (`code §Gates`), mutation probes (`code §Tests`), before/after screenshots, and a `git status` with only in-scope changes, each observed on the head.
- *Fresh Guardian evidence* is Loop B's latest shape report (`converge` step 2).

```
Run a FINALITY PASS on <FEATURE / PATHS>.

This feature drifted through many patches and risks needing a rewrite. Converge it NOW to the final state that needs no rewrite, in three phases:

PHASE A — MAP.
Build a line-by-line knowledge graph of the ENTIRE feature across subsystems using one shared node schema; the orchestrator assigns mapper agents.
Subsystem: <name and paths>
- For EVERY file: its role and why it is separate.
- For EVERY function/class/constant (internals too):
  - purpose (what it decides, not its name paraphrased);
  - inputs/outputs, state read/written, invariants relied on and maintained;
  - call/data edges by module path (cross-subsystem edges especially), failure behavior;
  - cognitive-complexity flags (deep nesting, mode flags, implicit protocols, distributed state machines);
  - ACCRETION SCARS with line refs (vestigial params, unused generality, patched shapes, duplicated concepts, mismatched names, contradicting comments, historical seams).
- Each mapper ends with: the core concepts (the few ideas that explain the rest of the subsystem), hidden couplings, heaviest cognitive-load points ranked, and rewrite-from-scratch notes.
Mappers are read-only; graphs are artifacts.

PHASE B — IMAGINE.
Diverge first, then converge; mixing them kills the ideas, because the critic strangles the generator.
DIVERGE: write the problem clean, as its users would state it: what
must happen, what it may never cost, and the facts of the outside world it lives in (platform
APIs, runtimes, networks). No current design, no file or function names, no project terms, no
hint of how it is solved today: those anchor the branches on what exists. Pick 6 to 9 distinct frames:
1 or 2 drawn from that clean problem itself (the ways it fails, the people it serves, a field that
solved its like), never from the current solution, each with a vantage prompt you write; the rest
from the table below, mostly tagged code or design and at least 1 tagged wild (a row with both
tags counts for both). The orchestrator starts 3 branch agents in parallel, each given as design input only the
clean problem, the names and vantage prompts of 2 or 3 of those frames (no frame given twice) and
this instruction, verbatim:
"You are in DIVERGENT mode: a generator, not a critic. For each frame, under its name, design as its persona:
first the 3 obvious designs a senior engineer would give in thirty seconds from its vantage,
marked obvious, then 6 more past them, each changing an assumption, a responsibility or a
mechanism of those first 3, into the awkward middle nobody walks into. Each design is one or two sentences
and a one-line rationale. Do not evaluate, rank or hedge."
No branch sees another's output: branches that see each other anchor each other, and the run
collapses into one wider thought. Breadth means different underlying assumptions; ten variations
of one design are decoration.
| Frame | Vantage prompt | Tags |
|---|---|---|
| hardware engineer | You think in latency, memory layout and physical limits. Re-ask this as a firmware problem: what do the bus, the cache and the timing budget say? | code, wild |
| regulator | You audit systems for compliance and failure modes. What must be provable, traceable or refusable here? | design |
| 10-year-old | You have never seen software. Describe naive, unencumbered approaches; ignore convention. | wild |
| attacker | You are out to break it. Find how your obvious designs are exploited, fail or are sabotaged, then invert each attack into a design. | code, design |
| biology | Transplant a mechanism from biology (immune systems, plasticity, cell signaling, evolution) and force-fit it onto this problem. | wild |
| logistics | Take queues, batching, just-in-time, hub-and-spoke, returns and last-mile, and apply them literally. | code, design |
| game designer | What are the loops, rewards, friction, save states and skips? Treat the user as a player. | design |
| markets | Treat it as a market: buyers, sellers, market-makers. What would an auction or a clearing house be here? | design, wild |
| inversion | Ask how to guarantee the goal fails, then negate each answer back. | code, design |
| $0, one hour | No money, no team, one hour: the crudest version that still does the load-bearing thing. | code |
| infinite budget, ten years | Unlimited compute and engineers for a decade: the maximalist version. | design, wild |
| no load-bearing assumption | Name what your obvious designs take as fixed and the clean problem doesn't require (the framework, the store, request-response). It is gone: what is possible now? | code, design, wild |
| speedrunner | Find the glitches, skips and out-of-bounds tricks: the abusive but legal path to what the users want. | code, wild |
| ant colony | No planner: many simple agents, local rules, trails. How does it solve itself? | code, wild |
| 3am on-call | You are paged at 3am when this breaks. What design never pages you? | code, design |
(The frames and this phase's method are adapted from github.com/UditAkhourii/adhd, Copyright (c) 2026 ADHD contributors, under the MIT license in `delegate/adhd-LICENSE.txt`.)
CONVERGE: only now does reality come in: the orchestrator gives the clean problem, the real context (Phase A's
graph when mapped, plus as applicable: traced code, root cause or goal, prior art, invariants, extension-point
prototype and maintainer suggestion) AND every branch’s frame-labeled lists to up to TWO parallel convergers
from different providers (`delegate §Model class`, blind to each other). Each clusters designs by angle
("remove the server", "cache-shaped", "batch window") against baselines: obvious designs, "not building it",
any extension-point prototype and the simplest distinct alternative. Any design breaking an invariant or the
clean problem's limits is ineligible (score `0` if a required baseline, with its one-line reason). Each ranks
survivors on merit (correctness, fast-path cost, edges, interface size/depth, simplicity; novelty earns
nothing), rates every candidate 0–10 (`pull-request §Rating`) and flags traps (hidden cost, false economy,
won't scale, premature abstraction). If no branch dropped the shared assumption, name it and add one candidate
that drops it. Deepen the best 3 non-traps (how each works in 4–8 sentences, load-bearing risk, first concrete
step, and 3–5 child designs judged like the rest). A non-obvious design wins only by beating the best obvious
one and every simpler baseline; write `SIMPLER: <candidate and sketch> — <probe> — <what breaks, nothing, or
pending>` per distinct simpler alternative, answer a rejected maintainer suggestion with another way to reach
its goal (measured or pending probe), and pick one winner (never "here are the options"). If none survives,
list the blocking constraints instead of a pinnacle. From the winner state the PINNACLE design — the shape
from scratch knowing everything the context knows, with NO obligation to the current file layout. Synthesis by the orchestrator (no extra prose round): run any pending assumption, baseline, blocking-constraint
or tie-break probe (for one rejection + one recommendation, test that constraint against the recommendation),
discard any falsified candidate, and decide among remaining eligible candidates (simplest baseline included);
if none survives, report the blocking constraints and stop (or bring an unresolvable product fork to the
maintainer/user).
Design pressures:
(1) every module must state why its complexity is essential ("essential because <specific reality>") or be collapsed;
(2) one small documented vocabulary, readable by a maintainer new to this domain;
(3) quarantine brittle third-party/version edges behind a small seam (only for present dependencies, never hypothetical ones);
(4) NO PHANTOM HOLES FROM PARTIAL READS — name the layer that should handle the behavior, check the full map (or trace every entry point across layers when Phase A was skipped), drop the finding if any layer handles it, else provide a plausible trigger or document it as accepted;
(5) keep cognitive complexity low;
(6) every corrective mechanism passes the PROMISE test — name the promise and who chose it (for fresh designs, the justifying invariant); flag mechanisms for removal when only their own code and tests imply the promise;
(7) NO UNASKED PROTOCOL/STATE ESCALATION — never invent a new wire protocol, query param, HTTP endpoint/header, server-side parking/state machine, or cross-tab lock to avoid an edge-case difference vs `main` without explicit user approval (`GENUINE-FORK: protocol:`).
Output (written to each converger's assigned report path): the rated candidates table (including required
baselines), `SIMPLER:` lines, the pinnacle architecture (or blocking limits), and a numbered plan (behavior-
preserving refactors for an existing feature; implementation and verification steps for a fresh design).

PHASE B½ — HUNT CREPT-IN PHANTOM FIXES.
Past phantom holes may already be IN the code, and they are hard to see because a crept-in
phantom fix looks identical to legitimate defense-in-depth — the difference is a fact about the
REST of the system. Run these graph queries:
(1) RESPONSIBILITY COLLISIONS — for each failure mode (reconnect/retry/dedupe/timeout/ordering/
    cleanup), list every node claiming to handle it; >1 claimant across layers = suspect set, and
    the phantom is usually the wrong-altitude one;
(2) UNREACHABLE GUARDS — instrument suspect defensive branches with counters and run the full
    suite + e2e through REAL entry points; a counter stuck at zero is the signature (unit tests
    poking the branch directly don't count — that's the test MAINTAINING the phantom);
(3) ALIBI COMMENTS — "in case X…" where the graph shows another layer's contract forbids or owns
    X;
(4) STACKED IDEMPOTENCY — retry over retry, dedupe over dedupe, recovery duplicating the
    caller's recovery;
(5) PROVENANCE — fixes that landed without a failing repro, and fixes born in audit rounds whose
    promise no one ratified.
REMOVAL ORDER (the danger is a phantom MASKING a real upstream gap):
- first prove ownership at the owning layer with a test THERE;
- only then delete the duplicate;
- prove the deletion by the owner's test staying green AND the deleted guard's zero
  reachability count — AND the owning product lane green (units are not a verdict).
- If the counter fires, it was not phantom — you found a real upstream gap or genuine shared
  responsibility; move it to the owner deliberately, never keep both.

PHASE C — CONVERGE.
Execute the convergence plan:
- separate revert-ready commits,
- behavior preserved (every moved mechanism's tests move with it; transient probes re-run and
  lethal in the new home — a refactor voids prior probe results for moved code),
- adversarially gated before push.
Keep convergence behavior-preserving; ask external maintainers about behavior or public-surface
changes and decide changes authorized by the user’s task (`code §Owner code and authority`).
Finish by distilling the graph into a short design doc a maintainer can read in one sitting: the
concept list, the stable/brittle boundary, the glossary, how it all fits together.
Then run Owner-Safe closure reconciliation:
- prove every SETTLED decision propagated to its named surfaces;
- every unit/finding is closed or held with a reason;
- code/tests/docs/types/UI/PR state agree;
- reviewer and fresh Guardian evidence is attached;
- CI, owning lanes, mutations, reference captures, and clean-tree scope are observed.
Finality is not complete while any of those joins disagrees.
```
