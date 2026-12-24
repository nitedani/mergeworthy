---
name: code
description: "The standard every diff meets: code, tests, comments, module shapes. Read it before writing or judging code; its Checklist is what the shape pass checks."
---

# Code

### Before writing

- Read three sibling files: note sentence length, comment density, naming and platform wording.
- **Find what already does it.** Search for code doing the same work (`delegate/agent.md` §Code search) and `rg` the constants, literals and imports the new code will use; reuse the existing function, and when it needs a fix to be reused, that fix is part of this diff. Never claim something is missing without linking the code. In a program of PRs, search the sibling PRs too, open and merged: when one already enforces a rule, extend that layer, never add a second check.
- **Behavior before removal.** Before removing, moving or rewriting behavior, inventory what exists (triggers, paths, gates, dependents) and run `git log -S <symbol>`. Keep all of it unless asked; update dependents and retain original comment/doc wording. After a move, rename, or word/item fix, `rg` the repo and each sibling PR's diff for every remaining copy.
- **Read the contract first.** The feature's docs page, JSDoc and README say what it promises; the change keeps every sentence, or changes one per §Docs are a claim.
- **Work in four passes** (after github.com/Leonxlnx/unlazy): build the whole interaction, no placeholder or "later" (users change their mind, go back, reload, mistype, use the keyboard, leave halfway); reread as the domain expert and replace shortcuts; hunt defects in the edited files and list each in your report (`task §Dispositions`); polish; repeat until the hunt finds nothing. When fixing a class of issue across the code, name the anti-pattern first, never one syntax token.

### Root cause

Fix the producer at the root; never document around a defect or filter bogus output in one consumer or renderer with a hardcoded list while the producer still emits it. Telling users to work around the product ("may miss for 60 s") is a bug to fix, upstream included, unless the user accepts it.
- A workaround for another project's bug ships only after filing it there (issue or PR), with `TODO: remove once <issue or PR link> is released` beside it.
- These need the user's OK with a written reason the root fix is impossible: parsing twice, encoding solely to bypass a transport limit, retry or reload loops, old-runtime branches, silent fallbacks.
- Unreleased, experimental or pre-1.0 code gets no compatibility shims; losing behavior from `main` is still a regression.
- Before an upstream PR, find which side relies on unpromised behavior (hook order, file layout) and fix that side first, ours included.
- Before changing a mechanism (hook, scheduler, agent lifecycle), state how it starts and what running and finished look like, checked against one real observation.

### Earn every line

A reviewer's, verifier's or shape pass's finding is a candidate, not a mandate; **decline by default** any finding that adds code for a synthetic probe, an ECMA corner case, or scope the user cut. Before it becomes code, a test, a doc or an option, ask:
- **How likely does a real user hit it, and what happens then?** A contrived case gets no code however severe its failure, nor does a rare one failing mildly or arguably as asked: nits (`delegate/agent.md`). Silent wrong data (misattribution, lenient parse hiding cause) is never mild: fix at root.
- **What does `main` do for the analogous case?** Add guards, asserts and caches only where `main` has an analogous one. `main` having the bug too is no reason to drop it.
- **What does it cost** in lines, new state and tests? A few lines for a rare case is the cap.
- **Would the maintainer write it?** Lean code, no special-casing. Performance stops at plain conventional code winning the order of magnitude; further shaving waits for a user ask.
- **No review-round accretion:** on caller API misuse (nesting a wrapper in itself, mixing incompatible forms, writing to properties the API doesn't document; writing to the value the caller received and §No regressions' second-copy patch are supported, ordinary findings): 1-line fail-fast usage error if it silently corrupts (overriding the analogous-guard check), else decline — never layers, registries or proxies. Never widen scope in review/bot rounds or re-add a declined mechanism.

It judges findings and patches; a design's shape goes through `design`, the parts it adds through §Shape that gets merged. Record the judgment as the finding's ledger outcome (`declined: <why>`, `delegate §Review rounds`). When unsure, don't add; ask with a recommendation. A converged PR is the smallest clean diff that does the job and reads as obviously right to its maintainers.

### Shape that gets merged

