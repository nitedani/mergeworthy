#!/usr/bin/env bash
# Tests for a change's proofs (hooks/change.py): pr-steps preflight, approach and join, and the hooks that wait for them. Usage: tests/change.sh [repo root]
# Runs under a temp HOME; prints "case: <got> (want <want>)" and exits 0 only when every case gives what it wants.
set -u
R=$(readlink -f "${1:-$(dirname "$0")/..}")
export MERGEWORTHY_PYDEPS=${MERGEWORTHY_PYDEPS:-$HOME/.mergeworthy/pydeps}
unset T3CODE_THREAD_ID T3CODE_HOME
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT; export HOME="$T/home"; mkdir -p "$HOME"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
fails=0
check() { echo "$1: $3 (want $2)"; [ "$2" = "$3" ] || fails=$((fails+1)); }  # name want got
clone() { # <name>: $T/<name>, a clone of a hosted repo on main, its origin a bare one here
  git init -q --bare -b main "$T/$1.git"; git init -q -b main "$T/$1"; C="$T/$1"
  git -C "$C" commit -q --allow-empty -m base; git -C "$C" remote add origin "$T/$1.git"; git -C "$C" push -q origin main; git -C "$C" remote set-head origin main; }
steps() { local d=$1; shift; (cd "$d" && bash "$R/bin/pr-steps" "$@" 2>&1); }  # <dir> <pr-steps arguments>
pre() { steps "$1" preflight 'none, because no UI' >/dev/null; }
plan() { # <name>: an approach.md of its own
  printf 'Root cause: src/a.ts:3 does it\nBasis: request: "fix it"\n| Candidate | Rating | Why |\n|---|---|---|\n| Not building it | 3 | the bug stays |\n| Fix it | 8 | one place |\nNew surface: none\nShared assumption: the bug is in this repo\nProbe: rg -l a.ts -> only src/a.ts\n\nChosen: Fix it\n' > "$T/$1.md"; echo "$T/$1.md"; }
app() { steps "$1" approach "$(plan "$2")" >/dev/null; }
edit() { python3 -c 'import json,sys; print(json.dumps({"tool_name":"Edit","tool_input":{"file_path":sys.argv[1]+"/a.ts"},"cwd":sys.argv[1]}))' "$1" | python3 "$R/hooks/pre-design-gate.py" 2>"$T/err"; echo $?; }
commit() { # <dir> [the line before it]: the commit check; its identity is computed, so the identity check passes it
  python3 -c 'import json,sys; print(json.dumps({"tool_input":{"command":"id=42; "+sys.argv[2]+"git -c user.name=me -c user.email=${id}+me@users.noreply.github.com commit -m x"},"cwd":sys.argv[1]}))' "$1" "${2:-}" | python3 "$R/hooks/pre-bash-guard.py" 2>"$T/err" >/dev/null; echo $?; }
launch() { # <dir> <approach.md>: an implementer launched on it
  python3 -c 'import json,sys,time; print(json.dumps({"tool_name":"Agent","cwd":sys.argv[3],"tool_input":{"prompt":f"You implement the fix in {sys.argv[1]}.\nApproach: {sys.argv[2]}","description":f"impl {time.time_ns()}"}}))' "$1" "$2" "$T" | python3 "$R/hooks/pre-agent-dedupe.py" 2>"$T/err" >/dev/null; echo $?; }

# #118: a branch cut from origin/main tracks it, in a clone whose main hosted a change before; then it is pushed by URL under another name
clone a; pre "$C"; app "$C" onmain
git -C "$C" switch -q -c pr origin/main
check "BLOCK: a branch tracking origin/main has none of main's proofs, for an edit and a commit" "2 2" "$(edit "$C") $(commit "$C")"
check "the refusal names the branch and how to join a change" 1 "$(grep -c 'branch pr\b.*pr-steps join <' "$T/err")"
pre "$C"; app "$C" fix; git -C "$C" push -q -u "$T/a.git" HEAD:refs/heads/other
check "its own proofs count after a push by URL to another name" "0 0" "$(edit "$C") $(commit "$C")"
git -C "$C" worktree add -q -b impl/one "$T/one" origin/main
check "BLOCK: a helper's worktree at the base, before it joins" "2 2" "$(edit "$T/one") $(commit "$T/one")"
check "pr-steps join <the change's approach> && git commit passes in one command; after ; it waits; joining a path no change has proves nothing" "0 2 2" \
  "$(commit "$T/one" "pr-steps join $T/fix.md && ") $(commit "$T/one" "pr-steps join $T/fix.md; ") $(commit "$T/one" "pr-steps join $T/nope.md && ")"
