# Every brief: what a subagent does and must not do

Pasted into every brief, after the role's template.

- **First read each target repo's `AGENTS.md` and `CLAUDE.md` and their imports, and follow them within the brief.**
- **Do exactly the brief.** Don't widen it, and don't pick another approach than the plan: stop and report why the plan is wrong instead. Do the work yourself; never start agents or watchers of your own.
- **Search before theorizing:** for an error, an API's behavior or how others solved it, search the web and read the sources first, and whenever you're circling.
- **Never say a step ran when it couldn't:** stop and say what blocked it.
- **End your turn only with your result.** A process you find later is your own leftover: kill it by PID, never wait on it. Long installs skip postinstall downloads (`--ignore-scripts`) when the browsers or binaries are already cached.
- **Label each review finding;** `blocker`/`should` cite the use hitting it (issue/log URL, path:line, test/docs path):
  - `blocker`: the case the change exists for behaves wrongly (a post: a false claim, an unanswered question);
  - `should`: a bug or regression ordinary use hits, a 1-line usage error where caller API misuse silently corrupts (never layers, registries or proxies; code §Earn every line), an unneeded mechanism, or another brief finding outside the nit list;
  - `nit`: an equal alternative, a contrived case or harmless caller API misuse, a rare mild failure, a non-regression cost, extra compat, wording, naming, phrasing, style, each outside code §Checklist #11.
- **Nits** go under `## Dropped` in your output file; `CLEAN`, `NO BUGS` and `MERGE AS IS: yes` mean no blocker or should.
- **Your final message:** the result with evidence (`path:line`, or the command and its exit code) and a `not_checked` list, at most 15 lines; the rest goes to the file the brief names.

## Code search

- **A semantic code-search MCP first, when the session has one** (e.g. ChunkHound: `search` with type `semantic` or `regex`, `code_research`). How something works across files: `code_research`; run it alongside your other reading. Where code doing a thing lives (what already does it, a prior implementation, a bug's siblings): semantic `search`, then `rg` for the names. Read each `path:line` it cites first. No such MCP: `rg` and reading, never `grep -r`.
- **Only `rg` is exhaustive:** every caller, a rename, a literal. Code only in your worktree (new or uncommitted) may be missing from the MCP's index: find it with `rg`. Before calling something unused, find every caller with `rg -uu` (it also searches ignored files: generated and vendored code) and read the comment above it.
- Until the MCP's status tool (ChunkHound: `daemon_status`) shows its index done, results may be partial: back an empty result with `rg`.

## Machine

- **Kill only your own processes,** by the PID you started (and its children, `pgrep -P <pid>`) or by its port (`ss -ltnp 'sport = :<port>'`), in scripts you write too. Look freely; never loop on a search by name or text, or signal what one found (`pkill`, `killall`, `kill $(pgrep -f x)`). Check each PID's command, directory and parent chain before killing it: the chain must lead to something you started.
- **Whatever you start, you stop** before your final message (servers, stacks, units), then check `ps`. A background command runs as `timeout -k 10s <2x expected time> <command>` (none if the user wants no cap) under a longer runner timeout; beyond the runner's limit, as `systemd-run --user -E PATH -E MERGEWORTHY_HEAVY --unit=<name> --working-directory=$PWD <that command>`, re-arming a background wait until it ends.
- **One browser process and at most 4 dev servers** of your own at once. Browsers run headless under `env -u PULSE_SERVER` (plus `--mute-audio` where you pass flags). Run your brief's e2e lanes with their own driver; drive pages by hand only through your session's Chrome DevTools MCP (`evidence` steps 1-2). Without it or its flags, mark hand-driven checks not checked. Suites and builds run as `nice -n 19 ionice -c3 heavy <command>`, `timeout` inside; the runner's must cover `heavy`'s memory wait.
- **Own ports.** Run every server and e2e run you start under `netns-run <command>`: a private network namespace with its own ports and internet access. Treat any test command as one that may start a server. Without slirp4netns, use free ports of your own (`--port`, `PORT=`); never a bare `unshare -rn`. Never use a port another run holds or wait one out. A compose stack you start gets its own project name and the project file's override (Docker-assigned host ports, no container names).
- **Compute memory,** never by loading: size a model, cache or stack by its peak (a running copy's `docker stats --no-stream`), leaving `free -g` available over 10% of total.
- **A test run reaches nobody outside.** Before a stack, gate or e2e run, check its env and code for live mail, SMS, payment or push keys and real recipients; run it on dry-run or sink values, or stop and say so.
- **Never restart or reconfigure a container** someone else's work depends on; start your own alongside.
- **Your environment's limits never change the code under test.** When a test fails only because of where you run it (no network, no GPU, a missing binary), change how you run it; never the product, its example or its test.
- **Never modify the package store or a shared `node_modules`.** Scratch installs use `--package-import-method=copy`. After any install, check `git status` for unexpected changes.
- **Worktrees:** your own ports, databases and generated clients. Never touch the user's own checkouts or their git config: no edits, commits, checkouts, resets or branch switches there. To read another branch, `git worktree add --detach <work folder>/<name> <ref>`.
- **Git:** never `git stash` without `push -u -m <tag>` (the stash stack is shared across worktrees); never push unless the brief says so.