Before opening a PR, look at the maintainer's recent merged PRs (and ours in that repo): what they keep and what they cut.
- **One purpose, small:** under ~50 lines when possible; past 100 changed non-generated files or 2500 added+deleted non-test/non-docs lines vs base (600 when `scope.md` holds `Minimal: <user's words>`), `gh pr ready` blocks without `Size waiver: #<this PR> <user's words>` there. Each user-visible fix is its own PR; sibling cases stay together (`pull-request §Rating`); internal cleanups go in one refactor PR; separate items get separate commits.
- **No unasked surface:** `approach.md` says `New surface: none`, or one line per surface the change adds that users or other code see, `New surface: <it>, asked: "<user's words>"`, or plain `New surface: <it>` once `scope.md` holds `Protocol approved:` for it (an endpoint, query param, header, wire protocol, server state, cross-tab coordination, public option or API). `pr-steps approach` refuses one without an ask until `scope.md` holds `Protocol approved: <user's words>`: drop it, or ask (`GENUINE-FORK: protocol:`).
- **Features:** before opening or readying a PR, list in `scope.md` each added feature, control, code path, repo, background loop and fallback beside the user's words, reproduced defect or decision needing it. Remove the rest: one per ask, and no unasked fallback or re-check on a user-owned machine (it hides a fault to fix, §Root cause).
- **Docs:** main usage and one example, plus `llms.txt`; no edge cases, nothing obvious.
- **Deletions:** every comment, guard, assertion (`assert*`, `invariant`, Python `assert`) or workaround the diff deletes gets one line (`## Deleted assertions` in verify/shape for removed assertions, and in the PR body) with evidence it is obsolete; otherwise keep it.
- **A test app imports the package by its name,** never by a source path.
- A new dependency never joins an open PR the maintainer hasn't agreed to.

### Tests

- **Tests follow the repo's habit.** Where the maintainer removes PR-proving tests (project file or merges), none reaches ready; the review's `Reproduction:` line is the proof (`converge §Small fix`, `delegate/verifier.md`). Where they keep regression tests, keep them; never test message text, comments or dead code. Add at most one permanent e2e assertion per capability in an existing test app, and unit specs only for tricky pure algorithms (read `Unit specs: restricted` and `E2E: <globs>` in the project file's `## Tests`; when restricted, justify each added or net-expanded unit spec with `Unit-spec: <path> — <why>` in the commit message or this checkout's work-folder `scope.md`).
- **Expected values come from outside the implementation:** a literal, the issue, or a worked example; never recompute them with the same algorithm or snapshot the code's own output.
- **A test runs the real code it claims to cover.** Swapping in a stub, mock or source path alias — or skipping assertions when the feature is missing — passes whether the code works or not. Run the real code and the real integration it proves (the framework's own server and the PR's packed package build, even where existing tests alias to source). Stand-ins only for network, time, third parties, or a dependency §Deep modules lets a test substitute. Place spies on the prototype chain the code reads through, never directly on the object where the code can overwrite them. Before committing a new test, revert the covered line, then break the claimed behavior a second way, confirm it goes red each time, restore it and report the probes.
- **A mutation probe:** when you remove, merge or move a test or a guard, revert the production line it guards and check a remaining test goes red; record the probe.

### Names

Every new name follows its siblings; a public one gets a one-line "name → what it does in every case" check, and reflects one responsibility. A new option needs a named user scenario that can't be served without it.

### No regressions