steps "$T/one" join "$T/fix.md" >/dev/null
check "it edits and commits once it joined the change, whose approach main never got" "0 0 0" "$(edit "$T/one") $(commit "$T/one") $(git -C "$C" switch -q main; steps "$C" preflight 'none, because no UI' >/dev/null; grep -c "$T/fix.md" "$HOME/.claude/pr-steps/change.$(git -C "$C" config branch.main.mwchange)")"
own=$(git -C "$C" config branch.main.mwchange)
check "BLOCK: joining a change from a branch already on another, which stays on its own, and joining a path no change has" "1 $own 1" \
  "$(steps "$C" join "$T/fix.md" >/dev/null; echo $?) $(git -C "$C" config branch.main.mwchange) $(git -C "$C" switch -q -c loose; steps "$C" join "$T/nope.md" >/dev/null; echo $?)"
check "BLOCK: an approach.md another open change has, naming the join" "1 2" "$(steps "$C" approach "$T/fix.md" | grep -c "pr-steps join $T/fix.md") $(edit "$C")"

# a change with an approach and no preflight: its parent hears it at the launch, not its helper at the first commit
clone b; git -C "$C" switch -q -c pr; app "$C" half
check "BLOCK: an implementer launched on a change with no preflight, naming what the parent runs" "2 1" "$(launch "$C" "$T/half.md") $(grep -c 'pr-steps preflight' "$T/err")"
git -C "$C" worktree add -q -b impl/half "$T/half" main; steps "$T/half" join "$T/half.md" >/dev/null
check "BLOCK: its helper waits for the preflight alone" "2 1 0" "$(edit "$T/half") $(grep -c 'no `pr-steps preflight` record' "$T/err") $(grep -c 'pr-steps join' "$T/err")"
pre "$C"; check "the parent's preflight reaches the helper, and the launch passes" "0 0" "$(edit "$T/half") $(launch "$C" "$T/half.md")"
git -C "$C" worktree add -q -b topic "$T/topic" main; app "$T/topic" topic; git -C "$C" switch -q --orphan shots; git -C "$C" commit -q --allow-empty -m pics
check "BLOCK: the same for a linked worktree's change, while the main worktree is on a branch that shares no history" 2 "$(launch "$T/topic" "$T/topic.md")"

# the branch's name is no identity
clone c; git -C "$C" switch -q -c feat; pre "$C"; app "$C" feat; git -C "$C" commit -q --allow-empty -m f; git -C "$C" push -q origin feat
git -C "$C" branch -q -m feat renamed; check "a renamed branch keeps its proofs" 0 "$(edit "$C")"
git -C "$C" switch -q -c feat main; check "BLOCK: a new branch reusing the old name" 2 "$(edit "$C")"
git -C "$C" switch -q -c child --track origin/feat; check "BLOCK: a stacked branch tracking its parent" 2 "$(edit "$C")"
git -C "$C" switch -q main; git -C "$C" branch -q -D renamed; git -C "$C" switch -q -c again
check "an approach.md whose change has no branch left is free for a new one" 1 "$(steps "$C" approach "$T/feat.md" | grep -c 'recorded approach for change')"

# detached checkouts, and helpers joining at once
clone d; git -C "$C" worktree add -q --detach "$T/d1" main; git -C "$C" worktree add -q --detach "$T/d2" main; pre "$T/d1"; app "$T/d1" det
check "a detached worktree has its own proofs; its sibling at the same commit has none" "0 2" "$(edit "$T/d1") $(edit "$T/d2")"
for i in 1 2 3 4; do git -C "$C" worktree add -q -b "impl/$i" "$T/j$i" main; done
for i in 1 2 3 4; do steps "$T/j$i" join "$T/det.md" >/dev/null & done; wait
check "four helpers joining at once all have the change's proofs" "0 0 0 0" "$(for i in 1 2 3 4; do edit "$T/j$i"; done | xargs)"

# a rebase stopped on a conflict detaches HEAD: the branch it rebases names the change
clone r; echo base > "$C/a.ts"; git -C "$C" add a.ts; git -C "$C" commit -q -m common
for n in one two bare main; do git -C "$C" switch -q -C "$n" main; echo "$n" > "$C/a.ts"; git -C "$C" commit -q -a -m "$n"; done; git -C "$C" push -q origin main
for n in one two; do git -C "$C" switch -q "$n"; pre "$C"; app "$C" "rb-$n"; done
stopped() { git -C "$C" switch -q "$1"; git -C "$C" rebase -q "${@:2}" main >/dev/null 2>&1; edit "$C"; }  # <branch> [rebase options]: an edit at the conflict
check "each branch keeps its own change at its rebase's conflict, with either backend, and a proof made there is the branch's" "0 0 0 1 0" \
  "$({ stopped one; pre "$C"; git -C "$C" rebase --abort; edit "$C"; stopped two --apply; steps "$C" approach "$T/rb-two.md" | grep -c 'on branch two$'; git -C "$C" rebase --abort; edit "$C"; } | xargs)"
check "BLOCK: a branch with no change, at its rebase's conflict, named in the refusal" "2 1" "$(stopped bare) $(grep -c 'the change of branch bare\.' "$T/err"; git -C "$C" rebase --abort)"

# landed: a branch moved onto its base before its first commit keeps its proofs; a preflight on a branch whose work landed starts a new change
clone e; git -C "$C" switch -q -c pr; pre "$C"; app "$C" ff
git -C "$C" switch -q main; git -C "$C" commit -q --allow-empty -m next; git -C "$C" push -q origin main; git -C "$C" switch -q pr; git -C "$C" merge -q --ff-only main
check "a branch fast-forwarded between its approach and its first edit keeps its proofs" 0 "$(edit "$C")"
git -C "$C" switch -q main; pre "$C"; app "$C" m1; git -C "$C" commit -q --allow-empty -m work; git -C "$C" push -q origin main
check "main keeps its change's proofs across a push; its next preflight starts a change that waits for its approach" "0 2 1" "$(edit "$C") $(pre "$C"; edit "$C") $(grep -c 'no `pr-steps approach` record' "$T/err")"
check "a preflight again before any commit, or on unlanded work, stays on the change" "0 0" \
  "$(app "$C" m2; pre "$C"; edit "$C") $(git -C "$C" commit -q --allow-empty -m more; pre "$C"; edit "$C")"
for helper in kept removed; do
  app "$C" "$helper"; git -C "$C" commit -q --allow-empty -m "$helper"; git -C "$C" worktree add -q -b "impl/$helper" "$T/$helper" main; steps "$T/$helper" join "$T/$helper.md" >/dev/null; pre "$T/$helper"; git -C "$C" push -q origin main
  [ $helper = kept ] || { git -C "$C" worktree remove "$T/$helper"; git -C "$C" branch -q -D "impl/$helper"; }
  was=$(git -C "$C" config branch.main.mwchange)
  check "BLOCK: a preflight on landed work starts a new change though a helper, its worktree $helper, joined the old one and ran its preflight at its last commit" "2 2 1" \
    "$(pre "$C"; edit "$C") $(commit "$C") $([ "$was" = "$(git -C "$C" config branch.main.mwchange)" ]; echo $?)"
done
git -C "$C" commit -q --allow-empty -m early; git -C "$C" push -q origin main; app "$C" early; pre "$C"
check "an approach recorded on landed work before its preflight stays with it" "0 0" "$(edit "$C") $(commit "$C")"
clone s; git -C "$C" switch -q -c pr; pre "$C"; app "$C" newer; id=$(git -C "$C" config branch.pr.mwchange)
git -C "$C" switch -q main; git -C "$C" commit -q --allow-empty -m next; git -C "$C" push -q origin main
git -C "$C" worktree add -q -b impl/s "$T/s1" origin/main; git -C "$C" worktree add -q --detach "$T/s2" origin/main
for h in s1 s2; do steps "$T/$h" join "$T/newer.md" >/dev/null; done; git -C "$C" branch -q -m impl/s impl/renamed
check "a helper that joined on a newer base, its branch renamed or none, stays on the change at its own preflight" "0 0 1 0 0 1" \
  "$(for h in s1 s2; do steps "$T/$h" preflight 'none, because CLI' > "$T/pre"; edit "$T/$h"; commit "$T/$h"; grep -c "for change $id" "$T/pre"; done | xargs)"