Anything working on `main` that fails on head under realistic usage (§Phantom gate) outside user-cut scope is a regression: fix it, never list it as a limitation — unless avoiding an externally forced edge case needs an unasked surface: ask first (§Shape that gets merged). Caps our own design creates (retry budget, shared writer lock) that break realistic use are regressions to redesign; external limits cite their source. Rows worse than `main` beyond run-to-run spread are regressions.
- **A performance change** ships only on a maintainer's ask or a measured user-visible gain (throughput, latency); a count of allocations, bytes or ns alone is a nit. A "no regression" ask is answered by the benchmark below, not by optimizing.
- **Code that touches a body, a buffer, a stream or cancellation** (a request or response body, `ReadableStream`, `tee()` or `clone()`, an `ArrayBuffer` or typed array, `AbortSignal`, a property patched onto a built-in object) is checked against every item below, every time: by the implementer before each commit, and by the verifier. Each answers every item by its name under `## Bodies and streams`, one line each: `- <name>: <the probe run and what it showed>`, or `- <name>: not reached, because <reason>` (the list holds even where `pr-steps verify` doesn't check it). A transport or hot path gets the same list; when unsure whether a diff touches one, it does.
  - **Cancellation** travels both ways: a cancelling consumer or aborting client stops the source; a failing source fails the consumer, never hangs it.
  - **Backpressure** holds: read on demand.
  - **Cap:** every buffer has one, an unread `tee()` or `clone()` branch included, and at most one copy is made before the cap is checked, however many callers read it (read the body from five callers in one request: one copy).
  - **Release:** listeners, timers and readers are released on every exit path, and an object the code still needs after a listener is removed is referenced from somewhere that outlives the listener.
  - **Read once:** a stream is read once, or copied before its first read.
  - **Ownership:** each reader gets bytes of its own; writing into one reader's bytes, or detaching its `ArrayBuffer` (`structuredClone(buf, {transfer: [buf]})`), leaves the next reader's bytes intact.
  - **Failure:** a read that fails or is aborted leaves the object as before it (`bodyUsed`, `body`, `clone()`), with no failure cached.
  - **Sources:** every place the bytes can come from on every host the code ships to (the runtimes the CI workflows run, else the package's `engines` and adapters): a body the host already read (`rawBody` on Google Cloud Functions), one already streamed, a null body, a runtime where `new Request(req)` takes the original's internal stream and so bypasses a patched getter (workerd: probe under `wrangler dev`).
  - **Second copy:** when patching a shared object (unless the repo forbids duplicates: `not reached, because <link>`), load two library copies: neither throws nor wraps twice (`Symbol.for(...)` on a `configurable: true` property); else `not reached, because nothing is patched`.
- Probe each on every runtime the code ships to (list them in the project file's `## Gates` as `Runtimes: node, bun, cloudflare`; `pr-steps gates` needs a passing line naming each): cancel mid-stream from each end, a body past runtime caps (Node: 1 GiB) into a slow consumer, listener counts after many requests. Deterministic probes become tests per §Tests; timing goes to the repo's base-vs-head benchmark (never shrink its cell set ad-hoc; when the diff touches `## Gates` `Hot paths: <globs>`, `pr-steps gates` needs a passing line naming `bench` and the base branch): all baseline scenarios plus boundary runs around changed thresholds and concurrent readers, alternating N ≥ 3 (throughput, p50/p99, peak memory, request count, reconnects). A cell worse than `main` beyond run-to-run spread is a regression: trace its source lines (not only a bisect or theory like Little's Law) and fix, redesign or revert; fork only when those lines and a cited external constraint rule out parity for an option, following always-on "Do, don't offer" (including its `protocol:` exception).
- **UI and runtime fixes** are shown working in the real app (`evidence`); unit scripts alone don't count. New UI ships after a fresh reviewer (never the main session) passes the hierarchy and noise of its full-page screenshot at real viewport with real data. For page-load changes, record a screencast from navigation to settled and count every visible pop-in and shift (host page included), never judging by how fast your own pieces finish.

### Deep modules

Aim for deep modules wherever code is written, designed or restructured: a lot of behaviour behind a small interface, at a clean seam, testable through that interface. Use these terms in design analysis; outward prose uses the reader's words.
- **Module**: anything with an interface and implementation (function, class, package, vertical slice).
- **Interface**: everything a caller must know: types, invariants, ordering, error modes, configuration and performance characteristics.
- **Implementation**: the code inside.
- **Depth**: behavior behind a small interface (deep = lots hidden; shallow = pass-through), not a line ratio.
- **Seam**: where behavior changes without editing in place; where the interface lives.
- **Adapter**: a concrete implementation at a seam; a role, not a size.
- **Leverage** (caller value) and **locality** (one place to change or fix).

Principles:
- **Depth belongs to the interface.** Build deep modules from smaller parts; their internal test seams stay private.
- **Deletion test:** if deleting the module removes complexity, it was a pass-through; if complexity reappears in callers, keep it.
- **Test the interface:** callers and tests cross the same seam; testing past it means the wrong shape.
- **One adapter alone doesn't justify extensibility.** Add seams only for present variation or a named unstable dependency.
- **Shaping an interface,** ask: fewer methods? simpler parameters? more hidden inside?
- **For testability:** accept dependencies rather than create them; return results rather than produce side effects.

**Deepening a cluster of shallow modules:** classify each dependency first: its category decides how the deep module is tested at its seam.
- **In-process** (pure computation, in-memory state): merge and test through the new interface; no adapter.
- **Local-substitutable** (local stand-in, e.g. PGLite for Postgres): test with it; seam stays internal.
- **Remote but owned** (your services over a network): port at the seam; injected transport adapter (in-memory in tests, HTTP/queue in prod).
- **True external** (a third party you don't control): an injected port, a mock adapter in tests.

**Tests after deepening:** replace shallow-part tests with outcome assertions through the deepened interface.

### Comments

At most one line in plain, idiomatic English (never compressed rule-book prose), literally true, stating a constraint the code can't show. No links to source (a workaround's TODO links its upstream issue or PR), and no comparison with old code ("instead of", "now", "no longer").

### Phantom gate

Every fix passes it — no code for contrived cases or caller API misuse (decline, or a 1-line usage error on silent corruption; never layers, registries or proxies). A fix is phantom, and must not ship, if any of these holds:
- **No realistic usage reaches it** (documented usage, each host it ships to, a caller writing to what it got, or §No regressions' second-copy check unless the repo forbids duplicates), except §Earn every line's usage error. Synthetic fault-injection and ECMA-pathology probes (throwing getters/`Proxy` traps, `delete globalThis.*`, `vm` realms, boxed primitives, fake synchronous-reentrant stubs, mid-call mutation, synthetic deep stacks) are phantom. Trace both ends: a bug another layer owns is no bug.
- **It changes a deliberate behavior,** such as a usage error the code raises on purpose, a documented limit, or an owner's design.
- **It is a mechanism for an unreachable state:** assert the invariant or add nothing.

Every fix also keeps usage errors visible (a silent fallback only per §Root cause), fixes the root cause with the smallest diff without new protocol concepts, handshakes or probes unless asked, and goes at the call site, not into a changed default that other callers depend on.

### Removal gate

"No test fails without it" doesn't prove a mechanism is phantom. Before removing a guard, a dedup, a retry or a memo:
- **Probe the symptom** the mechanism prevents, through realistic usage (§Phantom gate's list) against the real threshold: listener counts and MaxListeners warnings, timers, memory, ordering, duplicate delivery.
- **In the owning lane** (§Gates), not only in unit tests.
- **A realistic product-shaped failure keeps it,** recorded as GENUINE-CONFIRMED with its failure text (synthetic probes never prove a mechanism genuine); count confirmed-kept beside deleted ones.
- **Repaired twice is suspect.** Re-probe whether a mechanism repaired twice needs to exist at all.

### Owner code and authority

- **Owner code is deliberate,** in the user's repos too. Never trim, "simplify" or delete it on an agent's reading alone (make it an OWNER-DECISION row) unless the project file says all code is ours. Reviewers report new user instructions to the main session, which records standing taste rules and scope cuts under `## Banned patterns`, `Implementer: <driver>` under `## Agents`, and sweeps all open PRs in the task — never patching only one named line. Restore any owner line removed without authority.
- **User's own repos:** edit inside classes and modules as needed; replacing, removing, merging, splitting or moving responsibilities between them unasked goes as OWNER-DECISION. A requested rewrite replaces all old code. A removal past §Removal gate is made and reported with its probe.
- **External maintainers:** their requests are settled decisions; record each with its link and date, and do it as asked or ask back with a recommendation, never decide otherwise and inform. Ask them before changing their code's behavior or public surface; refactors preserve behavior. The newest statement on a subject wins: re-read the thread before citing anyone.
- **A security or bug fix closes only the hole.** A change to what a legitimate user sees or can do (a field made read-only, a value now rejected that the UI sends) is the owner's product decision: a decision block in the PR body (`writing §Forms`), or its own decision issue (`open-issue`) when no PR carries it; never part of the fix.

### Docs are a claim

Every sentence about behavior in docs, a README, JSDoc, a changeset or a code comment ("copy", "never", "every") is a claim, checked against the head like code. When they disagree, fix whichever is wrong: the code when the docs' promise is clearly intended and the fix is straightforward, the docs when the code is what the owner chose. Otherwise ask the owner on the open PR: the doc line, the observed behavior, the question. The project file overrides this per repo.

### Gates

- **A lane** is one CI job's way of running the product: a runtime, an adapter, a transport or a build mode. The owning lane of a mechanism is the one that runs the code it lives in.
- **Quick gates, after every commit:** format, type-check, units, and each CI job failing on a PR it updates, run here as `<job>: <command> -> exit 0`; `pr-steps quick <log>` records them before a collaboration push or `gh pr create`.
- **Full gates, before `ready`, a push to a ready PR (unless `Push: before gates`, `merging` step 1) and a merge:** the quick gates; spellcheck and docs lint; the released-API or public-surface check; runtime-specific lanes. Build the list from the repo's CI workflows, never by hand.
- **Heavy lanes, at the same points,** on each PR's head: build, then the heavy lanes the project file lists (production-mode e2e, every adapter or transport, the examples).
- **Gates fail closed:** a gate that errors or can't run is red. A failure that doesn't repeat is still a finding: find its cause, or file it with the logs, before calling anything green. "N passed" with a non-zero exit code is red, and so is exit 0 with no test run (a filter that matched nothing); quote the exit code and the count of tests run, never a log tail.
- **Name the head:** every claim names the head it ran on. A known base bug that a lane shows is recorded as the base's, with the evidence that the base fails it too.

### Git

- Stage files by name; never `git add -A` on a tree you share.
- Rewrite only local, unpushed commits, and only to fix that same commit (a red gate on it, a comment that isn't true) or to replay them onto commits others pushed. Never propose mutative git operations to the user.
- Write prompt and text files with a quoted heredoc (`<<'EOF'`): an unquoted one runs the backticked commands inside the text.
- Refactor commits are separate from behavior commits; a red gate on a commit means fix that commit, never a patch on top.

### Checklist

1. **Bloat:** dead code, speculative surface, duplicate intent, silent early returns (`if (!x) return` / `return null`) replacing assertions (→ restore assertion), custom test scripts left in the repo (→ delete), a move, extraction or removal no ask or defect needs (→ revert).
2. **Quality:** every file, function and piece of logic rated with its reason (`delegate/shape.md`, steps 2–3).
3. **Problem variability:** every flow rated 0–10 on solution optimality, with a better alternative sketched for low scores.
4. **File placement** per the repo's established structure.
5. **Mechanism census:** every added corrective, lifecycle, listener, monkey-patch, cache or cleanup mechanism (every one, not only those blame dates to a fix round; fix-round = presumptively accretion) with its named user-visible scenario (a review report alone is none) or NO NAMED SCENARIO, the promise it implies (with docs or types evidence), 1-mechanism-per-responsibility check (flag overlapping cleanups/registries), project-file `## Banned patterns` check, weaker alternative, and verdict GENUINE / OVERBUILT / SUSPECTED-PHANTOM with lines saved. Removal per §Removal gate.
6. **Essential vs accidental complexity:** keep hard-problem complexity, cut solution-generality bloat.
7. **Invisible optimizations:** cut scale-only machinery and unconventional tuning; surface (don't cut) optimizations with a real viability cost.
8. **No introspection or noise surface.**
9. **Deep modules:** shallow modules and misplaced seams (§Deep modules).
10. **Fowler smells:** Mysterious Name, Duplicated Code, Feature Envy, Data Clumps, Primitive Obsession, Repeated Switches, Shotgun Surgery, Divergent Change, Speculative Generality, Message Chains, Middle Man, Refused Bequest.
11. **The 10-second pass** (`## 10-second pass`): names confessing mixed responsibility, mutating `get*`/`waitFor*`/`is*` queries, mixed positional+options params `(a, {b}, c)`, nested multi-arg call chains, control flow or callbacks nested 3+ levels, empty-string sentinels, import aliases, boolean-flag commands, ternaries where flat `if` reads cleaner, `!` non-null assertions or `as any`/`as never` casts, crammed long lines, manual stack machines or CPS trampolines replacing plain recursion without a measured realistic overflow, nested `try`/`try` patchwork, and rewritten files harder to read or far larger than base; fixed as classes, one commit per class.
12. **Test and comment mass,** priced like code: tests proving the identical behavior, permanent tests beyond §Tests, harnesses that should have been transient probes, narration and justification comments, JSDoc walls. Soundness oracles and named-counterexample regressions for documented contracts stay.
13. **Comments** per §Comments; **names** per §Names; reuse per §Before writing.