git -C "$T/s1" commit -q --allow-empty -m half; git -C "$T/s1" push -q origin HEAD:main; steps "$T/s1" join "$T/newer.md" >/dev/null; pre "$T/s1"
check "a helper that joins its change again once its work landed stays on it at its next preflight" "0 0" "$(edit "$T/s1") $(commit "$T/s1")"

# records from before changes had ids: a branch's own name still finds them, its upstream's never
clone f; old() { python3 -c 'import hashlib,os,sys; print(os.path.expanduser("~/.claude/pr-steps/")+sys.argv[2]+"."+hashlib.sha256((os.path.realpath(sys.argv[1]+"/.git")+"\n"+sys.argv[3]).encode()).hexdigest()[:40])' "$C" "$1" "$2"; }
for b in main open; do echo "preflight none, because no UI 2026-12-01T00:00:00Z" > "$(old preflight $b)"; echo "approach $(plan "old-$b") 2026-12-01T00:00:00Z contract: 2" > "$(old approach $b)"; done
git -C "$C" switch -q -c open; check "an open branch's old records count, and an implementer launches on them" "0 0" "$(edit "$C") $(launch "$C" "$T/old-open.md")"
git -C "$C" switch -q -c tracking origin/main; check "BLOCK: a branch tracking main has none of main's old records" 2 "$(edit "$C")"
steps "$C" join "$T/old-open.md" >/dev/null; check "a helper joins them" 0 "$(edit "$C")"
git -C "$C" switch -q open; pre "$C"; git -C "$C" branch -q -m moved
check "the branch's next record binds it, so they follow a rename" 0 "$(edit "$C")"
for b in nopre local; do echo "approach $(plan "old-$b") 2026-12-01T00:00:00Z contract: 2" > "$(old approach $b)"; done
git -C "$C" switch -q -c nopre main; check "BLOCK: an implementer launched on an old approach with no preflight" 2 "$(launch "$C" "$T/old-nopre.md")"
echo "approach $(plan old-here) 2026-12-01T00:00:00Z contract: 2" > "$(old approach here)"; git -C "$C" switch -q -c here main
check "BLOCK: the same when the brief says \"this checkout\" and the launcher works in it" 2 "$(python3 -c 'import json,sys; print(json.dumps({"tool_name":"Agent","cwd":sys.argv[1],"tool_input":{"prompt":"You implement the fix in this checkout.\nApproach: "+sys.argv[2],"description":"impl here"}}))' "$C" "$T/old-here.md" | python3 "$R/hooks/pre-agent-dedupe.py" 2>"$T/err" >/dev/null; echo $?)"
git -C "$C" switch -q -c local main; git -C "$C" remote remove origin; check "in a clone with no remote it launches without one" 0 "$(launch "$C" "$T/old-local.md")"
clone g; echo "approach $(plan old-first) 2026-12-01T00:00:00Z contract: 2" > "$(old approach first)"; git -C "$C" switch -q -c first
check "a first preflight at the base keeps the old approach, and the change can be joined by it" "0 1" "$(pre "$C"; edit "$C") $(steps "$C" join "$T/old-first.md" | grep -c 'joined change')"
# a launch admitted by the hook of before then, whose pending record names the approach's record file, registers after the update
clone h; echo "approach $(plan old-pending) 2026-12-01T00:00:00Z contract: 2" > "$(old approach main)"; pre "$C"
j=$(python3 -c 'import json,sys; print(json.dumps({"tool_name":"Agent","cwd":sys.argv[1],"tool_input":{"prompt":f"You implement the fix in {sys.argv[1]}.\nApproach: {sys.argv[2]}","description":"impl pending"}}))' "$C" "$T/old-pending.md")
python3 "$R/hooks/pre-agent-dedupe.py" <<<"$j" 2>/dev/null
python3 - "$(old approach main)" "$HOME"/.claude/agent-jobs-launch/* <<'EOP'
import json, sys
for f in sys.argv[2:]:
    r = json.load(open(f))
    if 'impl pending' in r['key']: r['approach'][0] = sys.argv[1]; json.dump(r, open(f, 'w'))
EOP
check "its build counts against the change" "0 1" "$(python3 "$R/hooks/pre-agent-dedupe.py" register <<<"$j" 2>/dev/null; echo $?) $(grep -c '^built 2026-12-01T00:00:00Z ' "$(old change main)")"

echo "failures: $fails"; [ "$fails" = 0 ]
