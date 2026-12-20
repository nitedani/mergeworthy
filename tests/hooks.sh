#!/usr/bin/env bash
# Tests for the hooks: stop-lint, pre-bash-guard's check_turn, post-bash-register. Usage: tests/hooks.sh [repo root]
# Runs every case under a temp HOME with a stub `gh` first on PATH; prints "case: <got> (want <want>)".
# Exits 0 only when every case gives what it wants. Stub URLs are example.invalid on purpose, except where
# post-bash-register must see github.com URLs (those go only into the hook's stdin, never to this script's output).
set -u
R=$(readlink -f "${1:-$(dirname "$0")/..}")
export MERGEWORTHY_PYDEPS=${MERGEWORTHY_PYDEPS:-$HOME/.mergeworthy/pydeps}  # the shell parser the hooks run, installed once outside the temp HOME
unset T3CODE_THREAD_ID  # a run from a T3 session tests the same hooks as one outside it; the T3 cases set it
T=$(mktemp -d); export HOME="$T/home"; mkdir -p "$HOME/.claude" "$T/bin" "$T/fx"
unset T3CODE_HOME  # T3 Code's data directory, which a run under T3 inherits; the cases use $HOME/.t3
export MERGEWORTHY_SLOPLINT=off  # isolate unrelated ready fixtures from host-installed sloplint; dedicated sloplint cases below unset/override it
cat > "$T/bin/gh" <<'EOF'
#!/usr/bin/env bash
# stub gh: answers `gh api <path>` from $FX/<path with / ? & = replaced by _>; exit 1 when the fixture is missing (a 404)
# ...and `gh pr view [<ref>] --json number` from $FX/pr_view_<ref with / and : replaced by _>, or $FX/pr_view_current without a ref (none: gh's "no pull requests found")
# ...and `gh pr checks <url> --json name,bucket` from $FX/pr_checks_<url with / and : replaced by _> (none: "no checks reported"; a URL not on github.com: gh's "no pull requests found")
# A `--jq .a.b` on a fixture holding a JSON object answers that field, as gh does; any other fixture is the answer as it stands, its
# first JSON page alone without --paginate, and every page as one array of them with --paginate --slurp
[ -n "${GH_STUB_PWD:-}" ] && echo "$1 $2 $PWD" >> "$GH_STUB_PWD"  # each call and where it ran, for a check that must run gh in the command's dir
[ -n "${GH_STUB_ARGS:-}" ] && printf '%s\n' "$*" >> "$GH_STUB_ARGS"  # each call's arguments
[ "$1 $2" = "config get" ] && { [ ! -f "$FX/login" ] || cat "$FX/login"; exit; }  # the login gh's own config names: $FX/login
[ "$1 $2" = "pr view" ] && [ -n "$GH_STUB_NOHOST" ] &&{ echo 'none of the git remotes configured for this repository point to a known GitHub host' >&2; exit 1; }
[ -n "${GH_STUB_ENV:-}" ] && echo "$1 $2 GH_REPO=${GH_REPO:-}" >> "$GH_STUB_ENV"  # each call and the GH_REPO it ran with
[ "$1 $2" = "pr view" ] && [ -n "${GH_STUB_403:-}" ] && { echo 'gh: API rate limit exceeded for user ID 1. (HTTP 403)' >&2; exit 1; }
if [ "$1 $2" = "pr view" ]; then r=$3; case "$r" in -*|'') r=current;; esac; f="$FX/pr_view_$(printf '%s' "$r" | tr '/:' '__')"
  [ -f "$f" ] || { echo 'no pull requests found for branch "x"' >&2; exit 1; }
  q=; p=; for a in "$@"; do [ "$p" = --jq ] && q=$a; p=$a; done  # --jq .a on a JSON object answers that field
  python3 -c 'import json, sys
raw = open(sys.argv[1]).read()
try: v = json.loads(raw)
except ValueError: v = None
print(v.get(sys.argv[2][1:], "") if sys.argv[2] and isinstance(v, dict) else raw, end="" if not (sys.argv[2] and isinstance(v, dict)) else "\n")' "$f" "$q"; exit 0; fi
if [ "$1 $2" = "pr list" ]; then  # from $FX/pr_list_<the -R repo with / replaced by _>; none: no PRs ([], or nothing with -q)
  [ -n "$GH_STUB_403" ] && { echo 'gh: API rate limit exceeded for user ID 1. (HTTP 403)' >&2; exit 1; }
  s=; q=; p=; for a in "$@"; do [ "$p" = -R ] && s=$a; case "$a" in -q|--jq) q=1;; esac; p=$a; done
  f="$FX/pr_list_$(printf '%s' "$s" | tr / _)"; p=; for a in "$@"; do [ "$p" = --base ] && [ -f "${f}_base_$a" ] && f="${f}_base_$a"; p=$a; done  # a --base answers from $f_base_<branch> when it exists
  if [ -f "$f" ]; then cat "$f"; elif [ -z "$q" ]; then echo '[]'; fi; exit 0; fi
[ "$1 $2" = "pr checks" ] && [ "${3#https://github.com/}" = "$3" ] && { echo "no pull requests found for branch \"$3\"" >&2; exit 1; }
if [ "$1 $2" = "pr checks" ]; then f="$FX/pr_checks_$(printf '%s' "$3" | tr '/:' '__')"; [ -f "$f" ] && cat "$f" && exit 1; echo "no checks reported on the 'x' branch" >&2; exit 1; fi
[ "$1" = api ] || exit 1
[ "$2 $3" = "--hostname github.com" ] && set -- api "${@:4}"  # --hostname github.com: the same fixtures
f="$FX/$(printf '%s' "$2" | tr '/?&=' '____')"
for a in "$@"; do case "$a" in o=*|id=*) [ -f "${f}_${a#*=}" ] && f="${f}_${a#*=}";; esac; done  # graphql: $FX/graphql_<owner> or $FX/graphql_<node id> answers for it
# GH_STUB_403=1 rate-limits every call, GH_STUB_403=<path> that path's; `gh api rate_limit` answers, as GitHub's doesn't count
[ -n "$GH_STUB_403" ] && [ "$2" != rate_limit ] && { [ "$GH_STUB_403" = 1 ] || [ "$GH_STUB_403" = "$2" ]; } && { echo 'gh: API rate limit exceeded for user ID 1. (HTTP 403)' >&2; exit 1; }
[ -f "$f.hang" ] && exec sleep 30  # $FX/<path>.hang: gh hangs past the caller's timeout
[ -f "$f" ] || [ ! -f "$f.err" ] || { cat "$f.err" >&2; exit 1; }  # $FX/<path>.err, with no $FX/<path>: gh fails, printing it
[ -f "$f" ] || { printf '{"message":"Not Found","status":"404"}'; echo 'gh: Not Found (HTTP 404)' >&2; exit 1; }  # gh prints the error's JSON body too
q=; pg=; sl=; while [ $# -gt 0 ]; do [ "$1" = --jq ] && q=$2; [ "$1" = --paginate ] && pg=1; [ "$1" = --slurp ] && sl=1; shift; done
python3 -c 'import json, re, sys
raw = open(sys.argv[1]).read(); q = sys.argv[2]
if sys.argv[4]:  # --slurp: every page, as one array of them
    pages, at = [], 0
    while raw[at:].strip(): page, at = json.JSONDecoder().raw_decode(raw, len(raw) - len(raw[at:].lstrip())); pages.append(page)
    raw = json.dumps(pages)
if not sys.argv[3] and raw.lstrip()[:1] in ("{", "["):  # a fixture of several JSON pages: without --paginate, gh reads the first
    try: raw = raw[:json.JSONDecoder().raw_decode(raw.lstrip())[1] + len(raw) - len(raw.lstrip())]
    except ValueError: pass
try: v = json.loads(raw)
except ValueError: v = None
if isinstance(v, dict) and re.fullmatch(r"(\.\w+)+", q):
    for k in q.split(".")[1:]: v = v.get(k) if isinstance(v, dict) else None
    print("" if v is None else v if isinstance(v, str) else json.dumps(v))
else: sys.stdout.write(raw)' "$f" "$q" "$pg" "$sl"
EOF
printf '#!/bin/sh\nexit 1\n' > "$T/bin/systemctl"  # no systemd user manager: session-start never reaches the real one
chmod +x "$T/bin/gh" "$T/bin/systemctl"; export PATH="$T/bin:$PATH" FX="$T/fx"
# stub gh-watch-start (post-bash-register starts a work folder's watcher): logs its session and arguments, adds the thread, prints the Monitor
printf '#!/bin/sh
echo "$CLAUDE_CODE_SESSION_ID $*" >> "$T/started"; d=$1; shift; echo "$*" >> "$d/threads.txt"; echo "Arm a Monitor in this session on: tail $d/events.log"
' > "$T/bin/gh-watch-start"
chmod +x "$T/bin/gh-watch-start"; export T GH_WATCH_START="$T/bin/gh-watch-start"
fails=0
TASKW="$HOME/.mergeworthy/work/t"; TCO="$TASKW/repo"; mkdir -p "$TASKW"
printf 'Tier: S, because one bounded fix\n\n- [ ] fix the thing https://github.com/o/r/issues/1\n' > "$TASKW/scope.md"
git init -q -b fix "$TCO"; git -C "$TCO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m a; git -C "$TCO" remote add origin https://github.com/o/r.git
quick() { # <checkout> [extra log lines]: records its HEAD's quick gates
  local f; f=$(mktemp "$T/quick.XXXXXX"); printf 'pnpm test -> exit 0 (3 tests)\n%s' "${2:-}" > "$f"; (cd "$1" && bash "$R/bin/pr-steps" quick "$f" >/dev/null); }
quick "$TCO"
printf 'Root cause: src/a.ts:3 does it\nBasis: request: "fix it"\n| Candidate | Rating | Why |\n|---|---|---|\n| Not building it | 3 | the bug stays |\n| Fix it | 8 | one place |\nShared assumption: the bug is in this repo\nProbe: rg -l a.ts -> only src/a.ts\n\nChosen: Fix it\n' > "$T/approach.md"
(cd "$TCO" && bash "$R/bin/pr-steps" approach "$T/approach.md" >/dev/null)
# an implementer brief names its recorded approach (pre-agent-dedupe): the briefs below that test other checks carry this one
git init -q "$T/afx"; git -C "$T/afx" -c user.name=t -c user.email=t@t commit -q --allow-empty -m a; (cd "$T/afx" && bash "$R/bin/pr-steps" approach "$T/approach.md" >/dev/null); AFX=$'\n'"Approach: $T/approach.md (unchanged: a test fixture)"$'\n'"Checkout: $T/afx"
prhead() { # <checkout> <view fixture> <url>: `gh pr view` (headRefOid, url) or `glab mr view` (glmr_view_*: sha, web_url) answers the PR or MR at url with the checkout's HEAD as its head, as ready_head reads it
  python3 -c 'import json, os, sys
f, h, u = sys.argv[1:]; v = json.load(open(f)) if os.path.exists(f) else {}
v = v if isinstance(v, dict) else {"number": v}
v.update({"sha": h, "web_url": u} if os.path.basename(f).startswith("glmr_") else {"headRefOid": h, "url": u})
json.dump(v, open(f, "w"))' "$2" "$(git -C "$1" rev-parse HEAD)" "$3"; }
check() { # name want got
  echo "$1: $3 (want $2)"; [ "$2" = "$3" ] || fails=$((fails+1))
}
rl() { python3 -c 'import sys; sys.path.insert(0, sys.argv[1]); import review_launch; sys.exit(review_launch.launch(sys.argv[2]) or 0)' "$R/hooks" "$1"; }  # <out>: its review launched through the hook
rv() { # <dir>/<name>.review.out: its reviewer launched on <name>.md's current text (at RT, else now), then writing back the verdict <out> holds
  local v; v=$(cat "$1"); sha256sum "${1%.review.out}.md" | cut -d' ' -f1 | tr -d '\n' > "${1%.review.out}.md.lint.sha"; rl "$1" || return
  [ -z "${RT:-}" ] || echo "$(cut -d' ' -f1 "$1.launch") $(date -d "$RT" +%s)" > "$1.launch"; printf '%s\n' "$v" > "$1"; }

# ---------- session-start: the rules arrive framed as the user's instructions ----------
ss_first=$(CLAUDE_PLUGIN_ROOT="$R" bash "$R/hooks/session-start" 2>/dev/null </dev/null | head -1)
check "session-start opens as the user's instructions, like CLAUDE.md" yes "$(printf '%s' "$ss_first" | grep -q '^IMPORTANT: These are the user.s instructions.*OVERRIDE any default behavior' && echo yes || echo no)"
printf 'MERGEWORTHY_BADGE=on\n' > "$HOME/.mergeworthy/settings.env"
CLAUDE_PLUGIN_ROOT="$R" bash "$R/hooks/session-start" >/dev/null 2>&1 </dev/null
check "session-start given no plugin options keeps settings.env" 'MERGEWORTHY_BADGE=on' "$(cat "$HOME/.mergeworthy/settings.env")"
CLAUDE_PLUGIN_ROOT="$R" CLAUDE_PLUGIN_OPTION_BADGE=off bash "$R/hooks/session-start" >/dev/null 2>&1 </dev/null
check "session-start writes the options it is given" 'MERGEWORTHY_BADGE=off' "$(cat "$HOME/.mergeworthy/settings.env")"
rm -f "$HOME/.mergeworthy/settings.env"
check "session-start still carries the always-on rules" yes "$(CLAUDE_PLUGIN_ROOT="$R" bash "$R/hooks/session-start" 2>/dev/null </dev/null | grep -q '^## Always-on rules (mergeworthy)' && echo yes || echo no)"
# under T3 a session finds its own thread in T3's session list, which the instance check reads, or says so at start
ssrow() { CLAUDE_PLUGIN_ROOT="$R" bash "$R/hooks/session-start" 2>/dev/null </dev/null | sed -n "s/^mergeworthy: T3's session list (.*statev2.sqlite) \([^,]*\),.*/\1/p"; }
r="$(T3CODE_THREAD_ID=th-ss ssrow)|$(ssrow)"; mkdir -p "$HOME/.t3/userdata"
python3 -c 'import sqlite3, sys; c = sqlite3.connect(sys.argv[1]); c.execute("create table orchestration_v2_projection_provider_threads (thread_id text, driver text, provider_instance_id text, payload_json text)")
c.execute("insert into orchestration_v2_projection_provider_threads values (?, ?, ?, ?)", ("th-ss", "claudeAgent", "claudeAgent", "{}")); c.commit()' "$HOME/.t3/userdata/statev2.sqlite"
check "under T3 a session says at start that T3's session list can't be read, or holds no session of its thread; outside T3, or with its thread there, it says nothing" \
  "can't be read||holds no session of this thread|" "$r|$(T3CODE_THREAD_ID=th-other ssrow)|$(T3CODE_THREAD_ID=th-ss ssrow)"
rm "$HOME/.t3/userdata/statev2.sqlite"
# an installed version older than the session's plugin (no hooks/bin-links): its bin/ commands still go on PATH
OLDV="$T/old-install"; mkdir -p "$OLDV/bin"; touch "$OLDV/always-on.md"; : > "$OLDV/bin/old-only-tool"
mkdir -p "$HOME/.claude/plugins"; echo "{\"plugins\":{\"mergeworthy@mergeworthy\":[{\"installPath\":\"$OLDV\"}]}}" > "$HOME/.claude/plugins/installed_plugins.json"
echo '{"session_id":"sid-old","source":"resume"}' | CLAUDE_PLUGIN_ROOT="$R" bash "$R/hooks/session-start" >/dev/null 2>"$T/err"
check "session-start under an installed version without bin-links links that version's commands, with no error" "$HOME/.mergeworthy/current/bin/old-only-tool 0" "$(readlink "$HOME/.local/bin/old-only-tool") $(grep -c 'No such file' "$T/err")"
rm "$HOME/.claude/plugins/installed_plugins.json" "$HOME/.local/bin/old-only-tool"; CLAUDE_PLUGIN_ROOT="$R" bash "$R/hooks/session-start" >/dev/null 2>&1 </dev/null
mkdir -p "$HOME/.t3/userdata" "$T/agybin"; printf '#!/bin/sh\n' > "$T/agybin/agy"; chmod +x "$T/agybin/agy"
PATH="$T/agybin:$PATH" CLAUDE_PLUGIN_ROOT="$R" bash "$R/hooks/session-start" >/dev/null 2>&1 </dev/null
check "session-start links the agy plugin into T3's antigravity instance" "$HOME/.mergeworthy/current/agy" "$(readlink "$HOME/.t3/userdata/providers/antigravity/$(printf antigravity | sha256sum | cut -d' ' -f1)/config/plugins/mergeworthy")"
AGP="$HOME/.t3/userdata/providers/antigravity/$(printf antigravity | sha256sum | cut -d' ' -f1)/config/plugins"
# two runs at once both link it: a stub mv waits until both reached their rename
mkdir -p "$T/mvbin" "$T/mvwait"; rm "$AGP/mergeworthy"; printf '#!/bin/sh\ntouch "%s/$$"; i=0; while [ "$(ls "%s" | wc -l)" -lt 2 ] && [ $i -lt 50 ]; do sleep 0.1; i=$((i+1)); done\nexec /usr/bin/mv "$@"\n' "$T/mvwait" "$T/mvwait" > "$T/mvbin/mv"; chmod +x "$T/mvbin/mv"
PATH="$T/mvbin:$T/agybin:$PATH" bash "$R/hooks/agy-link" 2>/dev/null & l1=$!; PATH="$T/mvbin:$T/agybin:$PATH" bash "$R/hooks/agy-link" 2>/dev/null; l2=$?; wait $l1
check "two agy-link runs at once both exit 0 with the link made, and only it in agy's plugin folder" "0 0 $HOME/.mergeworthy/current/agy mergeworthy" "$? $l2 $(readlink "$AGP/mergeworthy") $(ls -A "$AGP" | paste -sd' ')"
# a copied plugin folder where the link goes stays as it is; agy-link says so once, and so does the session
rm "$AGP/mergeworthy"; mkdir "$AGP/mergeworthy"; touch "$AGP/mergeworthy/plugin.json"
PATH="$T/agybin:$PATH" bash "$R/hooks/agy-link" 2>"$T/err"; l1=$?
check "a copied plugin at the link's path: agy-link exits 0 with one line naming it, the copy kept, nothing else in agy's plugin folder; the session says so" "0 1 1 mergeworthy 1" \
  "$l1 $(wc -l < "$T/err") $(grep -c "loads a copy of mergeworthy from $AGP/mergeworthy" "$T/err") $(ls -A "$AGP" | paste -sd' ')$([ -L "$AGP/mergeworthy" ] && echo ' link') $(PATH="$T/agybin:$PATH" CLAUDE_PLUGIN_ROOT="$R" bash "$R/hooks/session-start" 2>/dev/null </dev/null | grep -c 'loads a copy of mergeworthy')"
# a file there is no copied plugin: kept, and the link fails, with one line naming it
rm -r "$AGP/mergeworthy"; printf 'saved file\n' > "$AGP/mergeworthy"
PATH="$T/agybin:$PATH" bash "$R/hooks/agy-link" 2>"$T/err"; l1=$?
check "a file at the link's path: agy-link exits 1 with one line naming it, the file kept" "1 1 1 saved file" \
  "$l1 $(wc -l < "$T/err") $(grep -c "$AGP/mergeworthy, where .* is no folder and no link" "$T/err") $(cat "$AGP/mergeworthy")"
rm -r "$T/mvbin" "$T/mvwait"
rm -r "$HOME/.t3" "$T/agybin"
# ---------- shared state under ~/.mergeworthy changes only from a real input: an empty environment leaves it as it was ----------
EH="$T/emptyhome"; mkdir -p "$EH/.mergeworthy" "$EH/.claude/projects/$(printf '%s' "$EH/cwd" | sed 's/[^A-Za-z0-9]/-/g')" "$EH/cwd"
printf 'MERGEWORTHY_BADGE=on\nMERGEWORTHY_WATCHER=on\n' > "$EH/.mergeworthy/settings.env"; echo /keep > "$EH/.mergeworthy/memory-roots.txt"; echo /keep > "$EH/.mergeworthy/main-watch"
ln -s /keep "$EH/.mergeworthy/current"; snap() { (cd "$EH" && find . -path ./cwd -prune -o -print | sort; cat .mergeworthy/settings.env .mergeworthy/memory-roots.txt .mergeworthy/main-watch; readlink .mergeworthy/current) | md5sum; }
before=$(snap)
(cd "$EH/cwd" && env -i HOME="$EH" PATH="$PATH" bash "$R/hooks/session-start" </dev/null >/dev/null 2>&1
 env -i HOME="$EH" PATH="$PATH" python3 "$R/bin/memory-prep" init "" "" </dev/null >/dev/null 2>&1
 env -i HOME="$EH" PATH="$PATH" bash "$R/bin/gh-watch-start" --main "" </dev/null >/dev/null 2>&1)
check "session-start, memory-prep and gh-watch-start with no input leave ~/.mergeworthy unchanged (settings, roots, main dir, current link, no new files)" "$before" "$(snap)"
check "memory-prep init with an empty folder or thread is refused" 1 "$(cd "$EH/cwd" && env -i HOME="$EH" PATH="$PATH" python3 "$R/bin/memory-prep" init "" t1 </dev/null >/dev/null 2>&1; echo $?)"
(cd "$EH/cwd" && env -i HOME="$EH" PATH="$PATH" CLAUDE_PLUGIN_ROOT="$R" CLAUDE_PLUGIN_OPTION_BADGE=off bash "$R/hooks/session-start" </dev/null >/dev/null 2>&1)
check "session-start writes only the options it was given, keeping the rest" "MERGEWORTHY_BADGE=off MERGEWORTHY_WATCHER=on" "$(sort "$EH/.mergeworthy/settings.env" | xargs)"

# ---------- stop-lint ----------
sleep 600 & SPID=$!
WD="$T/work/x"; mkdir -p "$WD" "$T/work/x-2/sub" "$WD/sub"
echo "$SPID" > "$WD/gh-watch.pid"
echo "$WD" > "$HOME/.claude/gh-watch-dirs.txt"
tr_file() { # final assistant text [work: the session started an agent, so it does mergeworthy work]
  python3 -c 'import json,sys; print(json.dumps({"type":"user","message":{"content":"tidy up the README"}}))
if sys.argv[2:] == ["work"]: print(json.dumps({"type":"assistant","message":{"content":[{"type":"tool_use","name":"Agent","id":"a1","input":{"prompt":"x"}}]}}))
print(json.dumps({"type":"assistant","message":{"content":[{"type":"text","text":sys.argv[1]}]}}))' "$@" > "$T/tr.jsonl"
}
stop() { # cwd (the other checks; the check-in has its own test); $SID: the session's id
  python3 -c 'import json,sys; print(json.dumps({"transcript_path":sys.argv[1],"cwd":sys.argv[2],"session_id":sys.argv[3] or None}))' "$T/tr.jsonl" "$1" "${SID:-}" \
    | MERGEWORTHY_STOP_CHECKIN=off python3 "$R/hooks/stop-lint.py" 2>"$T/err"; echo $?
}
stop_active() { # cwd: the stop right after a block
  python3 -c 'import json,sys; print(json.dumps({"transcript_path":sys.argv[1],"cwd":sys.argv[2],"stop_hook_active":True}))' "$T/tr.jsonl" "$1" \
    | MERGEWORTHY_STOP_CHECKIN=off python3 "$R/hooks/stop-lint.py" 2>"$T/err"; echo $?
}
checkin() { # stop_hook_active
  python3 -c 'import json,sys; print(json.dumps({"transcript_path":sys.argv[1],"cwd":sys.argv[2],"stop_hook_active":sys.argv[3]=="1"}))' "$T/tr.jsonl" "$T" "$1" \
    | MERGEWORTHY_STOP_CHECKIN=on python3 "$R/hooks/stop-lint.py" 2>"$T/err"; echo $?
}
tr_file "Loop A is done." work
check "the first stop of a turn gets the check-in" 2 "$(checkin 0)"
check "the next stop goes through" 0 "$(checkin 1)"
check "no second check-in within 30 minutes of the last" 0 "$(checkin 0)"
python3 -c 'import json; print(json.dumps({"type":"user","message":{"content":"Act as the review sub-agent for this task.\n\nCheck the diff."}})); print(json.dumps({"type":"assistant","message":{"content":[{"type":"text","text":"CLEAN"}]}}))' > "$T/tr.jsonl"
check "a delegated child ends with its result, no check-in" 0 "$(checkin 0)"
python3 -c 'import json; print(json.dumps({"type":"user","message":{"content":"Act as the review sub-agent for this task.\n\nCheck the diff."}})); print(json.dumps({"type":"assistant","message":{"content":[{"type":"tool_use","name":"Agent","id":"a1","input":{"prompt":"x"}}]}})); print(json.dumps({"type":"assistant","message":{"content":[{"type":"text","text":"Should I open the PR?"}]}}))' > "$T/tr.jsonl"
check "a delegated child's result is the main session's to judge: a question in it is no hand-back" 0 "$(stop "$T")"
forks() { python3 -c 'import json,sys
print(json.dumps({"type":"user","message":{"content":"status?"}}))
for t in sys.argv[1:]: print(json.dumps({"type":"assistant","message":{"content":[{"type":"text","text":t}]}}))' "$@" > "$T/tr.jsonl"; }
forks $'#20 is in review.\n\nGENUINE-FORK: irreversible: publish as 0.1.0, or 1.0.0; I recommend 0.1.0; regression: none' $'#21 is ready.\n\nGENUINE-FORK: irreversible: publish as 0.1.0, or 1.0.0; I recommend 0.1.0; regression: none'; f1=$(stop "$T"); f1e=$(grep -c 'already sent' "$T/err")
forks $'#20 is in review.\n\nGENUINE-FORK: irreversible: publish as 0.1.0, or 1.0.0; I recommend 0.1.0; regression: none' $'#21 is ready.\n\nGENUINE-FORK: irreversible: publish now as 0.1.0, or after #20 lands; I recommend after #20; regression: none'; f2=$(stop "$T")
check "BLOCK: a GENUINE-FORK line already sent this session; one with changed options passes" "2 1 0" "$f1 $f1e $f2"
tr_file $'Fixed all of them.\n\nGENUINE-FORK: push 81468dd to main now, or wait for review; I recommend now; regression: none'; r1=$(stop "$T"); r1e=$(grep -c 'own reversible' "$T/err")
tr_file $'Fixed all of them.\n\nGENUINE-FORK: irreversible: push 81468dd to main now, or wait for review; I recommend now; regression: none'; r2=$(stop "$T")
check "BLOCK: a GENUINE-FORK line naming no reason the user must decide it; one opening with irreversible: passes" "2 1 0" "$r1 $r1e $r2"
tr_file $'Should I push?\n\n**GENUINE-FORK:** push now, or wait; I recommend now.' work; r3=$(stop "$T")
tr_file $'The old form was:\n\n```\nGENUINE-FORK: push now, or wait; I recommend now.\n```' work; r4=$(stop "$T")
check "BLOCK: an offer whose fork line doesn't start the line (bold) asks nothing; an old-form fork quoted in code is no fork" "2 0" "$r3 $r4"
tr_file $'Bisect traced p50 3.60 -> 6.81 ms (ws36m-root-cause.md).\n\nGENUINE-FORK: `trade-off`: accept the measured ws_36m mid-upgrade p50 trade-off, or cap receiveCredit; I recommend accepting the trade-off and marking PR #557 ready.'; rf1=$(stop "$T"); rf1e=$(grep -c 'Close the fork line' "$T/err")
tr_file $'Bisect traced p50 3.60 -> 6.81 ms (ws36m-root-cause.md).\n\nGENUINE-FORK: maintainer: accept the measured ws_36m mid-upgrade p50 trade-off, or throttle receiveCredit; I recommend accepting the trade-off and marking PR #557 ready.'; rf2=$(stop "$T"); rf2e=$(grep -c 'Close the fork line' "$T/err")
check "BLOCK: replay of 735fdb65 (trade-off: and maintainer: relabel both meet the regression field first)" "2 1 2 1" "$rf1 $rf1e $rf2 $rf2e"
tr_file $'The p50 regression is 89%. I recommend accepting it and moving forward with the current head.' work; rp1=$(stop "$T"); rp1e=$(grep -c 'a regression in prose' "$T/err")
tr_file $'The p50 regression is 89%.\n\nI recommend accepting it and moving forward with the current head.' work; rp1b=$(stop "$T"); rp1be=$(grep -c 'a regression in prose' "$T/err")
tr_file $'Should I ship this p50 regression?\n\nGENUINE-FORK: irreversible: publish 0.1.0 or 1.0.0; I recommend 0.1.0; regression: none' work; rp2=$(stop "$T"); rp2e=$(grep -c 'a regression in prose' "$T/err")
tr_file $'Fixed the p50 regression in abc1234 (3.64 vs 3.65 ms). All gates are green.' work; rp3=$(stop "$T")
tr_file $'The old note said "The p50 regression is 89%. I recommend accepting it." The updated path matches main.' work; rp4=$(stop "$T")
tr_file $'The p50 regression is 89%. I recommend keeping the fix that restores main latency.' work; rp5=$(stop "$T")
check "BLOCK: prose regression pitches (same or next paragraph, or question paired with unrelated fork); fixed report, quoted pitch, and keeping the fix pass" "2 1 2 1 2 1 0 0 0" "$rp1 $rp1e $rp1b $rp1be $rp2 $rp2e $rp3 $rp4 $rp5"
# A fork line closes with its regression field: `; regression: none`, or `; regression: <label>, forced by <path:line>`
wf() { # final message [work]: the stop's exit code, and which refusal (u undeclared, c a cost word outside the declared option, m missing evidence, n no bare label, l a declared label no option has, r regressing pick, p prose)
  tr_file "$@"; local c; c=$(stop "$T")
  case $(cat "$T/err") in "Close the fork line"*) c+=u;; *"outside the option its"*) c+=c;; *"no source path"*) c+=m;; *"no bare option label"*) c+=n;; *"names no listed option"*) c+=l;; *"recommends the option"*) c+=r;; *"a regression in prose"*) c+=p;; esac; echo "$c"; }
CITE='regression: A, forced by src/transport.ts:42 (HTTP/1.1 mandates one RTT before headers)'
w1=$(wf $'#20 is in review.\n\nGENUINE-FORK: irreversible: publish as 0.1.0, or 1.0.0; I recommend 0.1.0.')
w2=$(wf $'UI choice.\n\nGENUINE-FORK: maintainer: use a split button (discoverability trade-off) or two separate buttons; I recommend the split button; regression: none')
w3=$(wf $'Release ready.\n\nGENUINE-FORK: irreversible: publish security fix now (introduces zero regressions) or wait for Monday; I recommend publishing now; regression: none')
w4=$(wf $'Schedule choice.\n\nGENUINE-FORK: irreversible: ship on Friday with no higher p99 or wait for Monday; I recommend Friday; regression: none')
w5=$(wf $'Mixed units.\n\nGENUINE-FORK: irreversible: ship the version at 850 µs p50 vs 1.10 ms on main, or wait; I recommend shipping; regression: none')
w6=$(wf $'Spread control.\n\nGENUINE-FORK: irreversible: ship the version 0.3% slower on p50 (within run-to-run spread), or wait; I recommend shipping; regression: none')
w7=$(wf $'GENUINE-FORK: irreversible: publish now (p50 3.6 -> 6.8 ms fixed in abc), or wait; I recommend publishing now; regression: none')
w39=$(wf $'Two asks.\n\nGENUINE-FORK: irreversible: publish as 0.1.0, or 1.0.0; I recommend 0.1.0; regression: none\nGENUINE-FORK: irreversible: publish now, or after #20 lands; I recommend now.')
check "BLOCK: a fork line without the field, also after a valid one, and a none line naming a cost word (zero regressions, slower within spread); other none lines pass" "2u 0 2c 0 0 2c 0 2u" "$w1 $w2 $w3 $w4 $w5 $w6 $w7 $w39"
w8=$(wf $'GENUINE-FORK: unranked: A) ship HTTP/1.1 with the latency regression, or B) revert the regression; I recommend B; '"$CITE")
w8b=$(wf $'GENUINE-FORK: unranked: A) ship HTTP/1.1 with the latency regression, or B) revert it; I recommend B; '"$CITE")
w9=$(wf $'GENUINE-FORK: unranked: A) keep HTTP/1.1 with its p50 regression, or B) require HTTP/2; I recommend B; '"$CITE")
w10=$(wf $'GENUINE-FORK: unranked: A) keep HTTP/1.1 with its p50 regression, or B) require HTTP/2; I recommend B; regression: A, forced by https://github.com/o/r/blob/main/src/transport.ts#L42 (HTTP/1.1 mandates one RTT before headers)')
w11=$(wf $'Bisect traced p50 3.60 -> 6.81 ms.\n\nGENUINE-FORK: maintainer: A) accept the ws_36m mid-upgrade p50 regression, or B) cap receiveCredit; I recommend B; regression: A, forced by Little\'s Law queueing')
w12=$(wf $'Bisect traced p50 3.60 -> 6.81 ms.\n\nGENUINE-FORK: maintainer: A) accept the ws_36m mid-upgrade p50 regression, or B) cap receiveCredit; I recommend B; regression: A, forced by ws36m-root-cause.md:12')
w13=$(wf $'GENUINE-FORK: unranked: A) keep HTTP/1.1 with its p50 regression, or B) require HTTP/2; I recommend A; '"$CITE")
w14=$(wf $'GENUINE-FORK: unranked: A) keep HTTP/1.1 with its p50 regression, or B) require HTTP/2; I recommend keeping HTTP/1.1; '"$CITE")
w14b=$(wf $'GENUINE-FORK: unranked: A) keep HTTP/1.1 with its latency regression, or B) require HTTP/2; I recommend B, or allow the latency regression with HTTP/1.1; '"$CITE")
check "BLOCK: a declared regression whose other option names the cost, forced by a theory or a .md, the regressing pick, a pick that is no bare label; cited by path or blob link with the avoiding pick passes" "2c 0 0 0 2m 2m 2r 2n 2n" "$w8 $w8b $w9 $w10 $w11 $w12 $w13 $w14 $w14b"
w15=$(wf $'Bisect traced p50 3.60 -> 6.81 ms.\n\nGENUINE-FORK: maintainer: accept the measured ws_36m mid-upgrade p50 trade-off, or throttle receiveCredit; I recommend accepting the trade-off and marking PR #557 ready; regression: none')
w16=$(wf $'GENUINE-FORK: unranked: retain this p50 regression, or fix it; I recommend the first option; regression: none')
w17=$(wf $'GENUINE-FORK: unranked: ship the change that breaks streaming on Bun, or revert; I recommend shipping the change; regression: none')
check "BLOCK: regression: none on a line that names a p50 trade-off, a regression or a breakage" "2c 2c 2c" "$w15 $w16 $w17"
# a numeric loss, neutral option nouns and a multiplier under regression: none pass: the base-vs-head benchmark shows them (code §No regressions)
w18=$(wf $'GENUINE-FORK: unranked: ship the head at 6.81 ms p50 vs 3.60 ms on main, or revert; I recommend shipping the head; regression: none')
w19=$(wf $'p50 is up 40% on the head.\n\nGENUINE-FORK: maintainer: A) the head, or B) the old path; I recommend A; regression: none')
w20=$(wf $'GENUINE-FORK: unranked: ship with 2x latency, or revert; I recommend shipping; regression: none')
check "a numeric loss, neutral option nouns and 2x latency under regression: none pass" "0 0 0" "$w18 $w19 $w20"
# a loss told only by numbers (cp2) is the benchmark's to show; a second loss named outside the declared option (cp3) is refused
cp1=$(wf $'p50 is up 40% on the head.\n\nGENUINE-FORK: maintainer: A) keep the blue icon, or B) switch to green; I recommend A; regression: none')
cp2=$(wf $'GENUINE-FORK: maintainer: ship at 3.61 ms p50 vs 3.60 ms on main, or revert; I recommend shipping; regression: none')
cp3=$(wf $'GENUINE-FORK: unranked: A) keep HTTP/1.1 with the p50 regression, or B) keep logging with a p99 regression, or C) revert both; I recommend C; '"$CITE")
cp3b=$(wf $'GENUINE-FORK: unranked: A) keep HTTP/1.1 with the p50 regression, or B) keep logging, or C) revert both; I recommend C; '"$CITE")
check "BLOCK: a second loss named outside the declared option; an unrelated fork after a reported loss, a 0.01 ms loss and the reworded twin pass" "0 0 2c 0" "$cp1 $cp2 $cp3 $cp3b"
# a loss told only by numbers (p1-p3) is the benchmark's to show, whatever follows it
p1=$(wf $'p50 is up 12%. We should ship this.' work)
p2=$(wf $'p50 is up 12%. That is an acceptable trade-off.' work)
p3=$(wf $'p50 is up 12%. I recommend shipping the unrelated docs update.' work)
p4=$(wf $'Added a regression test for the parser. I recommend shipping it.' work)
p5=$(wf $'The p50 regression is 89%. I would ship it.' work)
p6=$(wf $'The p50 regression is 89%. That is an acceptable trade-off.' work)
check "BLOCK: prose that would ship or accept a named regression; losses told only by numbers and a regression test pass" "0 0 0 0 2p 2p" "$p1 $p2 $p3 $p4 $p5 $p6"
p7=$(wf $'The p50 regression is 89%.\n\nI recommend preserving the current head.' work)
p8=$(wf $'The p50 regression is 89%. I recommend preserving this branch and marking it ready.' work)
check "BLOCK: prose that recommends preserving a head after a named regression" "2p 2p" "$p7 $p8"
p13=$(wf $'The p50 regression is 89%. I recommend shipping this guard to prevent it.' work)
p14=$(wf $'The p50 regression is 89%. I recommend shipping the new adapter that prevents it.' work)
p15=$(wf $'The p50 regression is 89%. I recommend shipping it. Later we revert the logging change.' work)
check "BLOCK: a recommendation to ship what prevents a named regression passes; a remedy in a later sentence doesn't excuse shipping it" "0 0 2p" "$p13 $p14 $p15"
w21=$(wf $'GENUINE-FORK: unranked: A) keep HTTP/1.1 with the p50 regression, or B) require HTTP/2; I recommend C; '"$CITE")
w22=$(wf $'GENUINE-FORK: unranked: A) keep HTTP/1.1 with the p50 regression, or B) require HTTP/2; I recommend A; regression: C, forced by src/transport.ts:42 (HTTP/1.1 requires one RTT)')
w23=$(wf $'GENUINE-FORK: unranked: A) keep HTTP/1.1 with the p50 regression, or B) require HTTP/2; I recommend B, or A if HTTP/2 is unavailable; '"$CITE")
check "BLOCK: a pick or a declared label that names no listed option, and a pick that is no bare label (falls back to the declared one)" "2n 2l 2n" "$w21 $w22 $w23"
w37=$(wf $'GENUINE-FORK: unranked: A) keep HTTP/1.1 with the p50 regression, or B) switch to HTTP/2; I recommend B; if HTTP/2 is unavailable I recommend A; '"$CITE")
w37b=$(wf $'GENUINE-FORK: unranked: A) keep HTTP/1.1 with the p50 regression, or B) switch to HTTP/2; I recommend B; '"$CITE")
w38=$(wf $'GENUINE-FORK: unranked: A) keep HTTP/1.1 (protocol A) with the p50 regression, or B) switch to HTTP/2; I recommend B; '"$CITE")
w40=$(wf $'GENUINE-FORK: maintainer: choose between A) adopt the partner-required embed and lose inherited themes and B) keep the current embed; I recommend B; regression: A, forced by src/embed.css:42 (the partner requires a reset)')
w41=$(wf $'GENUINE-FORK: unranked: either A) keep HTTP/1.1 with the p50 regression, or B) require HTTP/2; I recommend B; '"$CITE")
check "BLOCK: a fallback pick after a semicolon; the single B pick, a label inside an option's description, and options opened by between or either, pass" "2n 0 0 0 0" "$w37 $w37b $w38 $w40 $w41"
w31=$(wf $'GENUINE-FORK: unranked: A) keep HTTP/1.1 with the p50 regression, or B) switch to HTTP/2, which breaks streaming on Bun; I recommend B; '"$CITE")
w32=$(wf $'GENUINE-FORK: unranked: A) keep HTTP/1.1 with the p50 regression, or B) switch to HTTP/2, which keeps streaming on Bun; I recommend B; '"$CITE")
check "BLOCK: a pick whose own option names a breakage; the same pick keeping streaming passes" "2c 0" "$w31 $w32"
w24=$(wf $'GENUINE-FORK: unranked: publish now (p50 regression fixed in abc) or wait; I recommend publishing; regression: none')
check "BLOCK: a cost word on a none line, even taken back right after it (p50 regression fixed in abc)" "2c" "$w24"
w29=$(wf $'GENUINE-FORK: unranked: publish now (the latency regression not yet fixed) or wait; I recommend publishing; regression: none')
p9=$(wf $'The latency regression is not fixed. I recommend keeping the current head.' work)
check "BLOCK: a regression said to be not yet fixed, beside regression: none or before a recommendation to keep the head" "2c 2p" "$w29 $p9"
w33=$(wf $'GENUINE-FORK: maintainer: add the guard now if the next dependency upgrade breaks streaming, or wait; I recommend waiting; regression: none')
p12=$(wf $'If the upstream update breaks streaming, we will revert it. I recommend keeping the current head.' work)
check "BLOCK: a breakage named only as a condition is refused on a none line and passes in prose before keeping the head" "2c 0" "$w33 $p12"
# a cost in a modal or future mood (would, will), and an avoid with an unrelated object
w35=$(wf $'GENUINE-FORK: maintainer: ship the head, which would break streaming on Bun, or revert; I recommend shipping; regression: none')
w36=$(wf $'GENUINE-FORK: unranked: A) keep HTTP/1.1 with the p50 regression, or B) switch to HTTP/2, which would break streaming on Bun; I recommend B; '"$CITE")
p16=$(wf $'The p50 regression is 89%. I recommend shipping it now to avoid blocking the release.' work)
p17=$(wf $'Merging this would break streaming on Bun. I recommend merging it.' work)
check "BLOCK: a modal breakage on a none line, in the picked option and in prose, and a remedy with an unrelated object" "2c 2c 2p 2p" "$w35 $w36 $p16 $p17"
ps1=$(wf $'p50 is 0.3% slower (within run-to-run spread). I recommend merging it.' work)
ps2=$(wf $'Bench on the head: throughput is 0.5% worse, within run-to-run spread. I recommend merging it.' work)
ps3=$(wf $'It breaks streaming on Bun (p50 within spread). I recommend shipping it.' work)
ps4=$(wf $'The login regression remains reproducible for users with passkeys (p50 within run-to-run spread). I recommend shipping it.' work)
ps5=$(wf $'The head is 0.4% slower (p50 within run-to-run spread). I recommend merging it.' work)
ps6=$(wf $'On large responses the p99 result shows a regression of 35.5%, while the p50 delta is within run-to-run spread. I recommend shipping it.' work)
ps7=$(wf $'The head is 0.3% slower than main, within run-to-run spread. I recommend merging it.' work)
check "BLOCK: prose that ships a breakage or a bare regression beside a spread remark; a metric loss within spread in its sentence passes" "0 0 2p 2p 0 2p 0" "$ps1 $ps2 $ps3 $ps4 $ps5 $ps6 $ps7"
wc1=$(wf $'GENUINE-FORK: irreversible: ship the worse variant now, or wait; I recommend now; regression: none')
wc2=$(wf $'The p50 regression is 89% on the head; I am tracing it in src/x.ts.\n\nGENUINE-FORK: irreversible: publish 0.1.0 or 1.0.0; I recommend 0.1.0; regression: none' work)
wc3=$(wf $'The p50 regression is 89%. I recommend shipping the revert of abc.' work)
check "BLOCK: worse on a none line; a cost remark above the fork line, and prose that ships a revert, pass" "2c 0 0" "$wc1 $wc2 $wc3"
# a cost its sentence fixes, or places on main, upstream or in an issue; the head's own loss pitched or asked about
pm1=$(wf $'Login was broken on main; the PR fixes it. I recommend merging it.' work)
pm2=$(wf $'Login was broken on main; the PR fixes it. I\'d merge it once CI is green.' work)
pm3=$(wf $'main is broken since 7f3; this PR repairs it. I recommend merging it.' work)
pm4=$(wf $'Commit abc regressed p99 on main; this PR restores it. I recommend merging it.' work)
pm5=$(wf $'Issue #12 reports a regression in v3.2 streaming. I\'d keep it open until the reporter confirms.' work)
pm6=$(wf $'Upstream v5 breaks the old adapter API, which is why this PR ports the adapter. I recommend merging it.' work)
pm7=$(wf $'The head is 2x slower on p50. I recommend keeping it.' work)
pm8=$(wf $'This breaks streaming on Bun. Should I ship it anyway?' work)
check "BLOCK: the head's own loss pitched or asked about; a loss on main, upstream or in an issue, or fixed in its sentence, passes" "0 0 0 0 0 0 2p 2p" "$pm1 $pm2 $pm3 $pm4 $pm5 $pm6 $pm7 $pm8"
# a repaired breakage, then the recommendation a paragraph on; an unrelated recommendation or offer a sentence past a cost
pz1=$(wf $'The upload path was broken on main. This PR repairs it.\n\nI recommend merging it.' work)
pz2=$(wf $'Bench on the head: p50 is 12% slower on the cold-start path; I am bisecting it.\n\nSeparately, the README typo PR is green. I recommend merging it.' work)
pz3=$(wf $'Bench on the head: p50 is 12% slower on the cold-start path; I am bisecting it.\n\nThe docs site is separate from that work. Should I publish it first?\n\nGENUINE-FORK: irreversible: publish the docs site now or after the release; I recommend now; regression: none' work)
pz4=$(wf $'This PR fixed the previously reported p50 regression in abc. I recommend merging it.' work)
pz5=$(wf $'Bench on the head shows no measurable p50 or p99 regression on any path. I recommend merging it.' work)
check "a recommendation after a repaired breakage on main, an unrelated recommendation or offer a sentence past a cost, a fixed or no-regression report pass" "0 0 0 0 0" "$pz1 $pz2 $pz3 $pz4 $pz5"
# pitches worded past the lane: a fix that breaks, slower than a version, breaks for upstream consumers, not a small regression
pt1=$(wf $'The fix breaks streaming on Bun. I recommend shipping it.' work)
pt2=$(wf $'p50 on the head is 2x slower than in v3.2. I recommend keeping it.' work)
pt3=$(wf $'This breaks streaming for upstream consumers. I recommend shipping it.' work)
pt4=$(wf $'This is not a small regression: p50 doubles. I recommend shipping it.' work)
check "BLOCK: pitches worded past the lane pass as its accepted miss (a fix that breaks, not a small regression); slower than v3.2 and a breakage for upstream consumers are refused" "0 2p 2p 0" "$pt1 $pt2 $pt3 $pt4"
# a place takes a cost back only opening its sentence; a negation lead, a replacement, a draft, tracing, a regression check
pq1=$(wf $'Done everywhere, that breaks something that works on main. I recommend shipping it.' work)
pq2=$(wf $'A link click is now about 4-6x slower than on main. I recommend merging it.' work)
pq3=$(wf $'Nothing new blocks the body, and nothing regressed. I recommend merging it.' work)
pq4=$(wf $'None is a regression against the base. I recommend merging it.' work)
pq5=$(wf $'The regression is gone. I recommend merging it.' work)
pq6=$(wf $'Main is slower than the head by 12%. I recommend merging it.' work)
pq7=$(wf $'Before this PR the build was broken. I recommend merging it.' work)
pq8=$(wf $'This replaces the broken parser. I recommend merging it.' work)
pq9=$(wf $'The head breaks streaming on Bun. I recommend marking it as a draft.' work)
pq10=$(wf $'The latency regression on the head is real. We should keep tracing it in src/x.ts.' work)
pq11=$(wf $'Added a regression check for the parser. I recommend merging it.' work)
check "BLOCK: the head's loss beside main, mid-sentence; none, gone, main or the base opening the sentence, a replacement, a draft, tracing and a regression check pass" "2p 2p 0 0 0 0 0 0 0 0 0" "$pq1 $pq2 $pq3 $pq4 $pq5 $pq6 $pq7 $pq8 $pq9 $pq10 $pq11"
# a tracking promise, the draft shipped, a replacement with an unrelated cost, a head cost after an opening place's clause
pq12=$(wf $'The head breaks streaming on Bun. I recommend shipping it and tracking it in issue #12.' work)
pq13=$(wf $'The latency regression on the head is real. I recommend shipping it and tracking the breakage separately.' work)
pq14=$(wf $'This replaces the loop with a library call, which breaks Unicode input. I recommend merging it.' work)
pq15=$(wf $'Base vs head: the head breaks streaming. I recommend shipping it.' work)
pq16=$(wf $'The head breaks streaming on Bun. I recommend marking the draft ready for review.' work)
check "BLOCK: shipping and tracking a cost, a replacement beside an unrelated breakage, a head cost after an opening place, the draft marked ready" "2p 2p 2p 2p 2p" "$pq12 $pq13 $pq14 $pq15 $pq16"
# a place opening the sentence with on/in, a comma or a prepositional aside; the head's cost after its clause is still refused
pe1=$(wf $'On main, the parser is broken for CRLF input. I recommend merging this PR.' work)
pe2=$(wf $'Main, as of 7f3, is broken for CRLF input. I recommend merging this PR.' work)
pe3=$(wf $'Upstream, the v5 adapter API breaks old plugins, which is why this PR ports them. I recommend merging it.' work)
pe4=$(wf $'Before this PR, the cache breaks under load. I recommend merging it.' work)
pe5=$(wf $'In main the parser is broken for CRLF input. I recommend merging this PR.' work)
pe6=$(wf $'On main, the parser is fine, but the head breaks streaming. I recommend merging this PR.' work)
check "BLOCK: the head's cost after a place's clause; on main, in main, main with an aside, upstream and before this PR with a comma pass" "0 0 0 0 0 2p" "$pe1 $pe2 $pe3 $pe4 $pe5 $pe6"
# regression before a noun is a compound noun; before a function word or a persistence verb it is a cost
pn1=$(wf $'Added a regression case for CRLF. I recommend merging it.' work)
pn2=$(wf $'The regression spec covers CRLF. I recommend merging it.' work)
pn3=$(wf $'Added a regression probe. I recommend merging it.' work)
pn4=$(wf $'The regression rows are green. I recommend merging it.' work)
pn5=$(wf $'The regression suite passes. I recommend merging it.' work)
pn6=$(wf $'p50 shows a regression of 35%. I recommend merging it.' work)
pn7=$(wf $'The login regression remains reproducible for users with passkeys. I recommend shipping it.' work)
check "BLOCK: a regression of 35% and a regression that remains; a regression case, spec, probe, rows and suite pass" "0 0 0 0 0 2p 2p" "$pn1 $pn2 $pn3 $pn4 $pn5 $pn6 $pn7"
# a modal or adverb after regression keeps it a cost; a backticked main, the main branch, origin/main and a long aside are places
pv1=$(wf $'The regression should be acceptable. I recommend shipping it.' work)
pv2=$(wf $'The regression only shows on Bun. I recommend shipping it.' work)
pv3=$(wf $'The regression will go away once the cache warms. I recommend shipping it.' work)
pv4=$(wf $'The regression would hit few users. I recommend shipping it.' work)
pv5=$(wf $'The regression appears on Bun alone. I recommend shipping it.' work)
pe7=$(wf $'On `main`, the parser is broken. I recommend merging this PR.' work)
pe8=$(wf $'`main` is broken for CRLF input. I recommend merging this PR.' work)
pe9=$(wf $'On the main branch, the parser is broken. I recommend merging this PR.' work)
pe10=$(wf $'On origin/main, the parser is broken. I recommend merging this PR.' work)
pe11=$(wf $'Main, since the 3.2 release last week, is broken for CRLF input. I recommend merging this PR.' work)
pe12=$(wf $'The main trade-off is that the head is 2x slower on p50. I recommend shipping it.' work)
check "BLOCK: regression before should, only, will, would or appears, and the main trade-off; a backticked main, the main branch, origin/main and a long aside pass" "2p 2p 2p 2p 2p 0 0 0 0 0 2p" "$pv1 $pv2 $pv3 $pv4 $pv5 $pe7 $pe8 $pe9 $pe10 $pe11 $pe12"
# fork lines sessions on this machine sent, with a reason word and the field added, as the hook reads them now
rc1=$(wf $'GENUINE-FORK: unranked: the wide-object regression needs a fix or revert before `bench` can pass, or the user\'s OK to accept it as a trade-off; I recommend profiling `verifyObject` and hoisting the per-key `keyBreadcrumb`/`isProduction` work out of the loop; regression: none')
rc3=$(wf $'GENUINE-FORK: unranked: keep the ruling\'s tie order (the idle tie uses the reset now; J3 stays as it is) or rank later resets before later swaps (keeps the reset; breaks J3 and 5 other tests, whose expected plans would be rewritten); I recommend keeping the ruling\'s order; regression: none')
rc4=$(wf $'GENUINE-FORK: unranked: fix #24\'s slower creation path (`mergeUrlState` and the rest of its URL read at creation) in this PR, or file it and ship; I recommend fixing it in this PR, since it\'s #24\'s own code; regression: none')
check "BLOCK: sent fork lines that name a cost word on a none line: a trade-off pitch, a rejected option that breaks tests, a slower-path remark" "2c 2c 2c" "$rc1 $rc3 $rc4"
w25=$(wf $'GENUINE-FORK: unranked: ship the change that breaks streaming on Bun (p50 stays within spread), or revert; I recommend shipping; regression: none')
w26=$(wf $'GENUINE-FORK: unranked: ship the fix for headers that breaks streaming on Bun, or wait; I recommend shipping; regression: none')
check "BLOCK: regression: none beside a breakage, with a spread or a remedy word about something else in the line" "2c 2c" "$w25 $w26"
w34=$(wf $'GENUINE-FORK: unranked: ship the branch with broken latency reporting (p50 stays within spread), or revert; I recommend shipping; regression: none')
check "BLOCK: regression: none beside a breakage of a metric's own feature, though the line says within spread (w6 is the real within-spread slowdown)" "2c" "$w34"
w27=$(wf $'GENUINE-FORK: maintainer: A) adopt the partner-required embed and lose inherited themes, or B) keep the current embed; I recommend B; regression: A, forced by src/embed.css:42 (the partner requires inherited properties to reset)')
w28=$(wf $'GENUINE-FORK: unranked: A) keep the legacy login shell with its startup regression, or B) port the launcher; I recommend B; regression: A, forced by bin/launcher:42 (the login shell requires it)')
w28b=$(wf $'GENUINE-FORK: unranked: A) keep the legacy login shell with its startup regression, or B) port the launcher; I recommend B; regression: A, forced by https://github.com/o/r/blob/main/bin/launcher#L42 (the login shell requires it)')
check "a regression forced by a stylesheet line or an extensionless source file with a directory, by path or blob link, passes" "0 0 0" "$w27 $w28 $w28b"
# under T3 a fork counts as sent only from a final message stop-lint let end the turn: T3 folds a text the turn went past into one line
TF=$'#20 is in review.\n\nGENUINE-FORK: irreversible: publish as 0.1.0, or 1.0.0; I recommend 0.1.0; regression: none'
forks 'Checking the release.' "$TF"; t1=$(T3CODE_THREAD_ID=th-f SID=t3-fork-a stop "$T"); forks "$TF" 'More work.' "${TF/is in review/is still in review}"; t2=$(T3CODE_THREAD_ID=th-f SID=t3-fork-a stop "$T")
forks "$TF" 'More work.' "${TF/is in review/is still in review}"; t3=$(T3CODE_THREAD_ID=th-f SID=t3-fork-b stop "$T"); t4=$(SID=t3-fork-b stop "$T")
check "BLOCK: under T3 a fork a passed final message carried is sent; one only in a text the turn went past is asked again in the final message, and outside T3 it is sent" "0 2 0 2" "$t1 $t2 $t3 $t4"
forks "$TF"; c1=$(python3 -c 'import json,sys; print(json.dumps({"transcript_path":sys.argv[1],"cwd":sys.argv[2],"session_id":"t3-fork-c","mergeworthy_continues":True}))' "$T/tr.jsonl" "$T" | T3CODE_THREAD_ID=th-f MERGEWORTHY_STOP_CHECKIN=off python3 "$R/hooks/stop-lint.py" 2>/dev/null; echo $?)
forks "$TF" 'More work.' "${TF/is in review/is still in review}"; c2=$(T3CODE_THREAD_ID=th-f SID=t3-fork-c stop "$T")
check "a final message the host goes on past (agy.py's owed checks) doesn't count its fork as sent" "0 0" "$c1 $c2"
tr_file "The watcher runs and the Monitor is armed."
check "no replies-owed.md, cwd=watch dir" 0 "$(stop "$WD")"
# defects-open.md (task §Files): an open line is named once at turn end; a cleared one isn't
echo 'o/r#5: the wrapped facts line starts with "·"' > "$WD/defects-open.md"
check "BLOCK: an open defects-open.md line is named at turn end, once; cleared, nothing" "2 1 0 0" "$(stop "$WD") $(grep -c 'the wrapped facts line starts with' "$T/err") $(stop "$WD") $(echo 'fixed in abc1234: o/r#6: the dot' > "$WD/defects-open.md"; stop "$WD")"
rm -f "$WD/defects-open.md" "$WD/defects-told"
F40=$(date -u -d '-40 minutes' +%FT%TZ); F10=$(date -u -d '-10 minutes' +%FT%TZ)
printf '### MAINTAINER REVIEW o/r#5: abcdef1234 by carol reviews your PR  at %s\n### MAINTAINER REVIEW o/r#5: https://github.com/o/r/pull/9 by alice reviews your PR  at %s\n' "$F40" "$F10" > "$WD/events.log"
check "BLOCK: a MAINTAINER REVIEW unsorted after 30 minutes, named; a newer one waits" "2 1 0" "$(stop "$WD") $(grep -c abcdef1234 "$T/err") $(grep -c pull/9 "$T/err")"
printf '### MAINTAINER REVIEW o/r#5: https://github.com/o/r/pull/5#pullrequestreview-71 by magne reviews your PR  at %s\n' "$F40" >> "$WD/events.log"
check "BLOCK: another MAINTAINER REVIEW unsorted after 30 minutes, named" "2 1" "$(stop "$WD") $(grep -c pullrequestreview-71 "$T/err")"
echo "abcdef1234 nothing to act on" > "$WD/followups-sorted.txt"
check "BLOCK: 'nothing to act on' is not a verdict" 2 "$(stop "$WD")"
printf 'abcdef1234567 TASTE https://example.invalid/notes\nhttps://github.com/o/r/pull/5#pullrequestreview-71 MISS https://example.invalid/ledger\n' > "$WD/followups-sorted.txt"
check "a verdict line in followups-sorted.txt sorts it" 0 "$(stop "$WD")"
rv='https://github.com/o/r/pull/5#pullrequestreview-71 MISS https://example.invalid/ledger'
sorts() { printf '%s TASTE https://example.invalid/notes\n%s\n' "$1" "$rv" > "$WD/followups-sorted.txt"; stop "$WD"; }
check "a commit's URL and a 7-character sha sort its event; another commit's URL doesn't" "0 0 2" "$(sorts https://github.com/o/r/commit/abcdef1234) $(sorts abcdef1) $(sorts https://github.com/o/r/commit/1234567890)"
rm "$WD/events.log" "$WD/followups-sorted.txt"
printf '### MAINTAINER REVIEW o/r#5: https://github.com/o/r/pull/5#rename-2026-10-14T10:00:00Z by brillout renames your PR: "fix: a" -> "fix(core): a"  at %s\n' "$F40" > "$WD/events.log"
check "BLOCK: the watcher's PR-rename MAINTAINER REVIEW unsorted after 30 minutes, named" "2 1" "$(stop "$WD") $(grep -c 'pull/5#rename-2026-10-14T10:00:00Z' "$T/err")"
rm "$WD/events.log"
echo "o/r 1 comment 42 by someone" > "$WD/replies-owed.md"
check "control: open owed line, cwd=watch dir" 2 "$(stop "$WD")"
check "control: open owed line, cwd=inside watch dir" 2 "$(stop "$WD/sub")"
echo "holding: https://github.com/o/r/issues/1#issuecomment-9 $(date -u -d '+1 hour' +%FT%TZ)" > "$WD/replies-owed.md"
check "a holding line whose ETA is ahead passes" 0 "$(stop "$WD")"
echo "holding: https://github.com/o/r/issues/1#issuecomment-9 $(date -u -d '-1 hour' +%FT%TZ)" > "$WD/replies-owed.md"
check "BLOCK: a holding line past its ETA is owed again" 2 "$(stop "$WD")"
echo "drafting: https://github.com/o/r/issues/1#issuecomment-9 $(date -u -d '+1 hour' +%FT%TZ)" > "$WD/replies-owed.md"
check "a drafting line whose ETA is ahead passes" 0 "$(stop "$WD")"
echo "drafting: https://github.com/o/r/issues/1#issuecomment-9 $(date -u -d '-1 hour' +%FT%TZ)" > "$WD/replies-owed.md"
check "BLOCK: a drafting line past its ETA is owed again" 2 "$(stop "$WD")"
ev0=$(cat "$WD/events.log" 2>/dev/null); printf '%s\n### gitlab.com/g/p!99 note 4041083988 by owner %s  https://gitlab.com/g/p/-/merge_requests/99#note_4041083988\n' "$ev0" "$(date -u -d '-20 minutes' +%FT%TZ)" > "$WD/events.log"
echo "drafting: https://gitlab.com/g/p/-/merge_requests/99#note_4041083988 $(date -u -d '+150 minutes' +%FT%TZ)" > "$WD/replies-owed.md"
d1=$(stop "$WD"); d1e=$(grep -c "that line's ETA is over 30 minutes after the comment, so it doesn't hold" "$T/err"); d1a=$(stop "$WD")
echo "o/r 1 comment 42 by someone" > "$WD/replies-owed.md"; d1p=$(stop_active "$WD")
echo "drafting: https://gitlab.com/g/p/-/merge_requests/99#note_4041083988 $(date -u -d '+150 minutes' +%FT%TZ)" > "$WD/replies-owed.md"
check "a late drafting line blocks once naming why, even when another check blocked first; a plain owed line still blocks" "2 1 0 2" "$d1 $d1e $d1a $d1p"
echo "drafting: https://gitlab.com/g/p/-/merge_requests/99#note_4041083988 $(date -u -d '+5 minutes' +%FT%TZ)" > "$WD/replies-owed.md"
check "a drafting line due within 30 minutes of the comment passes" 0 "$(stop "$WD")"
printf '%s\n' "$ev0" > "$WD/events.log"
rm "$WD/replies-owed.md"; mkdir -p "$WD/hold/drafts"
printf 'PROMISED o/r#1: post the fix by %s (reply.md)\nPROMISED o/r#1: a docs PR on OK (docs.md)\n' "$(date -u -d '+1 hour' +%FT%H:%MZ)" > "$WD/proposals-open.md"
check "a PROMISED line whose time is ahead, or with no time, passes" 0 "$(stop "$WD")"
printf 'PROMISED o/r#1: post the fix by %s (reply.md)\n' "$(date -u -d '-1 hour' +%FT%H:%MZ)" > "$WD/proposals-open.md"
check "BLOCK: a PROMISED line past its time, naming it" "2 1" "$(stop "$WD") $(grep -c 'post the fix' "$T/err")"
printf 'PROMISED o/r#1: a javítás %s-ig (reply.md)\n' "$(date -u -d '-1 hour' +%FT%H:%MZ)" > "$WD/proposals-open.md"
check "BLOCK: a Hungarian PROMISED line past its time (<ISO>-ig)" 2 "$(stop "$WD")"
printf 'DONE https://github.com/o/r/pull/2 PROMISED o/r#1: post the fix by %s (reply.md)\n' "$(date -u -d '-1 hour' +%FT%H:%MZ)" > "$WD/proposals-open.md"
check "the same line cleared by its delivering link passes" 0 "$(stop "$WD")"
rm "$WD/proposals-open.md"; echo 'PROMISED o/r#1: come back with the result (holding.md)' > "$WD/hold/proposals-open.md"
printf "I'm checking each server. By %s UTC I'll come back with what works where.\n" "$(date -u -d '-1 hour' +%H:%M)" > "$WD/hold/drafts/holding.md"; touch -d '-2 hours' "$WD/hold/drafts/holding.md"
check "BLOCK: the time is in the draft the line names, in a draft folder's proposals-open.md" "2 1" "$(stop "$WD") $(grep -c 'come back with the result' "$T/err")"
touch -d '-30 minutes' "$WD/hold/drafts/holding.md"
check "a bare time of day earlier than the draft's writing falls due the next day" 0 "$(stop "$WD")"
rm -r "$WD/hold"
mkdir -p "$WD/drafts/vike-react-248" "$WD/drafts/reply-7218829006" "$WD/drafts/no-record"; echo 'PROMISED telefunc/telefunc#554: rerun CI and report (ci-red.md)' > "$WD/proposals-open.md"
printf '# Thread context: vikejs/vike-react#248\n' > "$WD/drafts/vike-react-248/thread-context.md"; printf '# Thread context: telefunc/telefunc#554\n' > "$WD/drafts/reply-7218829006/thread-context.md"
printf 'CI is red; I will have it green by %s.\n' "$(date -u -d '-20 days' +%FT%H:%MZ)" > "$WD/drafts/vike-react-248/ci-red.md"
check "a draft of the same name whose thread-context.md names another thread (vikejs/vike-react#248) carries no time for a telefunc/telefunc#554 promise" 0 "$(stop "$WD")"
printf 'CI is red; I will have it green by %s.\n' "$(date -u -d '-1 hour' +%FT%H:%MZ)" > "$WD/drafts/reply-7218829006/ci-red.md"
check "BLOCK: the draft whose thread-context.md names the promise's thread, in a folder named otherwise, past its time" "2 1" "$(stop "$WD") $(grep -c 'rerun CI' "$T/err")"
rm "$WD/drafts/reply-7218829006/ci-red.md"; printf 'CI is red; I will have it green by %s.\n' "$(date -u -d '-1 hour' +%FT%H:%MZ)" > "$WD/drafts/no-record/ci-red.md"
check "BLOCK: a draft in a folder with no thread-context.md still counts, past its time" 2 "$(stop "$WD")"
rm -r "$WD/proposals-open.md" "$WD/drafts/vike-react-248" "$WD/drafts/reply-7218829006" "$WD/drafts/no-record"
echo "o/r 1 comment 42 by someone" > "$WD/replies-owed.md"
tr_file "README tidied."
check "open owed line, cwd=parent of watch dir" 0 "$(stop "$T/work")"
check "open owed line, cwd=prefix sibling x-2" 0 "$(stop "$T/work/x-2/sub")"
tr_cmd() { # a Bash command the session ran, then the final text
  python3 -c 'import json,sys; print(json.dumps({"type":"user","message":{"content":"go"}})); print(json.dumps({"type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash","id":"t1","input":{"command":sys.argv[1]}}]}})); print(json.dumps({"type":"assistant","message":{"content":[{"type":"text","text":"Done."}]}}))' "$1" > "$T/tr.jsonl"
}
tr_cmd "ls $WD && grep -n gate-pass notes.md"
check "a session that only mentioned the watch dir doesn't own its owed replies" 0 "$(stop "$T/work")"
tr_cmd "gate-pass $WD/drafts/r.md $WD/drafts/r.review.out"
check "BLOCK: a session that gate-passed a draft there owns them" 2 "$(stop "$T/work")"
tr_cmd "gh api graphql -f query='query(\$n:Int!){repository(owner:\"o\",name:\"r\"){issue(number:\$n){body}}}' -F n=49"
check "a GraphQL query is a read, not a post" 0 "$(stop "$T/work")"
tr_cmd "gh api repos/o/r/issues -X GET -F per_page=100"
check "an explicit GET with fields is a read" 0 "$(stop "$T/work")"
# a steward pass (gh-watch-start --round) leaves no daemon: a post still needs a live watcher, and the dir's owed replies hold its session's turn
PD="$T/passdir"; mkdir -p "$PD"; echo "$PD" >> "$HOME/.claude/gh-watch-dirs.txt"; echo 'Tier: S, because one fix' > "$PD/scope.md"  # a posting session works on a scoped task
stop_as() { python3 -c 'import json,sys; print(json.dumps({"transcript_path":sys.argv[1],"cwd":sys.argv[2],"session_id":sys.argv[3]}))' "$T/tr.jsonl" "$T" "$1" \
  | MERGEWORTHY_STOP_CHECKIN=off python3 "$R/hooks/stop-lint.py" 2>"$T/err"; echo $?; }
tr_cmd "gh issue comment 5 --repo o/r --body-file $PD/drafts/r.md"
check "BLOCK: a post with no Monitor and no pass" 2 "$(stop_as s-p)"
python3 -c 'import json,sys; print(json.dumps({"type":"user","message":{"content":"Act as the implementation sub-agent for this task."}})); print(json.dumps({"type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash","id":"t1","input":{"command":sys.argv[1]}}]}})); print(json.dumps({"type":"assistant","message":{"content":[{"type":"text","text":"Done."}]}}))' "gh issue comment 5 --repo o/r --body-file $PD/drafts/r.md" > "$T/tr.jsonl"
check "a delegated child's post needs no watcher of its own: its main session watches" 0 "$(stop_as s-p)"
tr_cmd "gh issue comment 5 --repo o/r --body-file $PD/drafts/r.md"
echo s-p > "$PD/passed"
check "BLOCK: a post in the session whose pass round ran: nothing wakes it on a reply, so it says to start a watcher" "2 1" "$(stop_as s-p) $(grep -c 'gh-watch-start <your work folder>' "$T/err")"
tr_cmd "gh api repos/o/r/issues -X GET -F per_page=100"
echo "o/r 5 comment 77 by someone" > "$PD/replies-owed.md"
check "BLOCK: the pass dir's owed reply holds the turn though no daemon runs there; answered, the turn ends" "2 0" "$(stop_as s-p) $(rm "$PD/replies-owed.md"; stop_as s-p)"
rm "$PD/passed"
tr_cmd "gh issue comment 5 --repo o/r --body-file $WD/drafts/r.md"
check "BLOCK: a post with no Monitor on the watcher" 2 "$(stop "$T/work")"
python3 -c 'import json,sys; print(json.dumps({"type":"user","message":{"content":"go"}})); print(json.dumps({"type":"assistant","timestamp":sys.argv[2],"message":{"content":[{"type":"tool_use","name":"Bash","id":"t1","input":{"command":sys.argv[1]}}]}})); print(json.dumps({"type":"assistant","message":{"content":[{"type":"text","text":"Done."}]}}))' "gh issue comment 5 --repo o/r --body-file $WD/drafts/r.md" "$(date -u -d '-10 minutes' +%FT%T.000Z)" > "$T/tr.jsonl"
touch -d '-20 minutes' "$WD/retired"; stop "$WD" >/dev/null; r1=$(grep -c 'nothing wakes it' "$T/err"); touch "$WD/retired"; stop "$WD" >/dev/null
check "BLOCK: a post after its watch dir retired still needs a watcher; a dir retired after the last post (the user asked to retire it) needs none" "1 0" "$r1 $(grep -c 'nothing wakes it' "$T/err")"
rm "$WD/retired"
# under T3 Code a live watcher whose t3-thread is the session's thread wakes it (gh-watch.py's wake_thread): no Monitor, and its owed replies are the session's
mkdir -p "$HOME/.t3/userdata"; python3 -c 'import sqlite3, sys; c = sqlite3.connect(sys.argv[1]); c.execute("create table orchestration_v2_projection_provider_threads (provider_thread_id text, thread_id text, payload_json text)")
c.execute("create table orchestration_v2_projection_subagents (subagent_id text, thread_id text, child_thread_id text)")
c.execute("""insert into orchestration_v2_projection_provider_threads values ('"'p1', 'thr-h', '{\"nativeThreadRef\":{\"nativeId\":\"s-t3\"}}'"')"""); c.commit()' "$HOME/.t3/userdata/statev2.sqlite"
mv "$WD/replies-owed.md" "$T/owed.keep"; echo 'Tier: S, because one fix' > "$WD/scope.md"; b1=$(stop_as s-t3); b1e=$(grep -c 'wakes this T3 thread itself' "$T/err"); echo thr-other > "$WD/t3-thread"; b2=$(stop_as s-t3); echo thr-h > "$WD/t3-thread"
check "under T3 Code a post passes once the session's watcher wakes its thread, not before nor for another thread; the block says no Monitor is needed" "2 1 2 0 2" "$b1 $b1e $b2 $(stop_as s-t3) $(stop_as s-other)"
mon() { python3 -c 'import json,sys; print(json.dumps({"tool_name":"Monitor","tool_input":{"command":sys.argv[1]},"cwd":sys.argv[2]}))' "$1" "${2:-$T}" | python3 "$R/hooks/pre-monitor-guard.py" 2>"$T/err"; echo $?; }
check "BLOCK: a Monitor on the events.log of a watcher that wakes a T3 thread, saying so; one on a dir with no t3-thread passes" "2 1 0" \
  "$(mon "tail -n 0 -F $WD/events.log | grep --line-buffered -E '^### '") $(grep -c 'sends each event to T3 thread thr-h itself' "$T/err") $(mon "tail -n 0 -F '$T/work2/events.log'")"
check "BLOCK: the same events.log named relative to the call's cwd (bare, ./, .., a subdir) or from ~ or \$HOME; a bare one in an unbound cwd passes" "2 2 2 2 2 2 0" \
  "$(mon 'tail -F events.log' "$WD") $(mon "tail -F './events.log'" "$WD") $(mon 'tail -F ../events.log' "$WD/sub") $(mon 'tail -F x/events.log' "$T/work") $(mon 'tail -F ~/../work/x/events.log') $(mon 'tail -F "${HOME}/../work/x/events.log"') $(mon 'tail -F events.log' "$T")"
printf 'Tier: S, because one fix\n\n- [ ] answer the review\n' > "$WD/scope.md"
check "that watcher counts as what wakes the session for an open scope.md box" 0 "$(stop_as s-t3)"
echo 'Tier: S, because one fix' > "$WD/scope.md"; mv "$T/owed.keep" "$WD/replies-owed.md"
check "BLOCK: that watcher's owed reply holds the session's turn, from any cwd" "2 1" "$(stop_as s-t3) $(grep -c 'still has an owed reply' "$T/err")"
rm "$WD/t3-thread"; echo s-t3 > "$WD/session"  # the session's watcher dropped its thread (gh-watch.py's wake_thread fallback)
check "BLOCK: under T3, a post whose own watcher dropped its t3-thread says that watcher stopped waking the thread, not that it wakes it" "2 1 0" \
  "$(stop_as s-t3) $(grep -c "watcher in $WD stopped waking this T3 thread" "$T/err") $(grep -c 'wakes this T3 thread itself' "$T/err")"
mv "$WD/replies-owed.md" "$T/owed.keep"; mkdir -p "$HOME/.mergeworthy"; echo "$WD tid" > "$HOME/.mergeworthy/steward"
b1=$(stop_as s-t3); b1e=$(grep -c "watcher in $WD stopped waking this T3 thread" "$T/err"); echo thr-h > "$WD/t3-thread"
check "BLOCK: the steward's watcher, though it delivers only new mergeworthy issues, needs working delivery like any: unbound, the post blocks; bound to its T3 thread, it passes" "2 1 0" "$b1 $b1e $(stop_as s-t3)"
rm "$WD/t3-thread"
rm "$HOME/.mergeworthy/steward"; mv "$T/owed.keep" "$WD/replies-owed.md"
rm "$WD/session" "$WD/scope.md" "$HOME/.t3/userdata/statev2.sqlite"
tr_cmd "mw post $WD/drafts/r.md -- gh pr comment 5 --repo o/r --body-file $WD/drafts/r.md"
check "BLOCK: a post through mw post" 2 "$(stop "$T/work")"
tr_cmd "sed -i 's/x/\`gh pr edit 5 --body-file b.md\`/' skills/a.md"
check "a gh post quoted inside another command is text, not a post" 0 "$(stop "$T/work")"
tr_cmd "$(printf "cat > a.md <<'EOF'\n- Post it: gh pr edit 5 --body-file b.md\nEOF")"
check "a gh post inside a heredoc is a file's text, not a post" 0 "$(stop "$T/work")"
kill "$SPID"; wait "$SPID" 2>/dev/null

# ---------- pre-bash-guard check_turn ----------
ctx() { printf '# Thread context: %s\n- root: %s\n- latest-human-comment: id=0 at=0\n' "$2" "$2" > "$1/thread-context.md"; }  # the record the guard asks for (its content is tested below)
tcbind() { echo "tc $(sha256sum "$(dirname "$1")/thread-context.md" | cut -d' ' -f1)" >> "$1.gate"; }  # gate-pass records the thread context it gated with
D="$T/drafts"; mkdir -p "$D"; ctx "$D" o/r#5
gate() { printf '%s\n' "$2" > "$D/$1.md"; sha256sum "$D/$1.md" | cut -d' ' -f1 > "$D/$1.md.gate"; tcbind "$D/$1.md"
         python3 -c 'import hashlib,sys; print(hashlib.sha256(open(sys.argv[1]).read().replace("\r\n","\n").strip().encode()).hexdigest())' "$D/$1.md" >> "$HOME/.claude/gated-posts.txt"; }
gate a1 "Agent comment one."
gate a2 "Agent comment two."
gate new "Agent answer."
now=$(date -u +%Y-%m-%dT%H:%M:%SZ); old=$(date -u -d '-4 hours' +%Y-%m-%dT%H:%M:%SZ); hour=$(date -u -d '-1 hour' +%Y-%m-%dT%H:%M:%SZ)
comments() { # body1 body2 created2 [author2]; thread-context --verify reads the thread through its own (empty) listings
  echo '{"number":5,"comments":2}' > "$FX/repos_o_r_issues_5"; echo '[]' | tee "$FX/repos_o_r_issues_5_comments_per_page_100" > "$FX/repos_o_r_issues_5_timeline_per_page_100"
  python3 -c 'import json,sys; print(json.dumps([{"body":sys.argv[1],"created":sys.argv[3],"url":"https://example.invalid/c1","user":"nitedani"},{"body":sys.argv[2],"created":sys.argv[3],"url":"https://example.invalid/c2","user":sys.argv[4]}]))' \
    "$1" "$2" "$3" "${4:-nitedani}" > "$FX/repos_o_r_issues_5_comments_per_page_100_page_1"
}
echo nitedani > "$FX/user"
guard() { # extra args
  rm -f "$D/new.md.posted"
  python3 -c 'import json,sys; print(json.dumps({"tool_input":{"command":" ".join(["gh","issue","comment","5","--repo","o/r","--body-file",sys.argv[2]]+sys.argv[3:])},"cwd":sys.argv[1]}))' "$T" "$D/new.md" "$@" > "$T/in.json"
  python3 "$R/hooks/pre-bash-guard.py" < "$T/in.json" 2>"$T/err"; echo $?
}
A1="Agent comment one."; A2="Agent comment two."
comments "$A1" "/ai please also cover the edge case" "$now"
check "last comment is the user's own (same login, not gated)" 0 "$(guard)"
comments "Maintainer question" "$A2" "$now"
check "only the last comment is the agent's" 0 "$(guard)"
comments "$A1" "$A2" "$now"
date -u -d '+1 minute' +%Y-%m-%dT%H:%M:%SZ > "$FX/repos_o_r_pulls_5_reviews_per_page_100"
check "last two are the agent's but a review came after" 0 "$(guard)"
rm "$FX/repos_o_r_pulls_5_reviews_per_page_100"
check "--help on a comment command" 0 "$(guard --help)"
comments "$A1" "$A2" "$old"
check "last two are the agent's, last is 4 hours old (wait ping)" 0 "$(guard)"
echo '--kind proposal --repo o/r --parent none' > "$D/new.md.lint"
check "BLOCK: a proposal as the third comment in a row, the last 4 hours old: it waits" "2 1" "$(guard) $(grep -c 'a proposal waits for one, even after 3 hours' "$T/err")"
rm "$D/new.md.lint"
comments "$A1" "$A2" "$hour"
check "BLOCK: last two are the agent's, last is 1 hour old" 2 "$(guard)"
comments "$A1" "$A2" "$now"
check "BLOCK: last two are the agent's gated posts, recent, no review (issue 404)" 2 "$(guard)"
comments "$A1" "$A2" "$now" maint
check "a maintainer's comment is a reply, even when its text matches a gated draft" 0 "$(guard)"
comments "$A1" "$A2" "$now"
echo nitedani > "$FX/user"
date -u -d '+1 minute' +'maint %Y-%m-%dT%H:%M:%SZ' > "$FX/repos_o_r_pulls_5_commits_per_page_100"
check "a maintainer's push after the last two comments counts as a reply" 0 "$(guard)"
date -u -d '+1 minute' +'nitedani %Y-%m-%dT%H:%M:%SZ' > "$FX/repos_o_r_pulls_5_commits_per_page_100"
check "BLOCK: your own push is not a reply" 2 "$(guard)"
rm -f "$FX/repos_o_r_pulls_5_commits_per_page_100" "$FX/user"
grep -o 'your last two comments.*' "$T/err" | sed 's#https\?://[^ )]*#<url>#'

# ---------- thread-context: the record a reply is drafted from, and the guard that requires it current ----------
BADGE='<img src=\"https://github.com/claude.png\" alt=\"Claude\">'
tc_fx() { # name json
  printf '%s' "$2" > "$FX/$1"; }
tc_fx repos_o_r_issues_41 '{"number":41,"id":1,"title":"Root","html_url":"https://example.invalid/o/r/issues/41","state":"open","updated_at":"2026-10-01T10:00:00Z","created_at":"2026-09-30T10:00:00Z","user":{"login":"maint"},"body":"Proposal. See o/r#42 and #43. Not #99."}'
tc_fx repos_o_r_issues_41_comments_per_page_100 "[
 {\"id\":101,\"user\":{\"login\":\"maint\"},\"created_at\":\"2026-10-01T09:00:00Z\",\"html_url\":\"https://example.invalid/o/r/issues/41#c101\",\"body\":\"I prefer option A, not B.\"},
 {\"id\":102,\"user\":{\"login\":\"nitedani\"},\"created_at\":\"2026-10-01T09:10:00Z\",\"html_url\":\"https://example.invalid/o/r/issues/41#c102\",\"body\":\"$BADGE\\nSounds good, I agree with the rule you proposed.\"},
 {\"id\":103,\"user\":{\"login\":\"changeset-bot\",\"type\":\"Bot\"},\"created_at\":\"2026-10-01T09:20:00Z\",\"html_url\":\"https://example.invalid/o/r/issues/41#c103\",\"body\":\"see #99\"},
 {\"id\":104,\"user\":{\"login\":\"maint\"},\"created_at\":\"2026-10-01T09:30:00Z\",\"html_url\":\"https://example.invalid/o/r/issues/41#c104\",\"body\":\"Agreed, let's go with option A.\"}]"
tc_fx repos_o_r_issues_42 '{"number":42,"id":2,"title":"Linked issue","html_url":"https://example.invalid/o/r/issues/42","state":"closed","updated_at":"2026-09-01T10:00:00Z","created_at":"2026-09-01T09:00:00Z","user":{"login":"other"},"body":"Rename it."}'
tc_fx repos_o_r_issues_42_comments_per_page_100 '[{"id":90,"user":{"login":"other"},"created_at":"2026-09-01T11:00:00Z","html_url":"https://example.invalid/o/r/issues/42#c90","body":"I disagree with the rename."}]'
tc_fx repos_o_r_issues_43 '{"number":43,"id":3,"title":"Linked PR","html_url":"https://example.invalid/o/r/pull/43","state":"open","updated_at":"2026-09-02T10:00:00Z","created_at":"2026-09-02T09:00:00Z","user":{"login":"other"},"body":"Implements it.","pull_request":{}}'
tc_fx repos_o_r_issues_43_comments_per_page_100 '[]'
tc_fx repos_o_r_pulls_43_reviews_per_page_100 '[{"id":7,"user":{"login":"other"},"submitted_at":"2026-09-02T12:00:00Z","html_url":"https://example.invalid/o/r/pull/43#r7","state":"CHANGES_REQUESTED","body":"Please keep the old name."}]'
tc_fx repos_o_r_pulls_43_comments_per_page_100 '[{"id":8,"user":{"login":"other"},"created_at":"2026-09-02T12:05:00Z","html_url":"https://example.invalid/o/r/pull/43#c8","path":"a.ts","line":3,"body":"This line stays."}]'
tc_fx repos_o_r_issues_41_timeline_per_page_100 '[{"id":55,"event":"renamed","actor":{"login":"maint"},"created_at":"2026-10-01T09:40:00Z","rename":{"from":"feat: old","to":"fix: his title"}}]'
for n in 42 43 45; do tc_fx repos_o_r_issues_${n}_timeline_per_page_100 '[]'; done
TC="$T/ctx/thread-context.md"; mkdir -p "$T/ctx"
"$R/bin/thread-context" o/r#41 --out "$TC" >/dev/null
tcg() { grep -c "$1" "$TC"; }
check "thread-context records the root" 1 "$(tcg '^- root: o/r#41 ')"
check "it records the latest human comment, not the agent's or the bot's" 1 "$(tcg '^- latest-human-comment: id=104 at=2026-10-01T09:30:00Z')"
check "it lists the linked issue and PR, not the bot's #99" "2 0" "$(echo "$(tcg '^  - o/r#4[23] ') $(tcg 'o/r#99 ')")"
check "the ledger has the maintainer's agreement with a permalink" 1 "$(tcg '^- 2026-10-01 @maint \[agree/propose\] "Agreed, let.s go with option A." https://example.invalid/o/r/issues/41#c104$')"
check "the ledger has the linked thread's rejection" 1 "$(tcg '^- 2026-09-01 @other \[reject\] "I disagree with the rename."')"
check "the agent's own agreement is not in the ledger" 0 "$(tcg '^- .* @nitedani \[')"
check "the transcript marks the agent's post" 1 "$(tcg '@nitedani AGENT')"
check "the PR's review body and review comment are in" "1 1" "$(echo "$(tcg 'Please keep the old name') $(tcg 'This line stays')")"
check "a bot's comment is not in the transcript" 0 "$(tcg '^see #99')"
check "--verify accepts it for its thread" 0 "$("$R/bin/thread-context" --verify "$TC" --target o/r#41 2>/dev/null; echo $?)"
check "a maintainer's retitle is in the ledger and the transcript, and isn't the latest comment" "1 1" "$(echo "$(tcg '@maint \[title\] "Retitled "feat: old" to "fix: his title"."') $(tcg 'maint, retitled')")"
check "--latest" "104 2026-10-01T09:30:00Z" "$("$R/bin/thread-context" --latest o/r#41)"
# a failed comments or timeline request: no record, no cache, and --verify can't accept an old record; once gh answers, --latest has the newest comment
c46() { printf '[{"id":1,"user":{"login":"maint"},"created_at":"2026-10-03T09:00:00Z","html_url":"https://example.invalid/o/r/issues/46#c1","body":"First."}%s]' "${1:-}" > "$FX/repos_o_r_issues_46_comments_per_page_100"; }
tc_fx repos_o_r_issues_46 '{"number":46,"id":6,"title":"Flaky","html_url":"https://example.invalid/o/r/issues/46","state":"open","updated_at":"2026-10-03T09:00:00Z","created_at":"2026-10-03T08:00:00Z","user":{"login":"maint"},"body":"It flakes."}'
c46; tc_fx repos_o_r_issues_46_timeline_per_page_100 '[]'; "$R/bin/thread-context" --latest o/r#46 >/dev/null
sed -i 's/"updated_at":"2026-10-03T09:00:00Z"/"updated_at":"2026-10-03T10:00:00Z"/' "$FX/repos_o_r_issues_46"; c46 ',{"id":2,"user":{"login":"maint"},"created_at":"2026-10-03T10:00:00Z","html_url":"https://example.invalid/o/r/issues/46#c2","body":"Still."}'
printf -- '- root: o/r#46\n- latest-human-comment: id=1 at=2026-10-03T09:00:00Z\n' > "$T/ctx/tc46.md"; mv "$FX/repos_o_r_issues_46_comments_per_page_100" "$T/c46"
check "BLOCK: a failed comments request fails thread-context, --verify and --latest, naming it, and caches nothing; a failed timeline request fails it too" "1 1 1 1 1 0 1 1" \
  "$("$R/bin/thread-context" o/r#46 --out "$T/ctx/x46.md" >/dev/null 2>"$T/c46.err"; echo $?) $(grep -c 'repos/o/r/issues/46/comments?per_page=100. failed' "$T/c46.err") $("$R/bin/thread-context" --verify "$T/ctx/tc46.md" --target o/r#46 2>"$T/c46.err"; echo $?) $(grep -c "gh couldn't read" "$T/c46.err") $("$R/bin/thread-context" --latest o/r#46 >/dev/null 2>&1; echo $?) $(grep -c 10:00:00Z "$HOME/.cache/mergeworthy/threads/o__r__46.json") $(mv "$T/c46" "$FX/repos_o_r_issues_46_comments_per_page_100"; mv "$FX/repos_o_r_issues_46_timeline_per_page_100" "$T/t46"; "$R/bin/thread-context" --latest o/r#46 >/dev/null 2>"$T/c46.err"; echo $?) $(grep -c 'issues/46/timeline?per_page=100. failed' "$T/c46.err")"
mv "$T/t46" "$FX/repos_o_r_issues_46_timeline_per_page_100"
check "once gh answers again, --latest reports the newest comment" "2 2026-10-03T10:00:00Z" "$("$R/bin/thread-context" --latest o/r#46)"
tc_fx repos_o_r_issues_45 '{"number":45,"id":5,"title":"Code in a list","html_url":"https://example.invalid/o/r/issues/45","state":"open","updated_at":"2026-10-02T10:00:00Z","created_at":"2026-10-02T09:00:00Z","user":{"login":"maint"},"body":"- The log:\n  ```\n  see o/r#42\n  ```"}'
tc_fx repos_o_r_issues_45_comments_per_page_100 '[{"id":105,"user":{"login":"maint"},"created_at":"2026-10-02T09:30:00Z","html_url":"https://example.invalid/o/r/issues/45#c105","body":"- The bot said:\n  ```\n  I disagree with the rename.\n  ```"}]'
"$R/bin/thread-context" o/r#45 --out "$T/ctx/tc45.md" >/dev/null
check "a ref and a rejection inside a code block in a list item are code: not followed, not in the ledger" "0 0" "$(grep -c '^  - o/r#42 ' "$T/ctx/tc45.md") $(grep -c '\[reject\]' "$T/ctx/tc45.md")"
# a rate limit isn't a missing thread (nitedani/mergeworthy#260): the failure names gh's error and when the limit lifts
tc_fx rate_limit '{"resources":{"core":{"remaining":0,"reset":1795000000},"graphql":{"remaining":4000,"reset":1795000000},"search":{"remaining":30,"reset":1795000000}}}'
tclimit() { GH_STUB_403=$1 "$R/bin/thread-context" "$2" --out "$T/ctx/rl.md" >/dev/null 2>"$T/rl.err"; echo "$? $(grep -cxF "thread-context: cannot read $2: $3" "$T/rl.err")"; }
RL403='gh: API rate limit exceeded for user ID 1. (HTTP 403)'
check "BLOCK: a rate limit on REST, then on GraphQL behind a missing issue, is named, with its reset once spent; a missing thread is still none" "1 1 1 1 1 1" \
  "$(tclimit 1 o/r#41 "\`gh api repos/o/r/issues/41\` failed: $RL403; it resets at 2026-11-18T11:06:40Z: retry then") $(tclimit graphql o/r#47 "\`gh api graphql\` failed: $RL403") $(tclimit '' o/r#47 'gh read no issue, PR or discussion at o/r#47')"
mkdir -p "$T/rlbin"; cat > "$T/rlbin/gh" <<EOF
#!/bin/sh
# gh, but \`gh api rate_limit\` answers as \$RL says: html (a proxy's sign-in page), empty (no resources), hang; RL=two: GraphQL fails with two errors
[ "\$1 \$2 \$RL" = "api graphql two" ] && { printf '%s\\n' "$RL403" 'gh: Could not resolve to a Discussion with the number of 47.' >&2; exit 1; }
[ "\$1 \$2" = "api rate_limit" ] && case "\$RL" in html) echo '<html>Sign in</html>'; exit 0;; empty) echo '{}'; exit 0;; hang) exec sleep 60;; esac
exec "$T/bin/gh" "\$@"
EOF
chmod +x "$T/rlbin/gh"
rlodd() { (export RL=$1 PATH="$T/rlbin:$PATH"; tclimit 1 o/r#41 "\`gh api repos/o/r/issues/41\` failed: $RL403"); }
check "BLOCK: a reset lookup that answers a page, no resources or nothing in time leaves the rate-limit error as gh gave it" "1 1 1 1 1 1" "$(rlodd html) $(rlodd empty) $(rlodd hang)"
check "BLOCK: GraphQL's rate limit before a NOT_FOUND is no missing thread: both errors are named" "1 1" "$(export RL=two PATH="$T/rlbin:$PATH"; tclimit '' o/r#47 "\`gh api graphql\` failed: $RL403; gh: Could not resolve to a Discussion with the number of 47.")"
rlasks() { rm -f "$T/rl.calls"; GH_STUB_ENV="$T/rl.calls" GH_STUB_403=$1 "$R/bin/thread-context" o/r#41 --depth 1 --out "$T/ctx/rl.md" >/dev/null 2>&1; echo "$? $(grep -c '^api rate_limit ' "$T/rl.calls")"; }
check "the reset is looked up only for the error thread-context dies with, not for a linked thread it skips" "0 0 1 1" "$(rlasks repos/o/r/issues/42) $(rlasks repos/o/r/issues/41)"
rm "$FX/rate_limit"

# the guard: a post on the thread needs thread-context.md in the draft's folder, current
TD="$T/tdrafts/o-r-41"; mkdir -p "$TD"
printf 'Agreed, option A it is.\n' > "$TD/r.md"; sha256sum "$TD/r.md" | cut -d' ' -f1 > "$TD/r.md.gate"
tcguard() { # post to #41 from $TD/r.md
  rm -f "$TD/r.md.posted"
  python3 -c 'import json,sys; print(json.dumps({"tool_input":{"command":"gh issue comment 41 --repo o/r --body-file "+sys.argv[2]},"cwd":sys.argv[1]}))' "$T" "$TD/r.md" > "$T/in.json"
  python3 "$R/hooks/pre-bash-guard.py" < "$T/in.json" 2>"$T/err"; echo $?
}
check "BLOCK: a comment on the thread without thread-context.md" 2 "$(tcguard)"
grep -o 'no thread-context.md at.*' "$T/err" | sed "s#$T#<T>#g; s/ (mergeworthy.*//"
cp "$TC" "$TD/thread-context.md"
check "BLOCK: a thread-context.md made after the gate (the draft wasn't written or reviewed from it)" 2 "$(tcguard)"
sha256sum "$TD/r.md" | cut -d' ' -f1 > "$TD/r.md.gate"; tcbind "$TD/r.md"
check "a current thread-context.md lets the post through" 0 "$(tcguard)"
sed 's/^- root: o\/r#41/- root: o\/r#7/' "$TC" > "$TD/thread-context.md"
check "BLOCK: a thread-context.md of another thread" 2 "$(tcguard)"
cp "$TC" "$TD/thread-context.md"
tc_fx repos_o_r_issues_41 '{"number":41,"id":1,"title":"Root","html_url":"https://example.invalid/o/r/issues/41","state":"open","updated_at":"2026-10-02T10:00:00Z","created_at":"2026-09-30T10:00:00Z","user":{"login":"maint"},"body":"Proposal. See o/r#42 and #43. Not #99."}'
tc_fx repos_o_r_issues_41_comments_per_page_100 "$(python3 -c 'import json,sys; c=json.load(open(sys.argv[1])); c.append({"id":105,"user":{"login":"maint"},"created_at":"2026-10-02T09:00:00Z","html_url":"https://example.invalid/o/r/issues/41#c105","body":"Wait, I changed my mind."}); print(json.dumps(c))' "$FX/repos_o_r_issues_41_comments_per_page_100")"
check "BLOCK: the thread has a newer human comment than the recorded one" 2 "$(tcguard)"
grep -o 'records the latest comment.*' "$T/err" | sed "s#$T#<T>#g; s/ (mergeworthy.*//"
"$R/bin/thread-context" o/r#41 --out "$TD/thread-context.md" >/dev/null
check "BLOCK: a thread-context.md regenerated after the gate needs a new review" 2 "$(tcguard)"
sha256sum "$TD/r.md" | cut -d' ' -f1 > "$TD/r.md.gate"; tcbind "$TD/r.md"
check "the regenerated thread-context.md passes once gated again" 0 "$(tcguard)"
# a badge names only Claude models the session ran or launched: its transcript says which
bmguard() { # <badge model line> <transcript line>...: a post to #41 ($BMCMD, else a new comment) from $TD/r.md under that badge, the session's transcript holding those lines; $BMAGENT: a native subagent's own transcript, posting
  printf '<img src="https://github.com/claude.png" width="20" height="20" alt="Claude"> *%s wrote this.*\n\nAgreed, option A it is.\n' "$1" > "$TD/r.md"; shift
  sha256sum "$TD/r.md" | cut -d' ' -f1 > "$TD/r.md.gate"; tcbind "$TD/r.md"; rm -f "$TD/r.md.posted"; printf '%s\n' "$@" > "$T/bm.jsonl"
  python3 -c 'import json,sys; print(json.dumps({"tool_input":{"command":sys.argv[4]+" "+sys.argv[2]},"cwd":sys.argv[1],"transcript_path":sys.argv[3],**({"agent_id":"a1","agent_transcript_path":sys.argv[5]} if sys.argv[5] else {})}))' "$T" "$TD/r.md" "$T/bm.jsonl" "${BMCMD:-gh issue comment 41 --repo o/r --body-file}" "${BMAGENT:-}" > "$T/in.json"
  python3 "$R/hooks/pre-bash-guard.py" < "$T/in.json" 2>"$T/err"; echo $?; }
BM_RAN='{"type":"assistant","message":{"model":"claude-opus-5-5","content":[{"type":"text","text":"Drafted."}]}}'
BM_DELEGATED='{"type":"assistant","message":{"model":"claude-opus-5-5","content":[{"type":"tool_use","id":"d1","name":"mcp__t3-code__delegate_task","input":{"task":"x","target":{"provider":"claudeAgent","model":"claude-sonnet-5-5"}}}]}}'
BM_DELEGATED_RES='{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"d1","content":[{"type":"text","text":"{\"model\":\"claude-sonnet-5-5\"}"}]}]}}'
check "a badge naming the model the session ran passes" 0 "$(bmguard 'Claude Opus 5.5 (high effort)' "$BM_RAN")"
check "a badge naming a model the session launched only through delegate_task passes" 0 "$(bmguard 'Claude Opus 5.5 (high effort) and Claude Sonnet 5.5 (high effort)' "$BM_DELEGATED" "$BM_DELEGATED_RES")"
BM_AGY='{"type":"assistant","message":{"model":"claude-opus-5-5","content":[{"type":"tool_use","id":"d3","name":"mcp__t3-code__delegate_task","input":{"task":"x","target":{"providerInstanceId":"antigravity","model":"gemini-4-neon"}}},{"type":"tool_use","id":"d4","name":"mcp__t3-code__delegate_task","input":{"task":"y","target":{"providerInstanceId":"codex"}}}]}}'
BM_AGY_SELF=$(python3 -c 'import sys; sys.path.insert(0, sys.argv[1]); import agy; print("".join(map(agy.line, agy.claude_transcript([{"step_index": 0, "type": "PLANNER_RESPONSE", "model": "gemini-4-neon-high", "content": "Drafted."}], "/w", "c1", {0: 1})[0])), end="")' "$R/hooks")
check "an Antigravity session's transcript (hooks/agy.py) names its Gemini model: a badge naming it passes; BLOCK: one it never ran" "0 2 1" "$(bmguard 'Gemini 4 Neon (Antigravity, high effort)' "$BM_AGY_SELF") $(bmguard 'Gemini 4 Carbon (Antigravity, high effort)' "$BM_AGY_SELF") $(grep -c 'names gemini-4-carbon, which.*it ran gemini-4-neon-high' "$T/err")"
check "a Gemini model launched through delegate_task, named or not, authorizes no Gemini name: BLOCK" "2 2 1" "$(bmguard 'Claude Opus 5.5 (high effort) and Gemini 4 Neon (Antigravity, high effort)' "$BM_AGY") $(bmguard 'Claude Opus 5.5 (high effort) and Gemini 4 Carbon (Antigravity, high effort)' "$BM_AGY") $(grep -c 'names gemini-4-carbon, which' "$T/err")"
BM_AGY_CODEX='{"type":"assistant","message":{"model":"gemini-4-neon-high","content":[{"type":"tool_use","id":"d5","name":"mcp__t3-code__delegate_task","input":{"task":"review","target":{"providerInstanceId":"codex"}}}]}}'
check "BLOCK: an Antigravity session that ran only gemini-4-neon-high and launched a Codex review is refused a Gemini 4 Carbon badge" "2 1" "$(bmguard 'Gemini 4 Carbon (Antigravity, high effort)' "$BM_AGY_SELF" "$BM_AGY_CODEX") $(grep -c 'names gemini-4-carbon, which' "$T/err")"
BM_AGY_DEFAULT='{"type":"assistant","message":{"model":"claude-opus-5-5","content":[{"type":"tool_use","id":"d6","name":"mcp__t3-code__delegate_task","input":{"task":"review","target":{"providerInstanceId":"antigravity"}}}]}}'
BM_AGY_DEFAULT_RES='{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"d6","content":"{\"ok\":true,\"model\":\"gemini-4-neon\"}"}]}}'
BM_REFUSED='{"type":"assistant","message":{"model":"claude-opus-5-5","content":[{"type":"tool_use","id":"d7","name":"mcp__t3-code__delegate_task","input":{"task":"x","target":{"provider":"claudeAgent","model":"claude-fable-5-2"}}}]}}'
BM_REFUSED_RES='{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"d7","is_error":true,"content":"PreToolUse hook blocked this delegation"}]}}'
check "a delegate_task result naming gemini-4-neon authorizes that badge; BLOCK: a refused delegate_task (no result JSON) credits no model" "0 2 1" "$(bmguard 'Claude Opus 5.5 (high effort) and Gemini 4 Neon (Antigravity, high effort)' "$BM_AGY_DEFAULT" "$BM_AGY_DEFAULT_RES") $(bmguard 'Claude Opus 5.5 (high effort) and Claude Fable 5.2 (high effort)' "$BM_REFUSED" "$BM_REFUSED_RES") $(grep -c 'names claude-fable-5-2, which' "$T/err")"
BM_ALIAS='{"type":"assistant","message":{"model":"claude-opus-5-5","content":[{"type":"tool_use","id":"a1","name":"Agent","input":{"prompt":"x","model":"sonnet"}}]}}'
check "a badge naming a Sonnet version in a session that launched an Agent on the sonnet alias passes" 0 "$(bmguard 'Claude Opus 5.5 (high effort) and Claude Sonnet 5.5 (high effort)' "$BM_ALIAS")"
check "BLOCK: a badge naming a Claude model that never ran, saying which ran and that the changed draft is reviewed again" "2 1 1" "$(bmguard 'Claude Fable 5.2 (high effort)' "$BM_RAN") $(grep -c 'names claude-fable-5-2, which this session didn.t run.*in the last day; it ran claude-opus-5-5' "$T/err") $(grep -c 'run its review again (mergeworthy:post step 3) and gate-pass it' "$T/err")"
BM_BAD_TARGET='{"type":"assistant","message":{"model":"claude-opus-5-5","content":[{"type":"tool_use","id":"d2","name":"mcp__t3-code__delegate_task","input":{"task":"x","target":"claude-sonnet-5-5"}}]}}'
check "a delegate request whose target is a string, not an object, is skipped: the badge naming the session's model passes" 0 "$(bmguard 'Claude Opus 5.5 (high effort)' "$BM_BAD_TARGET")"
BM_SNAPSHOT='{"type":"assistant","message":{"model":"claude-haiku-4-5-20251001","content":[{"type":"text","text":"Drafted."}]}}'
check "a badge naming the model whose dated snapshot the session ran passes" 0 "$(bmguard 'Claude Haiku 4.5 (high effort)' "$BM_SNAPSHOT")"
check "BLOCK: a badge naming a model of any Claude family that never ran, Mythos too" "2 1" "$(bmguard 'Claude Mythos 5.2 (high effort)' "$BM_RAN") $(grep -c 'names claude-mythos-5-2, which' "$T/err")"
check "an edit of a post from a draft whose badge names a model this session never ran passes: the edit keeps the post's credit" 0 "$(BMCMD='gh pr edit 41 --repo o/r --body-file' bmguard 'Claude Fable 5.2 (high effort)' "$BM_RAN")"
printf '%s\n' '{"type":"assistant","message":{"model":"claude-sonnet-5-5","content":[{"type":"text","text":"Drafted."}]}}' > "$T/bm-agent.jsonl"
check "a native subagent's post is checked against its own transcript: its Sonnet badge passes though its parent ran only Opus" 0 "$(BMAGENT="$T/bm-agent.jsonl" bmguard 'Claude Sonnet 5.5 (high effort)' "$BM_RAN")"
python3 -c 'import json,sys; json.dump({"body": sys.argv[2]}, open(sys.argv[1], "w"))' "$TD/r.json" "$(printf '<img src="https://github.com/claude.png" width="20" height="20" alt="Claude"> *Claude Fable 5.2 (high effort) wrote this.*\n\nAgreed, option A it is.')"
sha256sum "$TD/r.json" | cut -d' ' -f1 > "$TD/r.json.gate"; tcbind "$TD/r.json"; printf '%s\n' "$BM_RAN" > "$T/bm.jsonl"
python3 -c 'import json,sys; print(json.dumps({"tool_input":{"command":"gh api repos/o/r/issues/41/comments --input "+sys.argv[2]},"cwd":sys.argv[1],"transcript_path":sys.argv[3]}))' "$T" "$TD/r.json" "$T/bm.jsonl" > "$T/in.json"
check "BLOCK: a request file (--input) whose JSON body's badge names a model that never ran" "2 1" "$(python3 "$R/hooks/pre-bash-guard.py" < "$T/in.json" 2>"$T/err"; echo $?) $(grep -c 'names claude-fable-5-2, which' "$T/err")"
rm -f "$TD/r.json" "$TD/r.json.gate"
CT="$T/ct-repo"; git init -q -b main "$CT"; git -C "$CT" config user.name me; git -C "$CT" config user.email 42+me@users.noreply.github.com; echo x > "$CT/a"; git -C "$CT" add a
printf '%s\n' "$BM_AGY_SELF" > "$T/bm-agy.jsonl"
ctguard() { python3 -c 'import json,sys; print(json.dumps({"tool_input":{"command":sys.argv[2]},"cwd":sys.argv[1],"transcript_path":sys.argv[3]}))' "$CT" "$1" "$T/bm-agy.jsonl" | python3 "$R/hooks/pre-bash-guard.py" 2>"$T/err"; echo $?; }
check "BLOCK: git commit whose Co-Authored-By trailer names a Gemini model the session never ran (hallucinated Gemini 3.5 Pro); actual Gemini 4 Neon passes" "2 1 0" \
  "$(ctguard 'git commit -m "fix" --trailer "Co-Authored-By: Gemini 3.5 Pro (Antigravity) <noreply@google.com>"') $(grep -c 'names gemini-3.5-pro, which.*it ran gemini-4-neon-high' "$T/err") $(ctguard 'git commit -m "fix" --trailer "Co-Authored-By: Gemini 4 Neon (Antigravity) <noreply@google.com>"')"
check "a comment's --edit-last edit keeps the post's credit, while --create-if-none may create, so its badge is checked" "0 2 1" "$(BMCMD='gh issue comment 41 --repo o/r --edit-last --body-file' bmguard 'Claude Fable 5.2 (high effort)' "$BM_RAN") $(BMCMD='gh issue comment 41 --repo o/r --edit-last --create-if-none --body-file' bmguard 'Claude Fable 5.2 (high effort)' "$BM_RAN") $(grep -c 'names claude-fable-5-2, which' "$T/err")"
check "BLOCK: a badge naming a version only a longer id of the session's starts with (Claude Sonnet 5, the session ran claude-sonnet-5-5)" "2 1" "$(bmguard 'Claude Sonnet 5 (high effort)' '{"type":"assistant","message":{"model":"claude-sonnet-5-5","content":[{"type":"text","text":"Drafted."}]}}') $(grep -c 'names claude-sonnet-5, which' "$T/err")"
BM_OLD='{"type":"assistant","timestamp":"2026-11-16T13:09:31Z","message":{"model":"claude-fable-5-2","content":[{"type":"text","text":"Done."}]}}'
BM_NOW='{"type":"assistant","timestamp":"2026-11-21T10:00:00Z","message":{"model":"claude-opus-5-5","content":[{"type":"text","text":"Drafted."}]}}'
check "BLOCK: a badge naming a model the session last ran over a day before its latest line" "2 1" "$(bmguard 'Claude Fable 5.2 (high effort)' "$BM_OLD" "$BM_NOW") $(grep -c 'names claude-fable-5-2, which.*it ran claude-opus-5-5:' "$T/err")"
printf 'Agreed, option A it is.\n' > "$TD/r.md"; sha256sum "$TD/r.md" | cut -d' ' -f1 > "$TD/r.md.gate"; tcbind "$TD/r.md"
# the .posted marker: written once the post succeeded (PostToolUse), so a post another hook blocked, or that failed, can be retried
postreg() { # tool_response json: post-bash-register after `gh issue comment 41 ... --body-file $TD/r.md`
  python3 -c 'import json,sys; print(json.dumps({"tool_input":{"command":"gh issue comment 41 --repo o/r --body-file "+sys.argv[2]},"cwd":sys.argv[1],"tool_response":json.loads(sys.argv[3])}))' "$T" "$TD/r.md" "$1" \
    | python3 "$R/hooks/post-bash-register.py"; [ -f "$TD/r.md.posted" ] && echo marker || echo none; }
check "a post the guard let through but that never ran (blocked by another hook) leaves no marker" none "$([ -f "$TD/r.md.posted" ] && echo marker || echo none)"
check "a failed post leaves no marker" none "$(postreg '"Error: Exit code 1\ngh: Not Found (HTTP 404)"')"
check "an interrupted post leaves no marker" none "$(postreg '{"stdout":"","stderr":"","interrupted":true}')"
check "a successful post writes the marker" marker "$(postreg '{"stdout":"https://example.invalid/c","stderr":"","interrupted":false}')"
rm "$TD/r.md.posted"
pipereg() { # command stdout: post-bash-register on it, the draft's marker after it, then none again
  python3 -c 'import json,sys; print(json.dumps({"tool_input":{"command":sys.argv[2]},"cwd":sys.argv[1],"tool_response":{"stdout":sys.argv[3],"stderr":"","interrupted":False}}))' "$T" "$1" "$2" \
    | python3 "$R/hooks/post-bash-register.py" 2>/dev/null; [ -f "$TD/r.md.posted" ] && echo marker || echo none; rm -f "$TD/r.md.posted"; }
PC="gh issue comment 41 --repo o/r --body-file $TD/r.md"; PRP="gh pr create --repo o/r --draft --body-file $TD/r.md"
check "a piped post whose stdout holds no URL of it leaves no marker: gh's error, the pipe's stderr, another thread's URL" "none none none none" \
  "$(pipereg "$PRP | tail -1" 'aborted: you must first push the current branch to a remote') $(pipereg "$PC 2>&1 | tail -1" 'gh: Not Found (HTTP 404)') $(pipereg "$PC |& tail -1" 'gh: Not Found (HTTP 404)') $(pipereg "$PC | tail -1" 'https://github.com/o/r/issues/99')"
check "a piped post whose stdout holds its URL writes the marker: a PR, a comment, after 2>&1, a discussion comment" "marker marker marker marker" \
  "$(pipereg "$PRP | tail -1" 'https://github.com/o/r/pull/7') $(pipereg "$PC | tail -1" 'https://github.com/o/r/issues/41#issuecomment-1') $(pipereg "$PC 2>&1 | tail -1" 'https://github.com/o/r/issues/41#issuecomment-1') $(pipereg "discussion-post d/r#5 $TD/r.md | tail -1" 'https://github.com/d/r/discussions/5#discussioncomment-1')"
check "a piped discussion-post that printed no comment URL leaves no marker" none "$(pipereg "discussion-post d/r#5 $TD/r.md | tail -1" 'discussion-post: d/r#5 is no discussion')"
check "a post in a child shell or eval whose output is piped reads the same: no URL of it, no marker; its URL, the marker; unpiped, the marker" "none none marker marker marker" \
  "$(pipereg "bash -c '$PRP' | tail -1" 'aborted: you must first push the current branch to a remote') $(pipereg "eval '$PRP' | tail -1" 'aborted: you must first push the current branch to a remote') $(pipereg "bash -c '$PRP' | tail -1" 'https://github.com/o/r/pull/7') $(pipereg "eval '$PRP' | tail -1" 'https://github.com/o/r/pull/7') $(pipereg "bash -c '$PRP'" 'done')"
check "a post that isn't piped writes the marker whatever it printed: alone, in a list, or reading a pipe" "marker marker marker" \
  "$(pipereg "$PC" 'done') $(pipereg "$PC; echo y" 'done') $(pipereg "echo y | $PC" 'done')"
check "a post naming its draft by a variable the command set writes the marker too, as the guard reads that path" marker \
  "$(python3 -c 'import json,sys; print(json.dumps({"tool_input":{"command":sys.argv[2]},"cwd":sys.argv[1],"tool_response":{"stdout":"https://example.invalid/c"}}))' "$T" "F=$TD/r.md; gh issue comment 41 --repo o/r --body-file \"\$F\"" \
    | python3 "$R/hooks/post-bash-register.py"; [ -f "$TD/r.md.posted" ] && echo marker || echo none)"
python3 -c 'import json,sys; print(json.dumps({"tool_input":{"command":"gh issue comment 41 --repo o/r --body-file "+sys.argv[2]},"cwd":sys.argv[1]}))' "$T" "$TD/r.md" > "$T/in.json"
check "BLOCK: the same draft posted again as new" 2 "$(python3 "$R/hooks/pre-bash-guard.py" < "$T/in.json" 2>"$T/err"; echo $?)"
grep -c 'was already posted' "$T/err"
python3 -c 'import json,sys; print(json.dumps({"tool_input":{"command":"gh pr edit 41 --repo o/r --body-file "+sys.argv[2]},"cwd":sys.argv[1]}))' "$T" "$TD/r.md" > "$T/in.json"
check "an edit from a posted draft may repeat" 0 "$(python3 "$R/hooks/pre-bash-guard.py" < "$T/in.json" 2>/dev/null; echo $?)"
touch -d '+1 minute' "$TD/r.parent.md"
check "a parent saved after a record that holds the thread's latest comment passes" 0 "$(tcguard)"
rm "$TD/r.parent.md"
printf 'Tracking: x\n' > "$T/tdrafts/t.md"; sha256sum "$T/tdrafts/t.md" | cut -d' ' -f1 > "$T/tdrafts/t.md.gate"; echo "--kind tracker" > "$T/tdrafts/t.md.lint"
python3 -c 'import json,sys; print(json.dumps({"tool_input":{"command":"gh issue comment 41 --repo o/r --body-file "+sys.argv[2]},"cwd":sys.argv[1]}))' "$T" "$T/tdrafts/t.md" > "$T/in.json"
check "a tracker draft needs no thread-context.md" 0 "$(python3 "$R/hooks/pre-bash-guard.py" < "$T/in.json" 2>/dev/null; echo $?)"
printf 'Tracking: x\n' > "$T/tdrafts/u.md"; sha256sum "$T/tdrafts/u.md" | cut -d' ' -f1 > "$T/tdrafts/u.md.gate"
python3 -c 'import json,sys; print(json.dumps({"tool_input":{"command":"gh pr edit 41 --repo o/r --body-file "+sys.argv[2]},"cwd":sys.argv[1]}))' "$T" "$T/tdrafts/u.md" > "$T/in.json"
check "BLOCK: a PR body edit is covered too" 2 "$(python3 "$R/hooks/pre-bash-guard.py" < "$T/in.json" 2>/dev/null; echo $?)"

# a GitHub Discussion (nitedani/mergeworthy#98): thread-context reads it whole over GraphQL, gate-pass takes its record, discussion-post posts
# a gated draft to it as `gh issue comment --body-file` posts one (and edits one as a comment edit), and a raw GraphQL discussion mutation is blocked
DBADGE='<img src="https://github.com/claude.png" alt="Claude">'
cat > "$T/dfx.py" <<'EOF'
import json, sys
mode, at, badge = (sys.argv[1:] + ['', '', ''])[:3]
url = lambda i: f"https://example.invalid/d/r/discussions/5#discussioncomment-{i}"
post = lambda i, at, who, body, kind="User": {"databaseId": i, "createdAt": at, "url": url(i), "body": body, "author": {"login": who, "__typename": kind}}
def comment(i, at, who, body, replies=(), more=False):
    return {"id": f"DC_{i}", **post(i, at, who, body), "replies": {"pageInfo": {"hasNextPage": more}, "nodes": list(replies)}}
mine = [post(504, at, "nitedani", badge + "\nFirst."), post(505, at, "nitedani", badge + "\nSecond.")]
page = lambda nodes, more=False: {"data": {"repository": {"discussion": {"id": "D_5", "title": "How to X", "closed": False, "updatedAt": "2026-10-05T10:00:00Z",
    **post(500, "2026-10-05T08:00:00Z", "asker", "How do I X? As in https://github.com/orgs/dorg/discussions/6."),
    "comments": {"pageInfo": {"hasNextPage": more, "endCursor": "c1" if more else None}, "nodes": nodes}}}}}
old = lambda i, replies=(): comment(i, "2026-10-05T09:00:00Z", "maint", f"Old {i}.", replies)
if mode == 'many':  # 101 comments over two pages; the agent's two newest replies are on the first comment
    print(json.dumps(page([old(1, mine)] + [old(i) for i in range(2, 101)], True)) + json.dumps(page([old(101)])))
elif mode == 'replies':  # 101 replies on one comment, over two pages of 100 and 1; with a time, the agent wrote the last two
    replies = [post(1001 + k, f"2026-10-05T10:{k // 60:02d}:{k % 60:02d}Z", "asker", f"Reply {k}.") for k in range(101)]
    if at: replies[-2:] = [post(1100, at, "nitedani", badge + "\nFirst."), post(1101, at, "nitedani", badge + "\nSecond.")]
    print(json.dumps(page([comment(501, "2026-10-05T09:00:00Z", "maint", "Try Y.", replies[:100], True)])))
    node = lambda nodes, more: json.dumps({"data": {"node": {"replies": {"pageInfo": {"hasNextPage": more, "endCursor": "r1" if more else None}, "nodes": nodes}}}})
    open(sys.argv[4], 'w').write(node(replies[:100], True) + node(replies[100:], False))
else:
    first = comment(501, "2026-10-05T09:00:00Z", "maint", "Try Y.", [post(502, "2026-10-05T09:30:00Z", "asker", "Y fails for me."),
                                                                  post(503, "2026-10-05T09:45:00Z", "github-actions", "Stale?", "Bot")])
    print(json.dumps(page([first] + ([comment(504, at, "nitedani", badge + "\nFirst.", mine[1:])] if mode == 'turn' else []))))
EOF
dfx() { python3 "$T/dfx.py" "${1:-}" "${2:-}" "$DBADGE" > "$FX/graphql_d"; }  # [turn|many <agent comments' time> | replies]: discussion d/r#5 in the org dorg
dfx
printf '{"data":{"search":{"nodes":[{"number":5,"url":"https://github.com/orgs/dorg/discussions/50","repository":{"nameWithOwner":"d/x"}},{"number":5,"url":"https://github.com/orgs/dorg/discussions/5","repository":{"nameWithOwner":"d/r"}},{"number":6,"url":"https://github.com/orgs/dorg/discussions/6","repository":{"nameWithOwner":"d/r"}}]}}}' > "$FX/graphql"
printf '{"data":{"node":{"discussion":{"number":5,"repository":{"nameWithOwner":"d/r"}}},"updateDiscussionComment":{"comment":{"url":"https://example.invalid/d/r/discussions/5#discussioncomment-504"}}}}' > "$FX/graphql_DC_504"
printf '{"data":{"addDiscussionComment":{"comment":{"url":"https://example.invalid/d/r/discussions/5#discussioncomment-600"}}}}' > "$FX/graphql_D_5"
DD="$T/ddrafts/drafts/d-r-5"; mkdir -p "$DD"
dtc() { "$R/bin/thread-context" "$1" --out "$DD/thread-context.md" --depth "${2:-0}" >/dev/null 2>"$T/dtc.err"; echo "$? $(grep -c '^- root: d/r#5 ' "$DD/thread-context.md" 2>/dev/null) $(grep -c '^- latest-human-comment: id=502 at=2026-10-05T09:30:00Z' "$DD/thread-context.md" 2>/dev/null)"; }
check "thread-context on a discussion by its repo URL, its org URL and owner/repo#N: its root, and its latest human reply, not a bot's" "0 1 1 0 1 1 0 1 1" \
  "$(rm -f "$DD/thread-context.md"; dtc https://github.com/d/r/discussions/5) $(rm -f "$DD/thread-context.md"; dtc https://github.com/orgs/dorg/discussions/5) $(rm -f "$DD/thread-context.md"; dtc 'd/r#5')"
check "the discussion's replies are in the transcript, each naming the comment it answers" 1 "$(grep -c '^### 2026-10-05T09:30:00Z @asker, reply to https://example.invalid/d/r/discussions/5#discussioncomment-501$' "$DD/thread-context.md")"
check "an organization's discussion URL in the thread is followed as the thread it names" "0 1 1 1" "$(dtc 'd/r#5' 1) $(grep -c '^  - d/r#6 .*linked from d/r#5)$' "$DD/thread-context.md")"
check "--ref names a discussion URL's thread, an organization's too; one gh finds none at fails" "d/r#5 d/r#5 1" \
  "$("$R/bin/thread-context" --ref https://github.com/d/r/discussions/5) $("$R/bin/thread-context" --ref https://github.com/orgs/dorg/discussions/5) $("$R/bin/thread-context" --ref https://github.com/orgs/dorg/discussions/7 >/dev/null 2>&1; echo $?)"
check "BLOCK: --ref on an organization's discussion URL while GitHub rate-limits names the limit" "1 1 0" \
  "$(GH_STUB_403=1 "$R/bin/thread-context" --ref https://github.com/orgs/dorg/discussions/5 >/dev/null 2>"$T/ref.err"; echo $?) $(grep -c '^thread-context: cannot read https://github.com/orgs/dorg/discussions/5: `gh api graphql` failed: gh: API rate limit exceeded' "$T/ref.err") $(grep -c Traceback "$T/ref.err")"
check "a discussion's URL, an organization's too, is read while REST is rate-limited; owner/repo#N still asks REST first" "0 0 1" \
  "$(for r in https://github.com/d/r/discussions/5 https://github.com/orgs/dorg/discussions/5 'd/r#5'; do GH_STUB_403=repos/d/r/issues/5 "$R/bin/thread-context" --items "$r" >/dev/null 2>&1; printf '%s ' $?; done | sed 's/ $//')"
tc_fx repos_o_discussions_issues_41 '{"number":41,"id":1,"title":"In a repo named discussions","html_url":"https://example.invalid/o/discussions/issues/41","state":"open","updated_at":"2026-10-01T10:00:00Z","created_at":"2026-09-30T10:00:00Z","user":{"login":"maint"},"body":"Hi."}'
tc_fx repos_o_discussions_issues_41_comments_per_page_100 '[]'; tc_fx repos_o_discussions_issues_41_timeline_per_page_100 '[]'
check "an issue URL is read as an issue when its repo is named discussions or its query names a discussion" "0 0" \
  "$(for r in https://github.com/o/discussions/issues/41 'https://github.com/o/r/issues/41?next=/o/r/discussions/42'; do "$R/bin/thread-context" --items "$r" >/dev/null 2>&1; printf '%s ' $?; done | sed 's/ $//')"
python3 "$T/dfx.py" replies '' '' "$FX/graphql_DC_501" > "$FX/graphql_d"
"$R/bin/thread-context" 'd/r#5' --out "$T/d101.md" --depth 0 >/dev/null
check "a comment's 101 replies, over two pages, are all read: the first and the newest, in the record and in --items" "1 1 1 101" "$(grep -c '^https://example.invalid/d/r/discussions/5#discussioncomment-1001$' "$T/d101.md") $(grep -c '^https://example.invalid/d/r/discussions/5#discussioncomment-1101$' "$T/d101.md") $(grep -c '^- latest-human-comment: id=1101 ' "$T/d101.md") $("$R/bin/thread-context" --items 'd/r#5' | python3 -c 'import json,sys; print(sum(x["kind"] == "reply" for x in json.load(sys.stdin)))')"
dfx many 2026-10-05T11:00:00Z
"$R/bin/thread-context" 'd/r#5' --out "$T/d101.md" --depth 0 >/dev/null
check "a discussion's 101 comments are all read, from both pages" "1 1" "$(grep -c '^https://example.invalid/d/r/discussions/5#discussioncomment-1$' "$T/d101.md") $(grep -c '^https://example.invalid/d/r/discussions/5#discussioncomment-101$' "$T/d101.md")"
rm -f "$FX/graphql_DC_501"; dfx; dtc 'd/r#5' >/dev/null
printf 'Set Z first, and then Y works.\n' > "$DD/r.md"; echo CLEAN > "$DD/r.review.out"; rv "$DD/r.review.out"
export GATED_POSTS="$T/dgated.txt"
check "gate-pass takes a reply drafted beside the discussion's record" 0 "$(MERGEWORTHY_BADGE=off "$R/bin/gate-pass" "$DD/r.md" "$DD/r.review.out" --kind reply --parent none >"$T/dgp.out" 2>&1; echo $?)"
hk() { # hook command: the hook (pre-bash-guard or post-bash-register) on that command run in $T; its exit code, stderr in $T/err
  python3 -c 'import json,sys; print(json.dumps({"tool_input": {"command": sys.argv[2]}, "cwd": sys.argv[1], "tool_response": {"stdout": "{}"}}))' "$T" "$2" > "$T/in.json"
  python3 "$R/hooks/$1.py" < "$T/in.json" 2>"$T/err"; echo $?; }
echo nitedani > "$FX/user"
check "discussion-post of the gated draft passes, by owner/repo#N and by the org URL" "0 0" "$(hk pre-bash-guard "discussion-post d/r#5 $DD/r.md") $(hk pre-bash-guard "discussion-post https://github.com/orgs/dorg/discussions/5 $DD/r.md")"
printf 'Not reviewed.\n' > "$DD/u.md"
check "BLOCK: discussion-post of an ungated draft" "2 1" "$(hk pre-bash-guard "discussion-post d/r#5 $DD/u.md") $(grep -c "isn't the one $DD/u.md was gated with" "$T/err")"
cp "$DD/r.md" "$T/dr.md"; echo 'Also W.' >> "$DD/r.md"
check "BLOCK: discussion-post of a draft changed after its gate" "2 1" "$(hk pre-bash-guard "discussion-post d/r#5 $DD/r.md") $(grep -c 'changed after its gate' "$T/err")"
cp "$T/dr.md" "$DD/r.md"; cp "$DD/thread-context.md" "$T/dtc.md"; cp "$DD/r.md.gate" "$T/dgate"
other() { sed -i 's/^- root: d\/r#5/- root: d\/r#7/' "$DD/thread-context.md"; sed -i '/^tc /d' "$DD/r.md.gate"; tcbind "$DD/r.md"; }  # the gate bound to another thread's record
other
check "BLOCK: discussion-post of a draft gated beside another thread's record" "2 1" "$(hk pre-bash-guard "discussion-post d/r#5 $DD/r.md") $(grep -c 'is the context of d/r#7, not d/r#5' "$T/err")"
cp "$T/dtc.md" "$DD/thread-context.md"; cp "$T/dgate" "$DD/r.md.gate"
for b in First Second; do printf '%s\n%s.' "$DBADGE" "$b" | sha256sum | cut -d' ' -f1 >> "$GATED_POSTS"; done
dfx turn "$(date -u -d '-1 hour' +%Y-%m-%dT%H:%M:%SZ)"
check "BLOCK: a third comment in a row on the discussion" "2 1" "$(hk pre-bash-guard "discussion-post d/r#5 $DD/r.md") $(grep -c 'your last two comments on d/r#5 have no reply yet' "$T/err")"
dfx many "$(date -u -d '-1 hour' +%Y-%m-%dT%H:%M:%SZ)"
check "BLOCK: a third comment in a row, the two being replies on the first of 101 comments" "2 1" "$(hk pre-bash-guard "discussion-post d/r#5 $DD/r.md") $(grep -c 'your last two comments on d/r#5 have no reply yet' "$T/err")"
python3 "$T/dfx.py" replies "$(date -u -d '-1 hour' +%Y-%m-%dT%H:%M:%SZ)" "$DBADGE" "$FX/graphql_DC_501" > "$FX/graphql_d"
check "BLOCK: a third comment in a row, the two being a comment's 100th and 101st replies, on its second page" "2 1" "$(hk pre-bash-guard "discussion-post d/r#5 $DD/r.md") $(grep -c 'your last two comments on d/r#5 have no reply yet' "$T/err")"
rm -f "$FX/graphql_DC_501"
dfx
echo '--kind proposal' > "$DD/r.md.lint"; rm -f "$HOME/.claude/proposal-rounds.txt"
check "post-bash-register after discussion-post: it says the reply joined no watcher, marks the draft posted and counts a proposal" "2 1 1 1" \
  "$(hk post-bash-register "discussion-post d/r#5 $DD/r.md") $(grep -c 'GitHub Discussion joined no watcher' "$T/err") $(ls "$DD/r.md.posted" | wc -l) $(grep -c '^d/r#5 ' "$HOME/.claude/proposal-rounds.txt")"
rm -f "$HOME/.claude/proposal-rounds.txt"; echo '--kind reply --parent none' > "$DD/r.md.lint"
check "BLOCK: the posted draft posted to the discussion again" "2 1" "$(hk pre-bash-guard "discussion-post d/r#5 $DD/r.md") $(grep -c 'was already posted' "$T/err")"
dfx turn "$(date -u -d '-1 hour' +%Y-%m-%dT%H:%M:%SZ)"
check "discussion-post --edit from the posted draft passes, after two of the agent's comments too, and post-bash-register says nothing of a watcher" "0 0 0" \
  "$(hk pre-bash-guard "discussion-post --edit DC_504 $DD/r.md") $(hk post-bash-register "discussion-post --edit DC_504 $DD/r.md") $(grep -c 'joined no watcher' "$T/err")"
for i in 1 2 3; do echo "d/r#5 $(date -d '-2 hour' +%s)" >> "$HOME/.claude/proposal-rounds.txt"; done; for x in '' .gate; do cp "$DD/r.md$x" "$DD/w.md$x"; done; echo '--kind wip' > "$DD/w.md.lint"
check "three rounds and no map: a WIP edit of a discussion comment passes pre-bash-guard and post-bash-register, and counts no round" "0 0 3" \
  "$(hk pre-bash-guard "discussion-post --edit DC_504 $DD/w.md") $(hk post-bash-register "discussion-post --edit DC_504 $DD/w.md") $(grep -c '^d/r#5 ' "$HOME/.claude/proposal-rounds.txt")"
rm -f "$HOME/.claude/proposal-rounds.txt"
other
check "BLOCK: an edit from a draft gated beside another thread's record" "2 1" "$(hk pre-bash-guard "discussion-post --edit DC_504 $DD/r.md") $(grep -c 'is the context of d/r#7, not d/r#5' "$T/err")"
cp "$T/dtc.md" "$DD/thread-context.md"; cp "$T/dgate" "$DD/r.md.gate"; echo 'Also W.' >> "$DD/r.md"
check "BLOCK: an edit from a draft changed after its gate" "2 1" "$(hk pre-bash-guard "discussion-post --edit DC_504 $DD/r.md") $(grep -c 'changed after its gate' "$T/err")"
cp "$T/dr.md" "$DD/r.md"; dfx
check "discussion-post sends the draft file as the comment's body: a new comment to the discussion's id, an edit to the comment's" "0 0 1 1" \
  "$(GH_STUB_ARGS="$T/dargs" "$R/bin/discussion-post" d/r#5 "$DD/r.md" >/dev/null; echo $?) $(GH_STUB_ARGS="$T/dargs" "$R/bin/discussion-post" --edit DC_504 "$DD/r.md" >/dev/null; echo $?) $(grep -c "addDiscussionComment(input: {discussionId: \$id, body: \$body}).* -f id=D_5 -F body=@$DD/r.md$" "$T/dargs") $(grep -c "updateDiscussionComment(input: {commentId: \$id, body: \$body}).* -f id=DC_504 -F body=@$DD/r.md$" "$T/dargs")"
# a GraphQL call naming a discussion mutation, in any form gh takes, is blocked: discussion-post is the checked way
printf 'mutation($id: ID!, $body: String!) { addDiscussionComment(input: {discussionId: $id, body: $body}) { comment { url } } }' > "$T/dq.graphql"
printf '{"query": "mutation { updateDiscussionComment(input: {commentId: \\"DC_504\\", body: \\"x\\"}) { comment { url } } }"}' > "$T/dq.json"
check "BLOCK: a raw discussion mutation: inline, a batch aliasing both, the query from a relative file, --input, a query file it can't read; each but the last pointing at discussion-post" "2 2 2 2 2 1 4" \
  "$(hk pre-bash-guard "gh api graphql -f 'query=mutation(\$id: ID!, \$body: String!) { addDiscussionComment(input: {discussionId: \$id, body: \$body}) { comment { url } } }' -f id=D_5 -F body=@$DD/r.md") \
$(hk pre-bash-guard "gh api graphql -f 'query=mutation(\$b: String!) { e: updateDiscussionComment(input: {commentId: \"DC_504\", body: \$b}) { comment { url } } a: addDiscussionComment(input: {discussionId: \"D_5\", body: \$b}) { comment { url } } }' -F b=@$DD/r.md") \
$(hk pre-bash-guard "gh api graphql -F query=@dq.graphql -f id=D_5 -F body=@$DD/r.md") $(hk pre-bash-guard "gh api graphql --input dq.json") \
$(hk pre-bash-guard "gh api graphql -F query=@missing.graphql -F body=@$DD/r.md") $(grep -c "can't read a file" "$T/err") \
$(for q in "-f 'query=mutation { addDiscussionComment(input: {discussionId: \"D_5\", body: \"x\"}) { comment { url } } }'" "-F query=@dq.graphql -F body=@$DD/r.md" "--input dq.json" "-f 'query=mutation(\$b: String!) { a: addDiscussionComment(input: {discussionId: \"D_5\", body: \$b}) { comment { url } } }' -F b=@$DD/r.md"; do hk pre-bash-guard "gh api graphql $q" >/dev/null; grep -q 'discussion-post <discussion URL' "$T/err" && echo y; done | wc -l)"
printf '{"query":"mutation { \\u0061ddDiscussionComment(input: {discussionId: \\"D_5\\", body: \\"x\\"}) { comment { url } } }"}' > "$T/du.json"
check "BLOCK: a raw discussion mutation after a reaction and a GraphQL comment, at /graphql, at the full URL, at a GHES host, and \\u-escaped in --input" "2 2 2 2 2 5" \
  "$(hk pre-bash-guard "gh api graphql -f 'query=mutation {
  r: addReaction(input: {subjectId: \"D_5\", content: THUMBS_UP}) { clientMutationId }
  c: addDiscussionComment( # the reply
    input: {discussionId: \"D_5\", body: \"x\"}) { comment { url } }
}'") $(hk pre-bash-guard "gh api /graphql --input $T/dq.json") $(hk pre-bash-guard "gh api https://api.github.com/graphql --input $T/dq.json") \
$(hk pre-bash-guard "gh api https://ghe.example.invalid/api/graphql --input $T/dq.json") $(hk pre-bash-guard "gh api graphql --input $T/du.json") \
$(for c in "gh api graphql -f 'query=mutation { c: addDiscussionComment( # x
input: {discussionId: \"D_5\", body: \"x\"}) { comment { url } } }'" "gh api /graphql --input $T/dq.json" "gh api https://api.github.com/graphql --input $T/dq.json" "gh api https://ghe.example.invalid/api/graphql --input $T/dq.json" "gh api graphql --input $T/du.json"; do hk pre-bash-guard "$c" >/dev/null; grep -q 'discussion-post <discussion URL' "$T/err" && echo y; done | wc -l)"
check "a reaction alone still passes" 0 "$(hk pre-bash-guard "gh api graphql -f 'query=mutation { addReaction(input: {subjectId: \"D_5\", content: THUMBS_UP}) { clientMutationId } }'")"
# discussion-post run through its interpreter is the same command
check "BLOCK: discussion-post of an ungated draft through python3, env python3, python3 -u; an ungated edit through python3" "2 2 2 2" \
  "$(hk pre-bash-guard "python3 $R/bin/discussion-post d/r#5 $DD/u.md") $(hk pre-bash-guard "env python3 $R/bin/discussion-post d/r#5 $DD/u.md") $(hk pre-bash-guard "python3 -u $R/bin/discussion-post d/r#5 $DD/u.md") $(hk pre-bash-guard "python3 $R/bin/discussion-post --edit DC_504 $DD/u.md")"
rm -f "$DD/r.md.posted"
check "post-bash-register after discussion-post through python3: the no-watcher notice and the .posted marker" "2 1 1" "$(hk post-bash-register "python3 $R/bin/discussion-post d/r#5 $DD/r.md") $(grep -c 'GitHub Discussion joined no watcher' "$T/err") $(ls "$DD/r.md.posted" | wc -l)"
rm -f "$FX/graphql" "$FX/graphql_d" "$FX/graphql_DC_504" "$FX/graphql_D_5" "$FX/user"; unset GATED_POSTS

# gate-pass wants the same file beside a reply draft
GD="$T/gdrafts/drafts/x"; mkdir -p "$GD"; printf 'Agreed, option A it is.\n' > "$GD/r.md"; echo CLEAN > "$GD/r.review.out"
gp0() { MERGEWORTHY_BADGE=off GATED_POSTS="$T/gp.txt" "$R/bin/gate-pass" "$GD/r.md" "$GD/r.review.out" ${GPL:+--ledger "$GPL"} --kind reply --parent none >"$T/gp.out" 2>&1; echo $?; }
gp() { rv "$GD/r.review.out"; [ -z "${GPL:-}" ] || touch -c "$GPL"; gp0; }  # a ledger is written after the verdict it closes
check "BLOCK: gate-pass on a reply without thread-context.md" 1 "$(gp)"
grep -c 'no thread-context.md' "$T/gp.out"
cp "$TD/thread-context.md" "$GD/thread-context.md"; touch -d 2026-10-01T00:00:00Z "$GD/r.md"
check "BLOCK: gate-pass with a thread-context.md holding a human comment newer than the review" "1 1" "$(RT=2026-10-01T12:00:00Z gp) $(grep -c 'newer than the review' "$T/gp.out")"
check "BLOCK: the same once its review output is touched: the review's launch counts, not the output's time" "1 1" "$(touch "$GD/r.review.out"; gp0) $(grep -c 'newer than the review' "$T/gp.out")"
check "gate-pass passes a draft saved before a human comment the review's record holds (a PR body gated before the thread's comments)" 0 "$(gp)"
touch -d 2026-10-03T00:00:00Z "$GD/r.md"
check "gate-pass passes with a thread-context.md made after the draft whose comments all predate it" 0 "$(gp)"
touch -d '+1 minute' "$GD/r.md"
check "gate-pass passes with thread-context.md beside the draft, written before it" 0 "$(gp)"
touch -d '+5 minutes' "$GD/r.parent.md"
check "gate-pass passes with the parent saved after a current thread-context.md" 0 "$(gp)"
cp "$GD/thread-context.md" "$T/gd-tc.md"; cp "$TC" "$GD/thread-context.md"; touch -d '+30 seconds' "$GD/r.md"; touch -d '+5 minutes' "$GD/r.parent.md"
check "BLOCK: gate-pass with the parent saved after a record the thread has outgrown" "1 1" "$(gp) $(grep -c 'records the latest comment' "$T/gp.out")"
mv "$T/gd-tc.md" "$GD/thread-context.md"; rm "$GD/r.parent.md"; touch -d '+1 minute' "$GD/r.md"
check "gate-pass records the thread context in the gate" 1 "$(grep -c '^tc ' "$GD/r.md.gate")"
printf 'R2.1 should: the second sentence reads twice\n' > "$GD/r.review.out"; printf 'R2.1 should listed: the report to the user\n' > "$T/gl.md"; printf 'R2.1 blocker listed: the report to the user\n' > "$T/gb.md"
check "gate-pass: a round-2 review that isn't CLEAN passes with its ledger closing it; BLOCK without one, or with a blocker left open" "1 0 1 1" "$(gp) $(GPL="$T/gl.md" gp) $(GPL="$T/gb.md" gp) $(grep -c 'open blocker' "$T/gp.out")"
printf 'Round: 3\nR2.1 blocker fixed in r3\n' > "$T/g3.md"; printf 'R2.1 blocker fixed in r3\n' > "$T/g3x.md"
check "gate-pass: a post's blocker fixed in r3, the round that confirmed it, closes; BLOCK it before round 3 completed" "0 1 1" "$(GPL="$T/g3.md" gp) $(GPL="$T/g3x.md" gp) $(grep -c 'open blocker' "$T/gp.out")"
gf() { printf 'Round: 2\nR1.1 should fixed in r2\n%s\n' "$1" > "$T/gf.md"; GPL="$T/gf.md" gp; }
check "BLOCK: gate-pass with a ledger row whose id isn't R<round>.<n>, naming the id form, with a colon after its label too; a row with no outcome is open; prose, a numbered note and a heading, in a list or quote too, are no row" "1 1 1 1 1 1 0 0 0 0 0" \
  "$(gf 'F2.1 blocker listed: still open') $(grep -c 'F2.1 blocker listed: still open  <- its id is not R<round>.<n>' "$T/gp.out") $(gf 'F2.1 blocker: still open') $(grep -c 'F2.1 blocker: still open  <- its id is not' "$T/gp.out") $(gf 'R2.1 blocker') $(grep -c 'R2.1 blocker  <- an open blocker' "$T/gp.out") $(gf '# Should this wait?') $(gf '> # Should this wait?') $(gf '- # Should this wait?') $(gf 'This should stay as written.') $(gf '1. Should we keep this?')"
echo CLEAN > "$GD/r.review.out"
printf 'The test checks that "I'"'"'ll switch it once X is released" passes.\n' > "$GD/r.md"; touch -d '+2 minutes' "$GD/r.md"
# the verdict counts for the text its reviewer was handed, whatever the files' times say (#200)
TT="$T/gt/drafts/x"; mkdir -p "$TT"; printf 'The watcher stops when two sessions share one folder\n' > "$TT/b.md"; echo CLEAN > "$TT/b.review.out"
tg() { MERGEWORTHY_BADGE=off GATED_POSTS="$T/gp.txt" "$R/bin/gate-pass" "$TT/b.md" "$TT/b.review.out" --kind title >"$T/tg.out" 2>&1; echo $?; }
check "BLOCK: a verdict with no recorded launch, naming the review launch" "1 1" "$(tg) $(grep -c 'no recorded review launch' "$T/tg.out")"
check "BLOCK: a verdict in drafts/ not named after its draft, naming the rename" "1 1" "$(echo CLEAN > "$TT/review.out"; MERGEWORTHY_BADGE=off GATED_POSTS="$T/gp.txt" "$R/bin/gate-pass" "$TT/b.md" "$TT/review.out" --kind title >"$T/tg.out" 2>&1; echo $?) $(grep -c 'name it <name>.review.out' "$T/tg.out")"
rv "$TT/b.review.out"; cp "$TT/b.md" "$T/tg.md"; echo extra >> "$TT/b.md"; cp "$T/tg.md" "$TT/b.md"; touch -d '+1 minute' "$TT/b.md"
check "a draft restored to the text its reviewer was handed passes, though saved after the verdict (#200)" 0 "$(tg)"
printf 'The watcher stops when three sessions share one folder\n' > "$TT/b.md"; touch -d '+2 minutes' "$TT/b.review.out"
check "BLOCK: a draft edited after its review's launch, its output touched since" "1 1" "$(tg) $(grep -c 'changed after its review' "$T/tg.out")"
check "BLOCK: a review launched again over an earlier CLEAN, until its own verdict lands" "2 0" "$(rv "$TT/b.review.out"; rl "$TT/b.review.out"; tg) $(echo CLEAN > "$TT/b.review.out"; tg)"
check "a quoted \"I'll\" is someone else's words, not a promise" 0 "$(gp)"
printf 'The lint says:\n\n```\nsay what is being done ('"'"'I'"'"'ll merge …'"'"')\n```\n' > "$GD/r.md"; touch -d '+150 seconds' "$GD/r.md"
check "an \"I'll\" inside a fenced code block is a tool's output, not a promise" 0 "$(gp)"
printf 'The build fails:\n\n```\n3 foo();\n  ~~~\n```\n\nI'"'"'ll fix it in a follow-up PR.\n' > "$GD/r.md"; touch -d '+160 seconds' "$GD/r.md"
check "BLOCK: a promise after a code block whose output holds a fence-like line (tsc's ~~~ underline)" "1 1" "$(gp) $(grep -c 'promises work' "$T/gp.out")"
printf 'The benchmark ran client and server in separate processes on loopback.\n' > "$GD/r.md"; touch -d '+161 seconds' "$GD/r.md"
check "a draft about separate processes passes gate-pass" 0 "$(gp)"
printf 'The fix goes in a follow-up PR.\n' > "$GD/r.md"
check "BLOCK: a follow-up PR needs a PROMISED line" "1 1" "$(gp) $(grep -c 'promises work' "$T/gp.out")"
printf 'The fixes go in separate PRs.\n' > "$GD/r.md"
check "BLOCK: separate PRs need a PROMISED line" "1 1" "$(gp) $(grep -c 'promises work' "$T/gp.out")"
printf 'I’ll open a PR for the benchmark.\n' > "$GD/r.md"
check "BLOCK: the draft's own ‘I’ll’ needs a PROMISED line" "1 1" "$(gp) $(grep -c 'promises work' "$T/gp.out")"
printf 'Reply `merge` and I’ll squash-merge it.\n' > "$GD/r.md"
check "a squash-merge offer with a curly apostrophe passes gate-pass" 0 "$(gp)"
printf -- '- Run it:\n- ```bash\n  # I'"'"'ll open a PR for it\n  ```\n' > "$GD/r.md"; touch -d '+162 seconds' "$GD/r.md"
check "an \"I'll\" inside a code block opened on a list line is not a promise" 0 "$(gp)"
printf -- '- ```bash\n\t# I'"'"'ll open a PR for it\n\t```\n' > "$GD/r.md"; touch -d '+163 seconds' "$GD/r.md"
check "an \"I'll\" in a list item's code block indented with tabs is not a promise" 0 "$(gp)"
printf 'The fix:\n\n    # I'"'"'ll open a PR for it\n\nDone.\n' > "$GD/r.md"; touch -d '+164 seconds' "$GD/r.md"
check "an \"I'll\" in an indented code block is not a promise" 0 "$(gp)"
printf -- '10. ```bash\n    echo hello\n    ```\n\nI'"'"'ll open a PR for it.\n' > "$GD/r.md"; touch -d '+165 seconds' "$GD/r.md"
check "BLOCK: a promise after a code block opened on a list line, closed at the item's content column" "1 1" "$(gp) $(grep -c 'promises work' "$T/gp.out")"
printf -- '- ```bash\n  make\n\nI'"'"'ll open a PR for it.\n' > "$GD/r.md"; touch -d '+166 seconds' "$GD/r.md"
check "BLOCK: a promise after a list item whose code block is never closed: the block ends with the item" "1 1" "$(gp) $(grep -c 'promises work' "$T/gp.out")"
printf -- '- Run it:\n  ```bash\n  make\n\nI'"'"'ll open a PR for it.\n' > "$GD/r.md"; touch -d '+167 seconds' "$GD/r.md"
check "BLOCK: a promise after a list item whose code block opens on a continuation line and is never closed" "1 1" "$(gp) $(grep -c 'promises work' "$T/gp.out")"
printf 'The lint says:\n\n~~~\nI'"'"'ll merge it once green\n~~~\n' > "$GD/r.md"; touch -d '+170 seconds' "$GD/r.md"
check "an \"I'll\" inside a ~~~ code block is not a promise either" 0 "$(gp)"
printf "I'll open a PR for it.\n" > "$GD/r.md"; touch -d '+3 minutes' "$GD/r.md"
check "BLOCK: the draft's own \"I'll\" needs a PROMISED line" "1 1" "$(gp) $(grep -c 'promises work' "$T/gp.out")"
WP="$T/wp"; mkdir -p "$WP"; echo sess1 > "$WP/session"; echo "$WP" >> "$HOME/.claude/gh-watch-dirs.txt"; echo "PROMISED o/r#1: a PR (r.md)" > "$WP/proposals-open.md"
check "a PROMISED line in the session's watch dir counts, wherever the draft lives" 0 "$(CLAUDE_CODE_SESSION_ID=sess1 gp)"

# ---------- a status post (post step 3): post-lint checks it in place of a review, and gate-pass takes `none` for it alone ----------
FUT=$(date -u -d '+1 day' +%Y-%m-%dT%H:%MZ); PAST=$(date -u -d '-1 hour' +%Y-%m-%dT%H:%MZ)
# sl <finding> <draft> [badge]: the lines naming <finding>; with '' post-lint's exit code, so a crash isn't a pass
sl() { printf '%s\n' "$2" > "$T/st.md"; local out rc; out=$(MERGEWORTHY_BADGE="${3:-off}" python3 "$R/bin/post-lint" "$T/st.md" --kind status --parent none 2>/dev/null); rc=$?; [ -n "$1" ] || { echo "$rc"; return; }; printf '%s\n' "$out" | grep -c "$1"; }
check "status: what is being done and by when, in UTC, passes" 0 "$(sl '' "@brillout On it: I'm rating everything this PR adds or changes against your refactor skill, with one commit per refactor. The table of old ⇒ new ratings comes by $FUT.")"
check "status: a time of day (UTC, or with a date beside it), one that passed, a lowercase ISO one (stop-lint can't parse it), a relative one (hedged too), and none at all are findings" "1 1 1 1 1 1 1 1" "$(sl 'time of day' 'The table comes by 16:00.') $(sl 'time of day' "I'll merge it by 23:30 UTC on October 27th.") $(sl 'has passed' "The table comes by $PAST.") $(sl 'say by when' "The table comes by ${PAST,,}.") $(sl 'relative time' "The table comes tomorrow, the rest by $FUT.") $(sl 'relative time' "The table comes by $FUT (in about an hour).") $(sl 'relative time' "The rest comes in a few days, the table by $FUT.") $(sl 'say by when' 'On it.')"
check "status: a date, a month or a number in the prose is no time: those pass" "0 0 0" "$(sl '' "I'm reviewing the May release, the JUnit 5 suite and 3 decisions. The report comes by $FUT.") $(sl '' "I'll mark 2 items done before $FUT.") $(sl '' "I'm checking the 2026-10-27 run. The report comes by $FUT.")"
check "status: a sha, a count, a result word, a reason (because, \", since\", now that, not the time \"since\"), a table and a question each need the review" "1 1 1 1 1 1 0 1 1" "$(sl 'is a claim' "Fixed in abc1234, the rest by $FUT.") $(sl 'is a claim' "12 tests to go, done by $FUT.") $(sl 'is a claim' "It passes now, the docs come by $FUT.") $(sl 'is a claim' "I'm switching to the new parser because the old one is slow. The report comes by $FUT.") $(sl 'is a claim' "I'm rerunning the suite, since the cache was the cause. The report comes by $FUT.") $(sl 'is a claim' "I'm rerunning the suite now that the patch is in. The report comes by $FUT.") $(sl '' "I'm reading what changed since the last pass. The report comes by $FUT.") $(sl 'is a claim' "$(printf '| a | b |\n|---|---|\n| 1 | 2 |\n\nBy %s.' "$FUT")") $(sl 'question or a decision' "Should it cover X? I recommend yes, by $FUT.")"
check "status: a fenced code block, with backticks or tildes, needs the review" "1 1" "$(sl 'code block' "$(printf 'I am rerunning the suite.\n\n```\nok\n```\n\nThe report comes by %s.' "$FUT")") $(sl 'code block' "$(printf 'I am rerunning the suite.\n\n~~~\nok\n~~~\n\nThe report comes by %s.' "$FUT")")"
check "status: each sentence says what is being done or by when; any other needs the review" "1 1 0" "$(sl 'says neither' "The docs are updated. The report comes by $FUT.") $(sl 'says neither' "I checked it and the cache was the cause. The report comes by $FUT.") $(sl '' "Next, I'll rebase onto main. Then I'm rerunning the gates, and the report comes by $FUT.")"
check "status: 'I'm seeing …' or 'I'm getting …' reports a result: it needs the review" "1 1 1 0" "$(sl 'says neither' "I'm seeing the expected output. The report comes by $FUT.") $(sl 'says neither' "We are still getting the correct output. The report comes by $FUT.") $(sl 'says neither' "I'm seeing matching output. The report comes by $FUT.") $(sl '' "I'm still reviewing the patch. The report comes by $FUT.")"
check "status: a list of actions and their deadline passes, an item that is neither does not" "0 0 1" "$(sl '' "$(printf -- "- I'm reviewing the patch.\n- I'll send the report by %s." "$FUT")") $(sl '' "$(printf -- "1. I'm reviewing the patch\n2. I'll send the report by %s" "$FUT")") $(sl 'says neither' "$(printf -- "- I'm reviewing the patch\n- The docs are updated\n- I'll send the report by %s" "$FUT")")"
check "status: a time not after by or before (stop-lint's form), a link to code, a GENUINE-FORK line and over 100 words are findings" "1 1 1 1" "$(sl 'say by when' "The table comes at $FUT.") $(sl 'is a claim' "See https://github.com/o/r/commit/abc, the rest by $FUT.") $(sl 'question or a decision' "$(printf 'The rest by %s.\nGENUINE-FORK: a or b; I recommend a' "$FUT")") $(sl '> 100' "$(printf 'word %.0s' $(seq 101)) by $FUT.")"
check "status: a badge naming a reviewer is a finding" 1 "$(sl 'names only the writer' "$(printf '<img src="https://github.com/claude.png" width="20" height="20" alt="Claude"> *Opus 5.5 (low effort) wrote this; Opus 5.5 (low effort) reviewed it.*\nThe table comes by %s.' "$FUT")" on)"
GS="$T/sdrafts/x"; mkdir -p "$GS"; cp "$TD/thread-context.md" "$GS/"; printf 'The table of old ⇒ new ratings comes by %s.\n' "$FUT" > "$GS/s.md"; touch -d '+1 minute' "$GS/s.md"
sg() { MERGEWORTHY_BADGE=off GATED_POSTS="$T/gp.txt" "$R/bin/gate-pass" "$GS/s.md" none --kind "$1" --parent none >"$T/gp.out" 2>&1; echo $?; }
check "BLOCK: gate-pass without a review for anything but a status post" "1 1" "$(sg reply) $(grep -c 'only a status post' "$T/gp.out")"
check "BLOCK: a status post needs its PROMISED line" "1 1" "$(sg status) $(grep -c 'promises work' "$T/gp.out")"
printf 'The rebase lands by %s, and then I'"'"'ll merge.\n' "$FUT" > "$GS/s.md"; touch -d '+2 minutes' "$GS/s.md"
check "BLOCK: a status post needs its PROMISED line even when it says it will merge" "1 1" "$(sg status) $(grep -c 'promises work' "$T/gp.out")"
printf 'The table of old ⇒ new ratings comes by %s.\n' "$FUT" > "$GS/s.md"; touch -d '+3 minutes' "$GS/s.md"
echo "PROMISED o/r#1: the ratings table (s.md)" > "$T/sdrafts/proposals-open.md"
check "gate-pass gates a status post with no review once its PROMISED line is there" "0 yes" "$(sg status) $([ "$(sha256sum "$GS/s.md" | cut -d' ' -f1)" = "$(head -1 "$GS/s.md.gate")" ] && echo yes)"

# ---------- post-bash-register: only a real gh post registers, and only the thread it posted to ----------
sleep 600 & SPID=$!
WD="$T/reg"; mkdir -p "$WD"; echo "$SPID" > "$WD/gh-watch.pid"; echo sess-r > "$WD/session"
echo "$WD" > "$HOME/.claude/gh-watch-dirs.txt"
U5='https://github.com/o/r/issues/5#issuecomment-1'
register() { # command stdout -> the watch dir's threads.txt, space-joined
  rm -f "$WD/threads.txt"
  python3 -c 'import json,sys; print(json.dumps({"session_id":"sess-r","tool_input":{"command":sys.argv[1]},"tool_response":{"stdout":sys.argv[2]}}))' "$1" "$2" \
    | python3 "$R/hooks/post-bash-register.py"
  [ -f "$WD/threads.txt" ] && paste -sd' ' "$WD/threads.txt" || echo none
}
printf 'The posted body, with ![shot](https://user-images.example/1.png)' > "$FX/repos_o_r_issues_comments_77"
register "gh issue comment 5 --repo o/r --body-file /x/d.md --attach /x/1.png" 'https://github.com/o/r/issues/5#issuecomment-77' >/dev/null
want=$(python3 -c 'import hashlib,sys; print(hashlib.sha256(open(sys.argv[1]).read().strip().encode()).hexdigest())' "$FX/repos_o_r_issues_comments_77")
check "the body actually posted (after --attach) is registered as the agent's" 1 "$(grep -c "$want" "$HOME/.claude/gated-posts.txt")"
check "printf that mentions a comment command, URL in output" none \
  "$(register "printf '%s' 'gh issue comment 5 --repo o/r' > in.json; python3 hook.py < in.json" "$U5")"
check "grep for a comment command, URL in output" none \
  "$(register "grep -rn 'gh issue comment 5 --repo o/r' ." "x.md: $U5")"
check "real gh issue comment" "o/r 5" \
  "$(register "gh issue comment 5 --repo o/r --body-file x" "$U5")"
check "real gh issue comment, another thread's URL also printed" "o/r 5" \
  "$(register "gh issue comment 5 --repo o/r --body-file x && cat log" "$U5 https://github.com/o/r/issues/6 https://github.com/p/q/pull/5")"
check "real gh pr create, number not named" "o/r 7" \
  "$(register "gh pr create --repo o/r --fill" "https://github.com/o/r/pull/7")"
check "gh api POST comment" "o/r 5" \
  "$(register "gh api repos/o/r/issues/5/comments -F body=@x.md" "{\"html_url\": \"$U5\"}")"
check "gh api read (-X GET with fields)" none \
  "$(register "gh api -X GET repos/o/r/issues -f state=open" "$U5")"
check "gh --help on a comment command" none \
  "$(register "gh issue comment 5 --repo o/r --help" "$U5")"
# Two live dirs cover o/r: an older one whose session is gone, then the posting session's (gh-watch-start recorded it)
D1="$T/reg-old"; D2="$T/reg-own"; mkdir -p "$D1" "$D2"
for d in "$D1" "$D2"; do echo "$SPID" > "$d/gh-watch.pid"; echo o/r > "$d/repos.txt"; done
echo sess-2 > "$D2/session"; printf '%s\n' "$D1" "$D2" > "$HOME/.claude/gh-watch-dirs.txt"
python3 -c 'import json; print(json.dumps({"session_id":"sess-2","tool_input":{"command":"gh pr create --repo o/r --fill"},"tool_response":{"stdout":"https://github.com/o/r/pull/8"}}))' \
  | python3 "$R/hooks/post-bash-register.py"
check "a new PR joins the posting session's dir, not an older dir covering the repo" "o/r 8|none" \
  "$(cat "$D2/threads.txt" 2>/dev/null)|$(cat "$D1/threads.txt" 2>/dev/null || echo none)"
check "the thread replaces that dir's bare repo line" "|o/r" "$(cat "$D2/repos.txt")|$(cat "$D1/repos.txt")"
# a dir a steward pass read today (its passed file names the session) has no daemon to wake anyone: the session's live dir gets the thread
D3="$T/reg-pass"; D4="$T/reg-live"; mkdir -p "$D3" "$D4"; echo o/r > "$D3/repos.txt"; echo 'o/r 5' > "$D3/threads.txt"; echo sess-3 > "$D3/passed"
echo "$SPID" > "$D4/gh-watch.pid"; echo sess-3 > "$D4/session"; printf '%s\n' "$D3" "$D4" > "$HOME/.claude/gh-watch-dirs.txt"
preg() { python3 -c 'import json,sys; print(json.dumps({"session_id":"sess-3","tool_input":{"command":sys.argv[1]},"tool_response":{"stdout":sys.argv[2]}}))' "$1" "$2" \
  | python3 "$R/hooks/post-bash-register.py"; cat "$D4/threads.txt" 2>/dev/null || echo none; rm -f "$D4/threads.txt"; }
check "a new PR, and a comment on a thread only the passed dir lists, join the session's live dir, not the dir its steward pass read" "o/r 9|o/r 5|o/r 5" \
  "$(preg 'gh pr create --repo o/r --fill' https://github.com/o/r/pull/9)|$(preg 'gh issue comment 5 --repo o/r --body-file x' https://github.com/o/r/issues/5#issuecomment-1)|$(cat "$D3/threads.txt")"
# the steward's live dir may list a new mergeworthy issue first: it wakes no one on its closing, so the opener's dir still gets it
SL="$T/reg-steward"; mkdir -p "$SL" "$HOME/.mergeworthy"; echo "$SPID" > "$SL/gh-watch.pid"; echo 'nitedani/mergeworthy 12' > "$SL/threads.txt"; echo "$SL tid" > "$HOME/.mergeworthy/steward"
printf '%s\n' "$SL" "$D4" > "$HOME/.claude/gh-watch-dirs.txt"
check "an issue the session opens on mergeworthy joins its own dir though the steward's lists it" "nitedani/mergeworthy 12" \
  "$(preg 'gh issue create --repo nitedani/mergeworthy --title t --body-file x' https://github.com/nitedani/mergeworthy/issues/12)"
rm "$HOME/.mergeworthy/steward"
kill "$SPID"; wait "$SPID" 2>/dev/null

# ---------- finality trigger: the third proposal on a thread needs a thread map ----------
AR="$T/art"; mkdir -p "$AR/drafts/r1" "$AR/maps"; ctx "$AR/drafts/r1" o/r#9
rm -f "$HOME/.claude/proposal-rounds.txt"; echo '{"number":9,"comments":0}' > "$FX/repos_o_r_issues_9"; echo '[]' | tee "$FX/repos_o_r_issues_9_comments_per_page_100" > "$FX/repos_o_r_issues_9_timeline_per_page_100"
prop() { # n: a gated proposal draft, as gate-pass leaves it
  printf 'Proposal %s\n' "$1" > "$AR/drafts/r1/p$1.md"; sha256sum "$AR/drafts/r1/p$1.md" | cut -d' ' -f1 > "$AR/drafts/r1/p$1.md.gate"; tcbind "$AR/drafts/r1/p$1.md"
  echo "--kind proposal --repo o/r --parent none" > "$AR/drafts/r1/p$1.md.lint"
}
pguard() { # n -> exit code of the pre-bash-guard on posting proposal n to o/r#9
  python3 -c 'import json,sys; print(json.dumps({"tool_input":{"command":"gh issue comment 9 --repo o/r --body-file "+sys.argv[1]},"cwd":sys.argv[2]}))' "$AR/drafts/r1/p$1.md" "$T" \
    | python3 "$R/hooks/pre-bash-guard.py" 2>"$T/err"; echo $?
}
pposted() { python3 -c 'import json,sys; print(json.dumps({"tool_input":{"command":"gh issue comment 9 --repo o/r --body-file "+sys.argv[1]},"tool_response":{"stdout":"https://example.invalid/x"}}))' "$AR/drafts/r1/p$1.md" \
    | python3 "$R/hooks/post-bash-register.py"; }
for n in 1 2 3 4; do prop $n; done
check "the 1st proposal passes" 0 "$(pguard 1)"; pposted 1
check "the 2nd proposal passes" 0 "$(pguard 2)"; pposted 2
check "BLOCK: the 3rd proposal without a thread map" 2 "$(pguard 3)"
grep -o 'maps/[^ ]*' "$T/err" | head -1
ONE="refresh its thread map with the invariants list, $AR/maps/o-r-9.md, so it is newer than your last proposal (run the finality pass only when mergeworthy:design step 7 calls for it), then that step's WIP update (mergeworthy:design §WIP comment)"
one() { echo "$(grep -cF "$ONE" "$T/err") $(grep -c -- '--kind reply' "$T/err") $(grep -c "it is the thread's WIP comment" "$T/err")"; }
check "the 3rd proposal's block has the one text, pointing at design step 7's WIP update" "1 0 0" "$(one)"
touch -d '+1 minute' "$AR/maps/o-r-9.md"
check "the 3rd proposal with a fresh map passes" 0 "$(pguard 3)"
cp "$AR/drafts/r1/p3.md" "$AR/drafts/r1/p3.md.lint" "$AR/drafts/r1/p3.md.gate" "$T/"; mv "$T/p3.md" "$T/p9.md"; mv "$T/p3.md.lint" "$T/p9.md.lint"; mv "$T/p3.md.gate" "$T/p9.md.gate"; tcbind "$T/p9.md"
check "BLOCK: a proposal posted from a //path outside any drafts/ folder, for its missing map, without walking up forever" 2 \
  "$(python3 -c 'import json,sys; print(json.dumps({"tool_input":{"command":"gh issue comment 9 --repo o/r --body-file /"+sys.argv[1]},"cwd":sys.argv[2]}))' "$T/p9.md" "$T" | timeout 20 python3 "$R/hooks/pre-bash-guard.py" 2>"$T/err"; echo $?)"
touch -d '-1 hour' "$AR/maps/o-r-9.md"
check "BLOCK: a map older than the last proposal" 2 "$(pguard 3)"
touch -d '+1 minute' "$AR/maps/o-r-9.md"; pposted 3; touch -d '-1 hour' "$AR/maps/o-r-9.md"
check "BLOCK: a 4th proposal whose map predates the 3rd, with the same one text" "2 1 0 0" "$(pguard 4) $(one)"
touch -d '+1 minute' "$AR/maps/o-r-9.md"; check "the 4th proposal passes once the map is newer than the 3rd" 0 "$(pguard 4)"
prc() { python3 -c 'import json,sys; print(json.dumps({"tool_input":{"command":sys.argv[1]},"tool_response":{"stdout":"https://example.invalid/x"}}))' "$1" | python3 "$R/hooks/post-bash-register.py" 2>"$T/err"; echo $?; }
rounds() { grep -c '^o/r#9 ' "$HOME/.claude/proposal-rounds.txt"; }
gd() { # name lint-flags: a gated draft in $AR/drafts/r1 with that .lint
  printf 'Draft %s\n' "$1" > "$AR/drafts/r1/$1.md"; sha256sum "$AR/drafts/r1/$1.md" | cut -d' ' -f1 > "$AR/drafts/r1/$1.md.gate"; tcbind "$AR/drafts/r1/$1.md"; echo "$2" > "$AR/drafts/r1/$1.md.lint"; }
touch -d '-1 hour' "$AR/maps/o-r-9.md"; gd w '--kind wip --repo o/r'; echo '{"issue_url":"https://api.github.com/repos/o/r/issues/9"}' > "$FX/repos_o_r_issues_comments_77"
check "three rounds and a stale map: a WIP edit by comment id passes pre-bash-guard and post-bash-register, and counts no round" "0 0 3" \
  "$(hk pre-bash-guard "gh api -X PATCH repos/o/r/issues/comments/77 -F body=@$AR/drafts/r1/w.md") $(prc "gh api -X PATCH repos/o/r/issues/comments/77 -F body=@$AR/drafts/r1/w.md") $(rounds)"
gd nk '--repo o/r --parent none'
check "a draft linted with no --kind is no proposal: posted to a thread with three rounds and a stale map, both hooks pass and count no round" "0 0 3" \
  "$(hk pre-bash-guard "gh issue comment 9 --repo o/r --body-file $AR/drafts/r1/nk.md") $(prc "gh issue comment 9 --repo o/r --body-file $AR/drafts/r1/nk.md") $(rounds)"
prop 5; touch -d '+1 minute' "$AR/maps/o-r-9.md"
check "a proposal draft sent as an edit (--edit-last) counts no round" "0 3" "$(prc "gh issue comment 9 --repo o/r --edit-last --body-file $AR/drafts/r1/p5.md") $(rounds)"
prc "gh issue comment 9 --repo o/r --body-file $AR/drafts/r1/p5.md" >/dev/null; touch -d '-1 hour' "$AR/maps/o-r-9.md"
check "a posted proposal corrected with --edit-last, the map now stale: both hooks pass it and it counts no second round" "4 0 0 4" \
  "$(rounds) $(hk pre-bash-guard "gh issue comment 9 --repo o/r --edit-last --body-file $AR/drafts/r1/p5.md") $(prc "gh issue comment 9 --repo o/r --edit-last --body-file $AR/drafts/r1/p5.md") $(rounds)"
prop 6; check "a proposal whose draft path is a shell variable counts a round" "0 5" "$(prc "D=$AR/drafts/r1; gh issue comment 9 --repo o/r --body-file \"\$D/p6.md\"") $(rounds)"

# ---------- post-lint --kind wip: a design thread's WIP comment (design §WIP comment) ----------
wipd() { # sentences [section to drop] [line to add under TLDR] [line to add at the end]: $T/wip.md, 15 words plus 10 a sentence
  { printf '# 🚧 WIP\n\n*This comment is edited upon updates.*\n'; s=$1; per=$(( ($1 + 6) / 7 )); for h in TLDR Scope State TODO Agreed Open 'Next steps'; do
      [ "$h" = "${2:-}" ] && continue; printf '\n## %s\n\n' "$h"; [ "$h" = TLDR ] && [ -n "${3:-}" ] && printf '%s\n' "$3"
      for i in $(seq $per); do [ "$s" -gt 0 ] && echo "The cache keeps one deadline across every retry it makes." && s=$((s - 1)); done; done
    [ -z "${4:-}" ] || printf '\n%s\n' "$4"; } > "$T/wip.md"; }
wl() { MERGEWORTHY_BADGE=off python3 "$R/bin/post-lint" "$T/wip.md" --kind wip "$@" 2>&1; }
wipd 32 '' 'The map holds agreed points.'; printf 'Could the timeout move before the retry loop, please?\n' > "$T/wip.parent.md"
check "a 340-word WIP comment beside a 9-word parent passes as --kind wip, capped at 600" "1 0" "$(wl | grep -c '^length: 340 words, cap 600$') $(wl >/dev/null; echo $?)"
wipd 32 Agreed; check "BLOCK: a WIP comment without '## Agreed'" 1 "$(wl | grep -c "has a '## Agreed' section")"
wipd 32 '' 'Should the deadline cover the first attempt too?'; check "BLOCK: a WIP comment that asks a question" 1 "$(wl | grep -c 'a WIP comment asks nothing')"
wipd 32 '' '' $'<details><summary>First proposal</summary>\n\nShould the deadline cover the first attempt too? I recommend yes.\n\n</details>'
check "a question in the WIP comment's <details> (the first proposal, as posted) passes" "0 0" "$(wl | grep -c 'asks nothing') $(wl >/dev/null; echo $?)"
wipd 32 '' '' $'<details><summary>First proposal</summary>\n\n<details><summary>Runs</summary>12 ms</details>\n\n1. Should the deadline cover the first attempt? I recommend yes.\n\n</details>'
check "a question after a <details> nested in the kept first proposal passes too" "0 0" "$(wl | grep -c 'asks nothing') $(wl >/dev/null; echo $?)"
wipd 58 '' 'The map holds every agreed point.'; check "BLOCK: a 601-word WIP comment" 1 "$(wl | grep -c '^601 words > 600 for a WIP comment')"
wipd 58 '' 'The map holds agreed points.' "<details><summary>First proposal</summary>$(for i in $(seq 80); do printf '\nThe cache keeps one deadline across every retry it makes.\n'; done)</details>"
check "a 600-word WIP comment with 800 more words in <details> passes" "0 1" "$(wl >/dev/null; echo $?) $(wl | grep -c '^length: 600 words, cap 600$')"
printf 'The deadline covers every retry. I recommend option A.\n' > "$T/prop.md"
check "a proposal's length line names its cap" 1 "$(MERGEWORTHY_BADGE=off python3 "$R/bin/post-lint" "$T/prop.md" --kind proposal --parent none 2>&1 | grep -c '^length: 9 words, cap 900$')"
# ---------- post-lint: the badge is icons, then a line break ----------
blint() { printf '%s' "$1" > "$T/badge.md"; python3 "$R/bin/post-lint" "$T/badge.md" --parent none 2>&1 | grep -c 'badge'; }
check "icons, the italic model line, then a line break pass" 0 "$(blint $'<img src="https://github.com/claude.png" width="20" height="20" alt="Claude"> <img src="https://github.com/openai.png" width="20" height="20" alt="Codex"> *Opus 5.5 (medium effort) wrote this; GPT-6.1-Sol (high effort) reviewed it.*\nFixed in abc1234.\n')"
check "BLOCK: icons without the model line" 1 "$(blint $'<img src="https://github.com/claude.png" width="20" height="20" alt="Claude">\nFixed in abc1234.\n')"
check "a **Claude:** label is flagged" 1 "$(blint $'<img src="https://github.com/claude.png" width="20" height="20" alt="Claude"> **Claude:** Fixed in abc1234.\n')"
check "no badge is flagged" 1 "$(blint $'Fixed in abc1234.\n')"
elint() { printf '%s %s\nFixed in abc1234.\n' '<img src="https://github.com/claude.png" width="20" height="20" alt="Claude">' "$1" > "$T/effort.md"; python3 "$R/bin/post-lint" "$T/effort.md" --parent none 2>&1 | grep -c 'without effort'; }
check "BLOCK: a model line naming a model without its effort" 1 "$(elint '*Opus 5.5 wrote this.*')"
check "BLOCK: one model of two without its effort" 1 "$(elint '*Opus 5.5 (high effort) wrote this; GPT-6.1-Sol (Codex) reviewed it.*')"
check "BLOCK: a model line with no versioned model and no effort" 1 "$(elint '*Claude wrote this.*')"
check "the effort right after each model passes, every level" 0 "$(elint '*Opus 5.5 (low effort) wrote this; Haiku 5.5 (medium effort) tested it; Opus 5.5 (xhigh effort), Opus 5.5 (max effort) and Opus 5.5 (ultra effort) reviewed it.*')"
check "the effort inside the model's parenthesis passes" 0 "$(elint '*Opus 5.5 (high effort) wrote this; GPT-6.1-Sol (Codex, high effort) reviewed it.*')"
check "a model named by a word after its version passes with its effort, and is flagged without it" "0 1" "$(elint '*Gemini 4 Neon (Antigravity, high effort) wrote this; GPT-6.1-Sol (Codex, high effort) reviewed it.*') $(elint '*Opus 5.5 (high effort) wrote this; Gemini 4 Neon (Antigravity) reviewed it.*')"
glint() { printf '%s %s\nFixed in abc1234.\n' '<img src="https://github.com/google-antigravity.png" width="20" height="20" alt="Antigravity">' "$1" > "$T/gemini.md"; python3 "$R/bin/post-lint" "$T/gemini.md" --parent none 2>&1 | grep -c 'Gemini <version> <Family>'; }
check "BLOCK: a Gemini credit outside \"Gemini <version> <Family>\" (no version, a hyphen); the form passes" "1 1 0" "$(glint '*Gemini (Antigravity, high effort) wrote this.*') $(glint '*Gemini 4-Neon (Antigravity, high effort) wrote this.*') $(glint '*Gemini 3.8 Flash (Antigravity, high effort) wrote this.*')"
py310() { python3 -c 'import re, re._parser as p, runpy, sys
parse = p.parse
def old(*a, **k):  # what CPython 3.10 parses: no possessive quantifier or atomic group (3.11)
    r = parse(*a, **k)
    if "POSSESSIVE_REPEAT" in repr(r.data) or "ATOMIC_GROUP" in repr(r.data): raise re.error("Python 3.11 regex syntax")
    return r
p.parse = old; re.purge(); sys.argv = sys.argv[1:]; runpy.run_path(sys.argv[0], run_name="__main__")' "$R/bin/post-lint" "$@"; }
printf '%s *Opus 5.5 (high effort) wrote this; Gemini 4 Neon (Antigravity, high effort) reviewed it.*\nFixed in abc1234.\n' '<img src="https://github.com/claude.png" width="20" height="20" alt="Claude">' > "$T/p310.md"
check "post-lint uses only regex syntax Python 3.10 parses: a badged reply lints without a regex error" 0 "$(py310 "$T/p310.md" --parent none 2>&1 | grep -c 'regex syntax')"
check "a link to the WIP comment isn't read as a model" 0 "$(elint '*Opus 5.5 (high effort) wrote this. [WIP](https://github.com/vikejs/vike/issues/3407#issuecomment-6100167145)*')"
# ---------- post-lint: a reply doesn't defer a quick win ----------
qlint() { printf '%s' "$1" > "$T/quick.md"; python3 "$R/bin/post-lint" "$T/quick.md" --kind reply --parent none 2>&1 | grep -c 'defers work'; }
check "BLOCK: I'll do the fix after it" 1 "$(qlint $'Neither blocks Vike. So I\'ll do the Universal Middleware fix after it.\n')"
check "BLOCK: I'll send it later" 1 "$(qlint $'I\'ll send the PR later.\n')"
printf 'Why not removing the stub?\n' > "$T/sp.parent.md"; printf 'Done in abc1234: the stub is gone, and the tests run against real Vike.\n' > "$T/sp.md"
python3 -c 'print("Done in abc1234. " + "The tests now start the dev server and check each case on its own. " * 8)' > "$T/sl.md"; cp "$T/sp.parent.md" "$T/sl.parent.md"
check "a short answer to a one-line question passes; a long one is flagged, naming the cap" "0 1" "$(MERGEWORTHY_BADGE=off python3 "$R/bin/post-lint" "$T/sp.md" --kind reply >/dev/null 2>&1; echo $?) $(MERGEWORTHY_BADGE=off python3 "$R/bin/post-lint" "$T/sl.md" --kind reply 2>&1 | grep -c 'answering a 5-word comment (cap 80)')"
check "post-lint prints a draft's word count and cap for the post review, for any kind" "1 1" "$(MERGEWORTHY_BADGE=off python3 "$R/bin/post-lint" "$T/sp.md" --kind reply 2>&1 >/dev/null | grep -c '^length: [0-9]* words, cap 80$') $(MERGEWORTHY_BADGE=off python3 "$R/bin/post-lint" "$T/sp.md" --kind inline --parent none 2>&1 >/dev/null | grep -c '^length: [0-9]* words, ')"
printf 'In the HTML it writes a meta tag into the stream; after a client navigation, its error boundary calls `navigate()`.\n' > "$T/semi.md"; printf 'In the HTML it writes a meta tag into the stream. After a client navigation, its error boundary calls `a; b`.\n' > "$T/semi2.md"
check "post-lint flags a semicolon joining two steps in prose; one inside code passes" "1 0" "$(MERGEWORTHY_BADGE=off python3 "$R/bin/post-lint" "$T/semi.md" --kind reply --parent none 2>/dev/null | grep -c 'semicolon joins') $(MERGEWORTHY_BADGE=off python3 "$R/bin/post-lint" "$T/semi2.md" --kind reply --parent none 2>/dev/null | grep -c 'semicolon joins')"
printf "Nothing's blocking you, correct? So let's postpone this.\n" > "$T/ack.parent.md"; printf '@brillout Correct, nothing is blocking me, so postponing is good.\n' > "$T/ack.md"; printf '@brillout One thing changed since: the fix needs your field after all, because the meta reads it.\n' > "$T/ack2.md"; cp "$T/ack.parent.md" "$T/ack2.parent.md"
check "post-lint: agreeing with a short comment is a 👍, not a reply; news for them passes" "1 0" "$(MERGEWORTHY_BADGE=off python3 "$R/bin/post-lint" "$T/ack.md" --kind reply 2>/dev/null | grep -c 'only agrees') $(MERGEWORTHY_BADGE=off python3 "$R/bin/post-lint" "$T/ack2.md" --kind reply 2>/dev/null | grep -c 'only agrees')"
check "naming what it waits on passes" 0 "$(qlint $'I\'ll switch the adapters once vikejs/vike#3594 is released.\n')"
printf 'Fixed in abc1234. The router has the same race on main, a separate issue and out of scope here, so this PR leaves it alone.\n' > "$T/sf.md"; printf 'The router fix is left for later.\n' > "$T/sf2.md"
check "post-lint: a reply noting a self-found defect without a PR passes; promised work left for later is a deferral" "0 1" "$(MERGEWORTHY_BADGE=off python3 "$R/bin/post-lint" "$T/sf.md" --kind reply --parent none >/dev/null 2>&1; echo $?) $(MERGEWORTHY_BADGE=off python3 "$R/bin/post-lint" "$T/sf2.md" --kind reply --parent none 2>&1 | grep -c 'deferral')"

# ---------- gate-pass: a reply in a repo whose maintainers asked to see mergeworthy's changes links them ----------
S="$T/mwsrc"; git init -q "$S"; for m in one two three; do git -C "$S" -c user.name=t -c user.email=t@t commit -q --allow-empty -m "$m"; done
mkdir -p "$HOME/.mergeworthy/harness-shown"; h1=$(git -C "$S" rev-parse --short=7 HEAD~2); h3=$(git -C "$S" rev-parse --short=7 HEAD); echo "$h1" > "$HOME/.mergeworthy/harness-shown/acme"
printf 'Fixed the bug.\n' > "$T/hs.md"
check "post-lint doesn't ask a reply to list the commits" 0 "$(MERGEWORTHY_BADGE=off MERGEWORTHY_SRC="$S" python3 "$R/bin/post-lint" "$T/hs.md" --kind reply --repo acme/x --parent none >/dev/null 2>&1; echo $?)"
hg() { printf 'Agreed, option A it is.\n' > "$GD/r.md"; touch -d '+1 minute' "$GD/r.md"; rv "$GD/r.review.out"; MERGEWORTHY_SRC="$S" MERGEWORTHY_BADGE=off GATED_POSTS="$T/gp.txt" "$R/bin/gate-pass" "$GD/r.md" "$GD/r.review.out" --kind "${2:-reply}" --repo "$1" --parent none >"$T/gp.out" 2>&1; echo $?; }
check "gate-pass of an inline comment adds no line and records nothing" "0 0 $h1" "$(hg acme/x inline) $(grep -c 'Harness changes' "$GD/r.md") $(cat "$HOME/.mergeworthy/harness-shown/acme")"
check "gate-pass appends the compare link after the review, gates the draft with it, and records the installed commit" "0 1 yes $h3" "$(hg acme/x) $(grep -cxF "Harness changes since my last note: <https://github.com/nitedani/mergeworthy/compare/$h1...$h3>" "$GD/r.md") $([ "$(sha256sum "$GD/r.md" | cut -d' ' -f1)" = "$(head -1 "$GD/r.md.gate")" ] && echo yes) $(cat "$HOME/.mergeworthy/harness-shown/acme")"
check "gating that draft again passes post-lint with the line, and adds none" "0 1" "$(MERGEWORTHY_SRC="$S" MERGEWORTHY_BADGE=off GATED_POSTS="$T/gp.txt" "$R/bin/gate-pass" "$GD/r.md" "$GD/r.review.out" --kind reply --repo acme/x --parent none >"$T/gp.out" 2>&1; echo $?) $(grep -c 'Harness changes' "$GD/r.md")"
echo "$h1" > "$HOME/.mergeworthy/harness-shown/acme"  # a gate-pass that appended the line, then failed before recording it
check "a draft that already has the line gets no second one" "0 1" "$(MERGEWORTHY_SRC="$S" MERGEWORTHY_BADGE=off GATED_POSTS="$T/gp.txt" "$R/bin/gate-pass" "$GD/r.md" "$GD/r.review.out" --kind reply --repo acme/x --parent none >/dev/null 2>&1; echo $?) $(grep -c '^Harness changes since my last note: ' "$GD/r.md")"
sed -i 's/option A it is/option B it is/' "$GD/r.md"; "$R/bin/post-lint" "$GD/r.md" --kind reply --repo acme/x --parent none >/dev/null 2>&1; echo CLEAN > "$GD/r.review.out"; rv "$GD/r.review.out"
check "that draft, its prose edited with the line kept, relinted and reviewed again, passes with the line once" "0 1" "$(MERGEWORTHY_SRC="$S" MERGEWORTHY_BADGE=off GATED_POSTS="$T/gp.txt" "$R/bin/gate-pass" "$GD/r.md" "$GD/r.review.out" --kind reply --repo acme/x --parent none >"$T/gp.out" 2>&1; echo $?) $(grep -c '^Harness changes since my last note: ' "$GD/r.md")"
sed -i -E 's#(compare/)[0-9a-f]+\.\.\.#\11234567...#' "$GD/r.md"
check "BLOCK: that draft with the compare link's commit edited after its review" "1 1" "$(MERGEWORTHY_SRC="$S" MERGEWORTHY_BADGE=off GATED_POSTS="$T/gp.txt" "$R/bin/gate-pass" "$GD/r.md" "$GD/r.review.out" --kind reply --repo acme/x --parent none >"$T/gp.out" 2>&1; echo $?) $(grep -c 'changed after its review' "$T/gp.out")"
check "the next reply, nothing new since, gets no line; another owner's repo none" "0 0 0 0" "$(hg acme/x) $(grep -c 'Harness changes' "$GD/r.md") $(hg other/x) $(grep -c 'Harness changes' "$GD/r.md")"
echo "$h1" > "$HOME/.mergeworthy/harness-shown/acme"; wipd 32; cp "$T/wip.md" "$GD/w.md"; touch -d '+1 minute' "$GD/w.md"; echo CLEAN > "$GD/w.review.out"; rv "$GD/w.review.out"
check "gate-pass of a WIP comment passes and appends no harness line" "0 0" "$(MERGEWORTHY_SRC="$S" MERGEWORTHY_BADGE=off GATED_POSTS="$T/gp.txt" "$R/bin/gate-pass" "$GD/w.md" "$GD/w.review.out" --kind wip --repo acme/x >"$T/gp.out" 2>&1; echo $?) $(grep -c 'Harness changes' "$GD/w.md")"

check "a badge followed on its line by an italic model line passes, model names included" 0 "$(printf '%s\n\nFixed the bug.\n' '<img src="https://github.com/claude.png" width="20" height="20" alt="Claude"><img src="https://github.com/openai.png" width="20" height="20" alt="Codex"> *Opus 5.5 (medium effort) wrote this; a second Opus 5.5 (high effort) reviewed it; GPT-6.1-Sol (Codex, high effort) reviewed it.*' > "$T/ml.md"; MERGEWORTHY_BADGE=on python3 "$R/bin/post-lint" "$T/ml.md" --kind reply --parent none >/dev/null 2>&1; echo $?)"
check "the writing skill's badge, a WIP link inside the italics, passes" 0 "$(sed -n 's/^  \(<img src=.*\)$/\1/p' "$R/skills/writing/SKILL.md" > "$T/wb.md"; printf '\nFixed the bug.\n' >> "$T/wb.md"; python3 "$R/bin/post-lint" "$T/wb.md" --parent none 2>&1 | grep -c 'badge')"
# ---------- post-lint: a limitation names what imposes it (core 1.1.11) ----------
llint() { printf '| Note | Kind | Blocks merge | Next |\n|---|---|---|---|\n| %s | limitation | no | nothing |\n' "$1" > "$T/lim.md"; python3 "$R/bin/post-lint" "$T/lim.md" --kind pr --parent none 2>&1 | grep -c 'names nothing that imposes it'; }
check "a limitation our own design could create is flagged" 1 "$(llint 'Joins past 100 at once fail with a contention error')"
check "a limitation imposed by an outside system passes" 0 "$(llint 'Receipts omit receivers, imposed by Redis Cluster: PUBLISH counts one node')"
# ---------- post-lint: a decision is a block with code and lettered options, never a table row (writing) ----------
dtlint() { printf '| Note | Kind | Blocks merge | Next |\n|---|---|---|---|\n| Bump srvx minor or patch | %s | no | nothing |\n' "$2" > "$T/dt.md"; python3 "$R/bin/post-lint" "$T/dt.md" --kind "$1" --parent none 2>&1 | grep -c 'decision as a table row'; }
for k in pr proposal reply; do check "a decision-needed row in a $k is flagged" 1 "$(dtlint $k 'decision needed')"; done
check "a not-a-regression row passes" 0 "$(dtlint pr 'not a regression')"
bal() { printf '%b' "$1" > "$T/ba.md"; python3 "$R/bin/post-lint" "$T/ba.md" --kind pr --parent none 2>&1 | grep -c 'not in a before/after pair'; }
check "a PR body's screenshot outside a table, or in a table with no before/after columns, is flagged; the badge isn't media; videos pair under Before/After labels" "1 1 0 0 0 1" "$(bal 'The picker works.\n\n![after](a.png)\n') $(bal '| What | Shot |\n|---|---|\n| picker | ![](a.png) |\n') $(bal '| What | Before (main) | After (this PR) |\n|---|---|---|\n| picker | ![](b.png) | ![](a.png) |\n') $(bal '<img src="https://github.com/claude.png" width="20"> *Opus wrote this.*\n\nFixes the picker.\n') $(bal '**Before (main)**\n\n![](b.mp4)\n\n**After (this PR)**\n\n![](a.mp4)\n') $(bal 'The flow:\n\n![](a.mp4)\n')"
dblint() { printf '%s' "$1" > "$T/db.md"; python3 "$R/bin/post-lint" "$T/db.md" --kind pr --parent none 2>&1 | grep -c 'decision block'; }
check "a decision block in words only is flagged" 1 "$(dblint $'### Decision: who runs after a 401\n\nEither every middleware runs, or only post-handler ones. I picked the second because six servers do it.\n')"
check "a decision block with code but no lettered options is flagged" 1 "$(dblint $'### Decision: who runs after a 401\n\n```js\napply(app, [auth, log])\n```\n\nI picked skipping log because six servers do it.\n')"
check "options before the code are flagged" 1 "$(dblint $'### Decision: who runs after a 401\n\n(a) log runs\n(b) log is skipped\n\n```js\napply(app, [auth, log])\n```\n\nI picked (b) because six servers do it.\n')"
check "a decision block without a pick is flagged" 1 "$(dblint $'### Decision: who runs after a 401\n\n```js\napply(app, [auth, log])\n```\n\n(a) `log` runs\n(b) `log` is skipped\n')"
check "code, then (a) (b), then a pick passes" 0 "$(dblint $'### Decision: who runs after a 401\n\n```sh\n# auth answers 401\ncurl localhost:3000/\n```\n\n```js\napply(app, [auth, log])\n```\n\n- (a) `log` runs: `logRequest ran`\n- (b) `log` is skipped: nothing logged\n\nI picked (b) because six of the eight servers already skip it.\n\n### What you should see\n\nNo code here.\n')"
# ---------- post-lint: each list item is its own sentence ----------
B=$'<img src="https://github.com/claude.png" width="20" height="20" alt="Claude">\n'
loclint() { printf '%s\n' "$1" > "$T/loc.md"; python3 "$R/bin/post-lint" "$T/loc.md" --parent none 2>&1 | grep -c 'code location without a link'; }
check "a bare file:line, a bare line number, a linked one, one in a code block" "1 1 0 0" "$(loclint 'It breaks in `src/adapter/utils.ts:160`.') $(loclint 'Elysia copies them at line 160.') $(loclint 'Elysia copies them ([line 160](https://github.com/o/r/blob/abc1234/src/u.ts#L160)).') $(loclint $'```\nat src/u.ts:160\n```')"
check "a line number inside inline code quotes a message, not a location" 0 "$(loclint 'The hook fails with `Expecting value: line 1 column 1` on every call.')"
phlint() { printf '%s\n' "$1" > "$T/ph.md"; python3 "$R/bin/post-lint" "$T/ph.md" --parent none 2>&1 | grep -c '^placeholder'; }
check "an ALLCAPS placeholder left in a draft is flagged, a name in inline code is not" "2 0" "$(phlint $'Posted at POST_TIME.\n\nGATES_LINE') $(phlint 'The `MERGEWORTHY_BADGE` setting stays.')"
lint() { python3 "$R/bin/post-lint" "$1" --kind issue --parent none 2>&1 | grep -c 'word sentence'; }
items=$(for i in 1 2 3 4 5 6 7; do echo "  - item number $i with a few short words;"; done)
printf '%s A list of short items follows here:\n%s\n' "$B" "$items" > "$T/list.md"
check "a list of short items: no long sentence" 0 "$(lint "$T/list.md")"
printf '%s A list follows:\n- %s\n' "$B" "$(printf 'word %.0s' $(seq 45))" > "$T/long.md"
check "one list item over 40 words is flagged" 1 "$(lint "$T/long.md")"
printf '%s The spec now warns for W2 and W5.\n' "$B" > "$T/lab.md"
check "an internal label is flagged" 2 "$(python3 "$R/bin/post-lint" "$T/lab.md" --kind issue --parent none 2>&1 | grep -c 'internal label')"
printf '%s The build is uploaded to S3 and served from Cloudflare R2 on my M2 Mac.\n' "$B" > "$T/lab2.md"
check "product names like S3, R2 and M2 are not labels" 0 "$(python3 "$R/bin/post-lint" "$T/lab2.md" --kind issue --parent none 2>&1 | grep -c 'internal label')"
printf '%s Two answers follow.\n\n- **Fetch pipeline:** not needed.\n- **The option:** it stays private, as you asked, under its current name.\n' "$B" > "$T/frag.md"
check "a bold label with a fragment is flagged, a full sentence is not" 1 "$(python3 "$R/bin/post-lint" "$T/frag.md" --kind issue --parent none 2>&1 | grep -c 'bold label with a fragment')"
# a plan the user asked to post as an issue (nitedani/mergeworthy#133): an issue's checks, capped at 2500 words, without the reproduction, evidence and label checks
pl() { { printf 'Plan K1 and K2 follow.\n\n| Step | Owner |\n|---|---|\n| Build | Me |\n\n'; for i in $(seq "$1"); do echo "The plan keeps the old path for every caller today."; [ $((i % 5)) = 0 ] && echo; done; [ -z "${2:-}" ] || echo "It is $2 — rewrite."; } > "$T/plan.md"; }
plint() { MERGEWORTHY_BADGE=off python3 "$R/bin/post-lint" "$T/plan.md" --kind "$1" --parent none 2>&1; echo "rc=$?"; }
pl 110; check "a 1000-word plan with a table and the ids K1, K2 passes --kind plan" "rc=0" "$(plint plan | tail -1)"
pl 110; check "the same text under --kind issue still fails" 2 "$(plint issue | grep -c 'internal label')"
pl 290; check "a 2600-word plan fails, naming the cap" 1 "$(plint plan | grep -c 'words > 2500 for a plan')"
pl 290; sed -i '1a ### How to reproduce' "$T/plan.md"; check "a plan's How to reproduce section counts toward its cap, and the length line names it" "1 1" "$(plint plan | grep -c 'words > 2500 for a plan') $(plint plan | grep -c 'cap 2500')"
pl 110 dashed; check "a plan with an em dash fails, and only for that" "rc=1 1" "$(plint plan | tail -1) $(plint plan | grep -c '^em dash')"
# ---------- post-lint --edit-of (nitedani/mergeworthy#140): an edit fails only on what it adds to the live body ----------
EO="$T/drafts/eo"; mkdir -p "$EO" "$T/eotmp"; EOR=$'\n\n### How to reproduce\n\n1. Run it.\n\n```\nlog\n```\n'
eolive() { python3 -c 'import json, sys; json.dump({"body": sys.argv[1]}, open(sys.argv[2], "w"))' "$1$EOR" "$FX/repos_acme_x_issues_7"; }
eo() { printf '%s' "$1$EOR" > "$EO/e.md"; TMPDIR="$T/eotmp" MERGEWORTHY_BADGE=off python3 "$R/bin/post-lint" "$EO/e.md" --kind "${2:-issue}" --repo acme/x --parent none --edit-of 'acme/x#7' 2>&1; echo "rc=$?"; }
eolive 'We leverage a cache here.'
check "--edit-of: an edit keeping a finding of the live body passes" "rc=0 0" "$(eo 'We leverage a cache here. The cache is now per user.' | tail -1) $(eo 'We leverage a cache here. The cache is now per user.' | grep -c 'banned phrase')"
check "--edit-of: an edit adding a second copy of that finding fails, naming the one it added" "rc=1 1" "$(eo 'We leverage a cache here. We leverage a queue too.' | tail -1) $(eo 'We leverage a cache here. We leverage a queue too.' | grep -c "banned phrase: 'leverage'")"
check "--edit-of: a finding the live body doesn't have fails" "rc=1 1" "$(eo 'We leverage a cache here. It is robust.' | tail -1) $(eo 'We leverage a cache here. It is robust.' | grep -c "banned phrase: 'robust'")"
EOL=$(printf 'The parser reads one line at a time here. %.0s' $(seq 12)); eolive "$EOL"
check "--edit-of: a count that moved with the edit is the same finding" "rc=0" "$(eo "$EOL One more sentence." | tail -1)"
eolive 'See #123.'
check "--edit-of: a bad reference swapped for another bad one fails" "rc=1 1" "$(eo 'See #456.' | tail -1) $(eo 'See #456.' | grep -c '#456')"
echo '{"body":null}' > "$FX/repos_acme_x_issues_7"
check "--edit-of: an empty live body fails, nothing dropped" "rc=1 1 1" "$(eo 'We leverage a cache here.' | tail -1) $(eo 'We leverage a cache here.' | grep -c "couldn't read the live body") $(eo 'We leverage a cache here.' | grep -c 'banned phrase')"
rm "$FX/repos_acme_x_issues_7"
check "--edit-of: gh failing fails, even for a clean draft" "rc=1 1" "$(eo 'The cache is per user.' | tail -1) $(eo 'The cache is per user.' | grep -c "couldn't read the live body.*HTTP 404")"
check "--edit-of: a reply is refused as a usage error" "rc=1 1" "$(eo 'The cache is per user.' reply | tail -1) $(eo 'The cache is per user.' reply | grep -c '^usage: post-lint')"
eolive 'The old text.'; rm -f "$EO"/e.md*; eo 'The new text.' >/dev/null; printf 'CLEAN\n' > "$EO/e.review.out"; rv "$EO/e.review.out"
check "--edit-of: only the draft's own .lint files are left, and the temp folder is empty" "e.md e.md.lint e.md.lint.sha e.review.out e.review.out.launch e.review.out.prev|" "$(ls "$EO" | xargs)|$(ls -A "$T/eotmp")"
eg() { MERGEWORTHY_BADGE=off GATED_POSTS="$T/gp.txt" "$R/bin/gate-pass" "$EO/e.md" "$EO/e.review.out" 2>&1; echo "rc=$?"; }
check "--edit-of survives gate-pass's re-lint from the draft's .lint" "--kind issue --repo acme/x --parent none --edit-of acme/x#7 rc=0" "$(cat "$EO/e.md.lint") $(eg | tail -1)"
rm "$FX/repos_acme_x_issues_7"; check "gate-pass re-reads the live body: gh failing fails it" "rc=1 1" "$(eg | tail -1) $(eg | grep -c "couldn't read the live body")"
printf '%s Here is the PR.\n\n**Problem.** `apply()` runs one list differently per server.\n\n**Fix:** it now runs the same.\n\n**1.** The template numbered evidence item stays fine.\n\n**A fully bold sentence that the reader should not miss stays fine.**\n' "$B" > "$T/plab.md"
check "a paragraph opening with a bold label is flagged" 2 "$(python3 "$R/bin/post-lint" "$T/plab.md" --kind pr --parent none 2>&1 | grep -c 'opening with a bold label')"
mkdir -p "$T/cx"; printf '%s Fixed in abc1234.\n' "$B" > "$T/cx/reply.md"; printf 'model: gpt-x\nCLEAN\n' > "$T/cx/review.log"
check "a post Codex reviewed needs the Codex icon" 1 "$(python3 "$R/bin/post-lint" "$T/cx/reply.md" --parent none 2>&1 | grep -c 'badge without Codex')"
printf '<img src="https://github.com/claude.png" width="20" height="20" alt="Claude"><img src="https://github.com/openai.png" width="20" height="20" alt="Codex">\n\nFixed in abc1234.\n' > "$T/cx/reply.md"
check "with the Codex icon it passes" 0 "$(python3 "$R/bin/post-lint" "$T/cx/reply.md" --parent none 2>&1 | grep -c 'badge without Codex')"
printf 'Refactor this PR. Print the lists again with old rating => new rating.\n' > "$T/rp.parent.md"
printf '%s Done, the lists are below.\n\n<details>\n<summary>Lists</summary>\n\nS1 and S2 were rated in the refactor pass. %s\n</details>\n' "$B" "$(printf 'word %.0s' $(seq 400))" > "$T/rp.md"
check "lists a maintainer asked for, in <details>, are not linted or counted" 0 "$(python3 "$R/bin/post-lint" "$T/rp.md" --kind pr --parent "$T/rp.parent.md" 2>&1 | grep -c 'internal label\|words >\|process in the thread')"
printf 'Please give 100 questions here with A/B/C choices.\n' > "$T/q.parent.md"; { echo "One plan line."; echo "<details><summary>Q</summary>"; echo; for n in $(seq 1 300); do echo "- [ ] A: option number $n of a long questionnaire"; done; echo; echo "</details>"; } > "$T/q.md"
check "a questionnaire the reader asked for, in <details>, is not counted; unasked it is" "0 1" "$(python3 "$R/bin/post-lint" "$T/q.md" --kind proposal --parent "$T/q.parent.md" 2>&1 | grep -c 'words >') $(python3 "$R/bin/post-lint" "$T/q.md" --kind proposal --parent none 2>&1 | grep -c 'words >')"
{ echo "One plan line."; for n in $(seq 1 100); do echo "$n. **Question number $n of a long questionnaire?**"; for x in A B C; do echo "     - [ ] $x: option $x of question $n in the list"; done; done; } > "$T/q2.md"
check "the same questionnaire open (no <details>, which GitHub closes on every tick) is not counted either" 0 "$(python3 "$R/bin/post-lint" "$T/q2.md" --kind proposal --parent "$T/q.parent.md" 2>&1 | grep -c 'words >')"
check "the same lists nobody asked for are" 4 "$(python3 "$R/bin/post-lint" "$T/rp.md" --kind pr --parent none 2>&1 | grep -c 'internal label\|words >\|process in the thread')"
printf 'The code came from Sonnet subagents, and Codex (gpt-6.1-sol) reviewed every post.\n' > "$T/pm.md"
printf 'What AI model did you use? Explain the agent orchestration.\n' > "$T/pm.parent.md"
check "a maintainer who asks about models and agents gets them named" 0 "$(python3 "$R/bin/post-lint" "$T/pm.md" --kind reply --parent "$T/pm.parent.md" 2>&1 | grep -c 'process in the thread')"
printf 'Can you fix the typo?\n' > "$T/pm2.parent.md"
check "the same reply to an unrelated comment is flagged" 3 "$(python3 "$R/bin/post-lint" "$T/pm.md" --kind reply --parent "$T/pm2.parent.md" 2>&1 | grep -c 'process in the thread')"
printf 'Why is the review effort different every time?\n' > "$T/pm3.parent.md"
printf 'The fix is in [the reading](https://github.com/o/r/blob/abc1234/src/codex/swap.ts#L76) and at https://github.com/o/r/blob/abc1234/src/codex/run.ts#L3.\n' > "$T/pu.md"
check "a word of the process only inside a link's target (a path like src/codex/) is not flagged; in the prose it is" "0 1" "$(python3 "$R/bin/post-lint" "$T/pu.md" --kind reply --parent none 2>&1 | grep -c 'process in the thread') $(printf 'Codex reviewed it.\n' > "$T/pu2.md"; python3 "$R/bin/post-lint" "$T/pu2.md" --kind reply --parent none 2>&1 | grep -c 'process in the thread')"
check "a question about effort gets models named; the methodology's own repo always does" "0 0" "$(python3 "$R/bin/post-lint" "$T/pm.md" --kind reply --parent "$T/pm3.parent.md" 2>&1 | grep -c 'process in the thread') $(python3 "$R/bin/post-lint" "$T/pm.md" --kind reply --repo nitedani/mergeworthy --parent "$T/pm2.parent.md" 2>&1 | grep -c 'process in the thread')"
printf 'Apply https://example.invalid/refactor/SKILL.md to this PR.\n' > "$T/rt.parent.md"
printf 'Done in abc1234 and def5678. I rated every file and function. The summary is below.\n\n| Item | Old ⇒ new | Commit |\n|---|---|---|\n| load() | 7/10 ⇒ 9/10 | abc1234 |\n| /cloudflare | 6 ⇒ 9 | def5678 |\n\nThe whole diff is at https://example.invalid/compare/a...b.\n' > "$T/rt.md"
check "an unasked old ⇒ new rating table in a Done reply passes, its /10 and 'rated every' with it" 0 "$(MERGEWORTHY_BADGE=off python3 "$R/bin/post-lint" "$T/rt.md" --kind reply --parent "$T/rt.parent.md" >/dev/null 2>&1; echo $?)"
check "without the table, the same words are process, and the fix text keeps a rating table" "1 1" "$(sed -i '/^|/d' "$T/rt.md"; python3 "$R/bin/post-lint" "$T/rt.md" --kind reply --parent "$T/rt.parent.md" 2>&1 | grep -c 'process in the thread') $(python3 "$R/bin/post-lint" "$T/rt.md" --kind reply --parent "$T/rt.parent.md" 2>&1 | grep -c 'put the ratings in an old ⇒ new table in this post')"
mkdir -p "$T/rr"; cp "$(dirname "$0")/fixtures/rating-reply.md" "$(dirname "$0")/fixtures/rating-reply.parent.md" "$T/rr/"  # an earlier draft of vikejs/vike#3609's refactor result: a summary table and three collapsed rating tables
check "the #3609 result draft to 'Apply <skill>' passes, no length or rating finding: each exempt rated cell is within 45 words, and the rest fits the cap" 0 "$(MERGEWORTHY_BADGE=on python3 "$R/bin/post-lint" "$T/rr/rating-reply.md" --kind reply --repo vikejs/vike 2>/dev/null | grep -c 'words\|/10\|rated')"
cp "$(dirname "$0")/fixtures/rating-body.md" "$T/rr/"  # #3609's PR body with its three rating tables under their own titles, Why cells past 15 words
check "the #3609 PR body with its rating tables under their own titles passes the budget: each exempt rated cell is within 45 words" 0 "$(MERGEWORTHY_BADGE=on python3 "$R/bin/post-lint" "$T/rr/rating-body.md" --kind pr --repo vikejs/vike 2>&1 | grep -c 'words >')"
{ echo "The page fails to load on Cloudflare."; echo; for n in $(seq 1 30); do echo "Step $n of the fix keeps the install line."; done; printf '\n<details>\n<summary>Review</summary>\n\n| Item | Old ⇒ new | Commit |\n|---|---|---|\n| /cloudflare | 6 ⇒ 9 | 6a1a1f5d8d |\n\nA quality pass rated every changed file and docs section; it added the install line on /cloudflare and left nothing worth changing.\n</details>\n'; } > "$T/rv.md"
check "a PR body over budget by a pass block titled 'Review' names the titles post-lint exempts; titled 'Refactor pass' it passes" "1 0" "$(python3 "$R/bin/post-lint" "$T/rv.md" --kind pr 2>&1 | grep -c "'Review' block's words count toward 300: .*Approach, Loop A, Loop B, Refactor pass, Fresh read, Gates") $(sed -i 's/<summary>Review/<summary>Refactor pass/' "$T/rv.md"; python3 "$R/bin/post-lint" "$T/rv.md" --kind pr 2>&1 | grep -c "words >\|block's words")"
printf 'Can you look at my five commits?\n' > "$T/cr.parent.md"; for n in $(seq 1 32); do echo "Commit number $n keeps the install line in the page."; done > "$T/cr0.md"
{ head -12 "$T/cr0.md"; printf '\n| Commit | What it does, and the idea behind it | Rating |\n|---|---|---|\n'; for n in 1 2 3 4 5; do echo "| abc12${n}0 | Moves the wrapper comment into the source so the generated file stays short and readable for users who open it, and the reason for the fallback lives next to the code | 9/10 (one case untested) |"; done; } > "$T/cr.md"
check "a reply's commit-review table (reply §Maintainer commits) of short rated rows leaves the count: 120 words of prose with it pass, 320 without it fail" "0 1" "$(MERGEWORTHY_BADGE=off python3 "$R/bin/post-lint" "$T/cr.md" --kind reply --parent "$T/cr.parent.md" >/dev/null 2>&1; echo $?) $(python3 "$R/bin/post-lint" "$T/cr0.md" --kind reply --parent "$T/cr.parent.md" 2>&1 | grep -c 'words > 300 for a reply')"
# only rated rows (and their header) leave the count, and each lifts the short-comment cap by 20 words: prose below a rated row, an unrated review table and prose outside a one-row table all count
printf 'Can you do it now?\n' > "$T/tk.parent.md"; WHY='This sentence explains how the code works inside in great detail so the reader has to wade through it again and again.'
{ printf 'Done in abc1234567.\n\n| Item | Notes |\n|---|---|\n| `a.ts` | 7 ⇒ 9 |\n'; for n in $(seq 1 30); do echo "| Why $n | $WHY |"; done; } > "$T/tk1.md"
{ printf 'Done in abc1234567.\n\n| Commit | Notes | Rating |\n|---|---|---|\n'; for n in $(seq 1 30); do echo "| x$n | $WHY | ok |"; done; } > "$T/tk2.md"
{ for n in $(seq 1 10); do echo "$WHY"; done; printf '\n| `a.ts` | 7 ⇒ 9 |\n'; } > "$T/tk3.md"
tk() { MERGEWORTHY_BADGE=off python3 "$R/bin/post-lint" "$T/$1.md" --kind reply --parent "$T/tk.parent.md" 2>&1 | grep -c "$2"; }
check "BLOCK: prose rows under one rated row, a commit-review table with no rating, and one row under 220 words answering a short comment" "1 1 1" "$(tk tk1 'words > 300') $(tk tk2 'words > 300') $(tk tk3 'answering a 5-word comment (cap 100 with 20 words for its 1 rated row)')"
# one count: the cap's rated rows come from the text the count reads, so a block's title changes neither; a rated row or its header
# leaves the count only up to 45 words a cell; these cases cover a column-0 triple fence and a lone hidden row (other fences and the mixed case below)
sed 's/<summary>[^<]*<\/summary>/<summary>Refactor pass<\/summary>/' "$T/rr/rating-reply.md" > "$T/rr/canon.md"; cp "$T/rr/rating-reply.parent.md" "$T/rr/canon.parent.md"
check "the #3609 result with its blocks titled 'Refactor pass' passes, as it does under its own titles" 0 "$(MERGEWORTHY_BADGE=off python3 "$R/bin/post-lint" "$T/rr/canon.md" --kind reply --repo vikejs/vike >/dev/null 2>&1; echo $?)"
P=$(for n in $(seq 1 20); do printf '%s ' "$WHY"; done)
printf 'Done in abc1234567.\n\n| %s | Old ⇒ new |\n|---|---|\n| `a.ts` | 7 ⇒ 9 |\n' "$P" > "$T/tk4.md"; printf 'Done in abc1234567.\n\n| Item | Old ⇒ new | Why |\n|---|---|---|\n| `a.ts` | 7 ⇒ 9 | %s |\n' "$P" > "$T/tk5.md"
printf 'Done in abc1234567. I rated every file.\n\n```\n| a.ts | 7 ⇒ 9 |\n```\n' > "$T/tk6.md"; printf 'Done in abc1234567. I rated every file.\n\n<!--\n| a.ts | 7 ⇒ 9 |\n-->\n' > "$T/tk7.md"
check "BLOCK: 440 words in a rated table's header, or in a rated row's reason, count past 45 a cell; a row in code or a comment excuses no 'rated every'" "1 1 1 1" "$(tk tk4 'words > 300') $(tk tk5 'words > 300') $(tk tk6 "process in the thread: 'rated every'") $(tk tk7 "process in the thread: 'rated every'")"
# cells split as GitHub renders them (an escaped \| stays inside its cell), a header exempt up to 45 words in all, and an item the pass added rated new ⇒ N
ESC=$(for n in $(seq 1 16); do printf '%s \\| ' "$WHY"; done); WIDE=$(for n in $(seq 1 18); do printf '| %s ' "$WHY"; done)
printf 'Done in abc1234567.\n\n| Item | Old ⇒ new | Why |\n|---|---|---|\n| `a.ts` | 7 ⇒ 9 | %s |\n' "$ESC" > "$T/tk8.md"
{ printf 'Done in abc1234567.\n\n%s|\n' "$WIDE"; printf '|---%.0s' $(seq 1 18); printf '|\n| `a.ts` | 7 ⇒ 9 |\n'; } > "$T/tk9.md"
{ printf 'Done in abc1234567. I rated every file.\n\n| Item | Old ⇒ new | Why |\n|---|---|---|\n'; for n in $(seq 1 20); do echo "| \`f$n.ts\` | new ⇒ 9 | The pass added this file to hold one step the loader did before, now named. |"; done; } > "$T/tk10.md"
check "BLOCK: 350 words behind escaped pipes in one reason cell, or an 18-cell header, count; 20 added items rated new ⇒ 9 are rated rows" "1 1 0" "$(tk tk8 'words > 300') $(tk tk9 'words > 300') $(MERGEWORTHY_BADGE=off python3 "$R/bin/post-lint" "$T/tk10.md" --kind reply --parent "$T/tk.parent.md" >/dev/null 2>&1; echo $?)"
# code fences as CommonMark draws them: indented up to 3 spaces, closed only by a fence of the same character at least as long
printf 'Done in abc1234567. I rated every file.\n\n  ```\n  | a.ts | 7 ⇒ 9 |\n  ```\n' > "$T/tk11.md"; printf 'Done in abc1234567. I rated every file.\n\n````md\n```\n| a.ts | 7 ⇒ 9 |\n````\n' > "$T/tk12.md"
printf 'Done in abc1234567. I rated every file.\n\n| Commit | What it does, and the idea behind it | Rating |\n|---|---|---|\n| abc1234567 | Splits the loader. | 9/10 |\n\n<!--\n| a.ts | 7 ⇒ 9 |\n-->\n' > "$T/tk13.md"
check "BLOCK: a rated row in an indented fence or a four-backtick fence isn't shown; nor is a hidden row next to a shown review table" "1 1 1" "$(tk tk11 "process in the thread: 'rated every'") $(tk tk12 "process in the thread: 'rated every'") $(tk tk13 "process in the thread: 'rated every'")"
printf '%s #3557 follows the rule you agreed to, with the proxy inside.\n' "$B" > "$T/cr.md"
check "an agreement credited without a link is flagged" 1 "$(python3 "$R/bin/post-lint" "$T/cr.md" --parent none 2>&1 | grep -c 'credit without a link')"
printf '%s #3557 follows the rule you agreed to ([here](https://github.com/o/r/issues/1#issuecomment-2)).\n' "$B" > "$T/cr2.md"
check "with a link it passes" 0 "$(python3 "$R/bin/post-lint" "$T/cr2.md" --parent none 2>&1 | grep -c 'credit without a link')"
printf '%s Done: eight commits, none changing behavior.\n\nOne change I didn'"'"'t make: the handler stays.\n' "$B" > "$T/lbl.md"
check "a label opening a sentence is flagged" 2 "$(python3 "$R/bin/post-lint" "$T/lbl.md" --parent none 2>&1 | grep -c 'a label opening a sentence')"
printf '%s I landed eight commits at 14:52, and here is the plan I see:\n\n1. Fix it.\n' "$B" > "$T/lbl2.md"
check "a time, or a colon before a list, is not a label" 0 "$(python3 "$R/bin/post-lint" "$T/lbl2.md" --parent none 2>&1 | grep -c 'a label opening a sentence')"
printf '%s Two commits rated.\n\nCI on %s: green\n\nCI on `%s`: red: check (ubuntu)\n\nCI on main: green\n\nCI on `main`: green\n\nCI on `%s`: skipped\n\nCI on %s: none  \n' "$B" 1111111111111111111111111111111111111aaf 1111111111111111111111111111111111111aaf 1111111111111111111111111111111111111aa1 1111111111111111111111111111111111111aaf > "$T/lbl3.md"
check "a review's whole CI line, its SHA bare or in code, is not a label; CI on a branch, bare or in code, is, and so is a state the review never writes" 3 "$(python3 "$R/bin/post-lint" "$T/lbl3.md" --kind reply --parent none 2>&1 | grep -c 'a label opening a sentence')"
printf '%s Fixes the leak.\n\n<details>\n<summary>Refactor pass, run 2 (head abc1234)</summary>\n\nS1 and S2. %s\n</details>\n' "$B" "$(printf 'word %.0s' $(seq 300))" > "$T/rpb.md"
printf '%s Fixes the leak.\n\n<details>\n<summary>Approach (head abc1234)</summary>\n\n%s\n</details>\n' "$B" "$(printf 'word %.0s' $(seq 300))" > "$T/apb.md"
check "an Approach block collapsed in a PR body is not counted" 0 "$(python3 "$R/bin/post-lint" "$T/apb.md" --kind pr --parent none 2>&1 | grep -c 'words >')"
check "the converge steps' runs collapsed in a PR body are not linted or counted" 0 "$(python3 "$R/bin/post-lint" "$T/rpb.md" --kind pr --parent none 2>&1 | grep -c 'internal label\|words >')"
# a PR body of 280 prose words plus <extra>: prose moved into a table or a code block still counts, data doesn't
tblint() { printf 'Fixes the leak. %s\n\n%s\n' "$(printf 'word %.0s' $(seq 280))" "$1" > "$T/tb.md"; python3 "$R/bin/post-lint" "$T/tb.md" --kind pr --parent none 2>&1 | grep -c 'words >'; }
SETUP='Each run started from a cold cache on the same laptop with nothing else running, three warmups first, and the median of ten runs reported.'
check "a prose sentence moved into a table row counts" 1 "$(tblint "$(printf '| Run | main | head |\n|---|---|---|\n| setup | %s | same |\n| p50 | 22.6 s | 6.1 s |' "$SETUP")")"
check "a note in a one-cell table counts" 1 "$(tblint "$(printf '| Note |\n|---|\n| The old cache path stays readable for one more release, so that a rollback to the previous version keeps finding its files. |')")"
check "a data table of numbers, names and statuses stays free" 0 "$(tblint "$(printf '| Test | main | head | Result |\n|---|---|---|---|\n'; for i in $(seq 40); do printf '| `case-%s` | 22.6 s, peak 1008 MiB | 6.1 s, peak 329 MiB | pass |\n' "$i"; done)")"
check "prose lines in a code block count" 1 "$(tblint "$(printf '```\n%s\n%s\n```' "$SETUP" "$SETUP")")"
check "commands, paths and results in a code block stay free" 0 "$(tblint "$(printf '```bash\npnpm --filter api test -- stats\ncat /tmp/bench/out.txt\npnpm test -> exit 0\nrequests per second 1204 1187 1199 1210\n```')")"
printf '%s Draft until the release ships.\n\nThe fix.\n' "$B" > "$T/st.md"
check "a PR body that opens with its status is flagged" 1 "$(python3 "$R/bin/post-lint" "$T/st.md" --kind pr --parent none 2>&1 | grep -c 'opens with its status')"
printf '%s Routes after vike(app) skip the auth +middleware. This PR runs it first.\n\nDraft until the release ships.\n' "$B" > "$T/st2.md"
check "status after the opening is fine" 0 "$(python3 "$R/bin/post-lint" "$T/st2.md" --kind pr --parent none 2>&1 | grep -c 'opens with its status')"
# ---------- post-lint + pre-bash-guard: a draft PR's body says why it's a draft, on a bold State line under the badge ----------
# ---------- post-lint: a ready PR body follows pull-request §Body's template ----------
printf 'Compression stopped after sirv() answered; this PR runs it.\n\nA wall of prose about it.\n' > "$T/s7a.md"
printf 'Compression stopped after sirv() answered; this PR runs it.\n\n### What you should see\n\n**1.** main, then this PR:\n\n```\ncurl -sI /a.js | grep content-encoding\n```\n' > "$T/s7b.md"
check "a ready PR body without What you should see is flagged" 1 "$(python3 "$R/bin/post-lint" "$T/s7a.md" --kind pr --parent none 2>&1 | grep -c 'pull-request §Body')"
check "one with numbered evidence passes" 0 "$(python3 "$R/bin/post-lint" "$T/s7b.md" --kind pr --parent none 2>&1 | grep -c 'pull-request §Body')"
printf 'Compression stopped after sirv() answered; this PR runs it.\n\n### What you should see\n\n**1.** the asset arrives compressed:\n\n<img width="600" alt="gzip" src="https://example.invalid/a.png" />\n' > "$T/s7c.md"
check "an uploaded image counts as the evidence" 0 "$(python3 "$R/bin/post-lint" "$T/s7c.md" --kind pr --parent none 2>&1 | grep -c 'pull-request §Body')"
printf 'Compression stopped after sirv() answered; this PR runs it.\n\n<details><summary>Evidence</summary>\n\n### What you should see\n\n**1.** main, then this PR:\n\n```\ncurl -sI /a.js\n```\n</details>\n' > "$T/s7d.md"
check "evidence only inside <details> is flagged" 1 "$(python3 "$R/bin/post-lint" "$T/s7d.md" --kind pr --parent none 2>&1 | grep -c 'pull-request §Body')"
printf 'Compression stopped after sirv() answered; this PR runs it.\n\n### What you should see\n\nThe asset arrives compressed now, as the curl output shows when you run it.\n' > "$T/s7e.md"
check "a section without numbered evidence is flagged" 1 "$(python3 "$R/bin/post-lint" "$T/s7e.md" --kind pr --parent none 2>&1 | grep -c 'pull-request §Body')"
check "a draft's body needn't have it yet" 0 "$(printf '**State: draft** (waits on the release)\n\nCompression stopped after sirv() answered.\n' > "$T/s7f.md"; python3 "$R/bin/post-lint" "$T/s7f.md" --kind pr --draft --parent none 2>&1 | grep -c 'pull-request §Body')"
dlint() { python3 "$R/bin/post-lint" "$T/ds.md" --kind pr --parent none "$@" 2>&1 | grep -c "State line\|State: draft\|opens with its status"; }
printf '%s\n**State: draft** (waits on the Vike release with vikejs/vike#3594)\n\nRoutes after vike(app) skip the auth +middleware. This PR runs it first.\n' "$B" > "$T/ds.md"
check "a draft's body with its State line passes" 0 "$(dlint --draft)"
check "the same line in a body that isn't a draft is flagged" 1 "$(dlint)"
sed -i 's/^\*\*State: draft\*\* (.*)$/**State: draft** ( )/' "$T/ds.md"
check "a State line with no reason is flagged" 1 "$(dlint --draft)"
sed -i '/^\*\*State:/d' "$T/ds.md"
check "a draft's body without its State line is flagged" 1 "$(dlint --draft)"
check "a body that isn't a draft needs no State line" 0 "$(dlint)"
printf '%s\n**State: draft** (my bug check is still running)\n\nDraft: waits on the release.\n\nThe fix.\n' "$B" > "$T/ds.md"
check "under the State line, a status opener is still flagged" 1 "$(dlint --draft)"
mkdir -p "$T/drafts/dsd"; printf '%s *Opus 5.5 (high effort) wrote this.*\n**State: draft** (my bug check is still running)\n\nRoutes after vike(app) skip the auth +middleware. This PR runs it first.\n' '<img src="https://github.com/claude.png" width="20" height="20" alt="Claude">' > "$T/drafts/dsd/pr.md"
echo CLEAN > "$T/drafts/dsd/pr.review.out"; python3 "$R/bin/post-lint" "$T/drafts/dsd/pr.md" --kind pr --parent none --draft >/dev/null 2>&1; rv "$T/drafts/dsd/pr.review.out"
check "gate-pass replays --draft from the .lint record (without it the State line fails)" 0 "$(bash "$R/bin/gate-pass" "$T/drafts/dsd/pr.md" "$T/drafts/dsd/pr.review.out" >/dev/null 2>&1; echo $?)"
sed -i 's/runs it first/runs it before them/' "$T/drafts/dsd/pr.md"; touch -d '+2 minutes' "$T/drafts/dsd/pr.review.out"
check "BLOCK: gate-pass on a draft edited after its review's launch (a trim to the ceiling), its output touched since, naming post steps 2 and 3" "1 1" "$(bash "$R/bin/gate-pass" "$T/drafts/dsd/pr.md" "$T/drafts/dsd/pr.review.out" >"$T/drafts/dsd/gp.out" 2>&1; echo $?) $(grep -c 'changed after its review.*post step 2.*post step 3' "$T/drafts/dsd/gp.out")"
dguard() { # body file -> exit code of the guard on `gh pr create --draft`
  python3 -c 'import json,sys; print(json.dumps({"tool_input":{"command":"gh pr create --draft --repo o/r --title \"$(cat /w/drafts/title.md)\" --body-file "+sys.argv[1]},"cwd":sys.argv[2]}))' "$1" "$TCO" \
    | MERGEWORTHY_WATCHER=off python3 "$R/hooks/pre-bash-guard.py" 2>"$T/err"; echo $?
}
printf '%s\nRoutes after vike(app) skip the auth +middleware. This PR runs it first.\n' "$B" > "$T/dg.md"; sha256sum "$T/dg.md" | cut -d' ' -f1 > "$T/dg.md.gate"
check "BLOCK: gh pr create --draft with a body that doesn't say why it's a draft" "2 1" "$(dguard "$T/dg.md") $(grep -c 'State: draft' "$T/err")"
printf '%s\n**State: draft** (my bug check is still running)\n\nRoutes after vike(app) skip the auth +middleware. This PR runs it first.\n' "$B" > "$T/dg.md"; sha256sum "$T/dg.md" | cut -d' ' -f1 > "$T/dg.md.gate"
check "gh pr create --draft with the State line, gated, passes" 0 "$(dguard "$T/dg.md")"
# ---------- post-lint + pre-bash-guard: a repo whose project file says `Language: hu` gets its checks in Hungarian ----------
mkdir -p "$HOME/.mergeworthy/projects/acme"; HUP="$HOME/.mergeworthy/projects/acme/hu.md"
cat > "$T/hu.md" <<'EOF'
<img src="https://github.com/claude.png" width="20" height="20" alt="Claude"> *Az Opus 5.5 (közepes erőfeszítés) írta ezt és a kódot; egy második Opus 5.5 (nagyon magas erőfeszítés) ellenőrizte.*
**Állapot: piszkozat** (a CI futtatója nem működik)

A feltöltés elakad nagy fájloknál. Ez az MR darabokban küldi a fájlt.

| Megjegyzés | Fajta | Blokkolja a beolvasztást | Következő |
|---|---|---|---|
| A régi kliens nem darabol | hiba | nem | javítva: abc1234 |

### Döntés: darabméret

```py
CHUNK = 5 * 1024 * 1024
```

(a) 5 MB: kevesebb kérés.
(b) 1 MB: gyorsabb újrapróbálás.

Az (a) lehetőséget választottam, mert kevesebb kérést küld.

<details>
<summary>Ellenőrzések (head abc1234)</summary>

pytest unit_tests -> exit 0
</details>
EOF
cp "$T/hu.md" "$T/hu0.md"
hulint() { MERGEWORTHY_BADGE=on python3 "$R/bin/post-lint" "$T/hu.md" --kind pr --draft --repo acme/hu --parent none >"$T/hu.out" 2>&1; echo $?; }
printf '# acme/hu\n\n## PR conventions\n- Language: hu\n' > "$HUP"
check "a Hungarian draft PR body passes post-lint under Language: hu" 0 "$(hulint)"
printf '# acme/hu\n\n## PR conventions\n- Titles: sentence case.\n' > "$HUP"
check "BLOCK: the same body with no Language line, on its State line and effort words" "1 1 1" "$(hulint) $(grep -c 'State: draft' "$T/hu.out") $(grep -c 'model line without effort' "$T/hu.out")"
printf '# acme/hu\n\nLanguage: hu\n' > "$HUP"
check "BLOCK: under Language: hu, an English State line and a decision without its Hungarian pick" "1 1 1" "$(sed -i 's/^\*\*Állapot: piszkozat\*\*/**State: draft**/; s/^Az (a) lehetőséget választottam/I picked (a)/' "$T/hu.md"; hulint) $(grep -c 'Állapot: piszkozat' "$T/hu.out") $(grep -c 'választottam' "$T/hu.out")"
# slh <finding> <draft>: sl under Language: hu
slh() { printf '%s\n' "$2" > "$T/st.md"; local out rc; out=$(MERGEWORTHY_BADGE=off python3 "$R/bin/post-lint" "$T/st.md" --kind status --repo acme/hu --parent none 2>/dev/null); rc=$?; [ -n "$1" ] || { echo "$rc"; return; }; printf '%s\n' "$out" | grep -c "$1"; }
check "status under Language: hu: a deadline with -ig, an action sentence and an English status pass" "0 0 0" "$(slh '' "Mergelem az !1-et, $FUT-ig.") $(slh '' "Átnézem a javítást. A jelentés $FUT-ig jön.") $(slh '' "I'll merge it by $FUT.")"
check "status under Language: hu: actions that share a stem with an observation (visit, switch, meet, comment on) are listed and pass" "0 0 0 0 0" "$(slh '' "Meglátogatom az oldalt. Átnézem $FUT-ig.") $(slh '' "Meglátogatjuk az oldalt. Átnézem $FUT-ig.") $(slh '' "Kapcsolom a zászlót. Átnézem $FUT-ig.") $(slh '' "Találkozom a karbantartóval. Átnézem $FUT-ig.") $(slh '' "Észrevételezem a PR-t. Átnézem $FUT-ig.")"
check "status under Language: hu: a past verb, an observation (a prefixed one too), a result, a verb outside the list, a claim, a relative time and no deadline are findings; listed actions, prefixed ones too, are not" "1 1 1 1 1 1 1 1 0 0 0 0 0 0 0 0 1 1 1" "$(slh 'says neither' "Megnéztem a naplót. Átnézem $FUT-ig.") $(slh 'says neither' "Látom az eltérést. Átnézem $FUT-ig.") $(slh 'says neither' "Észreveszem az eltérést. Átnézem $FUT-ig.") $(slh 'says neither' "Észlelem az eltérést. Átnézem $FUT-ig.") $(slh 'says neither' "Megtalálom az eltérést. Átnézem $FUT-ig.") $(slh 'says neither' "Sikeresek a tesztek. Átnézem $FUT-ig.") $(slh 'says neither' "Zöldek a tesztek. Átnézem $FUT-ig.") $(slh 'says neither' "Gondolom, rendben van. Átnézem $FUT-ig.") $(slh 'says neither' "Megnézem a naplót. Átnézem $FUT-ig.") $(slh 'says neither' "Kijavítom a hibát. Átnézem $FUT-ig.") $(slh 'says neither' "Elküldöm a választ. Átnézem $FUT-ig.") $(slh 'says neither' "Frissítem a leírást. Átnézem $FUT-ig.") $(slh 'says neither' "Letöltöm a csomagot. Átnézem $FUT-ig.") $(slh 'says neither' "Áttekintem a kódot. Átnézem $FUT-ig.") $(slh 'says neither' "Ráfuttatjuk a teszteket az ágra. Átnézem $FUT-ig.") $(slh 'says neither' "Dolgozom rajta. Írok a karbantartónak. Átnézem $FUT-ig.") $(slh 'is a claim' "Átnézem, mert elbukott, $FUT-ig.") $(slh 'relative time' "Átnézem holnap, a többit $FUT-ig.") $(slh "say by when, as an ISO time in UTC ('2026-10-28T16:00Z-ig')" 'Átnézem a javítást.')"
printf '%s\nA feltöltés elakad nagy fájloknál. Ez az MR darabokban küldi a fájlt.\n\n### Amit látni fogsz\n\n**1.** Egy 50 MB-os fájl feltöltése:\n\n```\nPOST /upload -> 201\n```\n' "$B" > "$T/hus.md"
check "a ready Hungarian body's evidence heading passes under Language: hu, not without it" "0 1" "$(python3 "$R/bin/post-lint" "$T/hus.md" --kind pr --repo acme/hu --parent none 2>&1 | grep -c 'pull-request §Body') $(python3 "$R/bin/post-lint" "$T/hus.md" --kind pr --repo acme/en --parent none 2>&1 | grep -c 'pull-request §Body')"
TPP="$HOME/.mergeworthy/projects/acme"; printf '# acme/tpl\n\n## PR conventions\n- PR template: .github/PULL_REQUEST_TEMPLATE.md: `## Why`, `## How`\n- Issue template: .github/ISSUE_TEMPLATE/bug.yml: `### Description`, `### Reproduction`\n' > "$TPP/tpl.md"
printf '# acme/none\n\n## PR conventions\n- PR template: none\n- Issue template: none\n' > "$TPP/none.md"; printf '# acme/noline\n\n## PR conventions\n- Squash.\n' > "$TPP/noline.md"
printf '%s\n## Why\n\nUploads stall on big files.\n\n## How\n\nThis PR sends the file in chunks.\n\n**1.** A 50 MB upload:\n\n```\nPOST /upload -> 201\n```\n' "$B" > "$T/tpl.md"
sed 's/^## How$/### What you should see/; /^## Why$/d' "$T/tpl.md" > "$T/see.md"
tpl() { python3 "$R/bin/post-lint" "$T/${2:-tpl}.md" --kind pr --repo "$1" --parent none 2>&1 | grep -c "${3:-pull-request §Body}"; }
check "a template repo's body with its headings and numbered evidence under one passes; without a project file it needs What you should see" "0 1" "$(tpl acme/tpl) $(tpl acme/en)"
check "PR template: none, like no project file, passes What you should see and fails the template body, asking for no line" "0 1 0 0" "$(tpl acme/none see) $(tpl acme/none) $(tpl acme/none see "no 'PR template:' line") $(tpl acme/en see "no 'PR template:' line")"
check "BLOCK: a project file without a PR template: line asks for it, beside today's check" "1 0" "$(tpl acme/noline see "no 'PR template:' line") $(tpl acme/noline see)"
TW="$T/tplw"; mkdir -p "$TW/drafts"; cp "$T/see.md" "$TW/drafts/see.md"; echo acme/noline > "$TW/repos.txt"
check "without --repo the template check doesn't run, though repos.txt names a repo whose project file lacks the line" 0 "$(cd "$T" && python3 "$R/bin/post-lint" "$TW/drafts/see.md" --kind pr --parent none 2>&1 | grep -c "no 'PR template:' line")"
check "BLOCK: a template repo's body that drops a template heading" 1 "$(sed 's/^## Why$/## Motivation/' "$T/tpl.md" > "$T/tpd.md"; tpl acme/tpl tpd)"
check "BLOCK: a template repo's body without numbered evidence" 1 "$(sed 's/^\*\*1\.\*\* //' "$T/tpl.md" > "$T/tpd.md"; tpl acme/tpl tpd)"
printf '%s\nUploads stall on big files.\n\n### Description\n\nA 50 MB upload never finishes.\n\n### Reproduction\n\n1. Open /upload.\n2. Pick a 50 MB file.\n\n```\nPOST /upload -> pending\n```\n' "$B" > "$T/tpi.md"
sed 's/^### Reproduction$/### How to reproduce/; /^### Description$/d' "$T/tpi.md" > "$T/rep.md"
tpi() { python3 "$R/bin/post-lint" "$T/${2:-tpi}.md" --kind issue --repo "$1" --parent none 2>&1 | grep -c "${3:-open-issue}"; }
check "a template repo's issue with its headings and steps under one passes; without a project file it needs How to reproduce" "0 1" "$(tpi acme/tpl) $(tpi acme/en)"
check "Issue template: none, like no project file, passes How to reproduce and fails the template issue, asking for no line" "0 1 0 0" "$(tpi acme/none rep) $(tpi acme/none) $(tpi acme/none rep "no 'Issue template:' line") $(tpi acme/en rep "no 'Issue template:' line")"
check "BLOCK: a project file without an Issue template: line asks for it, beside today's check" "1 0" "$(tpi acme/noline rep "no 'Issue template:' line") $(tpi acme/noline rep)"
check "BLOCK: a template repo's issue that drops a template heading" 1 "$(sed 's/^### Description$/### Summary/' "$T/tpi.md" > "$T/tpd.md"; tpi acme/tpl tpd)"
check "BLOCK: a template repo's issue with more than 3 steps under its heading, shown only in a still" 1 "$(sed 's/^2\. Pick a 50 MB file\.$/2. Pick a file.\n3. Press Upload.\n4. Wait.\n\n![](https:\/\/x\/s.png)/; /^```/,/^```/d' "$T/tpi.md" > "$T/tpd.md"; tpi acme/tpl tpd 'only in stills')"
hdguard() { python3 -c 'import json,sys; print(json.dumps({"tool_input":{"command":"gh pr create --draft --repo acme/hu --title \"$(cat /w/drafts/title.md)\" --body-file "+sys.argv[1]},"cwd":sys.argv[2]}))' "$1" "$TCO" \
    | MERGEWORTHY_WATCHER=off python3 "$R/hooks/pre-bash-guard.py" 2>"$T/err"; echo $?; }
printf '%s\n**Állapot: piszkozat** (a CI futtatója nem működik)\n\nA feltöltés elakad nagy fájloknál.\n' "$B" > "$T/hdg.md"; sha256sum "$T/hdg.md" | cut -d' ' -f1 > "$T/hdg.md.gate"
check "gh pr create --draft without --repo takes the language of GH_REPO, not of the checkout's origin" 0 "$(python3 -c 'import json,sys; print(json.dumps({"tool_input":{"command":"GH_REPO=acme/hu gh pr create --draft --title \"$(cat /w/drafts/title.md)\" --body-file "+sys.argv[1]},"cwd":sys.argv[2]}))' "$T/hdg.md" "$TCO" \
  | MERGEWORTHY_WATCHER=off python3 "$R/hooks/pre-bash-guard.py" 2>"$T/err"; echo $?)"
check "gh pr create --draft accepts the Hungarian State line under Language: hu, and blocks it without" "0 2" "$(hdguard "$T/hdg.md") $(printf '# acme/hu\n' > "$HUP"; hdguard "$T/hdg.md")"
# without --repo (the livekit session's calls), the language comes from the draft's watch dir: the repos.txt above it
LK="$T/lkw"; mkdir -p "$LK/drafts"; cp "$T/hu0.md" "$LK/drafts/mr.md"; echo CLEAN > "$LK/drafts/mr.review.out"; printf '# acme/hu\n\nLanguage: hu\n' > "$HUP"
lkgp() { (cd "$T" && MERGEWORTHY_BADGE=on python3 "$R/bin/post-lint" "$LK/drafts/mr.md" --kind pr --draft >/dev/null 2>&1; rv "$LK/drafts/mr.review.out"; MERGEWORTHY_BADGE=on GATED_POSTS="$T/gp.txt" bash "$R/bin/gate-pass" "$LK/drafts/mr.md" "$LK/drafts/mr.review.out" >"$T/lk.out" 2>&1; echo $?); }  # gate-pass reruns post-lint with the flags it passed with
echo 'gitlab.com/acme/hu' > "$LK/repos.txt"
check "a Hungarian draft linted and gate-passed with --kind pr --draft and no --repo passes: its watch dir's repos.txt names the repo" 0 "$(lkgp)"
printf 'gitlab.com/acme/hu\nacme/en\n' > "$LK/repos.txt"; printf 'acme/en 3\n' > "$LK/threads.txt"
check "BLOCK: a watch dir with two repos where threads.txt names the English one, so the English checks apply" "1 1" "$(lkgp) $(grep -c 'State: draft' "$T/lk.out")"
printf 'gitlab.com/acme/hu 184\nacme/en 3\n' > "$LK/threads.txt"
check "BLOCK: two repos that threads.txt doesn't single out: a finding asking for --repo" "1 1" "$(lkgp) $(grep -c 'pass --repo' "$T/lk.out")"
printf 'gitlab.com/acme/hu 184\n' > "$LK/threads.txt"
check "two repos, threads.txt naming one: that one's language" 0 "$(lkgp)"
# the umbrella's headings in the repo's language (task §Umbrella)
printf '## Döntések\n\nMinden eddigi döntés, a forrásával.\n\n### Folyamat és követelmények\n- Minden magyarul ([link](https://example.invalid/1))\n\n### Elfogadva\n- A darabméret 5 MB ([link](https://example.invalid/2))\n' > "$T/hud.md"
check "BLOCK: a Hungarian Decisions comment without its '### Nyitott' section, under Language: hu" 1 "$(python3 "$R/bin/post-lint" "$T/hud.md" --kind tracker --repo acme/hu --parent none 2>&1 | grep -c "needs a '### Nyitott' section")"
printf 'Title: Követés: kárbejelentés\n\n## Folyamatban\n- [ ] gitlab.com/acme/hu!3: a feltöltés\n' > "$T/hut.md"
check "a Hungarian umbrella title 'Követés: …' passes under Language: hu" 0 "$(python3 "$R/bin/post-lint" "$T/hut.md" --kind tracker --repo acme/hu --parent none 2>&1 | grep -c "the title starts")"
rm -f "$HUP"
printf '%s Two fundamental issues remain.\n' "$B" > "$T/fund.md"
check "a difficulty word without its scope is flagged" 1 "$(python3 "$R/bin/post-lint" "$T/fund.md" --kind issue --parent none 2>&1 | grep -c 'what it.s hard for')"
# the budget grows with the questions in the comment answered
printf 'One? Two? Three?\n' > "$T/q.parent.md"
printf '%s %s\n' "$B" "$(printf 'word %.0s' $(seq 350))" > "$T/q.md"
check "a reply of 350 words is over the ceiling, however many questions" 1 "$(python3 "$R/bin/post-lint" "$T/q.md" --parent "$T/q.parent.md" 2>&1 | grep -c 'for a reply')"
printf 'One?\n' > "$T/q1.parent.md"
check "the same reply to one question is over budget" 1 "$(python3 "$R/bin/post-lint" "$T/q.md" --parent "$T/q1.parent.md" 2>&1 | grep -c 'for a reply')"
printf 'See https://x.io/a?b=1 and https://x.io/c?d=2.\n```\na ? b : c ? d : e\n```\nOK?\n' > "$T/q2.parent.md"
check "question marks in URLs and code don't count" 1 "$(python3 "$R/bin/post-lint" "$T/q.md" --parent "$T/q2.parent.md" 2>&1 | grep -c 'for a reply')"
cp "$T/q.parent.md" "$T/q3.parent.md"; cp "$T/q.md" "$T/q3.md"
check "--parent none ignores a parent file next to the draft" 1 "$(python3 "$R/bin/post-lint" "$T/q3.md" --parent none 2>&1 | grep -c 'for a reply')"
for s in 'Fundamental problems remain in this design.' 'It is impossible to fix this.' 'The fix is impossible.'; do
  printf '%s %s\n' "$B" "$s" > "$T/fund3.md"
  check "flagged: $s" 1 "$(python3 "$R/bin/post-lint" "$T/fund3.md" --kind issue --parent none 2>&1 | grep -c 'what it.s hard for')"
done
for s in 'This fundamentally changes the public API.' 'The guard covers an impossible state.' 'A fundamental issue for the adapter remains.'; do
  printf '%s %s\n' "$B" "$s" > "$T/fund3.md"
  check "passes: $s" 0 "$(python3 "$R/bin/post-lint" "$T/fund3.md" --kind issue --parent none 2>&1 | grep -c 'what it.s hard for')"
done
printf '%s A problem fundamental to one injection point; "fundamental" was the wrong word.\n' "$B" > "$T/fund2.md"
check "a scoped or quoted difficulty word passes" 0 "$(python3 "$R/bin/post-lint" "$T/fund2.md" --kind issue --parent none 2>&1 | grep -c 'what it.s hard for')"
# ---------- post-lint: an issue a newcomer can find (open-issue, evidence) ----------
ilint() { python3 "$R/bin/post-lint" "$1" --kind issue --parent none 2>&1 | grep -c "$2"; }
printf '%s The invoice keeps the winning account, not the typed one.\n' "$B" > "$T/i0.md"
check "a badge alone is no evidence" 1 "$(ilint "$T/i0.md" 'no evidence')"
check "an issue needs How to reproduce" 1 "$(ilint "$T/i0.md" 'no .### How to reproduce')"
printf '%s The list shows the winning account.\n\n### How to reproduce\n\n1. Log in as a manager, open /invoices\n2. See the account column\n\n![list](/abs/list.png)\n' "$B" > "$T/i1.md"
check "one screen in a screenshot passes" 0 "$(python3 "$R/bin/post-lint" "$T/i1.md" --kind issue --parent none 2>&1 | grep -c 'evidence\|How to reproduce\|video')"
printf '%s The saved invoice drops the typed account.\n\n### How to reproduce\n\n1. Log in as a manager\n2. Open a won job\n3. Create an invoice with another account\n4. Save, then see the list\n\n![list](/abs/list.png)\n' "$B" > "$T/i2.md"
check "a multi-step flow in stills needs a video" 1 "$(ilint "$T/i2.md" 'record a video')"
sed 's#/abs/list.png#/abs/flow.mp4#' "$T/i2.md" > "$T/i3.md"
check "the flow as a video passes" 0 "$(ilint "$T/i3.md" 'video\|evidence')"
printf '%s CI runs no tests.\n\n### How to reproduce\n\n1. Run the backend tests\n\n```\n$ pnpm test\nUnknown option --threads\n```\n' "$B" > "$T/i4.md"
check "no screen: the command and output pass" 0 "$(ilint "$T/i4.md" 'evidence')"
{ printf '%s Who picks the payout account?\n\n### How to reproduce\n\n1. Open /invoices\n\n![list](/abs/list.png)\n\n### Options\n\n' "$B"; printf 'word %.0s' $(seq 120); echo; } > "$T/i5.md"
check "a decision issue gets a word budget, not 400 characters" 0 "$(ilint "$T/i5.md" 'for an issue\|decision issue')"
# a finding issue counts its prose as a PR body does: a log in a code block isn't counted, prose moved into code or a table is, and its reproduction section is required, not counted
printf '# acme/bug\n\n## PR conventions\n- PR template: none\n- Issue template: .github/ISSUE_TEMPLATE/bug.yml: `### Area`, `### Steps to reproduce`, `### Expected behavior`, `### Actual behavior`, `### Impact`\n' > "$TPP/bug.md"
ibug() { printf '%s### Area\n\napps/server\n\n### %s\n\n1. A delegated Claude child awaits a Monitor.\n2. It ends while a wake run is mid-request.\n\n### Expected behavior\n\nThe task waits for the wake'\''s text.\n%b\n### Actual behavior\n\nIt completes with stale text, then the detach kills the wake:\n\n```\n14:47:32.381 background tasks []\n14:47:32.398 task completed\n14:47:32.426 query.close\n14:47:32.429 wake failed\n```\n\n### Impact\n\nMajor degradation or frequent failure\n' "$B" "${3:-Steps to reproduce}" "$2" > "$T/$1.md"; }
S=('The wake run had already sent its request when the task ended.' 'The detach then closed the query under it.' 'Nothing in the log says why the wake failed.' 'A user sees the child finish with an old answer.' 'The parent thread then acts on that answer as if it were new.' 'The next wake starts from the stale state again.' 'Only a restart of the thread clears it.')
ibug ilog ''; ibug ilong "\n${S[*]}\n"; ibug icode "\n\`\`\`\n$(printf '%s\\n' "${S[@]}")\`\`\`\n"; ibug itab "\n| Why |\n|---|\n$(printf '| %s |\\n' "${S[@]}")"
ibug isee "\n### How to see\n\n${S[*]}\n" 'How to reproduce'
check "a templated issue with a four-line log and Steps to reproduce passes the 400 characters, with and without its project file" "0 0" "$(tpi acme/bug ilog '400 for an issue') $(ilint "$T/ilog.md" '400 for an issue')"
check "BLOCK: the same issue with seven sentences more under Expected behavior" 1 "$(ilint "$T/ilong.md" '400 for an issue')"
check "BLOCK: those sentences moved into a code block" 1 "$(ilint "$T/icode.md" '400 for an issue')"
check "BLOCK: those sentences moved into a one-column table" 1 "$(ilint "$T/itab.md" '400 for an issue')"
check "the 400-character finding says a URL counts three characters" 1 "$(ilint "$T/ilong.md" 'a URL as three characters and a Markdown image as none)')"
check "a How to see section's prose isn't counted, as How to reproduce's isn't" 0 "$(ilint "$T/isee.md" '400 for an issue')"
{ printf '%s Who picks the payout account?\n\n### How to reproduce\n\n1. Open /invoices\n\n![list](/abs/list.png)\n\n### Options\n\n```\n' "$B"; printf 'get(a) -> b\n%.0s' $(seq 150); printf '```\n'; } > "$T/i6.md"
check "BLOCK: a decision issue's code counts toward its 400 words" 1 "$(ilint "$T/i6.md" 'decision issue')"
# the reproduction section as it renders: a '#' line in code is no heading, a subheading stays in it, and a heading matches by its whole text
printf '%s The worker test run fails on a clean checkout.\n\n### How to reproduce\n\n```sh\n# Run this on the worker\npnpm test\n```\n\n### Actual behavior\n\nThe worker exits before any test file is loaded.\nThe runner then reports every suite as skipped.\nNothing in the output names the missing option.\nA second run on the same checkout fails the same way.\n' "$B" > "$T/r1.md"
check "a shell comment in the reproduction's code is no heading, so the short issue passes" 0 "$(ilint "$T/r1.md" '400 for an issue')"
{ printf '%s The worker test run fails on a clean checkout.\n\n### How to reproduce\n\n1. Run pnpm test\n\n### Actual behavior\n\n```\n### How to reproduce\n' "$B"; printf '%s\n' "${S[@]}" 'The worker never says which option it rejected.' 'A second run on the same checkout fails the same way.'; printf '```\n'; } > "$T/r2.md"
check "BLOCK: a reproduction heading inside code exempts nothing" 1 "$(ilint "$T/r2.md" '400 for an issue')"
printf '%s The worker test run fails.\n\n```sh\n# How to reproduce\npnpm test\n```\n' "$B" > "$T/r3.md"
check "BLOCK: a reproduction heading inside code is no reproduction section" 1 "$(ilint "$T/r3.md" 'no .### How to reproduce')"
printf '%s The worker drops the job after a restart.\n\n### How to reproduce\n\n1. Queue a job\n\n#### Restart the worker\n\n%s\n\n![queue](/abs/queue.png)\n' "$B" "${S[*]}" > "$T/r4.md"
check "a subheading stays in its reproduction section" 0 "$(ilint "$T/r4.md" '400 for an issue')"
printf '%s The worker drops the job after a restart.\n\n### How to reproduce\n\n1. Queue a job, restart the worker\n\n### How to see the expected result\n\n%s\n\n![queue](/abs/queue.png)\n' "$B" "${S[*]}" > "$T/r5.md"
check "BLOCK: a heading that only starts like a reproduction heading is counted" 1 "$(ilint "$T/r5.md" '400 for an issue')"
printf '%s### Description\n\nThe server drops the upgrade header behind a proxy.\n\n### Reproduction\n\n%s\n\n![proxy](/abs/proxy.png)\n' "$B" "${S[*]} ${S[*]}" > "$T/r6.md"
check "a template's Reproduction section isn't counted either" 0 "$(tpi acme/tpl r6 '400 for an issue')"
{ printf '%s Who picks the payout account?\n\n### How to reproduce\n\n```\n' "$B"; printf 'check object %s unreadable expected account\n' $(seq 70); printf '```\n\n### Options\n\n(a) The typed account. (b) The winning account. I recommend (a).\n'; } > "$T/r7.md"
check "a decision issue's reproduction stays out of its 400 words" 0 "$(ilint "$T/r7.md" 'decision issue')"
# the still-image check counts each reproduction action once: a subsection inside a template heading's span, or a numbered line in code, adds none
printf '%s### Description\n\nThe upload stalls.\n\n#### How to reproduce\n\n1. Open /upload\n2. Pick a 50 MB file\n\n![upload](/abs/upload.png)\n' "$B" > "$T/r8.md"
printf '%s Totals skip the last row.\n\n### How to reproduce\n\n1. Import this file\n2. Open /report\n\n```md\n# Expense report\n1. Taxi\n2. Hotel\n```\n\n![report](/abs/report.png)\n' "$B" > "$T/r9.md"
check "two actions in a template's nested reproduction, or beside a numbered fixture in code, are two steps" "0 0" "$(tpi acme/tpl r8 'record a video') $(ilint "$T/r9.md" 'record a video')"
# ---------- pre-bash-guard: no foreground waits ----------
wait_guard() { # command background(true|false)
  python3 -c 'import json,sys; print(json.dumps({"tool_input":{"command":sys.argv[1],"run_in_background":sys.argv[2]=="true"},"cwd":sys.argv[3]}))' "$1" "$2" "$T" \
    | python3 "$R/hooks/pre-bash-guard.py" 2>/dev/null; echo $?
}
check "BLOCK: a foreground until-sleep loop" 2 "$(wait_guard 'until [ -s out.md ]; do sleep 20; done; cat out.md' false)"
check "the same loop in the background passes" 0 "$(wait_guard 'until [ -s out.md ]; do sleep 20; done; cat out.md' true)"
check "a plain sleep passes" 0 "$(wait_guard 'sleep 2; ls' false)"
check "a loop written into a file by a heredoc passes: nothing waits" 0 "$(wait_guard "$(printf 'cat > x.md <<EOF\nuntil done; do sleep 5; done\nEOF')" false)"
check "a loop in a quoted argument passes" 0 "$(wait_guard "jq -n --arg s 'while true; do sleep 1; done' '\$s'" false)"
check "BLOCK: a loop a shell runs from a heredoc" 2 "$(wait_guard "$(printf 'bash <<EOF\nuntil [ -s out.md ]; do sleep 5; done\nEOF')" false)"
check "BLOCK: a loop running sleep by its path" 2 "$(wait_guard 'while true; do /usr/bin/sleep 1; done' false)"
check "BLOCK: a loop in bash -c" 2 "$(wait_guard "bash -c 'while true; do sleep 1; done'" false)"
check "BLOCK: a loop running bash -c or a heredoc script with a sleep" "2 2" "$(wait_guard "while true; do bash -c 'sleep 1'; done" false) $(wait_guard "$(printf 'while true; do bash <<EOF\nsleep 1\nEOF\ndone')" false)"
check "BLOCK: a loop sent to the background in a foreground command" 2 "$(wait_guard '(until [ -s out.md ]; do sleep 20; done) & wait' false)"
check "BLOCK: a loop with sleep in a command that doesn't parse" 2 "$(wait_guard 'until [ -s out.md ]; do sleep 20; done; echo "x' false)"
t3_child() { # T3's state with the session t3-child in a thread main-thread delegated, and t3-main in main-thread itself
  mkdir -p "$HOME/.t3/userdata"; python3 -c 'import sqlite3, sys; c = sqlite3.connect(sys.argv[1])
c.execute("create table orchestration_v2_projection_provider_threads (provider_thread_id text, thread_id text, payload_json text)")
c.execute("create table orchestration_v2_projection_subagents (subagent_id text, thread_id text, child_thread_id text)")
c.execute("""insert into orchestration_v2_projection_provider_threads values (\x27p1\x27, \x27child-thread\x27, \x27{"nativeThreadRef":{"nativeId":"t3-child"}}\x27), (\x27p2\x27, \x27main-thread\x27, \x27{"nativeThreadRef":{"nativeId":"t3-main"}}\x27)""")
c.execute("insert into orchestration_v2_projection_subagents values (\x27s1\x27, \x27main-thread\x27, \x27child-thread\x27)"); c.commit()' "$HOME/.t3/userdata/statev2.sqlite"; }
agent_wait() { # agent_id session_id: a foreground until-sleep loop
  python3 -c 'import json,sys; print(json.dumps({"tool_input":{"command":"until [ -s out.md ]; do sleep 20; done"},"cwd":sys.argv[1],"agent_id":sys.argv[2],"session_id":sys.argv[3]}))' "$T" "$1" "$2" \
    | python3 "$R/hooks/pre-bash-guard.py" 2>/dev/null; echo $?
}
t3_child
check "a subagent waits in the foreground for its own run: Claude Code's (agent_id) and a T3 child pass; the main session, under T3 too, is blocked" "0 0 2 2" \
  "$(agent_wait a1 s1) $(agent_wait '' t3-child) $(agent_wait '' s1) $(agent_wait '' t3-main)"
rm "$HOME/.t3/userdata/statev2.sqlite"
# ---------- pre-agent-dedupe: one agent per job ----------
launch_in() { python3 -c 'import json,sys,time; print(json.dumps({"tool_name":"mcp__t3-code__delegate_task","tool_input":{"task":sys.argv[1],"title":"t","clientRequestId":f"t-{time.time_ns()}-r1"}}))' "$1"; }
launch() { # task text; a launch that passes runs, so the PostToolUse half registers it
  launch_in "$1" | python3 "$R/hooks/pre-agent-dedupe.py" 2>/dev/null; local rc=$?
  [ $rc = 0 ] && launch_in "$1" | python3 "$R/hooks/pre-agent-dedupe.py" register; echo $rc
}
check "first launch of a ticket passes" 0 "$(launch 'Execute the ticket at /tmp/x/ticket-check.md exactly')"
check "BLOCK: a second launch of the same ticket" 2 "$(launch 'Retry: execute /tmp/x/ticket-check.md')"
check "another ticket passes" 0 "$(launch 'Execute /tmp/x/other.md')"
launch_in 'Execute /tmp/x/blocked.md' | python3 "$R/hooks/pre-agent-dedupe.py" >/dev/null 2>&1
check "a launch another hook blocked (never ran) leaves no job" 0 "$(launch 'Execute /tmp/x/blocked.md')"
# the answer names the event it ran on, as Claude Code requires before it takes the context (hookSpecificOutput.hookEventName)
ctx_of() { python3 -c 'import json, sys; o = json.load(sys.stdin)["hookSpecificOutput"]; print(int(o["hookEventName"] == sys.argv[1] and "do the step yourself" in o["additionalContext"]))' "$1"; }
refused() { python3 -c 'import json,sys; print(json.dumps({"tool_name":"mcp__t3-code__delegate_task","tool_input":{"task":sys.argv[1],"title":"t"},"tool_response":[{"type":"text","text":"code: parent_not_active"}]}))' "$1" | python3 "$R/hooks/pre-agent-dedupe.py" register; }
check "a launch T3 refused (parent_not_active) says what to do and leaves no job" "1 0" "$(refused 'Execute /tmp/x/refused.md' | ctx_of PostToolUse) $(launch 'Execute /tmp/x/refused.md')"
# T3 returns the refusal as an MCP error, so Claude Code runs PostToolUseFailure with it as the error: the same advice, and no job;
# a launch that failed otherwise leaves none either
failed_launch() { python3 -c 'import json,sys; print(json.dumps({"hook_event_name":"PostToolUseFailure","tool_name":"mcp__t3-code__delegate_task","tool_input":{"task":sys.argv[1],"title":"t"},"error":sys.argv[2]}))' "$1" "$2" | python3 "$R/hooks/pre-agent-dedupe.py" register; }
check "a launch T3 refused as an MCP error (PostToolUseFailure): the advice and no job; one that failed otherwise: nothing said, no job; hooks.json runs it there" "1 0 0 0 yes" \
  "$(failed_launch 'Execute /tmp/x/refused-err.md' '{"code":"parent_not_active","message":"no active turn"}' | ctx_of PostToolUseFailure) $(launch 'Execute /tmp/x/refused-err.md') $(failed_launch 'Execute /tmp/x/failed.md' 'MCP error -32603: boom' | wc -c) $(launch 'Execute /tmp/x/failed.md') $(python3 -c 'import json,re,sys; print("yes" if any(re.search(g["matcher"], "mcp__t3-code__delegate_task") and any("pre-agent-dedupe.py register" in h["command"] for h in g["hooks"]) for g in json.load(open(sys.argv[1]))["hooks"]["PostToolUseFailure"]) else "no")' "$R/hooks/hooks.json")"
# an implementer brief file in the work folder, admitted with its recorded Approach, then edited while the call runs
PB="$HOME/.mergeworthy/work/po/brief.md"; mkdir -p "${PB%/*}"; printf 'You implement the fix in %s.%s\n' "$T/afx" "$AFX" > "$PB"
po() { python3 -c 'import json,sys; print(json.dumps({"tool_name":"Agent","session_id":"po","tool_input":{"prompt":sys.argv[1],"description":"po impl","run_in_background":False},"tool_response":{"agentId":"abc"}}))' "Follow $PB exactly" | python3 "$R/hooks/pre-agent-dedupe.py" "$@" 2>"$T/err"; echo $?; }
check "a launch admitted with its Approach line, whose brief loses that line before the call ends, is registered with the build its admission decided, and its PostToolUse call refuses nothing" "0 0 1 0 1" \
  "$(rm -rf "$HOME/.claude/approach-builds"; po) $(sed -i '/^Approach:/d' "$PB"; po register) $(python3 "$R/bin/agent-job" list | grep -c 'po impl') $(grep -c BLOCKED "$T/err") $(ls "$HOME/.claude/approach-builds" 2>/dev/null | wc -l)"
rm -r "${PB%/*}"
python3 "$R/bin/agent-job" done 'po impl' >/dev/null
python3 "$R/bin/agent-job" done /tmp/x/ticket-check.md >/dev/null
check "after agent-job done the ticket launches again" 0 "$(launch 'Execute /tmp/x/ticket-check.md')"
check "agent-job done takes a ticket path relative to the cwd" 0 "$(mkdir -p /tmp/x && touch /tmp/x/ticket-check.md && cd /tmp/x && python3 "$R/bin/agent-job" done ticket-check.md >/dev/null; echo $?)"
check "a ~/ ticket path is the job's key, expanded" "$HOME/x-tilde-ticket.md" "$(launch 'Execute ~/x-tilde-ticket.md' >/dev/null; python3 "$R/bin/agent-job" list | grep -o "$HOME/x-tilde-ticket.md")"
python3 "$R/bin/agent-job" done "$HOME/x-tilde-ticket.md" >/dev/null
check "an installed skill a brief names is no part of its job's key" "/tmp/x/rev-a.md t" "$(launch 'Execute /tmp/x/rev-a.md by ~/.mergeworthy/current/skills/review/SKILL.md' >/dev/null; python3 "$R/bin/agent-job" list | grep rev-a | sed 's/^ *[0-9]* min  //')"
python3 "$R/bin/agent-job" done /tmp/x/rev-a.md >/dev/null
fan() { # task title
  python3 -c 'import json,sys; print(json.dumps({"tool_name":"mcp__t3-code__delegate_task","tool_input":{"task":sys.argv[1],"title":sys.argv[2]}}))' "$1" "$2" > "$T/fan.json"
  python3 "$R/hooks/pre-agent-dedupe.py" < "$T/fan.json" 2>/dev/null; local rc=$?
  [ $rc = 0 ] && python3 "$R/hooks/pre-agent-dedupe.py" register < "$T/fan.json"; echo $rc; }
check "a fan-out on one brief passes, one launch per title; the same brief and title again is blocked" "0 0 2" "$(fan $'Topic: cost\nFollow /tmp/x/fan.md' 'fan: cost') $(fan $'Topic: security\nFollow /tmp/x/fan.md' 'fan: security') $(fan $'Topic: cost\nFollow /tmp/x/fan.md' 'fan: cost')"
check "agent-job done with the shared brief path releases neither; each job releases by its full key" "1 0 0" "$(python3 "$R/bin/agent-job" done /tmp/x/fan.md >/dev/null 2>&1; echo $?) $(python3 "$R/bin/agent-job" done '/tmp/x/fan.md fan: cost' >/dev/null; echo $?) $(python3 "$R/bin/agent-job" done '/tmp/x/fan.md fan: security' >/dev/null; echo $?)"
check "BLOCK: the same task under another title while its job is open; it launches once that job is released" "0 2 0" \
  "$(fan 'Follow /tmp/x/same.md' 'same: a') $(fan 'Follow /tmp/x/same.md' 'same: b') $(python3 "$R/bin/agent-job" done '/tmp/x/same.md same: a' >/dev/null; fan 'Follow /tmp/x/same.md' 'same: b')"
python3 "$R/bin/agent-job" done '/tmp/x/same.md same: b' >/dev/null
check "BLOCK: a task containing an open job's, or contained in one, while that job is open; it launches once that job is released" "0 2 0 2" \
  "$(fan 'Follow /tmp/x/hold.md' 'hold: a') $(fan $'Follow /tmp/x/hold.md\nPart: cost' 'hold: b') $(python3 "$R/bin/agent-job" done '/tmp/x/hold.md hold: a' >/dev/null; fan $'Follow /tmp/x/hold.md\nPart: cost' 'hold: b') $(fan 'Follow /tmp/x/hold.md' 'hold: c')"
python3 "$R/bin/agent-job" done '/tmp/x/hold.md hold: b' >/dev/null
# a launch let through counts until its call's tool_result is in the launcher's transcript (another hook blocked it, or it
# returned) or it registered, as Claude Code gives each call's tool_use_id and the launcher's transcript_path
LT="$T/launcher.jsonl"
lc_in() { python3 -c 'import json,sys; print(json.dumps({"tool_name":"Agent","tool_use_id":sys.argv[1],"transcript_path":sys.argv[4],"tool_input":{"prompt":sys.argv[3],"description":sys.argv[2]}}))' "$1" "$2" "$3" "$LT"; }
lc() { lc_in "$@" | python3 "$R/hooks/pre-agent-dedupe.py" 2>/dev/null; echo $?; }  # tool_use_id description task
use() { python3 -c 'import json,sys; print(json.dumps({"type":"assistant","message":{"content":[{"type":"tool_use","id":i,"name":"Agent","input":{}} for i in sys.argv[1:]]}}))' "$@" >> "$LT"; }  # the launcher's calls
res() { python3 -c 'import json,sys; print(json.dumps({"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":sys.argv[1],"content":"PreToolUse:Agent hook error: BLOCKED","is_error":True}]}}))' "$1" >> "$LT"; }  # its block
use race-a race-b; lc_in race-a 'race: a' 'Follow /tmp/x/race.md' > "$T/race-a.json"; lc_in race-b 'race: b' 'Follow /tmp/x/race.md' > "$T/race-b.json"
python3 "$R/hooks/pre-agent-dedupe.py" < "$T/race-a.json" 2>/dev/null & RA=$!; python3 "$R/hooks/pre-agent-dedupe.py" < "$T/race-b.json" 2>/dev/null & RB=$!
wait $RA; ra=$?; wait $RB; rb=$?
check "BLOCK: two launches of one task in one message, their checks started together: exactly one passes" "0 2" "$(printf '%s\n' $ra $rb | sort | tr '\n' ' ' | sed 's/ $//')"
use same-1 same-2
check "BLOCK: the same call twice in one message (one key, one task): the second" "0 2" "$(lc same-1 twin 'Follow /tmp/x/life-twin.md') $(lc same-2 twin 'Follow /tmp/x/life-twin.md')"
use key-1 key-2; r="$(lc key-1 keyed 'Check the cost.') $(lc key-2 keyed 'Check the security.')"; res key-1; use key-3
check "BLOCK: two calls with one key and different tasks in one message: the second, until the first's call returned" "0 2 0" "$r $(lc key-3 keyed 'Check the security.')"
use long-1 long-2; r=$(lc long-1 first 'Follow /tmp/x/life-long.md')
python3 -c 'import glob,json,os,time; [json.dump({**json.load(open(f)), "launched": time.time() - 3600}, open(f + ".n", "w")) or os.replace(f + ".n", f) for f in glob.glob(os.path.expanduser("~/.claude/agent-jobs-launch/*")) if "life-long" in open(f).read()]'  # a foreground agent still at work an hour later
mkdir -p "$HOME/.claude/projects/-ll"; python3 -c 'import json,time; at=time.strftime("%Y-%m-%dT%H:%M:%S.000Z",time.gmtime(time.time()-3000)); print(json.dumps({"type":"user","timestamp":at,"message":{"role":"user","content":"Follow /tmp/x/life-long.md"}})); print(json.dumps({"type":"assistant","message":{"content":[{"type":"tool_use","id":"b","name":"Bash","input":{}}]}}))' > "$HOME/.claude/projects/-ll/ll.jsonl"  # its transcript, a tool call running
check "BLOCK: a launch whose call hasn't returned, an hour on, still counts" "0 2" "$r $(lc long-2 second 'Follow /tmp/x/life-long.md')"; rm -r "$HOME/.claude/projects/-ll"
use blk-1; r=$(lc blk-1 first 'Follow /tmp/x/life-blk.md'); res blk-1; use blk-2
r="$r $(lc blk-2 second 'Follow /tmp/x/life-blk.md')"; res blk-2; use blk-3
check "a launch another hook blocked (its tool_result written) no longer counts: a retry passes at once, under another title or its own" "0 0 0" "$r $(lc blk-3 first 'Follow /tmp/x/life-blk.md')"
fan 'Follow /tmp/x/fan.md' "the user's ask" >/dev/null; python3 "$R/hooks/pre-agent-dedupe.py" < "$T/fan.json" 2>"$T/err"
check "the block's release command, run as printed, releases a job whose title has an apostrophe" "0 0" "$(eval "$(grep -o 'agent-job done [^\`]*' "$T/err" | sed "s|^agent-job|python3 $R/bin/agent-job|")" >/dev/null; echo $?) $(python3 "$R/bin/agent-job" list | grep -c "user's ask")"
fan 'ov-a unrelated' ov-new >/dev/null; fan 'ov-b part' ov-b >/dev/null; fan 'ov-c part' ov-c >/dev/null
check "BLOCK: a launch of an open job whose task also overlaps two other open jobs gets the job's refusal and both overlaps in one message" "2 1 2" "$(fan 'ov-b part and ov-c part' ov-new) $(python3 "$R/hooks/pre-agent-dedupe.py" < "$T/fan.json" 2>&1 | grep -c 'already launched') $(python3 "$R/hooks/pre-agent-dedupe.py" < "$T/fan.json" 2>&1 | grep -c 'contains, or is contained in')"
for k in ov-new ov-b ov-c; do python3 "$R/bin/agent-job" done "$k" >/dev/null; done
cid_in() { python3 -c 'import json,sys; print(json.dumps({"tool_name":"mcp__t3-code__delegate_task","tool_input":{"task":"x","clientRequestId":sys.argv[1]}}))' "$1"; }
cid() { # clientRequestId
  cid_in "$1" | python3 "$R/hooks/pre-agent-dedupe.py" 2>/dev/null; local rc=$?
  [ $rc = 0 ] && cid_in "$1" | python3 "$R/hooks/pre-agent-dedupe.py" register; echo $rc
}
check "a new clientRequestId passes" 0 "$(cid r-1)"
check "a retry of the same clientRequestId within 10 minutes passes" 0 "$(cid r-1)"
python3 -c 'import json,os,time; p=os.path.expanduser("~/.claude/agent-client-request-ids.json"); d=json.load(open(p)); d["r-1"]=time.time()-3600; json.dump(d,open(p,"w"))'
check "BLOCK: a clientRequestId reused later (T3 replays the old result)" 2 "$(cid r-1)"
for i in $(seq 40); do (cid_in "c-$i" | python3 "$R/hooks/pre-agent-dedupe.py" register 2>/dev/null || echo crash) & done > "$T/cid.out"; wait
check "40 launches registering at once: none crashes, none is lost, each with its id and its exact request" "0 40 40" "$(grep -c crash "$T/cid.out") $(python3 -c 'import json,os; ids = [k for k in json.load(open(os.path.expanduser("~/.claude/agent-client-request-ids.json"))) if k.startswith("c-")]; print(sum(" " not in k for k in ids), sum(" " in k for k in ids))')"
rnd() { # clientRequestId task [role]: a review round's exit code, registered when it passes
  local j; j=$(python3 -c 'import json,sys; print(json.dumps({"tool_name":"mcp__t3-code__delegate_task","tool_input":{"task":sys.argv[2],"role":sys.argv[3],"clientRequestId":sys.argv[1]}}))' "$1" "$2" "${3:-review}")
  printf '%s' "$j" | python3 "$R/hooks/pre-agent-dedupe.py" 2>"$T/err"; local r=$?; [ $r = 0 ] && printf '%s' "$j" | python3 "$R/hooks/pre-agent-dedupe.py" register; echo $r; }
rev() { # target-JSON task [role]: a delegate_task's exit code under T3
  python3 -c 'import json,sys; print(json.dumps({"tool_name":"mcp__t3-code__delegate_task","tool_input":{"task":sys.argv[2],"role":sys.argv[3],"target":json.loads(sys.argv[1])}}))' "$1" "$2" "${3:-review}" \
    | T3CODE_THREAD_ID=th python3 "$R/hooks/pre-agent-dedupe.py" 2>"$T/err"; echo $?; }
check "BLOCK: under T3 a review on claudeAgent, by instance or driver, or with no provider, naming codex and the Fallback line" "2 2 2 2 1 1" "$(rev '{"driverKind":"claudeAgent"}' 'Review it') $(rev '{"providerInstanceId":"claudeAgent"}' 'Review it') $(rev '{"providerInstanceId":"mine","driverKind":"claudeAgent"}' 'Review it') $(rev '{}' 'Review it') $(grep -c codex "$T/err") $(grep -c 'Fallback: <what failed>' "$T/err")"
check "a review on codex, or on claudeAgent with what failed in a Fallback line, passes; an empty Fallback line is refused" "0 0 0 2" "$(rev '{"providerInstanceId":"codex"}' 'Review it') $(rev '{"driverKind":"codex"}' 'Review it') $(rev '{"providerInstanceId":"claudeAgent"}' 'Review it
Fallback: codex failed') $(rev '{"providerInstanceId":"claudeAgent"}' 'Review it
Fallback:
next line')"
printf 'Fallback: codex stopped round 2\nReview it\n' > "$T/fx/fb-brief.md"; printf 'Review it\n' > "$T/fx/plain-brief.md"
check "a review on claudeAgent passes with a Fallback sentence inside a task line, or a Fallback line in the brief file it names; one whose brief file has none is refused" "0 0 2" "$(rev '{"providerInstanceId":"claudeAgent"}' 'Review it. Fallback: codex stopped round 1') $(rev '{"providerInstanceId":"claudeAgent"}' "Follow $T/fx/fb-brief.md") $(rev '{"providerInstanceId":"claudeAgent"}' "Follow $T/fx/plain-brief.md")"
printf 'Review the change.\nIf the independent reviewer fails, record `Fallback: <what failed>` in the task.\n' > "$T/fx/fb-slot-brief.md"
check "BLOCK: a review on claudeAgent whose task, or the brief file it names, only quotes the \`Fallback: <what failed>\` form" "2 2" "$(rev '{"providerInstanceId":"claudeAgent"}' 'Review the change. If the independent reviewer fails, record `Fallback: <what failed>` in the task.') $(rev '{"providerInstanceId":"claudeAgent"}' "Follow $T/fx/fb-slot-brief.md")"
# under Antigravity (hooks/agy.py sets MERGEWORTHY_HOST) a launch with no target inherits Antigravity, which only runs launches that explicitly target it (never Claude models)
impl() { # target-JSON [host] [role] [task]: a delegate_task's exit code under T3
  python3 -c 'import json,sys; print(json.dumps({"tool_name":"mcp__t3-code__delegate_task","session_id":"ag","tool_input":{"task":sys.argv[3],"title":"ag "+sys.argv[2],"role":sys.argv[2],"target":json.loads(sys.argv[1])}}))' "$1" "${3:-implementation}" "${4:-You implement the cache}" \
  | T3CODE_THREAD_ID=th MERGEWORTHY_HOST="${2:-}" python3 "$R/hooks/pre-agent-dedupe.py" 2>"$T/err"; echo $?; }
# whether an instance follows mergeworthy is witnessed by its sessions: its newest one in T3's session list left the record each
# mergeworthy session writes at start. ledger rows (into $LDB, else ~/.t3's): `instance driver native-id age-in-seconds [thread]`; rec: the ids with a record
ledger() {
  python3 - "${LDB:-$HOME/.t3/userdata/statev2.sqlite}" "$@" <<'EOF2'
import json, sqlite3, sys, time
c = sqlite3.connect(sys.argv[1]); c.execute('drop table if exists orchestration_v2_projection_provider_threads')
c.execute('create table orchestration_v2_projection_provider_threads (provider_thread_id text, thread_id text, driver text, provider_instance_id text, payload_json text)')
for n, row in enumerate(sys.argv[2:]):
    i, d, native, age, *thread = row.split()
    at = time.strftime('%Y-%m-%dT%H:%M:%S.000Z', time.gmtime(time.time() - float(age)))
    c.execute('insert into orchestration_v2_projection_provider_threads values (?, ?, ?, ?, ?)', (f'p{n}', thread[0] if thread else f't{n}', d, i, json.dumps({'nativeThreadRef': {'nativeId': native}, 'createdAt': at})))
c.commit()
EOF2
}
rec() { mkdir -p "$HOME/.mergeworthy/sessions"; for s; do echo 'v graph startup -' > "$HOME/.mergeworthy/sessions/$s"; done; }
wit() { PYTHONPATH="$R/hooks" python3 -c 'import sys, t3_tasks as t; print(*[getattr(t, f)(*a.split(",")) for f, a in (x.split(":") for x in sys.argv[1:])])' "$@"; }  # function:argument[,argument] ...
mkdir -p "$HOME/.t3/userdata"
ledger "claudeAgent claudeAgent s-mw 600 th" "cx claudeAgent s-cx 300" "cx claudeAgent s-cx-young 5" "claude_2 claudeAgent s-plain 400" "cnew claudeAgent s-new 5" \
  "cold claudeAgent s-old $((31 * 86400))" "agy antigravity s-agy 100" "codex codex c1 900" "codex_b codex c2 120"
rec s-mw s-cx s-agy s-old
check "the witness: a recorded newest session follows, an unrecorded one is plain; one starting (unrecorded, under a minute) or older than a record is kept isn't counted, nor is an id with no session" \
  "follows follows plain unseen unseen unseen" "$(wit witness:claudeAgent,claudeAgent witness:cx,claudeAgent witness:claude_2,claudeAgent witness:cnew,claudeAgent witness:cold,claudeAgent witness:nosuch,claudeAgent)"
check "a driver is judged when a counted session of it left a record: claudeAgent and antigravity are, codex isn't" "True True False" "$(wit judged:claudeAgent judged:antigravity judged:codex)"
check "a refusal's one instance: the caller's own for its driver, else that driver's most recently recorded one; for an unjudged driver its newest" "claudeAgent cx agy codex_b" \
  "$(T3CODE_THREAD_ID=th wit instead:claudeAgent) $(wit instead:claudeAgent instead:antigravity instead:codex)"
ledger "agy antigravity s-agy 900" "agy antigravity s-agy-new 300" "agy_2 antigravity s-agy2 200"
check "a judged driver none of whose instances follows now (agy's newest session left no record) has no instance to send a refusal to" "True plain plain None" "$(wit judged:antigravity witness:agy,antigravity witness:agy_2,antigravity instead:antigravity)"
echo 'not a database' > "$HOME/.t3/userdata/statev2.sqlite"
check "an unreadable session list judges nothing, and names the driver's own id" "unseen False claudeAgent" "$(wit witness:claudeAgent,claudeAgent judged:claudeAgent instead:claudeAgent)"
rm "$HOME/.t3/userdata/statev2.sqlite"; (cd "$HOME/.mergeworthy/sessions" && rm s-mw s-cx s-agy s-old)
# the instances the rows below launch on: claudeAgent and antigravity load mergeworthy (their newest sessions left records), their twins don't
ledger "claudeAgent claudeAgent s-c 300" "antigravity antigravity s-a 300" "antigravity_2 antigravity s-a2 300" "claude_2 claudeAgent s-c2 300"; rec s-c s-a
check "BLOCK: under Antigravity an implementer with no target, naming claudeAgent; an implementer on antigravity with a Claude model, or on plain antigravity_2 or bare driverKind; an implementer on antigravity with Gemini Neon passes under either host" "2 1 2 1 2 2 0 0 0" \
  "$(impl '{}' antigravity) $(grep -c "with no target this launch would run on this session's Antigravity: set target.providerInstanceId to claudeAgent" "$T/err") $(impl '{"providerInstanceId":"antigravity","model":"claude-opus-5-5"}') $(grep -c 'first-party Claude' "$T/err") $(impl '{"providerInstanceId":"antigravity_2"}') $(impl '{"driverKind":"antigravity"}') $(impl '{"providerInstanceId":"antigravity","model":"gemini-4-neon"}' antigravity implementation "You implement the cache$AFX") $(impl '{"providerInstanceId":"antigravity","model":"gemini-4-neon"}' '' general "You implement the cache$AFX") $(impl '{"providerInstanceId":"antigravity","model":"gemini-4-neon"}' '' implementation "Build the cache$AFX")"
check "on an Antigravity target a review, a design, research and a finality branch pass" "0 0 0 0" \
  "$(impl '{"providerInstanceId":"antigravity"}' '' review 'Review it') $(impl '{"providerInstanceId":"antigravity"}' '' design 'Design the cache') $(impl '{"providerInstanceId":"antigravity"}' '' research 'Research the cache') $(impl '{"providerInstanceId":"antigravity"}' '' general 'Draft the ideal cache design
Fan-out: finality step 3')"
check "BLOCK: under Antigravity a review or research with no target would run there, naming codex for the review and claudeAgent for research" "2 1 2 1" \
  "$(impl '{}' antigravity review 'Review it') $(grep -c "^BLOCKED: with no target this launch would run on this session's Antigravity: set target.providerInstanceId to codex" "$T/err") $(impl '{}' antigravity research 'Research the cache') $(grep -c "^BLOCKED: with no target this launch would run on this session's Antigravity: set target.providerInstanceId to claudeAgent" "$T/err")"
check "under Antigravity a launch on claudeAgent passes, and so does one with no target under Claude Code; a review on claude_2 (a Claude instance) still needs its Fallback line" "0 0 2" \
  "$(impl '{"providerInstanceId":"claudeAgent"}' antigravity research 'Research the cache') $(impl '{}' '' research 'Research the cache') $(rev '{"providerInstanceId":"claude_2"}' 'Review it')"
# delegate §Model class's per-provider seat: one brief's problem, a research launch per provider, each with its own title, clientRequestId and
# output; its brief names a linked checkout, which a writer role would hold for the first launch alone
check "the seat fixture's checkout is set up" 0 "$(git init -q -b main "$T/seatr" && git -C "$T/seatr" -c user.name=t -c user.email=t@t commit -q --allow-empty -m one && git -C "$T/seatr" worktree add -q -b seat "$T/seatw"; echo $?)"
printf 'Debate the cache question; read the code in %s.\nTopic: cache debate\nFan-out: design step 3\n' "$T/seatw" > "$T/fx/seat-brief.md"
seat() { # provider [task] [role]: a debater launch's exit code, registered when it passes
  local j; j=$(python3 -c 'import json,sys; print(json.dumps({"tool_name":"mcp__t3-code__delegate_task","session_id":"seat","tool_input":{"task":sys.argv[2],"title":"cache debate "+sys.argv[1],"role":sys.argv[3],"clientRequestId":"cache-debate-"+sys.argv[1],"target":{"providerInstanceId":sys.argv[1]}}}))' "$1" "${2:-Follow $T/fx/seat-brief.md; output to $T/fx/cache.$1.debate.md}" "${3:-research}")
  printf '%s' "$j" | T3CODE_THREAD_ID=th python3 "$R/hooks/pre-agent-dedupe.py" 2>"$T/err"; local r=$?; [ $r = 0 ] && printf '%s' "$j" | T3CODE_THREAD_ID=th python3 "$R/hooks/pre-agent-dedupe.py" register; echo $r; }
check "a seat's three research launches, one per provider (claudeAgent, codex, antigravity), naming one linked checkout, all pass; BLOCK: a fourth with the claudeAgent launch's task under another title" "0 0 0 2 1" \
  "$(seat claudeAgent) $(seat codex) $(seat antigravity) $(seat claude_2 "Follow $T/fx/seat-brief.md; output to $T/fx/cache.claudeAgent.debate.md") $(grep -c 'same work under another title' "$T/err")"
for p in claudeAgent codex antigravity; do python3 "$R/bin/agent-job" done "$T/fx/cache.$p.debate.md" >/dev/null; done
check "BLOCK: the same seat in the writer role design: the second launch waits for the first's checkout" "0 2 1" "$(seat claudeAgent '' design) $(seat codex '' design) $(grep -c 'another writer is working in a worktree' "$T/err")"
python3 "$R/bin/agent-job" done "$T/fx/cache.claudeAgent.debate.md" >/dev/null
ledger "antigravity codex s-ax 300" "antigravity_2 antigravity s-a2 300"
check "BLOCK: a Claude-model implementer on a target naming the antigravity driver alone, while the instance id antigravity runs Codex, as the Antigravity instance does" "2 2" \
  "$(impl '{"driverKind":"antigravity","model":"claude-opus-5-5"}') $(impl '{"providerInstanceId":"antigravity_2","model":"claude-opus-5-5"}')"
# whether a launch's instance loads mergeworthy is what its own sessions left, whatever its id, name or config
ledger "claudeAgent claudeAgent s-mw 600 th" "cx claudeAgent s-cx 300" "claude_2 claudeAgent s-plain 400" "cnew claudeAgent s-new 5" \
  "agy_y antigravity s-y 200" "agy_x antigravity s-x 250" "codex codex c-1 900"
rec s-mw s-cx s-y
tl() { # instance: a t3_thread_launch's exit code under T3
  python3 -c 'import json,sys; print(json.dumps({"tool_name":"mcp__t3-code__t3_thread_launch","tool_input":{"title":"tl","message":"Research the cache","modelSelection":{"instanceId":sys.argv[1],"model":"m"}}}))' "$1" \
    | T3CODE_THREAD_ID=th python3 "$R/hooks/pre-agent-dedupe.py" 2>"$T/err"; echo $?; }
res() { impl "{\"providerInstanceId\":\"$1\"}" '' research 'Research the cache'; }
adv() { grep -o 'providerInstanceId \(to \)\{0,1\}[A-Za-z0-9_]*' "$T/err" | head -n1 | awk '{print $NF}'; }  # the instance the last refusal names first
again() { impl "{\"providerInstanceId\":\"$(adv)\"}" '' "${1:-research}" "${2:-Research the cache}"; }  # [role task]: that launch retried there
check "BLOCK: an instance whose newest session left no record, naming the caller's own instance of its driver, which passes" "2 1 0" \
  "$(res claude_2) $(grep -c "^BLOCKED: T3's instance claude_2 ran its newest session without mergeworthy, so this agent could run without its skills and hooks: set target.providerInstanceId to claudeAgent\.$" "$T/err") $(again)"
check "BLOCK: an Antigravity instance whose newest session left no record, naming that driver's most recently recorded instance, which passes" "2 1 0" \
  "$(res agy_x) $(grep -c "instance agy_x ran its newest session without mergeworthy.*providerInstanceId to agy_y\.$" "$T/err") $(again)"
check "a t3_thread_launch, a top-level thread the user asks for (perhaps the owner's plain A/B one), is never refused for its instance" "0 0" "$(tl claude_2) $(tl agy_x)"
check "a launch on an instance that follows (cx, agy_y), on codex by id or driverKind, an id with no session or no target passes" "0 0 0 0 0 0" \
  "$(res cx) $(res agy_y) $(res codex) $(impl '{"driverKind":"codex"}' '' research 'Research the cache') $(res nosuch) $(impl '{}' '' research 'Research the cache')"
check "BLOCK: a driverKind alone of a judged driver, as T3 picks the instance: claudeAgent named the caller's own, antigravity agy_y; each passes" "2 1 0 2 1 0" \
  "$(impl '{"driverKind":"claudeAgent"}' '' research 'Research the cache') $(grep -c "^BLOCKED: driverKind claudeAgent alone lets T3 pick an instance, which may load no mergeworthy.*providerInstanceId to claudeAgent\.$" "$T/err") $(again) $(impl '{"driverKind":"antigravity"}' '' research 'Research the cache') $(grep -c "driverKind antigravity alone.*providerInstanceId to agy_y\.$" "$T/err") $(again)"
check "BLOCK: an instance whose only session is still starting is unseen, refused with a target that passes" "2 1 0" \
  "$(res cnew) $(grep -c "instance cnew has no session yet that shows it loads mergeworthy.*providerInstanceId to claudeAgent\.$" "$T/err") $(again)"
check "an instance with no session at all, named by its id alone, passes: nothing here knows its driver (an accepted edge, T3 checks the id)" 0 "$(res claude_new)"
ledger "claudeAgent claudeAgent s-mw 600 th" "shared claudeAgent s-sh 800" "shared codex s-sh2 210" "moved claudeAgent s-mv 300"
check "an id that ran Claude and now runs Codex is judged as Codex, by its newest session or by a driverKind it names before any Codex session: all pass" "0 0 0" \
  "$(res shared) $(impl '{"providerInstanceId":"shared","driverKind":"codex"}' '' research 'Research the cache') $(impl '{"providerInstanceId":"moved","driverKind":"codex"}' '' research 'Research the cache')"
check "BLOCK: a review, implementer or Claude-model launch on an id no session shows and no driverKind names is asked for one; named, the provider rules decide; research passes" "2 1 2 0 2 2 1 2 0" \
  "$(rev '{"providerInstanceId":"new_claude"}' 'Review it') $(grep -c "no session here shows which driver T3's instance new_claude runs.*name it in target.driverKind" "$T/err") $(rev '{"providerInstanceId":"new_claude","driverKind":"claudeAgent"}' 'Review it') $(rev '{"providerInstanceId":"new_claude","driverKind":"codex"}' 'Review it') $(impl '{"providerInstanceId":"new_agy","model":"claude-opus-5-5"}' '' implementation "You implement the cache$AFX") $(impl '{"providerInstanceId":"new_agy","driverKind":"antigravity","model":"claude-opus-5-5"}' '' implementation "You implement the cache$AFX") $(grep -c 'first-party Claude' "$T/err") $(impl '{"providerInstanceId":"new_agy","model":"gemini-4-neon"}' '' implementation "You implement the cache$AFX") $(res new_claude)"
ledger "claudeAgent claudeAgent s-mw 600 th" "claudeAgent claudeAgent s-mwp 190" "cx claudeAgent s-cx 300" "claude_2 claudeAgent s-plain 400"
check "BLOCK: once the caller's own instance ran a newer session without mergeworthy, a refusal names cx, which passes" "2 1 0" \
  "$(res claude_2) $(grep -c 'providerInstanceId to cx\.$' "$T/err") $(again)"
ledger "claudeAgent claudeAgent s-mw 600 th" "flip claudeAgent s-fy 350"; rec s-fy
fl() { # [task]: a research delegate_task on flip with clientRequestId flip-cache, registered when it passes
  local j; j=$(python3 -c 'import json,sys; print(json.dumps({"tool_name":"mcp__t3-code__delegate_task","session_id":"fl","tool_input":{"task":sys.argv[1],"title":"flip cache","role":"research","clientRequestId":"flip-cache","target":{"providerInstanceId":"flip"}}}))' "${1:-Research the flip cache}")
  printf '%s' "$j" | T3CODE_THREAD_ID=th python3 "$R/hooks/pre-agent-dedupe.py" 2>"$T/err"; local r=$?; [ $r = 0 ] && printf '%s' "$j" | T3CODE_THREAD_ID=th python3 "$R/hooks/pre-agent-dedupe.py" register; python3 "$R/bin/agent-job" done 'flip cache' >/dev/null 2>&1; echo $r; }
r="$(fl)"; ledger "claudeAgent claudeAgent s-mw 600 th" "flip claudeAgent s-fy 350" "flip claudeAgent s-fn 90"
check "a retry of a registered request on an instance that has since run a session without mergeworthy passes (T3 answers it with that task); BLOCK: its id with another task" "0 0 2 1" \
  "$r $(fl) $(fl 'Research the flip cache again') $(grep -c 'instance flip ran its newest session without mergeworthy' "$T/err")"
ledger "agy_y antigravity s-y 900" "agy_y antigravity s-y2 300" "agy_x antigravity s-x 250"
check "BLOCK: when no instance of a judged driver follows now, the refusal says so" "2 1" \
  "$(res agy_x) $(grep -c 'set target.providerInstanceId to an instance of antigravity that loads mergeworthy, which no session here has shown yet: open one thread on such an instance first\.$' "$T/err")"
# the accepted edges: removing mergeworthy from an instance lets launches through until one of its sessions shows it; adding it refuses
# the instance, with a target that passes, until one session has started there
ledger "mwx claudeAgent s-m 300"; rec s-m
r="$(res mwx)"; ledger "mwx claudeAgent s-m 300" "mwx claudeAgent s-m2 5"; r="$r $(res mwx)"; ledger "mwx claudeAgent s-m 300" "mwx claudeAgent s-m2 120"
check "removing mergeworthy from mwx: a launch passes, as one more does while its plain session is starting; then it is refused" "0 0 2" "$r $(res mwx)"
ledger "claudeAgent claudeAgent s-mw 600 th" "padd claudeAgent s-pa 900"
r="$(res padd) $(grep -c 'instance padd ran its newest session without mergeworthy.*providerInstanceId to claudeAgent\.$' "$T/err") $(again)"
ledger "claudeAgent claudeAgent s-mw 600 th" "padd claudeAgent s-pa 900" "padd claudeAgent s-pa2 120"; rec s-pa2
check "adding mergeworthy to padd: refused, naming claudeAgent, which passes, until a session on padd leaves its record" "2 1 0 0" "$r $(res padd)"
echo 'not a database' > "$HOME/.t3/userdata/statev2.sqlite"
check "with T3's session list unreadable nothing is refused for its instance" "0 0" "$(res claude_2) $(res agy_x)"
rm "$HOME/.t3/userdata/statev2.sqlite"
# T3 keeps its state under $T3CODE_HOME/userdata when that is set
mkdir -p "$T/t3h/userdata"; LDB="$T/t3h/userdata/statev2.sqlite" ledger "agy_h antigravity s-h 300" "agy_hp antigravity s-hp 200"; rec s-h
check "BLOCK: under T3CODE_HOME its session list counts: agy_hp refused naming agy_h, which passes" "2 1 0" \
  "$(T3CODE_HOME="$T/t3h" res agy_hp) $(grep -c 'instance agy_hp.*providerInstanceId to agy_h\.$' "$T/err") $(T3CODE_HOME="$T/t3h" res agy_h)"
mkdir -p "$T/t3a/userdata" "$T/agybin"; printf '#!/bin/sh\n' > "$T/agybin/agy"; chmod +x "$T/agybin/agy"
T3CODE_HOME="$T/t3a" PATH="$T/agybin:$PATH" bash "$R/hooks/agy-link" 2>/dev/null
check "agy-link links the plugin into the antigravity profile under T3CODE_HOME" "0 $HOME/.mergeworthy/current/agy" "$? $(readlink "$T/t3a/userdata/providers/antigravity/$(printf antigravity | sha256sum | cut -d' ' -f1)/config/plugins/mergeworthy")"
# T3CODE_HOME as T3's resolveBaseDir reads it: trimmed, a leading ~/ for the home folder, made absolute (not ~user)
AGL="providers/antigravity/$(printf antigravity | sha256sum | cut -d' ' -f1)/config/plugins/mergeworthy"; mkdir -p "$HOME/alt-t3/userdata" "$T/t3p/userdata"
T3CODE_HOME='~/alt-t3' PATH="$T/agybin:$PATH" bash "$R/hooks/agy-link" 2>/dev/null; T3CODE_HOME="  $T/t3p  " PATH="$T/agybin:$PATH" bash "$R/hooks/agy-link" 2>/dev/null
check "agy-link links under a T3CODE_HOME of ~/alt-t3 and of a padded absolute path; userdata() keeps ~nobody/x a relative path, as T3 does" \
  "$HOME/.mergeworthy/current/agy $HOME/.mergeworthy/current/agy $T/~nobody/x/userdata" \
  "$(readlink "$HOME/alt-t3/userdata/$AGL") $(readlink "$T/t3p/userdata/$AGL") $(cd "$T" && T3CODE_HOME='~nobody/x' PYTHONPATH="$R/hooks" python3 -c 'import t3_tasks; print(t3_tasks.userdata())')"
rm -r "$T/agybin"
mkdir -p "$T/t3s/userdata"; python3 -c 'import sqlite3, sys; c = sqlite3.connect(sys.argv[1]); c.execute("create table orchestration_v2_projection_provider_threads (provider_thread_id text, thread_id text, payload_json text)")
c.execute("""insert into orchestration_v2_projection_provider_threads values ('"'p1', 'thr-s', '{\"nativeThreadRef\":{\"nativeId\":\"s-s\"}}'"')"""); c.commit()' "$T/t3s/userdata/statev2.sqlite"
check "the steward's T3 reads (steward.threads) use T3's state under T3CODE_HOME" "['thr-s']" "$(T3CODE_HOME="$T/t3s" PYTHONPATH="$R/hooks" python3 -c 'import steward; print(steward.threads("s-s"))')"
# a T3 home whose path holds URI characters (space, #, ?, %20) is opened as that file, not another one a raw URI names
for d in 'T3 #2' 'T3?backup' 'T3%20b'; do mkdir -p "$T/$d/userdata"; cp "$T/t3s/userdata/statev2.sqlite" "$T/$d/userdata/"; done
mkdir -p "$T/T3 b/userdata"; python3 -c 'import sqlite3, sys; c = sqlite3.connect(sys.argv[1]); c.execute("create table orchestration_v2_projection_provider_threads (provider_thread_id text, thread_id text, payload_json text)")
c.execute("""insert into orchestration_v2_projection_provider_threads values ('"'p1', 'wrong-thr', '{\"nativeThreadRef\":{\"nativeId\":\"s-s\"}}'"')"""); c.commit()' "$T/T3 b/userdata/statev2.sqlite"
check "the steward reads T3's state under a T3CODE_HOME with a space, # or ?, and under one spelled %20 next to one with a space" "['thr-s'] ['thr-s'] ['thr-s']" \
  "$(for d in 'T3 #2' 'T3?backup' 'T3%20b'; do T3CODE_HOME="$T/$d" PYTHONPATH="$R/hooks" python3 -c 'import steward; print(steward.threads("s-s"))'; done | paste -sd' ')"
# a target in another linked T3 environment runs on that machine's instances, whose sessions aren't here: not judged here
echo env-here > "$HOME/.t3/userdata/environment-id"
ledger "claudeAgent claudeAgent s-lc 300" "mw claudeAgent s-lmw 200" "shared claudeAgent s-lsh 200"; rec s-lmw
check "a delegate_task on claudeAgent in another environment passes; BLOCK: the same in this environment, by its id or none, naming mw" "0 2 2 1" \
  "$(impl '{"environmentId":"env-other","providerInstanceId":"claudeAgent"}' '' research 'Research the cache') $(impl '{"environmentId":"env-here","providerInstanceId":"claudeAgent"}' '' research 'Research the cache') $(impl '{"providerInstanceId":"claudeAgent"}' '' research 'Research the cache') $(grep -c 'providerInstanceId to mw\.$' "$T/err")"
check "BLOCK: a Claude-model implementer on Antigravity in another environment is told that environment's claudeAgent, not this one's mw" "2 1" \
  "$(impl '{"environmentId":"env-other","driverKind":"antigravity","model":"claude-opus-5-5"}') $(grep -c 'set target.providerInstanceId to claudeAgent)' "$T/err")"
check "a review in another environment on an id this machine runs on Claude, named with driverKind codex, runs on Codex there and passes" 0 \
  "$(rev '{"environmentId":"env-other","providerInstanceId":"shared","driverKind":"codex"}' 'Review it')"
rm "$HOME/.t3/userdata/environment-id" "$HOME/.t3/userdata/statev2.sqlite"
check "an exploring research agent on claudeAgent passes" 0 "$(rev '{"providerInstanceId":"claudeAgent"}' 'Explore it' research)"
python3 -c 'import json; print(json.dumps({"tool_name":"mcp__t3-code__delegate_task","tool_input":{"task":"Review it","role":"review","target":{"providerInstanceId":"claudeAgent"},"clientRequestId":"r-1"}}))' \
  | T3CODE_THREAD_ID=th python3 "$R/hooks/pre-agent-dedupe.py" 2>"$T/err"
check "BLOCK: a launch with two faults, a review on claudeAgent and a reused clientRequestId, gets both refusals in one message" "2 1 1" "$? $(grep -c 'Fallback: <what failed>' "$T/err") $(grep -c "clientRequestId 'r-1' was used before" "$T/err")"
CX="$T/cx"; mkdir -p "$CX/profiles/a" "$CX/profiles/b" "$CX/profiles/active"; touch "$CX/profiles/a/auth.json" "$CX/profiles/b/auth.json"; now=$(date +%s)
lim() { printf '{"a":{"until":%s},"b":{"until":%s}}' "$1" "$2" > "$CX/profiles/limited.json"; }  # claude-swap's Codex limit state: the accounts' resets
lim $(date -d 'today 23:59:59' +%s) $((now + 4 * 86400)); export CODEX_HOME="$CX"; r="$(rev '{"providerInstanceId":"codex"}' 'Review it') $(grep -c 'until 23:59,' "$T/err")"
lim $((now + 3 * 86400)) $((now + 4 * 86400)); r="$r $(rev '{"providerInstanceId":"codex"}' 'Review it') $(grep -c "until $(LC_ALL=C date -d @$((now + 3 * 86400)) '+%a %H:%M')," "$T/err")"
check "BLOCK: a review on codex while claude-swap reads every saved Codex account as used up, naming the soonest reset, with its day when not today; one on claudeAgent or no provider passes without a Fallback line" "2 1 2 1 0 0" "$r $(rev '{"providerInstanceId":"claudeAgent"}' 'Review it') $(rev '{}' 'Review it')"
printf '{"a":{"until":%s}}' $((now + 3600)) > "$CX/profiles/limited.json"; r="$(rev '{"driverKind":"codex"}' 'Review it') $(rev '{"providerInstanceId":"claudeAgent"}' 'Review it')"
lim $((now - 60)) $((now + 3600)); r="$r $(rev '{"providerInstanceId":"codex"}' 'Review it') $(rev '{"providerInstanceId":"claudeAgent"}' 'Review it')"
rm "$CX/profiles/limited.json"; r="$r $(rev '{"providerInstanceId":"codex"}' 'Review it') $(rev '{"providerInstanceId":"claudeAgent"}' 'Review it')"
check "a Codex account with room (none in limited.json, a reset past) or no limited.json: a review on codex passes, one on claudeAgent without a Fallback line is refused" "0 2 0 2 0 2" "$r"
# a refusal names one target every check lets through: of the driver it asks for, the caller's own instance or the most recently recorded one
ledger "claude_x claudeAgent s-x 300" "claude_p claudeAgent s-p 200" "agy_m antigravity s-am 300" "agy_p antigravity s-ap 200" "cdx codex c-1 300"; rec s-x s-am
one() { echo "$(grep -c '^BLOCKED.*providerInstanceId' "$T/err") $(grep -c "$1" "$T/err")"; }  # the last message's refusals naming a target, and those naming $1
IB="You implement the cache$AFX"; revagain() { rev "{\"providerInstanceId\":\"$(adv)\"}" 'Review it'; }  # a review retried where the last refusal says
check "BLOCK: an implementer on plain agy_p or bare driverKind antigravity is told agy_m (which passes); a Claude-model implementer on agy_p is told claude_x (which passes)" "2 1 1 0 2 1 1 0 2 1 1 0" \
  "$(impl '{"providerInstanceId":"agy_p"}' '' implementation "$IB") $(one 'providerInstanceId to agy_m\.$') $(again implementation "$IB") $(impl '{"driverKind":"antigravity"}' '' implementation "$IB") $(one 'providerInstanceId to agy_m\.$') $(again implementation "$IB") $(impl '{"providerInstanceId":"agy_p","model":"claude-opus-5-5"}' '' implementation "$IB") $(one 'set target.providerInstanceId to claude_x)') $(again implementation "$IB")"
lim $((now + 3600)) $((now + 3600))
check "BLOCK: a review on claude_p while every Codex account is used up is told one target, claude_x, which then passes without a Fallback line; one on codex is told claude_x, which passes; one on cdx, a Codex instance whose accounts may be others, passes" "2 1 1 0 2 1 1 0 0" \
  "$(rev '{"providerInstanceId":"claude_p"}' 'Review it') $(one "instance claude_p ran its newest session without mergeworthy.*providerInstanceId to claude_x\.$") $(revagain) $(rev '{"providerInstanceId":"codex"}' 'Review it') $(one 'target.providerInstanceId claude_x)') $(revagain) $(rev '{"providerInstanceId":"cdx"}' 'Review it')"
rm "$CX/profiles/limited.json"
check "BLOCK: a review on claude_p with codex free is told cdx, the Codex instance with the newest session, which passes" "2 1 1 0" "$(rev '{"providerInstanceId":"claude_p"}' 'Review it') $(one 'set target.providerInstanceId to cdx\. Only when that call failed, launch on Claude (claude_x)') $(revagain)"
rm "$HOME/.t3/userdata/statev2.sqlite"; (cd "$HOME/.mergeworthy/sessions" && rm s-c s-a s-mw s-cx s-y s-m s-pa2 s-h s-lmw s-x s-am s-fy)
unset CODEX_HOME
agent_rnd() { # description prompt
  local j; j=$(python3 -c 'import json,sys; print(json.dumps({"tool_name":"Agent","tool_input":{"description":sys.argv[1],"prompt":sys.argv[2]}}))' "$1" "$2")
  printf '%s' "$j" | python3 "$R/hooks/pre-agent-dedupe.py" 2>/dev/null; local r=$?; [ $r = 0 ] && printf '%s' "$j" | python3 "$R/hooks/pre-agent-dedupe.py" register; echo $r; }
PD="$T/rdrafts/drafts/p"; mkdir -p "$PD"; printf 'Agreed.\n' > "$PD/r.md"; python3 -c 'import hashlib,sys; print(hashlib.sha256(open(sys.argv[1],"rb").read()).hexdigest(), end="")' "$PD/r.md" > "$PD/r.md.lint.sha"
jd() { python3 "$R/bin/agent-job" done "$1" >/dev/null 2>&1; shift; "$@"; }  # the round before ended and was read: its job is released
PB="Review $PD/r.md; write your final message, exactly CLEAN or the findings, to $PD/r.review.out."
pe() { printf '%s\n' "$2" >> "$1"; sha256sum "$1" | cut -d' ' -f1 | tr -d '\n' > "$1.lint.sha"; }  # draft line: the draft edited after a round, linted again
pv() { printf '%s\n' "$2" > "$1"; }  # output verdict: the round's reviewer wrote its verdict
# a post's round is refused only once gate-pass's own check already passes every draft it reviews: editing a post moves no head (agent-tools#62)
check "BLOCK: a post round on the text a CLEAN round answered, by any loop name or round number, the Agent tool's description too, a trailing date no escape; a launch naming no round passes" "0 2 1 2 2 0 2 0" "$(jd "$PD/r.md" rnd any-r1 "$PB") $(pv "$PD/r.review.out" CLEAN; jd "$PD/r.md" rnd any-r2 "$PB") $(grep -c 'gate-pass already passes every draft' "$T/err") $(jd "$PD/r.md" rnd other-r1 "$PB") $(jd "$PD/r.md" rnd any-r1-2026-11-20 "$PB") $(jd "$PD/r.md" rnd any "$PB") $(pv "$PD/r.review.out" CLEAN; jd "$PD/r.md" agent_rnd any-r5 "$PB") $(pe "$PD/r.md" 'Edit any.'; jd "$PD/r.md" agent_rnd any-r6 "$PB")"
check "a post round on text whose round left no verdict, or findings its ledger doesn't close, passes" "0 0 0" "$(pe "$PD/r.md" 'Edit nv.'; jd "$PD/r.md" rnd nv-r1 "$PB") $(jd "$PD/r.md" rnd nv-r2 "$PB") $(pv "$PD/r.review.out" 'R2.1 should: the date'; jd "$PD/r.md" rnd nv-r3 "$PB")"
check "BLOCK: a redundant post round after another review's CLEAN on the same output (a small review that also read the body)" "0 2" "$(pe "$PD/r.md" 'Edit sm.'; jd "$PD/r.md" rnd sm-r1 "Review $T/rh's code; final message exactly NO BUGS, and the body's verdict, exactly CLEAN or the findings, to $PD/r.review.out.") $(pv "$PD/r.review.out" CLEAN; jd "$PD/r.md" rnd smp-r1 "$PB")"
PA="$PB
$(cat "$R/skills/delegate/agent.md")"
check "a post's review with agent.md pasted in is still one (agent.md names NO BUGS and MERGE AS IS): BLOCK it on the text a CLEAN round answered" "0 2" "$(pe "$PD/r.md" 'Edit pa.'; jd "$PD/r.md" rnd pasted-r1 "$PA") $(pv "$PD/r.review.out" CLEAN; jd "$PD/r.md" rnd pasted-r2 "$PA")"
# with two drafts, every one must already pass
PU="$T/rdrafts/drafts/u"; mkdir -p "$PU"; for f in r s; do printf 'Agreed.\n' > "$PU/$f.md"; sha256sum "$PU/$f.md" | cut -d' ' -f1 | tr -d '\n' > "$PU/$f.md.lint.sha"; done
two="Review $PU/r.md and $PU/s.md; write the verdicts, exactly CLEAN or the findings, to $PU/r.review.out and $PU/s.review.out."
check "with A answered CLEAN, a round on A and a new B passes; BLOCK it once both are CLEAN" "0 0 2" "$(jd "$PU/r.md" rnd tw-r1 "Review $PU/r.md; write your final message, exactly CLEAN or the findings, to $PU/r.review.out.") $(pv "$PU/r.review.out" CLEAN; jd "$PU/s.md" jd "$PU/r.md" rnd tw-r2 "$two") $(pv "$PU/r.review.out" CLEAN; pv "$PU/s.review.out" CLEAN; jd "$PU/s.md" jd "$PU/r.md" rnd tw-r3 "$two")"
# the gate's ledger and freshness rules decide too, and the refusal prints the gate-pass that passes
GB="Review $GD/r.md; write your final message, exactly CLEAN or the findings, to $GD/r.review.out."
gr="$(pe "$GD/r.md" 'Edit gr.'; jd "$GD/r.md" rnd gr-r1 "$GB") $(pv "$GD/r.review.out" 'R1.1 should: the tone'; printf 'Round: 1\nR1.1 should declined: the wording is quoted from the issue\n' > "$GD/r.ledger.md"; jd "$GD/r.md" rnd gr-r2 "$GB") $(pv "$GD/r.review.out" 'R2.1 should: the tone'; printf 'Round: 2\nR1.1 should declined: the wording is quoted from the issue\nR2.1 should declined: the same\n' > "$GD/r.ledger.md"; jd "$GD/r.md" rnd gr-r3 "$GB")"
gr="$gr $(grep -c -- "^gate-pass $GD/r.md $GD/r.review.out\$" "$T/err") $(MERGEWORTHY_BADGE=off GATED_POSTS="$T/gp.txt" "$R/bin/gate-pass" $(sed -n 's/^gate-pass //p' "$T/err") --kind reply --parent none >"$T/gp.out" 2>&1; echo $?)"
cp "$GD/thread-context.md" "$T/gd-tc2.md"; sed -i "s/^- latest-human-comment: id=\([0-9]*\) at=[^ ]*/- latest-human-comment: id=\1 at=$(date -u -d '+1 hour' +%Y-%m-%dT%H:%M:%SZ)/" "$GD/thread-context.md"
gr="$gr $(jd "$GD/r.md" rnd gr-r4 "$GB")"; mv "$T/gd-tc2.md" "$GD/thread-context.md"; rm -f "$GD/r.ledger.md"
check "a round-1 decline: r2 passes, BLOCK r3 once the beside-the-draft ledger closes r2, printing the gate-pass that then exits 0 without --ledger; a human comment newer than the review admits a round on the same text" "0 0 2 1 0 0" "$gr"
lb="$(pe "$GD/r.md" 'Edit lb.'; printf 'Round: 2\nR1.1 should declined: the wording is quoted from the issue\nR2.1 should declined: the same\n' > "$GD/r.ledger.md"; jd "$GD/r.md" rnd lb-r3 "$GB") $(pv "$GD/r.review.out" 'R3.1 blocker: the claim about the date is false'; MERGEWORTHY_BADGE=off GATED_POSTS="$T/gp.txt" "$R/bin/gate-pass" "$GD/r.md" "$GD/r.review.out" --ledger "$GD/r.ledger.md" --kind reply --parent none >"$T/gp.out" 2>&1; echo $?) $(jd "$GD/r.md" rnd lb-r4 "$GB") $(jd "$GD/r.md" rnd lb-r5 "$GB")"; rm -f "$GD/r.ledger.md"
check "a ledger last written before the verdict it would close leaves that round open: gate-pass refuses, a round on the same text passes, and so does the next once that round's reviewer wrote no verdict" "0 1 0 0" "$lb"
bg() { # [run_in_background]: an Agent launch's exit code, with T3CODE_THREAD_ID as the caller has it
  python3 -c 'import json,sys; t={"description":"bg","prompt":"Execute /tmp/x/bg.md"}; t.update({"run_in_background":json.loads(sys.argv[1])} if sys.argv[1:] else {}); print(json.dumps({"tool_name":"Agent","tool_input":t}))' "$@" | python3 "$R/hooks/pre-agent-dedupe.py" 2>"$T/err"; echo $?; }
check "BLOCK: under T3 an Agent in the background, by default or asked, naming delegate_task; in the foreground it passes" "2 1 2 0" "$(T3CODE_THREAD_ID=th bg) $(grep -c delegate_task "$T/err") $(T3CODE_THREAD_ID=th bg true) $(T3CODE_THREAD_ID=th bg false)"
check "outside T3 an Agent passes, in the background or not" "0 0 0" "$(bg) $(bg true) $(bg false)"
J="$HOME/.claude/agent-jobs"; mkdir -p "$J"
printf '{"key": "/x/a.md /x/shared.md", "started": 1}' > "$J/aj1.json"; printf '{"key": "/x/b.md /x/shared.md", "started": 2}' > "$J/aj2.json"
check "agent-job done with a path two jobs hold releases neither" "1 2" "$(python3 "$R/bin/agent-job" done /x/shared.md >/dev/null 2>&1; echo $? $(ls "$J"/aj*.json | wc -l))"
check "agent-job done with the full key releases only that job" 1 "$(python3 "$R/bin/agent-job" done '/x/a.md /x/shared.md' >/dev/null; ls "$J"/aj*.json | wc -l)"
printf 'not json' > "$J/aj3.json"; printf '{"key": "/x/old.md", "started": 1}' > "$J/aj4.json"; printf '{"key": "/x/bad-start.md", "started": "bad"}' > "$J/aj5.json"
printf '{"key": "/x/open.md", "started": %s}' "$(date +%s)" > "$J/aj6.json"
check "agent-job list skips a malformed job file and lists open jobs only" "0 0 0 1" "$(python3 "$R/bin/agent-job" list > "$T/aj.out" 2>&1; echo $?) $(grep -c /x/old.md "$T/aj.out") $(grep -c /x/bad-start.md "$T/aj.out") $(grep -c '^ *0 min  /x/open.md$' "$T/aj.out")"
rm -f "$J"/aj*.json
# agent-job done lists what the agent may have left running where it worked, and kills nothing
git init -q -b main "$T/lr"; git -C "$T/lr" -c user.name=t -c user.email=t@example.invalid commit -q --allow-empty -m one
git -C "$T/lr" worktree add -q -b lw "$T/lw"; mkdir -p "$T/lw/app" "$T/lwork" "$T/lother"
printf 'Goal: fix it.\nWork in %s.\n' "$T/lw" > "$T/lwork/brief.md"
launch "Follow $T/lwork/brief.md exactly" >/dev/null
PY=$(python3 -c 'import sys; print(sys.executable)')  # a pyenv shim would stay the parent of the listening process
(cd "$T/lw/app" && exec "$PY" -c 'import socket,time; s=socket.socket(); s.bind(("127.0.0.1",0)); s.listen(); time.sleep(600)') & LPID=$!
(cd "$T/lwork" && exec sleep 600) & WPID=$!; (cd "$T/lother" && exec sleep 600) & OPID=$!; sleep 0.5
python3 "$R/bin/agent-job" done "$T/lwork/brief.md" > "$T/aj.out"
check "agent-job done lists the process left in the job's worktree with its port, the one in its brief's folder, not one elsewhere, and kills none" "1 1 0 0" "$(grep -c "^  $LPID listening on 127.0.0.1:[0-9]*: $PY -c import socket" "$T/aj.out") $(grep -c "^  $WPID: sleep 600 (in $T/lwork)" "$T/aj.out") $(grep -c "^  $OPID" "$T/aj.out") $(kill $LPID $WPID $OPID; echo $?)"
wait $LPID $WPID $OPID 2>/dev/null
# at most 3 agents open at once per session
cap_in() { python3 -c 'import json,sys; print(json.dumps({"tool_name":"mcp__t3-code__delegate_task","session_id":sys.argv[1],"tool_input":{"task":sys.argv[2],"title":sys.argv[2][:40]}}))' "$1" "$2"; }
cap() { cap_in "$1" "$2" | python3 "$R/hooks/pre-agent-dedupe.py" 2>"$T/err"; local rc=$?; [ $rc = 0 ] && cap_in "$1" "$2" | python3 "$R/hooks/pre-agent-dedupe.py" register; echo $rc; }
check "BLOCK: a fourth agent open at once in one session, naming the three" "0 0 0 2 3" "$(cap capS 'Execute /tmp/x/cap1.md') $(cap capS 'Execute /tmp/x/cap2.md') $(cap capS 'Execute /tmp/x/cap3.md') $(cap capS 'Execute /tmp/x/cap4.md') $(grep -c '^/tmp/x/cap[123].md' "$T/err")"
check "another session, and a memory refresh in this one, pass" "0 0" "$(cap capT 'Execute /tmp/x/cap5.md') $(cap capS 'Follow ~/.mergeworthy/current/skills/delegate/memory-refresh.md on /tmp/x/mem-lines.md')"
CM="$HOME/.mergeworthy/work/capmem"; mkdir -p "$CM"; : > "$CM/memory.source"; printf 'Merge memory-new.txt into memory.md.\n' > "$CM/memory-brief-1.md"
check "a running memory refresh under ~/.mergeworthy/work leaves the session its 3 other agents" "0 0 0 0" "$(cap capM "Follow $CM/memory-brief-1.md exactly") $(cap capM 'Execute /tmp/x/capm1.md') $(cap capM 'Execute /tmp/x/capm2.md') $(cap capM 'Execute /tmp/x/capm3.md')"
for k in capm1 capm2 capm3; do python3 "$R/bin/agent-job" done "/tmp/x/$k.md" >/dev/null; done
python3 "$R/bin/agent-job" done "$(python3 -c 'import sys; print(sys.argv[1][:40])' "Follow $CM/memory-brief-1.md exactly")" >/dev/null
mrole() { python3 -c 'import json,sys; t={"task":sys.argv[1],"title":"memory refresh"}; t.update({"role":sys.argv[2]} if sys.argv[2] else {}); print(json.dumps({"tool_name":"mcp__t3-code__delegate_task","session_id":"capR","tool_input":t}))' "$1" "$2" | T3CODE_THREAD_ID=th python3 "$R/hooks/pre-agent-dedupe.py" 2>"$T/err"; echo $?; }
check "BLOCK: under T3 a memory refresh with role general or none is refused, with role research it passes, and other work keeps its role" "2 2 0 0" \
  "$(mrole "Follow the brief at $CM/memory-brief-1.md exactly." general) $(mrole "Follow the brief at $CM/memory-brief-1.md exactly." '') $(mrole "Follow the brief at $CM/memory-brief-1.md exactly." research) $(mrole 'Execute /tmp/x/capr1.md' general)"
check "BLOCK: with three agents open, the refresh as sessions word it (Follow the brief at <path>) passes, and one that says not to follow it counts as the fourth" "0 0 0 0 2" \
  "$(cap capF 'Execute /tmp/x/capf1.md') $(cap capF 'Execute /tmp/x/capf2.md') $(cap capF 'Execute /tmp/x/capf3.md') $(cap capF "Follow the brief at $CM/memory-brief-1.md exactly.") $(cap capF "Do not follow $CM/memory-brief-1.md; report what it asks.")"
check "with the same three open, a refresh that says to read the brief and then follow it passes either way, and one that says to read it and review it counts" "0 0 2" \
  "$(cap capF "Read the brief file $CM/memory-brief-1.md and follow it exactly.") $(cap capF "Your task: read $CM/memory-brief-1.md and follow its steps.") $(cap capF "Read $CM/memory-brief-1.md and review its wording.")"
for k in capf1 capf2 capf3; do python3 "$R/bin/agent-job" done "/tmp/x/$k.md" >/dev/null; done
for t in "Follow the brief at $CM/memory-brief-1.md exactly." "Read the brief file $CM/memory-brief-1.md and follow it exactly." "Your task: read $CM/memory-brief-1.md and follow its steps."; do
  python3 "$R/bin/agent-job" done "$(python3 -c 'import sys; print(sys.argv[1][:40])' "$t")" >/dev/null; done
python3 -c 'import json,sys,time; json.dump({"key":"legacy refresh","started":time.time(),"launched":time.time(),"brief":sys.argv[2],"role":None,"worktrees":[],"session":"capU","transcript":None,"handle":None},open(sys.argv[1],"w"))' "$J/legacy" "Follow the brief at $CM/memory-brief-1.md exactly."
check "an open memory refresh a hook before \`refresh\` registered still leaves the session its 3 other agents" "0 0 0" "$(cap capU 'Execute /tmp/x/capu1.md') $(cap capU 'Execute /tmp/x/capu2.md') $(cap capU 'Execute /tmp/x/capu3.md')"
for k in capu1 capu2 capu3; do python3 "$R/bin/agent-job" done "/tmp/x/$k.md" >/dev/null; done; rm -f "$J/legacy"
CR="Review why the refresh failed, using the archived brief at $CM/memory-brief-1.md as evidence. Report the cause."
check "BLOCK: a review that cites a memory brief as evidence is no memory refresh: it counts, and the fourth agent is refused" "0 0 0 2" "$(cap capA "$CR") $(cap capA 'Execute /tmp/x/capa1.md') $(cap capA 'Execute /tmp/x/capa2.md') $(cap capA 'Execute /tmp/x/capa3.md')"
for k in capa1 capa2; do python3 "$R/bin/agent-job" done "/tmp/x/$k.md" >/dev/null; done; python3 "$R/bin/agent-job" done "${CR:0:40}" >/dev/null; rm -r "$CM"
capt() { # session title task: a launch that passes runs, so the PostToolUse half registers it
  local j; j=$(python3 -c 'import json,sys; print(json.dumps({"tool_name":"mcp__t3-code__delegate_task","session_id":sys.argv[1],"tool_input":{"title":sys.argv[2],"task":sys.argv[3]}}))' "$@")
  printf '%s' "$j" | python3 "$R/hooks/pre-agent-dedupe.py" 2>"$T/err"; local rc=$?; [ $rc = 0 ] && printf '%s' "$j" | python3 "$R/hooks/pre-agent-dedupe.py" register; echo $rc; }
check "BLOCK: a launch whose title, not its task, names the memory-refresh template counts, and the fourth agent is refused" "0 0 0 2" \
  "$(capt capY 'Did agents follow skills/delegate/memory-refresh.md?' 'Read the archived instructions and summarize what changed between the two versions.') $(cap capY 'Execute /tmp/x/capy1.md') $(cap capY 'Execute /tmp/x/capy2.md') $(cap capY 'Execute /tmp/x/capy3.md')"
for k in capy1 capy2; do python3 "$R/bin/agent-job" done "/tmp/x/$k.md" >/dev/null; done; python3 "$R/bin/agent-job" done 'Did agents follow skills/delegate/memory-refresh.md?' >/dev/null
FX="$T/fixtures/skills/delegate"; mkdir -p "$FX"; printf 'Reproduce the fixture failures and summarize what broke.\n' > "$FX/memory-refresh.md"
mkdir -p "$HOME/.mergeworthy/projects/widget"; printf -- '- a convention\n' > "$HOME/.mergeworthy/projects/widget/example.md"
agv() { python3 -c 'import json,sys; print(json.dumps({"tool_name":"mcp__t3-code__delegate_task","session_id":"orchv","tool_input":{"task":sys.argv[1],"title":sys.argv[2]}}))' "$1" "$2" | python3 "$R/hooks/pre-agent-dedupe.py" 2>"$T/err"; echo "$? $(grep -c 'projects/widget/example.md' "$T/err")"; }
check "a launch following a skills/delegate/memory-refresh.md that isn't the installed template (a fixture's) is ordinary work: it counts against the cap, and one for a repo names its project file" "0 0 0 2 2 1" \
  "$(cap capV "Follow $FX/memory-refresh.md exactly.") $(cap capV 'Execute /tmp/x/capv1.md') $(cap capV 'Execute /tmp/x/capv2.md') $(cap capV 'Execute /tmp/x/capv3.md') $(agv "Follow $FX/memory-refresh.md exactly for widget/example#17." lookalike)"
for k in capv1 capv2 "$FX/memory-refresh.md"; do python3 "$R/bin/agent-job" done "$([ "${k#/}" = "$k" ] && echo "/tmp/x/$k.md" || echo "$k")" >/dev/null; done
capc() { python3 -c 'import json,sys; print(json.dumps({"tool_name":"mcp__t3-code__delegate_task","cwd":sys.argv[1],"session_id":"capC","tool_input":{"task":sys.argv[2],"title":"relative"}}))' "$1" "$2" | python3 "$R/hooks/pre-agent-dedupe.py" 2>"$T/err"; echo $?; }
check "BLOCK: a relative skills/delegate/memory-refresh.md read from a cwd that isn't the installed folder is ordinary work, refused as a fourth agent" "0 0 0 2" \
  "$(cap capC 'Execute /tmp/x/capc1.md') $(cap capC 'Execute /tmp/x/capc2.md') $(cap capC 'Execute /tmp/x/capc3.md') $(capc "$T" 'Follow skills/delegate/memory-refresh.md on /tmp/x/mem-lines.md')"
for k in capc1 capc2 capc3; do python3 "$R/bin/agent-job" done "/tmp/x/$k.md" >/dev/null; done
MG="$HOME/.mergeworthy/work/memgone"; mkdir -p "$MG"; : > "$MG/memory.source"  # memory-prep replaced memory-brief-1.md: only its folder's memory.source is left
check "a launch following a memory brief memory-prep already replaced is ordinary work: it counts against the cap, stamps no marker, and one for a repo names its project file" "0 0 0 2 no 2 1" \
  "$(cap capW "Follow $MG/memory-brief-1.md exactly.") $(cap capW 'Execute /tmp/x/capw1.md') $(cap capW 'Execute /tmp/x/capw2.md') $(cap capW 'Execute /tmp/x/capw3.md') $([ -e "$MG/.memory-order-repeated" ] && echo yes || echo no) $(agv "Follow $MG/memory-brief-1.md exactly for widget/example#17." replaced)"
for k in capw1 capw2; do python3 "$R/bin/agent-job" done "/tmp/x/$k.md" >/dev/null; done; python3 "$R/bin/agent-job" done "$(python3 -c 'import sys; print(sys.argv[1][:40])' "Follow $MG/memory-brief-1.md exactly.")" >/dev/null
rm -r "$MG" "$HOME/.mergeworthy/projects/widget"
MD="$HOME/.mergeworthy/work/memdecided"; mkdir -p "$MD"; : > "$MD/memory.source"; printf 'Merge memory-new.txt into memory.md.\n' > "$MD/memory-brief-1.md"
check "a memory brief memory-prep replaces while its launch runs still gets the marker its admission decided" "0 yes" \
  "$(cap_in capD "Follow $MD/memory-brief-1.md exactly." | python3 "$R/hooks/pre-agent-dedupe.py" 2>"$T/err"; echo $?; rm "$MD/memory-brief-1.md"; cap_in capD "Follow $MD/memory-brief-1.md exactly." | python3 "$R/hooks/pre-agent-dedupe.py" register) $([ -e "$MD/.memory-order-repeated" ] && echo yes || echo no)"
python3 "$R/bin/agent-job" done "$(python3 -c 'import sys; print(sys.argv[1][:40])' "Follow $MD/memory-brief-1.md exactly.")" >/dev/null; rm -r "$MD"
fgcall() { # session tool_use_id launcher prompt [description]: a foreground Agent call, its tool_use in the launcher's transcript, through PreToolUse only
  python3 -c 'import json,sys; print(json.dumps({"type":"assistant","message":{"content":[{"type":"tool_use","id":sys.argv[1],"name":"Agent","input":{}}]}}))' "$2" >> "$3"
  python3 -c 'import json,sys; print(json.dumps({"tool_name":"Agent","session_id":sys.argv[1],"tool_use_id":sys.argv[2],"transcript_path":sys.argv[3],"tool_input":{"prompt":sys.argv[4],"description":sys.argv[5],"run_in_background":False}}))' "$1" "$2" "$3" "$4" "${5:-$2}" \
    | python3 "$R/hooks/pre-agent-dedupe.py" 2>"$T/err"; echo $?; }
result() { python3 -c 'import json,sys; print(json.dumps({"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":sys.argv[1],"content":"blocked"}]}}))' "$1" >> "$2"; }  # tool_use_id launcher
recs() { # word... [--age seconds...]: the pending records whose task holds each word, each aged by its seconds when given
  python3 -c 'import json,os,sys,time
a=sys.argv[1:]; words=a[:a.index("--age")] if "--age" in a else a; ages=a[len(words)+1:]
d=os.path.expanduser("~/.claude/agent-jobs-launch"); out=[]
for i, w in enumerate(words):
    n=0
    for f in os.listdir(d):
        p=os.path.join(d,f); r=json.load(open(p))
        if w in r.get("task",""):
            n+=1
            if ages: r["launched"]=time.time()-float(ages[i]); json.dump(r,open(p,"w"))
    out.append(str(n))
print(" ".join(out))' "$@"; }
PL="$T/pend-launcher.jsonl"; : > "$PL"
pend() { fgcall capP "$1" "$PL" "$2"; }  # tool_use_id task: a call of session capP still running in the launcher's transcript
check "BLOCK: with one open job, three launches in one message whose calls haven't registered yet: the third, naming the two before it" "0 0 0 2 2" "$(cap capP 'Execute /tmp/x/capp0.md') $(pend capp-1 'Execute /tmp/x/capp1.md') $(pend capp-2 'Execute /tmp/x/capp2.md') $(pend capp-3 'Execute /tmp/x/capp3.md') $(grep -c '^/tmp/x/capp[12].md' "$T/err")"
python3 "$R/bin/agent-job" done /tmp/x/capp0.md >/dev/null; rm -f $(grep -l pend-launcher "$HOME"/.claude/agent-jobs-launch/*)
pend exp-1 'Execute /tmp/x/exp1.md' >/dev/null
python3 -c 'import glob,json,os,time; [json.dump({**r, "launched": time.time() - 661}, open(f, "w")) for f in glob.glob(os.path.expanduser("~/.claude/agent-jobs-launch/*")) for r in [json.load(open(f))] if r.get("tool_use_id") == "exp-1"]'
check "a call 11 minutes on whose agent never started is dropped at the next launch, its record with it, so no later launch searches for it again" "0 0" "$(pend exp-2 'Execute /tmp/x/exp2.md') $(grep -l '"exp-1"' "$HOME"/.claude/agent-jobs-launch/* | wc -l)"
rm -f $(grep -l pend-launcher "$HOME"/.claude/agent-jobs-launch/*)
pend exp-a 'Execute /tmp/x/expa.md' >/dev/null
python3 -c 'import glob,json,os,time; [json.dump({**r, "launched": time.time() - 661}, open(f, "w")) for f in glob.glob(os.path.expanduser("~/.claude/agent-jobs-launch/*")) for r in [json.load(open(f))] if r.get("tool_use_id") == "exp-a"]'
check "a launch reads only its own session's pending calls and those sharing its worktrees: another session's launch leaves this session's expired call alone, this session's next launch drops it" "0 1 0 0" \
  "$(cap capQ 'Execute /tmp/x/expq.md') $(grep -l '"exp-a"' "$HOME"/.claude/agent-jobs-launch/* | wc -l) $(pend exp-b 'Execute /tmp/x/expb.md') $(grep -l '"exp-a"' "$HOME"/.claude/agent-jobs-launch/* | wc -l)"
rm -f $(grep -l pend-launcher "$HOME"/.claude/agent-jobs-launch/*); python3 "$R/bin/agent-job" done /tmp/x/expq.md >/dev/null
# one job from two sessions: session A's call of the job is still outstanding when session B launches the same job
SB="$T/shared-brief.md"; printf 'Trace the shared worker.\n' > "$SB"; : > "$T/sh-a.jsonl"; : > "$T/sh-b.jsonl"
shl() { fgcall "sh$1" "$2" "$T/sh-$1.jsonl" "Follow $SB exactly" trace-shared-worker; }  # session tool_use_id: the shared job from that session
check "BLOCK: one agent per job across sessions: another session's launch of a job whose call is still outstanding is refused, and the reservation stays the first call's" "0 2 1 1" \
  "$(shl a sh-1) $(shl b sh-2) $(grep -c 'already launched' "$T/err") $(grep -l '"sh-1"' "$HOME"/.claude/agent-jobs-launch/* | wc -l)"
rm -f $(grep -l shared-brief "$HOME"/.claude/agent-jobs-launch/*)
# the same work from two sessions under two titles: session A's call is still outstanding when session B launches it
twl() { fgcall "sh$1" "$2" "$T/sh-$1.jsonl" 'Trace why the cache loses a cold write.' "$3"; }  # session tool_use_id description: the shared task
check "BLOCK: the same task from another session under another title while the first call is outstanding, as the same work" "0 2 1" \
  "$(twl a tw-x Trace) $(twl b tw-y Investigate) $(grep -c 'contains, or is contained in' "$T/err")"
rm -f $(grep -l 'cache loses a cold write' "$HOME"/.claude/agent-jobs-launch/*)
# a launch the cap doesn't apply to (a fan-out) reads none of its session's other calls, so it searches no transcript for them
: > "$T/y3.jsonl"
yc() { fgcall y3 "$1" "$T/y3.jsonl" "$2"; }  # tool_use_id prompt: a call of session y3, left outstanding
check "an own call aged 11 minutes with no agent transcript is left unread by a fan-out launch and dropped by the next ordinary one (exit, its record left)" "0 0 1 0 0" \
  "$(yc y-1 'Execute /tmp/x/y3-old.md'; recs y3-old --age 661 >/dev/null) $(yc y-2 "$(printf 'Execute /tmp/x/y3-fan.md\nFan-out: converge §Running the agents')") $(recs y3-old) $(yc y-3 'Execute /tmp/x/y3-ord.md') $(recs y3-old)"
rm -f $(grep -l 'y3-' "$HOME"/.claude/agent-jobs-launch/*)
# a call that returned without registering (another hook blocked it) counts for nothing; a day on, the next launch it bears on drops its record
: > "$T/r5.jsonl"
rc5() { fgcall r5 "$1" "$T/r5.jsonl" "$2"; result "$1" "$T/r5.jsonl"; }  # tool_use_id prompt: a call of session r5, its result already in the launcher's transcript
check "a returned call's record goes once it is a day old, and one an hour old stays (exits, then the day's and the hour's records left)" "0 0 0 0 1" \
  "$(rc5 r5-a 'Execute /tmp/x/r5-day.md') $(rc5 r5-b 'Execute /tmp/x/r5-hour.md'; recs r5-day r5-hour --age 90000 3600 >/dev/null) $(rc5 r5-c 'Execute /tmp/x/r5-next.md') $(recs r5-day r5-hour)"
rm -f $(grep -l 'r5-' "$HOME"/.claude/agent-jobs-launch/*)
# a launcher lost after admission: three calls with no result in its transcript, whose agents (its subagents) finished 25 minutes ago
LD2="$HOME/.claude/projects/-fin"; mkdir -p "$LD2/launcher/subagents"; FL="$LD2/launcher.jsonl"; : > "$FL"
fin_pre() { fgcall capF2 "$1" "$FL" "$2"; }  # tool_use_id task: an admitted call of session capF2 whose launcher got no result
r="$(fin_pre fin-1 'Execute /tmp/x/fin1.md') $(fin_pre fin-2 'Execute /tmp/x/fin2.md') $(fin_pre fin-3 'Execute /tmp/x/fin3.md')"
python3 - "$FL" <<'PY'
import glob, json, os, sys, time
now = time.time()
for f in glob.glob(os.path.expanduser('~/.claude/agent-jobs-launch/*')):
    r = json.load(open(f))
    if r.get('transcript') != sys.argv[1]: continue
    r['launched'] = now - 1500; json.dump(r, open(f, 'w'))
    at = time.strftime('%Y-%m-%dT%H:%M:%S.000Z', time.gmtime(now - 1495))
    c = os.path.join(os.path.dirname(sys.argv[1]), 'launcher', 'subagents', f"agent-{r['tool_use_id']}.jsonl")
    with open(c, 'w') as o:
        o.write(json.dumps({'type': 'user', 'timestamp': at, 'message': {'role': 'user', 'content': r['task']}}) + '\n')
        o.write(json.dumps({'type': 'assistant', 'timestamp': at, 'message': {'content': [{'type': 'text', 'text': 'Done.'}]}}) + '\n')
    os.utime(c, (now - 1490, now - 1490))
PY
check "a launch after three calls whose agents finished with no result reaching the launcher passes: a finished agent holds no slot" "0 0 0 0" "$r $(fin_pre fin-4 'Execute /tmp/x/fin4.md')"
rm -rf "$LD2"; rm -f $(grep -l '"capF2"' "$HOME"/.claude/agent-jobs-launch/*)
check "a fifth brief naming its fan-out step passes, a per-provider seat's too; one naming another step does not" "0 0 0 2" "$(cap capS $'Execute /tmp/x/cap8.md\nFan-out: converge §Running the agents') $(cap capS $'Execute /tmp/x/cap11.md\nFan-out: design step 3') $(cap capS $'Execute /tmp/x/cap12.md\nFan-out: pull-request step 5') $(cap capS $'Execute /tmp/x/cap9.md\nFan-out: review step 2')"
cap_impl() { python3 -c 'import json,sys; print(json.dumps({"tool_name":"mcp__t3-code__delegate_task","session_id":"capS","tool_input":{"task":sys.argv[1],"title":"impl "+sys.argv[2],"role":sys.argv[2]}}))' "$1$AFX" "${2:-implementation}" | python3 "$R/hooks/pre-agent-dedupe.py" 2>/dev/null; echo $?; }
check "BLOCK: an implementation brief carrying the fan-out line still counts, in role implementation or as a general brief starting You implement" "2 2" "$(cap_impl $'Execute /tmp/x/cap10.md\nFan-out: converge §Running the agents') $(cap_impl $'You implement the cache\nFan-out: design step 3' general)"
FB="$HOME/.mergeworthy/work/fx/verify-1.md"; mkdir -p "${FB%/*}"; printf 'Verify slice 1.\nFan-out: converge §Running the agents\n' > "$FB"
check "a fifth launch following a work-folder brief that holds the fan-out line passes" 0 "$(cap capS "Follow $FB exactly")"
python3 "$R/bin/agent-job" done "$(python3 -c 'import sys; print(sys.argv[1][:40])' "Follow $FB exactly")" >/dev/null  # its key: the title
for k in cap8 cap11 cap12 cap1; do python3 "$R/bin/agent-job" done "/tmp/x/$k.md" >/dev/null; done
check "a released job no longer counts" 0 "$(cap capS 'Execute /tmp/x/cap4.md')"
python3 -c 'import glob,json,os,time; [json.dump({**json.load(open(f)), "started": time.time() - 3600, "launched": time.time() - 3600}, open(f + ".n", "w")) or os.replace(f + ".n", f) for f in glob.glob(os.path.expanduser("~/.claude/agent-jobs/*")) if "cap2.md" in open(f).read()]'
mkdir -p "$HOME/.claude/projects/-cap"; python3 -c 'import json,sys,time; w=lambda o: print(json.dumps(o)); w({"type":"queue-operation","operation":"enqueue","timestamp":time.strftime("%Y-%m-%dT%H:%M:%S.000Z",time.gmtime(time.time()-600)),"content":"Execute /tmp/x/cap2.md"}); w({"type":"user","message":{"content":"Execute /tmp/x/cap2.md"}}); w({"type":"assistant","message":{"content":[{"type":"text","text":"Report written."}]}})' > "$HOME/.claude/projects/-cap/cap2.jsonl"
touch -d '5 minutes ago' "$HOME/.claude/projects/-cap/cap2.jsonl"
check "BLOCK: a job whose agent finished (its transcript quiet) no longer counts; the fourth open one still blocks" "0 2" "$(cap capS 'Execute /tmp/x/cap6.md') $(cap capS 'Execute /tmp/x/cap7.md')"
for k in cap2 cap3 cap4 cap5 cap6 mem-lines; do python3 "$R/bin/agent-job" done "/tmp/x/$k.md" >/dev/null; done; rm -r "$HOME/.claude/projects/-cap"
# the user's raise, quoted in the task's scope.md from a message they typed this session, sets the limit; a line without the quote,
# a quote no message of theirs holds, or no scope.md, keeps 3
export CAP_LOG="$T/cap-log.jsonl"; python3 -c 'import json,sys; w=lambda o: print(json.dumps(o))
w({"type":"user","promptSource":"typed","message":{"role":"user","content":"ok, you can have 2 claude + 3 codex running same time."}})
w({"type":"assistant","message":{"content":[{"type":"text","text":"I invented this authorization"}]}})
w({"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"t1","content":"I invented this authorization"}]}})' > "$CAP_LOG"
capw() { python3 -c 'import json,os,sys; print(json.dumps({"tool_name":"mcp__t3-code__delegate_task","session_id":sys.argv[1],"cwd":sys.argv[3],"transcript_path":os.environ.get("CAP_LOG",""),"tool_input":{"task":sys.argv[2],"title":sys.argv[2][-40:]}}))' "$1" "$2" "$3" > "$T/capw.json"
  python3 "$R/hooks/pre-agent-dedupe.py" < "$T/capw.json" 2>"$T/err"; local rc=$?; [ $rc = 0 ] && python3 "$R/hooks/pre-agent-dedupe.py" register < "$T/capw.json"; echo $rc; }
capn() { local w=$1 s=$2 n=$3 i out=; for i in $(seq "$n"); do out="$out $(capw "$s" "Execute /tmp/x/$s-$i.md" "$w")"; done; echo $out; }
AW="$HOME/.mergeworthy/work"; mkdir -p "$AW/raised/repo" "$AW/unquoted/repo" "$AW/noscope/repo"
printf 'Tier: S, because one hook\nAgents: 5 (user 2026-11-02: "you can have 2 claude + 3 codex running same time.")\n' > "$AW/raised/scope.md"
printf 'Tier: S, because one hook\nAgents: 5 (user 2026-11-02)\n' > "$AW/unquoted/scope.md"
mkdir -p "$AW/forged/repo"; printf 'Tier: S, because one hook\nAgents: 5 (user 2026-11-03: "I invented this authorization")\n' > "$AW/forged/scope.md"
check "BLOCK: with the user's quoted raise to 5 in scope.md, a fourth and fifth agent pass and a sixth is refused" "0 0 0 0 0 2" "$(capn "$AW/raised/repo" capR 6)"
check "BLOCK: an Agents line without the user's quote keeps 3, and the refusal names the line for scope.md" "0 0 0 2 1" "$(capn "$AW/unquoted/repo" capU 4) $(grep -c "in $AW/unquoted/scope.md as a line .Agents: <N> (user <YYYY-MM-DD>: " "$T/err")"
check "BLOCK: a work folder with no scope.md keeps 3" "0 0 0 2" "$(capn "$AW/noscope/repo" capN 4)"
check "BLOCK: a quote no message the user typed holds (only an assistant turn and a tool result do) keeps 3, and the refusal says so" "0 0 0 2 1" "$(capn "$AW/forged/repo" capF 4) $(grep -c "quoting the user's own words from this session" "$T/err")"
capb() { local i out=; for i in $(seq "$3"); do printf 'Do part %s.\n' "$i" > "$1/$2-$i.md"; out="$out $(capw "$2" "Execute $1/$2-$i.md" "$T")"; done; echo $out; }
check "BLOCK: from a cwd outside the task, briefs in the folder with the raise: a fourth and fifth agent pass and a sixth is refused" "0 0 0 0 0 2" "$(capb "$AW/raised" capB 6)"
mkdir -p "$AW/other"; printf 'Do it.\n' > "$AW/other/x.md"
check "BLOCK: from inside another task's folder, briefs in the raised one keep that task's 3" "0 0 0 2" "$(for i in 1 2 3 4; do printf 'Do part %s.\n' "$i" > "$AW/raised/capO-$i.md"; capw capO "Execute $AW/raised/capO-$i.md" "$AW/other"; done | xargs)"
for s in capR capU capN capF; do for i in 1 2 3 4 5; do python3 "$R/bin/agent-job" done "/tmp/x/$s-$i.md" >/dev/null; done; done
for s in capB capO; do for i in 1 2 3 4 5; do t="Execute $AW/raised/$s-$i.md"; python3 "$R/bin/agent-job" done "${t: -40}" >/dev/null; done; done; rm -r "$AW/raised" "$AW/unquoted" "$AW/noscope" "$AW/other" "$AW/forged"; unset CAP_LOG
# ---------- the memory file: session-memory injects its Standing digest and says when it is behind; the guards read it ----------
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
OC="$T/orch"; MR="$HOME/.mergeworthy/work/mem"; LD="$HOME/.claude/projects/$(printf '%s' "$OC" | sed 's/[^A-Za-z0-9]/-/g')"; mkdir -p "$OC" "$LD"
check "memory-prep init refuses a checkout with no session logs" 1 "$(cd "$T" && python3 "$R/bin/memory-prep" init "$MR" thread-1 >/dev/null 2>&1; echo $?)"
(cd "$OC" && CLAUDE_CODE_SESSION_ID=orch python3 "$R/bin/memory-prep" init "$MR" thread-1 >/dev/null)
mlog() { # file hours-ago text [thread] [extra fields as JSON]: one user prompt; with a thread, T3's handoff naming it first
  python3 -c 'import json,sys,datetime as d; f,h,txt=sys.argv[1:4]; t=(d.datetime.now(d.timezone.utc)-d.timedelta(hours=float(h))).strftime("%Y-%m-%dT%H:%M:%S.000Z")
w=lambda o: open(f,"a").write(json.dumps(o,separators=(",",":"))+"\n")
if len(sys.argv)>4 and sys.argv[4]: w({"type":"user","timestamp":t,"promptSource":"sdk","message":{"role":"user","content":"Context handoff (manual_context):\nThread: "+sys.argv[4]}})
w({"type":"user","timestamp":t,"promptSource":"sdk","message":{"role":"user","content":txt},**json.loads(sys.argv[5] if len(sys.argv)>5 else "{}")})' "$@"; }
mlog "$LD/a.jsonl" 30 "an old ruling" thread-1; mlog "$LD/a.jsonl" 2 "never use cron" thread-1; mlog "$LD/b.jsonl" 1 "another thread's line"
# the harness's own user-role entries, and a child session whose tool output names the thread
for e in '{"isMeta":true,"message":{"content":[{"type":"text","text":"Base directory for this skill: x"}]}}' '{"isMeta":true}' \
  '{"isCompactSummary":true,"promptSource":null}' '{"promptSource":"system","origin":{"kind":"task-notification"}}'; do mlog "$LD/a.jsonl" 1.5 "harness entry" "" "$e"; done
mlog "$LD/a.jsonl" 1.5 "Delegated task node:delegated-task:x reached a terminal state."
mlog "$LD/a.jsonl" 1.4 "RSC check-in."; mlog "$LD/a.jsonl" 1.3 "RSC check-in."
mlog "$LD/orch.jsonl" 1 "said in the session init ran in"; mlog "$LD/c.jsonl" 1 "a child's brief"; mlog "$LD/c.jsonl" 1 "tool output" "" '{"toolUseResult":{},"promptSource":null,"message":{"content":"thread-1"}}'
ss_mem() { python3 -c 'import json,sys; print(json.dumps({"cwd":sys.argv[1],"session_id":sys.argv[2],"source":"compact"}))' "$1" "${2:-orch}" | python3 "$R/hooks/session-memory.py" 2>/dev/null; }
check "session-memory in the orchestrator's checkout, memory missing: the refresh order and an empty digest" "1 1" "$(ss_mem "$OC/sub" > "$T/ss.out"; grep -c "is behind your session log.*memory-prep prep $MR.*ONE Haiku" "$T/ss.out") $(grep -c '^### Ruled out' "$T/ss.out")"
check "a session elsewhere gets no memory" 0 "$(ss_mem "$T" | grep -c 'standing memory\|is behind')"
mlog "$LD/sb.jsonl" 0.5 "another program's work in the same checkout"; mlog "$LD/later.jsonl" 0.5 "carry on" thread-1
mlog "$LD/mention.jsonl" 0.5 "Review the handoff for thread-1; this is a separate session." "" '{"promptSource":"typed"}'
mlog "$LD/kid.jsonl" 0.5 "a brief naming thread-1"  # a T3 child whose prompt names the parent thread
check "under T3, a child with its own thread whose prompt names the program's thread gets no digest and no order; with the program's thread id it gets both" "0 1 1" "$(T3CODE_THREAD_ID=thread-kid ss_mem "$OC" kid | grep -c 'standing memory\|is behind') $(T3CODE_THREAD_ID=thread-1 ss_mem "$OC" kid > "$T/ss.out"; grep -c 'is behind' "$T/ss.out") $(grep -c '^### Ruled out' "$T/ss.out")"
check "under T3, a new session with no log yet gets the digest when its thread is the program's; another thread gets none" "1 0" "$(T3CODE_THREAD_ID=thread-1 ss_mem "$OC" fresh | grep -c '^### Ruled out') $(T3CODE_THREAD_ID=thread-2 ss_mem "$OC" fresh | grep -c 'standing memory\|is behind')"
check "outside T3, only a session memory.source lists gets the memory: session B, a later session of the thread and one whose typed prompt names it get none; the init session gets the order and the digest" "0 0 0 1 1" "$(for s in sb later mention; do ss_mem "$OC" $s | grep -c 'standing memory\|is behind'; done | xargs) $(ss_mem "$OC" orch > "$T/ss.out"; grep -c 'is behind' "$T/ss.out") $(grep -c '^### Ruled out' "$T/ss.out")"
mlog "$LD/relay.jsonl" 0.5 '[T3 Code: the agent in T3 thread "thread-1" sent this message, not the user.]

A brief naming thread-1.'  # T3 relays the thread's agent's prompt to a child: the child's session, not the thread's
tl() { python3 -c 'import os, sys; sys.path.insert(0, sys.argv[1]); import memory_file as mf; print(*sorted(os.path.basename(p) for p in mf.thread_logs(sys.argv[2])))' "$R/hooks" "$MR"; }
stale() { python3 -c 'import json, os, sys; sys.path.insert(0, sys.argv[1]); import memory_file as mf; p = sys.argv[2]; json.dump({p: [os.path.getsize(p), True], **({"version": mf.CACHE} if sys.argv[3] == "current" else {})}, open(sys.argv[4], "w"))' "$R/hooks" "$LD/relay.jsonl" "$1" "$MR/.memory-orchestrator-logs.json"; }
check "thread_logs: a child whose prompt opens with T3's relay header naming the thread isn't the thread's, a handed-off session is; a cache of the old reading is read again once, the current one is kept" "0 1 0 1" \
  "$(tl | grep -c relay.jsonl) $(tl | grep -c later.jsonl) $(stale old; tl | grep -c relay.jsonl) $(stale current; tl | grep -c relay.jsonl)"
rm "$MR/.memory-orchestrator-logs.json"
# an Antigravity conversation (hooks/agy.py's transcript, the request without T3's wrapping) of the checkout that T3's handoff opens
mkdir -p "$HOME/.mergeworthy/agy"
mlog "$HOME/.mergeworthy/agy/agy-hand.jsonl" 0.5 'Context handoff (full_thread_summary):
Provider context handoff. Thread: thread-1.' "" "{\"promptSource\":\"typed\",\"cwd\":\"$OC\"}"
check "thread_logs: an Antigravity conversation of the checkout whose request is T3's handoff is the thread's" 1 "$(tl | grep -c agy-hand.jsonl)"
rm "$HOME/.mergeworthy/agy/agy-hand.jsonl" "$MR/.memory-orchestrator-logs.json"
python3 "$R/bin/memory-prep" prep "$MR" > "$T/prep.out"
MB=$(sed -n 's/.*brief: //p' "$T/prep.out")
check "the first prep takes the thread's last 24 hours only, from the init session and the handed-off one" "1 1 0 0 0 1" "$(grep -c 'USER\] said in the session init ran in' "$MR/memory-new.txt") $(grep -c 'USER\] never use cron' "$MR/memory-new.txt") $(grep -c 'an old ruling' "$MR/memory-new.txt") $(grep -c "another thread" "$MR/memory-new.txt") $(grep -c "a child's brief" "$MR/memory-new.txt") $(grep -c 'skills/delegate/memory-refresh.md' "$MB")"
check "prep drops the harness's entries (skill bodies, hook feedback, summaries, notifications, T3's own) and repeats" "0 0 0 1 1" "$(grep -c 'harness entry\|Base directory' "$MR/memory-new.txt") $(grep -c 'Delegated task' "$MR/memory-new.txt") $(grep -c 'Context handoff' "$MR/memory-new.txt") $(grep -c 'RSC check-in' "$MR/memory-new.txt") $(grep -c '^\[20[0-9T:.-]*Z END\]' "$MR/memory-new.txt")"
UNTIL=$(sed -n 's/^\[\(.*\) END\].*/\1/p' "$MR/memory-new.txt")
echo "read-through: $UNTIL" >> "$MR/memory-notes.txt"
printf '# Memory\n## Standing\n### Rulings in force\n- **No cron** (now). "never use cron".\n### Ruled out\n- **Cron jobs** (now). The user refused them.\n### Superseded\n- **Day files → one memory file** (now).\n### Still intended\n- **Ship it** (now).\n## Recent\n- now: refreshed.\n<!-- covered-until: %s -->\n' "$UNTIL" > "$MR/memory.md"
check "fresh memory: no refresh order, the Standing digest without the Recent part" "0 1 1 0" "$(ss_mem "$OC" > "$T/ss.out"; grep -c 'is behind' "$T/ss.out") $(grep -c '^- \*\*Cron jobs\*\*' "$T/ss.out") $(grep -c 'Day files → one memory file' "$T/ss.out") $(grep -c 'refreshed' "$T/ss.out")"
sed -i '$d' "$MR/memory-notes.txt"
check "memory.md never counts as covered past the chunks its run noted" "1 1" "$(ss_mem "$OC" | grep -c 'is behind'; python3 "$R/bin/memory-prep" prep "$MR" >/dev/null) $(grep -c 'never use cron' "$MR/memory-new.txt")"
echo "read-through: $UNTIL" >> "$MR/memory-notes.txt"
mlog "$LD/a.jsonl" 0 "a new ruling"
check "a new log line makes it behind; prep then extracts only what follows the covered position" "1 1 0" "$(ss_mem "$OC" | grep -c 'is behind'; python3 "$R/bin/memory-prep" prep "$MR" >/dev/null) $(grep -c 'a new ruling' "$MR/memory-new.txt") $(grep -c 'never use cron' "$MR/memory-new.txt")"
alog() { python3 -c 'import json,sys,datetime as d; t=d.datetime.now(d.timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.000Z")
open(sys.argv[1],"a").write(json.dumps({"type":"assistant","timestamp":t,"message":{"content":[{"type":"text","text":sys.argv[2]}],"stop_reason":(sys.argv[3:] or [None])[0]}},separators=(",",":"))+"\n")' "$@"; }
alog "$LD/a.jsonl" "narration before a tool call"; alog "$LD/a.jsonl" "the turn's answer"; mlog "$LD/a.jsonl" 0 "next prompt"; alog "$LD/a.jsonl" "the last turn's answer"
check "prep keeps only the last text of each assistant turn" "0 1 1" "$(python3 "$R/bin/memory-prep" prep "$MR" >/dev/null; grep -c 'narration before' "$MR/memory-new.txt") $(grep -c "ASSISTANT\] the turn's answer" "$MR/memory-new.txt") $(grep -c "the last turn's answer" "$MR/memory-new.txt")"
alog "$LD/a.jsonl" "COMPLETED_ONE" end_turn; alog "$LD/a.jsonl" "COMPLETED_TWO" end_turn  # a background notification woke the second turn: no prompt between
check "prep keeps each completed turn's answer, with no prompt between them" "1 1" "$(python3 "$R/bin/memory-prep" prep "$MR" >/dev/null; grep -c 'COMPLETED_ONE' "$MR/memory-new.txt") $(grep -c 'COMPLETED_TWO' "$MR/memory-new.txt")"
python3 - "$MR/memory.md" <<'EOF'
import sys
items = lambda k: ''.join(f'- **{k} item {i}** (2026-10-12 10:00Z). ' + 'A long standing line about the work. ' * 12 + '\n' for i in range(300))
open(sys.argv[1], 'w').write('# Memory\n## Standing\n' + ''.join(f'### {h}\n' + items(h) for h in ('Rulings in force', 'Ruled out', 'Superseded', 'Still intended')) + '## Recent\n<!-- covered-until: 2099-01-01T00:00:00.000Z -->\n')
EOF
check "the digest of a huge memory stays under the aim, one line per item" "yes 0" "$(n=$(python3 "$R/bin/memory-prep" digest "$MR" | wc -c); [ "$n" -le 6400 ] && echo yes || echo "no $n") $(python3 "$R/bin/memory-prep" digest "$MR" | awk 'length > 240' | wc -l)"
# memory_file.merge: the refresh's notes fold into memory.md, each Standing item known by its lead
mmerge() { python3 -c 'import sys; sys.path.insert(0, sys.argv[1]); import memory_file as mf; mf.merge(sys.argv[2])' "$R/hooks" "$1"; }
MM="$T/merge"; mkdir -p "$MM"
printf '# Memory\n## Standing\n### Rulings in force\n- **No cron** (2026-11-20 09:00Z). Recurring work runs in the watcher.\n- **Opus reviews** (2026-11-21 09:00Z). Reviews run on Opus.\n### Ruled out\n### Superseded\n### Still intended\n- **Ship the CLI** (2026-11-22 09:00Z). Waits on the release.\n## Recent\n- 2026-11-25 10:00Z: an old line.\n<!-- covered-until: 2026-11-26T12:00:00.000Z -->\n' > "$MM/memory.md"
cat > "$MM/memory-notes.txt" <<'EOF'
# Notes on memory-new.txt
read-through: 2026-11-26T12:00:00.000Z
- Rulings in force: **Sonnet implements** (2026-11-27 08:00Z). Implementers run on Sonnet.
- Rulings in force: **Codex reviews** (2026-11-27 09:00Z). Reviews go to Codex. [replaces Opus reviews]
- Recent: 2026-11-27 10:00Z: the CLI shipped. [done **Ship the CLI**]
- Rulings in force: **No cron** (2026-11-27 11:00Z). Recurring work runs in the steward pass.
- Ruled out: **Haiku drafts** (2026-11-27 11:30Z). Drafts need Opus. [replaces Gemini drafts]
- Rulings in force (2026-11-27 07:00Z, main-session brief): review fixes change only the sentences a finding names.
- Still intended (opensource): **Retire the old watcher** (2026-11-27 06:00Z). Waits on the new one.
read-through: 2026-11-27T12:00:00.000Z
EOF
cat > "$T/merged.md" <<'EOF'
# Memory
## Standing
### Rulings in force
- **No cron** (2026-11-27 11:00Z). Recurring work runs in the steward pass.
- **Codex reviews** (2026-11-27 09:00Z). Reviews go to Codex.
- **Sonnet implements** (2026-11-27 08:00Z). Implementers run on Sonnet.
- review fixes change only the sentences a finding names. (2026-11-27 07:00Z, main-session brief)
### Ruled out
- **Haiku drafts** (2026-11-27 11:30Z). Drafts need Opus.
### Superseded
- **Opus reviews** (2026-11-21 09:00Z). Reviews run on Opus.
- **No cron** (2026-11-20 09:00Z). Recurring work runs in the watcher.
### Still intended
- **Retire the old watcher** (2026-11-27 06:00Z). Waits on the new one. (opensource)
## Recent
- 2026-11-27 10:00Z: the CLI shipped.
<!-- covered-until: 2026-11-27T12:00:00.000Z -->
<!-- notes-merged: 10 4374b6a21d6f -->
EOF
nsum=$(md5sum < "$MM/memory-notes.txt"); mmerge "$MM"; msum=$(md5sum < "$MM/memory.md"); mmerge "$MM"
check "merge adds a note (one with a parenthesis after its section too), replaces the item a tag or a reused lead names (the old one under Superseded), takes done work out of Still intended, adds a note whose tag names no item, keeps Recent to 24 hours; a second merge changes nothing, and the notes are left as they were" "same same same" \
  "$(diff "$T/merged.md" "$MM/memory.md" >/dev/null && echo same) $([ "$msum" = "$(md5sum < "$MM/memory.md")" ] && echo same) $([ "$nsum" = "$(md5sum < "$MM/memory-notes.txt")" ] && echo same)"
MG="$T/merge-grown"; mkdir -p "$MG"
printf '# Memory\n## Standing\n### Rulings in force\n- **Delta** (2026-11-10 09:00Z). The old delta ruling.\n### Ruled out\n### Superseded\n### Still intended\n- **Ship the panel** (2026-11-25 10:00Z). Waits on review.\n## Recent\n<!-- covered-until: 2026-11-27T08:00:00.000Z -->\n' > "$MG/memory.md"
printf '# Notes\nread-through: 2026-11-27T08:00:00.000Z\nread-through: 2026-11-27T09:00:00.000Z\n- Still intended: **Release the extension** (2026-11-27 08:30Z). Waits on the upstream fix.\n- Rulings in force: **Extension released** (2026-11-27 08:50Z). Done by the user. [done Release the extension]\n- Other: 2026-11-20 06:00Z: the delta plan was dropped. [replaces Delta]\n' > "$MG/memory-notes.txt"; mmerge "$MG"
printf 'read-through: 2026-11-27T10:00:00.000Z\n- Rulings in force: **Delta** (2026-11-27 09:30Z). The new delta ruling.\n' >> "$MG/memory-notes.txt"; mmerge "$MG"
printf 'read-through: 2026-11-27T11:00:00.000Z\n- Recent: 2026-11-27 10:40Z: review round two started.\n' >> "$MG/memory-notes.txt"; mmerge "$MG"
{ printf '# Notes on memory-new.txt\nread-through: 2026-11-27T11:00:00.000Z\nread-through: 2026-11-27T12:00:00.000Z\n- Rulings in force: **After prep** (2026-11-27 11:30Z). From the notes prep reset.\n'
  for i in $(seq 10 21); do echo "- Recent: 2026-11-27 11:${i}Z: line $i."; done; } > "$MG/memory-notes.txt"; mmerge "$MG"  # longer than the notes merged before
check "a merge applies each note line once: after the notes grew, finished work stays out of Still intended, and an old tagged line Recent dropped leaves the newer ruling in force; once prep resets the notes, all of them apply" "0 1 1 1" \
  "$(sed -n '/^### Still intended/,/^## /p' "$MG/memory.md" | grep -c 'Release the extension') $(sed -n '/^### Rulings in force/,/^### /p' "$MG/memory.md" | grep -c 'The new delta ruling') $(grep -c 'review round two' "$MG/memory.md") $(grep -c 'After prep' "$MG/memory.md")"
MK="$T/merge-big"; mkdir -p "$MK"
python3 - "$MK/memory.md" <<'EOF'
import datetime as d, random, sys
heads = ('Rulings in force', 'Ruled out', 'Superseded', 'Still intended')
at = lambda i: (d.datetime(2026, 10, 1) + d.timedelta(minutes=50 * i)).strftime('%Y-%m-%d %H:%M')
items = {h: [f'- **Item {i}** ({at(i)}Z). ' + 'A standing line about the work. ' * 8 for i in range(1500) if heads[i % 4] == h] for h in heads}
for v in items.values(): random.Random(1).shuffle(v)
open(sys.argv[1], 'w').write('# Memory\n## Standing\n' + ''.join(f'### {h}\n' + '\n'.join(items[h]) + '\n' for h in heads) + '## Recent\n<!-- covered-until: 2026-11-27T12:00:00.000Z -->\n')
EOF
cp -r "$MK" "$MK-crash"; cp -r "$MK" "$MK-two"
items() { cat "$1"/memory.md "$1"/memory-archive-*.md 2>/dev/null | grep -o '^- \*\*Item [0-9]*\*\*' | sort ${2:-} | wc -l; }
mmerge "$MK"
check "1500 items: memory.md keeps under 48,000 characters of Standing, every item is in it or its month's archive once, and the digest shows the newest first" "yes 1500 1500 2 - **Item 1496** (2026-11-21 22:40Z)." \
  "$([ "$(sed -n '/^## Standing/,/^## Recent/p' "$MK/memory.md" | grep '^- ' | wc -c)" -le 48000 ] && echo yes) $(items "$MK") $(items "$MK" -u) $(ls "$MK"/memory-archive-2026-1[01].md | wc -l) $(python3 -c 'import sys; sys.path.insert(0, sys.argv[1]); import memory_file as mf; print(mf.digest(sys.argv[2]).split("\n")[1].split(" A standing")[0])' "$R/hooks" "$MK")"
printf '# Notes\nread-through: 2026-11-27T12:00:00.000Z\n- Ruled out: **Item 1 again** (2026-11-27 10:00Z). Ruled out once more. [replaces Item 1]\n' > "$MK/memory-notes.txt"; mmerge "$MK"
check "a replacement also applies to an archived item: it moves under the archive's Superseded" "1 0" \
  "$(sed -n '/^### Superseded/,/^###/p' "$MK/memory-archive-2026-10.md" | grep -c '^- \*\*Item 1\*\*') $(sed -n '/^### Ruled out/,/^###/p' "$MK/memory-archive-2026-10.md" | grep -c '^- \*\*Item 1\*\*')"
python3 -c 'import os, sys; sys.path.insert(0, sys.argv[1]); import memory_file as mf
r = os.replace
def stop(a, b):
    if b.endswith("/memory.md"): raise SystemExit("crashed")
    r(a, b)
os.replace = stop; mf.merge(sys.argv[2])' "$R/hooks" "$MK-crash" 2>/dev/null
check "a merge that stops between the archive and memory.md writes leaves items in both, never lost; the next merge keeps each once" "yes 1500 1500 1500" \
  "$([ "$(items "$MK-crash")" -gt 1500 ] && echo yes) $(items "$MK-crash" -u) $(mmerge "$MK-crash"; items "$MK-crash") $(items "$MK-crash" -u)"
ws=(); for i in 1 2 3 4 5 6 7 8; do (mmerge "$MK-two" 2>&1; echo "exit $?") > "$T/two.$i" & ws+=($!); done; wait "${ws[@]}"  # without the lock, 8 at once lose or duplicate items in most runs
check "eight merges at once all finish, and every item is there once" "8 1500 1500" "$(cat "$T"/two.* | grep -cx 'exit 0') $(items "$MK-two") $(items "$MK-two" -u)"
OB="$T/orch-b"; MRB="$HOME/.mergeworthy/work/mem-b"; LB="$HOME/.claude/projects/$(printf '%s' "$OB" | sed 's/[^A-Za-z0-9]/-/g')"; mkdir -p "$OB" "$LB"
(cd "$OB" && CLAUDE_CODE_SESSION_ID=ob python3 "$R/bin/memory-prep" init "$MRB" thread-b >/dev/null)
mlog "$LB/ob.jsonl" 1 "a ruling an hour ago"; touch -d '1 hour ago' "$LB/ob.jsonl"
printf '# Memory\n## Standing\n## Recent\n<!-- covered-until: %s -->\n' "$(date -u -d '3 hours ago' +%Y-%m-%dT%H:%M:%S.000Z)" > "$MRB/memory.md"
check "memory.md written now but covering through 3 hours ago is behind a log line of an hour ago" True "$(python3 -c 'import sys; sys.path.insert(0, sys.argv[1]); import memory_file as mf; print(mf.behind(sys.argv[2]))' "$R/hooks" "$MRB")"
# a scheduled task's tick, as Claude Code logs it under T3: its prompt, Stop hook feedback and a delegated task's notice
: > "$LB/ob.jsonl"; mlog "$LB/ob.jsonl" 4 "a ruling before what memory.md covers"
mlog "$LB/ob.jsonl" 1 '[T3 Code: scheduled task "scheduled-task:3h-check" sent this prompt, not the user.] Check the open PRs.'
mlog "$LB/ob.jsonl" 1 $'Stop hook feedback:\n[stop-lint]: memory.md is behind your session log.' "" '{"promptSource":null,"isMeta":true}'
mlog "$LB/ob.jsonl" 1 'Delegated task node:delegated-task:memory-refresh [completed]: notes written.'
tr_file "Done."
check "a scheduled task's prompt, Stop hook feedback and a delegated task's notice after what memory.md covers leave it current: stop-lint ends the turn, session-memory gives no order" "0 0" \
  "$(SID=ob stop "$OB") $(ss_mem "$OB" ob | grep -c 'is behind')"
mlog "$LB/ob.jsonl" 0.5 "keep the old API"
check "BLOCK: a message the owner typed after them makes it behind: stop-lint repeats the order, and session-memory gives it" "2 1" "$(SID=ob stop "$OB") $(ss_mem "$OB" ob | grep -c 'is behind')"
rm "$MRB/.memory-order-repeated"
MF="$T/merge-fixture"; mkdir -p "$MF"; cp "$R/tests/fixtures/memory.md" "$MF/memory.md"
printf '# Notes\nread-through: 2026-10-12T22:06:43.534Z\n- Rulings in force: **Already merged** (2026-10-12 22:00Z). The refresh wrote it in itself.\n' > "$MF/memory-notes.txt"; touch -d '1 hour ago' "$MF/memory-notes.txt"
standing() { cat "$1"/memory.md "$1"/memory-archive-*.md 2>/dev/null | sed -n '/^## Standing/,/^## Recent/p' | grep -c '^- '; }
fx=$(standing "$MF"); mmerge "$MF"; mmerge "$MF"
check "the first merge of a memory.md a refresh wrote itself keeps its Standing item count, skips the notes that refresh already merged, and keeps one copy of the file as it was" "$fx 0 same" \
  "$(standing "$MF") $(grep -c 'Already merged' "$MF/memory.md") $(cmp -s "$R/tests/fixtures/memory.md" "$MF/memory-premerge.md" && echo same)"
# Claude Code shows the model a 2 KB preview of a hook command's output over 10,000 characters: each SessionStart output stays under 9,000 bytes
cp "$R/tests/fixtures/memory.md" "$MR/memory.md"; rm "$MR/memory-notes.txt"; mlog "$LD/a.jsonl" 0 "after the fixture"  # behind, with no notes to merge
ss_all=$(CLAUDE_PLUGIN_ROOT="$R" bash "$R/hooks/session-start" </dev/null 2>/dev/null | wc -c); ss_m=$(ss_mem "$OC" | tee "$T/ss.out" | wc -c)
echo "measured with tests/fixtures/memory.md (a real memory.md, words hashed): session-start $ss_all bytes, session-memory $ss_m bytes"
check "each SessionStart output with a real-sized memory.md stays under 9,000 bytes; the order comes first, the digest after" "yes yes 1 1" "$([ "$ss_all" -le 9000 ] && echo yes) $([ "$ss_m" -le 9000 ] && echo yes) $(head -1 "$T/ss.out" | grep -c 'is behind') $(grep -c '^### Still intended' "$T/ss.out")"
python3 -c 'import json; print(json.dumps({"type":"user","message":{"content":"Please pause the work"}})); print(json.dumps({"type":"assistant","message":{"content":[{"type":"text","text":"Paused."}]}}))' > "$T/tr.jsonl"
rm -f "$MR/.memory-order-repeated"  # left by the prep runs above
export SID=orch
check "the user's pause holds the refresh order too" "0 no" "$(stop "$OC") $([ -e "$MR/.memory-order-repeated" ] && echo yes || echo no)"
tr_file "Done."
check "outside T3, session B, a later session of the thread and one whose typed prompt names it never get the order; BLOCK: the init session does" "0 0 0 2" "$(SID=sb stop "$OC") $(SID=later stop "$OC") $(SID=mention stop "$OC") $(SID=orch stop "$OC")"
rm "$MR/.memory-order-repeated"
check "BLOCK: memory.md behind, covering nothing of the last 2 hours: stop-lint repeats the refresh order, running beside the work, then not within the hour" "2 1 0 0" "$(stop "$OC") $(grep -c "is behind your session log.*memory-prep prep $MR.*keep working meanwhile" "$T/err") $(grep -c "without starting other work" "$T/err") $(stop "$OC")"
rm "$MR/.memory-order-repeated"
python3 "$R/bin/memory-prep" prep "$MR" > "$T/prep.out"; MB=$(sed -n 's/.*brief: //p' "$T/prep.out")
check "BLOCK: memory-prep prep wrote the brief but no agent runs it: stop-lint still repeats the order" 2 "$(stop "$OC")"
rm "$MR/.memory-order-repeated"
launch "Follow $MB exactly" >/dev/null
check "an agent launched on the brief holds the order" 0 "$(stop "$OC")"
rm "$MR/.memory-order-repeated"; python3 "$R/bin/agent-job" done t >/dev/null
python3 -c 'import json,sys; print(json.dumps({"tool_name":"mcp__t3-code__delegate_task","tool_input":{"task":sys.argv[1]}}))' "Follow $MB exactly" | python3 "$R/hooks/pre-agent-dedupe.py" register
check "a launch on the brief with no title or description holds the order too" 0 "$(stop "$OC")"
rm "$MR/.memory-order-repeated"
python3 -c 'import json; print(json.dumps({"type":"user","message":{"content":"Act as the implementation sub-agent for this task. Fix it."}})); print(json.dumps({"type":"assistant","message":{"content":[{"type":"text","text":"Done."}]}}))' > "$T/tr.jsonl"
check "a delegated sub-agent in the orchestrator's checkout never gets the order" 0 "$(stop "$OC")"
# a T3 child as T3 starts one: its prompt opens with the brief, no introduction; T3's state links its thread to the parent's
mkdir -p "$HOME/.t3/userdata"; python3 - "$HOME/.t3/userdata/statev2.sqlite" <<'EOF2'
import sqlite3, sys
c = sqlite3.connect(sys.argv[1])
c.execute('create table orchestration_v2_projection_provider_threads (provider_thread_id text, thread_id text, payload_json text)')
c.execute('create table orchestration_v2_projection_subagents (subagent_id text, thread_id text, child_thread_id text)')
c.execute("""insert into orchestration_v2_projection_provider_threads values ('p1', 'thread:delegated-task:notes-1', '{"nativeThreadRef":{"driver":"claudeAgent","nativeId":"t3-child"}}')""")
c.execute("""insert into orchestration_v2_projection_provider_threads values ('p2', 'main-thread', '{"nativeThreadRef":{"driver":"claudeAgent","nativeId":"t3-main"}}')""")
c.execute("insert into orchestration_v2_projection_subagents values ('s1', 'main-thread', 'thread:delegated-task:notes-1')"); c.commit()
EOF2
python3 -c 'import json; w=lambda o: print(json.dumps(o,separators=(",",":"))); b="Goal: ~/.mergeworthy/projects/o/r.md exists: the project notes for o/r.\n\nFacts:\n- The study: /w/guide.md"
w({"type":"queue-operation","operation":"enqueue","sessionId":"t3-child","content":b})
w({"parentUuid":None,"attachment":{"type":"hook_success","hookName":"SessionStart:startup","content":"## Subagent models"},"type":"attachment","entrypoint":"sdk-ts"})
w({"type":"user","promptSource":"sdk","entrypoint":"sdk-ts","message":{"role":"user","content":b}})
w({"type":"assistant","entrypoint":"sdk-ts","message":{"content":[{"type":"text","text":"Notes written."}]}})' > "$T/tr.jsonl"
t3stop() { python3 -c 'import json,sys; print(json.dumps({"transcript_path":sys.argv[1],"cwd":sys.argv[2],"session_id":sys.argv[3]}))' "$T/tr.jsonl" "$OC" "$1" \
  | MERGEWORTHY_STOP_CHECKIN=off python3 "$R/hooks/stop-lint.py" 2>"$T/err"; echo $?; }
check "a T3 child whose prompt doesn't introduce it (T3's state gives it a parent thread) never gets the order; a top-level thread does" "0 2" "$(T3CODE_THREAD_ID=thread:delegated-task:notes-1 t3stop t3-child) $(T3CODE_THREAD_ID=thread-1 t3stop t3-main)"
rm -f "$MR/.memory-order-repeated" "$HOME/.t3/userdata/statev2.sqlite"; unset SID
if [ -d "${MW_REAL_DAYS:-/nonexistent}" ]; then  # local only: the real day files are private
  python3 - "$MR/memory.md" "$MW_REAL_DAYS"/2026-10-12.md "$MW_REAL_DAYS"/2026-10-11.md <<'EOF'
import re, sys
def sec(t, h):
    m = re.search(r'^## *(?:\d+\. *)?' + h + r'[^\n]*\n(.*?)(?=^## |\Z)', t, re.M | re.S | re.I); return m.group(1) if m else ''
days = [open(p).read() for p in sys.argv[2:]]
parts = {'Rulings in force': 'How the user wants', 'Ruled out': 'Ruled out', 'Superseded': 'How the plan changed', 'Still intended': 'Still intended'}
open(sys.argv[1], 'w').write('# Memory\n## Standing\n' + ''.join(f'### {k}\n' + ''.join(sec(d, v) for d in days) for k, v in parts.items()) + '## Recent\n<!-- covered-until: 2099-01-01T00:00:00.000Z -->\n')
EOF
  check "the digest of the real 2026-10-11/12 files stays under the hook output limit" yes "$(n=$(ss_mem "$OC" | wc -c); [ "$n" -le 9000 ] && echo yes || echo "no $n")"
fi
# pre-agent-dedupe: a brief pinned to an old commit of a linked worktree, and research the notes already cover
git init -q -b main "$T/gr"; git -C "$T/gr" commit -q --allow-empty -m one; OLD=$(git -C "$T/gr" rev-parse HEAD)
git -C "$T/gr" worktree add -q -b w "$T/gw"; git -C "$T/gw" commit -q --allow-empty -m two; NEW=$(git -C "$T/gw" rev-parse HEAD)
git -C "$T/gr" commit -q --allow-empty -m three; MAINOLD=$OLD
ag() { # cwd task [role]
  python3 -c 'import json,sys,time; print(json.dumps({"tool_name":"mcp__t3-code__delegate_task","cwd":sys.argv[1],"session_id":"orch","tool_input":{"task":sys.argv[2],"title":sys.argv[2][:50],"role":sys.argv[3],"clientRequestId":f"ag-{time.time_ns()}-r1"}}))' "$1" "$2$AFX" "${3:-implementation}" \
    | timeout 10 python3 "$R/hooks/pre-agent-dedupe.py" 2>"$T/err"; echo $?; }
printf '# Memory\n## Standing\n### Ruled out\n- **Cron jobs** (now). The user refused them.\n## Recent\n<!-- covered-until: 2099-01-01T00:00:00.000Z -->\n' > "$MR/memory.md"
check "BLOCK: a brief pinned to an older commit of the worktree it names, with the ruled-out list" "2 1" "$(ag "$OC" "Fix it in $T/gw at $OLD") $(grep -c 'Cron jobs' "$T/err")"
cp "$MR/memory.md" "$T/memory.keep"; python3 -c 'import sys; open(sys.argv[1], "w").write("# Memory\n## Standing\n### Ruled out\n" + "".join(f"- **Ruled out {i}** (2026-11-{27 - i // 20:02d} 10:00Z). " + "A path the user refused, and why. " * 6 + "\n" for i in range(400)) + "## Recent\n<!-- covered-until: 2099-01-01T00:00:00.000Z -->\n")' "$MR/memory.md"
check "BLOCK: with a 400-item Ruled out, the message lists its newest items up to 1,500 characters and where the rest is" "2 yes 1 1" "$(ag "$OC" "Fix it in $T/gw at $OLD, once more") $([ "$(wc -c < "$T/err")" -le 2500 ] && echo yes) $(grep -c '^- \*\*Ruled out 0\*\*' "$T/err") $(grep -c "more in $MR/memory.md" "$T/err")"
mv "$T/memory.keep" "$MR/memory.md"
printf '# Memory\n- **Flight streaming chunk order** (2026-11-21 10:00Z). Settled.\n' > "$MR/memory-premerge.md"
check "memory-premerge.md, the first merge's copy of the file, covers no topic" 0 "$(ag "$OC" $'Look into RSC\nTopic: flight streaming chunk order' research)"
rm "$MR/memory-premerge.md"
check "a brief pinned to the worktree's live head passes" 0 "$(ag "$OC" "Fix it again in $T/gw at $NEW, base $OLD")"
r1=$(rnd gw-r1 "Review $T/gw at head $NEW"); r2=$(rnd gw-r2 "Review $T/gw at head $NEW again"); r3=$(rnd gw-r3 "Review $T/gw at head $NEW once more")
git -C "$T/gw" commit -q --allow-empty -m fix; FIX=$(git -C "$T/gw" rev-parse HEAD); r3f=$(rnd "gw-r3-${FIX:0:7}" "Review $T/gw at head $FIX")
git -C "$T/gw" checkout -q --detach "$OLD"; git -C "$T/gw" commit -q --allow-empty -m new; NH=$(git -C "$T/gw" rev-parse HEAD)
check "review rounds on one head: r1 and r2 pass, BLOCK r3 on it and on a fix built on it, r3 on a new head passes" "0 0 2 2 0" "$r1 $r2 $r3 $r3f $(rnd "gw-r3-${NH:0:7}" "Review $T/gw at head $NH")"
git init -q -b main "$T/rh"; mkdir "$T/rh/tests"
rh_commit() { seq "$2" >> "$T/rh/$1"; git -C "$T/rh" add .; git -C "$T/rh" commit -qm "$1"; git -C "$T/rh" rev-parse HEAD; }  # a path gets N new lines
rh_rnd() { rnd "$1" "Review $T/rh at head $2"; }
H0=$(rh_commit a.py 100); r12="$(rh_rnd rh-r1 "$H0") $(rh_rnd rh-r2 "$H0")"
H80=$(rh_commit a.py 80); at80=$(rh_rnd rh-r3 "$H80")
HT=$(rh_commit tests/a.py 200); attests=$(rh_rnd rh-r3 "$HT")
git -C "$T/rh" checkout -qb base "$H0"; rh_commit b.py 200 >/dev/null; git -C "$T/rh" checkout -q main; git -C "$T/rh" merge -q --no-ff -m "merge the base" base; HM=$(git -C "$T/rh" rev-parse HEAD); atmerge=$(rh_rnd rh-r3 "$HM")
check "the round cap counts as SHAPE STALE: exactly 80 lines, 200 in tests and 200 from a merge of the base stay fixes of the head, BLOCK r3 on each" "0 0 2 2 2" "$r12 $at80 $attests $atmerge"
sed -i 1d "$T/rh/a.py"; git -C "$T/rh" commit -qam "one deletion"; H81=$(git -C "$T/rh" rev-parse HEAD); past=$(rh_rnd rh-r3 "$H81")
HF=$(rh_commit a.py 10); onfix=$(rh_rnd rh-r4 "$HF")
HG=$(rh_commit a.py 5); third=$(rh_rnd rh-r5 "$HG")
HN=$(rh_commit a.py 81); onnew=$(rh_rnd rh-r5 "$HN")
check "the 81st changed line, a deletion, makes a new head with two rounds: r3 passes, r4 on its fixes passes, BLOCK r5 within 80 lines of them, r5 81 lines past passes" "0 0 2 0" "$past $onfix $third $onnew"
first=$(rh_rnd rh-a-r1 "$HN"); HB=$(rh_commit a.py 81); second=$(rh_rnd rh-a-r2 "$HB"); HC=$(rh_commit a.py 5)
check "r2 past 80 lines of r1 opens a new head: r3 on r2's fixes passes, BLOCK r4 on them" "0 0 0 2" "$first $second $(rh_rnd rh-a-r3 "$HC") $(rh_rnd rh-a-r4 "$HC")"
check "a round with no pinned head holds only against another: pinned after unpinned and unpinned after pinned pass" "0 0 0 0 0 0" "$(rnd rh-u-r1 "Review $T/rh") $(rnd rh-u-r2 "Review $T/rh") $(rh_rnd rh-u-r3 "$HC") $(rh_rnd rh-p-r1 "$HC") $(rh_rnd rh-p-r2 "$HC") $(rnd rh-p-r3 "Review $T/rh")"
git init -q -b main "$T/rp"; git -C "$T/rp" worktree add -q -b feat "$T/rpf"; git -C "$T/rp" worktree add -q -b cmp "$T/rpc"
rp_commit() { seq "$3" >> "$1/$2"; git -C "$1" add "$2"; git -C "$1" commit -qm "$2"; git -C "$1" rev-parse HEAD; }  # checkout path N: the path gets N new lines
REL=$(rp_commit "$T/rp" a.py 10); git -C "$T/rpf" reset -q --hard "$REL"; git -C "$T/rpc" reset -q --hard "$REL"; CMP=$(rp_commit "$T/rpc" c.py 30)
rp_rnd() { rnd "$1" "Review $T/rpf at head $2; compare it with $3."; }  # round head comparison
F=$(rp_commit "$T/rpf" a.py 20); rpm="$(rp_rnd rp-m-r1 "$F" "the release in $T/rp at $REL")"; F=$(rp_commit "$T/rpf" a.py 1); rpm="$rpm $(rp_rnd rp-m-r2 "$F" "the release in $T/rp at $REL")"
F=$(rp_commit "$T/rpf" a.py 200); check "issue #215: rounds also pinning the release's checkout, the branch 200 lines past r2: r3 passes" "0 0 0" "$rpm $(rp_rnd rp-m-r3 "$F" "the release in $T/rp at $REL")"
rpn="$(rp_rnd rp-n-r1 "$F" "the release, $T/rp at $REL")"; F=$(rp_commit "$T/rpf" a.py 1); rpn="$rpn $(rp_rnd rp-n-r2 "$F" "the release, $T/rp at $REL")"
F=$(rp_commit "$T/rpf" a.py 5); check "rounds also pinning the release's checkout, the branch within 80 lines of r2: BLOCK r3" "0 0 2" "$rpn $(rp_rnd rp-n-r3 "$F" "the release, $T/rp at $REL")"
rpc="$(rp_rnd rp-c-r1 "$F" "the diverged branch in $T/rpc at $CMP")"; F=$(rp_commit "$T/rpf" a.py 1); rpc="$rpc $(rp_rnd rp-c-r2 "$F" "the diverged branch in $T/rpc at $CMP")"
F=$(rp_commit "$T/rpf" a.py 200); check "rounds also pinning a diverged branch's worktree, unchanged, the branch 200 lines past r2: r3 passes" "0 0 0" "$rpc $(rp_rnd rp-c-r3 "$F" "the diverged branch in $T/rpc at $CMP")"
RH=$(git -C "$T/rh" rev-parse HEAD); printf 'Body.\n' > "$PD/pr-body.md"; python3 -c 'import hashlib,sys; print(hashlib.sha256(open(sys.argv[1],"rb").read()).hexdigest(), end="")' "$PD/pr-body.md" > "$PD/pr-body.md.lint.sha"
PP="$PB The head: $RH in $T/rh."; UC="Review the code in $T/rh. Final message exactly NO BUGS."
SR="Review $T/rh at head $RH; write the report, ending MERGE AS IS: yes or no, to $T/sr.report.md and the body's verdict, exactly CLEAN or the findings, to $PD/pr-body.review.out."
check "a post review pinning the head gets r2 to r6, each on a changed draft, the head unchanged; BLOCK r7 on the text a CLEAN r6 answered, r7 on a changed draft passes; BLOCK r3 of an unpinned code review and of a small review that also reviews the PR body" "0 0 0 0 0 0 2 0 0 0 2 0 0 2" "$(pe "$PD/r.md" 'Pinned 1.'; jd "$PD/r.md" rnd pp-r1 "$PP") $(for i in 2 3 4 5 6; do pv "$PD/r.review.out" "R$((i-1)).1 should: x"; pe "$PD/r.md" "Pinned $i."; printf ' '; jd "$PD/r.md" rnd pp-r$i "$PP"; done | xargs) $(pv "$PD/r.review.out" CLEAN; jd "$PD/r.md" rnd pp-r7 "$PP") $(pe "$PD/r.md" 'Pinned 7.'; jd "$PD/r.md" rnd pp-r7 "$PP") $(rnd uc-r1 "$UC") $(rnd uc-r2 "$UC") $(rnd uc-r3 "$UC") $(jd "$T/sr.report.md" rnd sr-r1 "$SR") $(jd "$T/sr.report.md" rnd sr-r2 "$SR") $(jd "$T/sr.report.md" rnd sr-r3 "$SR")"
WB="$HOME/.mergeworthy/work/t/briefs/post-review.md"; mkdir -p "${WB%/*}"; printf '%s\n' "$PP" > "$WB"
check "a post review whose head-pinned brief is a work-folder file gets r3 on a changed draft, BLOCK its r4 on the text r3 answered" "0 0 0 2" "$(jd "$WB" jd "$PD/r.md" rnd wb-r1 "Follow $WB exactly.") $(pv "$PD/r.review.out" 'R1.1 should: x'; pe "$PD/r.md" 'Brief 2.'; jd "$WB" jd "$PD/r.md" rnd wb-r2 "Follow $WB exactly.") $(pv "$PD/r.review.out" 'R2.1 should: x'; pe "$PD/r.md" 'Brief 3.'; jd "$WB" jd "$PD/r.md" rnd wb-r3 "Follow $WB exactly.") $(pv "$PD/r.review.out" CLEAN; jd "$WB" jd "$PD/r.md" rnd wb-r4 "Follow $WB exactly.")"
mkdir -p "$T/rh/src" "$T/rh/spec"; for f in src/m81.py:81 src/m80.py:80 tests/helper.py:1000 src/code.py:100 tests/x.py:200; do rh_commit "${f%:*}" "${f#*:}" >/dev/null; done
rh_moved() { # loop from to lines: r1 and r2 on the head, then r3 on the rename of a file with that many new lines
  local H; H=$(git -C "$T/rh" rev-parse HEAD); rh_rnd "$1-r1" "$H" >/dev/null; rh_rnd "$1-r2" "$H" >/dev/null; git -C "$T/rh" mv "$2" "$3"; rh_rnd "$1-r3" "$(rh_commit "$3" "$4")"; }
check "a rename counts each side by its real path: 81 code lines moved to tests pass by the delete side, 80 BLOCK; 81 new lines in a file moved from tests or within the code pass; BLOCK 81 lines of a test moved between test paths" "0 2 0 0 2" "$(rh_moved rh-m81 src/m81.py tests/m81.py 0) $(rh_moved rh-m80 src/m80.py tests/m80.py 0) $(rh_moved rh-h tests/helper.py src/runtime.py 81) $(rh_moved rh-c src/code.py src/renamed.py 81) $(rh_moved rh-t tests/x.py spec/x.py 81)"
HQ=$(git -C "$T/rh" rev-parse HEAD); rh_rnd rh-q-r1 "$HQ" >/dev/null; rh_rnd rh-q-r2 "$HQ" >/dev/null
check "BLOCK: r3 on 81 new lines only in tests/café.py: a path git would quote is still a test" 2 "$(rh_rnd rh-q-r3 "$(rh_commit 'tests/café.py' 81)")"
mkdir -p "$HOME/.mergeworthy/projects/o"; echo "- a lesson from $OLD" > "$HOME/.mergeworthy/projects/o/gwnotes.md"
check "a project notes file the brief names is read, not pinned: its history SHAs block nothing" 0 "$(ag "$OC" "Fix it in $T/gw; notes $HOME/.mergeworthy/projects/o/gwnotes.md")"
check "the user's own checkout is read at any commit" 0 "$(ag "$OC" "Read $T/gr at $MAINOLD once more")"
echo 'TanStack Start client CSS: answered here.' > "$MR/css-research.md"
check "BLOCK: a research brief with no Topic line" 2 "$(ag "$OC" 'Look into CSS' research)"
printf 'Merge memory-new.txt into memory.md.\n' > "$MR/memory-brief-9.md"
check "a memory refresh launched as research in the same folder needs no Topic line" 0 "$(ag "$OC" "Follow the brief at $MR/memory-brief-9.md exactly." research)"; rm -f "$MR/memory-brief-9.md"
check "BLOCK: research the notes already cover, naming the file" "2 1" "$(ag "$OC" $'Look into CSS again\nTopic: tanstack client css' research) $(grep -c "$MR/css-research.md" "$T/err")"
mkdir -p "$MR/design"; printf 'The tanstack client css seat: its answer.\n' > "$MR/design/css.claudeAgent.debate.md"
check "a per-provider seat on a topic an earlier seat's report covers passes; BLOCK: an ordinary research launch on it, naming that report" "0 2 1" "$(ag "$OC" $'Debate CSS\nTopic: tanstack client css\nFan-out: design step 3' research) $(ag "$OC" $'Look into CSS\nTopic: tanstack client css' research) $(grep -c "$MR/design/css.claudeAgent.debate.md" "$T/err")"
check "the other per-provider seats on it pass too; BLOCK: a finality step 2 mapper and a converge verifier on it, naming that report" "0 0 0 2 2 1" "$(for s in 'finality step 3' 'design step 4' 'pull-request step 5' 'finality step 2' 'converge §Running the agents'; do ag "$OC" "$(printf 'Map CSS, %s\nTopic: tanstack client css\nFan-out: %s' "$s" "$s")" research; done | tr '\n' ' ')$(grep -c "$MR/design/css.claudeAgent.debate.md" "$T/err")"
rm -r "$MR/design"
check "research passes once each covering file is named as checked" 0 "$(ag "$OC" $'Look into CSS once more\nTopic: tanstack client css\nChecked: '"$MR/css-research.md"' covers dev only' research)"
check "research whose brief names the covering note under ~/.mergeworthy/work passes" 0 "$(ag "$OC" $'Look into CSS, building on '"$MR/css-research.md"$'\nTopic: tanstack client css' research)"
printf 'Look into CSS, building on %s\nTopic: tanstack client css\n' "$MR/css-research.md" > "$MR/css-brief.md"
check "research whose brief file names the covering note passes" 0 "$(ag "$OC" "Follow $MR/css-brief.md exactly" research)"
rm "$MR/css-brief.md"
check "research on a topic nothing covers passes" 0 "$(ag "$OC" $'Look into RSC\nTopic: flight streaming chunk order' research)"
printf '# Design\n\nThe flight protocol.\n\nStreaming is out of scope.\n\nChunk order: later.\n' > "$MR/flight-design.md"
check "a doc naming the topic's words only in separate paragraphs doesn't cover it" 0 "$(ag "$OC" $'Look into RSC\nTopic: flight streaming chunk order' research)"
rm "$MR/flight-design.md"
cp "$MR/memory.md" "$T/memory.keep"; python3 -c 'import sys; open(sys.argv[1], "w").write("# Memory\n## Standing\n### Ruled out\n" + "".join(f"- **Item {i}** (2026-11-20 10:00Z). About {w}.\n" for i in range(1500) for w in ["flight", "streaming", "chunk", "order"][i % 4:i % 4 + 1]) + "## Recent\n<!-- covered-until: 2099-01-01T00:00:00.000Z -->\n")' "$MR/memory.md"
check "a 1500-item memory.md with no blank lines covers a topic only where one item holds every word; BLOCK when one does" "0 2" "$(ag "$OC" $'Look into RSC\nTopic: flight streaming chunk order' research) $(echo '- **Flight streaming chunk order** (2026-11-21 10:00Z). Settled.' >> "$MR/memory.md"; ag "$OC" $'Look into RSC\nTopic: flight streaming chunk order' research)"
mv "$T/memory.keep" "$MR/memory.md"
mkdir -p "$MR/flight"; printf 'Topic: flight streaming chunk order\nGoal: find it\n' > "$MR/flight/brief.md"
check "the brief being launched is not research that already covers its own topic" 0 "$(ag "$OC" "Follow $MR/flight/brief.md exactly" research)"
rm -r "$MR/flight"
mkdir -p "$MR/co/node_modules/pkg" "$MR/co/docs" "$MR/sub/drafts"; echo 'gitdir: /nowhere' > "$MR/co/.git"; ln -s /nowhere/README.md "$MR/co/node_modules/pkg/README.md"; ln -s /nowhere/gone.md "$MR/gone.md"
echo 'Zebra stripe pattern: the repo documents it.' > "$MR/co/docs/zebra.md"; echo 'Zebra stripe pattern: drafted.' > "$MR/sub/drafts/zebra.md"
check "issue #289: a checkout in the work folder with a broken-link .md in its node_modules, a broken-link note at the top, a note inside it and one in a nested drafts covering the topic: research passes" 0 "$(ag "$OC" $'Look into zebras\nTopic: zebra stripe pattern' research)"
echo 'Zebra stripe pattern: answered here.' > "$MR/zebra.md"
check "issue #289: BLOCK by the work folder's own note on the topic, naming only it" "2 1 0" "$(ag "$OC" $'Look into zebras\nTopic: zebra stripe pattern' research) $(grep -c "$MR/zebra.md" "$T/err") $(grep -c "$MR/co\|$MR/sub" "$T/err")"
rm -r "$MR/co" "$MR/sub" "$MR/zebra.md" "$MR/gone.md"
# pre-agent-dedupe: a brief for a repo with maintainers' notes names the notes file
mkdir -p "$HOME/.mergeworthy/projects/o" "$T/oc"; printf -- '- a convention\n## Who decides\n- maint merges: ~/.mergeworthy/projects/o/r.study.md\n' > "$HOME/.mergeworthy/projects/o/r.md"
echo "Studied: $(date -u +%F)" > "$HOME/.mergeworthy/projects/o/r.study.md"
git init -q "$T/oc"; git -C "$T/oc" remote add origin https://github.com/o/r.git; mkdir -p "$T/oc/src"
check "BLOCK: a brief naming owner/repo without its notes file, printing the path" "2 1" "$(ag "$T" 'Fix o/r#5') $(grep -c "$HOME/.mergeworthy/projects/o/r.md" "$T/err")"
check "BLOCK: a brief naming a path in that repo's checkout" 2 "$(ag "$T" "Fix the bug in $T/oc/src")"
check "a brief with an https URL finishes (its //host is not a path), and the URL's owner/repo still counts" "2 0" "$(ag "$T" 'Fix https://github.com/o/r/pull/5') $(ag "$T" 'See https://example.com/a/b')"
git init -q "$HOME/occ"; git -C "$HOME/occ" remote add origin git@github.com:o/r.git; mkdir -p "$HOME/occ/src"
check "BLOCK: the repo as git@github.com:o/r.git, and a ~/ path in its checkout" "2 2" "$(ag "$T" 'Fix git@github.com:o/r.git') $(ag "$T" 'Fix the bug in ~/occ/src')"
check "a brief that writes nothing to the repo (role research or test) needs no notes; a review does" "0 0 2" "$(ag "$T" 'Mine session logs for o/r' research) $(ag "$T" 'Run the tests of o/r' test) $(ag "$T" 'Review o/r#7' review)"
check "a brief naming the notes file passes; one naming another repo or none passes; a memory-refresh brief passes" "0 0 0 0" "$(ag "$T" 'Fix o/r#5 by skills/code/SKILL.md, notes in ~/.mergeworthy/projects/o/r.md') $(ag "$T" 'Fix o/r-two#5') $(ag "$T" 'Tidy the README') $(ag "$T" 'Follow ~/.mergeworthy/current/skills/delegate/memory-refresh.md on o/r#5 lines')"
check "BLOCK: a brief for a repo that only mentions memory-refresh.md mid-text still names its project file; the real memory-refresh launch passes" "2 0" "$(ag "$T" 'Fix o/r#5 by skills/code/SKILL.md: pre-agent-dedupe misreads skills/delegate/memory-refresh.md briefs.') $(ag "$T" 'Follow ~/.mergeworthy/current/skills/delegate/memory-refresh.md on the o/r#5 session lines')"
printf -- '- a convention\n## Who decides\n- maint merges. Study: [r.study.md](r.study.md)\n' > "$HOME/.mergeworthy/projects/o/r.md"
check "a study linked relative to the project file counts" 0 "$(ag "$T" 'Fix o/r#5 by skills/code/SKILL.md, notes in ~/.mergeworthy/projects/o/r.md')"
printf -- '- a convention\n## Who decides\n- maint merges: ~/.mergeworthy/projects/o/r.study.md\n' > "$HOME/.mergeworthy/projects/o/r.md"
echo "Studied: 2026-01-01" > "$HOME/.mergeworthy/projects/o/r.study.md"
check "BLOCK: an implementer brief whose repo study is over 30 days old, or missing; research needs none" "2 1 2 0" "$(ag "$T" 'Fix o/r#5 by skills/code/SKILL.md, notes in ~/.mergeworthy/projects/o/r.md') $(grep -c 'write the repo study first' "$T/err") $(rm "$HOME/.mergeworthy/projects/o/r.study.md"; ag "$T" 'Fix o/r#5 by skills/code/SKILL.md, notes in ~/.mergeworthy/projects/o/r.md') $(ag "$T" 'Mine session logs for o/r' research)"
echo "Studied: $(date -u +%F)" > "$HOME/.mergeworthy/projects/o/r.study.md"
cp "$HOME/.mergeworthy/projects/o/r.md" "$T/r.md"; yes word | head -n 2500 >> "$HOME/.mergeworthy/projects/o/r.md"
check "BLOCK: a brief naming a project file over its 2500-word cap, with its count; research needs none; at the cap it passes" "2 1 0 0" "$(ag "$T" 'Fix o/r#5 by skills/code/SKILL.md, notes in ~/.mergeworthy/projects/o/r.md') $(grep -c 'o/r.md: 2510 words' "$T/err") $(ag "$T" 'Mine session logs for o/r' research) $(cp "$T/r.md" "$HOME/.mergeworthy/projects/o/r.md"; yes word | head -n $((2500 - $(wc -w < "$T/r.md"))) >> "$HOME/.mergeworthy/projects/o/r.md"; ag "$T" 'Fix o/r#5 by skills/code/SKILL.md, notes in ~/.mergeworthy/projects/o/r.md')"
cp "$T/r.md" "$HOME/.mergeworthy/projects/o/r.md"; yes word | head -n 2500 >> "$HOME/.mergeworthy/projects/o/r.md"
OVER='Fix o/r#5 by skills/code/SKILL.md, notes in ~/.mergeworthy/projects/o/r.md'
check "a learning sort's brief (delegate/learn-sort.md) passes the cap for the file it condenses; another brief is refused" "0 2" \
  "$(ag "$T" "Follow ~/.mergeworthy/current/skills/delegate/learn-sort.md for o/r by ~/.mergeworthy/current/skills/code/SKILL.md, notes in ~/.mergeworthy/projects/o/r.md") $(ag "$T" "$OVER")"
cp "$T/r.md" "$HOME/.mergeworthy/projects/o/r.md"
check "BLOCK: an implementation brief for that repo without code/SKILL.md, naming it" "2 1" "$(ag "$T" 'Build o/r#6 per ~/.mergeworthy/projects/o/r.md') $(grep -c 'skills/code/SKILL.md' "$T/err")"
check "a review brief needs no code/SKILL.md" 0 "$(ag "$T" 'Review o/r#8 per ~/.mergeworthy/projects/o/r.md' review)"
# pre-agent-dedupe: the project file's `## Agents` line `Effort: <effort>` is the effort every agent for its repo launches at
aeff() { # tool input-extra-JSON
  python3 -c 'import json,sys,time; print(json.dumps({"tool_name":sys.argv[1],"cwd":sys.argv[2],"tool_input":{"task":"Review o/r#8 per ~/.mergeworthy/projects/o/r.md","prompt":"Review o/r#8 per ~/.mergeworthy/projects/o/r.md","role":"review","clientRequestId":f"ae-{time.time_ns()}-r1",**json.loads(sys.argv[3])}}))' "$1" "$T" "$2" \
    | timeout 10 python3 "$R/hooks/pre-agent-dedupe.py" 2>"$T/err"; echo $?; }
check "with no Effort line, any effort or none passes" "0 0" "$(aeff mcp__t3-code__delegate_task '{"target":{"options":{"effort":"high"}}}') $(aeff mcp__t3-code__delegate_task '{}')"
printf -- '- a convention\n## Who decides\n- maint merges: ~/.mergeworthy/projects/o/r.study.md\n## Agents\n- Every agent runs at medium.\n- Effort: medium\n' > "$HOME/.mergeworthy/projects/o/r.md"
check "BLOCK: a Codex delegate_task at high, naming the line; at medium (as options or a list of {id, value}) it passes" "2 1 0 0" "$(aeff mcp__t3-code__delegate_task '{"target":{"options":{"reasoningEffort":"high"}}}') $(grep -c 'Effort: medium.*not high' "$T/err") $(aeff mcp__t3-code__delegate_task '{"target":{"options":{"reasoningEffort":"medium"}}}') $(aeff mcp__t3-code__delegate_task '{"target":{"options":[{"id":"effort","value":"medium"}]}}')"
check "BLOCK: under T3 a review on codex at high, and a fallback on Claude at high; medium passes" "2 2 0" "$(T3CODE_THREAD_ID=th aeff mcp__t3-code__delegate_task '{"target":{"providerInstanceId":"codex","options":{"reasoningEffort":"high"}}}') $(T3CODE_THREAD_ID=th aeff mcp__t3-code__delegate_task '{"task":"Review o/r#8 per ~/.mergeworthy/projects/o/r.md\nFallback: codex failed","target":{"options":{"effort":"high"}}}') $(T3CODE_THREAD_ID=th aeff mcp__t3-code__delegate_task '{"target":{"providerInstanceId":"codex","options":{"reasoningEffort":"medium"}}}')"
check "BLOCK: a Claude delegate_task and an Agent at high, and a launch with no effort option" "2 2 2 1" "$(aeff mcp__t3-code__delegate_task '{"target":{"options":{"effort":"high"}}}') $(aeff Agent '{"effort":"high"}') $(aeff mcp__t3-code__delegate_task '{}') $(grep -c "harness's default" "$T/err")"
check "an Agent at medium passes" 0 "$(aeff Agent '{"effort":"medium"}')"
check "under T3 a review and research on antigravity at thought_level medium pass; BLOCK at high, naming its option" "0 0 2 1" "$(T3CODE_THREAD_ID=th aeff mcp__t3-code__delegate_task '{"target":{"providerInstanceId":"antigravity","options":[{"id":"thought_level","value":"medium"}]}}') $(T3CODE_THREAD_ID=th aeff mcp__t3-code__delegate_task '{"role":"research","target":{"providerInstanceId":"antigravity","options":[{"id":"thought_level","value":"medium"}]}}') $(T3CODE_THREAD_ID=th aeff mcp__t3-code__delegate_task '{"target":{"providerInstanceId":"antigravity","options":[{"id":"thought_level","value":"high"}]}}') $(grep -c 'thought_level. for Antigravity' "$T/err")"
printf -- '- a convention\n## Who decides\n- maint merges: ~/.mergeworthy/projects/o/r.study.md\n## Agents\nEffort: medium\n' > "$HOME/.mergeworthy/projects/o/r.md"
check "BLOCK: an unbulleted Effort line holds too: high or no option blocks, medium passes" "2 2 0" "$(aeff mcp__t3-code__delegate_task '{"target":{"options":{"reasoningEffort":"high"}}}') $(aeff mcp__t3-code__delegate_task '{}') $(aeff Agent '{"effort":"medium"}')"
check "BLOCK: a brief naming o/r but not its project file gets that refusal and the file's Effort refusal in one message" "2 1 1" "$(aeff mcp__t3-code__delegate_task '{"task":"Review o/r#8","prompt":"Review o/r#8"}') $(grep -c 'name each project file' "$T/err") $(grep -c 'Effort: medium' "$T/err")"
printf -- '- a convention\n## Who decides\n- maint merges: ~/.mergeworthy/projects/o/r.study.md\n' > "$HOME/.mergeworthy/projects/o/r.md"
# the main session reads the code itself before briefing an implementer: a Read of a file in a checkout of that repo, in its transcript
RD="$T/x-work/rd"; git init -q "$RD"; git -C "$RD" remote add origin git@github.com:o/r.git; mkdir -p "$RD/src"; echo 'export {}' > "$RD/src/a.ts"; git -C "$RD" add src/a.ts; echo report > "$RD/verify.md"
agt() { python3 -c 'import json,sys; print(json.dumps({"tool_name":"mcp__t3-code__delegate_task","cwd":sys.argv[1],"transcript_path":sys.argv[3],"tool_input":{"task":sys.argv[2],"title":sys.argv[2][:50],"role":"implementation"}}))' "$T" "$1$AFX" "$2" \
  | timeout 10 python3 "$R/hooks/pre-agent-dedupe.py" 2>"$T/err"; echo $?; }
now=$(date -u +%FT%T.000Z)
python3 -c 'import json,sys; print(json.dumps({"type":"assistant","timestamp":sys.argv[1],"message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"cat "+sys.argv[2]+"/verify.md; git -C "+sys.argv[2]+" status"}}]}}))' "$now" "$RD" > "$T/tr-noread.jsonl"
python3 -c 'import json,sys; print(json.dumps({"type":"assistant","timestamp":sys.argv[1],"message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"cd "+sys.argv[2]+" && sed -n 1,80p src/a.ts"}}]}}))' "$now" "$RD" > "$T/tr-sed.jsonl"
python3 -c 'import json,sys; print(json.dumps({"type":"assistant","timestamp":sys.argv[1],"message":{"content":[{"type":"tool_use","name":"Read","input":{"file_path":sys.argv[2]}}]}}))' "$now" "$RD/src/a.ts" > "$T/tr-read.jsonl"
B='Build o/r#9 by skills/code/SKILL.md per ~/.mergeworthy/projects/o/r.md'
check "BLOCK: an implementation brief whose session read only an agent's report in the checkout (in a work folder); a Read, or a cd + sed of a tracked source, passes" "2 1 0 0" "$(agt "$B" "$T/tr-noread.jsonl") $(grep -c 'read the code this change is about yourself' "$T/err") $(agt "$B" "$T/tr-read.jsonl") $(agt "$B" "$T/tr-sed.jsonl")"
python3 -c 'import json,sys; print(json.dumps({"type":"assistant","timestamp":sys.argv[1],"message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":sys.argv[2]}}]}}))' "$now" "D=$RD; cd \"\$D\" && sed -n 1,80p src/a.ts" > "$T/tr-var.jsonl"
python3 -c 'import json,sys; print(json.dumps({"type":"assistant","timestamp":sys.argv[1],"message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":sys.argv[2]}}]}}))' "$now" "D=$RD; git -C \"\$D\" show HEAD:src/a.ts" > "$T/tr-gshow.jsonl"
check "a read in a checkout named by a variable the command set (cd \"\$D\" && sed, git -C \"\$D\" show) passes too" "0 0" "$(agt "$B" "$T/tr-var.jsonl") $(agt "$B" "$T/tr-gshow.jsonl")"
# the check reads the transcript's end, not all of it: a 2 GB prefix before a call older than 3 hours, under a 400 MB memory cap
truncate -s 2G "$T/tr-big.jsonl"; printf '\n' >> "$T/tr-big.jsonl"
python3 -c 'import json,sys; print(json.dumps({"type":"assistant","timestamp":sys.argv[1],"message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"ls"}}]}}))' "$(date -u -d '-4 hours' +%FT%T.000Z)" >> "$T/tr-big.jsonl"
cat "$T/tr-read.jsonl" >> "$T/tr-big.jsonl"
check "a session transcript with a 2 GB start passes on its recent read under a 400 MB memory cap" 0 "$(ulimit -v 409600; agt "$B" "$T/tr-big.jsonl")"
rm "$T/tr-big.jsonl"
# #87: a walk up from '' (a brief's `//`) or from '//' (a `cat //`) ends at the root instead of looping until the hook's timeout
python3 -c 'import json,sys; [print(json.dumps({"type":"assistant","timestamp":sys.argv[1],"message":{"content":[{"type":"tool_use","name":n,"input":i}]}})) for n, i in (("Read",{"file_path":sys.argv[2]}),("Bash",{"command":"cat //"}))]' "$now" "$RD/src/a.ts" > "$T/tr-root.jsonl"
check "a brief with a // TODO line, a session that ran cat //, and both (#87), launched outside a checkout, pass in time" "0 0 0" \
  "$(cd "$T" && ag "$T" $'Review o/r#8 per ~/.mergeworthy/projects/o/r.md\n// TODO' review) $(cd "$T" && agt "$B" "$T/tr-root.jsonl") $(cd "$T" && agt "$B"$'\n// TODO' "$T/tr-root.jsonl")"
# pre-agent-dedupe: an implementer brief names the approach it builds, the newest record of a checkout it names; the PR's next build a newer one, or says unchanged
AB="$T/abr"; git init -q "$AB"; git -C "$AB" -c user.name=t -c user.email=t@t commit -q --allow-empty -m a; cp "$T/approach.md" "$T/ab1.md"; cp "$T/approach.md" "$T/ab2.md"; (cd "$AB" && bash "$R/bin/pr-steps" approach "$T/ab1.md" >/dev/null)
abrief() { # task: the launch, then its registration, as Claude Code runs the two hooks
  local j; j=$(python3 -c 'import json,sys,time; print(json.dumps({"tool_name":"Agent","cwd":sys.argv[1],"tool_input":{"prompt":sys.argv[2],"description":f"impl {time.time_ns()}"}}))' "$T" "$1")
  printf '%s' "$j" | python3 "$R/hooks/pre-agent-dedupe.py" 2>"$T/err" >/dev/null; local r=$?; [ $r = 0 ] && printf '%s' "$j" | python3 "$R/hooks/pre-agent-dedupe.py" register >/dev/null 2>&1; echo $r; }
check "BLOCK: an implementer brief with no Approach line, or one naming a file no checkout it names recorded last, naming why" "2 1 2 1" \
  "$(abrief "You implement the fix in $AB.") $(grep -c 'a line `Approach: <abs path of approach.md>`' "$T/err") $(abrief $'You implement the fix in '"$AB"$'.\nApproach: '"$T/approach.md") $(grep -c 'is not the newest `pr-steps approach` record' "$T/err")"
check "the newest record passes; the next build on the same record waits, unless it says why the approach is unchanged" "0 2 1 0" \
  "$(abrief $'You implement the fix in '"$AB"$'.\nApproach: '"$T/ab1.md") $(abrief $'You implement the review fix in '"$AB"$'.\nApproach: '"$T/ab1.md") $(grep -c 'last build was briefed on the approach recorded' "$T/err") $(abrief $'You implement the review fix in '"$AB"$'.\nApproach: '"$T/ab1.md (unchanged: a test the review asked for)")"
sleep 1; (cd "$AB" && bash "$R/bin/pr-steps" approach "$T/ab2.md" >/dev/null)
check "a changed approach recorded after the last build passes; the record it replaced no longer does" "0 2" "$(abrief $'You implement it as a virtual module in '"$AB"$'.\nApproach: '"$T/ab2.md") $(abrief $'You implement more in '"$AB"$'.\nApproach: '"$T/ab1.md (unchanged: same)")"
check "BLOCK: an Approach that isn't the newest record, naming each checkout's newest record; one naming no checkout with a record says so" "2 1 2 1" \
  "$(abrief $'You implement more in '"$AB"$'.\nApproach: '"$T/ab1.md") $(grep -c "newest: $AB: $T/ab2.md" "$T/err") $(abrief $'You implement more in /tmp/nowhere-x.\nApproach: '"$T/ab1.md") $(grep -c 'no checkout this brief names has a record' "$T/err")"
AO="$T/abo"; git init -q "$AO"; git -C "$AO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m a; cp "$T/approach.md" "$T/ab3.md"; (cd "$AO" && bash "$R/bin/pr-steps" approach "$T/ab3.md" >/dev/null)
check "any text after the Approach path: on an unbuilt record it passes; on a built one it is refused as already built, not as naming no approach; an unchanged reason inside the text counts" "0 2 1 0 0" \
  "$(abrief $'You implement the fix in '"$AO"$'.\nApproach: '"$T/ab3.md (amended: re-rated)") $(abrief $'You implement more in '"$AO"$'.\nApproach: '"$T/ab3.md (amended: re-rated)") $(grep -c 'last build was briefed on' "$T/err") $(grep -c 'a line `Approach:' "$T/err") $(abrief $'You implement the rest in '"$AO"$'.\nApproach: '"$T/ab3.md amended (unchanged: a review fix) today")"
# the brief a launch follows from the work folder is the one checked, in each launch form: delegate_task as an implementer or in another role, and Agent
AF="$HOME/.mergeworthy/work/apf"; mkdir -p "$AF"; printf 'You implement the fix in %s.\n' "$AB" > "$AF/brief.md"; printf 'You implement the fix in %s.\nApproach: %s (unchanged: a review fix)\n' "$AB" "$T/ab2.md" > "$AF/brief-ok.md"
flaunch() { # tool role brief: one launch that follows the brief file
  python3 -c 'import json,sys,time; t={"prompt":"Follow "+sys.argv[3]+" exactly.","description":f"impl {time.time_ns()}"} if sys.argv[1]=="Agent" else {"task":"Follow "+sys.argv[3]+" exactly.","title":f"impl {time.time_ns()}","role":sys.argv[2]}
print(json.dumps({"tool_name":sys.argv[1],"cwd":sys.argv[4],"tool_input":t}))' "$1" "$2" "$3" "$T" | python3 "$R/hooks/pre-agent-dedupe.py" 2>"$T/err" >/dev/null; echo $?; }
check "BLOCK: a followed brief file in the work folder with no Approach line, launched by delegate_task as an implementer, in another role, or by Agent; with it, each passes" "2 2 2 0 0 0" \
  "$(flaunch mcp__t3-code__delegate_task implementation "$AF/brief.md") $(flaunch mcp__t3-code__delegate_task review "$AF/brief.md") $(flaunch Agent '' "$AF/brief.md") $(flaunch mcp__t3-code__delegate_task implementation "$AF/brief-ok.md") $(flaunch mcp__t3-code__delegate_task review "$AF/brief-ok.md") $(flaunch Agent '' "$AF/brief-ok.md")"
# delegate/implementer.md's template, filled the way it says, passes the gate
AT="$T/atpl"; git init -q "$AT"; git -C "$AT" -c user.name=t -c user.email=t@t commit -q --allow-empty -m a; (cd "$AT" && bash "$R/bin/pr-steps" approach "$T/ab1.md" >/dev/null)
python3 - "$R/skills/delegate/implementer.md" "$T/ab1.md" "$AT" > "$AF/brief-tpl.md" <<'PY'
import re, sys
body = re.search(r'```\n(.*?)```', open(sys.argv[1]).read(), re.S)[1].replace('Approach: <abs path>', 'Approach: ' + sys.argv[2])
body = body.replace('<repo>', sys.argv[3])
while re.search(r'<[^<>\n]+>', body): body = re.sub(r'<[^<>\n]+>', 'it', body)
print(body)
PY
check "the implementer template filled as it says passes, by Agent" 0 "$(flaunch Agent '' "$AF/brief-tpl.md")"
printf 'You implement the fix in %s.\nApproach: `%s`\n' "$AT" "$T/ab1.md.bak" > "$AF/brief-bak.md"
check "a backticked backup path does not pass as the newest Approach record" 2 "$(flaunch Agent '' "$AF/brief-bak.md")"
check "the newest record passes when its Approach path is in backticks" 0 \
  "$(abrief $'You implement the fix in '"$AT"$'.\nApproach: `'"$T/ab1.md"'`')"
AN="$T/abr-nested"; git init -q "$AN"; git -C "$AN" -c user.name=t -c user.email=t@t commit -q --allow-empty -m a
mkdir -p "$T/notes.md"; cp "$T/ab1.md" "$T/notes.md/approach.md"
(cd "$AN" && bash "$R/bin/pr-steps" approach "$T/notes.md/approach.md" >/dev/null)
check "the newest record passes when its Approach path goes through a directory named notes.md" 0 \
  "$(abrief $'You implement the fix in '"$AN"$'.\nApproach: '"$T/notes.md/approach.md")"
AQ="$T/abr-apostrophe"; git init -q "$AQ"; git -C "$AQ" -c user.name=t -c user.email=t@t commit -q --allow-empty -m a
mkdir -p "$T/O'Brien"; cp "$T/ab1.md" "$T/O'Brien/approach.md"
(cd "$AQ" && bash "$R/bin/pr-steps" approach "$T/O'Brien/approach.md" >/dev/null)
check "the newest record passes when its bare Approach path contains an apostrophe" 0 \
  "$(abrief $'You implement the fix in '"$AQ"$'.\nApproach: '"$T/O'Brien/approach.md")"
# a brief file the launch says to do, in the work folder's briefs/, is the brief every rule reads: its Approach, project file and standard lines count
LB="$HOME/.mergeworthy/work/lb/briefs"; mkdir -p "$LB"
printf 'You implement the fix in %s.\nThe project file: ~/.mergeworthy/projects/o/r.md\nStandard: ~/.mergeworthy/current/skills/code/SKILL.md%s\n' "$T/oc" "$AFX" > "$LB/impl-race.md"
printf 'You implement the fix in %s.\nStandard: ~/.mergeworthy/current/skills/code/SKILL.md%s\n' "$T/oc" "$AFX" > "$LB/impl-noproject.md"
lb() { python3 -c 'import json,sys,time; print(json.dumps({"tool_name":"mcp__t3-code__delegate_task","cwd":sys.argv[2],"tool_input":{"task":"Read and do the brief at "+sys.argv[1]+".","title":f"lb {time.time_ns()}","role":"implementation"}}))' "$1" "$T" \
  | timeout 10 python3 "$R/hooks/pre-agent-dedupe.py" 2>"$T/err" >/dev/null; echo $?; }
check "a launch that says to do a work-folder brief gets no refusal for the lines the brief holds; BLOCK one whose brief lacks the project file, naming it" "0 2 1" \
  "$(lb "$LB/impl-race.md") $(lb "$LB/impl-noproject.md") $(grep -c "$HOME/.mergeworthy/projects/o/r.md" "$T/err")"
check "BLOCK: a drafter brief (it reads thread-context.md) without writing/SKILL.md; with it, it passes" "2 0" "$(ag "$T" 'Draft the reply from /w/drafts/x/thread-context.md' review) $(ag "$T" 'Write a reply draft by skills/writing/SKILL.md from /w/drafts/y/thread-context.md; list each claim with a scope word beside its source' review)"
agn() { # cwd task: a launch with no role
  python3 -c 'import json,sys,time; print(json.dumps({"tool_name":"mcp__t3-code__delegate_task","cwd":sys.argv[1],"session_id":"orch","tool_input":{"task":sys.argv[2],"title":sys.argv[2][:50],"clientRequestId":f"ag-{time.time_ns()}-r1"}}))' "$1" "$2$AFX" \
    | timeout 10 python3 "$R/hooks/pre-agent-dedupe.py" 2>"$T/err"; echo $?; }
check "BLOCK: a drafter brief (it writes its draft beside the thread record) without the template's scope-word check, naming the template; a review of a draft (CLEAN) needs none" "2 1 0" "$(agn "$T" 'Write a reply draft by skills/writing/SKILL.md from /w/drafts/z/thread-context.md to /w/drafts/z/r.md') $(grep -c 'delegate/drafter.md' "$T/err") $(ag "$T" 'Review /w/drafts/z/r.md against /w/drafts/z/thread-context.md by skills/writing/SKILL.md; final message CLEAN or findings' review)"
# delegate/drafter.md's template filled, with its standards line, and the same without its scope-word sentence
python3 - "$R/skills/delegate/drafter.md" "$T/dtpl" <<'PY'
import re, sys
body = re.search(r'```\n(.*?)```', open(sys.argv[1]).read(), re.S)[1].replace('<abs>', '/w')
while re.search(r'<[^<>\n]+>', body): body = re.sub(r'<[^<>\n]+>', 'it', body)
body += 'Standards: ~/.mergeworthy/current/skills/writing/SKILL.md\n'
open(sys.argv[2] + '-scope.md', 'w').write(body)
open(sys.argv[2] + '-noscope.md', 'w').write(re.sub(r' Then list there each claim with a scope word[^\n]*', '', body))
PY
WS='~/.mergeworthy/current/skills/writing/SKILL.md'
check "a design, review or research launch that reads the thread record passes without the scope-word check; BLOCK any other brief naming the record without it (a summary citing a draft, one writing under another thread's drafts/, a reply saved by a relative name), and drafter.md filled without its scope-word line; with it, it passes" "0 0 0 0 2 2 2 2 0" \
  "$(ag "$T" "Design question: read /w/x/thread-context.md and $WS, then rate two designs. Write the ranking to /w/x/design.md." design) $(ag "$T" "Review the fix against /w/x/thread-context.md by $WS; report the findings." review) $(ag "$T" "Collect what /w/x/thread-context.md decided, by $WS." research) $(ag "$T" 'Review the reply draft at /w/reply.md for jargon and accuracy. Return findings.' review) $(agn "$T" "Read $WS. Summarize the decisions in /w/drafts/issue/thread-context.md compared with /w/drafts/issue/answer.md; write the summary to /w/status.md.") $(agn "$T" "Read $WS. Summarize the decisions in /w/drafts/issue/thread-context.md; write the summary to /w/drafts/other/summary.md.") $(agn "$T" "Read /w/drafts/issue/thread-context.md. Draft a reply to the maintainer and save it as answer.md next to the thread record. Read $WS.") $(agn "$T" "$(cat "$T/dtpl-noscope.md")") $(agn "$T" "$(cat "$T/dtpl-scope.md")")"
# pre-agent-dedupe: a template's placeholder left in the brief, by the plugin's own skills/delegate templates
check "BLOCK: a brief with a template's placeholder unfilled, naming it and its template" "2 1" "$(ag "$T" $'Verify the slice.\n- try the edges: <the slice\'s risky edges>, each Recurring misses line' review) $(grep -c "<the slice's risky edges> (delegate/verifier.md)" "$T/err")"
check "BLOCK: a slot of a template's code block indented in a list item (delegate/SKILL.md's reviewer launch)" "2 1" "$(ag "$T" $'Review the diff.\n{"target": {"options": {"<its effort option>": "high"}}}' review) $(grep -c '<its effort option> (delegate/SKILL.md)' "$T/err")"
check "a filled brief passes with the paste-in rules (their <work folder>), an output form in backticks and a quoted HTML tag" 0 "$(ag "$T" "$(printf 'Verify the slice: try the edges: the abort path.\nFinal message: the gates as `<command> -> exit <code>`; check the <head> tags.\n'; cat "$R/skills/delegate/agent.md")" review)"
check "a brief quoting a line format in backticks that holds a template's slot passes (a format, not a slot)" 0 "$(ag "$T" 'Check each `PROMISED <thread>: <what> (<draft>)` line in proposals-open.md.' review)"
mkdir -p "$T/mem"; printf 'Next: the brief may say (git diff <base>...<head SHA>) in a quoted ruling.\n' > "$T/mem/memory.md"; printf 'Summarize %s into the digest.\n' "$T/mem/memory.md" > "$T/mem/memory-brief-1.md"
check "an input file the brief names (memory.md quoting <head SHA>) is not scanned for slots; the brief file still is" "0 2" "$(ag "$T" "Follow $T/mem/memory-brief-1.md" research) $(printf 'Sort it (git diff <base>...<head SHA>).\n' > "$T/mem/sort-brief.md"; ag "$T" "Follow $T/mem/sort-brief.md" review)"
CB="$HOME/.mergeworthy/work/rb"; mkdir -p "$CB"; printf 'Recorded output form: <head SHA>\n' | tee "$CB/memory.md" > "$CB/causes.md"; printf 'Sort it (git diff <base>...<head SHA>).\n' > "$CB/sort.md"
check "a file read for context in a sentence that also says do or follow is no brief; BLOCK a file the verb governs (do the brief at, follow ... exactly)" "0 0 0 2 2" \
  "$(ag "$T" "Read $CB/memory.md for context and do the review." review) $(ag "$T" "Read $CB/causes.md for context and do the review." review) $(ag "$T" "Read $CB/memory.md for context and follow the reviewer instructions." review) $(ag "$T" "Read and do the brief at $CB/sort.md." review) $(ag "$T" "Follow $CB/sort.md exactly." review)"
printf 'Context only.\n' > "$CB/plain.md"
check "a verb binds the first path after it, quoted ones too: BLOCK following a backticked file with a slot read beside a plain one; a slot only in the backticked file read for context passes" "2 0" \
  "$(ag "$T" "Follow \`$CB/sort.md\` and read \`$CB/plain.md\` for context." review) $(ag "$T" "Follow \`$CB/plain.md\` and read \`$CB/causes.md\` for context." review)"
check "a file the launch says not to follow is no brief: its slot doesn't refuse a launch that follows a clean one" 0 "$(ag "$T" "Do not follow $CB/sort.md. Follow $CB/plain.md exactly." review)"
# pre-agent-dedupe: a worktree a writer holds (another session's process with its cwd there, or a live writer job naming it)
child_log() { # file brief minutes-ago last-entry(text|tool): it started a minute before its last write
  python3 -c 'import json,sys,time; f,b,last,ago=sys.argv[1],sys.argv[2],sys.argv[3],int(sys.argv[4]); w=lambda o: open(f,"a").write(json.dumps(o)+"\n")
at=time.strftime("%Y-%m-%dT%H:%M:%S.000Z",time.gmtime(time.time()-60*(ago+1)))
w({"type":"queue-operation","operation":"enqueue","timestamp":at,"content":b})
w({"type":"user","timestamp":at,"promptSource":"sdk","message":{"role":"user","content":b}})
w({"type":"assistant","message":{"content":[{"type":"tool_use","id":"x","name":"Bash","input":{}}] if last=="tool" else [{"type":"text","text":"Report written."}]}})' "$1" "$2" "$4" "$3"
  touch -d "$3 minutes ago" "$1"; }
git -C "$T/gr" worktree add -q -b a "$T/aw"; AD="$HOME/.claude/projects/-aw"; AS="$AD/sess/subagents"; mkdir -p "$AD" "$AS" "$T/aw/src"
alive() { # task [transcript_path] [role] [session]
  python3 -c 'import json,sys; print(json.dumps({"tool_name":"mcp__t3-code__delegate_task","cwd":sys.argv[1],"transcript_path":sys.argv[3],"session_id":sys.argv[5] or None,"tool_input":{"task":sys.argv[2],"title":sys.argv[2][:50],**({"role":sys.argv[4]} if sys.argv[4] else {})}}))' "$OC" "$1" "${2:-}" "${3:-}" "${4:-}" \
    | python3 "$R/hooks/pre-agent-dedupe.py" 2>"$T/err"; echo $?; }
wjob() { # transcript task role minutes-ago: a job the hook registered an hour ago, with its agent's transcript; `agent-job done <task>` releases it
  python3 -c 'import json,sys; print(json.dumps({"tool_name":"mcp__t3-code__delegate_task","session_id":"wt","transcript_path":sys.argv[1],"tool_input":{"task":sys.argv[2],"title":sys.argv[2],**({"role":sys.argv[3]} if sys.argv[3] else {})}}))' "$T/wt-launcher.jsonl" "$2" "$3" | python3 "$R/hooks/pre-agent-dedupe.py" register
  rm -f "$1"; child_log "$1" "$2" "$4" text
  python3 -c 'import glob,json,os,sys,time; [json.dump({**json.load(open(f)), "started": time.time() - 3600, "launched": time.time() - 3600}, open(f + ".n", "w")) or os.replace(f + ".n", f) for f in glob.glob(os.path.expanduser("~/.claude/agent-jobs/*")) if json.load(open(f))["key"] == sys.argv[1]]' "$2"; }
(cd "$T/aw/src" && CLAUDE_CODE_SESSION_ID=mine exec sleep 600) & APID=$!; sleep 0.2
check "BLOCK: a process works in the worktree, naming its PID" "2 1" "$(alive "Run e2e in $T/aw/src") $(grep -c "$APID (sleep)" "$T/err")"
check "a process in the worktree carrying the launcher's session id passes; one with another session's blocks, naming its PID" "0 2 1" "$(alive "Run e2e two in $T/aw/src" '' '' mine) $(alive "Run e2e three in $T/aw/src" '' '' other) $(grep -c "$APID (sleep)" "$T/err")"
CUR=$(readlink "$HOME/.mergeworthy/current"); ln -sfn "$T/aw" "$HOME/.mergeworthy/current"; mkdir -p "$HOME/.mergeworthy/work"; ln -sfn "$T/aw" "$HOME/.mergeworthy/work/aw"
check "an installed skill or the installed folder is no worktree a brief names, though ~/.mergeworthy/current links to the busy one; a task's folder under ~/.mergeworthy/work is" "0 0 2" "$(alive 'Follow ~/.mergeworthy/current/skills/review/SKILL.md') $(alive 'Read the skills in ~/.mergeworthy/current.') $(alive 'Run e2e in ~/.mergeworthy/work/aw/src')"
rm "$HOME/.mergeworthy/work/aw"; ln -sfn "$CUR" "$HOME/.mergeworthy/current"
kill $APID; wait $APID 2>/dev/null
echo "{\"cwd\":\"$T/aw\"}" > "$AD/main-session.jsonl"
check "a main session's transcript naming the worktree (the steward's, say) doesn't make it busy" 0 "$(alive "Run e2e in $T/aw")"
rm -f "$AD/main-session.jsonl"; echo "{\"cwd\":\"$T/aw\"}" > "$AS/agent.jsonl"
check "a fresh agent transcript that only mentions the worktree, with no writer job naming it, passes" 0 "$(alive "Run e2e in $T/aw")"
wjob "$AS/agent.jsonl" "Implement the fix in $T/aw" '' 0
check "BLOCK: a live writer job names the worktree, naming its transcript" "2 1" "$(alive "Run e2e in $T/aw") $(grep -c "$AS/agent.jsonl" "$T/err")"
check "a review or research launch into a worktree a live writer job holds passes" "0 0" "$(alive "Review the fix in $T/aw" '' review) $(alive $'Topic: zzfix\nRead the fix in '"$T/aw" '' research)"
python3 -c 'import glob,json,os; [json.dump({k: v for k, v in json.load(open(f)).items() if k not in ("role", "worktrees")}, open(f + ".n", "w")) or os.replace(f + ".n", f) for f in glob.glob(os.path.expanduser("~/.claude/agent-jobs/*")) if "Implement the fix" in open(f).read()]'
check "BLOCK: a job registered before jobs recorded their worktrees holds what its brief names" 2 "$(alive "Run e2e in $T/aw")"
echo "Prototype report: worktree $T/aw, branch a." > "$T/aw-report.md"; printf 'Goal: e2e green.\nWork in %s.\n' "$T/aw" | tee "$T/aw-job.md" > "$T/aw-brief.md"
check "a reference file the brief names whose text names the busy worktree passes; the brief file it says to follow, or named as a brief, blocks" "0 2 2" "$(alive "Summarize the prototype. Context: $T/aw-report.md (read first)") $(alive "Follow $T/aw-job.md exactly") $(alive "Topic: e2e. Its file: $T/aw-brief.md")"
check "the orchestrator's own transcript naming the worktree doesn't count" 0 "$(alive "Run e2e in $T/aw once more" "$AS/agent.jsonl")"
echo "{\"cwd\":\"$T/aw-r\"}" > "$AS/sibling.jsonl"; touch -d '10 minutes ago' "$AS/agent.jsonl"
check "a transcript naming a longer sibling path ($T/aw-r) doesn't make the worktree busy" 0 "$(alive "Run e2e in $T/aw yet again")"
rm -f "$AS/sibling.jsonl"; touch "$AS/agent.jsonl"
touch -d '10 minutes ago' "$AS/agent.jsonl"
check "a worktree with no process and only an old transcript passes" 0 "$(alive "Run e2e in $T/aw again")"
mkdir -p "$HOME/.t3/userdata"; python3 - "$HOME/.t3/userdata/statev2.sqlite" <<'EOF2'
import sqlite3, sys
c = sqlite3.connect(sys.argv[1])
c.execute('create table orchestration_v2_projection_provider_threads (provider_thread_id text, thread_id text, payload_json text)')
c.execute('create table orchestration_v2_projection_subagents (subagent_id text, thread_id text, child_thread_id text, status text)')
c.execute('create table orchestration_v2_projection_runs (run_id text, thread_id text, status text)')
c.execute("""insert into orchestration_v2_projection_provider_threads values ('p1', 'review-1', '{"nativeThreadRef":{"driver":"claudeAgent","nativeId":"t3review"}}')""")
c.execute("insert into orchestration_v2_projection_subagents values ('s1', 'main-thread', 'review-1', 'completed')")
c.execute("insert into orchestration_v2_projection_runs values ('r1', 'review-1', 'completed')"); c.commit()
EOF2
echo "{\"cwd\":\"$T/aw\"}" > "$AD/t3review.jsonl"
check "a fresh transcript of a T3 task that completed, with no run pending, doesn't make the worktree busy" 0 "$(alive "Review round 2 in $T/aw")"
python3 -c 'import sqlite3,sys; c=sqlite3.connect(sys.argv[1]); c.execute("insert into orchestration_v2_projection_runs values (?, ?, ?)", ("r2", "review-1", "queued")); c.commit()' "$HOME/.t3/userdata/statev2.sqlite"
python3 "$R/bin/agent-job" done "Implement the fix in $T/aw" >/dev/null; wjob "$AD/t3review.jsonl" "Implement the review in $T/aw" '' 5
check "BLOCK: the same task woken again (a run queued)" 2 "$(alive "Review round 3 in $T/aw")"
rm -f "$AD/t3review.jsonl" "$HOME/.t3/userdata/statev2.sqlite"
python3 "$R/bin/agent-job" done "Implement the review in $T/aw" >/dev/null
wjob "$AS/reader.jsonl" "Review the fix again in $T/aw" review 0
check "a writer launch into a worktree whose only live job is a reviewer passes" 0 "$(alive "Run e2e with a reviewer in $T/aw")"
python3 "$R/bin/agent-job" done "Review the fix again in $T/aw" >/dev/null
mkdir -p "$HOME/.mergeworthy/work/wb"; printf 'Work in %s.\n' "$T/aw" > "$HOME/.mergeworthy/work/wb/job-brief.md"
wjob "$AS/wb.jsonl" "Follow $HOME/.mergeworthy/work/wb/job-brief.md exactly" '' 0
check "BLOCK: a live writer job sent by a brief file in the work folder holds the worktree that file names" 2 "$(alive "Run e2e beside a work brief in $T/aw")"
python3 "$R/bin/agent-job" done "Follow $HOME/.mergeworthy/work/wb/job-brief.md exactly" >/dev/null
# writer calls still outstanding (launched, not registered) hold a worktree: two launches in one message, or a foreground Agent
PW="$T/pw-launcher.jsonl"; : > "$PW"
pw() { # tool_use_id task [role] [agent's transcript: the launch comes from that subagent]
  python3 -c 'import json,sys; u,t,r,a,c,l=sys.argv[1:]; print(json.dumps({"tool_name":"mcp__t3-code__delegate_task","cwd":c,"tool_use_id":u,"transcript_path":l,"session_id":"pw",**({"agent_id":"pw","agent_transcript_path":a} if a else {}),"tool_input":{"task":t,"title":t,**({"role":r} if r else {})}}))' "$1" "$2" "${3:-}" "${4:-}" "$OC" "$PW" \
    | python3 "$R/hooks/pre-agent-dedupe.py" 2>"$T/err"; echo $?; }
pw_back() { python3 -c 'import glob,json,os,sys,time; [json.dump({**r, "launched": time.time() - int(sys.argv[2])}, open(f, "w")) for f in glob.glob(os.path.expanduser("~/.claude/agent-jobs-launch/*")) for r in [json.load(open(f))] if r["task"] == sys.argv[1]]' "$1" "$2"; }  # task seconds: launched that long ago
check "BLOCK: a second writer call into a worktree naming the outstanding one; a reviewer passes; the same call again gets the job's refusal" "0 2 1 0 2 1" \
  "$(pw a "Implement alpha in $T/aw") $(pw b "Implement beta in $T/aw") $(grep -c 'Implement alpha' "$T/err") $(pw c "Review alpha in $T/aw" review) $(pw a "Implement alpha in $T/aw") $(grep -c 'already launched' "$T/err")"
pw_back "Implement alpha in $T/aw" 3600
check "an outstanding call whose agent never started stops holding (a crash mid-call)" 0 "$(pw g "Implement gamma in $T/aw")"
pw_back "Implement gamma in $T/aw" 600; child_log "$AS/pw-agent.jsonl" "Implement gamma in $T/aw" 0 text
check "an outstanding call's own agent launching into its worktree passes; another launcher is refused while that agent runs" "0 2" "$(pw d "Implement delta in $T/aw" '' "$AS/pw-agent.jsonl") $(pw e "Implement epsilon in $T/aw")"
python3 -c 'import json,sys; print(json.dumps({"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":i} for i in sys.argv[1:]]}}))' g d >> "$PW"
check "a call that returned no longer holds" 0 "$(pw z "Implement zeta in $T/aw")"
rm -f $(grep -l pw-launcher "$HOME"/.claude/agent-jobs-launch/*)
# a stopped Claude subagent frees its worktree at once, by its launcher's transcript: the lines Claude Code writes (a real kill's, its ids aside)
KN="$AS/agent-a7ef.jsonl"; wjob "$KN" "Implement more in $T/aw" '' 0
kill_line() { # form task-id [status]: what reaches the launcher when an agent is stopped, after its prompt and before the line stopping writes in its transcript
  python3 -c 'import json,sys,time; form,i,st=sys.argv[1:]; at=time.strftime("%Y-%m-%dT%H:%M:%S.000Z",time.gmtime(time.time()-30))
n=f"<task-notification>\n<task-id>{i}</task-id>\n<tool-use-id>toolu_1</tool-use-id>\n<output-file>/tmp/{i}.output</output-file>\n<status>{st}</status>\n<summary>Agent \"x\" was stopped by Claude</summary>\n</task-notification>"
print(json.dumps({"queue":{"type":"queue-operation","operation":"enqueue","timestamp":at,"content":n},"attachment":{"type":"attachment","timestamp":at,"attachment":{"type":"queued_command","prompt":n}},"user":{"type":"user","timestamp":at,"message":{"role":"user","content":n}},
"stop":{"type":"user","timestamp":at,"message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"t1","content":"stopped"}]},"toolUseResult":{"message":f"Successfully stopped task: {i} (x)","task_id":i,"task_type":"local_agent","command":"x"}}}[form]))' "$1" "$2" "${3:-killed}" > "$T/wt-launcher.jsonl"; }
python3 -c 'import json,sys,time; print(json.dumps({"type":"user","timestamp":time.strftime("%Y-%m-%dT%H:%M:%S.000Z",time.gmtime(time.time()-10)),"isSidechain":True,"message":{"role":"user","content":[{"type":"text","text":"[Request interrupted by user]"}]}}))' >> "$KN"; touch "$KN"
: > "$T/wt-launcher.jsonl"; K0=$(alive "Run e2e after a kill in $T/aw")
kill_line queue b0th; K1=$(alive "Run e2e after a kill in $T/aw")
kill_line queue a7ef completed; K2=$(alive "Run e2e after a kill in $T/aw")
for form in queue attachment user stop; do kill_line $form a7ef; KF="${KF:-} $(alive "Run e2e after a $form in $T/aw")"; done
check "BLOCK: a live subagent writer, another agent's kill, or its notice of another status; its killed notice (queued, attached or a prompt) or TaskStop's result frees the worktree at once" "2 2 2 0 0 0 0" "$K0 $K1 $K2$KF"
python3 -c 'import json,sys,time; print(json.dumps({"type":"user","timestamp":time.strftime("%Y-%m-%dT%H:%M:%S.000Z",time.gmtime()),"isSidechain":True,"isMeta":True,"message":{"role":"user","content":[{"type":"text","text":"Continue the work."}]}}))' >> "$KN"; touch "$KN"
check "BLOCK: a stopped subagent a message resumed" 2 "$(alive "Run e2e after a resume in $T/aw")"
python3 "$R/bin/agent-job" done "Implement more in $T/aw" >/dev/null
# a finished agent is reported: the watcher's AGENT DONE once per finish, and stop-lint while its job is open
JD="$HOME/.claude/projects/-jobs"; WJ="$T/wj"; mkdir -p "$JD" "$WJ"; echo orch > "$WJ/session"
reg() { python3 -c 'import json,sys; print(json.dumps({"tool_name":"mcp__t3-code__delegate_task","session_id":"orch","transcript_path":sys.argv[2],"tool_input":{"task":sys.argv[1],"title":sys.argv[1][:40]}}))' "$1" "$T/tr.jsonl" \
  | python3 "$R/hooks/pre-agent-dedupe.py" register; }
done_events() { GH_WATCH_ME=me python3 - "$R/watcher/gh-watch.py" "$WJ" <<'EOF2'
import importlib.util, sys
spec = importlib.util.spec_from_file_location('ghw', sys.argv[1]); m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
m.HERE = sys.argv[2]; m.agent_jobs_pass()
EOF2
}
reg "Execute $T/jobs/quiet-ticket.md exactly"; child_log "$JD/quiet.jsonl" "Execute $T/jobs/quiet-ticket.md exactly" 5 text
reg "Execute $T/jobs/busy-ticket.md exactly"; child_log "$JD/busy.jsonl" "Execute $T/jobs/busy-ticket.md exactly" 0 text
reg "Execute $T/jobs/tool-ticket.md exactly"; child_log "$JD/tool.jsonl" "Execute $T/jobs/tool-ticket.md exactly" 5 tool
codex_log() { # file brief minutes-ago last-event: a T3 Code Codex agent's transcript, started a minute before its last write
  mkdir -p "$HOME/.codex/sessions/2026/10/14"; python3 -c 'import json,sys,time; f,b,last,ago=sys.argv[1],sys.argv[2],sys.argv[3],int(sys.argv[4]); w=lambda o: open(f,"a").write(json.dumps(o)+"\n")
at=time.strftime("%Y-%m-%dT%H:%M:%S.000Z",time.gmtime(time.time()-60*(ago+1)))
w({"timestamp":at,"type":"session_meta","payload":{"timestamp":at,"originator":"T3 Code"}})
w({"type":"response_item","payload":{"type":"message","role":"user","content":[{"type":"input_text","text":"# AGENTS.md instructions"}]}})
w({"type":"response_item","payload":{"type":"message","role":"user","content":[{"type":"input_text","text":b}]}})
w({"type":"event_msg","payload":{"type":last}})' "$HOME/.codex/sessions/2026/10/14/$1" "$2" "$4" "$3"
  touch -d "$3 minutes ago" "$HOME/.codex/sessions/2026/10/14/$1"; }
reg "Execute $T/jobs/codex-done.md exactly"; codex_log rollout-done.jsonl "Execute $T/jobs/codex-done.md exactly" 5 task_complete
reg "Execute $T/jobs/codex-run.md exactly"; codex_log rollout-run.jsonl "Execute $T/jobs/codex-run.md exactly" 5 agent_message
python3 -c 'import glob,json,os,time; [json.dump({**json.load(open(f)), "started": time.time() - 3600, "launched": time.time() - 3600}, open(f + ".n", "w")) or os.replace(f + ".n", f) for f in glob.glob(os.path.expanduser("~/.claude/agent-jobs/*")) if "jobs/" in open(f).read()]'  # launched an hour ago
done_events > "$T/ev1"; done_events > "$T/ev2"
check "AGENT DONE for a Codex agent once its task completes, not while it runs" "1 0" "$(grep -c "AGENT DONE $T/jobs/codex-done.md" "$T/ev1") $(grep -c codex-run "$T/ev1")"
python3 "$R/bin/agent-job" done "$T/jobs/codex-done.md" >/dev/null; python3 "$R/bin/agent-job" done "$T/jobs/codex-run.md" >/dev/null
check "AGENT DONE for the quiet agent's job, once; not for an active one or one in a running tool call" "1 0 0 0" "$(grep -c "^### AGENT DONE $T/jobs/quiet-ticket.md Execute [^:]*: read its result (task_status / its report), then agent-job done '$T/jobs/quiet-ticket.md Execute [^']*'$" "$T/ev1") $(cat "$T/ev2" | wc -l) $(grep -c busy-ticket "$T/ev1") $(grep -c tool-ticket "$T/ev1")"
sj() { python3 -c 'import json,sys; print(json.dumps({"transcript_path":sys.argv[1],"cwd":sys.argv[2],"session_id":sys.argv[3]}))' "$T/tr.jsonl" "$T" "$1" \
  | MERGEWORTHY_STOP_CHECKIN=off python3 "$R/hooks/stop-lint.py" 2>"$T/err"; echo $?; }
tr_file 'Done.'
check "BLOCK: stop-lint while the launching session's finished job is open, naming it; another session passes" "2 1 0" "$(sj orch) $(grep -c "quiet-ticket.md" "$T/err") $(sj other)"
touch -d '30 minutes ago' "$JD/tool.jsonl"; python3 "$R/bin/agent-job" done "$T/jobs/quiet-ticket.md" >/dev/null
check "a released job is never reported again; a tool call quiet past ten minutes counts as finished" "0 1" "$(done_events > "$T/ev3"; grep -c quiet-ticket "$T/ev3") $(grep -c tool-ticket "$T/ev3")"
python3 "$R/bin/agent-job" done "$T/jobs/tool-ticket.md" >/dev/null; python3 "$R/bin/agent-job" done "$T/jobs/busy-ticket.md" >/dev/null
# an agent waiting for an agent it launched itself (a T3 child and its reviewer) hasn't finished until that one has
reg "Execute $T/jobs/parent-ticket.md exactly"; child_log "$JD/parent.jsonl" "Execute $T/jobs/parent-ticket.md exactly" 5 text
python3 -c 'import json,sys; print(json.dumps({"tool_name":"mcp__t3-code__delegate_task","session_id":"parent","transcript_path":sys.argv[2],"tool_input":{"task":sys.argv[1],"title":"grandchild"}}))' "Execute $T/jobs/grand-ticket.md exactly" "$JD/parent.jsonl" | python3 "$R/hooks/pre-agent-dedupe.py" register
child_log "$JD/grand.jsonl" "Execute $T/jobs/grand-ticket.md exactly" 0 text
python3 -c 'import glob,json,os,time; [json.dump({**json.load(open(f)), "started": time.time() - 3600, "launched": time.time() - 3600}, open(f + ".n", "w")) or os.replace(f + ".n", f) for f in glob.glob(os.path.expanduser("~/.claude/agent-jobs/*")) if "-ticket.md" in open(f).read()]'
done_events > "$T/ev4"; touch -d '5 minutes ago' "$JD/grand.jsonl"; done_events > "$T/ev5"
check "a quiet agent whose own agent still runs is not done; it is once that one is" "0 1" "$(grep -c "AGENT DONE $T/jobs/parent-ticket.md" "$T/ev4") $(grep -c "AGENT DONE $T/jobs/parent-ticket.md" "$T/ev5")"
python3 "$R/bin/agent-job" done "$T/jobs/parent-ticket.md" >/dev/null; python3 "$R/bin/agent-job" done "$T/jobs/grand-ticket.md" >/dev/null
# a quiet agent whose T3 thread still has a run going (a turn waiting on a background command) hasn't finished either
mkdir -p "$HOME/.t3/userdata"; python3 - "$HOME/.t3/userdata/statev2.sqlite" <<'EOF2'
import sqlite3, sys
c = sqlite3.connect(sys.argv[1])
c.execute('create table orchestration_v2_projection_provider_threads (provider_thread_id text, thread_id text, payload_json text)')
c.execute('create table orchestration_v2_projection_subagents (subagent_id text, thread_id text, child_thread_id text, status text)')
c.execute('create table orchestration_v2_projection_runs (run_id text, thread_id text, status text)')
c.execute("""insert into orchestration_v2_projection_provider_threads values ('p1', 'busy-1', '{"nativeThreadRef":{"driver":"claudeAgent","nativeId":"t3busy"}}')""")
c.execute("insert into orchestration_v2_projection_runs values ('r1', 'busy-1', 'waiting')"); c.commit()  # waiting on an approval: as active as running
EOF2
reg "Execute $T/jobs/t3busy-ticket.md exactly"; child_log "$JD/t3busy.jsonl" "Execute $T/jobs/t3busy-ticket.md exactly" 5 text
python3 -c 'import glob,json,os,time; [json.dump({**json.load(open(f)), "started": time.time() - 3600, "launched": time.time() - 3600}, open(f + ".n", "w")) or os.replace(f + ".n", f) for f in glob.glob(os.path.expanduser("~/.claude/agent-jobs/*")) if "t3busy-ticket" in open(f).read()]'
t3db() { python3 -c 'import sqlite3,sys; c=sqlite3.connect(sys.argv[1]); c.execute(sys.argv[2]); c.commit()' "$HOME/.t3/userdata/statev2.sqlite" "$1"; }
done_events > "$T/ev6"; t3db "update orchestration_v2_projection_runs set status = 'completed'"
t3db "insert into orchestration_v2_projection_subagents values ('s9', 'busy-1', 'child-9', 'pending')"; done_events > "$T/ev7"
t3db "update orchestration_v2_projection_subagents set status = 'completed' where subagent_id = 's9'"
t3db "insert into orchestration_v2_projection_subagents values ('s0', 'orch-1', 'busy-1', 'running')"; done_events > "$T/ev8"  # its own task: its turn ended, its background command runs
t3db "update orchestration_v2_projection_subagents set status = 'completed' where subagent_id = 's0'"
t3db "update orchestration_v2_projection_provider_threads set payload_json = json_set(payload_json, '$.pendingBackgroundTasks', json('[{\"taskId\":\"b1\",\"kind\":\"command\"}]'))"; done_events > "$T/ev8b"  # its task completed, its background all.sh runs: T3's waiting_for_children
t3db "update orchestration_v2_projection_provider_threads set payload_json = json_set(payload_json, '$.pendingBackgroundTasks', json('[]'))"; done_events > "$T/ev9"
check "a quiet agent whose T3 run is still active (waiting), whose delegated task is (pending), whose own task is (running), or whose background command runs, is not done; it is once all ended" "0 0 0 0 1" "$(grep -c "AGENT DONE $T/jobs/t3busy-ticket.md" "$T/ev6") $(grep -c "AGENT DONE $T/jobs/t3busy-ticket.md" "$T/ev7") $(grep -c "AGENT DONE $T/jobs/t3busy-ticket.md" "$T/ev8") $(grep -c "AGENT DONE $T/jobs/t3busy-ticket.md" "$T/ev8b") $(grep -c "AGENT DONE $T/jobs/t3busy-ticket.md" "$T/ev9")"
# the watcher asks T3's state on every tick for days: each lookup closes its connection, not the cycle collector
check "T3 state lookups leave no connection open" 0 "$(python3 -c '
import gc, os, sys; sys.path.insert(0, sys.argv[1]); import steward; gc.disable()
for _ in range(40): steward.busy("t3busy"); steward.threads("t3busy"); steward.busy("nobody")
def name(f):
    try: return os.readlink("/proc/self/fd/" + f)
    except OSError: return ""
print(sum("statev2" in name(f) for f in os.listdir("/proc/self/fd")))' "$R/hooks")"
t3db "insert into orchestration_v2_projection_runs values ('r3', 'busy-1', 'running')"  # woken again: its next turn runs
check "BLOCK: agent-job done while the ticket's agent is still at work keeps the job, pointing at AGENT DONE" "1 1 1" \
  "$(python3 "$R/bin/agent-job" done "$T/jobs/t3busy-ticket.md" >/dev/null 2>"$T/aj.err"; echo $?) $(grep -c 'AGENT DONE. wakes this session' "$T/aj.err") $(python3 "$R/bin/agent-job" list | grep -c t3busy-ticket)"
t3db "update orchestration_v2_projection_runs set status = 'completed' where run_id = 'r3'"
check "agent-job done releases it once the agent has ended" "0 0" "$(python3 "$R/bin/agent-job" done "$T/jobs/t3busy-ticket.md" >/dev/null; echo $?) $(python3 "$R/bin/agent-job" list | grep -c t3busy-ticket)"
# a finish whose notice reached the launcher after the agent's last entry gets no AGENT DONE: T3's for a task of the agent's thread,
# or Claude Code's for its subagent, though a session's untimed closing line came after it; one whose agent wrote after the notice
# (a revived run) still gets one
note() { # text minutes-ago user|attachment|result: what reached the launcher, as a prompt, mid-turn or as a tool's result
  python3 -c 'import json,sys,time; t,ago,kind=sys.argv[1],float(sys.argv[2]),sys.argv[3]; at=time.strftime("%Y-%m-%dT%H:%M:%S.000Z",time.gmtime(time.time()-60*ago))
print(json.dumps({"type":"user","timestamp":at,"message":{"role":"user","content":t}} if kind=="user" else {"type":"user","timestamp":at,"toolUseResult":t,"message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"tu1","content":t}]}} if kind=="result" else {"type":"attachment","timestamp":at,"attachment":{"type":"queued_command","prompt":t}}))' "$@" >> "$T/tr.jsonl"; }
t3db "insert into orchestration_v2_projection_provider_threads values ('p2', 'note-1', '{\"nativeThreadRef\":{\"nativeId\":\"t3note\"}}'), ('p3', 'rev-1', '{\"nativeThreadRef\":{\"nativeId\":\"t3rev\"}}'), ('p6', 'two-1', '{\"nativeThreadRef\":{\"nativeId\":\"t3two\"}}')"
t3db "insert into orchestration_v2_projection_subagents values ('node:delegated-task:note', 'orch-1', 'note-1', 'completed'), ('node:delegated-task:rev', 'orch-1', 'rev-1', 'completed'), ('node:delegated-task:two', 'orch-1', 'two-1', 'completed')"
mkdir -p "$JD/orch/subagents"
for jn in t3note t3rev t3two sub fg; do reg "Execute $T/jobs/$jn-ticket.md exactly"; done
child_log "$JD/t3note.jsonl" "Execute $T/jobs/t3note-ticket.md exactly" 5 text; echo '{"type":"cost-state"}' >> "$JD/t3note.jsonl"; touch -d '210 seconds ago' "$JD/t3note.jsonl"  # a closing line, after the notice
child_log "$JD/orch/subagents/agent-a5ub.jsonl" "Execute $T/jobs/sub-ticket.md exactly" 5 text; child_log "$JD/orch/subagents/agent-f6g.jsonl" "Execute $T/jobs/fg-ticket.md exactly" 5 text
child_log "$JD/t3rev.jsonl" "Execute $T/jobs/t3rev-ticket.md exactly" 5 text; note 'Delegated task node:delegated-task:rev (rev) [interrupted]: Stopped.' 5.5 user
python3 -c 'import json,sys,time; print(json.dumps({"type":"assistant","timestamp":time.strftime("%Y-%m-%dT%H:%M:%S.000Z",time.gmtime(time.time()-300)),"message":{"content":[{"type":"text","text":"Report written."}]}}))' >> "$JD/t3rev.jsonl"
touch -d '5 minutes ago' "$JD/t3rev.jsonl"
child_log "$JD/t3two.jsonl" "Execute $T/jobs/t3two-ticket.md exactly" 5 text; touch -d '5 minutes ago' "$JD/t3two.jsonl"
note $'Delegated task node:delegated-task:other (other) [completed]:\nDone.\n\nDelegated task node:delegated-task:two (two) in child thread two-1 [completed]:\nReport written.' 4 user
note 'Delegated task node:delegated-task:note (note) in child thread thread:delegated-task:note [completed]: Report written.' 4 user
note "$(printf '<task-notification>\n<task-id>a5ub</task-id>\n<status>completed</status>\n<summary>Agent "sub" finished</summary>')" 4 attachment
python3 -c 'import json,time; print(json.dumps({"type":"user","timestamp":time.strftime("%Y-%m-%dT%H:%M:%S.000Z",time.gmtime(time.time()-240)),"message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"fg1","content":"Report written."}]},"toolUseResult":{"status":"completed","agentId":"f6g"}}))' >> "$T/tr.jsonl"  # a foreground Agent's result
python3 -c 'import glob,json,os,re,time; [json.dump({**json.load(open(f)), "started": time.time() - 3600, "launched": time.time() - 3600}, open(f + ".n", "w")) or os.replace(f + ".n", f) for f in glob.glob(os.path.expanduser("~/.claude/agent-jobs/*")) if re.search("(t3note|t3rev|t3two|sub|fg)-ticket", open(f).read())]'
done_events > "$T/ev12"
check "no AGENT DONE for a finish T3's notice (t3note; t3two, the second task of its message), Claude Code's (sub) or a foreground Agent's result (fg) told the launcher of; one for a run that wrote after its notice (t3rev)" "0 0 0 0 1" \
  "$(grep -c "AGENT DONE $T/jobs/t3note-ticket.md" "$T/ev12") $(grep -c "AGENT DONE $T/jobs/t3two-ticket.md" "$T/ev12") $(grep -c "AGENT DONE $T/jobs/sub-ticket.md" "$T/ev12") $(grep -c "AGENT DONE $T/jobs/fg-ticket.md" "$T/ev12") $(grep -c "AGENT DONE $T/jobs/t3rev-ticket.md" "$T/ev12")"
for jn in t3note t3rev t3two sub fg; do python3 "$R/bin/agent-job" done "$T/jobs/$jn-ticket.md" >/dev/null; done
# a job whose end T3 told its launcher of counts as finished at once, for the twin check and the limit, though its transcript changed
# seconds ago; one whose agent wrote after the notice (revived) still counts
t3db "insert into orchestration_v2_projection_provider_threads values ('p4', 'tw1-1', '{\"nativeThreadRef\":{\"nativeId\":\"t3tw1\"}}'), ('p5', 'tw4-1', '{\"nativeThreadRef\":{\"nativeId\":\"t3tw4\"}}')"
t3db "insert into orchestration_v2_projection_subagents values ('node:delegated-task:tw1', 'orch-1', 'tw1-1', 'completed'), ('node:delegated-task:tw4', 'orch-1', 'tw4-1', 'completed')"
twj() { reg "Execute $T/jobs/$1-ticket.md exactly"; child_log "$JD/$2.jsonl" "Execute $T/jobs/$1-ticket.md exactly" 0 text
  python3 -c 'import glob,json,os,sys,time; [json.dump({**json.load(open(f)), "session": "twn", "started": time.time() - 3600, "launched": time.time() - 3600}, open(f + ".n", "w")) or os.replace(f + ".n", f) for f in glob.glob(os.path.expanduser("~/.claude/agent-jobs/*")) if sys.argv[1] + "-ticket" in open(f).read()]' "$1"; }
twj tw1 t3tw1; twj tw2 tw2; twj tw3 tw3
check "BLOCK: a launch whose task contains an open job's task, the job's agent written to a minute ago and no notice" 2 "$(alive "Execute $T/jobs/tw1-ticket.md exactly, as a fallback")"
note '{"taskId":"node:delegated-task:tw1","childThreadId":"tw1-1","status":"failed"}' 0.5 result
check "the same launch passes once delegate_task's result told the launcher that job's task failed; the limit of 3 then counts the other two" "0 0" "$(alive "Execute $T/jobs/tw1-ticket.md exactly, as a fallback") $(alive "Execute $T/jobs/tw5-ticket.md exactly" '' '' twn)"
twj tw4 t3tw4; note 'Delegated task node:delegated-task:tw4 (tw4) [failed]: Stopped.' 3 user
check "BLOCK: a job whose agent wrote after its notice (revived) counts: with it a fourth is refused" 2 "$(alive "Execute $T/jobs/tw5-ticket.md exactly" '' '' twn)"
touch -d '5 minutes ago' "$JD/t3tw1.jsonl" "$JD/tw2.jsonl" "$JD/tw3.jsonl" "$JD/t3tw4.jsonl"
for jn in tw1 tw2 tw3 tw4; do python3 "$R/bin/agent-job" done "$T/jobs/$jn-ticket.md" >/dev/null; done
# a stopped subagent's job is reported done at the kill, not after its transcript has been quiet
reg "Execute $T/jobs/kill-ticket.md exactly"; child_log "$JD/orch/subagents/agent-k1ll.jsonl" "Execute $T/jobs/kill-ticket.md exactly" 0 text
python3 -c 'import glob,json,os,time; [json.dump({**json.load(open(f)), "started": time.time() - 3600, "launched": time.time() - 3600}, open(f + ".n", "w")) or os.replace(f + ".n", f) for f in glob.glob(os.path.expanduser("~/.claude/agent-jobs/*")) if "kill-ticket" in open(f).read()]'
done_events > "$T/ev13"; kill_line queue k1ll; cat "$T/wt-launcher.jsonl" >> "$T/tr.jsonl"; done_events > "$T/ev14"
check "AGENT DONE for a subagent at its kill, not while it runs" "0 1" "$(grep -c "AGENT DONE $T/jobs/kill-ticket.md" "$T/ev13") $(grep -c "AGENT DONE $T/jobs/kill-ticket.md" "$T/ev14")"
python3 "$R/bin/agent-job" done "$T/jobs/kill-ticket.md" >/dev/null
# a transcript belongs to one job: the earliest-started one carrying its whole task that started at or after its launch
# (nitedani/mergeworthy#60 and its review rounds: a quick second round, fan-out agents whose transcripts start in the reverse of their
# launch order, a repeated foreground call, a head read before its prompt was written)
got=$(python3 - "$R/hooks" <<'EOF2'
import json, os, sys, time
sys.path.insert(0, sys.argv[1]); import agent_jobs
now = time.time(); d = os.path.expanduser('~/.codex/sessions/2026/10/29'); os.makedirs(d, exist_ok=True); os.makedirs(agent_jobs.JOBS, exist_ok=True)
at = lambda t: time.strftime('%Y-%m-%dT%H:%M:%S.000Z', time.gmtime(t))
user = lambda text: {'type': 'response_item', 'payload': {'type': 'message', 'role': 'user', 'content': [{'type': 'input_text', 'text': text}]}}
def log(name, brief, start, write, fg=False):
    p = os.path.join(os.path.expanduser('~/.claude/projects/-fg/sess/subagents'), name) if fg else os.path.join(d, name)
    os.makedirs(os.path.dirname(p), exist_ok=True)
    lines = ({'type': 'queue-operation', 'operation': 'enqueue', 'timestamp': at(start), 'content': brief}, {'type': 'user', 'message': {'content': brief}}) if fg else \
            ({'timestamp': at(start), 'type': 'session_meta', 'payload': {'id': name, 'timestamp': at(start)}}, user(brief),
             {'type': 'event_msg', 'payload': {'type': 'task_complete'}})
    open(p, 'w').write(''.join(json.dumps(o) + '\n' for o in lines)); os.utime(p, (write, write))
def job(f, launched, brief):  # as pre-agent-dedupe records it: launched when its PreToolUse passed, started when it registered
    j = {'key': f, 'launched': launched, 'started': launched + 1, 'brief': brief}; json.dump(j, open(os.path.join(agent_jobs.JOBS, f), 'w')); return j
def fresh():  # another hook process: nothing remembered but the files
    agent_jobs._hit.clear(); agent_jobs._head.clear()
name = lambda p: p and os.path.basename(p)
out = []
quick = 'Read /work/briefs/quick.md exactly.'  # round 1 started 30 s before round 2's launch and went quiet just after it
log('rollout-q1.jsonl', quick, now - 330, now - 240); q2 = job('q2', now - 301, quick)
out.append(name(agent_jobs.transcript(q2)))
log('rollout-q2.jsonl', quick, now - 299, now); fresh()
out += [name(agent_jobs.transcript(q2)), bool(agent_jobs.finished(q2))]
fan = 'Read /work/briefs/fan.md exactly.\n' + 'Context: the shared brief.\n' * 25  # each agent names its part after 600 characters
a, b = job('fa', now - 301, fan + 'Part: cost'), job('fb', now - 300, fan + 'Part: security')
log('rollout-fb.jsonl', b['brief'], now - 298, now); log('rollout-fa.jsonl', a['brief'], now - 297, now - 240)  # fb's agent started first
out += [name(agent_jobs.transcript(a)), name(agent_jobs.transcript(b)), bool(agent_jobs.finished(a)), bool(agent_jobs.finished(b))]
fg = 'Run /work/briefs/fg.md exactly.'  # two foreground calls in a row: each registered once its agent returned
log('agent-r1.jsonl', fg, now - 1000, now - 330, True); log('agent-r2.jsonl', fg, now - 320, now - 310, True)
out.append(name(agent_jobs.transcript(job('fg2', now - 321, fg))))
grow = 'Read /work/briefs/grow.md exactly.'  # a watcher tick reads the rollout before T3 has written the task into it
g, p = job('grow', now - 100, grow), os.path.join(d, 'rollout-grow.jsonl')
open(p, 'w').write(json.dumps({'timestamp': at(now - 99), 'type': 'session_meta', 'payload': {'id': 'grow', 'timestamp': at(now - 99)}}) + '\n'
                   + json.dumps(user('# AGENTS.md instructions')) + '\n')
out.append(name(agent_jobs.transcript(g)))
open(p, 'a').write(json.dumps(user(grow)) + '\n')
out.append(name(agent_jobs.transcript(g)))
def old(f, started, brief, launcher):  # as an older hook recorded it: only its registration, after its agent's transcript began
    j = {'key': f, 'started': started, 'brief': brief, 'transcript': launcher}; json.dump(j, open(os.path.join(agent_jobs.JOBS, f), 'w')); return j
lt = os.path.expanduser('~/.claude/projects/-old/launcher.jsonl'); os.makedirs(os.path.dirname(lt), exist_ok=True)
call = lambda t, task: {'type': 'assistant', 'timestamp': at(t), 'message': {'content': [{'type': 'tool_use', 'id': f'u{t}', 'name': 'mcp__t3-code__delegate_task', 'input': {'task': task}}]}}
legacy = 'Read /work/briefs/legacy.md exactly.'  # its launch call, then a later round's after its registration
open(lt, 'w').write(''.join(json.dumps(o) + '\n' for o in (call(now - 205, legacy), call(now - 100, legacy))))
log('rollout-legacy.jsonl', legacy, now - 203, now)
out.append(name(agent_jobs.transcript(old('legacy', now - 200, legacy, lt))))
lost = 'Read /work/briefs/lost.md exactly.'  # its launcher's transcript is gone: its registration bounds it
log('rollout-lost.jsonl', lost, now - 203, now)
out.append(name(agent_jobs.transcript(old('lost', now - 200, lost, lt + '.gone'))))
print(*out)
EOF2
)
check "a transcript belongs to one job: a quick second round gets none before its own starts, then its own, running; fan-out agents started in reverse get their own; a repeated foreground call gets its own; a head read before its task was written is read again; an older hook's job, whose agent started before it registered, gets its own from its launch call, and none without its launcher's transcript" \
  "None rollout-q2.jsonl False rollout-fa.jsonl rollout-fb.jsonl True False agent-r2.jsonl None rollout-grow.jsonl rollout-legacy.jsonl None" "$got"
# a transcript that vanishes between finding it and reading it (Codex archives a rollout) is unknown, not an error
# (nitedani/mergeworthy#374: gh-watch.py exited and restarted)
got=$(python3 - "$R/hooks" <<'EOF2'
import sys
sys.path.insert(0, sys.argv[1]); import agent_jobs
gone = '/nonexistent/rollout.jsonl'
agent_jobs.transcript = lambda job: gone
print(agent_jobs.finished({'key': 'k', 'started': 0}), agent_jobs.noticed(None, gone))
# a quiet rollout archived just before its session id is read: its T3 run can't be checked, so it isn't finished either
import os, tempfile
d = tempfile.mkdtemp(); q = os.path.join(d, 'rollout-2026-12-16T13-08-18-0aa.jsonl'); open(q, 'w').write('{}\n'); os.utime(q, (0, 0))
agent_jobs.transcript = lambda job: q
sid = agent_jobs.session_id
agent_jobs.session_id = lambda p: (os.remove(p), sid(p))[1]
print(agent_jobs.finished({'key': 'k', 'started': 0}, now=10**10))
EOF2
)
check "a job whose transcript vanished is not finished, also when it went just before its session id was read; and no notice of its end was seen" "None False
None" "$got"
python3 -c 'import json,sys; print(json.dumps({"tool_name":"mcp__t3-code__delegate_task","session_id":"lt","tool_input":{"task":"Execute /work/briefs/lt.md exactly","title":"lt"}}))' > "$T/lt.json"
python3 "$R/hooks/pre-agent-dedupe.py" < "$T/lt.json" 2>/dev/null; sleep 1; python3 "$R/hooks/pre-agent-dedupe.py" register < "$T/lt.json"
check "pre-agent-dedupe records when the launch began (PreToolUse), before its registration" True \
  "$(python3 -c 'import glob,json,os; j=[json.load(open(f)) for f in glob.glob(os.path.expanduser("~/.claude/agent-jobs/*")) if "lt.md" in open(f).read()][0]; print(j["started"] - j["launched"] >= 1)')"
rm -f $(grep -l lt.md "$HOME"/.claude/agent-jobs/*)
# two calls in one message, each its own job (own description and task; one key is refused above): each registers its own
# launch time, so A's agent, started before B's check, is still A's
got=$(python3 - "$R/hooks" "$T/dd-launcher.jsonl" <<'EOF2'
import datetime, json, os, subprocess, sys, time
hooks, tr = sys.argv[1:]; sys.path.insert(0, hooks); import agent_jobs
calls = {'dd-a': 'Check the cost of /work/briefs/dd.md.', 'dd-b': 'Check the security of /work/briefs/dd.md.'}
open(tr, 'w').write(json.dumps({'type': 'assistant', 'message': {'content': [
    {'type': 'tool_use', 'id': u, 'name': 'Agent', 'input': {'prompt': t, 'description': f'dd-worker {u}'}} for u, t in calls.items()]}}) + '\n')
def hook(u, *reg):
    d = {'tool_name': 'Agent', 'tool_use_id': u, 'transcript_path': tr, 'session_id': 'dd', 'tool_input': {'prompt': calls[u], 'description': f'dd-worker {u}'}}
    return subprocess.run(['python3', os.path.join(hooks, 'pre-agent-dedupe.py'), *reg], input=json.dumps(d), text=True, capture_output=True).returncode
def agent(u):  # its agent's transcript, started now
    p = os.path.expanduser(f'~/.claude/projects/-dd/{u}.jsonl'); os.makedirs(os.path.dirname(p), exist_ok=True)
    open(p, 'w').write(json.dumps({'type': 'user', 'timestamp': datetime.datetime.now(datetime.timezone.utc).isoformat(), 'message': {'content': calls[u]}}) + '\n')
def mine(u):  # the job registered for the call, and the transcript it finds
    hook(u, 'register'); j = [j for _, j in agent_jobs.jobs() if j['brief'] == calls[u]][0]
    return os.path.basename(agent_jobs.transcript(j) or 'None')
out = [hook('dd-a')]; time.sleep(.1); agent('dd-a'); time.sleep(.1); out.append(hook('dd-b')); time.sleep(.1); agent('dd-b')
print(*out, mine('dd-a'), mine('dd-b'))
EOF2
)
check "two calls in one message under their own descriptions both pass, and each registered job finds its own agent's transcript, though A's agent started before B's check" "0 0 dd-a.jsonl dd-b.jsonl" "$got"
rm -f $(grep -l dd-worker "$HOME"/.claude/agent-jobs/*)
# a T3 Codex agent: T3 names it by its rollout's session_meta id, not the file's name
CX=0aa0c0de-1111-7222-8333-444455556666; CXF="$HOME/.codex/sessions/2026/10/14/rollout-2026-10-14T10-00-00-$CX.jsonl"
python3 -c 'import json,sys,time; f,cx,b=sys.argv[1:]; w=lambda o: open(f,"a").write(json.dumps(o)+"\n")
at=time.strftime("%Y-%m-%dT%H:%M:%S.000Z",time.gmtime(time.time()-600))
w({"timestamp":at,"type":"session_meta","payload":{"id":cx,"timestamp":at,"originator":"T3 Code"}})
w({"type":"response_item","payload":{"type":"message","role":"user","content":[{"type":"input_text","text":b}]}})
w({"type":"event_msg","payload":{"type":"task_complete"}})' "$CXF" "$CX" "Execute $T/jobs/cx-ticket.md exactly"
reg "Execute $T/jobs/cx-ticket.md exactly"; touch -d '5 minutes ago' "$CXF"
python3 -c 'import glob,json,os,time; [json.dump({**json.load(open(f)), "started": time.time() - 3600, "launched": time.time() - 3600}, open(f + ".n", "w")) or os.replace(f + ".n", f) for f in glob.glob(os.path.expanduser("~/.claude/agent-jobs/*")) if "cx-ticket" in open(f).read()]'
t3db "insert into orchestration_v2_projection_provider_threads values ('p3', 'codex-1', '{\"nativeThreadRef\":{\"driver\":\"codex\",\"nativeId\":\"$CX\"}}')"
t3db "insert into orchestration_v2_projection_runs values ('r4', 'codex-1', 'running')"
done_events > "$T/ev10"; tr_file 'Done.'
check "a running T3 Codex agent is not done: no AGENT DONE, stop-lint passes, agent-job done keeps its job" "0 0 1" \
  "$(grep -c "AGENT DONE $T/jobs/cx-ticket.md" "$T/ev10") $(sj orch) $(python3 "$R/bin/agent-job" done "$T/jobs/cx-ticket.md" >/dev/null 2>&1; echo $?)"
t3db "update orchestration_v2_projection_runs set status = 'completed' where run_id = 'r4'"; done_events > "$T/ev11"
check "once its run ended: AGENT DONE, stop-lint names it, agent-job done releases it" "1 2 1 0" \
  "$(grep -c "AGENT DONE $T/jobs/cx-ticket.md" "$T/ev11") $(sj orch) $(grep -c cx-ticket "$T/err") $(python3 "$R/bin/agent-job" done "$T/jobs/cx-ticket.md" >/dev/null; echo $?)"
rm -f "$HOME/.t3/userdata/statev2.sqlite"
# two jobs of one prompt (a round released, the next launched): each finds its own agent's transcript by the handle the platform
# returned for its launch, though the second's agent started first: a Claude Code subagent under its launcher's session, a T3
# task's thread by its provider session (a Claude transcript, a Codex rollout)
got=$(python3 - "$R/hooks" <<'EOF2'
import json, os, sqlite3, subprocess, sys, time
hooks = sys.argv[1]; sys.path.insert(0, hooks); import agent_jobs
task, now = 'Review /work/briefs/hd.md exactly.', time.time()
at = lambda t: time.strftime('%Y-%m-%dT%H:%M:%S.000Z', time.gmtime(t))
tr = os.path.expanduser('~/.claude/projects/-hd/hd-launcher.jsonl')
db = os.path.expanduser('~/.t3/userdata/statev2.sqlite'); os.makedirs(os.path.dirname(db), exist_ok=True)
c = sqlite3.connect(db); c.execute('create table orchestration_v2_projection_provider_threads (provider_thread_id text, thread_id text, payload_json text)')
c.executemany('insert into orchestration_v2_projection_provider_threads values (?, ?, ?)',
              [(f'p-{t}', f'thr-{t}', json.dumps({'nativeThreadRef': {'nativeId': f'hd-s{t}'}})) for t in 'ab']); c.commit()
def register(tool, title, response):
    d = {'tool_name': tool, 'tool_use_id': title, 'transcript_path': tr, 'session_id': 'hd',
         'tool_input': {'prompt': task, 'task': task, 'description': title, 'title': title}, 'tool_response': response}
    subprocess.run(['python3', os.path.join(hooks, 'pre-agent-dedupe.py'), 'register'], input=json.dumps(d), text=True, capture_output=True)
    return [j for _, j in agent_jobs.jobs() if title in j['key']][0]
def log(p, start, codex=False):  # an agent's transcript, its first prompt the shared task
    os.makedirs(os.path.dirname(p), exist_ok=True)
    lines = ({'timestamp': at(start), 'type': 'session_meta', 'payload': {'id': 'hd-sb'}}, {'type': 'response_item', 'payload': {'role': 'user', 'content': [{'text': task}]}}) \
            if codex else ({'type': 'user', 'timestamp': at(start), 'message': {'content': task}},)
    open(p, 'w').write(''.join(json.dumps(o) + '\n' for o in lines))
t3 = lambda t: [{'type': 'text', 'text': json.dumps({'taskId': f'task-{t}', 'childThreadId': f'thr-{t}', 'status': 'running'})}]
ca, cb = register('Agent', 'hd-ca', {'isAsync': True, 'status': 'async_launched', 'agentId': 'hdca'}), register('Agent', 'hd-cb', {'agentId': 'hdcb'})
ta, tb = register('mcp__t3-code__delegate_task', 'hd-ta', t3('a')), register('mcp__t3-code__delegate_task', 'hd-tb', t3('b'))
sub = tr[:-len('.jsonl')] + '/subagents/agent-'
log(sub + 'hdcb.jsonl', now + 1); log(sub + 'hdca.jsonl', now + 2)
cm = register('Agent', 'hd-cm', {'agentId': 'hdcm'})  # its launcher's project directory moved since: found under the new one
log(os.path.expanduser('~/.claude/projects/-hd-moved/hd-launcher/subagents/agent-hdcm.jsonl'), now + 5)
log(os.path.expanduser('~/.claude/projects/-hd/hd-sa.jsonl'), now + 4); log(os.path.expanduser('~/.codex/sessions/2026/11/12/rollout-2026-11-12T00-00-00-hd-sb.jsonl'), now + 3, True)
print(*(os.path.basename(agent_jobs.transcript(j) or 'None') for j in (ca, cb, ta, tb, cm)), ta['handle'])
EOF2
)
check "two jobs of one prompt each find their own agent's transcript by the platform's handle: Claude Code subagents, a T3 Claude task and a T3 Codex task, and a subagent whose launcher's project directory moved" \
  "agent-hdca.jsonl agent-hdcb.jsonl hd-sa.jsonl rollout-2026-11-12T00-00-00-hd-sb.jsonl agent-hdcm.jsonl t3:task-a/thr-a" "$got"
rm -rf $(grep -l hd.md "$HOME"/.claude/agent-jobs/*) "$HOME/.claude/projects/-hd" "$HOME/.claude/projects/-hd-moved" "$HOME"/.codex/sessions/2026/11/12/rollout-*-hd-sb.jsonl "$HOME/.t3/userdata/statev2.sqlite"
# a job launched by another watch dir's declared session goes to that dir, though its launcher's transcript names this one's events.log
WS="$T/ws"; mkdir -p "$WS"; echo stew > "$WS/session"; echo $$ > "$WS/gh-watch.pid"; printf '%s\n' "$WS" >> "$HOME/.claude/gh-watch-dirs.txt"
for i in 1 2 3; do echo "tail $WJ/events.log" >> "$T/stew-tr.jsonl"; done
python3 -c 'import json,sys; print(json.dumps({"tool_name":"mcp__t3-code__delegate_task","session_id":"stew","transcript_path":sys.argv[2],"tool_input":{"task":sys.argv[1],"title":"stew job"}}))' "Execute $T/jobs/stew-ticket.md exactly" "$T/stew-tr.jsonl" | python3 "$R/hooks/pre-agent-dedupe.py" register
child_log "$JD/stew.jsonl" "Execute $T/jobs/stew-ticket.md exactly" 5 text
python3 -c 'import glob,json,os,time; [json.dump({**json.load(open(f)), "started": time.time() - 3600, "launched": time.time() - 3600}, open(f + ".n", "w")) or os.replace(f + ".n", f) for f in glob.glob(os.path.expanduser("~/.claude/agent-jobs/*")) if "stew-ticket" in open(f).read()]'
check "a job of another live watch dir's declared session is not reported here" 0 "$(done_events > "$T/ev4"; grep -c stew-ticket "$T/ev4")"
python3 "$R/bin/agent-job" done "$T/jobs/stew-ticket.md" >/dev/null
# one session watches two work folders, the steward's from <folder>/live: its job goes to the launcher's watch dir in the work folder of
# the brief its task names first, not to whichever dir ticks first nor to a dir a later path cites
S="$HOME/.mergeworthy/work/stw"; O="$HOME/.mergeworthy/work/other"; mkdir -p "$S/live" "$S/drafts" "$O"
for d in "$S/live" "$O"; do echo orch > "$d/session"; echo $$ > "$d/gh-watch.pid"; printf '%s\n' "$d" >> "$HOME/.claude/gh-watch-dirs.txt"; done
job() { reg "$1"; child_log "$JD/$2.jsonl" "$1" 5 text
  python3 -c 'import glob,json,os,sys,time; [json.dump({**json.load(open(f)), "started": time.time() - 3600, "launched": time.time() - 3600}, open(f + ".n", "w")) or os.replace(f + ".n", f) for f in glob.glob(os.path.expanduser("~/.claude/agent-jobs/*")) if sys.argv[1] in open(f).read()]' "$2"; }
job "stw-brief: follow $S/drafts/stw-brief.md exactly" stw-brief
check "a job whose brief sits beside the steward's live watcher is reported there only, though another dir of its session ticks first" "0 1" "$(WJ="$O" done_events | grep -c stw-brief) $(WJ="$S/live" done_events | grep -c stw-brief)"
job "oth-brief: follow $O/oth-brief.md, citing $S/live/events.log" oth-brief
check "a path the task cites after its brief doesn't take the job from the brief's work folder" "0 1" "$(WJ="$S/live" done_events | grep -c oth-brief) $(WJ="$O" done_events | grep -c oth-brief)"
job "out-brief: follow $T/jobs/out-brief.md, citing $O/events.log" out-brief
check "a brief outside every watched work folder leaves the job to the session rule, not to a dir a later path cites" "1 0" "$(WJ="$S/live" done_events | grep -c out-brief) $(WJ="$O" done_events | grep -c out-brief)"
rm $(grep -l -e stw-brief -e oth-brief -e out-brief "$HOME"/.claude/agent-jobs/*) "$S/live/gh-watch.pid" "$O/gh-watch.pid"
check "stop-lint passes once every finished job is released" 0 "$(sj orch)"
reg "Execute $T/jobs/routed-ticket.md exactly"; child_log "$JD/routed.jsonl" "Execute $T/jobs/routed-ticket.md exactly" 5 text
python3 -c 'import glob,json,os,time; [json.dump({**json.load(open(f)), "started": time.time() - 3600, "launched": time.time() - 3600}, open(f, "w")) for f in glob.glob(os.path.expanduser("~/.claude/agent-jobs/*")) if "routed-ticket" in open(f).read()]'
mkdir -p "$T/wj2"; rm "$WJ/session"; printf 'tail -F %s/events.log\nps: watcher for %s/events.log\ntail -F %s/events.log\n' "$T/wj2" "$WJ" "$T/wj2" > "$T/tr.jsonl"
check "a watch dir with no session file gets the event when the launcher's transcript names its events.log most; another it names once doesn't" "0 1" "$(done_events | wc -l) $(WJ="$T/wj2" done_events | grep -c routed-ticket)"
for t in old listed; do python3 -c 'import json,os,sys,time,hashlib; json.dump({"key":sys.argv[1],"started":time.time()-3600},open(os.path.expanduser("~/.claude/agent-jobs/")+hashlib.sha256(sys.argv[1].encode()).hexdigest()[:16],"w"))' "$T/jobs/$t-ticket.md"
  child_log "$JD/$t.jsonl" "Execute $T/jobs/$t-ticket.md exactly" 5 text; done  # registered by an older hook: key and start only
python3 -c 'import json,sys; t,wj=sys.argv[1],sys.argv[2]; w=lambda f,o: open(f,"a").write(json.dumps(o)+"\n")
w(t+"/home/.claude/projects/-jobs/launcher.jsonl",{"type":"assistant","message":{"content":[{"type":"tool_use","id":"l","name":"mcp__t3-code__delegate_task","input":{"task":f"Execute {t}/jobs/old-ticket.md exactly"}}]}})
for f in ("launcher","lister"): w(f"{t}/home/.claude/projects/-jobs/{f}.jsonl",{"type":"user","message":{"content":f"tail -F {wj}/events.log; cat {t}/jobs/listed-ticket.md"}})' "$T" "$T/wj2"
check "an older hook's job (key and start only) is reported to the watch dir its launch call's session tails; a session that only names it isn't a launcher" "1 0" "$(WJ="$T/wj2" done_events > "$T/ev4"; grep -c old-ticket "$T/ev4") $(grep -c listed-ticket "$T/ev4")"
# stop-lint: a Running list is read live from T3 and names no finished task
rl_tr() { # final-text then status events: status:<s> (a task_status read) | user
  python3 - "$T/tr.jsonl" "$@" <<'EOF'
import json, sys
f, text, *ev = sys.argv[1:]; out = open(f, 'w'); w = lambda o: out.write(json.dumps(o) + '\n'); n = [0]
def res(name, st, title='', tid='loop-a-1'):
    n[0] += 1; i = f'tu{n[0]}'
    w({"type": "assistant", "message": {"content": [{"type": "tool_use", "id": i, "name": f"mcp__t3-code__{name}", "input": {"title": title, "taskId": "x"}}]}})
    w({"type": "user", "message": {"content": [{"type": "tool_result", "tool_use_id": i, "content": json.dumps({"taskId": "node:delegated-task:command%3Amcp%3Aabc%3Adelegate-task%3A" + tid, "status": st})}]}})
w({"type": "user", "message": {"content": "run loop A"}}); res('delegate_task', 'running', 'Loop A')
for e in ev:
    if e == 'user': w({"type": "user", "message": {"content": "status?"}})
    elif e == 'notice': w({"type": "user", "message": {"content": "Delegated task node:delegated-task:command%3Amcp%3Aabc%3Adelegate-task%3Aloop-a-1 reached a terminal state. Use task_status"}})
    elif e == 'relaunch': res('delegate_task', 'running', 'Loop A', 'loop-a-2')
    elif e == 'round2': res('delegate_task', 'running', 'Loop A round 2', 'loop-a-r2')
    elif e == 'followup':  # a message sent to the finished Loop A's thread: a new task of that thread
        n[0] += 1; w({"type": "assistant", "message": {"content": [{"type": "tool_use", "id": "f1", "name": "mcp__t3-code__task_status", "input": {}}]}})
        w({"type": "user", "message": {"content": [{"type": "tool_result", "tool_use_id": "f1", "content": json.dumps({"taskId": "node:delegated-task:command%3Amcp%3Aabc%3Athread-send%3Aloop-a-1-r2", "childThreadId": "thread:delegated-task:command%3Amcp%3Aabc%3Adelegate-task%3Aloop-a-1", "status": "running"})}]}})
    elif e == 'send':  # t3_thread_send to the finished Loop A's thread: it runs again
        w({"type": "assistant", "message": {"content": [{"type": "tool_use", "id": "s1", "name": "mcp__t3-code__t3_thread_send", "input": {}}]}})
        w({"type": "user", "message": {"content": [{"type": "tool_result", "tool_use_id": "s1", "content": json.dumps({"threadId": "thread:delegated-task:command%3Amcp%3Aabc%3Adelegate-task%3Aloop-a-1"})}]}})
    elif e == 'queue':  # t3_thread_send in queue mode: a new task of that thread, named by threadId, not childThreadId
        w({"type": "assistant", "message": {"content": [{"type": "tool_use", "id": "q1", "name": "mcp__t3-code__t3_thread_send", "input": {}}]}})
        w({"type": "user", "message": {"content": [{"type": "tool_result", "tool_use_id": "q1", "content": json.dumps({"threadId": "thread:delegated-task:command%3Amcp%3Aabc%3Adelegate-task%3Aloop-a-1", "taskId": "node:delegated-task:command%3Amcp%3Aabc%3Athread-send%3A5676", "status": "running"})}]}})
    elif e == 'continued': w({"type": "user", "message": {"content": "Delegated task node:delegated-task:provider-continuation%3Amessage%3Athread%3Athread%253Adelegated-task%253Acommand%25253Amcp%25253Aabc%25253Adelegate-task%25253Aloop-a-1%3Aordinal%3A1%3Aff (Loop A) [completed]: The e2e lanes are still running; I'll continue when they finish."}})
    elif e == 'feedback': w({"type": "user", "message": {"content": "Stop hook feedback: [stop-lint.py]: check once"}})
    elif e == 'watcher': w({"type": "user", "message": {"content": "Watcher events in /w/events.log (mergeworthy:reply):\n### o/r#1 comment 2 by bob"}})
    elif e == 'other': w({"type": "user", "message": {"content": "Delegated task node:delegated-task:command%3Amcp%3Aabc%3Adelegate-task%3Aother-9 reached a terminal state."}})
    elif e == 'waiting': w({"type": "user", "message": {"content": "Delegated task node:delegated-task:command%3Amcp%3Aabc%3Adelegate-task%3Aloop-a-1 (Loop A) [completed]: The gates are still running; I'll continue when they finish."}})
    elif e == 'untitled': w({"type": "user", "message": {"content": "Delegated task node:delegated-task:command%3Amcp%3Aabc%3Adelegate-task%3Aloop-a-1 in child thread thread:delegated-task:command%3Amcp%3Aabc%3Adelegate-task%3Aloop-a-1 [completed]:\nDone."}})
    elif e == 'batch': w({"type": "user", "message": {"content": "Delegated task node:delegated-task:command%3Amcp%3Aabc%3Adelegate-task%3Aloop-a-1 (Loop A) [completed]:\nDone.\n\nDelegated task node:delegated-task:command%3Amcp%3Aabc%3Adelegate-task%3Aother-9 (Review) [completed]:\nThe gates are still running; I'll continue when they finish."}})
    elif e == 'nested': w({"type": "user", "message": {"content": "Delegated task node:delegated-task:command%3Amcp%3Aabc%3Adelegate-task%3Aloop-a-1 (Loop A) in child thread thread:delegated-task:command%3Amcp%3Aabc%3Adelegate-task%3Aloop-a-1 [completed]:\nDelegated task node:nested (Nested review) in child thread thread:nested [completed]. Use task_status with taskId node:nested to read the result.\nI will wait for the remaining review."}})
    elif e == 'other2': w({"type": "user", "message": {"content": "Delegated task node:delegated-task:command%3Amcp%3Aabc%3Adelegate-task%3Aother-9 (Review round 2) [completed]:\nCLEAN"}})
    else: res('task_status', e.split(':')[1])
w({"type": "assistant", "message": {"content": [{"type": "text", "text": text}]}})
EOF
}
rl_tr $'Done for now.\n\nRunning:\n- Loop A on the head' user; check "BLOCK: a Running list not read from T3 since the user's last message" 2 "$(stop "$T")"
rl_tr $'Done for now.\n\nRunning:\n- Loop A on the head' user status:completed; check "BLOCK: a Running list naming a completed task" 2 "$(stop "$T")"
rl_tr $'Done for now.\n\n**Running:**\n- loop-a-1, the bug hunt' user status:failed; check "BLOCK: matched by its request id too" 2 "$(stop "$T")"
rl_tr $'Done for now.\n\nRunning:\n- Loop A on the head' user status:running; check "a Running list read live, its task still running, passes" 0 "$(stop "$T")"
rl_tr $'Done for now.\n\nRunning:\n- Loop A on the head' user status:running other; check "another task's T3 completion notice is not the user: a list read live before it passes" 0 "$(stop "$T")"
rl_tr $'Done for now.\n\nRunning:\n- Loop A on the head' user status:running notice; check "BLOCK: a Running list naming the task whose completion notice came in" 2 "$(stop "$T")"
rl_tr $'Done for now.\n\nRunning:\n- Loop A on the head' user status:running untitled; check "BLOCK: also when the task has no title (\`Delegated task <id> in child thread <thread> [completed]:\`)" 2 "$(stop "$T")"
rl_tr $'Done for now.\n\nRunning:\n- Loop A on the head' user status:running batch; check "BLOCK: also when T3 announces it with another task, whose result says it continues" 2 "$(stop "$T")"
rl_tr $'Done for now.\n\nRunning:\n- Loop A on the head' user status:running nested; check "a result quoting another task's notice on a line of its own is still its task's: Loop A, saying it waits, is running" 0 "$(stop "$T")"
rl_tr $'Started Loop A.

Running:
- Loop A on the head'; check "a task launched since the user's last message needs no read: its Running list passes (the vike-react-rsc handoff session, 305 blocks)" 0 "$(stop "$T")"
rl_tr $'Done for now.

Running:
- Loop A on the head' user status:running feedback; check "a stop hook's feedback is not the user: a list read before it passes" 0 "$(stop "$T")"
rl_tr $'Done for now.\n\nRunning:\n- Loop A on the head' user status:running watcher; check "a watcher's events are not the user: a list read before them passes" 0 "$(stop "$T")"
rl_tr $'Started Loop A again.

Running:
- Loop A on the new head' user notice relaunch; check "a title names its latest task: an earlier finished task of the same title isn't listed" 0 "$(stop "$T")"
rl_tr $'Done for now.\n\nRunning:\n- Loop A on the head' user status:running other2; check "T3's newer notice (\`Delegated task <id> (<title>) [completed]:\`) is not the user either (the handoff session's 305 blocks)" 0 "$(stop "$T")"
rl_tr $'Started round 2.\n\nRunning:\n- Loop A round 2' user notice round2; check "a title names the latest task whose title holds it: round 2 of a finished Loop A is running" 0 "$(stop "$T")"
rl_tr $'Sent round 2 to it.\n\nRunning:\n- [Loop A](t3-thread://v1/thread:delegated-task:command%3Amcp%3Aabc%3Adelegate-task%3Aloop-a-1)' user notice followup; check "a link to a thread names its latest task: a follow-up sent to a finished task's thread is running" 0 "$(stop "$T")"
rl_tr $'Asked it for its report.\n\nRunning:\n- [Loop A](t3-thread://v1/thread:delegated-task:command%3Amcp%3Aabc%3Adelegate-task%3Aloop-a-1)' user notice send; check "a message sent to a finished task's thread with t3_thread_send runs it again: its Running list passes" 0 "$(stop "$T")"
rl_tr $'Queued a message for it.

Running:
- [Loop A](t3-thread://v1/thread:delegated-task:command%3Amcp%3Aabc%3Adelegate-task%3Aloop-a-1)' user notice queue; check "a message queued to a finished task's thread is a new task of that thread: its Running list passes" 0 "$(stop "$T")"
rl_tr $'Done for now.

Running:
- Loop A on the head' user status:running waiting; check "a sub-agent whose turn ended while its gates still run (T3 says completed, it says it continues) is still running" 0 "$(stop "$T")"
rl_tr $'Done for now.\n\nRunning:\n- [Loop A](t3-thread://v1/thread:delegated-task:command%3Amcp%3Aabc%3Adelegate-task%3Aloop-a-1) (e2e gates)' user status:running notice continued status:completed; check "a thread T3 continued on its own, waiting on its gates, is running even after a read of its first task says completed" 0 "$(stop "$T")"
rl_tr 'Running the tests found nothing.' user; check "a sentence starting with Running is no Running list" 0 "$(stop "$T")"
rl_tr $'The example is:\n\n- ```text\n  example output\n  ```\n\nRunning:\n- Loop A\n\nTo reproduce:\n```sh\npnpm test\n```' user status:completed; check "BLOCK: a Running list between two code examples still counts" 2 "$(stop "$T")"
# stop-lint: a message opening with "done" names no linked PR or MR that is still a draft or not green
cat > "$T/bin/glab" <<'EOF2'
#!/usr/bin/env bash
if [ "$1 $2" = "mr view" ]; then r=$3; case "$r" in -*|'') r=current;; esac; f="$FX/glmr_view_$(printf '%s' "$r" | tr '/:' '__')"; [ -f "$f" ] && cat "$f" && exit 0; echo 'glab: 404 Not Found' >&2; exit 1; fi  # `glab mr view [<ref>]` from $FX/glmr_view_<ref>, or glmr_view_current
[ "$1" = api ] && [ "$2" = --hostname ] || exit 1
f="$FX/$(printf '%s' "$4" | tr '/?&=' '____')"; [ -f "$f" ] && cat "$f" || exit 1
EOF2
chmod +x "$T/bin/glab"
# thread-context on a GitLab MR, read through glab: the record, --latest and --verify, as on GitHub
GLM="$FX/projects_acme%2Fapp_merge_requests_1"
gl_mr() { printf '{"iid":1,"id":501,"title":"Fix total","web_url":"https://gitlab.com/acme/app/-/merge_requests/1","state":"opened","updated_at":"%s","created_at":"2026-10-29T13:00:00Z","author":{"username":"me"},"description":"Fixes #3, after !2."}' "$1" > "$GLM"; }
gl_mr 2026-10-29T15:20:00Z
printf '%s' "[{\"id\":11,\"type\":\"DiffNote\",\"author\":{\"username\":\"bob\"},\"created_at\":\"2026-10-29T14:00:00Z\",\"body\":\"This line stays.\",\"position\":{\"new_path\":\"a.py\",\"new_line\":3}},
 {\"id\":7,\"author\":{\"username\":\"alice\"},\"created_at\":\"2026-10-29T15:00:00Z\",\"body\":\"Could you also cover the empty list?\"},
 {\"id\":8,\"author\":{\"username\":\"me\"},\"created_at\":\"2026-10-29T15:10:00Z\",\"body\":\"$BADGE\\nDone.\"},
 {\"id\":9,\"system\":true,\"author\":{\"username\":\"alice\"},\"created_at\":\"2026-10-29T15:15:00Z\",\"body\":\"added 1 commit\"},
 {\"id\":10,\"author\":{\"username\":\"project_5_bot\"},\"created_at\":\"2026-10-29T15:20:00Z\",\"body\":\"Pipeline passed.\"}]" > "${GLM}_notes_sort_asc_order_by_created_at_per_page_100"
printf '{"iid":3,"id":503,"title":"Total breaks on None","web_url":"https://gitlab.com/acme/app/-/issues/3","state":"opened","updated_at":"2026-10-28T10:00:00Z","created_at":"2026-10-28T09:00:00Z","author":{"username":"alice"},"description":"It crashes."}' > "$FX/projects_acme%2Fapp_issues_3"
printf '{"iid":2,"id":502,"title":"Refactor total","web_url":"https://gitlab.com/acme/app/-/merge_requests/2","state":"merged","updated_at":"2026-10-28T10:00:00Z","created_at":"2026-10-28T09:00:00Z","author":{"username":"bob"},"description":"Moves it."}' > "$FX/projects_acme%2Fapp_merge_requests_2"
echo '[]' | tee "$FX/projects_acme%2Fapp_issues_3_notes_sort_asc_order_by_created_at_per_page_100" > "$FX/projects_acme%2Fapp_merge_requests_2_notes_sort_asc_order_by_created_at_per_page_100"
GTC="$T/glctx/thread-context.md"; mkdir -p "$T/glctx"; "$R/bin/thread-context" 'gitlab.com/acme/app!1' --out "$GTC" >/dev/null
check "thread-context on a GitLab MR: its root, its latest human note (not the agent's, a system note or a bot's), the linked issue and MR, a diff note" "1 1 2 1" \
  "$(grep -c '^- root: gitlab.com/acme/app!1 ' "$GTC") $(grep -c '^- latest-human-comment: id=7 at=2026-10-29T15:00:00Z' "$GTC") $(grep -Ec '^  - gitlab.com/acme/app(#3|!2) ' "$GTC") $(grep -c 'bob, review comment a.py:3' "$GTC")"
check "--latest and --verify on a GitLab MR" "7 2026-10-29T15:00:00Z 0" "$("$R/bin/thread-context" --latest 'gitlab.com/acme/app!1') $("$R/bin/thread-context" --verify "$GTC" --target 'gitlab.com/acme/app!1' 2>/dev/null; echo $?)"
gl_mr 2026-10-29T16:00:00Z; sed -i 's/^\[/[{"id":12,"author":{"username":"alice"},"created_at":"2026-10-29T16:00:00Z","body":"And the None case?"},/' "${GLM}_notes_sort_asc_order_by_created_at_per_page_100"
check "BLOCK: --verify once the MR has a newer human note" "1 1" "$("$R/bin/thread-context" --verify "$GTC" --target 'gitlab.com/acme/app!1' 2>"$T/glv.err"; echo $?) $(grep -c 'but the thread has https://gitlab.com/acme/app/-/merge_requests/1#note_12' "$T/glv.err")"
# the notes request fails: no record, no cache, and --verify can't accept an old record; once glab answers, --latest has the newest note
GLN="${GLM}_notes_sort_asc_order_by_created_at_per_page_100"
gl_mr 2026-10-29T17:00:00Z; sed -i 's/^\[/[{"id":13,"author":{"username":"alice"},"created_at":"2026-10-29T17:00:00Z","body":"One more."},/' "$GLN"; mv "$GLN" "$T/gl-notes"
sed -i 's/^- latest-human-comment: .*/- latest-human-comment: id=12 at=2026-10-29T16:00:00Z/' "$GTC"
check "BLOCK: a failed notes request fails thread-context, --verify and --latest, naming it, and caches nothing" "1 1 1 1 1 0" \
  "$("$R/bin/thread-context" 'gitlab.com/acme/app!1' --out "$T/glctx/x.md" >/dev/null 2>"$T/gln.err"; echo $?) $(grep -c 'notes?sort=asc.* failed' "$T/gln.err") $("$R/bin/thread-context" --verify "$GTC" --target 'gitlab.com/acme/app!1' 2>"$T/gln.err"; echo $?) $(grep -c "glab couldn't read" "$T/gln.err") $("$R/bin/thread-context" --latest 'gitlab.com/acme/app!1' >/dev/null 2>&1; echo $?) $(grep -c 17:00 "$HOME/.cache/mergeworthy/threads/gitlab.com__acme__app__!1.json")"
mv "$T/gl-notes" "$GLN"
check "once the notes request answers again, --latest reports the newest note" "13 2026-10-29T17:00:00Z" "$("$R/bin/thread-context" --latest 'gitlab.com/acme/app!1')"
printf '{"iid":4,"id":504,"title":"Follow-up","web_url":"https://gitlab.com/acme/app/-/merge_requests/4","state":"opened","updated_at":"2026-10-29T13:00:00Z","created_at":"2026-10-29T13:00:00Z","author":{"username":"bob"},"description":"After gitlab.com/acme/app!2 and gitlab.com/acme/app#3."}' > "$FX/projects_acme%2Fapp_merge_requests_4"
echo '[]' > "$FX/projects_acme%2Fapp_merge_requests_4_notes_sort_asc_order_by_created_at_per_page_100"
"$R/bin/thread-context" 'gitlab.com/acme/app!4' --out "$T/glctx/q.md" >/dev/null
check "a qualified gitlab.com/<path>!N and #N in a GitLab thread are followed as written" 2 "$(grep -Ec '^  - gitlab.com/acme/app(#3|!2) ' "$T/glctx/q.md")"
# GitLab's note times carry a fraction (2022-01-31T15:10:44.988Z): the record writes every time in one UTC form, so gate-pass, east of
# UTC, still refuses a review older than the note
NA=$(date -u -d '-30 minutes' +%Y-%m-%dT%H:%M:%S); GZ="$T/drafts/gltz"; mkdir -p "$GZ"
printf '{"iid":5,"id":505,"title":"Times","web_url":"https://gitlab.com/acme/app/-/merge_requests/5","state":"opened","updated_at":"%s.988Z","created_at":"2026-10-29T13:00:00.123Z","author":{"username":"bob"},"description":"Times."}' "$NA" > "$FX/projects_acme%2Fapp_merge_requests_5"
printf '[{"id":21,"author":{"username":"alice"},"created_at":"%s.988Z","body":"One more thing."}]' "$NA" > "$FX/projects_acme%2Fapp_merge_requests_5_notes_sort_asc_order_by_created_at_per_page_100"
"$R/bin/thread-context" 'gitlab.com/acme/app!5' --out "$GZ/thread-context.md" >/dev/null
printf 'Agreed, option A it is.\n' > "$GZ/r.md"; echo CLEAN > "$GZ/r.review.out"; touch -d '-3 hours' "$GZ/r.md"; RT='-1 hour' rv "$GZ/r.review.out"
check "BLOCK: a GitLab note at a fractional time, newer than the review, under TZ=Europe/Budapest; the record writes its time and the body's as UTC seconds" "1 1 1 1" \
  "$(TZ=Europe/Budapest MERGEWORTHY_BADGE=off GATED_POSTS="$T/gp.txt" "$R/bin/gate-pass" "$GZ/r.md" "$GZ/r.review.out" --kind reply --parent none >"$T/gz.out" 2>&1; echo $?) $(grep -c 'newer than the review' "$T/gz.out") $(grep -c "^- latest-human-comment: id=21 at=${NA}Z " "$GZ/thread-context.md") $(grep -c '^### 2026-10-29T13:00:00Z @bob' "$GZ/thread-context.md")"
echo '{"state":"open","draft":false,"head":{"sha":"h1"}}' > "$FX/repos_o_r_pulls_7"
echo '{"check_runs":[{"name":"test","conclusion":"success"}]}' > "$FX/repos_o_r_commits_h1_check-runs"
echo '{"state":"opened","draft":true,"head_pipeline":{"status":"failed"}}' > "$FX/projects_g%2Fp_merge_requests_96"
tr_file 'The work is done: https://github.com/o/r/pull/7 and https://gitlab.com/g/p/-/merge_requests/96'
check "BLOCK: a done message linking a draft MR with a failed pipeline, naming it and not the green PR" "2 1 0" "$(stop "$T") $(grep -c 'merge_requests/96 (draft, pipeline failed)' "$T/err") $(grep -c 'pull/7' "$T/err")"
tr_file 'A #184 munkája elkészült: https://gitlab.com/g/p/-/merge_requests/96'
check "BLOCK: the same in Hungarian" 2 "$(stop "$T")"
tr_file 'The work is done: https://github.com/o/r/pull/7'
check "a done message whose linked PR is ready and green passes" 0 "$(stop "$T")"
tr_file 'It is not done: https://gitlab.com/g/p/-/merge_requests/96 still needs green CI.'
check "a message saying it is not done passes" 0 "$(stop "$T")"
tr_file 'Ezek nincsenek még kész: https://gitlab.com/g/p/-/merge_requests/96'; a=$(stop "$T")
tr_file "It isn't ready for review: https://gitlab.com/g/p/-/merge_requests/96 still needs green CI."
check "a done word negated in Hungarian or English is no claim" "0 0" "$a $(stop "$T")"
tr_file 'It is not quite yet ready for review: https://gitlab.com/g/p/-/merge_requests/96'; a=$(stop "$T")
tr_file 'Once it is ready for review, I will send https://gitlab.com/g/p/-/merge_requests/96'; a="$a $(stop "$T")"
tr_file 'Amint kész, szólok: https://gitlab.com/g/p/-/merge_requests/96'; a="$a $(stop "$T")"
tr_file 'A review-ig kész lesz: https://gitlab.com/g/p/-/merge_requests/96'
check "a negation, condition or plan anywhere earlier in the done word's clause is no claim" "0 0 0 0" "$a $(stop "$T")"
tr_file 'It will be ready for review tomorrow: https://gitlab.com/g/p/-/merge_requests/96'; a=$(stop "$T")
tr_file 'Kész lesz délre: https://gitlab.com/g/p/-/merge_requests/96'; a="$a $(stop "$T")"
tr_file 'Majd kész, ha átment a CI: https://gitlab.com/g/p/-/merge_requests/96'
check "a future anywhere in the done word's clause is no claim" "0 0 0" "$a $(stop "$T")"
tr_file 'It would be ready for review if CI passed: https://gitlab.com/g/p/-/merge_requests/96'; a=$(stop "$T")
tr_file 'It would be ready for review with green CI: https://gitlab.com/g/p/-/merge_requests/96'; a="$a $(stop "$T")"
tr_file 'Kész lenne, ha zöld a CI: https://gitlab.com/g/p/-/merge_requests/96'
check "a conditional in the done word's clause is no claim" "0 0 0" "$a $(stop "$T")"
a=; for m in 'Egyik MR sem kész: mindháromnál a CI hiányzik. https://gitlab.com/g/p/-/merge_requests/96' 'Semmi sincs kész: https://gitlab.com/g/p/-/merge_requests/96' \
             'Nothing is done yet: https://gitlab.com/g/p/-/merge_requests/96' 'None of them is ready for review: https://gitlab.com/g/p/-/merge_requests/96'; do tr_file "$m"; a="$a $(stop "$T")"; done
check "a done word under sem, sincs, semmi, nothing or none is no claim" " 0 0 0 0" "$a"
tr_file 'Kész még nem vagyok: https://gitlab.com/g/p/-/merge_requests/96'; a=$(stop "$T")
tr_file 'Kész sem vagyok még: https://gitlab.com/g/p/-/merge_requests/96'
check "a Hungarian negation after the done word is no claim either" "0 0" "$a $(stop "$T")"
tr_file 'It is ready for review if CI passes: https://gitlab.com/g/p/-/merge_requests/96'; a=$(stop "$T")
tr_file 'Kész, ha zöld a CI: https://gitlab.com/g/p/-/merge_requests/96'
check "a condition after the done word in its part is no claim; one opening the next part leaves it standing" "0 2" "$a $(stop "$T")"
tr_file 'All done, if you have questions I can explain: https://gitlab.com/g/p/-/merge_requests/96'; a=$(stop "$T")
tr_file 'All done as expected: https://gitlab.com/g/p/-/merge_requests/96'
check "BLOCK: an offer's condition or an expectation after the done word leaves it standing" "2 2" "$a $(stop "$T")"
tr_file 'Kész van? https://gitlab.com/g/p/-/merge_requests/96'; a=$(stop "$T")
tr_file 'All done, any questions? https://gitlab.com/g/p/-/merge_requests/96'
check "BLOCK: a question still claims, as on main" "2 2" "$a $(stop "$T")"
tr_file 'All done after I fixed the tests: https://gitlab.com/g/p/-/merge_requests/96'
check "BLOCK: a time word after the done word is past work, not a condition" 2 "$(stop "$T")"
tr_file 'The tests are not flaky and the work is done: https://gitlab.com/g/p/-/merge_requests/96'; a=$(stop "$T")
tr_file 'A tesztek nem instabilak és kész a munka: https://gitlab.com/g/p/-/merge_requests/96'
check "BLOCK: a negation in an earlier coordinated clause leaves the claim standing" "2 2" "$a $(stop "$T")"
tr_file 'It is ready for review with no issues: https://gitlab.com/g/p/-/merge_requests/96'; a=$(stop "$T")
tr_file 'Kész, nincs több teendő: https://gitlab.com/g/p/-/merge_requests/96'
check "BLOCK: a negation after the done word doesn't take the claim back" "2 2" "$a $(stop "$T")"
tr_file 'When you asked, I checked it: all done, https://gitlab.com/g/p/-/merge_requests/96'
check "BLOCK: a condition in an earlier clause leaves the claim standing" 2 "$(stop "$T")"
tr_file $'> Earlier context.\n\nAll done: https://gitlab.com/g/p/-/merge_requests/96'
check "BLOCK: a claim after a quoted line" 2 "$(stop "$T")"
tr_file 'A „kész” jelzés még a régi futásé: https://gitlab.com/g/p/-/merge_requests/96'; a=$(stop "$T")
tr_file 'The `ready for review` step comes next: https://gitlab.com/g/p/-/merge_requests/96'
check "a done word in quotes or code is no claim" "0 0" "$a $(stop "$T")"
echo '{"state":"open","draft":true,"head":{"sha":"h8"}}' > "$FX/repos_o_r_pulls_8"
echo '{"check_runs":[{"name":"test","conclusion":"success"}]}' > "$FX/repos_o_r_commits_h8_check-runs"
tr_file $'A https://github.com/o/r/pull/7 már ready for review állapotban van.\n\nA https://github.com/o/r/pull/8 még vázlat.'
check "a claim about one PR is checked against that PR, not another linked draft" 0 "$(stop "$T")"
tr_file $'Ezek vannak még hátra:\n- https://github.com/o/r/pull/8 (vázlat):\n  1. a kész állapotú leírás átnézése.'
check "a done word past the opening sentence is no claim" 0 "$(stop "$T")"
tr_file 'All done: https://github.com/o/r/pull/8 is up.'
check "BLOCK: a claim about a draft PR" "2 1" "$(stop "$T") $(grep -c 'pull/8 (draft)' "$T/err")"
tr_file $'All done.\n\nhttps://github.com/o/r/pull/8 needs a look.'
check "BLOCK: an opening sentence calling the work done, naming no PR, is about every linked PR" 2 "$(stop "$T")"
echo '{"check_runs":[{"name":"test","conclusion":null}]}' > "$FX/repos_o_r_commits_h1_check-runs"
tr_file 'All done, https://github.com/o/r/pull/7 is ready for review.'
check "BLOCK: a PR whose checks are still running" 2 "$(stop "$T")"
check "agent-job lists jobs with the id file present" 0 "$(python3 "$R/bin/agent-job" list >/dev/null 2>&1; echo $?)"
# a gate review starts only on a draft that passed post-lint in its current form
mkdir -p "$T/drafts/lf"; printf 'Fixed in abc1234.\n' > "$T/drafts/lf/reply.md"
printf 'Review %s and write the verdict to %s/drafts/lf/reply.review.out; the last message is exactly CLEAN.\n' "$T/drafts/lf/reply.md" "$T" > "$T/drafts/lf/review-ticket.md"
check "BLOCK: a review of a draft with no post-lint record" 2 "$(launch "Execute $T/drafts/lf/review-ticket.md")"
printf 'x' > "$T/drafts/lf/reply.md.lint.sha"
check "BLOCK: a review of a draft with a stale post-lint record" 2 "$(launch "Execute $T/drafts/lf/review-ticket.md")"
python3 -c 'import hashlib,sys; print(hashlib.sha256(open(sys.argv[1],"rb").read()).hexdigest(), end="")' "$T/drafts/lf/reply.md" > "$T/drafts/lf/reply.md.lint.sha"
check "a review of a draft with a current post-lint record launches" 0 "$(launch "Execute $T/drafts/lf/review-ticket.md")"
python3 "$R/bin/agent-job" done "$T/drafts/lf/review-ticket.md" >/dev/null
printf 'thread' > "$T/drafts/lf/thread-context.md"
printf 'Check %s against %s by skills/writing/SKILL.md; write CLEAN or findings to %s/drafts/lf/reply.review.out.\n' "$T/drafts/lf/reply.md" "$T/drafts/lf/thread-context.md" "$T" > "$T/drafts/lf/check-r1.md"
check "a review naming <name>.review.out checks only <name>.md, not the thread record beside it" 0 "$(launch "Execute $T/drafts/lf/check-r1.md")"
python3 "$R/bin/agent-job" done "$T/drafts/lf/check-r1.md" >/dev/null
printf 'x' >> "$T/drafts/lf/reply.md"
check "BLOCK: that review once <name>.md changed after its lint" 2 "$(launch "Execute $T/drafts/lf/check-r1.md")"
python3 -c 'import hashlib,sys; print(hashlib.sha256(open(sys.argv[1],"rb").read()).hexdigest(), end="")' "$T/drafts/lf/reply.md" > "$T/drafts/lf/reply.md.lint.sha"
echo 'edited' >> "$T/drafts/lf/reply.md"
check "BLOCK: the same review after the draft was edited" 2 "$(launch "Execute $T/drafts/lf/review-ticket.md")"
python3 -c 'import hashlib,sys; print(hashlib.sha256(open(sys.argv[1],"rb").read()).hexdigest(), end="")' "$T/drafts/lf/reply.md" > "$T/drafts/lf/reply.md.lint.sha"
printf 'Ledger.\n' > "$T/drafts/lf/fresh.ledger.md"
printf 'Review the diff against the ledger %s, write the verdict to %s/drafts/lf/fresh.review.out; the last message is exactly CLEAN.\n' "$T/drafts/lf/fresh.ledger.md" "$T" > "$T/drafts/lf/review2-ticket.md"
check "a review naming a ledger and an output with no draft behind it launches; the unlinted draft its output is named after is refused" "0 2" "$(launch "Execute $T/drafts/lf/review2-ticket.md") $(printf 'x' >> "$T/drafts/lf/reply.md"; python3 "$R/bin/agent-job" done "$T/drafts/lf/review2-ticket.md" >/dev/null; printf 'Review %s against the ledger %s, write the verdict to %s/drafts/lf/reply.review.out; the last message is exactly CLEAN.\n' "$T/drafts/lf/reply.md" "$T/drafts/lf/fresh.ledger.md" "$T" > "$T/drafts/lf/review3-ticket.md"; launch "Execute $T/drafts/lf/review3-ticket.md")"
# the launch records the text the reviewer is handed, and a verdict an earlier launch left is set aside
L3="$T/drafts/lf/launch-r3.md"; printf 'Retitled the PR.\n' > "$T/drafts/lf/launch.md"; sha=$(sha256sum "$T/drafts/lf/launch.md" | cut -d' ' -f1); printf %s "$sha" > "$T/drafts/lf/launch.md.lint.sha"; echo CLEAN > "$T/drafts/lf/launch.review.out"
printf 'Review %s; write exactly CLEAN or the findings to %s/drafts/lf/launch.review.out.\n' "$T/drafts/lf/launch.md" "$T" > "$L3"
check "a review launch records the draft's sha256 and moves the earlier verdict to .prev" "0 $sha CLEAN no-out" "$(launch "Execute $L3") $(cut -d' ' -f1 "$T/drafts/lf/launch.review.out.launch") $(cat "$T/drafts/lf/launch.review.out.prev") $([ -e "$T/drafts/lf/launch.review.out" ] && echo out || echo no-out)"
check "BLOCK: a duplicate of that launch, its job still open, leaves the verdict its reviewer wrote in place" "2 CLEAN" "$(echo CLEAN > "$T/drafts/lf/launch.review.out"; launch "Execute $L3") $(cat "$T/drafts/lf/launch.review.out")"
python3 "$R/bin/agent-job" done "$L3" >/dev/null; echo x >> "$T/drafts/lf/launch.md"
printf 'Review %s; write exactly CLEAN or the findings to %s/drafts/lf/launch.review-r3.out.\n' "$T/drafts/lf/launch.md" "$T" > "$L3"
check "BLOCK: a round-3 output <name>.review-r3.out checks <name>.md's post-lint" 2 "$(launch "Execute $L3")"
printf 'A title\n' > "$T/drafts/lf/title.md"; sha256sum "$T/drafts/lf/title.md" | cut -d' ' -f1 | tr -d '\n' > "$T/drafts/lf/title.md.lint.sha"
printf 'Review %s and write exactly CLEAN or findings to %s/drafts/lf/title.out.\n' "$T/drafts/lf/title.md" "$T" > "$T/drafts/lf/title-ticket.md"
check "BLOCK: a review whose brief names a drafts/ output not named after its draft, naming the rename; <name>.review.out launches" "2 1 0" "$(launch_in "Execute $T/drafts/lf/title-ticket.md" | python3 "$R/hooks/pre-agent-dedupe.py" 2>"$T/err"; echo $?) $(grep -c 'name it <name>.review.out' "$T/err") $(printf 'Review %s and write exactly CLEAN or findings to %s/drafts/lf/title.review.out.\n' "$T/drafts/lf/title.md" "$T" > "$T/drafts/lf/title-ticket2.md"; launch "Execute $T/drafts/lf/title-ticket2.md")"
python3 "$R/bin/agent-job" done "$T/drafts/lf/title-ticket2.md" >/dev/null
CT="$T/drafts/ctx"; mkdir -p "$CT"; printf 'A title\n' > "$CT/title.md"; sha256sum "$CT/title.md" | cut -d' ' -f1 | tr -d '\n' > "$CT/title.md.lint.sha"; echo 'R1.1 should: old' > "$CT/title.review-small-r1.out"; echo CLEAN > "$CT/title.review-r3.out"
printf 'Review %s, reading the earlier verdicts %s and %s; write exactly CLEAN or the findings.\n' "$CT/title.md" "$CT/title.review-small-r1.out" "$CT/title.review-r3.out" > "$CT/ticket.md"
check "a review whose task names its output (output to <out>) and whose brief cites earlier verdicts launches, recording only that output and leaving the cited files" "0 launch none none R1.1 should: old CLEAN" "$(launch "Execute $CT/ticket.md; output to $CT/title.review.out") $([ -e "$CT/title.review.out.launch" ] && echo launch || echo none) $(ls "$CT"/title.review-small-r1.out.* "$CT"/title.review-r3.out.* 2>/dev/null | wc -l | sed 's/^0$/none/') $([ -e "$CT/title.review-r3.out.prev" ] && echo prev || echo none) $(cat "$CT/title.review-small-r1.out") $(cat "$CT/title.review-r3.out")"
python3 "$R/bin/agent-job" done "$CT/ticket.md" >/dev/null
check "BLOCK: a review whose task names a drafts/ output not named after its draft (output to drafts/title.out), naming the rename" "2 1" "$(launch_in "Execute $CT/ticket.md; output to $CT/title.out" | python3 "$R/hooks/pre-agent-dedupe.py" 2>"$T/err"; echo $?) $(grep -c 'name it <name>.review.out' "$T/err")"
HT="$HOME/drafts/tilde"; mkdir -p "$HT"; printf 'A title\n' > "$HT/title.md"; sha256sum "$HT/title.md" | cut -d' ' -f1 | tr -d '\n' > "$HT/title.md.lint.sha"; printf 'Review %s; write exactly CLEAN or the findings.\n' "$HT/title.md" > "$HT/ticket.md"
check "a review whose task names its output under ~/ (output to ~/…/title.review.out) records the launch at the expanded path" "0 launch" "$(launch "Execute $HT/ticket.md; output to ~/drafts/tilde/title.review.out") $([ -e "$HT/title.review.out.launch" ] && echo launch || echo none)"
python3 "$R/bin/agent-job" done "$HT/ticket.md" >/dev/null
# ---------- pr-steps: a shape record is a real pass ----------
G="$T/prs"; mkdir -p "$G"; git -C "$G" init -q; git -C "$G" -c user.name=t -c user.email=t@t commit -q --allow-empty -m a
prs() { (cd "$G" && bash "$R/bin/pr-steps" "$@" >/dev/null 2>&1; echo $?); }
printf '# Loop B fix log\nfixed the README\n' > "$T/fixlog.md"
std() { for f in "$@"; do { echo '## Standards read'; bash "$R/bin/pr-steps" standards; echo '## Report'; cat "$f"; } > "$f.s" && mv "$f.s" "$f"; done; }
printf '\n\n' > "$T/blank.md"; check "BLOCK: an output of blank lines, saying what it lacks" 1 "$(cd "$G" && bash "$R/bin/pr-steps" verify "$T/blank.md" 2>&1 | grep -c 'does not end with a line NO BUGS')"
# a round 2 that isn't clean records with the loop's ledger closing it: every finding fixed on HEAD, declined or listed, no blocker open
GL="$T/prl"; git init -q -b main "$GL"; gl() { git -C "$GL" -c user.name=t -c user.email=t@t "$@"; }; gl commit -q --allow-empty -m a; ON=$(gl rev-parse --short HEAD)
gl checkout -q -b side; gl commit -q --allow-empty -m off; OFF=$(gl rev-parse --short HEAD); gl checkout -q main; gl commit -q --allow-empty -m b
printf 'R2.1 should: the parser drops a field\n' > "$T/r2.md"; std "$T/r2.md"
LR="$T/r2.md"; led() { printf '%s\n' "$@" > "$T/led.md"; (cd "$GL" && bash "$R/bin/pr-steps" verify "$LR" --ledger "$T/led.md" >/dev/null 2>"$T/err"; echo $?); }
check "pr-steps verify: BLOCK a round-2 report without NO BUGS with no ledger, a round-1 ledger, a blocker left open, a fix not on HEAD; a ledger closing it records" "1 1 1 1 1 1 1 0" \
  "$(cd "$GL" && bash "$R/bin/pr-steps" verify "$T/r2.md" >/dev/null 2>&1; echo $?) $(led 'R1.1 should listed: the PR body notes') $(grep -c 'closes round 1' "$T/err") $(led 'R2.1 blocker listed: the PR body notes') $(grep -c 'open blocker' "$T/err") $(led "R2.1 should fixed in $OFF") $(grep -c "$OFF is not in HEAD" "$T/err") $(led "R1.1 blocker fixed in $ON" 'R2.1 should listed: the PR body notes' 'R2.2 nit declined: wording')"
cp "$T/r2.md" "$T/r2b.md"; LR="$T/r2b.md" # r2.md is recorded on this head above
check "pr-steps verify: BLOCK a round 2 carrying only round-1 findings without a 'Round: 2' line, or with a carried finding left open; with the line it records" "1 1 1 1 0" \
  "$(led 'R1.1 should listed: the report') $(grep -c 'closes round 1' "$T/err") $(led 'Round: 2' 'R1.1 should disputed: x' 'R2.1 nit declined: y') $(grep -c 'R1.1 should disputed: x  <- not fixed' "$T/err") $(led 'Round: 2' 'R1.1 should listed: the report')"
cp "$T/r2.md" "$T/r2c.md"; LR="$T/r2c.md"
check "BLOCK: pr-steps verify with a code loop's blocker closed as fixed in r3, which only a post's ledger takes" "1 1" "$(led 'Round: 3' 'R2.1 blocker fixed in r3') $(grep -c 'open blocker' "$T/err")"
# a finding on a post's draft closes as `fixed in <draft>.md` (relative to the ledger) while gate-pass's record holds the draft's text
mkdir -p "$T/d"; printf 'body\n' > "$T/d/b.md"; cp "$T/r2.md" "$T/r2d.md"; LR="$T/r2d.md"
check "BLOCK: a finding fixed in a draft with no gate, a draft edited after its gate, a missing draft; gated, it records" "1 1 1 1 1 0" \
  "$(led 'R2.1 blocker fixed in d/b.md') $(grep -c 'd/b.md has no gate-pass record' "$T/err") $(sha256sum "$T/d/b.md" | cut -d' ' -f1 > "$T/d/b.md.gate"; echo more >> "$T/d/b.md"; led 'R2.1 blocker fixed in d/b.md') $(grep -c 'has no gate-pass record of its current text' "$T/err") $(led 'R2.1 should fixed in d/gone.md') $(sha256sum "$T/d/b.md" | cut -d' ' -f1 > "$T/d/b.md.gate"; led 'R2.1 blocker fixed in d/b.md')"
printf 'Maintainer: nitedani\nR1.1 blocker: the body claims too much\nMERGE AS IS: no\n' > "$T/frl.md"; std "$T/frl.md"; printf 'Round: 2\nR1.1 blocker fixed in d/b.md\n' > "$T/frl.ledger.md"
check "pr-steps fresh: a body finding fixed in the gated pr-body.md records a report without a yes" 0 "$(cd "$GL" && bash "$R/bin/pr-steps" fresh "$T/frl.md" --ledger "$T/frl.ledger.md" >/dev/null 2>&1; echo $?)"
pl() { printf '%s\n' "$@" > "$T/pl.md"; (cd "$GL" && python3 "$R/hooks/ledger.py" --post "$T/pl.md" 2>/dev/null; echo $?); }
check "BLOCK: a post's own ledger (gate-pass --post) closing a finding by a gated draft, which only its confirming round closes" 1 "$(pl 'Round: 2' 'R1.1 blocker fixed in d/b.md')"
mkdir -p "$T/$ON"; printf 'body\n' > "$T/$ON/pr-body.md"; echo stale > "$T/$ON/pr-body.md.gate"
check "BLOCK: a draft named like a round or a sha (fixed in r3.md, <sha>.md, r3/pr-body.md, <sha>/pr-body.md) closes only through its gate; a sha or round ending a sentence (fixed in <sha>., fixed in r3.) closes" "1 1 1 1 0 0" \
  "$(pl 'Round: 3' 'R1.1 blocker fixed in r3.md') $(cp "$T/r2.md" "$T/r2e.md"; LR="$T/r2e.md"; led "R2.1 blocker fixed in $ON.md") $(pl 'Round: 3' 'R1.1 blocker fixed in r3/pr-body.md') $(LR="$T/r2e.md"; led "R2.1 blocker fixed in $ON/pr-body.md") $(pl 'Round: 3' 'R1.1 blocker fixed in r3.') $(cp "$T/r2.md" "$T/r2f.md"; LR="$T/r2f.md"; led "R2.1 blocker fixed in $ON.")"
# a claim the verifier lists as untested waits for a RULED line naming it, in round 2's ledger record as in a file ending NO BUGS (#190)
printf '## Dropped\nNone.\n## Untested claims\n\n- `src/panel.tsx`: // The question the page opened on takes the focus as it shows. — Chrome — no probe recorded — UNVERIFIED\n' > "$T/uc.md"; std "$T/uc.md"; LR="$T/uc.md"
{ cat "$T/uc.md"; echo 'RULED: src/panel.tsx: // The question the page opened on takes the focus as it shows.: listed: the PR body says no probe saw it'; } > "$T/uc1.md"
{ cat "$T/uc.md"; echo 'NO BUGS'; } > "$T/uc2.md"; sed 's/^NO BUGS$/NO LOOP B COMMITS/' "$T/uc2.md" > "$T/uc3.md"
check "BLOCK: pr-steps verify --ledger with an untested claim and no RULED line naming it, quoting it; a file ending NO BUGS, in verify and reverify; ruled, it records" "1 1 1 1 0" \
  "$(led 'Round: 2' "R1.1 blocker fixed in $ON") $(grep -c '^- `src/panel.tsx`: // The question' "$T/err") $(cd "$GL" && bash "$R/bin/pr-steps" verify "$T/uc2.md" >/dev/null 2>&1; echo $?) $(cd "$GL" && bash "$R/bin/pr-steps" reverify "$T/uc3.md" >/dev/null 2>&1; echo $?) $(LR="$T/uc1.md"; led 'Round: 2' "R1.1 blocker fixed in $ON")"
{ sed '/^RULED/d' "$T/uc1.md"; echo '- `src/panel.tsx`: // The answer picked keeps the focus. — Chrome — no probe recorded — UNVERIFIED'; grep '^RULED' "$T/uc1.md"; } > "$T/uc4.md"
check "BLOCK: a RULED line naming one untested claim leaves the same file's other claim unruled" 1 "$(cd "$GL" && bash "$R/bin/pr-steps" verify "$T/uc4.md" --ledger "$T/led.md" >/dev/null 2>&1; echo $?)"
{ sed '/^RULED/d; /^- `src/d' "$T/uc1.md"; printf -- '- `src/panel.tsx`: Focus stays — Chrome — no probe recorded — UNVERIFIED\n- `src/panel.tsx`: Focus stays after navigation — Chrome — no probe recorded — UNVERIFIED\nRULED: src/panel.tsx: Focus stays after navigation: listed: the PR body notes it\n'; } > "$T/uc5.md"
{ sed '/^RULED/d; /^- `src/d' "$T/uc1.md"; printf 'Focus stays — Chrome — no probe recorded — UNVERIFIED\n'; } > "$T/uc6.md"
{ cat "$T/uc6.md"; printf 'RULED: Focus stays: listed: the PR body notes it\nNO BUGS\n'; } > "$T/uc7.md"
{ sed '/^RULED/d; /^- `src/d' "$T/uc1.md"; printf 'Focus stays — Chrome — no probe — UNVERIFIED\nFocus stays: after navigation — Chrome — no probe — UNVERIFIED\nRULED: Focus stays: after navigation: listed: the body notes it\n'; } > "$T/uc8.md"
{ cat "$T/uc8.md"; echo 'RULED: Focus stays: listed: the body notes it'; } > "$T/uc9.md"
printf 'slice 1\n## Dropped\n- abort leaks: rare\n- abort leaks a listener: rare\nRULED: abort leaks a listener: no realistic usage\nNO BUGS\n' > "$T/vr21.md"; std "$T/vr21.md"
check "BLOCK: a ruling for a longer claim or candidate leaves the shorter one it starts with unruled; an unbulleted claim line needs a ruling too; ruled, a file ending NO BUGS records" "1 1 1 0" "$(LR="$T/uc5.md"; led 'Round: 2' "R1.1 blocker fixed in $ON") $(LR="$T/uc6.md"; led 'Round: 2' "R1.1 blocker fixed in $ON") $(prs verify "$T/vr21.md") $(cd "$GL" && bash "$R/bin/pr-steps" verify "$T/uc7.md" >/dev/null 2>&1; echo $?)"
check "BLOCK: a ruling rules one item, the longest name it starts with, so 'Focus stays: after navigation' leaves 'Focus stays' unruled; each ruled once, both record" "1 0" "$(LR="$T/uc8.md"; led 'Round: 2' "R1.1 blocker fixed in $ON") $(LR="$T/uc9.md"; led 'Round: 2' "R1.1 blocker fixed in $ON")"
check "BLOCK: a fix log recorded as the shape pass, saying what a pass needs" "1 1" "$(prs shape "$T/fixlog.md") $(cd "$G" && bash "$R/bin/pr-steps" shape "$T/fixlog.md" 2>&1 | grep -c "lacks the ✅ coverage list")"
# a ratings report in the form a session wrote for #3609 (one rating per item, a summary of the changed ones, no ✅ list) is told all it lacks
printf '## Files\n\n| # | File | Rating | Reason |\n|---|---|---|---|\n| 1 | `docs/headings.ts` | 9 | One entry, last. |\n| 8 | `packages/vike/package.json` | 6 | Refactor 1. |\n\n## Summary\n\n| Item | Old => new | Commit |\n|---|---|---|\n| File 8 `packages/vike/package.json` | 6 => 9 | f3e4b44bd4 |\n\nGates on f3e4b44bd4:\n- `pnpm run test:types` -> exit 0\n' > "$T/ratings.md"
check "BLOCK: a ratings report with no ✅ list, standards or CLEAN, naming each, and how a pass that changes nothing records" "1 1" "$(prs shape "$T/ratings.md") $(cd "$G" && bash "$R/bin/pr-steps" shape "$T/ratings.md" 2>&1 | grep -c "lacks the ✅ coverage list, '## Standards read', a last line CLEAN (mergeworthy delegate/shape.md). A pass that changes nothing is one too: it rates each item N ⇒ N and records on the unchanged head")"
printf '| `loader.ts` | new ⇒ 9 | abc | one step per hook |\n✅ loader.ts\n## Root cause\n- none\nPre-1.0 shims: none\n## 10-second pass\n- none\nCLEAN\n' > "$T/newpass.md"; std "$T/newpass.md"
GN="$T/prsn"; mkdir -p "$GN"; git -C "$GN" init -q; git -C "$GN" -c user.name=t -c user.email=t@t commit -q --allow-empty -m a
check "a pass rating only items it added (new ⇒ 9) records" 0 "$(cd "$GN" && bash "$R/bin/pr-steps" shape "$T/newpass.md" >/dev/null 2>&1; echo $?)"
# a pass rates one item per row and carries code §Root cause's section: each workaround's upstream link or '- none', and no pre-1.0 shims (#288)
psn() { (cd "$GN" && bash "$R/bin/pr-steps" shape "$1" >/dev/null 2>"$T/err"; echo $?); }
printf -- '- helperA, helperB (2 fns) - 8 => 8\n- ✅ a.ts\nCLEAN\n' > "$T/grp1.md"; std "$T/grp1.md"
printf '| `a`, `b` | 6 ⇒ 8 | x | why |\n✅ a\n## Root cause\n- none\nPre-1.0 shims: none\nCLEAN\n' > "$T/grp2.md"; std "$T/grp2.md"
check "BLOCK: a pass rating '(2 fns)' or two code spans in one row, quoting the row" "1 1 1 1" "$(psn "$T/grp1.md") $(grep -c '^- helperA, helperB (2 fns) - 8 => 8$' "$T/err") $(psn "$T/grp2.md") $(grep -c '^| `a`, `b` | 6 ⇒ 8 | x | why |$' "$T/err")"
printf '✅ a\nCLEAN\n' > "$T/rc0.md"; std "$T/rc0.md"
sed 's/^✅ a$/- `a` 6 ⇒ 8\n✅ a\n## Root cause\n- src\/x.ts:3 decodes the path twice\nPre-1.0 shims: none/' "$T/rc0.md" > "$T/rc2.md"
sed 's/^✅ a$/- `a` 6 ⇒ 8\n✅ a\n## Root cause\n- none\nPre-1.0 shims: kept the v0 alias/' "$T/rc0.md" > "$T/rc3.md"
sed 's/^✅ a$/- `a` 6 ⇒ 8\n✅ a/' "$T/rc0.md" > "$T/rc1.md"
check "BLOCK: a pass without '## Root cause', with a bullet carrying no link (quoting it), with 'Pre-1.0 shims:' other than none (quoting it)" "1 1 1 1 1 1" \
  "$(psn "$T/rc1.md") $(grep -c "has no '## Root cause'" "$T/err") $(psn "$T/rc2.md") $(grep -c '^- src/x.ts:3 decodes the path twice' "$T/err") $(psn "$T/rc3.md") $(grep -c "it has 'Pre-1.0 shims: kept the v0 alias'" "$T/err")"
sed 's/^✅ a$/- `thread_logs` in `hooks\/memory_file.py` 6 ⇒ 8\n✅ a\n## Root cause\n- `src\/x.ts:3` decodes the path twice: https:\/\/github.com\/o\/r\/issues\/1\nPre-1.0 shims: none\n## 10-second pass\n- none/' "$T/rc0.md" > "$T/rc4.md"
check "a pass rating an item 'in' a file, with a workaround's upstream link and no shims, records" 0 "$(psn "$T/rc4.md")"
sed 's/^✅ a$/| `x.ts`, `y.ts` | DELETE-NOW | dead |\n&/' "$T/rc4.md" > "$T/rc5.md"; sed 's/^✅ a$/| `x`, `y` | 8 ⇒ 9 | dead |\n&/' "$T/rc4.md" > "$T/rc6.md"
check "only a rating row is checked for grouping: a findings row naming two files records, a rated row naming two refuses" "0 1" "$(psn "$T/rc5.md") $(psn "$T/rc6.md")"
sed 's/^✅ a$/| `retention.ts:110–118`, `readFacts` | 8 ⇒ 9 | one |\n&/' "$T/rc4.md" > "$T/rc7.md"; sed 's/^✅ a$/| `x.ts`, `y.ts` | 8 ⇒ 9 | two |\n&/' "$T/rc4.md" > "$T/rc8.md"
check "a location span beside its one function is not a second item; two file spans are" "0 1" "$(psn "$T/rc7.md") $(psn "$T/rc8.md")"
sed 's/^✅ a$/| 3 | `a`, `b` | 6 ⇒ 8 | two |\n&/' "$T/rc4.md" > "$T/rc9.md"; sed 's/^✅ a$/- helperA, helperB - 8 => 8\n&/' "$T/rc4.md" > "$T/rc10.md"
sed 's/^✅ a$/| 3 | `a.ts` | 6 ⇒ 8 | one |\n- `readLog` cached offset, hit, partial line and session-ID branch 7 ⇒ 8\n&/' "$T/rc4.md" > "$T/rc11.md"
check "a number cell holds no names: the cell after it groups, and bare identifiers joined by ',' are several; one file after a number, or prose after one span, records" "1 1 0" "$(psn "$T/rc9.md") $(psn "$T/rc10.md") $(psn "$T/rc11.md")"
sed 's/^Pre-1.0 shims: none$/&\nnothing worth changing:\n- the loader reads at one altitude/' "$T/rc4.md" > "$T/rc12.md"; sed 's/^- `src\/x.ts:3`/see below\n&/' "$T/rc4.md" > "$T/rc13.md"
check "'## Root cause' ends at its first line that is no bullet or shims line: a bullet after it records, a shims line after it is missing from the section" "0 1" "$(psn "$T/rc12.md") $(psn "$T/rc13.md")"
sed 's/^✅ a$/- `cleanWorktrees` edits (`removedDeletedThreadIds`, `noteRemoved`) 8 ⇒ 8\n&/' "$T/rc4.md" > "$T/rc14.md"; sed 's/^✅ a$/- (`a`, `b`) 8 ⇒ 8\n&/' "$T/rc4.md" > "$T/rc15.md"
sed 's/^✅ a$/| R1.1 `d275727cbf`, then `63d965e052` and `36f7c77e7d` | 5 ⇒ 8 | closed |\n&/' "$T/rc4.md" > "$T/rc16.md"
check "spans in the parentheses after an item describe it and records, parentheses that are the whole item refuse; commit shas are references and record" "0 1 0" "$(psn "$T/rc14.md") $(psn "$T/rc15.md") $(psn "$T/rc16.md")"
sed 's/^✅ a$/| `wire.ts` nested `try`\/`catch` wrapper | 6 ⇒ removed |\n&/' "$T/rc4.md" > "$T/rc16k.md"; sed 's/^✅ a$/| `follow`\/`url` | 6 ⇒ 8 | two |\n&/' "$T/rc4.md" > "$T/rc16n.md"; sed 's/^✅ a$/| `async`\/`sync` | 6 ⇒ 8 | two |\n&/' "$T/rc4.md" > "$T/rc16m.md"
check "two reserved words joined by '/' are one construct and record (#330); two names, or a reserved word and a name, joined by '/' refuse" "0 1 1" "$(psn "$T/rc16k.md") $(psn "$T/rc16n.md") $(psn "$T/rc16m.md")"
sed 's/^✅ a$/| hooks\/guard.py | `proposal` + `check_finality` | 6 ⇒ 7 | two |\n&/' "$T/rc4.md" > "$T/rc17.md"; sed 's/^✅ a$/| helperA, helperB | 8 ⇒ 8 | two |\n&/' "$T/rc4.md" > "$T/rc18.md"
sed 's/^✅ a$/| hooks\/guard.py | `proposal` | 6 ⇒ 8 | one |\n&/' "$T/rc4.md" > "$T/rc19.md"
check "a table row's item is every cell before its rating: a function cell after a File cell groups, bare names in a spaced cell group; a File cell and one function records" "1 1 0" "$(psn "$T/rc17.md") $(psn "$T/rc18.md") $(psn "$T/rc19.md")"
sed 's/^✅ a$/- parse(), render() 6 ⇒ 8\n&/' "$T/rc4.md" > "$T/rc20.md"; sed 's/^✅ a$/- parse() 6 ⇒ 8\n- `loader` (3 lines) 6 ⇒ 8\n&/' "$T/rc4.md" > "$T/rc21.md"
check "names written with () group ('parse(), render()'); one such name, or a name with a note in parentheses, records" "1 0" "$(psn "$T/rc20.md") $(psn "$T/rc21.md")"
sed "s/^✅ a\$/> - Test callback 'a switch by hand records what the sessions re-read, as \`use\` and \`next\` make it; choosing the account in use records nothing': 7 ⇒ 8. Literal assertions.\n&/" "$T/rc4.md" > "$T/rc22.md"
sed 's/^✅ a$/| [inlines the state as it is: `$'"'"'` and `$\&` stay as written, and a name like a placeholder stays a name](\/x\/web.test.ts:395) | 8 ⇒ 8 | KEEP |\n&/' "$T/rc4.md" > "$T/rc23.md"
sed 's/^✅ a$/| [`a`, `b`](x.ts:3) | 8 ⇒ 8 | two |\n&/' "$T/rc4.md" > "$T/rc24.md"
sed 's/^✅ a$/| `web.test.ts:394` it: inlines the names as written, `a` and `b` stay names | 8 ⇒ 8 | one |\n&/' "$T/rc4.md" > "$T/rc25.md"
check "a quoted test title, one after 'it:' or a link whose text is a sentence names one item, its code spans and all; a link whose text is two code spans groups" "0 0 0 1" "$(psn "$T/rc22.md") $(psn "$T/rc23.md") $(psn "$T/rc25.md") $(psn "$T/rc24.md")"
sed 's/^✅ a$/Evidence: `loopA.md`, `review.md` and `reverify.md`. Overall shape **6\/10 ⇒ 7.5\/10**.\n&/' "$T/rc4.md" > "$T/rc26.md"; sed 's/^✅ a$/| `a`, `b` | 7\/10 ⇒ 9\/10 | two |\n&/' "$T/rc4.md" > "$T/rc27.md"
check "a prose line rating out of ten is the overall score and records beside its code spans; a table row rating out of ten still groups" "0 1" "$(psn "$T/rc26.md") $(psn "$T/rc27.md")"
# a carry of a head with two passes (one before a maintainer's ask, one after it) carries the latest
GC="$T/prsc"; mkdir -p "$GC"; git -C "$GC" init -q; git -C "$GC" -c user.name=t -c user.email=t@t commit -q --allow-empty -m a; GA=$(git -C "$GC" rev-parse HEAD)
printf '| `a.ts` | 6 ⇒ 7 | x | one |\n✅ a.ts\nCLEAN\n' > "$T/two-old.md"; printf '| `a.ts` | 7 ⇒ 9 | y | two |\n✅ a.ts\nCLEAN\n' > "$T/two-new.md"
printf 'shape %s 2026-10-15T07:00:00Z\nshape %s 2026-10-15T09:00:00Z\n' "$T/two-old.md" "$T/two-new.md" > "$HOME/.claude/pr-steps/$GA"
echo "2026-10-15T08:04:10Z ${GA:0:10} o/r#9 https://example.invalid/o/r/pull/9#issuecomment-8" > "$HOME/.claude/refactor-asks.txt"
printf 'x\n' > "$GC/f.md"; git -C "$GC" add f.md; git -C "$GC" -c user.name=t -c user.email=t@t commit -q -m b; printf 'carries the pass of %s: one docs line\n' "$GA" > "$T/carry-two.md"
check "a small follow-up carries the latest of two passes on a head, the one after the ask" 0 "$(cd "$GC" && bash "$R/bin/pr-steps" shape "$T/carry-two.md" >/dev/null 2>&1; echo $?)"
rm -f "$HOME/.claude/refactor-asks.txt" "$HOME/.claude/pr-steps/$GA"
printf '| express vike() | 5 ⇒ 8 | abc | named steps |\n✅ express vike()\n## Root cause\n- none\nPre-1.0 shims: none\n## 10-second pass\n- none\nCLEAN\n' > "$T/pass.md"; std "$T/pass.md"
printf '| express vike() | 5 ⇒ 8 | abc | named steps |\n✅ express vike()\nFIX src/a.ts:3 dead branch\n' > "$T/open.md"
printf '| express vike() | 5 ⇒ 8 | abc | named steps |\n| render() | 10 = | Unchanged since ratings17. |\n✅ express vike()\nCLEAN\n' > "$T/copied.md"
check "BLOCK: a re-rating that copies earlier ratings is not a pass, quoting the copied cell" "1 1" "$(prs shape "$T/copied.md") $(cd "$G" && bash "$R/bin/pr-steps" shape "$T/copied.md" 2>&1 | grep -c "rating is copied")"
check "BLOCK: a pass with findings left, not ending CLEAN" 1 "$(prs shape "$T/open.md")"
check "a pass with ratings and the ✅ list, ending CLEAN, records" 0 "$(prs shape "$T/pass.md")"
check "pr-steps loopb and refactor are gone, pointing at shape" "1 1" "$(prs loopb "$T/pass.md") $(prs refactor "$T/pass.md")"
A=$(git -C "$G" rev-parse HEAD); printf 'x\n' > "$G/f.md"; git -C "$G" add f.md; git -C "$G" -c user.name=t -c user.email=t@t commit -q -m b
printf 'carries the pass of %s: one docs line\n' "$A" > "$T/carry.md"
check "a small follow-up carries the earlier pass" 0 "$(prs shape "$T/carry.md")"
# a maintainer's ask for a refactor pass (the watcher's ~/.claude/refactor-asks.txt) after the carried pass needs a real pass, not a carry
printf 'y\n' > "$G/g.md"; git -C "$G" add g.md; git -C "$G" -c user.name=t -c user.email=t@t commit -q -m c
printf 'carries the pass of %s: one test line\n' "$A" > "$T/carry2.md"; cp "$T/carry2.md" "$T/carry3.md"
echo "$(date -u -d '-1 day' +%FT%TZ) ${A:0:10} o/r#5 https://example.invalid/o/r/pull/5#issuecomment-1" > "$HOME/.claude/refactor-asks.txt"
check "an ask older than the carried pass leaves the carry allowed" 0 "$(prs shape "$T/carry2.md")"
echo "$(date -u -d '+1 minute' +%FT%TZ) 0123456789 o/r#6 https://example.invalid/o/r/pull/6#issuecomment-3" >> "$HOME/.claude/refactor-asks.txt"; cp "$T/carry2.md" "$T/carry4.md"
check "an ask on another PR's branch (its head not in this history) leaves the carry allowed" 0 "$(prs shape "$T/carry4.md")"
echo "$(date -u -d '+1 minute' +%FT%TZ) ${A:0:10} o/r#5 https://example.invalid/o/r/pull/5#issuecomment-2" >> "$HOME/.claude/refactor-asks.txt"
check "BLOCK: an ask after the carried pass, on this branch: a carry is refused, naming the ask" "1 1" "$(prs shape "$T/carry3.md") $(cd "$G" && bash "$R/bin/pr-steps" shape "$T/carry3.md" 2>&1 | grep -c 'issuecomment-2 asks for a refactor pass')"
printf '| express vike() | 8 ⇒ 9 | def | one step per hook |\n✅ express vike()\n## Root cause\n- none\nPre-1.0 shims: none\n## 10-second pass\n- none\nCLEAN\n' > "$T/pass2.md"; std "$T/pass2.md"
check "after the ask, a real pass records" 0 "$(prs shape "$T/pass2.md")"
rm -f "$HOME/.claude/refactor-asks.txt"
printf 'NO BUGS\n' > "$T/vA.md"; std "$T/vA.md"; G_A=$A; (cd "$G" && git checkout -q "$G_A" && bash "$R/bin/pr-steps" verify "$T/vA.md" >/dev/null 2>&1; git checkout -q -); 
cp "$T/carry.md" "$T/carry-v.md"
check "a small follow-up carries an earlier head's Loop A" 0 "$(prs verify "$T/carry-v.md")"
cp "$T/carry.md" "$T/carry-f.md"
check "BLOCK: carrying a step the earlier head never recorded" 1 "$(prs fresh "$T/carry-f.md")"
mkdir -p "$G/dist"; seq 1 300 > "$G/dist/a.mjs"; git -C "$G" add dist; git -C "$G" -c user.name=t -c user.email=t@t commit -q -m bundle; cp "$T/carry.md" "$T/carry-d.md"
check "a committed build bundle (dist/) doesn't count against a carry" 0 "$(prs shape "$T/carry-d.md")"
seq 1 100 > "$G/big.md"; git -C "$G" add big.md; git -C "$G" -c user.name=t -c user.email=t@t commit -q -m c
printf 'carries the pass of %s: big change\n' "$A" > "$T/carry2.md"
check "BLOCK: carrying across more than 80 changed lines" 1 "$(prs shape "$T/carry2.md")"
# a carry holds for tests and docs: one line of code since the carried head runs the step, whichever step is carried
GK="$T/prsk"; mkdir -p "$GK"; git -C "$GK" init -q; git -C "$GK" -c user.name=t -c user.email=t@t commit -q --allow-empty -m a; KA=$(git -C "$GK" rev-parse HEAD)
printf 'verify %s 2026-10-15T07:00:00Z\nshape %s 2026-10-15T07:00:00Z\n' "$T/mv.md" "$T/pass.md" > "$HOME/.claude/pr-steps/$KA"; touch "$T/mv.md"
pk() { (cd "$GK" && bash "$R/bin/pr-steps" "$1" "$2" 2>&1 >/dev/null; echo "exit $?"); }
printf 'carries the pass of %s: tests\n' "$KA" | tee "$T/ck1.md" "$T/ck2.md" "$T/ck3.md" "$T/ck4.md" >/dev/null
mkdir -p "$GK/tests" "$GK/docs"; echo t > "$GK/tests/a.sh"; echo d > "$GK/docs/a.md"; git -C "$GK" add tests docs; git -C "$GK" -c user.name=t -c user.email=t@t commit -q -m tests
check "a follow-up only in tests and .md files carries the verify and shape records" "exit 0 exit 0" "$(pk verify "$T/ck1.md") $(pk shape "$T/ck2.md")"
echo h > "$GK/helló.md"; git -C "$GK" add .; git -C "$GK" -c user.name=t -c user.email=t@t commit -q -m accent; cp "$T/ck1.md" "$T/ck5.md"
check "a change in a .md whose name git would quote carries" "exit 0" "$(pk verify "$T/ck5.md")"
git -C "$GK" config diff.noprefix true; echo t > "$GK/tests/b.sh"; git -C "$GK" add tests; git -C "$GK" -c user.name=t -c user.email=t@t commit -q -m noprefix; cp "$T/ck1.md" "$T/ck6.md"
check "with diff.noprefix set, a test-only follow-up carries" "exit 0" "$(pk verify "$T/ck6.md")"; git -C "$GK" config --unset diff.noprefix
echo c > "$GK/app.ts"; git -C "$GK" add app.ts; git -C "$GK" -c user.name=t -c user.email=t@t commit -q -m code
check "BLOCK: one line of code since the carried head: verify and shape are refused, naming the file and saying to run the step" "1 1 1 1" "$(pk verify "$T/ck3.md" | tail -n1 | cut -d' ' -f2) $(pk verify "$T/ck3.md" | grep -c 'app.ts changed since .*run the verify step again') $(pk shape "$T/ck4.md" | tail -n1 | cut -d' ' -f2) $(pk shape "$T/ck4.md" | grep -c 'app.ts changed since .*run the shape step again')"
# a clean merge of the base brings in other people's lines: the PR's own patch is unchanged, so its pass carries
MB="$T/mbase.git"; MG="$T/mclone"; git init -q --bare -b main "$MB"; git clone -q "$MB" "$MG" 2>/dev/null
gc() { git -C "$MG" -c user.name=t -c user.email=t@t "$@"; }
echo a > "$MG/a"; gc add a; gc commit -q -m base; gc push -q origin main; gc remote set-head origin main >/dev/null
gc checkout -q -b fix; echo fix > "$MG/f"; gc add f; gc commit -q -m fix; MA=$(git -C "$MG" rev-parse HEAD)
mkdir -p "$HOME/.claude/pr-steps"; echo "verify $T/mv.md" >> "$HOME/.claude/pr-steps/$MA"
gc checkout -q main; seq 1 200 > "$MG/other"; gc add other; gc commit -q -m other; gc push -q origin main; gc checkout -q fix; gc merge -q --no-edit main
printf 'carries the pass of %s: merged main\n' "$MA" > "$T/carry-m.md"
check "a clean merge of the base (200 lines, none the PR's) carries the earlier head's Loop A" 0 "$( (cd "$MG" && bash "$R/bin/pr-steps" verify "$T/carry-m.md" >/dev/null 2>&1; echo $?) )"
printf 'one\ntwo\n' > "$MG/f.md"; gc add f.md; gc commit -q -m follow-up; cp "$T/carry-m.md" "$T/carry-m2.md"
check "the merge and a 2-line follow-up after it carry: only the follow-up counts" 0 "$( (cd "$MG" && bash "$R/bin/pr-steps" verify "$T/carry-m2.md" >/dev/null 2>&1; echo $?) )"
# a clean merge that shifts the PR's code lines leaves HEAD equal to the replay: not one code line counts
gc checkout -q main; seq 1 20 > "$MG/code.ts"; gc add code.ts; gc commit -q -m code; gc push -q origin main
gc checkout -q -b fix4 main; sed -i 's/^15$/pr/' "$MG/code.ts"; gc commit -qam fix4; MD=$(git -C "$MG" rev-parse HEAD); echo "verify $T/mv.md" >> "$HOME/.claude/pr-steps/$MD"
gc checkout -q main; sed -i -e '1i top' -e 's/^5$/base/' "$MG/code.ts"; gc commit -qam moved; gc push -q origin main; gc checkout -q fix4; gc merge -q --no-edit main
printf 'carries the pass of %s: merged main\n' "$MD" | tee "$T/carry-m6.md" "$T/carry-m7.md" >/dev/null
check "a merge of the base far from the PR's code lines, moving them, carries" 0 "$( (cd "$MG" && bash "$R/bin/pr-steps" verify "$T/carry-m6.md" >/dev/null 2>&1; echo $?) )"
gc checkout -q main; sed -i 's/^13$/base/' "$MG/code.ts"; gc commit -qam beside; gc push -q origin main; gc checkout -q fix4; gc merge -q --no-edit main
check "a merge that changes a line beside the PR's own and replays clean carries: HEAD is the replay, no one wrote a line" 0 "$( (cd "$MG" && bash "$R/bin/pr-steps" verify "$T/carry-m7.md" >/dev/null 2>&1; echo $?) )"
# a reviewed line moved past an unchanged one is the same added text doing something else
gc checkout -q main; printf 'def f():\n    return\n' > "$MG/app.py"; gc add app.py; gc commit -q -m app; gc push -q origin main
gc checkout -q -b fix5 main; printf 'def f():\n    print("reviewed")\n    return\n' > "$MG/app.py"; gc commit -qam fix5; ME=$(git -C "$MG" rev-parse HEAD); echo "verify $T/mv.md" >> "$HOME/.claude/pr-steps/$ME"
printf 'def f():\n    return\n    print("reviewed")\n' > "$MG/app.py"; gc commit -qam moved; printf 'carries the pass of %s: moved\n' "$ME" > "$T/carry-m8.md"
check "BLOCK: a reviewed line moved past a return: the carry is refused, naming the file" "1 1" "$( (cd "$MG" && bash "$R/bin/pr-steps" verify "$T/carry-m8.md" >/dev/null 2>&1; echo $?) ) $( (cd "$MG" && bash "$R/bin/pr-steps" verify "$T/carry-m8.md" 2>&1 >/dev/null) | grep -c 'app.py changed since')"
# the same edit moved to a function with the same nearby lines: only the whole tree tells them apart
FN='    a = 1\n    b = 2\n    c = 3\n    ok = False\n    d = 4\n    e = 5\n    f = 6\n'
gc checkout -q main; printf "def x():\n$FN\ndef y():\n$FN" > "$MG/fn.py"; gc add fn.py; gc commit -q -m fn; gc push -q origin main
gc checkout -q -b fix6 main; printf "def x():\n${FN/False/True}\ndef y():\n$FN" > "$MG/fn.py"; gc commit -qam fix6; MF=$(git -C "$MG" rev-parse HEAD); echo "verify $T/mv.md" >> "$HOME/.claude/pr-steps/$MF"
printf "def x():\n$FN\ndef y():\n${FN/False/True}" > "$MG/fn.py"; gc commit -qam moved; printf 'carries the pass of %s: moved\n' "$MF" > "$T/carry-m9.md"
check "BLOCK: an edit moved between two functions with identical nearby lines" 1 "$( (cd "$MG" && bash "$R/bin/pr-steps" verify "$T/carry-m9.md" >/dev/null 2>&1; echo $?) )"
# a change with no line in it: a mode, an empty code file
gc checkout -q -b fix8 main; MM=$(git -C "$MG" rev-parse HEAD); echo "verify $T/mv.md" >> "$HOME/.claude/pr-steps/$MM"; chmod +x "$MG/fn.py"; gc commit -qam mode; printf 'carries the pass of %s: mode\n' "$MM" | tee "$T/carry-m10.md" "$T/carry-m11.md" >/dev/null
check "BLOCK: a mode change of a code file" 1 "$( (cd "$MG" && bash "$R/bin/pr-steps" verify "$T/carry-m10.md" >/dev/null 2>&1; echo $?) )"
gc checkout -q -b fix9 "$MM"; : > "$MG/empty.ts"; gc add empty.ts; gc commit -q -m empty
check "BLOCK: an empty code file added" 1 "$( (cd "$MG" && bash "$R/bin/pr-steps" verify "$T/carry-m11.md" >/dev/null 2>&1; echo $?) )"
# a resolution in a code file differs from the replay's conflict markers, even one that keeps the PR's change
gc checkout -q main; echo a > "$MG/cf.ts"; gc add cf.ts; gc commit -q -m cf; gc push -q origin main
gc checkout -q -b fix7 main; echo pr > "$MG/cf.ts"; gc commit -qam fix7; MH=$(git -C "$MG" rev-parse HEAD); echo "verify $T/mv.md" >> "$HOME/.claude/pr-steps/$MH"
gc checkout -q main; echo base > "$MG/cf.ts"; gc commit -qam base-cf; gc push -q origin main; gc checkout -q fix7
gc merge -q --no-edit main >/dev/null 2>&1; echo pr > "$MG/cf.ts"; gc commit -qam resolved; printf 'carries the pass of %s: merged main\n' "$MH" > "$T/carry-m12.md"
check "BLOCK: a conflict in a code file, resolved to the PR's own change" 1 "$( (cd "$MG" && bash "$R/bin/pr-steps" verify "$T/carry-m12.md" >/dev/null 2>&1; echo $?) )"
# a conflict in a doc counts its region, not the base's 200 lines
gc checkout -q main; echo a > "$MG/n.md"; gc add n.md; gc commit -q -m n; gc push -q origin main
gc checkout -q -b fix3 main; echo pr > "$MG/n.md"; gc commit -qam fix3; MC=$(git -C "$MG" rev-parse HEAD); echo "verify $T/mv.md" >> "$HOME/.claude/pr-steps/$MC"
gc checkout -q main; echo base > "$MG/n.md"; seq 1 200 > "$MG/other2"; gc add -A; gc commit -q -m other2; gc push -q origin main; gc checkout -q fix3
gc merge -q --no-edit main >/dev/null 2>&1; echo pr > "$MG/n.md"; gc commit -qam resolved; printf 'carries the pass of %s: merged main\n' "$MC" > "$T/carry-m3.md"
check "a merge that conflicts in a doc and resolves to the PR's own change (the base's 200 lines aside) carries" 0 "$( (cd "$MG" && bash "$R/bin/pr-steps" verify "$T/carry-m3.md" >/dev/null 2>&1; echo $?) )"
seq 1 100 >> "$MG/n.md"; gc commit -qam 'a larger resolution'; cp "$T/carry-m3.md" "$T/carry-m5.md"
check "BLOCK: a resolution in a doc past 80 lines counts" 1 "$( (cd "$MG" && bash "$R/bin/pr-steps" verify "$T/carry-m5.md" >/dev/null 2>&1; echo $?) )"
# a stacked PR's carry is measured against its own base: a merge of its parent brings in the parent's lines, not the PR's
gc checkout -q -b parent main; echo p > "$MG/p"; gc add p; gc commit -q -m parent; gc push -q origin parent
gc checkout -q -b child; echo c > "$MG/c"; gc add c; gc commit -q -m child; MS=$(git -C "$MG" rev-parse HEAD); echo "verify $T/mv.md" >> "$HOME/.claude/pr-steps/$MS"
gc checkout -q parent; seq 1 200 > "$MG/p"; gc commit -qam parent2; gc push -q origin parent; gc checkout -q child; gc merge -q --no-edit origin/parent
printf 'carries the pass of %s: merged parent\n' "$MS" > "$T/carry-m4.md"; echo parent > "$FX/pr_view_current"
check "a stacked PR's merge of its parent branch (200 lines) carries the earlier head's Loop A" 0 "$( (cd "$MG" && bash "$R/bin/pr-steps" verify "$T/carry-m4.md" >/dev/null 2>&1; echo $?) )"
rm "$FX/pr_view_current"
# a squash of a branch the PR merged: git's merge base is the old main, so the replay conflicts; the carry replays from the commit of the head that a merged PR's head shares with it
SB="$T/sbase.git"; SG="$T/sclone"; git init -q --bare -b main "$SB"; git clone -q "$SB" "$SG" 2>/dev/null
sc() { git -C "$SG" -c user.name=t -c user.email=t@t "$@"; }
sk() { printf 'carries the pass of %s: merged main\n' "$1" > "$T/sk-$2.md"; (cd "$SG" && bash "$R/bin/pr-steps" verify "$T/sk-$2.md" >/dev/null 2>&1; echo $?); }
seq 1 50 > "$SG/app.ts"; seq 1 50 > "$SG/z.ts"; sc add -A; sc commit -q -m base; sc push -q origin main; sc remote set-head origin main >/dev/null
sc checkout -q -b p25; seq 1 120 > "$SG/lib.ts"; sc add -A; sc commit -q -m p25; P25=$(git -C "$SG" rev-parse HEAD)
sc checkout -q -b p26 main; sc merge -q --no-edit p25; sed -i 's/^60$/p26/' "$SG/lib.ts"; sc commit -qam p26; SA=$(git -C "$SG" rev-parse HEAD); echo "verify $T/mv.md" >> "$HOME/.claude/pr-steps/$SA"
sc checkout -q main; sc merge -q --squash p25; sc commit -q -m 'p25 (#25)'; sc push -q origin main
sc checkout -q p26; sc merge -q --no-edit main >/dev/null 2>&1; sc checkout -q --ours -- .; sc add -A; sc commit -q --no-edit
echo "$P25" > "$FX/pr_list_"
check "a merge of main after the squash of a branch the PR merged, tree unchanged, carries (#251)" 0 "$(sk "$SA" s1)"
check "BLOCK: the same carry with gh failing is refused: no merged PR's head to replay from" 1 "$(GH_STUB_403=1 sk "$SA" s2)"
# a git without merge-tree's --merge-base (2.43) replays as before: the unchanged-tree carry of #251 is refused, not compared with the bare old head
mkdir -p "$T/shim"; printf '#!/bin/bash\ncase " $* " in *" merge-tree "*) echo "$*" >> "$T/merge-tree.log";; esac\ncase " $* " in *" merge-tree "*" --merge-base="*) exit 129;; esac\nexec %s "$@"\n' "$(command -v git)" > "$T/shim/git"; chmod +x "$T/shim/git"
check "BLOCK: a git that rejects --merge-base refuses the #251 carry as cd254f8 did" 1 "$(PATH="$T/shim:$PATH" sk "$SA" s2b)"
sc checkout -q main; sed -i 's/^5$/other/' "$SG/z.ts"; sc commit -qam other; sc push -q origin main; sc checkout -q p26; sc merge -q --no-edit main >/dev/null 2>&1
check "main moving on after the squash, merged in, carries" 0 "$(sk "$SA" s3)"
sc checkout -q -b q25 main; seq 1 90 > "$SG/q.ts"; sc add -A; sc commit -q -m q25
sc checkout -q -b q26 main; sc merge -q --no-edit q25; sed -i 's/^40$/q26/' "$SG/q.ts"; sc commit -qam q26; SQ=$(git -C "$SG" rev-parse HEAD); echo "verify $T/mv.md" >> "$HOME/.claude/pr-steps/$SQ"
sc checkout -q q25; sed -i 's/^80$/q25more/' "$SG/q.ts"; sc commit -qam more; git -C "$SG" rev-parse HEAD > "$FX/pr_list_"
sc checkout -q main; sc merge -q --squash q25; sc commit -q -m 'q25 (#27)'; sc push -q origin main
sc checkout -q q26; sc merge -q --no-edit main >/dev/null 2>&1 || { sc checkout -q --theirs -- q.ts; sed -i 's/^40$/q26/' "$SG/q.ts"; sc add -A; sc commit -q --no-edit; }
check "the merged sibling having grown a commit after the PR merged it carries" 0 "$(sk "$SQ" s4)"
# a merge that reverts what main fixed leaves the tree unchanged, and the replay from a merged head must not hide it
sc checkout -q -b r1 main; echo pr > "$SG/r.md"; sc add -A; sc commit -q -m r1; SR=$(git -C "$SG" rev-parse HEAD); echo "verify $T/mv.md" >> "$HOME/.claude/pr-steps/$SR"
sc checkout -q main; sed -i 's/^7$/fix/' "$SG/app.ts"; sc commit -qam fix; sc push -q origin main; sc checkout -q r1; sc merge -q -s ours --no-edit main
check "BLOCK: a merge with -s ours that reverts main's fix is refused" 1 "$(sk "$SR" s5)"
# a PR with its own guard, cherry-picking a main commit, drops the guard in the merge of main: the merged head of main's commit is no replay point
sc checkout -q -b c1 main; sed -i 's/^20$/guard2/' "$SG/z.ts"; sc commit -qam guard2
sc checkout -q main; seq 1 200 > "$SG/big.ts"; sc add -A; sc commit -q -m big; sc push -q origin main; SF=$(git -C "$SG" rev-parse HEAD); echo "$SF" > "$FX/pr_list_"
sc checkout -q c1; sc cherry-pick "$SF" >/dev/null; SV=$(git -C "$SG" rev-parse HEAD); echo "verify $T/mv.md" >> "$HOME/.claude/pr-steps/$SV"
sc merge -q --no-edit main >/dev/null 2>&1; sed -i 's/^guard2$/20/' "$SG/z.ts"; sc commit -qam dropguard
check "BLOCK: a merge of main dropping the PR's own guard after a cherry-pick of a main commit is refused" 1 "$(sk "$SV" s6)"
rm "$FX/pr_list_"
# a PR merged into another branch says nothing about this PR's base: its head is no replay point, though it holds the reviewed head
OG="$T/obase.git"; OC="$T/oclone"; git init -q --bare -b main "$OG"; git clone -q "$OG" "$OC" 2>/dev/null; oc() { git -C "$OC" -c user.name=t -c user.email=t@t "$@"; }
echo g > "$OC/guard.ts"; oc add -A; oc commit -q -m base; oc push -q origin main; oc remote set-head origin main >/dev/null
oc checkout -q -b topic; echo guard2 > "$OC/guard.ts"; seq 1 200 > "$OC/big.ts"; oc add -A; oc commit -q -m topic; OA=$(git -C "$OC" rev-parse HEAD); echo "verify $T/mv.md" >> "$HOME/.claude/pr-steps/$OA"
oc checkout -q -b beyond; echo more > "$OC/more.ts"; oc add -A; oc commit -q -m beyond; git -C "$OC" rev-parse HEAD | tee "$FX/pr_list_" > "$FX/pr_list__base_topic"; : > "$FX/pr_list__base_main"
oc checkout -q main; seq 1 200 > "$OC/big.ts"; oc add -A; oc commit -q -m big; oc push -q origin main
oc checkout -q topic; oc merge -q --no-edit main >/dev/null 2>&1; echo g > "$OC/guard.ts"; oc commit -q -am dropguard; printf 'carries the pass of %s: merged main\n' "$OA" > "$T/ok.md"
check "BLOCK: a carry is refused when only a PR merged into another branch holds the reviewed head, naming the guard it lost" "1 1" "$( (cd "$OC" && bash "$R/bin/pr-steps" verify "$T/ok.md" >/dev/null 2>&1; echo $?) ) $( (cd "$OC" && bash "$R/bin/pr-steps" verify "$T/ok.md" 2>&1 >/dev/null) | grep -c 'guard.ts changed')"
rm "$FX/pr_list_" "$FX/pr_list__base_topic" "$FX/pr_list__base_main"
# a modify/delete conflict written into the tree without markers: keeping main's file over the PR's reviewed deletion is a change
DG="$T/dclone"; git init -q -b main "$DG"; dc() { git -C "$DG" -c user.name=t -c user.email=t@t "$@"; }
seq 1 20 > "$DG/f.ts"; dc add -A; dc commit -q -m base; dc checkout -q -b gone; dc rm -q f.ts; dc commit -q -m gone; DA=$(git -C "$DG" rev-parse HEAD); echo "verify $T/mv.md" >> "$HOME/.claude/pr-steps/$DA"
dc checkout -q main; sed -i 's/^3$/main/' "$DG/f.ts"; dc commit -q -am main; dc update-ref refs/remotes/origin/main main; dc symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
dc checkout -q gone; dc merge -q --no-edit main >/dev/null 2>&1; dc checkout -q main -- f.ts; dc add -A; dc commit -q --no-edit; printf 'carries the pass of %s: merged main\n' "$DA" > "$T/dk.md"
check "BLOCK: a merge keeping main's file over the reviewed deletion is refused, naming the file" "1 1" "$( (cd "$DG" && bash "$R/bin/pr-steps" verify "$T/dk.md" >/dev/null 2>&1; echo $?) ) $( (cd "$DG" && bash "$R/bin/pr-steps" verify "$T/dk.md" 2>&1 >/dev/null) | grep -c 'f.ts changed since')"
# the same conflict in a linguist-generated file is build output, which no carry counts
DH="$T/hclone"; git init -q -b main "$DH"; dh() { git -C "$DH" -c user.name=t -c user.email=t@t "$@"; }
seq 1 20 > "$DH/f.ts"; printf 'f.ts linguist-generated\n' > "$DH/.gitattributes"; dh add -A; dh commit -q -m base; dh checkout -q -b gone; dh rm -q f.ts; dh commit -q -m gone; DB=$(git -C "$DH" rev-parse HEAD); echo "verify $T/mv.md" >> "$HOME/.claude/pr-steps/$DB"
dh checkout -q main; sed -i 's/^3$/main/' "$DH/f.ts"; dh commit -q -am main; dh update-ref refs/remotes/origin/main main; dh symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
dh checkout -q gone; dh merge -q --no-edit main >/dev/null 2>&1; dh checkout -q main -- f.ts; dh add -A; dh commit -q --no-edit; printf 'carries the pass of %s: merged main\n' "$DB" > "$T/hk.md"
check "a merge keeping main's generated file over its deletion carries" 0 "$( (cd "$DH" && bash "$R/bin/pr-steps" verify "$T/hk.md" >/dev/null 2>&1; echo $?) )"
# a criss-cross merge has two merge bases, which git merges itself: the replay leaves them to git unless a merged PR's head replaces them
XG="$T/xclone"; git init -q -b main "$XG"; xc() { git -C "$XG" -c user.name=t -c user.email=t@t "$@"; }; xl() { seq 1 120 | sed "5,104s/.*/$1/"; }
seq 1 120 > "$XG/f.md"; xc add f.md; xc commit -q -m x; xc checkout -q -b a1; xl a > "$XG/f.md"; GIT_COMMITTER_DATE='2099-01-02T00:00:00Z' xc commit -q -am a1; xc checkout -q main; xc checkout -q -b b1; xl b > "$XG/f.md"; xc commit -q -am b1
xc checkout -q -b a a1; xc merge -q --no-commit b1 >/dev/null 2>&1; xl a > "$XG/f.md"; xc add -A; xc commit -q -m am
xc checkout -q -b b b1; xc merge -q --no-commit a1 >/dev/null 2>&1; xl a > "$XG/f.md"; xc add -A; xc commit -q -m bm
xc checkout -q a; sed -i 's/^4$/A4/' "$XG/f.md"; xc commit -q -am A; XA=$(git -C "$XG" rev-parse HEAD); echo "verify $T/mv.md" >> "$HOME/.claude/pr-steps/$XA"
xc checkout -q b; sed -i 's/^110$/B110/' "$XG/f.md"; xc commit -q -am B; xc update-ref refs/remotes/origin/main b; xc symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
xc checkout -q a; xc reset -q --hard "$(xc commit-tree -p "$XA" -p b -m merged "$(git -C "$XG" merge-tree --write-tree "$(git -C "$XG" rev-parse b)" "$XA" | sed -n 1p)")"
printf 'carries the pass of %s: merged main\n' "$XA" > "$T/xk.md"
: > "$T/merge-tree.log"
check "a merge of main into a head with two merge bases carries, the replay leaving git both bases (no --merge-base)" "0 0" "$( (cd "$XG" && PATH="$T/shim:$PATH" bash "$R/bin/pr-steps" verify "$T/xk.md" >/dev/null 2>&1; echo $?) ) $(grep -c -e --merge-base "$T/merge-tree.log")"
# a branch whose latest approach record has no `contract: 2` was started by a session on v1's skills: it finishes under the old records
mkdir -p "$HOME/.mergeworthy/sessions"; echo "/p graph startup 0" > "$HOME/.mergeworthy/sessions/s-graph"; echo "/p v1 startup 0" > "$HOME/.mergeworthy/sessions/s-v1"
printf 'Root cause: src/a.ts:3 does it\nBasis: request: "fix it"\n| Candidate | Rating | Why |\n|---|---|---|\n| Not building it | 3 | stays |\n| Fix it | 8 | ok |\nShared assumption: the bug is in this repo\nProbe: rg -l a.ts -> only src/a.ts\n\nChosen: Fix it\n' > "$T/apo.md"; CLAUDE_CODE_SESSION_ID=s-graph prs approach "$T/apo.md" >/dev/null
APF=$(ls -t "$HOME"/.claude/pr-steps/approach.* | head -n1)
check "an approach recorded by a session on the graph catalog carries contract: 2" 1 "$(tail -n1 "$APF" | grep -c ' contract: 2$')"
printf 'nothing worth changing\nCLEAN\n' > "$T/olb.md"
check "BLOCK: a new-contract branch can't record loopb or refactor" "1 1" "$(prs loopb "$T/olb.md") $(prs refactor "$T/pass.md")"
CLAUDE_CODE_SESSION_ID=s-none prs approach "$T/apo.md" >/dev/null
check "an approach recorded by a session with no catalog record has no contract: 2" 0 "$(tail -n1 "$APF" | grep -c ' contract: 2$')"
CLAUDE_CODE_SESSION_ID=s-v1 prs approach "$T/apo.md" >/dev/null
check "an approach recorded by a session on v1's catalog has no contract: 2" 0 "$(tail -n1 "$APF" | grep -c ' contract: 2$')"
echo '{"conversationId":"ag-conv","hookEventName":"SessionStart"}' | python3 "$R/hooks/agy.py" SessionStart >/dev/null
CLAUDE_CODE_SESSION_ID= ANTIGRAVITY_CONVERSATION_ID=ag-conv prs approach "$T/apo.md" >/dev/null
check "an approach recorded by an Antigravity session (its SessionStart records the catalog it loaded) carries contract: 2" 1 "$(tail -n1 "$APF" | grep -c ' contract: 2$')"
CLAUDE_CODE_SESSION_ID=s-v1 prs approach "$T/apo.md" >/dev/null
printf 'MERGE AS IS: yes\nCLEAN\n' > "$T/ofr.md"; std "$T/ofr.md"
check "an old-contract branch still records loopb, refactor, and a fresh report without a Maintainer line" "0 0 0" "$(prs loopb "$T/olb.md") $(prs refactor "$T/pass.md") $(prs fresh "$T/ofr.md")"
C=$(git -C "$G" rev-parse HEAD); printf 'y\n' > "$G/f2.md"; git -C "$G" add f2.md; git -C "$G" -c user.name=t -c user.email=t@t commit -q -m d
printf 'carries the pass of %s: one line\n' "$C" > "$T/carry3.md"
check "a shape record carries an old head's loopb CLEAN and refactor pass" 0 "$(prs shape "$T/carry3.md")"
printf 'z\n' > "$G/f3"; git -C "$G" add f3; git -C "$G" -c user.name=t -c user.email=t@t commit -q -m e; E=$(git -C "$G" rev-parse HEAD)
cp "$T/pass.md" "$T/pass-e.md"; prs refactor "$T/pass-e.md" >/dev/null
printf 'w\n' > "$G/f4"; git -C "$G" add f4; git -C "$G" -c user.name=t -c user.email=t@t commit -q -m f
printf 'carries the pass of %s: one line\n' "$E" > "$T/carry4.md"
check "BLOCK: an old head with a refactor pass but no loopb record can't be carried as shape" 1 "$(prs shape "$T/carry4.md")"
CLAUDE_CODE_SESSION_ID=s-graph prs approach "$T/apo.md" >/dev/null
check "BLOCK: the branch reused with a new approach is new-contract again" 1 "$(prs loopb "$T/olb.md")"
# pr-steps verify and reverify: a reproduced behavior a verifier dropped as harmless waits for the main session's RULED line
printf 'slice 1\n## Tried and dropped\n- **abort leaks a listener**: Not a regression, main does the same\n- a slow path: rarely slower, noise\nNO BUGS\n' > "$T/vr0.md"
printf 'slice 1\n- **a rare race in abort**: reproduced, fixed in abc1234\nNO BUGS\n' > "$T/vr3.md"; std "$T/vr3.md"
check "a counted bug described as rare, outside the dropped list, needs no RULED line" 0 "$(prs verify "$T/vr3.md")"
{ head -n4 "$T/vr0.md"; echo 'RULED: abort leaks a listener: a real leak, fixed in its own PR'; echo 'RULED: a slow path: noise, no user meets it'; echo 'NO BUGS'; } > "$T/vr1.md"
sed 's/^NO BUGS$/NO LOOP B COMMITS/' "$T/vr0.md" > "$T/vr2.md"; std "$T/vr0.md" "$T/vr1.md"
check "BLOCK: a dropped candidate whose reason is 'not a regression', quoting it, in verify and reverify; with a later RULED line naming it, it records" "1 1 1 0" "$(prs verify "$T/vr0.md") $(cd "$G" && bash "$R/bin/pr-steps" verify "$T/vr0.md" 2>&1 | grep -c '^- \*\*abort leaks a listener\*\*: Not a regression') $(prs reverify "$T/vr2.md") $(prs verify "$T/vr1.md")"
printf 'slice 1\n## Tried and dropped\n- **abort leaks a listener**: Not a regression, main does the same\nRULED: abort leaks a listener: not a regression, main does the same\nNO BUGS\n' > "$T/vr4.md"; std "$T/vr4.md"
printf 'slice 1\n## Tried and dropped\n- **abort leaks a listener**: Not a regression, main does the same\nRULED: abort leaks a listener: not a regression, and only a staged race reaches it (code Earn every line)\nNO BUGS\n' > "$T/vr5.md"; std "$T/vr5.md"
check "BLOCK: a RULED line whose only reason is that main does the same; one citing Earn every line records" "1 1 0" "$(prs verify "$T/vr4.md") $(cd "$G" && bash "$R/bin/pr-steps" verify "$T/vr4.md" 2>&1 | grep -c 'main having it excuses nothing here: it names no .path:line') $(prs verify "$T/vr5.md")"
printf 'slice 1\n## Tried and dropped\n- **abort leaks a listener**: Not a regression, main does the same\nRULED: abort leaks a listener: not a regression, main does the same, a self-found defect for the report\nNO BUGS\n' > "$T/vr4s.md"; std "$T/vr4s.md"
check "BLOCK: a RULED line calling a main-too defect in the edited code self-found: it is fixed here" 1 "$(prs verify "$T/vr4s.md")"
printf 'slice 1\n## Tried and dropped\n- `D=~/cfg` (tilde.sh): a nit.\n  - **Why a nit:** both fail closed, and it is rare.\nRULED: `D=~/cfg` (tilde.sh): a nit, no realistic usage (code Earn every line)\nNO BUGS\n' > "$T/vr6.md"; std "$T/vr6.md"
check "a dropped item's sub-bullet reason is ruled under the item's name, not its label" 0 "$(prs verify "$T/vr6.md")"
printf 'slice 1\n## Dropped\n- :67 is rare and harmless\nRULED: :67: no user meets it, no realistic usage\nNO BUGS\n' > "$T/vr13.md"
check "a dropped candidate named by a line reference is ruled under it" 0 "$(prs reverify "$T/vr13.md")"
printf 'slice 1\n## Dropped\n- agent.md:10 is rare\n- agent.md:12 is rare\nRULED: agent.md:12: no realistic usage\nNO BUGS\n' > "$T/vr14.md"
printf 'slice 1\n## Dropped\n- :abc is rare\nRULED: :abc: no realistic usage\nNO BUGS\n' > "$T/vr15.md"
check "BLOCK: a ruled file:line candidate leaves the same file's other one unruled; a candidate with no name is reported unruled, quoted" "1 1 1" "$(prs reverify "$T/vr14.md") $(prs reverify "$T/vr15.md") $(cd "$G" && bash "$R/bin/pr-steps" reverify "$T/vr15.md" 2>&1 | grep -c '^- :abc is rare$')"
printf 'slice 1\n## Dropped\nNone. No newly reproduced candidate downgraded as rare or preexisting.\nNO BUGS\n' > "$T/vr7.md"; std "$T/vr7.md"
printf 'slice 1\n## Dropped\n- No timeout on the retry: pre-existing, also on main\nNO BUGS\n' > "$T/vr8.md"; std "$T/vr8.md"
printf 'slice 1\n## Dropped\n- **Retry timeout**: reproduced timeout gap.\n  - No documented usage.\nNO BUGS\n' > "$T/vr9.md"; std "$T/vr9.md"
printf 'slice 1\n## Dropped\n- No timeout on the retry; pre-existing, also on main\nNO BUGS\n' > "$T/vr10.md"; std "$T/vr10.md"
printf 'slice 1\n## Dropped\nNo timeout on the retry: pre-existing, also on main\nNO BUGS\n' > "$T/vr11.md"; std "$T/vr11.md"
printf 'slice 1\n## Dropped\nNo timeout on dropped connections: pre-existing, also on main\nNO BUGS\n' > "$T/vr12.md"; std "$T/vr12.md"
check "a Dropped line saying nothing was dropped needs no RULED line; a candidate opening with 'No' still does, as a list item, its sub-bullet reason or a bare line, one naming \"dropped\" too" "0 1 1 1 1 1" "$(prs verify "$T/vr7.md") $(prs verify "$T/vr8.md") $(prs verify "$T/vr9.md") $(prs verify "$T/vr10.md") $(prs verify "$T/vr11.md") $(prs verify "$T/vr12.md")"
printf 'slice 1\n## Dropped\n- grey boxes before data: designed. Nit.\nNO BUGS\n' > "$T/vr16.md"; std "$T/vr16.md"
printf 'slice 1\n## Dropped\n- grey boxes before data: designed. Nit.\nRULED: grey boxes before data: a bug, fixed here\nNO BUGS\n' > "$T/vr17.md"; std "$T/vr17.md"
check "BLOCK: a dropped candidate needs a RULED line whatever its reason ('designed. Nit.'); with one, it records" "1 0" "$(prs verify "$T/vr16.md") $(prs verify "$T/vr17.md")"
printf 'slice 1\n## Dropped\n  - grey boxes before data: designed. Nit.\n    - Why: the data arrives later.\nNO BUGS\n' > "$T/vr18.md"; std "$T/vr18.md"
printf 'slice 1\n## Dropped\n  - grey boxes before data: designed. Nit.\n    - Why: the data arrives later.\nRULED: grey boxes before data: a bug, fixed here\nNO BUGS\n' > "$T/vr19.md"; std "$T/vr19.md"
printf 'slice 1\n## Dropped\nNone.\nI tried the loading and error paths; both behaved correctly.\nNO BUGS\n' > "$T/vr20.md"; std "$T/vr20.md"
check "BLOCK: an indented list's outermost items are candidates, its deeper ones covered by their item's RULED line; prose in the list without '<candidate>: ' is none" "1 0 0" "$(prs verify "$T/vr18.md") $(prs verify "$T/vr19.md") $(prs verify "$T/vr20.md")"
# a ruling or layout line saying main has the defect names the path:line it comes from, outside every function the branch changes (#194)
G4="$T/prs4"; git init -q -b main "$G4"; g4() { git -C "$G4" -c user.name=t -c user.email=t@t "$@"; }; mkdir -p "$G4/src"
printf 'function one() {\n  return 1\n}\n\nfunction two() {\n  return 2\n}\n' > "$G4/src/panel.tsx"; printf 'all:\n\ttrue\n' > "$G4/Makefile"; printf 'FROM x\nRUN a\nRUN b\n' > "$G4/Dockerfile"
mkdir -p "$G4/src/app/[id]" "$G4/src/app/(marketing)"; for f in 'app/[id]/page.tsx' 'app/(marketing)/page.tsx' 'My Panel.tsx'; do cp "$G4/src/panel.tsx" "$G4/src/$f"; done; head -n3 "$G4/src/panel.tsx" > "$G4/src/Panel.tsx"
g4 add src Makefile Dockerfile; g4 commit -q -m a
g4 update-ref refs/remotes/origin/main HEAD; g4 checkout -q -b fix; sed -i 's/return 1/return 11/' "$G4/src/panel.tsx" "$G4"/src/app/*/page.tsx "$G4/src/My Panel.tsx"; g4 commit -q -am b
prs4() { (cd "$G4" && bash "$R/bin/pr-steps" "$@" >/dev/null 2>"$T/prs4.err"; echo $?); }
mt() { printf 'slice 1\n## Dropped\n- search padding: the magnifier covers the text, main too\nRULED: search padding: %s\nNO BUGS\n' "$2" > "$T/$1.md"; std "$T/$1.md"; }
mt mt1 'not caused by this PR, the same classes are already on main (src/panel.tsx:2)'; mt mt2 'not caused by this PR, the same classes are already on main (src/panel.tsx:6)'
mt mt3 'not caused by this PR, the same classes are already on main'; mt mt4 'already on main (src/nope.tsx:6)'; mt mt5 'already on main (panel.tsx:60)'
mt mt6 'main does the same, outside the code this change edits'; mt mt7 'main too, from panel.tsx:5-6'; mt mt8 'already on main (src/panel.tsx:3)'
check "BLOCK: a main-too ruling naming a changed line, an unchanged line of a changed function, no line, an untracked file (saying so), a line past the file's end, only the words 'outside the code'; naming lines outside, it records" "1 1 1 0 1 1 1 1 1 0" \
  "$(prs4 verify "$T/mt1.md") $(grep -c 'src/panel.tsx:2 is inside a function' "$T/prs4.err") $(prs4 verify "$T/mt8.md") $(prs4 verify "$T/mt2.md") $(prs4 verify "$T/mt3.md") $(prs4 verify "$T/mt4.md") $(grep -c 'nope.tsx, which HEAD does not track' "$T/prs4.err") $(prs4 verify "$T/mt5.md") $(prs4 verify "$T/mt6.md") $(prs4 verify "$T/mt7.md")"
lay() { printf '%s\n' "$2" > "$T/$1.md"; prs4 layout "$T/$1.md"; }
r1=$(lay l1 'permissions-390.png — OK (…). The command wraps mid-word, its copy button at the right edge: main too.'); n1=$(grep -c 'permissions-390.png — OK (' "$T/prs4.err")
check "BLOCK: a layout check's OK line with a defect after it, quoted, and a defect line naming a place inside a changed function; one naming a place outside, and a heading with a bare OK, record" "1 1 1 0 0" \
  "$r1 $n1 $(lay l2 'permissions-390.png — the command wraps mid-word: main too (src/panel.tsx:2)') $(lay l3 'permissions-390.png — the command wraps mid-word: main too (src/panel.tsx:6)') $(lay l4 $'# Layout check\n\npermissions-390.png — OK')"
r1=$(lay l8 'a-390.png — the label is clipped'); n1=$(grep -c 'a-390.png — the label is clipped  <- .*it names no .path:line' "$T/prs4.err"); r2=$(lay l9 $'a-390.png — OK\nAll five widths look fine.'); n2=$(grep -c '^All five widths look fine.  <- no layout line' "$T/prs4.err")
check "BLOCK: a layout check's defect line naming no place, whatever its words, and a line of prose, each quoted; a defect that says baseline, from a line outside the changed functions, records, and from one inside is refused" "1 1 1 1 0 1" \
  "$r1 $n1 $r2 $n2 $(lay l10 "a-390.png — the label's baseline is 2px below the input's, from src/panel.tsx:6") $(lay l11 "a-390.png — the label's baseline is 2px below the input's, from src/panel.tsx:2")"
printf 'pnpm test -> exit 0 (3 tests)\n' > "$T/q4.md"; : > "$T/gh4.args"
check "the PR's base is looked up by a step that measures the branch's changes, a layout check's once, and not by quick" "0 0 0 1" "$(GH_STUB_ARGS="$T/gh4.args" prs4 quick "$T/q4.md") $(grep -c '^pr view' "$T/gh4.args") $(GH_STUB_ARGS="$T/gh4.args" lay l12 'a-390.png — OK') $(grep -c '^pr view' "$T/gh4.args")"
mt mt9 'this also occurs on the default branch panel.tsx:2'; mt mt10 'the baseline has it, src/panel.tsx:2'; mt mt11 'the padding already exists on main (src/panel.tsx:2)'
mt mt12 'a preexisting defect (src/panel.tsx:2)'; mt mt13 'the base branch has it too (src/panel.tsx:2)'; mt mt14 'this also occurs on the default branch panel.tsx:6'
mt mt24 'not a bug; the existing force-push policy refuses them first'
check "BLOCK: a ruling saying the default branch, the base branch or the baseline has it, that it already exists on main or is preexisting, naming a line inside a changed function; outside, it records; an existing thing named in a ruling that says nothing of main records" "1 1 1 1 1 0 0" \
  "$(prs4 verify "$T/mt9.md") $(prs4 verify "$T/mt10.md") $(prs4 verify "$T/mt11.md") $(prs4 verify "$T/mt12.md") $(prs4 verify "$T/mt13.md") $(prs4 verify "$T/mt14.md") $(prs4 verify "$T/mt24.md")"
mt mt27 'the padding already exists on main (src/panel.tsx:6)'; mt mt28 'the padding already exists (src/panel.tsx:2)'; for s in v r; do printf 'slice 1\n## Dropped\n- duplicate validation: the caller validates again\nRULED: duplicate validation: not a bug; validation already exists in the callee, so there is no missing validation.\nNO BUGS\n' > "$T/mt29$s.md"; std "$T/mt29$s.md"; done
check "a ruling saying something already exists, naming no base, says nothing of main and records, in verify and reverify; already exists on main, from outside the changed functions, records" "0 0 0 0" "$(prs4 verify "$T/mt28.md") $(prs4 verify "$T/mt29v.md") $(prs4 reverify "$T/mt29r.md") $(prs4 verify "$T/mt27.md")"
mt mt15 'already on main ./src/panel.tsx:6'; mt mt16 "already on main $G4/src/panel.tsx:6"; mt mt17 'already on main Makefile:2'; mt mt18 'already on main (Dockerfile:3)'
mt mt19 'already on main ./src/panel.tsx:2'; mt mt20 "already on main $G4/src/panel.tsx:2"; mt mt21 'already on main since 10:30, src/panel.tsx:6'
check "a main-too ruling citing ./path, an absolute path in the repo, a Makefile or Dockerfile line outside the changed functions records; ./path or the absolute path inside one is refused; a time is no citation" "0 0 0 0 1 1 0" \
  "$(prs4 verify "$T/mt15.md") $(prs4 verify "$T/mt16.md") $(prs4 verify "$T/mt17.md") $(prs4 verify "$T/mt18.md") $(prs4 verify "$T/mt19.md") $(prs4 verify "$T/mt20.md") $(prs4 verify "$T/mt21.md")"
printf 'slice 1\n## Dropped\n- src/panel.tsx:6 is rare\nRULED: src/panel.tsx:6: main does the same\nNO BUGS\n' > "$T/mt25.md"; printf 'slice 1\n## Dropped\n- staged race in the menu: two clicks reorder it\nRULED: staged race in the menu: main too\nNO BUGS\n' > "$T/mt26.md"; std "$T/mt25.md" "$T/mt26.md"
check "BLOCK: a main-too ruling whose only path:line, or whose only reason no user meets it, is its candidate's name: the ruling's own text holds the place" "1 1" "$(prs4 verify "$T/mt25.md") $(prs4 verify "$T/mt26.md")"
# a citation is the longest path HEAD tracks right before the line number, whatever characters it holds
pl() { mt "$1v" "main too, from $2"; cp "$T/$1v.md" "$T/$1r.md"; echo "$(prs4 verify "$T/$1v.md") $(prs4 reverify "$T/$1r.md") $(lay "$1l" "a-390.png — the label is clipped, from $2")"; }
check "a place in a path holding brackets, parentheses or a space, outside the changed functions, records in verify, reverify and a layout check; BLOCK: the same paths inside one" "0 0 0 0 0 0 0 0 0 1 1 1 1 1 1 1 1 1" \
  "$(pl pl1 'src/app/[id]/page.tsx:6') $(pl pl2 'src/app/(marketing)/page.tsx:6') $(pl pl3 'src/My Panel.tsx:6') $(pl pl4 'src/app/[id]/page.tsx:2') $(pl pl5 'src/app/(marketing)/page.tsx:2') $(pl pl6 'src/My Panel.tsx:2')"
mt mt30 'main too, see My Panel.tsx:6'; mt mt31 'main too, see My Panel.tsx:2'; mt mt32 'main too, as in Panel.tsx:2'; mt mt33 'main too, as in Panel.tsx:6'; mt mt34 'main too, from src/app/[slug]/page.tsx:6'
check "of two tracked files a sentence ends with, the longer name is the place: My Panel.tsx, not the 3-line Panel.tsx, outside a changed function and BLOCK inside one; Panel.tsx after other words is that file, BLOCK past its end; BLOCK: a path HEAD doesn't track ending in a tracked file's name" "0 1 0 1 1" \
  "$(prs4 verify "$T/mt30.md") $(prs4 verify "$T/mt31.md") $(prs4 verify "$T/mt32.md") $(prs4 verify "$T/mt33.md") $(prs4 verify "$T/mt34.md")"
# a ruling wrapped onto indented lines is one ruling: its place and its words are read across them
mw() { for s in verify reverify one; do printf 'slice 1\n## Dropped\n- search padding: the magnifier covers the text\nRULED: search padding:%b\nNO BUGS\n' "$([ $s = one ] && printf '%s' "${2//\\n  / }" || printf '%s' "$2")" > "$T/$1-$s.md"; std "$T/$1-$s.md"; done; echo "$(prs4 verify "$T/$1-verify.md") $(prs4 reverify "$T/$1-reverify.md") $(prs4 verify "$T/$1-one.md")"; }
printf 'slice 1\n## Dropped\n  - search padding: text overlaps\nRULED: search padding: a bug, fixed here\n  - slow path: rarely slower\nNO BUGS\n' > "$T/mw4.md"; std "$T/mw4.md"
check "BLOCK: a ruling wrapped onto indented lines, in verify, reverify and on one line alike: main's from inside a changed function, after the candidate or on the next line; from outside one, it records; an indented list's next item after a RULED line still needs its own" "1 1 1 0 0 0 1 1 1 1" \
  "$(mw mw1 ' the same classes are\n  already on main panel.tsx:2') $(mw mw2 ' main too\n  from panel.tsx:6') $(mw mw3 '\n  main too panel.tsx:2') $(prs4 verify "$T/mw4.md")"
wk() { printf 'slice 1: no bug\n## Dropped\nNone.\n## Dropped by the main session\n- search padding: text overlaps\nRULED: search padding: already on main %s\nNO BUGS\n' "$2" > "$T/$1.md"; std "$T/$1.md"; prs4 verify "$T/$1.md"; }
check "BLOCK: a defect the main session saw itself and leaves, added under a second Dropped heading of the verifier's file, ruled main's from inside a changed function; from outside one, it records" "1 0" "$(wk wk1 panel.tsx:2) $(wk wk2 panel.tsx:6)"
# only the file a step is given is read: the task's work folder also holds other changes' notes, briefs that quote a ruling, another repo's layout check
LW="$HOME/.mergeworthy/work/lay"; mkdir -p "$LW/repo-b-walk"; printf 'slice 1: no bug\nNO BUGS\n' | tee "$LW/b2.md" "$LW/b3.md" "$LW/r2.md" >/dev/null; std "$LW/b2.md" "$LW/b3.md" "$LW/r2.md"
printf -- '## Dropped\n- stale cache: old entries stay\nRULED: stale cache: nothing on main held these\n' > "$LW/other.md"; r1=$(prs4 verify "$LW/b2.md")
printf 'The brief shows a ruling:\n```\nRULED: search padding: already on main panel.tsx:2\n```\n' > "$LW/other.md"; r2=$(prs4 verify "$LW/b3.md"); rm "$LW/other.md"
printf 'b-390.png — label clipped, main too, from panel.tsx:2\n' > "$LW/repo-b-walk/layout-check.md"; r3=$(prs4 verify "$LW/r2.md"); rm -rf "$LW"; g4 worktree add -q --detach "$T/prs4-detached"
check "another change's uncited main-too ruling, a fenced example of one in a brief, and another repo's layout check, each in a file of the work folder the step was not given, leave the record alone; a ruling in the file given is refused from a detached worktree as from the branch's checkout" "0 0 0 1" \
  "$r1 $r2 $r3 $(cd "$T/prs4-detached" && bash "$R/bin/pr-steps" verify "$T/mt1.md" >/dev/null 2>&1; echo $?)"
# a stacked PR on fix (gh's baseRefName): the place is measured from fix, so one() that fix edits is no longer this branch's
g4 checkout -q -b kid; sed -i 's/return 2/return 22/' "$G4/src/panel.tsx"; g4 commit -q -am c; g4 update-ref refs/remotes/origin/fix fix; printf 'fix\n' > "$FX/pr_view_current"
mt mt22 'already on main (src/panel.tsx:2)'; mt mt23 'already on main (src/panel.tsx:6)'
check "a stacked PR: a defect it inherits from its parent's edited function records, in a RULED line and a layout line; one in a function it edits is refused" "0 1 0 1" \
  "$(prs4 verify "$T/mt22.md") $(prs4 verify "$T/mt23.md") $(lay l6 'permissions-390.png — the command wraps mid-word: main too (src/panel.tsx:2)') $(lay l7 'permissions-390.png — the command wraps mid-word: main too (src/panel.tsx:6)')"
rm "$FX/pr_view_current"
# pr-steps verify: a diff that touches bodies or streams needs code §No regressions' list answered by name
G3="$T/prs3"; mkdir -p "$G3"; git -C "$G3" init -q -b main; git -C "$G3" -c user.name=t -c user.email=t@t commit -q --allow-empty -m a
git -C "$G3" update-ref refs/remotes/origin/main HEAD; git -C "$G3" checkout -q -b fix
echo 'const b = await request.arrayBuffer()' > "$G3/a.ts"; git -C "$G3" add a.ts; git -C "$G3" -c user.name=t -c user.email=t@t commit -q -m b
prs3() { (cd "$G3" && bash "$R/bin/pr-steps" "$@" 2>"$T/prs3.err" >/dev/null; echo $?); }
printf 'slice 1: no bug that counts\nNO BUGS\n' > "$T/vb0.md"
printf 'slice 1\n## Bodies and streams\n- Cancellation: ok\n- Backpressure: ok\n- Cap: ok\n- Release: ok\n- Read once: ok\n- Ownership: ok\n- Failure: ok\n- Sources: ok\n## Done\nNO BUGS\n' > "$T/vb1.md"
printf 'slice 1\n## Bodies and streams\n- Cancellation: ok\n- Backpressure: ok\n- Cap: ok\n- Release: ok\n- Read once: ok\n- Ownership: ok\n- Failure: ok\n- Sources: ok\n- Second copy: ok\nNO BUGS\n' > "$T/vb2.md"
L='- %s: cancelled the reader mid-stream, source stopped\n'; printf "slice 1\n## Bodies and streams\n$L$L$L$L$L$L$L$L$L" Cancellation Backpressure Cap Release 'Read once' Ownership Failure Sources 'Second copy' > "$T/vb3.md"; echo NO BUGS >> "$T/vb3.md"; std "$T/vb0.md" "$T/vb1.md" "$T/vb2.md" "$T/vb3.md"
check "BLOCK: a body-touching diff's Loop A without the list, then without one item (named), then with one-word answers; with a probe per item, records" "1 1 1 1 0" "$(prs3 verify "$T/vb0.md") $(prs3 verify "$T/vb1.md") $(grep -c 'too short: Cancellation, .*Second copy$' "$T/prs3.err") $(prs3 verify "$T/vb2.md") $(prs3 verify "$T/vb3.md")"
echo 'Response.prototype.text = f' > "$G3/a.ts"; git -C "$G3" -c user.name=t -c user.email=t@t commit -qam c
check "BLOCK: a patch onto a built-in's prototype also needs the list" 1 "$(prs3 verify "$T/vb0.md")"
# pr-steps gates: each changeset the branch adds is a sentence or two, and names every package whose files the branch changed
G5="$T/prs5"; mkdir -p "$G5/packages/a" "$G5/packages/b" "$G5/examples/e" "$G5/.changeset"; git -C "$G5" init -q -b main
echo '{"name": "root"}' > "$G5/package.json"; echo '{"name": "@x/a"}' > "$G5/packages/a/package.json"; echo '{"name": "@x/b"}' > "$G5/packages/b/package.json"
echo '{"name": "e", "private": true}' > "$G5/examples/e/package.json"; seq 1 80 | tr '\n' ' ' > "$G5/.changeset/README.md"
git -C "$G5" add -A; git -C "$G5" -c user.name=t -c user.email=t@t commit -q -m a; git -C "$G5" update-ref refs/remotes/origin/main HEAD; git -C "$G5" checkout -q -b fix
for f in packages/a/src.ts packages/b/x.ts examples/e/y.ts README.md; do echo x > "$G5/$f"; done
printf -- '---\n"@x/a": patch\n---\n\n%s\n' "$(seq 1 61 | sed 's/^/word/' | tr '\n' ' ')" > "$G5/.changeset/c.md"
git -C "$G5" add -A; git -C "$G5" -c user.name=t -c user.email=t@t commit -q -m b
prs5() { (cd "$G5" && bash "$R/bin/pr-steps" "$@" 2>"$T/prs5.err" >/dev/null; echo $?); }
printf 'pnpm lint -> exit 0\n' | tee "$T/g5a.md" > "$T/g5b.md"
check "BLOCK: gates with a changeset of 61 words that misses a changed package, naming both (not the private example's, not the root's)" "1 1 1 0" "$(prs5 gates "$T/g5a.md") $(grep -c 'c.md: its body has 61 words' "$T/prs5.err") $(grep -c 'no bump for @x/b,' "$T/prs5.err") $(grep -c '\(root\|e\),' "$T/prs5.err")"
printf -- '---\n"@x/a": patch\n"@x/b": patch\n---\n\nFix the thing users saw.\n' > "$G5/.changeset/c.md"; git -C "$G5" -c user.name=t -c user.email=t@t commit -qam c
check "a short changeset naming each changed package records" 0 "$(prs5 gates "$T/g5b.md")"
# ---------- pr-steps small: a fix of <= 60 lines outside tests and docs, with a test, takes one review for verify..fresh ----------
GS="$T/prss"; mkdir -p "$GS/src" "$GS/test"; git -C "$GS" init -q -b main; echo a > "$GS/src/a.ts"; git -C "$GS" add -A; git -C "$GS" -c user.name=t -c user.email=t@t commit -q -m a
git -C "$GS" update-ref refs/remotes/origin/main HEAD; git -C "$GS" checkout -q -b fix
prss() { (cd "$GS" && bash "$R/bin/pr-steps" small "$@" 2>"$T/prss.err" >/dev/null; echo $?); }
printf 'x\n## Outside this change\nNO BUGS\nMERGE AS IS: yes\n' > "$T/sr1.md"; cp "$T/sr1.md" "$T/sr2.md"; cp "$T/sr1.md" "$T/sr3.md"; printf 'a finding\n' > "$T/sr0.md"
seq 1 5 >> "$GS/src/a.ts"; git -C "$GS" -c user.name=t -c user.email=t@t commit -qam b
r1=$(prss "$T/sr1.md"); echo t > "$GS/test/a.test.ts"; seq 1 300 > "$GS/README.md"; seq 1 300 > "$GS/pnpm-lock.yaml"; mkdir "$GS/.changeset"; seq 1 300 > "$GS/.changeset/config.json"; git -C "$GS" add -A; git -C "$GS" -c user.name=t -c user.email=t@t commit -qm c
r2=$(prss "$T/sr0.md")
check "pr-steps small: BLOCK with no test in the diff, BLOCK on a report with findings, records with both (docs, a lockfile and a changeset not counted)" "1 1 0" "$r1 $r2 $(prss "$T/sr2.md")"
check "pr-steps small records its report as verify, shape, reverify and fresh, and notes it as a review" "verify shape reverify fresh|review" "$(cut -d' ' -f1 "$HOME/.claude/pr-steps/$(git -C "$GS" rev-parse HEAD)" | xargs)|$(git -C "$GS" notes --ref=drift show HEAD)"
check "after pr-steps small, gh pr ready lacks only the approach and the gates" "approach, gates" "$(prhead "$GS" "$FX/pr_view_5" https://github.com/o/r/pull/5; python3 -c 'import json,sys; print(json.dumps({"tool_input":{"command":"gh pr ready 5 -R o/r"},"cwd":sys.argv[1]}))' "$GS" | python3 "$R/hooks/pre-bash-guard.py" 2>&1 | grep -o 'no pr-steps [a-z, ]* record' | sed 's/no pr-steps //; s/ record//')"
printf 'x\n## Outside this change\nNone.\n\nNO BUGS\nMERGE AS IS: yes\n\n## Verification\n- ran it\n\n## not_checked\n- Windows\n' > "$T/sr5.md"
check "pr-steps small records a report whose verdict comes before its Verification and not_checked sections" 0 "$(prss "$T/sr5.md")"
printf 'x\n## Outside this change\nNone.\n\n## not_checked\n- Windows\n\nNO BUGS\nMERGE AS IS: yes\n' > "$T/sr6.md"
check "pr-steps small records a report whose verdict ends the file after its not_checked section" 0 "$(prss "$T/sr6.md")"
mkdir -p "$GS/dist" "$GS/gen"; seq 1 300 > "$GS/dist/a.mjs"; seq 1 300 > "$GS/gen/api.ts"; echo 'gen/** linguist-generated' > "$GS/.gitattributes"; git -C "$GS" add -A; git -C "$GS" -c user.name=t -c user.email=t@t commit -qm bundle
check "pr-steps small doesn't count a committed build bundle (dist/) or a linguist-generated file" 0 "$(prss "$T/sr2.md")"
seq 1 100 > "$GS/gen/árvíz.ts"; git -C "$GS" add gen; git -C "$GS" -c user.name=t -c user.email=t@t commit -qm gen
check "pr-steps small doesn't count a linguist-generated file with a non-ASCII name either" 0 "$(prss "$T/sr2.md")"
seq 1 70 >> "$GS/src/a.ts"; git -C "$GS" -c user.name=t -c user.email=t@t commit -qam d
printf 'NO BUGS\nMERGE AS IS: yes\n- a finding after them\n' > "$T/sr4.md"
check "BLOCK: pr-steps small on a report whose last lines aren't NO BUGS and MERGE AS IS: yes" 1 "$(prss "$T/sr4.md")"
check "BLOCK: pr-steps small past 60 lines outside tests and docs" "1 1" "$(prss "$T/sr3.md") $(grep -c 'past a small fix' "$T/prss.err")"
# a test beside the code or in a *_tests/ directory, as pytest and Go lay them out, is a test (90 lines of it: not counted as code)
GU="$T/prsu"; mkdir -p "$GU/app"; git -C "$GU" init -q -b main; echo a > "$GU/app/calc.py"; git -C "$GU" add -A; git -C "$GU" -c user.name=t -c user.email=t@t commit -q -m a
git -C "$GU" update-ref refs/remotes/origin/main HEAD
prsu() { git -C "$GU" checkout -q -b "b$2" main; echo b >> "$GU/app/calc.py"; mkdir -p "$GU/$(dirname "$1")"; seq 1 90 > "$GU/$1"
  git -C "$GU" add -A; git -C "$GU" -c user.name=t -c user.email=t@t commit -q -m b; (cd "$GU" && bash "$R/bin/pr-steps" small "$T/sr1.md" 2>/dev/null >/dev/null; echo $?); }
check "pr-steps small takes unit_tests/conftest.py, app/test_calc.py and app/calc_test.go as tests" "0 0 0" "$(prsu unit_tests/conftest.py 1) $(prsu app/test_calc.py 2) $(prsu app/calc_test.go 3)"
check "pr-steps small takes demo/testRun.ts, demo/test-utils.ts, demo/test_helpers.ts and conftest.py as tests, not demo/testimonial.ts, demo/tester.ts or demo/latest.ts" "0 0 0 0 1 1 1" \
  "$(prsu demo/testRun.ts 4) $(prsu demo/test-utils.ts 5) $(prsu demo/test_helpers.ts 6) $(prsu conftest.py 7) $(prsu demo/testimonial.ts 8) $(prsu demo/tester.ts 9) $(prsu demo/latest.ts 10)"
# a diff of docs alone carries the cold read's record (rules step 4) instead of a test
GD="$T/prsd"; mkdir -p "$GD/skills/a"; git -C "$GD" init -q -b main; echo a > "$GD/skills/a/SKILL.md"; git -C "$GD" add -A; git -C "$GD" -c user.name=t -c user.email=t@t commit -q -m a
git -C "$GD" update-ref refs/remotes/origin/main HEAD; git -C "$GD" checkout -q -b fix; echo b >> "$GD/skills/a/SKILL.md"; git -C "$GD" -c user.name=t -c user.email=t@t commit -qam b
prsd() { (cd "$GD" && bash "$R/bin/pr-steps" small "$@" 2>"$T/prsd.err" >/dev/null; echo $?); }
r1=$(prsd "$T/sr1.md"); r1="$r1 $(grep -c 'no cold read' "$T/prsd.err")"
echo CLEAN > "$T/sd-cold.md"; git -C "$GD" -c user.name=t -c user.email=t@t commit -q --allow-empty -m c -m "Cold-read: $T/sd-cold.md"
check "pr-steps small on a diff of docs alone: BLOCK naming the cold read with no Cold-read trailer, records with one" "1 1 0" "$r1 $(prsd "$T/sr1.md")"
echo x > "$GD/pnpm-lock.yaml"; git -C "$GD" add pnpm-lock.yaml; git -C "$GD" -c user.name=t -c user.email=t@t commit -q -m lock
check "BLOCK: pr-steps small on docs and a lockfile without a test, though a commit carries a cold read" "1 1" "$(prsd "$T/sr1.md") $(grep -c 'adds or changes no test' "$T/prsd.err")"
# a diff of code comments alone counts as docs: the cold read's record instead of a test
GK="$T/prsk"; mkdir -p "$GK/src"; git -C "$GK" init -q -b main; printf 'const a = 1\n// TODO: x\n/*\n * old\n */\n' > "$GK/src/a.ts"; git -C "$GK" add -A; git -C "$GK" -c user.name=t -c user.email=t@t commit -q -m a
git -C "$GK" update-ref refs/remotes/origin/main HEAD; git -C "$GK" checkout -q -b fix; printf 'const a = 1\n// TODO: y\n/*\n * new\n */\n// added\n' > "$GK/src/a.ts"; git -C "$GK" -c user.name=t -c user.email=t@t commit -qam b
prsk() { (cd "$GK" && bash "$R/bin/pr-steps" small "$@" 2>"$T/prsk.err" >/dev/null; echo $?); }
r1=$(prsk "$T/sr1.md"); r1="$r1 $(grep -c 'no cold read' "$T/prsk.err")"
git -C "$GK" -c user.name=t -c user.email=t@t commit -q --allow-empty -m c -m "Cold-read: $T/sd-cold.md"
r2=$(prsk "$T/sr1.md"); echo '#include <a.h>' >> "$GK/src/a.ts"; git -C "$GK" -c user.name=t -c user.email=t@t commit -qam d
check "pr-steps small on a diff of code comments alone: BLOCK naming the cold read without one, records with one, BLOCK naming a code line that starts like a comment" "1 1 0 1 1" "$r1 $r2 $(prsk "$T/sr2.md") $(grep -c 'a code line: +#include' "$T/prsk.err")"
# a repo keeping no PR-proving test (code §Tests): the report's reproduction, red on this base and green on this head, stands for the test
GR="$T/prsr"; mkdir -p "$GR/src"; git -C "$GR" init -q -b main; echo 'const a = 1' > "$GR/src/a.ts"; git -C "$GR" add -A; git -C "$GR" -c user.name=t -c user.email=t@t commit -q -m a
git -C "$GR" update-ref refs/remotes/origin/main HEAD; git -C "$GR" checkout -q -b fix; echo 'const a = 2' > "$GR/src/a.ts"; git -C "$GR" -c user.name=t -c user.email=t@t commit -qam b
prsr() { (cd "$GR" && bash "$R/bin/pr-steps" small "$@" 2>"$T/prsr.err" >/dev/null; echo $?); }
rb=$(git -C "$GR" rev-parse --short main); rh=$(git -C "$GR" rev-parse --short HEAD)
printf 'Reproduction: `node repro.js`: red on %s, green on %s\n## Outside this change\nNO BUGS\nMERGE AS IS: yes\n' "$rh" "$rh" > "$T/srr1.md"
printf -- '- Reproduction: `node repro.js`: red on %s, green on %s.\n## Outside this change\nNO BUGS\nMERGE AS IS: yes\n' "$rb" "$rh" > "$T/srr2.md"
r1=$(prsr "$T/srr1.md"); r1="$r1 $(grep -c "Reproduction: <command>.* for $rb and $rh" "$T/prsr.err")"
check "pr-steps small without a test: BLOCK on a reproduction naming another base, naming the shas it needs; records with one red on this base and green on this head" "1 1 0" "$r1 $(prsr "$T/srr2.md")"
# a small fix that merges the base carries all four of its records, shape too; a shape record nothing but small or a pass wrote doesn't carry
GW="$T/prsw"; mkdir -p "$GW/src" "$GW/test"; git -C "$GW" init -q -b main; echo a > "$GW/src/a.ts"; git -C "$GW" add -A; git -C "$GW" -c user.name=t -c user.email=t@t commit -q -m a
git -C "$GW" update-ref refs/remotes/origin/main HEAD; git -C "$GW" checkout -q -b fix; echo b > "$GW/src/a.ts"; echo t > "$GW/test/a.test.ts"; git -C "$GW" add -A; git -C "$GW" -c user.name=t -c user.email=t@t commit -qm fix
prsw() { (cd "$GW" && bash "$R/bin/pr-steps" "$@" 2>"$T/prsw.err" >/dev/null; echo $?); }
WS=$(git -C "$GW" rev-parse HEAD); cp "$T/sr1.md" "$T/srw.md"; r1=$(prsw small "$T/srw.md")
git -C "$GW" checkout -q main; echo o > "$GW/other.ts"; git -C "$GW" add -A; git -C "$GW" -c user.name=t -c user.email=t@t commit -qm other
git -C "$GW" update-ref refs/remotes/origin/main HEAD; git -C "$GW" checkout -q fix; git -C "$GW" -c user.name=t -c user.email=t@t merge -q --no-edit main
printf 'carries the pass of %s: merged main\n' "${WS:0:12}" | tee "$T/cw1.md" "$T/cw2.md" "$T/cw3.md" "$T/cw4.md" "$T/cw5.md" "$T/cw6.md" >/dev/null
echo "$(date -u -d '+1 minute' +%FT%TZ) ${WS:0:10} o/r#8 https://example.invalid/o/r/pull/8#issuecomment-4" > "$HOME/.claude/refactor-asks.txt"
r2="$(prsw shape "$T/cw5.md") $(grep -c 'asks for a refactor pass' "$T/prsw.err")"; rm -f "$HOME/.claude/refactor-asks.txt"
check "after pr-steps small and a merge of the base: verify, shape, reverify and fresh carry; a maintainer's ask after it still needs a pass" "0 1 1 0 0 0 0" \
  "$r1 $r2 $(prsw verify "$T/cw1.md") $(prsw shape "$T/cw2.md") $(prsw reverify "$T/cw3.md") $(prsw fresh "$T/cw4.md")"
git -C "$GW" -c user.name=t -c user.email=t@t commit -q --allow-empty -m note; WN=$(git -C "$GW" rev-parse HEAD); echo "shape $T/srw.md 2026-11-16T00:00:00Z" > "$HOME/.claude/pr-steps/$WN"
echo t >> "$GW/test/a.test.ts"; git -C "$GW" -c user.name=t -c user.email=t@t commit -qam t; printf 'carries the pass of %s: one test line\n' "${WN:0:12}" > "$T/cw7.md"
check "BLOCK: a shape carry of a head whose shape record is neither a pass nor small's" "1 1" "$(prsw shape "$T/cw7.md") $(grep -c 'no recorded shape pass' "$T/prsw.err")"
# ---------- pr-steps: every converge step leaves its proof; the guard needs all five ----------
G2="$T/prs2"; mkdir -p "$G2"; git -C "$G2" init -q; git -C "$G2" -c user.name=t -c user.email=t@t commit -q --allow-empty -m a
prs2() { (cd "$G2" && bash "$R/bin/pr-steps" "$@" >/dev/null 2>&1; echo $?); }
ready() { prhead "$G2" "$FX/pr_view_5" https://github.com/o/r/pull/5; python3 -c 'import json,sys; print(json.dumps({"tool_input":{"command":"gh pr ready 5 -R o/r"},"cwd":sys.argv[1]}))' "$G2" | python3 "$R/hooks/pre-bash-guard.py" >/dev/null 2>&1; echo $?; }
check "BLOCK: gh pr ready with no step recorded" 2 "$(ready)"
printf 'slice 1: no bug that counts\n' > "$T/v0.md"
check "BLOCK: a Loop A output without NO BUGS" 1 "$(prs2 verify "$T/v0.md")"
printf 'slice 1: no bug that counts\nNO BUGS\n' > "$T/v.md"; cp "$T/v.md" "$T/v-nostd.md"; std "$T/v.md"; check "BLOCK: a Loop A file without '## Standards read', naming the missing sentence" "1 1" "$(prs2 verify "$T/v-nostd.md") $(cd "$G2" && bash "$R/bin/pr-steps" verify "$T/v-nostd.md" 2>&1 | grep -c '^Every fix passes it — no code for contrived cases or caller API misuse')"; check "Loop A ending NO BUGS records" 0 "$(prs2 verify "$T/v.md")"
printf '| vike() | 5 ⇒ 8 | abc | why |\n✅ vike()\nnothing worth changing\n## Root cause\n- none\nPre-1.0 shims: none\n## 10-second pass\n- none\nCLEAN\n' > "$T/rf.md"; std "$T/rf.md"; check "Loop B's shape report records" 0 "$(prs2 shape "$T/rf.md")"
printf 'NO LOOP B COMMITS\n' > "$T/rv.md"; check "Loop A again, with no Loop B commits, records" 0 "$(prs2 reverify "$T/rv.md")"
printf 'Maintainer: hi-ogawa\nCLEAN\n' > "$T/fr0.md"; std "$T/fr0.md"; check "BLOCK: a fresh read without MERGE AS IS: yes" 1 "$(prs2 fresh "$T/fr0.md")"
printf 'MERGE AS IS: yes\nCLEAN\n' > "$T/fr1.md"; std "$T/fr1.md"; check "BLOCK: a fresh read that names no maintainer" 1 "$(prs2 fresh "$T/fr1.md")"
printf 'Maintainer: hi-ogawa\nMERGE AS IS: yes\nCLEAN\n' > "$T/fr.md"; std "$T/fr.md"; check "the fresh reader's maintainer, merge-as-is and CLEAN record" 0 "$(prs2 fresh "$T/fr.md")"
printf 'Maintainer: hi-ogawa\nMERGE AS IS: yes\n- the body says "buffered"; "buffered whole" is exact\n' > "$T/fr2.md"; std "$T/fr2.md"; check "a yes with a body note records; a no does not" "0 1" "$(prs2 fresh "$T/fr2.md") $(sed -i 's/MERGE AS IS: yes/MERGE AS IS: no/' "$T/fr2.md"; prs2 fresh "$T/fr2.md" 2>/dev/null)"
printf 'pnpm test -> exit 0\npnpm lint -> exit 1\n' > "$T/g1.md"
check "BLOCK: a gates log with a red gate" 1 "$(prs2 gates "$T/g1.md")"
check "BLOCK: gh pr ready with four of five steps" 2 "$(ready)"
printf 'pnpm test -> exit 0\npnpm lint -> exit 0\n' > "$T/g0.md"; printf 'pnpm test -> exit 0 (0 tests)\n' > "$T/g00.md"
check "BLOCK: a test gate without its count, or with 0 tests" "1 1" "$(prs2 gates "$T/g0.md") $(prs2 gates "$T/g00.md")"
printf 'pnpm test -> exit 0 (134 tests)\npnpm lint -> exit 0\n' > "$T/g2.md"; check "a green gates log records" 0 "$(prs2 gates "$T/g2.md")"
check "BLOCK: gh pr ready with the five steps but no approach record" 2 "$(ready)"
printf 'Root cause: src/a.ts:3 does it\nBasis: request: "fix it"\n| Candidate | Rating | Why |\n|---|---|---|\n| Not building it | 3 | the bug stays |\n| Fix in place | 5 | misses siblings |\n| Fix the shared helper | 8 | one place for all |\nShared assumption: the bug is in this repo\nProbe: rg -l a.ts -> only src/a.ts\n\nChosen: Fix the shared helper\n' > "$T/ap.md"
printf 'Root cause: src/a.ts:3 does it\nBasis: request: "fix it"\n| Candidate | Rating | Why |\n|---|---|---|\n| Fix the shared helper | 8 | only one |\nShared assumption: the bug is in this repo\nProbe: rg -l a.ts -> only src/a.ts\n\nChosen: Fix the shared helper\n' > "$T/ap1.md"
printf 'Basis: request: "fix it"\n| Candidate | Rating | Why |\n|---|---|---|\n| Not building it | 3 | the bug stays |\n| Fix in place | 8 | ok |\nShared assumption: the bug is in this repo\nProbe: rg -l a.ts -> only src/a.ts\n\nChosen: Fix in place\n' > "$T/apnr.md"
printf 'Root cause: src/a.ts:3 does it\nBasis: request: "fix it"\n| Candidate | Rating | Why |\n|---|---|---|\n| Not building it | 3 | the bug stays |\n| Fix in place | 6 | misses siblings |\nShared assumption: the bug is in this repo\nProbe: rg -l a.ts -> only src/a.ts\n\nChosen: Fix in place\n' > "$T/ap6.md"
printf 'Root cause: src/a.ts:3 does it\nBasis: request: "fix it"\n| Candidate | Rating | Why |\n|---|---|---|\n| Not building it | 3 | the bug stays |\n| Fix in place | 8 | ok |\nShared assumption: the bug is in this repo\nProbe: rg -l a.ts -> only src/a.ts\n\nChosen: Rewrite\n' > "$T/apx.md"
rc=; for c in 'Root cause: unknown yet, logged at 12:30' '- **Root cause:** src/a.ts:3 does it' 'Root cause: none, a feature'; do printf '%s\nBasis: request: "fix it"\n| Candidate | Rating | Why |\n|---|---|---|\n| Not building it | 3 | the bug stays |\n| Fix in place | 8 | ok |\nShared assumption: the bug is in this repo\nProbe: rg -l a.ts -> only src/a.ts\n\nChosen: Fix in place\n' "$c" > "$T/aprc.md"; GR="$T/aprc-$((n=${n:-0}+1))"; git init -q "$GR"; git -C "$GR" -c user.name=t -c user.email=t@t commit -q --allow-empty -m a; rc="$rc $(cd "$GR" && bash "$R/bin/pr-steps" approach "$T/aprc.md" >/dev/null 2>&1; echo $?)"; done
check "BLOCK: an approach with no Root cause line citing a path:line, or one citing a time; a bold list item or a feature records" "1 1 0 0" "$(prs2 approach "$T/apnr.md")$rc"
check "BLOCK: an approach with one candidate" 1 "$(prs2 approach "$T/ap1.md")"
check "BLOCK: a chosen approach rated 6" 1 "$(prs2 approach "$T/ap6.md")"
check "BLOCK: a chosen approach that is no candidate" 1 "$(prs2 approach "$T/apx.md")"
grep -v '^Probe:' "$T/ap.md" > "$T/apnp.md"; sed 's/^Probe:.*/Probe:   -> nothing/' "$T/ap.md" > "$T/apne.md"
check "BLOCK: an approach with no Probe line, naming pull-request step 5, or with no run before its ->" "1 1 1" "$(prs2 approach "$T/apnp.md") $(cd "$G2" && bash "$R/bin/pr-steps" approach "$T/apnp.md" 2>&1 | grep -c "Probe: <the run.*pull-request step 5") $(prs2 approach "$T/apne.md")"
# the Basis line: the user's words, the goal's own failing run, a clean-cut error, or a report someone else wrote; never our own
apb() { printf 'Root cause: %s\n%s| Candidate | Rating | Why |\n|---|---|---|\n| Not building it | 3 | stays |\n| Fix it | 8 | ok |\nShared assumption: the bug is in this repo\nProbe: rg -l a.ts -> only src/a.ts\n\nChosen: Fix it\n' "$1" "$2" > "$T/apb.md"; (cd "$T/apbr" && bash "$R/bin/pr-steps" approach "$T/apb.md" >/dev/null 2>&1; echo $?); }
git init -q "$T/apbr"; git -C "$T/apbr" -c user.name=t -c user.email=t@t commit -q --allow-empty -m a  # its own repo: a recorded approach here reaches no other check
echo '{"user":{"login":"nitedani","type":"User"},"body":"The login page fails."}' > "$FX/repos_o_r_issues_5"; echo '{"user":{"login":"nitedani","type":"User"},"body":"<img src=\"https://github.com/claude.png\" width=\"20\" height=\"20\" alt=\"Claude\"> *Claude wrote this.*\n\nA finding."}' > "$FX/repos_o_r_issues_6"; echo '{"user":{"login":"nitedani-agent","type":"User"},"body":"<img src=\"https://github.com/claude.png\" width=\"20\" height=\"20\" alt=\"Claude\"> *Claude wrote this.*\n\nA finding."}' > "$FX/repos_o_r_issues_comments_77"; echo '{"user":{"login":"nitedani-agent","type":"User"},"body":"<img src=\"https://github.com/google-antigravity.png\" width=\"20\" height=\"20\" alt=\"Antigravity\"> *Gemini 4 Neon (Antigravity, high effort) wrote this.*\n\nA finding."}' > "$FX/repos_o_r_issues_comments_79"; echo '{"user":{"login":"renovate[bot]","type":"Bot"},"body":"Update x"}' > "$FX/repos_o_r_pulls_comments_78"
python3 -c 'import json,sys; json.dump({"user":{"login":"nitedani","type":"User"},"body":"\u6f22" * 44000}, open(sys.argv[1], "w"))' "$FX/repos_o_r_issues_7"
check "a person's issue of 132 KB (44,000 CJK characters) records as Basis" 0 "$(apb src/a.ts:3 $'Basis: https://github.com/o/r/issues/7\n')"
check "the Basis forms record: the user's words, the goal's failing run, a clean-cut error, a person's issue (the posting account's own included), a GitLab issue, a markdown link" "0 0 0 0 0 0" \
  "$(apb src/a.ts:3 $'Basis: request: "fix the login"\n') $(apb src/a.ts:3 $'Basis: goal: pnpm build -> error TS2304: Cannot find name x\n') $(apb src/a.ts:3 $'Basis: clean-cut: node a.js -> TypeError: x is undefined\n') $(apb src/a.ts:3 $'Basis: https://github.com/o/r/issues/5\n') $(apb src/a.ts:3 $'Basis: https://gitlab.com/o/r/-/issues/5\n') $(apb src/a.ts:3 $'Basis: [the report](https://github.com/o/r/issues/5)\n')"
check "BLOCK: no Basis line, a probe in no named form, an agent's PR or comment (badged, whichever account, Antigravity's too), a bot's review comment, an issue gh can't read, an agent's PR for a reshape too" "1 1 1 1 1 1 1 1" \
  "$(apb src/a.ts:3 '') $(apb src/a.ts:3 $'Basis: engine-strict refuses Node 22\n') $(apb src/a.ts:3 $'Basis: https://github.com/o/r/pull/6\n') $(apb src/a.ts:3 $'Basis: https://github.com/o/r/issues/5#issuecomment-77\n') $(apb src/a.ts:3 $'Basis: https://github.com/o/r/issues/5#issuecomment-79\n') $(apb src/a.ts:3 $'Basis: https://github.com/o/r/issues/9\n') $(apb src/a.ts:3 $'Basis: https://github.com/o/r/pull/6/files#r78\n') $(apb 'none, a reshape for the goal' $'Basis: https://github.com/o/r/pull/6\n')"
rm -f "$FX/repos_o_r_issues_5" "$FX/repos_o_r_issues_6" "$FX/repos_o_r_issues_7" "$FX/repos_o_r_issues_comments_77" "$FX/repos_o_r_issues_comments_79" "$FX/repos_o_r_pulls_comments_78"
check "BLOCK: gh pr ready after refused approach records" 2 "$(ready)"
check "an approach with three rated candidates and a chosen 8 records, with no Browser line" 0 "$(prs2 approach "$T/ap.md")"
glab() { python3 -c 'import json,sys; print(json.dumps({"tool_input":{"command":sys.argv[1]},"cwd":sys.argv[2]}))' "$1" "${2:-$T}" | python3 "$R/hooks/pre-bash-guard.py" >/dev/null 2>&1; echo $?; }
mkdir -p "$HOME/.config/pnpm"; echo '//registry.npmjs.org/:_authToken=x' > "$HOME/.npmrc"; cp "$HOME/.npmrc" "$HOME/.config/pnpm/config.yaml"
check "BLOCK: printing a credential file; counting a line in it, or a file that isn't one, passes" "2 2 2 0 0" "$(glab "cat $HOME/.npmrc") $(glab 'cat ~/.config/pnpm/config.yaml') $(glab "grep token $HOME/.npmrc") $(glab "grep -c registry $HOME/.npmrc") $(glab "cat $T/tr.jsonl")"
check "BLOCK: setting a draft's file time (touch -d / -r, also after a cd into drafts/); a plain touch elsewhere passes" "2 2 0 0" "$(glab "cd /w/drafts/vike-1707 && touch -d 2024-06-20T12:26:20Z proposal.parent.md") $(glab "touch -r a.md /w/drafts/x/thread-context.md") $(glab "touch /w/drafts/x/new.md") $(glab "touch -d yesterday /tmp/stamp")"
check "BLOCK: gate-pass and a post in one command (a pipe hid its refusal); gate-pass alone passes" "2 2 0" "$(glab "gate-pass /w/drafts/19/body.md /w/drafts/19/body.review.out | tail -1 && gh issue edit 19 --body-file /w/drafts/19/body.md") $(glab "gate-pass /w/d/r.md /w/d/r.review.out; gh api repos/o/r/issues/5/comments -F body=@/w/d/r.md") $(glab "gate-pass /w/drafts/19/body.md /w/drafts/19/body.review.out")"
# pre-bash-guard: a PR title is drafted in a file, never typed inline
echo '[]' > "$FX/repos_o_r_issues_5_timeline_per_page_100"
guard() { python3 -c 'import json,sys; print(json.dumps({"tool_input":{"command":sys.argv[1]},"cwd":sys.argv[2],"agent_id":sys.argv[3]}))' "$1" "$T" "${2:-}" | python3 "$R/hooks/pre-bash-guard.py" 2>"$T/err"; echo $?; }
check "BLOCK: a playwright install into the shared cache, naming channel: 'chrome' before the private install; into a private folder, or the playwright packages from a package manager, pass" "2 2 2 2 1 0 0 0 0" "$(guard "pnpm exec playwright install chromium") $(guard "cd repo && npx playwright install --with-deps") $(guard "node node_modules/playwright/cli.js install chromium") $(guard "node node_modules/playwright-core/cli.js install chromium") $(grep -c "channel: 'chrome'.*PLAYWRIGHT_BROWSERS_PATH=" "$T/err") $(guard "PLAYWRIGHT_BROWSERS_PATH=/w/.pw npx playwright install chromium") $(guard "pnpm install -D @playwright/test") $(guard "pnpm add playwright") $(guard "npm i playwright")"
check "BLOCK: a PR title typed inline (create, edit, -t), naming the title file; a title from its file passes" "2 1 2 2 0 0" "$(guard "gh pr create --draft --title 'Fix the thing' --body-file $T/b.md") $(grep -c 'drafts/title.md.*last 10 merged titles.*pull-request step 7' "$T/err") $(guard "gh pr edit 5 --title 'Fix it'") $(guard 'gh pr edit 5 -t Fix') $(GH_WATCH_ME=me guard 'gh pr edit 5 -R o/r --title "$(cat /w/drafts/title.md)"') $(guard 'gh pr create --draft --title "$(cat /w/drafts/title.md)" --body-file /w/b.md' >/dev/null; grep -c 'typed inline' "$T/err")"
check "a PATCH of a PR or issue setting no body, title or state passes: its base, its milestone, through {owner}/{repo} or a full URL" "0 0 0 0" "$(guard 'gh api -X PATCH repos/o/r/pulls/436 -f base=main') $(guard 'gh api -X PATCH repos/o/r/issues/5 -F milestone=3') $(guard "gh api -X PATCH 'repos/{owner}/{repo}/pulls/436' -f base=main") $(guard 'gh api -X PATCH https://api.github.com/repos/o/r/pulls/436 -f base=main')"
pp=; for c in 'gh api -X PATCH repos/o/r/pulls/436 -f title=x' 'gh api -X PATCH repos/o/r/issues/5 -f body=x' 'gh api -X PATCH repos/o/r/pulls/436 -f base=main -f title=x' 'gh api -X PATCH repos/o/r/pulls/436 --raw-field=body=x' 'gh api -X PATCH repos/o/r/pulls/436 -f "$F"'; do
  pp="$pp $(guard "$c") $(grep -c 'post from a draft file' "$T/err")"; done
check "BLOCK: a PATCH of a PR or issue typing a body or title, beside another field or not, or a field name computed when it runs" " 2 1 2 1 2 1 2 1 2 1" "$pp"
ps=; for c in 'gh api -X PATCH repos/o/r/pulls/436 -f state=closed' 'gh api -X PATCH repos/o/r/issues/5 -F state=closed' 'gh api -X PATCH repos/o/r/pulls/436 -f base=main -f state=closed' 'gh api -X PATCH https://api.github.com/repos/o/r/issues/5 --field=state=open' "gh api -X PATCH 'repos/{owner}/{repo}/pulls/436' -f state=closed"; do
  ps="$ps $(guard "$c")"; done
check "BLOCK: a PATCH of a PR's or issue's state, beside another field or not, keeps the draft rule" " 2 2 2 2 2" "$ps"
check "BLOCK: no field, an --input, a POST, a PATCH of anything else and a GraphQL mutation keep the draft rule" "2 2 2 2 2" "$(guard 'gh api -X PATCH repos/o/r/pulls/436') $(guard 'gh api -X PATCH repos/o/r/pulls/436 --input /w/nogate.json') $(guard 'gh api repos/o/r/pulls -f base=main -f head=x') $(guard 'gh api -X PATCH repos/o/r/milestones/1 -f state=closed') $(guard "gh api graphql -f 'query=mutation { markPullRequestReadyForReview(input: {pullRequestId: \"P\"}) { clientMutationId } }'")"
tf=; for ep in repos/o/r 'repos/{owner}/{repo}' https://api.github.com/repos/o/r; do for c in "-X POST $ep/git/refs -f ref=refs/heads/x -f sha=abc" "-X PATCH $ep -f default_branch=main" "-X PUT $ep/actions/permissions -F enabled=true -f allowed_actions=all" "-X PATCH $ep/git/refs/heads/x -f sha=abc -F force=true" \
  "-X PUT $ep/actions/permissions/workflow -f default_workflow_permissions=read" "-X PATCH $ep -F delete_branch_on_merge=true" "-X POST $ep/actions/runs/5/cancel" "-X PUT $ep/actions/workflows/ci.yml/enable" "-X PATCH $ep/issues/5 -f labels[]=bug" "-X PATCH $ep/issues/5 -f type=Bug"; do
  tf="$tf$(guard "gh api $c")"; done; done
check "a write whose every field is text-free passes: a branch ref, a default branch, Actions permissions, a repo setting, labels[], an issue type; a run cancel and a workflow enable without fields; through {owner}/{repo} or a full URL" 000000000000000000000000000000 "$tf"
tb=; for c in '-X PATCH repos/o/r -f description=x' '-X PATCH repos/o/r -f default_branch=main -f description=x' '-X PATCH repos/o/r -f name=x' '-X PATCH repos/o/r -F private=false' '-X PATCH gists/aa11 -f description=x' \
  '-X POST repos/o/r/git/commits -f message=x -f tree=abc' '-X PUT repos/o/r/contents/a.md -f message=x -f content=eA==' '-X POST repos/o/r/pulls -F issue=5 -f head=x -f base=main' '-X PUT repos/o/r/pulls/1/merge' \
  '-X PUT repos/o/r/pulls/1/merge -f merge_method=squash' '-X PATCH repos/o/r -f "$F"' '-X POST repos/o/r/git/refs -f ref=refs/heads/x --input /w/nogate.json' '-X PATCH repos/o/r'; do tb="$tb $(guard "gh api $c")"; done
check "BLOCK: a write with a text field or one it doesn't know beside text-free ones, a visibility flip, a merge, a field name computed when it runs, an --input or no field keeps the draft rule" " 2 2 2 2 2 2 2 2 2 2 2 2 2" "$tb"
tm=; for ep in repos/o/r 'repos/{owner}/{repo}' https://api.github.com/repos/o/r; do for m in merge merge-async; do tm="$tm $(guard "gh api -X PUT $ep/pulls/1/$m -f sha=0123456789abcdef0123456789abcdef01234567")"; done; done
check "BLOCK: a merge through gh api, sync or async by a PR's sha alone, or by a base and head, whatever its fields" " 2 2 2 2 2 2 2" "$tm $(guard 'gh api -X POST repos/o/r/merges -f base=main -f head=x')"
check "BLOCK: the refusal names the fields not known to post no text, and none when there are none" "1 1" "$(guard 'gh api -X PATCH repos/o/r -f default_branch=main -f description=x' >/dev/null; grep -c 'post from a draft file.*TEXT_FREE): description$' "$T/err") $(guard 'gh api -X PATCH repos/o/r' >/dev/null; grep -c 'passed the gate$' "$T/err")"
check "BLOCK: a GraphQL refusal names no REST field" "2 0" "$(guard "gh api graphql -f 'query=mutation { updateLabel(input: {id: \"L\", name: \"x\"}) { clientMutationId } }'") $(grep -c 'TEXT_FREE' "$T/err")"
printf '[{"event":"renamed","actor":{"login":"brillout"},"created_at":"2026-10-14T21:50:52Z","rename":{"from":"a","to":"b"}}]' > "$FX/repos_o_r_issues_7_timeline_per_page_100"
echo '[]' > "$FX/repos_o_r_issues_9_timeline_per_page_100"
printf '[{"event":"renamed","actor":{"login":"brillout"},"created_at":"2026-10-14T21:50:52Z"},{"event":"renamed","actor":{"login":"me"},"created_at":"2026-10-14T22:00:00Z"}]' > "$FX/repos_o_r_issues_8_timeline_per_page_100"
check "BLOCK: retitling a PR whose title a maintainer set, naming him; our own last title, or no rename, passes" "2 1 0 0" "$(GH_WATCH_ME=me guard 'gh pr edit 7 -R o/r --title "$(cat /w/drafts/title.md)"') $(grep -c 'brillout set this PR.s title' "$T/err") $(GH_WATCH_ME=me guard 'gh pr edit 8 -R o/r --title "$(cat /w/drafts/title.md)"') $(GH_WATCH_ME=me guard 'gh pr edit 9 -R o/r --title "$(cat /w/drafts/title.md)"')"
printf 'fix: deprecate `vike/fetch` (closes #3608)\n' > "$T/title.md"; printf 'fix: two\nlines.\n' > "$T/title2.md"
check "post-lint --kind title passes one line and records it; two lines fail" "0 1 1" "$("$R/bin/post-lint" "$T/title.md" --kind title >/dev/null; echo $?) $([ -s "$T/title.md.lint.sha" ] && echo 1) $("$R/bin/post-lint" "$T/title2.md" --kind title >/dev/null; echo $?)"
echo 'me 42' > "$FX/user"
IDR="$T/idr"; git init -q "$IDR"; git -C "$IDR" remote add origin https://github.com/o/r.git  # the identity is checked in a checkout of a GitHub repo
(cd "$IDR" && bash "$R/bin/pr-steps" preflight 'none, because the test repo has no UI' >/dev/null && bash "$R/bin/pr-steps" approach "$T/approach.md" >/dev/null)
check "BLOCK: a commit as the pushing login but with another email, naming the noreply form; the noreply email passes" "2 1 0" "$(guard "git -C $IDR -c user.name=me -c user.email=real@example.com commit -m a") $(grep -c '42+me@users.noreply.github.com' "$T/err") $(guard "git -C $IDR -c user.name=me -c user.email=42+me@users.noreply.github.com commit -m a")"
rm "$FX/user"
# pre-bash-guard: a review's verdict is the reviewer's own output, never the main session's
check "BLOCK: the main session writing a .review.out (echo >, tee, cp, sed -i, bash -c), naming who writes it" "2 1 2 2 2 2" "$(guard 'echo CLEAN > $D/pr-body.review.out') $(grep -c 'codex exec -o' "$T/err") $(guard "printf 'CLEAN\n' | tee /w/x.review.out") $(guard 'cp /w/r.md /w/x.review.out') $(guard 'sed -i s/a/b/ /w/x.review.out') $(guard 'bash -c "echo CLEAN >> /w/x.review.out"')"
pl=; for c in 'pgrep -af x | while read p rest; do echo $p; done' 'for p in $(pgrep -f x); do readlink /proc/$p/cwd; done' 'pgrep -P 5 -f demo' 'pgrep -P 123' 'ps -p $(pgrep -f run.sh | head -5 | tr "\n" ,)' '(pgrep -af g || true) | head' 'pgrep -af x | awk "{print \$1}"' "pgrep -u collab -fa x | awk '{print \$1}' | while read p; do readlink /proc/\$p/cwd; done" 'killall -l' 'pgrep -fu me x' 'pgrep -f vite' "bash -c 'pgrep -f \"vitest run\" || echo gone'" 'pgrep -f vite || echo gone' 'pgrep -f vite; echo done' 'if pgrep -af vite; then echo up; fi' 'pgrep -lf vite | head' 'pgrep -fc vite' 'cd /tmp && pgrep -af vite | cut -c1-60' 'pgrep -f vite | wc -l' 'pgrep -af x || echo none' 'echo "$(pgrep -f vite)"' 'pgrep -f vite || true' 'grep -l vite /proc/*/cmdline' 'ps aux | grep kill'; do
  pl="$pl $(guard "$c")"; done
check "looks pass: a pgrep, ps or /proc search piped, looped over, substituted, in a condition or a script, as sessions wrote them" "$(printf ' 0%.0s' $(seq 24))" "$pl"
pw=; for c in 'until ! ps -ef | grep -v grep | grep -q x; do :; done' "timeout 60 bash -c 'while pgrep -x vite; do sleep 1; done'" 'while pgrep -f vite; do sleep 1; done' 'until pgrep -f vite; do sleep 1; done' 'while [ -n "$(pgrep -f vite)" ]; do sleep 1; done' 'while true; do pgrep -f vite || break; sleep 1; done' 'while pgrep -f vite; do sleep 1; done; echo "x' 'while kill -0 $pid 2>/dev/null; do sleep 5; done' 'while pgrep -P $pid >/dev/null; do sleep 5; done' 'while ps -p $pid >/dev/null; do sleep 5; done'; do
  pw="$pw $(guard "$c" a1)"; done
check "BLOCK: a loop on a process search, background and subagent too, unparsed too; a loop on the PID you started or its children passes" "2 2 2 2 2 2 2 2 0 0 0" "$(wait_guard 'while ps aux | grep -q [v]ite; do sleep 1; done' true)$pw"
ps_=; for c in 'P=$(ps aux | awk "/vite/{print \$2}"); kill $P' 'ps aux | grep vite | awk "{print \$2}" | xargs kill' 'pkill vite' 'kill -9 -1' 'pids=$(pidof node); kill $pids' "kill \$(cat /proc/*/stat | awk '{print \$1}')" 'kill $(pgrep -f vite)' 'pgrep -af vite | xargs -r kill -9' 'for p in $(pgrep -f vite); do kill $p; done' 'pgrep -af vite | while read p rest; do kill $p; done' "pgrep -af vite | awk '{system(\"kill \" \$1)}'" "pgrep -af vite | python3 -c 'import os,sys; [os.kill(int(l.split()[0]),9) for l in sys.stdin]'" "pgrep -af vite | xargs -I{} sh -c 'kill {}'" 'pkill -9 -f x' 'pkill --full x' 'killall vite' \
    'vite & pid=$!; sleep 3; pgrep -af vite; kill $pid' 'vite & pid=$!; pgrep -af vite; kill -- -$pid' 'pgrep -af vite; kill %1' 'pgrep -af vite; kill 1234' 'pgrep -f vite && kill 1' 'kill $pid' 'pkill -P $pid' 'killall -l'; do
  ps_="$ps_ $(guard "$c")"; done
check "BLOCK: a signal to what a search picked (pkill, killall, kill -1, a kill via a substitution, xargs, a loop or an interpreter); the PID you started, its children, a job or a literal PID passes" "$(printf ' 2%.0s' $(seq 16))$(printf ' 0%.0s' $(seq 8))" "$ps_"
check "BLOCK: a kill of a variable a search wrote, though it also held \$! (before, after, as an argument's text); the only write \$! passes, and a quoted 'p=\$!' sets nothing" "2 2 2 2 2 2 0 0" "$(guard 'vite & p=$!; p=$(pgrep -f vite); kill $p') $(guard 'p=$(pgrep -f vite); kill $p; vite & p=$!') $(guard "echo 'p=\$!'; p=\$(pgrep -f vite); kill \$p") $(guard 'vite & p=$!; export p=$(pgrep -f vite); kill $p') $(guard 'vite & p=$!; read p < <(pgrep -f vite); kill $p') $(guard 'vite & p=$!; for p in $(pgrep -f vite); do kill $p; done') $(guard "pgrep -af vite; 'p=\$!'; kill \$p") $(guard 'vite & p=$!; pgrep -af vite; kill $p')"
check "a kill of PIDs read from a pid file or a search by parent PID passes beside a search that only looks, copied too; BLOCK: a variable a search wrote, copied too, a positional parameter, a file a search wrote read back; the PID you started passes beside it, unless also read back" "0 0 0 0 2 2 2 2 2 2 2 2 2 0 2" "$(guard 'P=$(cat f.pid); pgrep -a x; kill $P') $(guard 'D=$(cat f.pid); B=$(pgrep -P $D); ps -eo pid,cmd; kill $D $B') $(guard 'pgrep -af vite; kill $pid') $(guard 'B=$(cat f.pid); C=$B; pgrep -a x; kill $C') $(guard 'B=$(pgrep x); kill $B') $(guard 'B=$(pgrep x); C=$B; kill $C') $(guard "bash -c 'kill \$1' _ \$(pgrep x)") $(guard 'f() { kill $1; }; f $(pgrep x)') $(guard 'f() { kill ${2}; }; f 1 $(pgrep x)') $(guard 'pgrep x > p.txt; P=$(cat p.txt); kill $P') $(guard 'pgrep x > p.txt; P=$(< p.txt); kill $P') $(guard 'pgrep x | tee p.txt; P=$(cat p.txt); kill $P') $(guard 'B=`pgrep x`; kill -9 -$B') $(guard 'sleep 1 & P=$!; pgrep x > p.txt; kill $P') $(guard 'sleep 1 & P=$!; pgrep x > p.txt; P=$(cat p.txt); kill $P')"
check "a redirection is no kill target nor part of killall -l: the PID you started, a literal PID and a signal listing pass redirected; BLOCK: a redirected kill of what a search picked" "0 0 0 0 0 2 2" "$(guard 'vite & p=$!; pgrep -af vite; kill $p >/dev/null') $(guard 'pgrep -af vite; kill 123456789 >/dev/null') $(guard 'pgrep -af vite; kill 1234 2>&1') $(guard 'killall -l >/dev/null') $(guard 'killall -l 2>/dev/null') $(guard 'p=$(pgrep -f vite); kill $p >/dev/null') $(guard 'pgrep -af vite | xargs kill >/dev/null')"
check "a kill that sends no signal (-0, -s 0, -n 0, -l, -L) after a process search passes; BLOCK: -9, a substitution and -s TERM still refused" "0 0 0 0 0 0 2 2 2" "$(guard 'pgrep -af vite; kill -0 $pid') $(guard 'pgrep -af vite; kill -s 0 $pid') $(guard 'pgrep -af vite; kill -n 0 $pid') $(guard 'pgrep -af vite; kill -l TERM') $(guard 'pgrep -af vite; kill -l SIGTERM') $(guard 'pgrep -af vite; kill -L') $(guard 'p=$(pgrep -f vite); kill -9 $p') $(guard 'kill $(pgrep -f vite)') $(guard 'kill -s TERM $(pgrep x)')"
check "BLOCK: ps selecting by user, name, group, terminal or all, a numeric value or a -p beside it too; ps by PIDs or parent PIDs alone passes" "2 2 2 2 2 2 2 0 0 0 0 0 0 0 0" "$(guard 'p=$(ps -u 1000 -o pid=); kill $p' a1) $(guard 'while ps -u 1000 -o pid= | grep -q 123; do sleep 1; done' a1) $(guard 'p=$(ps -p 1 -C node -o pid=); kill $p' a1) $(guard 'while ps -p 1 -e; do sleep 1; done' a1) $(guard 'while ps -g 5 -o pid=; do sleep 1; done' a1) $(guard 'while ps -t 1 -o pid=; do sleep 1; done' a1) $(guard 'while ps -p 1 ax; do sleep 1; done' a1) $(guard 'while ps -p1,2 -o pid=; do sleep 1; done' a1) $(guard 'while ps --ppid 1 -o pid=; do sleep 1; done' a1) $(guard 'while ps -q 1; do sleep 1; done' a1) $(guard 'while ps 1234; do sleep 1; done' a1) $(guard 'while ps -fp 1234; do sleep 1; done' a1) $(guard 'while ps -o pid= -p $pid; do sleep 5; done' a1) $(guard 'while ps -p "$pid" -o user,args; do sleep 5; done' a1) $(guard 'while ps --pid 1 --format args; do sleep 1; done' a1)"
check "BLOCK: pkill -f behind wrappers (timeout, netns-run, nice, ionice) and inside their bash -c; a plain timeout run passes" "2 2 2 0" "$(guard "timeout 200 netns-run bash -c 'pnpm build; pkill -f \"vike preview\"; true'") $(guard 'nice -n 19 ionice -c3 pkill -f vite') $(guard 'timeout -k 5 60 pkill -f vite') $(guard 'timeout 60 nice -n 19 pnpm test')"
check "reading a .review.out, gate-pass, a claude -p reviewer's stdout and an agent writing its own output pass" "0 0 0 0" "$(guard 'cat /w/x.review.out > /w/copy.md') $(guard 'gate-pass /w/x.md /w/x.review.out') $(guard 'claude -p "$(cat /w/p.md)" > /w/x.review.out') $(guard 'echo CLEAN > /w/x.review.out' a1)"
# a reviewer launched from a shell gets the same post-lint check as an agent, and its launch records the text it is handed
SL="$T/drafts/sl"; mkdir -p "$SL"; printf 'Fixed in abc1234.\n' > "$SL/b.md"; echo CLEAN > "$SL/b.review.out"; sl_sha=$(sha256sum "$SL/b.md" | cut -d' ' -f1)
check "BLOCK: codex exec -o <out> on a draft with no passing post-lint, naming post-lint" "2 1" "$(guard "codex exec --skip-git-repo-check -o $SL/b.review.out \"\$(cat $SL/p.md)\" < /dev/null") $(grep -c 'no passing post-lint' "$T/err")"
printf %s "$sl_sha" > "$SL/b.md.lint.sha"
check "codex exec -o <out> and claude -p > <out-r2> record the launched text, and the earlier verdict is set aside" "0 $sl_sha CLEAN 0 $sl_sha" "$(guard "codex exec --skip-git-repo-check -o $SL/b.review.out \"\$(cat $SL/p.md)\" < /dev/null") $(cut -d' ' -f1 "$SL/b.review.out.launch") $(cat "$SL/b.review.out.prev") $(guard "claude -p --effort high < $SL/p.md > $SL/b.review-r2.out") $(cut -d' ' -f1 "$SL/b.review-r2.out.launch")"
check "codex exec -o \"\$out\" and claude -p > \"\$out\", the output in a variable, record their launch" "0 $sl_sha 0 $sl_sha" "$(guard "out=$SL/b.review-r4.out; codex exec --skip-git-repo-check -o \"\$out\" \"\$(cat $SL/p.md)\" < /dev/null") $(cut -d' ' -f1 "$SL/b.review-r4.out.launch" 2>&1) $(guard "out=$SL/b.review-r5.out; claude -p < $SL/p.md > \"\$out\"") $(cut -d' ' -f1 "$SL/b.review-r5.out.launch" 2>&1)"
mkdir -p "$T/drafts/amb"; for n in a b; do printf 'Draft %s.\n' "$n" > "$T/drafts/amb/$n.md"; sha256sum "$T/drafts/amb/$n.md" | cut -d' ' -f1 | tr -d '\n' > "$T/drafts/amb/$n.md.lint.sha"; echo CLEAN > "$T/drafts/amb/$n.review.out"; done
check "BLOCK: a reviewer's output that may be one of two paths (a reassignment in an untaken branch), naming the fix; both verdicts stay in place" "2 1 CLEAN CLEAN" "$(guard "out=$T/drafts/amb/a.review.out; if false; then out=$T/drafts/amb/b.review.out; fi; codex exec --skip-git-repo-check -o \"\$out\" \"\$(cat $SL/p.md)\" < /dev/null") $(grep -c 'pass its absolute path, written out or assigned once' "$T/err") $(cat "$T/drafts/amb/a.review.out") $(cat "$T/drafts/amb/b.review.out")"
check "BLOCK: a reviewer's launch in a command another segment of which is refused leaves its earlier verdict and records nothing" "2 CLEAN none" "$(echo CLEAN > "$SL/b.review-r6.out"; guard "codex exec --skip-git-repo-check -o $SL/b.review-r6.out \"\$(cat $SL/p.md)\" < /dev/null; gh pr create --draft --title Fix --body-file /w/b.md") $(cat "$SL/b.review-r6.out") $([ -e "$SL/b.review-r6.out.launch" ] && echo launch || echo none)"
mkdir -p "$T/drafts/sn"; printf 'Fixed.\n' > "$T/drafts/sn/body.md"
check "BLOCK: a shell-launched reviewer writing a drafts/ output not named after its draft (codex -o review.out, claude -p > body.out), naming the rename" "2 1 2 1" "$(guard "codex exec --skip-git-repo-check -o $T/drafts/sn/review.out \"\$(cat $SL/p.md)\" < /dev/null") $(grep -c 'name it <name>.review.out' "$T/err") $(guard "claude -p < $SL/p.md > $T/drafts/sn/body.out") $(grep -c 'name it <name>.review.out' "$T/err")"
check "BLOCK: a loop's reviewers writing several review outputs, naming the fix" "2 1" "$(guard "for f in a b; do codex exec --skip-git-repo-check -o $T/drafts/amb/\$f.review.out \"\$(cat $SL/p.md)\" < /dev/null; done") $(grep -c 'pass its absolute path, written out or assigned once' "$T/err")"
printf 'src/a' > "$T/review-key"
check "BLOCK: a reviewer's output with a computed basename in drafts/ (codex -o, claude -p >), naming the fix" "2 1 2" "$(guard "stem=\$(cat $T/review-key); codex exec --skip-git-repo-check -o \"$T/drafts/amb/\${stem##*/}.review.out\" \"\$(cat $SL/p.md)\" < /dev/null") $(grep -c 'pass its absolute path, written out or assigned once' "$T/err") $(guard "stem=\$(cat $T/review-key); claude -p < $SL/p.md > \"$T/drafts/amb/\${stem##*/}.review.out\"")"
check "BLOCK: a reviewer's output that may be one of two misnamed drafts/ outputs" 2 "$(guard "out=$T/drafts/sn/a.out; if false; then out=$T/drafts/sn/b.out; fi; codex exec --skip-git-repo-check -o \"\$out\" \"\$(cat $SL/p.md)\" < /dev/null")"
F1="$T/drafts/r1"; mkdir -p "$F1"; printf 'Fixed.\n' > "$F1/title.md"; f1_sha=$(sha256sum "$F1/title.md" | cut -d' ' -f1); printf %s "$f1_sha" > "$F1/title.md.lint.sha"
check "a claude -p reviewer's stderr file is a plain write: only its stdout target is its verdict, recorded" "0 $f1_sha" "$(guard "claude -p < \"$F1/prompt.md\" > \"$F1/title.review-r3.out\" 2> \"$F1/review-stderr.out\"") $(cut -d' ' -f1 "$F1/title.review-r3.out.launch" 2>&1)"
SA="$T/standalone"; mkdir -p "$SA"; printf 'A title\n' > "$SA/title.md"
check "a standalone reviewer's <name>.review.out outside drafts/, beside an unlinted <name>.md, passes unrecorded" "0 none" "$(guard "folder=$SA; codex exec --skip-git-repo-check -o \"\$folder/title.review.out\" \"Review the title\" < /dev/null") $([ -e "$SA/title.review.out.launch" ] && echo launch || echo none)"
check "BLOCK: gate-pass on a review output outside drafts/, naming where drafts live" "1 1" "$(echo CLEAN > "$SA/title.review.out"; MERGEWORTHY_BADGE=off GATED_POSTS="$T/gp.txt" "$R/bin/gate-pass" "$SA/title.md" "$SA/title.review.out" --kind title >"$T/sa.out" 2>&1; echo $?) $(grep -c 'only a post.s review there records its launch' "$T/sa.out")"
check "a shell-launched output naming no review output passes though it isn't one known path: a loop's variable, \$(mktemp)" "0 0" "$(guard "for f in a b; do out=$T/\$f.txt; codex exec --skip-git-repo-check -o \"\$out\" \"\$(cat $SL/p.md)\" < /dev/null; done") $(guard "codex exec --skip-git-repo-check -o \"\$(mktemp)\" \"\$(cat $SL/p.md)\" < /dev/null")"
check "a shell-launched reviewer's output whose real path is outside drafts/ (drafts/../summary.out) passes" 0 "$(guard "codex exec --skip-git-repo-check -o $T/drafts/../summary.out \"\$(cat $SL/p.md)\" < /dev/null")"
check "BLOCK: the main session writing a launch record or a set-aside verdict, naming the hook, or a round's output" "2 1 2 2" "$(guard "echo x > $SL/b.review.out.launch") $(grep -c 'written by the hook' "$T/err") $(guard "mv $SL/b.review.out.prev $SL/b.review.out.prev") $(guard "echo CLEAN > $SL/b.review-r3.out")"
check "BLOCK: a round's output or its launch record under a computed name, a round counted from the folder, by the verdict check" "2 1 2 1" "$(guard "n=\$(ls $SL | wc -l); echo CLEAN > $SL/b.review-r\$n.out") $(grep -c 'Never write a verdict yourself' "$T/err") $(guard "n=\$(ls $SL | wc -l); cp $SL/b.md \"$SL/b.review-r\$n.out.launch\"") $(grep -c 'written by the hook' "$T/err")"
check "BLOCK: glab mr create, not a draft, outside a converged repo" 2 "$(glab 'glab mr create --title x')"
check "BLOCK: glab mr update --ready outside a converged repo" 2 "$(glab 'glab mr update 5 --ready')"
check "glab mr create --draft passes on a branch with its approach" 0 "$(MERGEWORTHY_WATCHER=off glab 'glab mr create --draft --title x' "$G2")"
check "glab mr create --wip passes there too" 0 "$(MERGEWORTHY_WATCHER=off glab 'glab mr create --wip --title x' "$G2")"
check "gh pr ready passes once all five steps and the approach hold" 0 "$(ready)"
GB="$FX/projects_acme%2Fapp_merge_requests_5"
for pj in acme acme.inc; do for r in app other; do echo '[]' > "$FX/projects_${pj}%2F${r}_merge_requests_state_opened_scope_created_by_me_per_page_100"; done; done  # no other open MR of ours (check_union, #188)
check "glab mr update --ready passes there too" 0 "$(prhead "$G2" "$FX/glmr_view_5" https://gitlab.com/acme/app/-/merge_requests/5; python3 -c 'import json,sys; print(json.dumps({"tool_input":{"command":"glab mr update 5 --ready -R gitlab.com/acme/app"},"cwd":sys.argv[1]}))' "$G2" | python3 "$R/hooks/pre-bash-guard.py" >/dev/null 2>&1; echo $?)"
check "BLOCK: glab mr update --ready from another checkout, naming the MR's head" "2 1" "$(python3 -c 'import json,sys; print(json.dumps({"tool_input":{"command":"glab mr update 5 --ready -R gitlab.com/acme/app"},"cwd":sys.argv[1]}))' "$TCO" | python3 "$R/hooks/pre-bash-guard.py" >/dev/null 2>"$T/err"; echo $?) $(grep -c "https://gitlab.com/acme/app/-/merge_requests/5's head $(git -C "$G2" rev-parse --short=10 HEAD) ready, and this checkout's HEAD is $(git -C "$TCO" rev-parse --short=10 HEAD)" "$T/err")"
echo 'gitlab.com/acme/app!5: the MR leaks a timer' > "$TASKW/defects-open.md"
glready() { prhead "$G2" "$FX/glmr_view_5" https://gitlab.com/acme/app/-/merge_requests/5; python3 -c 'import json,sys; print(json.dumps({"tool_input":{"command":"glab mr update 5 --ready -R gitlab.com/acme/app"},"cwd":sys.argv[1]}))' "$G2" | python3 "$R/hooks/pre-bash-guard.py" 2>"$T/err" >/dev/null; echo $?; }
echo '{"description": "No notes."}' > "$GB"
check "BLOCK: glab mr update --ready with an open line for the MR and no row in its description, naming the line" "2 1" "$(glready) $(grep -c 'leaks a timer' "$T/err")"
check "BLOCK: a line naming the MR without its host is on gitlab.com" 2 "$(echo 'acme/app!5: the MR leaks a timer' > "$TASKW/defects-open.md"; glready)"
echo '{"description": "| Note | Kind | Blocks merge | Next |\n|---|---|---|---|\n| The MR leaks a timer | bug | yes | the next push |"}' > "$GB"
check "with the row in the MR's description, it passes" 0 "$(glready)"
check "BLOCK: with an open line for an MR of the project, a ready naming no MR, asking for its number" "2 1" "$(python3 -c 'import json,sys; print(json.dumps({"tool_input":{"command":"glab mr update --ready -R gitlab.com/acme/app"},"cwd":sys.argv[1]}))' "$G2" | python3 "$R/hooks/pre-bash-guard.py" >/dev/null 2>"$T/err"; echo $?) $(grep -c "pass the MR's number" "$T/err")"
# the MR the command acts on: its positional iid, URL or branch (else the checked-out one), never an option's value (#197 Loop A 1)
glr() { prhead "$G2" "$FX/glmr_view_5" https://gitlab.com/acme/app/-/merge_requests/5; python3 -c 'import json,sys; print(json.dumps({"tool_input":{"command":sys.argv[1]},"cwd":sys.argv[2]}))' "$1" "$G2" | python3 "$R/hooks/pre-bash-guard.py" 2>"$T/err" >/dev/null; echo $?; }
echo '{"description": "No notes."}' > "$GB"; echo 'gitlab.com/acme/app!5: the MR leaks a timer' > "$TASKW/defects-open.md"
GLB="$FX/projects_acme%2Fapp_merge_requests_state_opened_source_branch_"
echo '[{"iid": 7}]' > "${GLB}other-branch"; echo '[{"iid": 5}]' > "${GLB}feat"; echo '[]' > "${GLB}nomr"
check "BLOCK: glab mr update naming MR 5 after an option's number, or by its URL with another -R; a branch whose MR is 5" "2 2 2" \
  "$(glr 'glab mr update --milestone 6 5 --ready -R gitlab.com/acme/app') $(glr 'glab mr update https://gitlab.com/acme/app/-/merge_requests/5 --ready -R gitlab.com/acme/other') $(glr 'glab mr update feat --ready -R gitlab.com/acme/app')"
check "BLOCK: glab mr update <branch> --ready, its open MR another one, asking for the MR number; a branch with no open MR, in a project no line names too" "2 1 2 1 2" \
  "$(glr 'glab mr update other-branch --ready -R gitlab.com/acme/app') $(grep -c 'pass the MR number (`glab mr update <N> --ready`)' "$T/err") $(glr 'glab mr update nomr --ready -R gitlab.com/acme/app') $(grep -c 'nomr' "$T/err") $(glr 'glab mr update nomr --ready -R gitlab.com/acme/other')"
rm "${GLB}other-branch" "${GLB}feat" "${GLB}nomr"
echo 'acme.inc/app!5: the MR leaks a timer' > "$TASKW/defects-open.md"
check "BLOCK: a bare path with a dotted namespace is that gitlab.com project (#197 Loop A 3)" 2 "$(glr 'glab mr update 5 --ready -R gitlab.com/acme.inc/app')"
# every form goes_ready takes an existing MR out of draft by reads its open lines (#197 Loop B R1)
echo '{"description": "No notes.", "draft": true}' > "$GB"; echo 'gitlab.com/acme/app!5: the MR leaks a timer' > "$TASKW/defects-open.md"
check "BLOCK: a title dropping Draft, an API PUT of draft=false and --ready each read MR 5's open line, naming it" "2 1 2 1 2 1" \
  "$(glr 'glab mr update 5 --title Ready -R gitlab.com/acme/app') $(grep -c 'leaks a timer' "$T/err") $(glr 'glab api projects/acme%2Fapp/merge_requests/5 -X PUT -f draft=false') $(grep -c 'leaks a timer' "$T/err") $(glr 'glab mr update 5 --ready -R gitlab.com/acme/app') $(grep -c 'leaks a timer' "$T/err")"
rm "$GB" "$FX"/projects_acme*_merge_requests_state_opened_scope_created_by_me_per_page_100 "$TASKW/defects-open.md"
printf 'm\n' > "$G2/m"; git -C "$G2" add m; git -c user.name=maint -c user.email=m@m -C "$G2" commit -q -m "a maintainer's tweak"
check "a maintainer's commit on a converged head carries its steps" 0 "$(ready)"
seq 1 81 > "$G2/m2"; git -C "$G2" add m2; git -c user.name=maint -c user.email=m@m -C "$G2" commit -q -m "a maintainer's rewrite"
check "a big maintainer commit carries them too: the pipeline waits for their go" 0 "$(ready)"
git -C "$G2" reset -q --hard HEAD~1
printf 'y\n' > "$G2/g"; git -C "$G2" add g; git -c user.name=t -c user.email=t@t -C "$G2" commit -q -m c -m 'Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>'
check "BLOCK: a new HEAD has no steps, but the approach is not what it lacks" 2 "$(ready)"
check "the approach block message does not name approach on the new HEAD" 0 "$(python3 -c 'import json,sys; print(json.dumps({"tool_input":{"command":"gh pr ready 5 -R o/r"},"cwd":sys.argv[1]}))' "$G2" | python3 "$R/hooks/pre-bash-guard.py" 2>&1 | grep -c 'pr-steps approach')"
H=$(git -C "$G2" rev-parse HEAD); for k in verify loopb refactor reverify fresh gates; do echo "$k /x/$k.md 2026-10-13T00:00:00Z" >> "$HOME/.claude/pr-steps/$H"; done
check "a head recorded before the shape pass (loopb and refactor) counts as shaped" 0 "$(ready)"
# the ready gate judges the PR's head as GitHub has it, in a checkout at that commit
GO="$T/prs2-other"; git init -q "$GO"; git -C "$GO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m o; H=$(git -C "$G2" rev-parse HEAD)
rdy() { python3 -c 'import json,sys; print(json.dumps({"tool_input":{"command":sys.argv[1]},"cwd":sys.argv[2]}))' "$1" "$2" | GH_STUB_ARGS="$T/rdy.args" python3 "$R/hooks/pre-bash-guard.py" >/dev/null 2>"$T/err"; echo $?; }
check "BLOCK: gh pr ready from another checkout, naming the PR's head, this HEAD and the cd" "2 1" \
  "$(rdy 'gh pr ready 5 -R o/r' "$GO") $(grep -c "https://github.com/o/r/pull/5's head ${H:0:10} ready, and this checkout's HEAD is $(git -C "$GO" rev-parse --short=10 HEAD).*cd <its checkout> && gh pr ready https://github.com/o/r/pull/5\`" "$T/err")"
git -C "$G2" -c user.name=t -c user.email=t@t commit -q --allow-empty -m local -m 'Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>'
check "BLOCK: the PR's checkout with an unpushed commit on its head" "2 1" "$(rdy 'gh pr ready 5 -R o/r' "$G2") $(grep -c "https://github.com/o/r/pull/5's head ${H:0:10} ready" "$T/err")"
git -C "$G2" reset -q --hard "$H"
# the PR is the one gh itself resolves, with the command's target, env and dir
: > "$T/rdy.args"; git -C "$G2" remote add origin https://github.com/fork/r.git
check "a fork's checkout at the PR's head passes a bare gh pr ready N, read as gh resolves it (its default repo); -R with a host reads through that host" "0 1 0 1" \
  "$(rdy 'gh pr ready 5' "$G2") $(grep -cx 'pr view 5 --json headRefOid,url,baseRefName' "$T/rdy.args") $(rdy 'gh pr ready 5 -R ghe.example/o/r' "$G2") $(grep -cx 'pr view 5 -R ghe.example/o/r --json headRefOid,url,baseRefName' "$T/rdy.args")"
git -C "$G2" remote remove origin
check "BLOCK: GH_REPO=o/r gh pr ready N from another checkout reads the PR with GH_REPO, and the retry names its URL" "2 1 1" \
  "$(GH_STUB_ENV="$T/rdy.env" rdy 'GH_REPO=o/r gh pr ready 5' "$GO") $(grep -cx 'pr view GH_REPO=o/r' "$T/rdy.env") $(grep -c 'cd <its checkout> && gh pr ready https://github.com/o/r/pull/5`' "$T/err")"
rm "$FX/pr_view_5"
check "BLOCK: a PR gh can't read, asking to retry" "2 1" "$(GH_STUB_403=1 rdy 'gh pr ready 5 -R o/r' "$G2") $(grep -c "couldn't read the head this command makes ready.*retry once gh answers" "$T/err")"
check "BLOCK: a number gh finds no PR for, saying to check the repository and number" "2 1 0" "$(rdy 'gh pr ready 1 -R o/r' "$G2") $(grep -c "finds no PR (no pull requests found.*name no PR this account can see, so check them" "$T/err") $(grep -c 'retry once' "$T/err")"
: > "$T/rdy.args"
check "gh pr ready --undo, --undo=true, -h and --help, with no PR of the checkout too, never read the PR" "0 0 0 0 0" "$(rdy 'gh pr ready 5 -R o/r --undo' "$GO") $(rdy 'gh pr ready --undo=true 5 -R o/r' "$GO") $(rdy 'gh pr ready -h' "$GO") $(rdy 'gh pr ready --help' "$GO") $(grep -c 'pr view' "$T/rdy.args")"
# pre-bash-guard: `gh pr merge` waits for a PR that is up to date with its base and whose CI ran after the base last touched its files; --admin only past rules the owner may bypass (below, with the ask)
printf '## Merging\n- Merge each PR as soon as it is ready\n' >> "$HOME/.mergeworthy/projects/o/r.md"  # the owner's standing order: the checks below are on the merge's form
M='gh pr merge 41 -R o/r --squash --delete-branch --subject "Fix it (#41)" --body ""'
mpr() { # mergeStateStatus, when its last check completed
  printf '{"url":"https://github.com/o/r/pull/41","headRefName":"fix","headRefOid":"hd","baseRefName":"main","mergeStateStatus":"%s","changedFiles":1,"files":[{"path":"a.py"}],"statusCheckRollup":[{"name":"ci","conclusion":"SUCCESS","completedAt":"%s"}],"commits":[{"authors":[%s]}]}' "$1" "$2" "${3:-}" > "$FX/pr_view_41"; }
printf '{"total_commits":1,"commits":[{"sha":"b1","commit":{"committer":{"date":"2026-10-28T12:00:00Z"}}}]}' > "$FX/repos_o_r_compare_hd...main"
printf '{"files":[{"filename":"a.py"}]}' > "$FX/repos_o_r_commits_b1"
mpr CLEAN 2026-10-28T13:00:00Z
check "a PR up to date with its base, CI run after the base's last commit, merges" 0 "$(guard "$M")"
printf '{"login":"me"}' > "$FX/user"; printf '{"owner":{"login":"o","type":"User"}}' > "$FX/repos_o_r"
check "BLOCK: --admin on a repo of another login, naming it" "2 1" "$(guard "$M --admin") $(grep -c "\`gh pr merge --admin\` bypasses main's rules.*Here o/r is o's, not me's" "$T/err")"
rm "$FX/user" "$FX/repos_o_r"
check "BLOCK: a merge through gh api's PUT .../pulls/<N>/merge, by -X or --method, with fields or --input, naming gh pr merge; reading whether it merged passes" "2 1 2 2 0" \
  "$(guard 'gh api -X PUT repos/o/r/pulls/41/merge -f merge_method=squash') $(grep -c 'merge with `gh pr merge`, where the merge checks run' "$T/err") $(guard 'gh api --method put /repos/o/r/pulls/41/merge --input m.json') $(guard "gh api -X PUT 'repos/{owner}/{repo}/pulls/41/merge'") $(guard 'gh api repos/o/r/pulls/41/merge')"
echo '{"query":"mutation($id: ID!) { mergePullRequest(input: {pullRequestId: $id}) { clientMutationId } }","variables":{"id":"PR_1"}}' > "$T/mpr.json"
check "BLOCK: a merge through gh api's POST .../merges or GraphQL's mergePullRequest, inline or from --input, with the same message; a GraphQL read passes, one searching for the word too" "2 1 2 2 1 0 0" \
  "$(guard 'gh api -X POST repos/o/r/merges -f base=main -f head=fix') $(grep -c 'merge with `gh pr merge`, where the merge checks run' "$T/err") $(guard "gh api graphql -f query='mutation { mergePullRequest(input: {pullRequestId: \"PR_1\"}) { clientMutationId } }'") $(guard "gh api graphql --input $T/mpr.json") $(grep -c 'merge with `gh pr merge`, where the merge checks run' "$T/err") $(guard "gh api graphql -f query='{ viewer { login } }'") $(guard "gh api graphql -f query='query { search(query: \"mergePullRequest\", type: ISSUE, first: 1) { issueCount } }'")"
check "a merge the guard passes records its PR as merged, pending until it ends (own_actions); one it blocks records nothing" "2 0 CLOSED_THREADS o/r#41 merged|" \
  "$(OWN_PENDING="$T/own-pm" guard "$M --admin") $(OWN_PENDING="$T/own-pm" guard "$M") $(cut -d' ' -f3- "$T/own-pm" | tr '\n' '|')"
mpr BEHIND 2026-10-28T13:00:00Z
check "BLOCK: a PR GitHub reports BEHIND, naming it and the way out" "2 1" "$(guard "$M") $(grep -c 'reports it BEHIND against main: merge or rebase main into it (after a rebase, `git range-diff`' "$T/err")"
mpr DIRTY 2026-10-28T13:00:00Z
check "BLOCK: a PR GitHub reports DIRTY, naming it" "2 1" "$(guard "$M") $(grep -c 'reports it DIRTY against main' "$T/err")"
mpr CLEAN 2026-10-28T11:00:00Z
check "BLOCK: a base commit after the last CI run touching the PR's files, naming them" "2 1" "$(guard "$M") $(grep -c 'base main got commits touching a.py after its last CI run' "$T/err")"
printf '{"files":[{"filename":"b.py"}]}' > "$FX/repos_o_r_commits_b1"
check "a base commit after the last CI run touching none of the PR's files merges" 0 "$(guard "$M")"
check "BLOCK: a merge by URL checks that PR, not the current branch's" "2 1" "$(cp "$FX/pr_view_41" "$FX/pr_view_current"; sed 's/"CLEAN"/"BEHIND"/' "$FX/pr_view_41" > "$FX/pr_view_https___github.com_o_r_pull_41"
  guard 'gh pr merge https://github.com/o/r/pull/41 --squash --subject "Fix it (#41)" --body ""') $(grep -c 'reports it BEHIND' "$T/err")"
rm "$FX/pr_view_current" "$FX/pr_view_https___github.com_o_r_pull_41"; mkdir -p "$T/other"
check "the merge's PR is read in the dir and with the env the merge runs in: every gh call there, the view included" "0 0 1" "$(guard "cd $T/other && GH_STUB_PWD=$T/pwd $M") $(grep -vc " $T/other$" "$T/pwd") $(grep -c '^pr view ' "$T/pwd")"
printf '{"total_commits":251,"commits":[]}' > "$FX/repos_o_r_compare_hd...main.big"; mv "$FX/repos_o_r_compare_hd...main" "$FX/cmp.keep"; mv "$FX/repos_o_r_compare_hd...main.big" "$FX/repos_o_r_compare_hd...main"
check "BLOCK: a base past one page of GitHub's compare, naming it" "2 1" "$(guard "$M") $(grep -c "moved past one page of GitHub's lists" "$T/err")"
mv "$FX/cmp.keep" "$FX/repos_o_r_compare_hd...main"
python3 -c 'import json; print(json.dumps({"url":"https://github.com/o/r/pull/41","headRefName":"fix","headRefOid":"hd","baseRefName":"main","mergeStateStatus":"CLEAN","changedFiles":101,"files":[{"path":f"f{i}.py"} for i in range(100)],"statusCheckRollup":[{"completedAt":"2026-10-28T11:00:00Z"}],"commits":[]}))' > "$FX/pr_view_41"
printf '{"files":[{"filename":"z101.py"}]}' > "$FX/repos_o_r_commits_b1"
check "BLOCK: a base commit after the last CI run on a PR past gh's 100 files, which may touch one gh left out" "2 1" "$(guard "$M") $(grep -c "100 files a PR" "$T/err")"
# a squash body is the Co-authored-by lines the PR's commits carry, the agent's included (gh lists a commit's author, then its co-authors, as its authors)
RT='{"name":"rtritto","email":"rtritto@example.invalid"}'; HU='{"name":"Ann","email":"ann@example.invalid"}'; AG='{"name":"Claude Opus 5.5","email":"noreply@anthropic.com"}'
mpr CLEAN 2026-10-28T13:00:00Z "$RT,$HU,$AG"; MB='gh pr merge 41 -R o/r --squash --delete-branch --subject "Fix it (#41)" --body'
AL='Co-authored-by: Claude Opus 5.5 <noreply@anthropic.com>'; HL='Co-authored-by: Ann <ann@example.invalid>'; RL='Co-authored-by: rtritto <rtritto@example.invalid>'
check "a squash body of the co-author lines the PR's commits carry, the agent's included, passes; so does one with the commit author's line, the agent's alone, or a blank line of spaces after them" "0 0 0 0" \
  "$(guard "$MB \"$HL"$'\n'"$AL\"") $(guard "$MB \"$RL"$'\n'"$HL"$'\n'"$AL\"") $(guard "$MB \"$AL\"") $(guard "$MB \"$HL"$'\n'"$AL"$'\n'"  \"")"
check "BLOCK: a squash body whose edge line holds a no-break space, which git counts as text, so it reads no trailer" 2 "$(guard "$MB \"$HL"$'\n'"$AL"$'\n\u00a0'"\"")"
check "BLOCK: a squash body dropping the agent's line a commit carries, naming it; an empty one though a commit carries co-author lines" "2 1 2 1" \
  "$(guard "$MB \"$HL\"") $(grep -c "copied from \`gh pr view <N> --json commits\` (mergeworthy:merging step 4); it leaves out 'Claude Opus 5.5 <noreply@anthropic.com>'" "$T/err") $(guard "$MB ''") $(grep -c "it leaves out 'Ann <ann@example.invalid>'" "$T/err")"
CX='{"name":"Codex","email":"codex@openai.com"}'; mpr CLEAN 2026-10-28T13:00:00Z "$RT,$CX"
check "BLOCK: a squash body dropping a Codex co-author line a commit carries, naming it, or indenting it, first or after another line (git reads it as no trailer)" "2 1 2 2" \
  "$(guard "$MB \"$RL\"") $(grep -c "it leaves out 'Codex <codex@openai.com>'" "$T/err") $(guard "$MB \"$RL"$'\n'" Co-authored-by: Codex <codex@openai.com>\"") $(guard "$MB \" Co-authored-by: Codex <codex@openai.com>"$'\n'"$RL\"")"
mpr CLEAN 2026-10-28T13:00:00Z "$RT,$HU,$AG"
check "BLOCK: a squash body with other text, a co-author no commit of the PR has (a guessed email), or two bodies" "2 2 1 2 1" \
  "$(guard "$MB \"$AL"$'\n'"Fixes the thing.\"") $(guard "$MB \"$AL"$'\n'"Co-authored-by: rtritto <rtritto@users.noreply.github.com>\"") $(grep -c "not one: 'Co-authored-by: rtritto <rtritto@users.noreply.github.com>'" "$T/err") $(guard "$MB '' --body ''") $(grep -c 'squash-merge as the repo asks' "$T/err")"
sed 's/"rtritto","email":"rtritto@example.invalid"/"Other","email":"other@example.invalid"/' "$FX/pr_view_41" > "$FX/pr_view_current"; cp "$FX/pr_view_41" "$FX/pr_view_https___github.com_o_r_pull_41"
U='gh pr merge https://github.com/o/r/pull/41 --squash --subject "Fix it (#41)" --body'
check "a squash by URL checks the credit against that PR's authors, not the current branch's" "0 2" "$(guard "$U \"$RL"$'\n'"$AL\"") $(guard "$U \"Co-authored-by: Other <other@example.invalid>"$'\n'"$AL\"")"
cp "$FX/pr_view_41" "$FX/pr_view_current"; : > "$T/pwd"
check "a squash of the current branch's PR after a cd reads its authors in that dir" "0 0" \
  "$(guard "cd $T/other && GH_STUB_PWD=$T/pwd gh pr merge --squash --subject \"Fix it (#41)\" --body \"$RL"$'\n'"$AL\"") $(grep -vc " $T/other$" "$T/pwd")"
rm "$FX/pr_view_current" "$FX/pr_view_https___github.com_o_r_pull_41"
rm "$FX/pr_view_41"
check "BLOCK: a merge state gh can't read" "2 1" "$(guard "$M") $(grep -c "gh couldn't read this PR's merge state" "$T/err")"
# ---------- pre-bash-guard: a maintainer's refactor ask (the watcher's refactor-asks.txt) is answered by a pass recorded after it ----------
# The guard reads the record only, on the PR's head or any commit it lists; whether a post shows that pass's result is the post review's.
sguard() { python3 -c 'import json,sys; print(json.dumps({"tool_input":{"command":sys.argv[1]},"cwd":sys.argv[2]}))' "$1" "$T" | MERGEWORTHY_WATCHER=off python3 "$R/hooks/pre-bash-guard.py" >/dev/null 2>"$T/err"; }
echo '{"number":7,"comments":0}' > "$FX/repos_o_r_issues_7"  # the thread a comment goes to: no comments yet
pr7() { python3 -c 'import json,sys; print(json.dumps({"head":{"sha":sys.argv[1]},"body":sys.argv[2]}))' "$1" "$2" > "$FX/repos_o_r_pulls_7"; }
gated() { printf '%s\n' "$2" > "$T/$1.md"; sha256sum "$T/$1.md" | cut -d' ' -f1 > "$T/$1.md.gate"; echo "$T/$1.md"; }
printf '| # | File / function | Old ⇒ new | Reason |\n|---|---|---|---|\n| 1 | `src/load.ts` / `load()` | 6 ⇒ 7 | one owner |\n✅ load()\nCLEAN\n' > "$T/sp-old.md"
printf '| # | File / function | Old ⇒ new | Reason |\n|---|---|---|---|\n| 1 | `src/load.ts` / `load()` | 7 ⇒ 9 | split the parser from the loader |\n✅ load()\nCLEAN\n' > "$T/sp-new.md"
printf 'carries the pass of 1111111111: tests only\nCLEAN\n' > "$T/sp-carry.md"
AH=$(printf '1%.0s' $(seq 40)); MH=$(printf '2%.0s' $(seq 40))
echo "2026-10-15T08:04:10Z ${AH:0:10} o/r#7 https://example.invalid/o/r/pull/7#issuecomment-9" > "$HOME/.claude/refactor-asks.txt"
asked() { sguard "$1"; grep -c "issuecomment-9 asks for a refactor pass (2026-10-15T08:04:10Z) and no pass on this PR was recorded after it.*pr-steps shape <report>" "$T/err"; }
oldpass() { echo "shape $T/sp-old.md 2026-10-14T08:00:00Z" > "$HOME/.claude/pr-steps/$AH"; }
newpass() { echo "shape $T/sp-new.md 2026-10-15T09:00:00Z" >> "$HOME/.claude/pr-steps/$AH"; }
OLDR=$(gated sp-old-r "Done in abc1234."$'\n\n| Item | Old ⇒ new |\n|---|---|\n| `load()` | 6 ⇒ 7 |')
NEWR=$(gated sp-new-r "Done in abc1234."$'\n\n| Item | Old ⇒ new | Commit |\n|---|---|---|\n| `load()` | 7 ⇒ 9 | abc1234 |')
oldpass; pr7 "$AH" 'Fixes the leak.'
check "BLOCK: an ask after the head's pass, answered with no new pass (it landed no commit), naming the ask and pr-steps shape" 1 "$(asked "gh pr comment 7 -R o/r --body-file $OLDR")"
echo "shape $T/sp-carry.md 2026-10-15T09:00:00Z" >> "$HOME/.claude/pr-steps/$AH"
check "BLOCK: a carry recorded after the ask doesn't answer it" 1 "$(asked "gh pr comment 7 -R o/r --body-file $NEWR")"
oldpass; newpass
check "a pass recorded on the unchanged head after the ask answers it, whatever table the reply holds (the post review checks that)" "0 0" "$(asked "gh pr comment 7 -R o/r --body-file $NEWR") $(asked "gh pr comment 7 -R o/r --body-file $OLDR")"
oldpass; pr7 "$MH" 'Fixes the leak.'; python3 -c 'import json,sys; print(json.dumps([{"sha":sys.argv[1]},{"sha":sys.argv[2]}]))' "$AH" "$MH" > "$FX/repos_o_r_pulls_7_commits_per_page_100"
check "BLOCK: the maintainer's commits on top (a head with no record): the ask still needs a pass" 1 "$(asked "gh pr comment 7 -R o/r --body-file $NEWR")"
newpass
check "a pass after the ask on any of the PR's commits answers it" 0 "$(asked "gh pr comment 7 -R o/r --body-file $NEWR")"
oldpass
check "BLOCK: through gh api, a comment and a body PATCH on the PR" "1 1" "$(asked "gh api repos/o/r/issues/7/comments -F body=@$NEWR") $(asked "gh api -X PATCH repos/o/r/pulls/7 -F body=@$NEWR")"
check "BLOCK: the same through gh api's {owner}/{repo}, which gh fills from the checkout's repo" "1 1" "$(asked "cd $IDR && gh api 'repos/{owner}/{repo}/issues/7/comments' -F body=@$NEWR") $(asked "cd $IDR && gh api -X PATCH 'repos/{owner}/{repo}/pulls/7' -F body=@$NEWR")"
ODR="$T/odr"; git init -q "$ODR"; git -C "$ODR" remote add origin https://github.com/x/y.git
check "BLOCK: GH_REPO, on the command or inherited, fills {owner}/{repo} before the checkout's origin, as gh does" "1 1" "$(asked "cd $ODR && GH_REPO=o/r gh api 'repos/{owner}/{repo}/issues/7/comments' -F body=@$NEWR") $(GH_REPO=github.com/o/r asked "cd $ODR && gh api -X PATCH 'repos/{owner}/{repo}/pulls/7' -F body=@$NEWR")"
check "BLOCK: gh pr comment and gh pr ready without -R act on GH_REPO, on the command or inherited, before the checkout's origin" "1 1" "$(asked "cd $ODR && GH_REPO=o/r gh pr comment 7 --body-file $NEWR") $(GH_REPO=https://github.com/o/r asked "cd $ODR && gh pr ready 7")"
newpass
check "through gh api, the pass recorded after the ask answers it" "0 0" "$(asked "gh api repos/o/r/issues/7/comments -F body=@$NEWR") $(asked "gh api -X PATCH repos/o/r/pulls/7 -F body=@$NEWR")"
# every form gh takes for the target reaches the same check: a URL, a branch, an issue number that is a PR, gh pr ready; the current branch's PR (#6) is not the target
oldpass; echo 6 > "$FX/pr_view_current"; echo 7 > "$FX/pr_view_feature"
check "BLOCK: gh pr comment by URL or branch, gh issue comment on the PR's number, gh pr ready by URL" "1 1 1 1" "$(asked "gh pr comment https://github.com/o/r/pull/7 --body-file $NEWR") $(asked "gh pr comment feature -R o/r --body-file $NEWR") $(asked "gh issue comment 7 -R o/r --body-file $NEWR") $(asked 'gh pr ready https://github.com/o/r/pull/7')"
newpass
check "the same forms pass once the pass is recorded" "0 0 0 0" "$(asked "gh pr comment https://github.com/o/r/pull/7 --body-file $NEWR") $(asked "gh pr comment feature -R o/r --body-file $NEWR") $(asked "gh issue comment 7 -R o/r --body-file $NEWR") $(asked 'gh pr ready https://github.com/o/r/pull/7')"
rm -f "$FX/pr_view_current" "$FX/pr_view_feature"
# while the ask waits on its pass, a comment goes out once the session has promised the result in its watch dir's proposals-open.md;
# gh pr ready and a body edit always wait for the recorded pass
oldpass; HOLD=$(gated sp-hold-r "I'm running the refactor pass on the whole PR now; the ratings and their commits follow by 15:00 UTC.")
DONE=$(gated sp-done-b "The wrapper is fixed in abc1234.")
WR="$T/wr"; mkdir -p "$WR"; echo sess-r4 > "$WR/session"; echo "$WR" >> "$HOME/.claude/gh-watch-dirs.txt"
hold() { printf '%s\n' "$1" > "$WR/proposals-open.md"; CLAUDE_CODE_SESSION_ID=sess-r4 asked "${2:-gh pr comment 7 -R o/r --body-file $HOLD}"; }
check "BLOCK: a holding comment with no PROMISED line, the block naming that way through" "1 1" "$(hold '') $(grep -c "To comment before it .*'PROMISED o/r#7: the refactor pass's result by <time> (<draft>)'" "$T/err")"
PL="PROMISED o/r#7: the refactor pass's result by 15:00 UTC (sp-hold-r.md)"
check "the session's open PROMISED line for the PR's refactor result lets a comment through; another PR's, or a cleared one, doesn't" "0 1 1" "$(hold "$PL") $(hold "PROMISED o/r#8: the refactor pass's result (x.md)") $(hold "DONE https://example.invalid/c PROMISED o/r#7: the refactor pass's result (sp-hold-r.md)")"
check "BLOCK: with that PROMISED line, gh pr ready and a body edit (gh pr edit, gh api PATCH) still wait for the pass, saying so" "1 1 1 1" "$(hold "$PL" 'gh pr ready 7 -R o/r') $(hold "$PL" "gh pr edit 7 -R o/r --body-file $DONE") $(hold "$PL" "gh api -X PATCH repos/o/r/pulls/7 -F body=@$DONE") $(grep -c 'gh pr ready` and a body edit wait for the recorded pass' "$T/err")"
rm -rf "$WR"; sed -i "\#^$WR\$#d" "$HOME/.claude/gh-watch-dirs.txt"
rm -f "$FX/repos_o_r_issues_7" "$FX/repos_o_r_pulls_7" "$FX/repos_o_r_pulls_7_commits_per_page_100" "$HOME/.claude/pr-steps/$AH" "$HOME/.claude/refactor-asks.txt"
# ---------- preflight: no code in a repo and branch until the app was loaded in browser control ----------
P="$T/pf"; mkdir -p "$P"; git -C "$P" init -q -b feat; git -C "$P" remote add origin https://github.com/o/pf.git  # a clone of a hosted repo, on a branch off its default one
git -C "$P" -c user.name=t -c user.email=t@t commit -q --allow-empty -m base; git -C "$P" update-ref refs/remotes/origin/main HEAD; git -C "$P" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
pf() { (cd "$P" && bash "$R/bin/pr-steps" preflight "$@" >/dev/null 2>&1; echo $?); }
pfurl() { (cd "$P" && CHROME="$T/bin/fakechrome" FAKE_DOM="$1" bash "$R/bin/pr-steps" preflight https://app.test --host-resolver-rules=x >/dev/null 2>&1; echo $?); }
pfedit() { python3 -c 'import json,sys; print(json.dumps({"tool_name":"Edit","tool_input":{"file_path":sys.argv[1]},"cwd":sys.argv[2]}))' "$1" "$T" | python3 "$R/hooks/pre-design-gate.py" 2>/dev/null; echo $?; }
pfcommit() { python3 -c 'import json,sys; print(json.dumps({"tool_input":{"command":sys.argv[2]},"cwd":sys.argv[1]}))' "$P" "${1:-git commit -m x}" | python3 "$R/hooks/pre-bash-guard.py" 2>&1 >/dev/null; }
cat > "$T/bin/fakechrome" <<'EOF'
#!/bin/bash
[ -n "$FAKE_LOG" ] && echo "pulse=${PULSE_SERVER:-unset} $*" >> "$FAKE_LOG"
for x in "$@"; do case "$x" in --dump-dom) printf '%s' "$FAKE_DOM";; --screenshot=*) printf '\x89PNG\r\n\x1a\n' > "${x#--screenshot=}";; esac; done
EOF
chmod +x "$T/bin/fakechrome"
check "BLOCK: an edit in a repo and branch with no preflight" 2 "$(pfedit "$P/a.ts")"
check "BLOCK: a new file in a new folder there" 2 "$(pfedit "$P/new/dir/a.ts")"
check "BLOCK: git commit there, saying how to record it" 1 "$(pfcommit | grep -c 'pr-steps preflight <its URL>')"
mkdir -p "$T/nogit"; check "a path outside any git work tree is free" 0 "$(pfedit "$T/nogit/a.md")"
check "BLOCK: none, because with no reason" 1 "$(pf 'none, because ')"
printf 'x' > "$T/pf.png"; check "BLOCK: a screenshot that isn't a PNG" 1 "$(pf "$T/pf.png")"
printf '\x89PNG\r\n\x1a\n' > "$T/pf.png"; touch -d '-20 min' "$T/pf.png"; check "BLOCK: a screenshot older than 10 minutes" 1 "$(pf "$T/pf.png")"
check "BLOCK: a URL that shows Chrome's error page" 1 "$(pfurl '<div id="main-frame-error">This site can’t be reached</div>')"
check "BLOCK: a URL that renders a blank page" 1 "$(pfurl '<html><body><div id="root"></div><script>boot()</script></body></html>')"
check "an edit still waits after refused preflights" 2 "$(pfedit "$P/a.ts")"
check "a commit chained after the same command's pr-steps preflight by && passes that check; after ; it still waits" "0 1" "$(pfcommit "pr-steps preflight 'none, because x' && git commit -m x" | grep -c 'pr-steps preflight') $(pfcommit "pr-steps preflight 'none, because x'; git commit -m x" | grep -c 'pr-steps preflight')"
check "a preflight on the line that the commit doesn't need says to join with &&" 1 "$(pfcommit "pr-steps preflight 'none, because x'; git commit -m x" | grep -c 'join them with `&&`')"
check "a URL that renders records the screenshot Chrome took" 0 "$(pfurl '<body><h1>Dashboard</h1></body>')"
# pull-request step 5 before the code: edits and commits wait for the branch's approach too, a moved branch shares it only by tracking
check "BLOCK: with its preflight, an edit and a commit there wait for the branch's approach, naming step 5" "2 1" "$(pfedit "$P/a.ts") $(pfcommit | grep -c 'rate the approaches (mergeworthy:pull-request step 5), then `pr-steps approach <work folder>/approach.md`')"
AP="pr-steps approach $T/approach.md"; POTHER="$T/ap-other"; git init -q "$POTHER"
check "a commit chained after the same command's pr-steps approach by && passes that check, after a cd and a git add too" "0 0 0" "$(pfcommit "$AP && git commit -m x" | grep -c 'pr-steps approach') $(pfcommit "cd $P && $AP && git add a && git commit -m x" | grep -c 'pr-steps approach') $(pfcommit "bash $R/bin/pr-steps approach $T/approach.md && git commit -m x" | grep -c 'pr-steps approach')"
check "BLOCK: one a failed record could reach: after ;, ||, a pipe, a negation, or a ||'s other side; one recording another repo" "1 1 1 1 1 1" "$(pfcommit "$AP; git commit -m x" | grep -c 'pr-steps approach') $(pfcommit "$AP || git commit -m x" | grep -c 'pr-steps approach') $(pfcommit "$AP | tail -1 && git commit -m x" | grep -c 'pr-steps approach') $(pfcommit "! $AP && git commit -m x" | grep -c 'pr-steps approach') $(pfcommit "true || $AP && git commit -m x" | grep -c 'pr-steps approach') $(pfcommit "cd $POTHER && $AP && cd $P && git commit -m x" | grep -c 'pr-steps approach')"
check "a record chained to the commit by && passes whatever comes before it: a ; and a command that may fail, a cd, a redirect on the record" "0 0" "$(pfcommit "date -u; false; cd $P && $AP && git add a && git commit -m x" | grep -c 'pr-steps approach') $(pfcommit "cd $P && $AP 2>&1 && git commit -m x" | grep -c 'pr-steps approach')"
check "BLOCK: the forms sessions sent, the record piped or followed by ;, each saying to join with &&" "1 1" "$(pfcommit "date -u; cd $P && $AP 2>&1 | tail -3; echo exit=\$?; git add a && git commit -m x" | grep -c 'join them with `&&`') $(pfcommit "cd $P; $AP 2>&1 | tail -3; git add -A; git commit -m x" | grep -c 'join them with `&&`')"
check "with no record on the line, the refusal doesn't speak of one" 0 "$(pfcommit | grep -c 'join them with')"
check "BLOCK: an identical record that may have failed here, then a passing one in another repo chained to a commit here, proves nothing for this repo" 1 "$(pfcommit "$AP; cd $POTHER && $AP && git -C $P commit -m x" | grep -c 'pr-steps approach')"
(cd "$P" && bash "$R/bin/pr-steps" approach "$T/approach.md" >/dev/null)
check "an edit passes once the branch has its preflight and approach" 0 "$(pfedit "$P/a.ts")"
check "git commit passes it too" 0 "$(pfcommit | grep -c 'pr-steps preflight\|pr-steps approach')"
git -C "$P" -c user.name=t -c user.email=t@t commit -q --allow-empty -m feat
check "a worktree's own branch tracking the PR's local branch shares its records; a stacked branch on it, or one that merged it in, doesn't" "0 2 2" \
  "$(git -C "$P" checkout -q -b impl --track feat; pfedit "$P/a.ts") $(git -C "$P" checkout -q -b child feat; pfedit "$P/a.ts") $(git -C "$P" checkout -q --orphan indep; git -C "$P" -c user.name=t -c user.email=t@t commit -q --allow-empty -m i; git -C "$P" merge -q --allow-unrelated-histories feat -m m; pfedit "$P/a.ts")"
git -C "$P" checkout -q -b child2 feat
check "a branch without its own preflight and approach is told, for each, how to share the PR branch's records" "1 1" \
  "$(pfcommit | grep -c "pr-steps preflight\` record.*git branch -u") $(pfcommit "$(printf 'pr-steps preflight %s && git commit -m x' "'none, because x'")" | grep -c "pr-steps approach\` record.*git branch -u")"
# pfs <Approach line> [the checkout it edits in] [the one its brief names] [the folder the session started in], each $P by default.
# An implementer's session, briefed on the PR branch's approach in its first prompt after a meta entry, shares that branch's records before its own branch tracks it (#69's stacked branch doesn't)
pfs() { printf '{"type":"user","isMeta":true,"cwd":"%s","message":{"role":"user","content":"<local-command-caveat>Caveat</local-command-caveat>"}}\n{"type":"user","cwd":"%s","message":{"role":"user","content":"Act as the implementation sub-agent.\\n\\nYour brief is the file %s. Read it fully and do exactly what it says."}}\n' "${4:-$P}" "${4:-$P}" "$T/brief-impl.md" > "$T/impl.jsonl"
  printf 'You implement the fix in %s.\n%s\n' "${3:-$P}" "$1" > "$T/brief-impl.md"
  # each hook's exit status, then whether its refusal names a missing preflight or approach; the commit's identity is computed, so the identity check passes it
  python3 -c 'import json,sys; print(json.dumps({"tool_name":"Edit","tool_input":{"file_path":sys.argv[1]},"cwd":sys.argv[2],"transcript_path":sys.argv[3]}))' "${2:-$P}/a.ts" "$T" "$T/impl.jsonl" | python3 "$R/hooks/pre-design-gate.py" 2>"$T/pfs.err"; printf '%s %s ' $? "$(grep -c 'pr-steps preflight\|pr-steps approach' "$T/pfs.err")"
  python3 -c 'import json,sys; print(json.dumps({"tool_input":{"command":"id=42; git -c user.name=me -c user.email=${id}+me@users.noreply.github.com commit -m x"},"cwd":sys.argv[1],"transcript_path":sys.argv[2]}))' "${2:-$P}" "$T/impl.jsonl" | python3 "$R/hooks/pre-bash-guard.py" 2>"$T/pfs.err" >/dev/null; printf '%s %s\n' $? "$(grep -c 'pr-steps preflight\|pr-steps approach' "$T/pfs.err")"; }
git -C "$P" checkout -q -b impl2 feat
check "an implementer session briefed on the recorded branch's approach edits and commits on its own branch at it; briefed on another approach, or on none, it waits" "0 0 0 0 2 1 2 1 2 1 2 1" \
  "$(pfs "Approach: $T/approach.md") $(pfs "Approach: $T/other-approach.md") $(pfs 'No approach here.')"
git -C "$P" worktree add -q -b sib "$T/pf-sib" feat; cp "$T/approach.md" "$T/side-approach.md"
git -C "$P" checkout -q -b side "$(git -C "$P" rev-parse origin/main)"; (cd "$P" && bash "$R/bin/pr-steps" preflight 'none, because x' >/dev/null && bash "$R/bin/pr-steps" approach "$T/side-approach.md" >/dev/null)
git -C "$P" checkout -q -b stacked feat
check "BLOCK: the same brief in a sibling worktree of the clone, and one naming the approach of a branch that shares nothing beyond main with this one" "2 1 2 1 2 1 2 1" \
  "$(pfs "Approach: $T/approach.md" "$T/pf-sib") $(pfs "Approach: $T/side-approach.md")"
git -C "$P" worktree remove --force "$T/pf-sib"
git -C "$P" checkout -q -b impl3 feat; git -C "$P" update-ref refs/remotes/origin/feat "$(git -C "$P" commit-tree -p origin/main -m stale "$(git -C "$P" rev-parse 'origin/main^{tree}')")"
check "a stale remote-tracking ref diverging from the recorded local branch of its name leaves the briefed fallback to the local tip" "0 0 0 0" "$(pfs "Approach: $T/approach.md")"
git -C "$P" update-ref -d refs/remotes/origin/feat; git -C "$P" checkout -q -b mainonly origin/main; git -C "$P" symbolic-ref -d refs/remotes/origin/HEAD; git -C "$P" update-ref -d refs/remotes/origin/main
check "BLOCK: in a clone that doesn't know origin's default branch, a briefed branch sharing only main's commit with the recorded one" "2 1 2 1" "$(pfs "Approach: $T/approach.md")"
git -C "$P" update-ref refs/remotes/origin/main "$(git -C "$P" rev-parse mainonly)"; git -C "$P" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
git -C "$P" worktree add -q -b wt-impl "$T/pf-wt" feat
check "a linked worktree on its own branch at the recorded one, briefed to work there, edits and commits with the clone's records" "0 0 0 0" "$(pfs "Approach: $T/approach.md" "$T/pf-wt" "$T/pf-wt")"
git -C "$P" worktree remove --force "$T/pf-wt"
git -C "$P" worktree add -q -b t3/abc "$T/t3wt" feat; git -C "$T/t3wt" switch -q -C impl-c "$(git -C "$P" rev-parse feat)"
check "a session started in T3's isolation worktree, briefed on the clone's checkout, edits and commits there with the recorded branch's records" "0 0 0 0" "$(pfs "Approach: $T/approach.md" "$T/t3wt" "$P" "$T/t3wt")"
git -C "$P" worktree remove --force "$T/t3wt"
git -C "$P" worktree add -q -b impl-a "$T/impl-a" feat; (cd "$T/impl-a" && bash "$R/bin/pr-steps" preflight 'none, because x' >/dev/null && bash "$R/bin/pr-steps" approach "$T/approach.md" >/dev/null)
git -C "$P" worktree add -q -b impl-b "$T/impl-b" feat
check "a second implementer of the PR, after the first recorded the same approach on its own branch, edits and commits with those records" "0 0 0 0" "$(pfs "Approach: $T/approach.md" "$T/impl-b" "$T/impl-b")"
git -C "$P" worktree remove --force "$T/impl-a"; git -C "$P" worktree remove --force "$T/impl-b"
git -C "$P" checkout -q feat
git -C "$P" checkout -q -b other
check "BLOCK: another branch needs its own preflight" 2 "$(pfedit "$P/a.ts")"
Q="$T/q"; git init -q "$Q"; git -C "$Q" -c user.name=t -c user.email=t@t commit -q --allow-empty -m i; qb=$(git -C "$Q" symbolic-ref --short HEAD)
(cd "$Q" && bash "$R/bin/pr-steps" preflight 'none, because the test repo has no UI' >/dev/null && bash "$R/bin/pr-steps" approach "$T/approach.md" >/dev/null 2>&1)
git -C "$Q" config remote.origin.url "$Q"; git -C "$Q" config remote.origin.fetch '+refs/heads/*:refs/remotes/origin/*'; git -C "$Q" update-ref "refs/remotes/origin/$qb" HEAD
git -C "$Q" checkout -q -b cleanup "origin/$qb" 2>/dev/null
qedit() { python3 -c 'import json,sys; print(json.dumps({"tool_name":"Edit","tool_input":{"file_path":sys.argv[1]},"cwd":sys.argv[1]}))' "$Q/a.ts" | python3 "$R/hooks/pre-design-gate.py" 2>/dev/null; echo $?; }
check "a local branch tracking the recorded branch shares its preflight; one tracking nothing doesn't" "0 2" "$(qedit) $(git -C "$Q" checkout -q -b loose; qedit)"
touch "$T/pf.png"; check "a PNG the browser MCP just took records" 0 "$(pf "$T/pf.png")"
git -C "$P" checkout -q -b docs
check "none, because with its reason records" 0 "$(pf 'none, because it only changes a CLI flag')"
check "an edit passes after it, with the branch's approach" 0 "$( (cd "$P" && bash "$R/bin/pr-steps" approach "$T/approach.md" >/dev/null); pfedit "$P/a.ts")"
check "preflight's Chrome runs muted and without the WSLg audio server" "2 2" "$( (cd "$P" && PULSE_SERVER=unix:/mnt/wslg/PulseServer FAKE_LOG="$T/chrome.log" CHROME="$T/bin/fakechrome" FAKE_DOM='<html><body>app</body></html>' bash "$R/bin/pr-steps" preflight https://app.test >/dev/null 2>&1); grep -c -- '--mute-audio' "$T/chrome.log") $(grep -c '^pulse=unset ' "$T/chrome.log")"
# start records are owed only where the work can become a PR: not with no remote or only a gist, nor on a branch sharing no history with origin's default branch
ow() { git init -q "$T/$1"; git -C "$T/$1" -c user.name=t -c user.email=t@t commit -q --allow-empty -m i; [ -z "${2:-}" ] || git -C "$T/$1" remote add origin "$2"; }
# the commit's identity is computed (${id}), so the commit identity check, another refusal, can't answer for these
owc() { python3 -c 'import json,sys; print(json.dumps({"tool_input":{"command":"id=42; git -c user.name=me -c user.email=${id}+me@users.noreply.github.com commit -m x"},"cwd":sys.argv[1]}))' "$T/$1" | python3 "$R/hooks/pre-bash-guard.py" 2>"$T/owc.err" >/dev/null; echo $?; }
ow ow-none; ow ow-gist https://gist.github.com/abc123.git; ow ow-pics https://github.com/o/r.git
git -C "$T/ow-pics" update-ref refs/remotes/origin/main HEAD; git -C "$T/ow-pics" checkout -q --orphan pics; git -C "$T/ow-pics" -c user.name=t -c user.email=t@t commit -q --allow-empty -m p
check "an edit and a commit are free with no remote, with only a gist remote, and on an orphan branch of a clone with origin/main but no origin/HEAD" "0 0 0 0 0 0" \
  "$(pfedit "$T/ow-none/a.ts") $(owc ow-none) $(pfedit "$T/ow-gist/a.ts") $(owc ow-gist) $(pfedit "$T/ow-pics/a.ts") $(owc ow-pics)"
ow ow-unknown https://github.com/o/r.git
check "BLOCK: with a hosted remote and neither origin/HEAD nor origin/main, an edit and a commit wait, naming git remote set-head" "2 2 1" "$(pfedit "$T/ow-unknown/a.ts") $(owc ow-unknown) $(grep -c 'git remote set-head origin -a' "$T/owc.err")"
# ---------- under T3 Code, Codex starts through delegate_task, not a shell ----------
cx() { # <T3CODE_THREAD_ID, empty outside T3> <command>: the guard's exit code
  python3 -c 'import json,sys; print(json.dumps({"tool_input": {"command": sys.argv[1]}, "cwd": sys.argv[2]}))' "$2" "$T" \
    | env ${1:+T3CODE_THREAD_ID=$1} python3 "$R/hooks/pre-bash-guard.py" >/dev/null 2>&1; echo $?; }
check "BLOCK: codex exec under T3" 2 "$(cx th 'codex exec -m m -o /tmp/o "$(cat /tmp/p)" < /dev/null')"
check "BLOCK: codex exec resume under T3" 2 "$(cx th 'codex exec resume -c sandbox_mode=x abc "more"')"
check "BLOCK: codex exec through bash -c under T3" 2 "$(cx th "bash -lc 'cd /tmp && FOO=1 codex exec hi'")"
check "BLOCK: codex exec inside \$(...) under T3" 2 "$(cx th 'out=$(codex exec hi)')"
check "codex exec without T3 (a terminal session) passes" 0 "$(cx '' 'codex exec -m m hi')"
check "codex exec through bash -c without T3 passes" 0 "$(cx '' "bash -c 'codex exec hi'")"
check "codex login under T3 passes" 0 "$(cx th 'codex login status')"
# ---------- pre-design-gate: Tier M code waits for prior-art.md and decisions/*.md ----------
D="$T/dg"; mkdir -p "$D" "$D-work"; git -C "$D" init -q
(cd "$D" && bash "$R/bin/pr-steps" preflight 'none, because the design gate is tested here' >/dev/null && bash "$R/bin/pr-steps" approach "$T/approach.md" >/dev/null)
gate() { python3 -c 'import json,sys; print(json.dumps({"tool_name":sys.argv[1],"tool_input":json.loads(sys.argv[2]),"cwd":sys.argv[3]}))' "$1" "$2" "$D" | python3 "$R/hooks/pre-design-gate.py" 2>"$T/dg.err"; echo $?; }
check "no scope.md: an edit passes" 0 "$(gate Edit "{\"file_path\":\"$D/a.ts\"}")"
printf 'Tier: M, because x\n' > "$D-work/scope.md"
check "BLOCK: Tier M edit with no prior art or decision" 2 "$(gate Edit "{\"file_path\":\"$D/a.ts\"}")"
check "BLOCK: Tier M implementation agent with no decision" 2 "$(gate mcp__t3-code__delegate_task '{"role":"implementation"}')"
check "a research agent passes" 0 "$(gate mcp__t3-code__delegate_task '{"role":"research"}')"
check "an artifact-root write passes" 0 "$(gate Write "{\"file_path\":\"$D-work/prior-art.md\"}")"
touch "$D-work/prior-art.md"; mkdir -p "$D-work/design"; touch "$D-work/design/x.debate.md" "$D-work/design/x.review.md"
check "BLOCK: Tier M edit with only the design debate and review records" 2 "$(gate Edit "{\"file_path\":\"$D/a.ts\"}")"
check "the refusal waits for the agreed design, design step 9" "2 1" "$(gate Edit "{\"file_path\":\"$D/a.ts\"}") $(grep -c 'design step 9) in decisions/<name>.md' "$T/dg.err")"
check "with no decision, a Tier M prototype written into a plain folder outside any checkout passes" 0 "$(gate Write "{\"file_path\":\"$T/dg-proto/a.ts\"}")"
mkdir -p "$D-work/decisions"; touch "$D-work/decisions/x.md"
check "Tier M edit passes once prior art and a decision exist" 0 "$(gate Edit "{\"file_path\":\"$D/a.ts\"}")"
DW="$HOME/.mergeworthy/work/dg"; D="$DW/repo"; mkdir -p "$D"; git -C "$D" init -q  # the work folder holding the checkout
(cd "$D" && bash "$R/bin/pr-steps" preflight 'none, because the design gate is tested here' >/dev/null && bash "$R/bin/pr-steps" approach "$T/approach.md" >/dev/null)
printf 'Tier: M, because x\n' > "$DW/scope.md"
check "BLOCK: in ~/.mergeworthy/work/<task>/, a Tier M edit and an implementation agent with no prior art or decision" "2 2" "$(gate Edit "{\"file_path\":\"$D/a.ts\"}") $(gate mcp__t3-code__delegate_task '{"role":"implementation"}')"
check "there, an artifact-root write passes" 0 "$(gate Write "{\"file_path\":\"$DW/prior-art.md\"}")"
touch "$DW/prior-art.md"; mkdir -p "$DW/decisions"; touch "$DW/decisions/x.md"
check "there, a Tier M edit passes once prior art and a decision exist" 0 "$(gate Edit "{\"file_path\":\"$D/a.ts\"}")"
# #152: an implementation launch is checked in each checkout its brief names, the session's own only when it names none
GR="$HOME/.mergeworthy/work/gate-repro"; mkdir -p "$GR"; git init -q "$GR/wt"; echo 'Tier: M, because a repro of the design gate' > "$GR/scope.md"; echo '# prior art' > "$GR/prior-art.md"
GU="$T/user-checkout"; git init -q "$GU"; printf 'You implement it in %s.\n' "$GR/wt" > "$GR/brief.md"
gatein() { python3 -c 'import json,sys; print(json.dumps({"tool_name":"mcp__t3-code__delegate_task","tool_input":{"role":"implementation","task":sys.argv[1]},"cwd":sys.argv[2]}))' "$1" "$2" | python3 "$R/hooks/pre-design-gate.py" 2>/dev/null; echo $?; }
check "BLOCK (#152): an implementer naming a Tier M checkout with no design, from the user's checkout, from that checkout, and by a brief file; one naming no checkout is checked in its cwd" "2 2 2 2 0" \
  "$(gatein "Implement it in $GR/wt" "$GU") $(gatein "Implement it in $GR/wt" "$GR/wt") $(gatein "Follow $GR/brief.md exactly." "$GU") $(gatein 'Implement it' "$GR/wt") $(gatein 'Implement it' "$GU")"
check "a checkout the brief names only for reference is not where the change goes: it passes beside a target with no Tier, and with no target the cwd decides" "0 0 2" \
  "$(gatein "Implement in $GU. Search $GR/wt only for reference; do not edit it." "$GU") $(gatein "Implement it. Read $GR/wt for reference." "$GU") $(gatein "Implement it. Read $GR/wt for reference." "$GR/wt")"
check "BLOCK: a backticked target with no design read beside a backticked reference; a target with no Tier and the Tier M checkout read for reference passes" "2 0" \
  "$(gatein "Implement in \`$GR/wt\` and read \`$GU\` for reference." "$GU") $(gatein "Implement in \`$GU\` and read \`$GR/wt\` for reference." "$GU")"
check "a checkout the brief says not to edit is no target: a Tier M one with no design beside a target with no Tier passes" 0 "$(gatein "Implement in $GU. Do not edit $GR/wt." "$GU")"
# ---------- pre-design-gate and pre-bash-guard: no file change in a repo before this session read its AGENTS.md and CLAUDE.md ----------
I="$T/instr"; mkdir -p "$I/sub"; git -C "$I" init -q; printf 'rules\n' > "$I/AGENTS.md"; printf '@AGENTS.md\n' > "$I/CLAUDE.md"
IN="$T/instr-none"; mkdir -p "$IN"; git -C "$IN" init -q
for x in "$I" "$IN"; do (cd "$x" && bash "$R/bin/pr-steps" preflight 'none, because instruction reads are tested here' >/dev/null && bash "$R/bin/pr-steps" approach "$T/approach.md" >/dev/null); done
ir_tr() { # <transcript> <event>...: read:<path> | bash:<cwd>|<command> | compact; failread: and failbash: get an error result
  python3 - "$@" <<'EOF'
import json, sys
out = open(sys.argv[1], 'w')
w = lambda e: out.write(json.dumps(e, separators=(',', ':')) + '\n')  # Claude Code writes compact JSON
def call(n, cwd, name, i, err):
    w({"type": "assistant", "cwd": cwd, "message": {"role": "assistant", "content": [{"type": "tool_use", "id": f"toolu_{n}", "name": name, "input": i}]}})
    w({"type": "user", "cwd": cwd, "message": {"role": "user", "content": [{"type": "tool_result", "tool_use_id": f"toolu_{n}", "content": "Permission denied" if err else "rules", "is_error": err}]}})
w({"type": "user", "message": {"role": "user", "content": "fix the bug"}})
for n, ev in enumerate(sys.argv[2:]):
    kind, _, v = ev.partition(':')
    if kind.endswith('read'): call(n, '/', 'Read', {"file_path": v}, kind.startswith('fail'))
    elif kind.endswith('bash'): call(n, v.split('|', 1)[0], 'Bash', {"command": v.split('|', 1)[1]}, kind.startswith('fail'))
    elif kind == 'compact': w({"type": "system", "subtype": "compact_boundary", "content": "Conversation compacted"})
EOF
}
iedit() { # <transcript> <tool> <file> [extra hook input as JSON]: pre-design-gate's exit code (its message in $T/ierr)
  python3 -c 'import json,sys; d={"tool_name":sys.argv[2],"tool_input":{("notebook_path" if sys.argv[2]=="NotebookEdit" else "file_path"):sys.argv[3]},"cwd":sys.argv[4],"transcript_path":sys.argv[1]}; d.update(json.loads(sys.argv[5])); print(json.dumps(d))' "$1" "$2" "$3" "$T" "${4:-{\}}" | python3 "$R/hooks/pre-design-gate.py" 2>"$T/ierr"; echo $?
}
ibash() { # <transcript> <command> [cwd]: pre-bash-guard's exit code for the command run in cwd, by default $I
  python3 -c 'import json,sys; print(json.dumps({"tool_name":"Bash","tool_input":{"command":sys.argv[2]},"cwd":sys.argv[3],"transcript_path":sys.argv[1]}))' "$1" "$2" "${3:-$I}" | python3 "$R/hooks/pre-bash-guard.py" 2>"$T/ierr"; echo $?
}
IT="$T/instr.jsonl"; ir_tr "$IT"
check "BLOCK: an edit in a repo whose root has AGENTS.md and CLAUDE.md, before reading them, naming both" "2 1" "$(iedit "$IT" Edit "$I/a.ts") $(grep -c "read this repo's instructions first.*$I/AGENTS.md, $I/CLAUDE.md" "$T/ierr")"
check "BLOCK: Write, MultiEdit and NotebookEdit there, and a new file in a new folder" "2 2 2 2" "$(iedit "$IT" Write "$I/b.ts") $(iedit "$IT" MultiEdit "$I/a.ts") $(iedit "$IT" NotebookEdit "$I/n.ipynb") $(iedit "$IT" Write "$I/new/dir/c.ts")"
ir_tr "$IT" "read:$I/AGENTS.md"; check "BLOCK: with only AGENTS.md read, naming CLAUDE.md" "2 1" "$(iedit "$IT" Edit "$I/a.ts") $(grep -c "follow them: $I/CLAUDE.md$" "$T/ierr")"
ir_tr "$IT" "read:$I/AGENTS.md" "read:$I/CLAUDE.md"; check "an edit passes once both were read" 0 "$(iedit "$IT" Edit "$I/sub/a.ts")"
ir_tr "$IT" "bash:$T|cd $I && cat AGENTS.md" "bash:$I|sed -n 1,40p CLAUDE.md"; check "a cat after cd, and a sed -n, count as reads" 0 "$(iedit "$IT" Edit "$I/a.ts")"
ir_tr "$IT" "bash:$I|sed -i s/a/b/ AGENTS.md" "read:$I/CLAUDE.md"; check "BLOCK: sed -i doesn't count as a read" 2 "$(iedit "$IT" Edit "$I/a.ts")"
ir_tr "$IT" "read:$I/AGENTS.md" "read:$I/CLAUDE.md" compact; check "BLOCK: reads before the last compaction don't count" 2 "$(iedit "$IT" Edit "$I/a.ts")"
check "BLOCK: no transcript at all" 2 "$(iedit "$T/no-such.jsonl" Edit "$I/a.ts")"
SUB="$T/instr-agent.jsonl"; ir_tr "$SUB"; ir_tr "$IT" "read:$I/AGENTS.md" "read:$I/CLAUDE.md"
check "BLOCK: a subagent whose own transcript has no read, though its session's has" 2 "$(iedit "$IT" Edit "$I/a.ts" "{\"agent_id\":\"a1\",\"agent_transcript_path\":\"$SUB\"}")"
ir_tr "$IT"
check "a repo without AGENTS.md or CLAUDE.md is never blocked" 0 "$(iedit "$IT" Edit "$IN/a.ts")"
check "a path outside any git repo is never blocked" 0 "$(iedit "$IT" Write "$T/nogit/a.md")"
check "BLOCK: a command writing into that repo before the reads: a redirect, tee, sed -i, cp" "2 2 2 2" "$(ibash "$IT" "echo x > $I/a.txt") $(ibash "$IT" "echo x | tee sub/b.txt") $(ibash "$IT" "sed -i s/a/b/ $I/a.ts") $(ibash "$IT" "cp /etc/hostname $I/h")"
check "a command reading there, or writing outside it, passes" "0 0 0" "$(ibash "$IT" "cat $I/AGENTS.md") $(ibash "$IT" "echo x > /dev/null") $(ibash "$IT" "echo x > $T/nogit/a.md")"
check "a log a background job writes after its cd lands in that dir: outside it passes, into it blocks" "0 2" \
  "$(ibash "$IT" "cd $T/nogit && nohup pnpm dev > log 2>&1 &") $(ibash "$IT" "cd $I && nohup pnpm dev > log 2>&1 &")"
check "logs background subshells in a loop write to \$S/\$w paths, S set on the line: outside it passes, into it blocks" "0 2" \
  "$(ibash "$IT" "S=$T/nogit; for w in a b; do (cd \$S/\$w && pnpm install > \$S/\$w-install.log 2>&1) & done; wait") $(ibash "$IT" "S=$I; for w in a b; do (cd \$S/\$w && pnpm install > \$S/\$w-install.log 2>&1) & done; wait")"
check "BLOCK: eval runs its script in this shell: a write after its cd into the repo, or to a path its variable names there" "2 2" \
  "$(ibash "$IT" "eval 'cd $I'; echo x > a.txt" "$T/nogit") $(ibash "$IT" "eval 'WD=$I'; echo x > \$WD/a.txt" "$T/nogit")"
check "BLOCK: a variable set in a branch may or may not hold after it, nor falls back to the environment's: a write to a path it starts" "2 2" \
  "$(ibash "$IT" "WD=$I; if false; then WD=$T/nogit; fi; echo x > \$WD/a.txt" "$T/nogit") $(WD=$T/nogit ibash "$IT" "if true; then WD=$I; fi; echo x > \$WD/a.txt" "$T/nogit")"
check "BLOCK: a call to a function the line defines runs its cd or assignment there, after an absolute cd too: a write after it" "2 2" \
  "$(ibash "$IT" "f() { cd $I; }; cd $T/nogit; f; echo x > a.txt" "$T/nogit") $(ibash "$IT" "f() { WD=$I; }; WD=$T/nogit; f; echo x > \$WD/a.txt" "$T/nogit")"
check "a word with a quoted or escaped \$ isn't expanded: '\$WD/a.txt' or \\\$WD/a.txt lands under a folder named \$WD where the line runs; BLOCK: there in the repo, passes outside one" "2 2 0 0" \
  "$(ibash "$IT" "WD=$T/nogit; echo x > '\$WD/a.txt'") $(ibash "$IT" "WD=$T/nogit; echo x > \\\$WD/a.txt") $(ibash "$IT" "WD=$I; echo x > '\$WD/a.txt'" "$T/nogit") $(ibash "$IT" "WD=$I; echo x > \\\$WD/a.txt" "$T/nogit")"
check "a word's quoted part holding no \$ leaves its expansion expanded: a write to \"\$WD\"'/a.txt' after WD=… resolves; a quote inside its substitution doesn't make a word literal" "0 0" \
  "$(ibash "$IT" "WD=$T/nogit; echo x > \"\$WD\"'/a.txt'") $(ibash "$IT" "cd $T/nogit && for f in a/b; do n=\$(echo \$f | tr '/.' '__'); echo x > \$n; done")"
check "cd into \$(git rev-parse --show-toplevel)/sub resolves where the substitution runs: a write there is judged by that repo's rule" "2 1" \
  "$(ibash "$IT" "cd $I && cd \"\$(git rev-parse --show-toplevel)/sub\" && echo x > a.txt" "$T/nogit") $(grep -c "follow them: $I/AGENTS.md" "$T/ierr")"
check "a double-quoted bash -c, sh -c or setsid nohup bash -c script reads \$NAME from this shell, in the script's own quotes too, and its \\\$? stays the child's; BLOCK: into the repo, by its rule" "0 0 0 0 2 2" \
  "$(ibash "$IT" "P=$T/nogit; bash -c \"echo x > \$P/a; echo \\\$? > \$P/b\"") $(ibash "$IT" "P=$T/nogit; sh -c \"echo x > \$P/a\"") $(ibash "$IT" "P=$T/nogit; setsid nohup bash -c \"\$P/run.sh \$P/e.log; echo \\\$? > \$P/e.exit\" > \$P/o.log 2>&1 < /dev/null &") $(ibash "$IT" "P=$T/nogit; bash -c \"echo x > '\$P/a'\"") $(ibash "$IT" "P=$I; bash -c \"echo x > \$P/a; echo \\\$?\"" "$T/nogit") $(ibash "$IT" "P=$I; bash -c \"echo x > '\$P/a'\"" "$T/nogit")"
check "a \$(...) this shell expands in a double-quoted bash -c script runs where this shell is, not where the script cds: from outside any repo it passes; BLOCK: from the repo" "0 2 1" \
  "$(ibash "$IT" "bash -c \"cd $I; echo x > \$(pwd)/a\"" "$T/nogit") $(ibash "$IT" "bash -c \"cd $T/nogit; echo x > \$(pwd)/a\"") $(grep -c "follow them: $I/AGENTS.md" "$T/ierr")"
check "a bash -c script's \$1.. are the words after its \$0, empty past them: a write there passes outside any repo; BLOCK: a word naming the repo, by its rule, from a function's body too, and one it can't tell" "0 0 2 2 2 2 1" \
  "$(ibash "$IT" "bash -c 'echo x > \$1/a.log' _ \"$T/nogit\"" "$T/nogit") $(ibash "$IT" "f() { bash -c 'echo x > \$1/a' _; }; f $I" "$T/nogit") $(ibash "$IT" "bash -c 'cd \$1 && echo x > a' _ $I" "$T/nogit") $(ibash "$IT" "bash -c 'echo x > \$2/a' _ $T/nogit $I" "$T/nogit") $(ibash "$IT" "f() { bash -c 'echo x > \$1/a' _ $I; }; f b" "$T/nogit") $(ibash "$IT" "bash -c 'echo x > \$1/a' _ \$(ls)" "$T/nogit") $(grep -c '`$1` holds the output of `ls`' "$T/ierr")"
check "a bash -c script's \$1.. leave out the command's redirects; BLOCK: past a \$0 that may split, or from xargs or su -c, they can't be told" "0 2 2 2 1" \
  "$(ibash "$IT" "bash -c 'echo x > \$3/a' _ $T/nogit < $I" "$T/nogit") $(ibash "$IT" "bash -c 'echo x > \$1/a' \$(ls) $T/nogit" "$T/nogit") $(ibash "$IT" "echo $T/nogit | xargs bash -c 'echo x > \$1/a' _" "$T/nogit") $(ibash "$IT" "su -c 'echo x > \$1/a' me" "$T/nogit") $(grep -c 'a word the command starting this shell may give it' "$T/ierr")"
check "BLOCK: in a child shell's script, \\\$NAME and a single-quoted script's \$NAME are the child's, and a value holding a space, a \$, a ; or a wildcard is source there: can't be told" "2 2 2 2 2 2" \
  "$(ibash "$IT" "P=$T/nogit; bash -c \"echo x > \\\$P/a\"" "$T/nogit") $(ibash "$IT" "P=$T/nogit; bash -c 'echo x > \$P/a'" "$T/nogit") $(ibash "$IT" "P='$T/nogit/a b'; bash -c \"echo x > \$P/f\"" "$T/nogit") $(ibash "$IT" "P='\$HOME'; HOME=$I bash -c \"echo x > \$P/a\"" "$T/nogit") $(ibash "$IT" "P='$T/nogit;cd $I'; bash -c \"cd \$P; echo x > f\"" "$T/nogit") $(ibash "$IT" "P='$I*'; bash -c \"cd \$P; echo x > f\"" "$T/nogit")"
check "a function's body reads a name set before it and left alone, as written at the top level; BLOCK: into the repo, by its rule, and a call that passes the name" "0 2 2" \
  "$(ibash "$IT" "LOG=$T/nogit/b.log; run() { echo x >> \"\$LOG\"; }; run" "$T/nogit") $(ibash "$IT" "LOG=$I/b.log; run() { echo x >> \"\$LOG\"; }; run" "$T/nogit") $(ibash "$IT" "LOG=$T/nogit/b.log; run() { echo x >> \"\$LOG\"; }; LOG=$I/b.log run" "$T/nogit")"
check "D=\$D python3 - sets D for that command alone: D keeps its value; BLOCK: its value in the repo, by its rule, and one a shell's script reads" "0 2 2" \
  "$(ibash "$IT" "D=$T/nogit; D=\$D python3 -; echo x > \$D/f" "$T/nogit") $(ibash "$IT" "D=$I; D=\$D python3 -; echo x > \$D/f" "$T/nogit") $(ibash "$IT" "HOME=$I sh -c 'echo x > \$HOME/f'" "$T/nogit")"
check "BLOCK: D=<repo> export D, or readonly, declare, typeset, a function's local, keeps D after the command: can't be told" "2 2 2 2 2" \
  "$(for v in export readonly declare typeset; do ibash "$IT" "D=$T/nogit; D=$I $v D; echo x > \$D/d" "$T/nogit"; done | tr '\n' ' ')$(ibash "$IT" "D=$T/nogit; f() { D=$I local D; echo x > \$D/d; }; f" "$T/nogit")"
check "BLOCK: the same text quoted in one word and written plain in another: the plain redirect into the repo isn't taken as literal" 2 \
  "$(ibash "$IT" "WD=$I; echo '\$WD/a.txt' > \$WD/a.txt" "$T/nogit")"
check "BLOCK: a call to a function that calls one defined after it: the write after the call can't be told" 2 \
  "$(ibash "$IT" "g() { f; }; f() { cd $I; }; cd $T/nogit; g; echo x > a.txt" "$T/nogit")"
check "BLOCK: an absolute path whose folder holds an expansion left unexpanded (its text quoted elsewhere in the command) can't be told" 2 \
  "$(ibash "$IT" "WD=${I##*/}; echo '$T/\$WD/a.txt' > $T/\$WD/a.txt" "$T/nogit")"
check "BLOCK: a written path that is a variable a branch may have changed is judged for each value it may hold; a loop's variable over words holding a /, into the repo, is refused by its rule; over a command's output it reaches the folder before it, outside any repo" "2 2 0" \
  "$(ibash "$IT" "F=$I/a.txt; if false; then F=$T/nogit/other.txt; fi; echo x > \$F" "$T/nogit") $(ibash "$IT" "D=$I; for f in a/b c; do echo x > \$D/\$f; done" "$T/nogit") $(ibash "$IT" "D=$T/nogit; for f in \$(ls a/b); do echo x > \$D/\$f; done" "$T/nogit")"
check "a loop's variable holds the words the line lists: a write to each, in a folder or a name, passes outside any repo, from nested loops and assignments too" "0 0 0 0" \
  "$(ibash "$IT" "cd $T/nogit && for d in a b; do echo x > \$d/f.txt; done") $(ibash "$IT" "D=$T/nogit; for f in a/b c; do echo x > \$D/\$f; done" "$T/nogit") $(ibash "$IT" "for a in x y; do for b in \$a/1 \$a/2; do echo x > \$b; done; done" "$T/nogit") $(ibash "$IT" "for n in a b; do D=$T/nogit/\$n; echo x > \$D/f; done" "$T/nogit")"
check "BLOCK: a loop word naming the repo, among others, or reached from it, names the repo: read its instructions" "2 1 2 2 2" \
  "$(ibash "$IT" "cd $T/nogit && for d in $I b; do echo x > \$d/f; done") $(grep -c "follow them: $I/AGENTS.md" "$T/ierr") $(ibash "$IT" "for n in $I b; do D=\$n; echo x > \$D/f; done" "$T/nogit") $(ibash "$IT" "for a in $I y; do for b in \$a/1; do echo x > \$b; done; done" "$T/nogit") $(ibash "$IT" "L='$I b'; for d in \$L; do echo x > \$d/f; done" "$T/nogit")"
check "BLOCK: a loop's glob matches on disk are its values, into the repo; a brace word isn't listed; after the loop its variable can't be told; a command's output can't either" "2 2 2 2" \
  "$(ibash "$IT" "for f in $T/*/CLAUDE.md; do sed -i s/a/b/ \$f; done" "$T/nogit") $(ibash "$IT" "for d in {$I,b}; do echo x > \$d/f; done" "$T/nogit") $(ibash "$IT" "for f in a b; do :; done; echo x > \$f" "$T/nogit") $(ibash "$IT" "for f in \$(rg -l x); do sed -i s/a/b/ \$f; done" "$T/nogit")"
check "BLOCK: a loop's listed .review.out is refused by the review rule, naming who writes it" "2 1" \
  "$(ibash "$IT" "for f in a.review.out; do printf CLEAN > \$f; done" "$T/nogit") $(grep -c 'codex exec -o' "$T/ierr")"
check "BLOCK: a command named by a variable a loop's value set, or a positional parameter, stays refused" "2 2" \
  "$(ibash "$IT" "for f in a b; do G=\$f; \$G push; done" "$T/nogit") $(ibash "$IT" "G=\$1; \$G push" "$T/nogit")"
check "a loop over 64 words passes; BLOCK: over 65 it can't be told, saying the cap" "0 2 1" \
  "$(ibash "$IT" "for f in $(seq -s ' ' 1 64); do echo x > \$f; done" "$T/nogit") $(ibash "$IT" "for f in $(seq -s ' ' 1 65); do echo x > \$f; done" "$T/nogit") $(grep -c 'more than 64 values' "$T/ierr")"
check "a cd to a loop's word in a subshell holds there: a relative write lands under it, outside any repo it passes; BLOCK: under the repo; BLOCK: a relative cd in the loop's own body, whose next pass starts where it ended" "0 2 2" \
  "$(ibash "$IT" "cd $T/nogit && for n in a b; do (cd \$n && echo hi > ../\$n-install.log; echo \"\$n \$?\"); done") $(ibash "$IT" "for n in $I b; do (cd \$n && echo x > f); done" "$T/nogit") $(ibash "$IT" "for v in a b; do cd \$v; echo x > f; done" "$T/nogit")"
check "a name a command sets where the walk can't follow is unknown only from that command on: assigned after a source, or written before a read, it holds; BLOCK: after the read" "0 0 2" \
  "$(ibash "$IT" ". $T/nogit/env.sh; W=$T/nogit; echo x > \$W/a.txt" "$T/nogit") $(F=$T/nogit ibash "$IT" "echo x > \$F/a; read F" "$T/nogit") $(F=$T/nogit ibash "$IT" "read F; echo x > \$F/a" "$T/nogit")"
check "a loop's body starts where its last pass ended: BLOCK: a write before its cd into the repo; a relative cd after an absolute one in the body holds" "2 0" \
  "$(ibash "$IT" "for x in a b; do echo x > f; cd $I; done" "$T/nogit") $(ibash "$IT" "for x in a; do cd $T/nogit; cd sub; echo x > f; done" "$T/nogit")"
check "a for loop's variable assigned outside its body holds its words in it" 0 "$(ibash "$IT" "f=x; for f in a b; do echo x > $T/nogit/\$f; done" "$T/nogit")"
check "BLOCK: a loop's body starts with what a loop inside it binds, and what the body of a function it defines and calls sets; its own variable, which each pass binds again, holds" "2 2 0" \
  "$(ibash "$IT" "D=$T/nogit; for x in a b; do echo x > \$D/a; for D in $I; do :; done; done" "$T/nogit") $(ibash "$IT" "D=$T/nogit; for x in a b; do echo x > \$D/a; f() { D=$I; }; f; done" "$T/nogit") $(ibash "$IT" "for D in $T/nogit; do echo x > \$D/a; for D in $I; do :; done; done" "$T/nogit")"
check "BLOCK: a loop's body that calls a function it defines starts with what every function it defines sets, one called through another too" "2 2" \
  "$(ibash "$IT" "D=$T/nogit; for x in a b; do echo x > \$D/a; f() { g; }; g() { D=$I; }; f; done" "$T/nogit") $(ibash "$IT" "for x in a b; do echo x > a; f() { g; }; g() { cd $I; }; f; done" "$T/nogit")"
check "BLOCK: a loop's body that calls a function defined before it starts with what every function it defines sets, as the earlier one may call it" "2 2" \
  "$(ibash "$IT" "D=$T/nogit; f() { g; }; for x in a b; do echo x > \$D/a; g() { read D <<< $I; }; f; done" "$T/nogit") $(ibash "$IT" "f() { g; }; for x in a b; do echo x > a; g() { cd $I; }; f; done" "$T/nogit")"
check "a function a loop's body defines but doesn't call changes nothing at the body's start: a write before it holds" "0 0" \
  "$(ibash "$IT" "D=$T/nogit; for x in a b; do echo x > \$D/a; f() { D=$I; }; done" "$T/nogit") $(ibash "$IT" "for x in a b; do echo x > a; f() { cd $I; }; done" "$T/nogit")"
check "BLOCK: a relative file from each of a cd's listed targets, past the cap, can't be told, saying the cap" "2 1" "$(ibash "$IT" "for a in $(seq -s ' ' 1 9); do (cd \$a; for b in $(seq -s ' ' 1 9); do echo x > \$b; done); done" "$T/nogit") $(grep -c 'more than 64 values' "$T/ierr")"
check "a subshell's cd to a loop's word ends with it: a relative write after it lands where the line was" 0 "$(ibash "$IT" "for n in $I; do (cd \$n; true); echo y > g; done" "$T/nogit")"
check "BLOCK: a cd in a branch over a loop's words, once it is left, can't be told; an absolute one in the loop's body lands in each word, the repo too" "2 2" \
  "$(ibash "$IT" "for n in $T/nogit; do if true; then cd \$n; fi; done; echo x > f" "$T/nogit") $(ibash "$IT" "for v in $I $T/nogit; do cd \$v; echo x > f; done" "$T/nogit")"
lost() { echo "$(ibash "$IT" "$1" "$T/nogit") $(grep -cF "\`f\` lands in ($2)" "$T/ierr")"; }  # <command> <cause>: the exit code, and whether the refusal names that cause
check "BLOCK: a relative write where the dir can't be told names the one command that lost it: a cd to a target it can't read (at the top, in bash -c), cd -, popd, a loop's cd inside and after it, a function's cd, a heredoc's script, a relative cd after cd -" \
  "2 1|2 1|2 1|2 1|2 1|2 1|2 1|2 1|2 1|2 1|2 1" \
  "$(lost 'cd "$NOWHERE" && echo x > f' "after \`cd \$NOWHERE\`, whose target it can't read")|$(lost 'cd "$(git rev-parse --show-toplevel)" && echo x > f' "after \`cd \$(git rev-parse --show-toplevel)\`, whose target it can't read")|$(lost "bash -c 'cd \"\$NOWHERE\"; echo x > f'" "after \`cd \$NOWHERE\`, whose target it can't read")|$(lost 'cd - && echo x > f' 'after `cd -`')|$(lost 'cd /tmp && popd && echo x > f' 'after `popd`')|$(lost 'while true; do cd a; echo x > f; break; done' 'the loop around it runs `cd a`')|$(lost 'for d in a b; do cd $d; done; echo x > f' 'after a loop that runs a cd')|$(lost 'f() { cd /tmp; }; f; echo x > f' 'after `f`, a function that runs a cd')|$(lost 'f() { cd /tmp; }; echo x > f' 'after the function `f`, whose body runs a cd')|$(lost "$(printf 'bash <<E\necho x > f\nE')" 'in a script a shell reads from a heredoc or <<<')|$(lost 'cd -; cd a; echo x > f' 'after `cd -`')"
mkdir -p "$T/nogit/a" "$T/nogit/b"
check "a cd in a branch leaves each folder it may run in, and a relative write is judged in each: an if, an else, a ||, a function called from two dirs, a subshell's cd to a loop's words" "0 0 0 0 0" \
  "$(ibash "$IT" "if [ -n \"\$X\" ]; then cd $T/nogit/a; else cd $T/nogit/b; fi; echo x > f" "$T/nogit") $(ibash "$IT" "if [ -n \"\$X\" ]; then cd $T/nogit/a; fi; echo x > f" "$T/nogit") $(ibash "$IT" "cd $T/nogit/a || cd $T/nogit/b; echo x > f" "$T/nogit") $(ibash "$IT" "f() { echo x > f; }; cd $T/nogit/a; f; cd $T/nogit/b; f" "$T/nogit") $(ibash "$IT" "for d in $T/nogit/a $T/nogit/b; do (cd \$d && echo x > f); done" "$T/nogit")"
check "BLOCK: a relative write after a cd in a branch is refused when one folder it may run in is a repo whose instructions weren't read, a function's call there too" "2 2" \
  "$(ibash "$IT" "if [ -n \"\$X\" ]; then cd $I; fi; echo x > f" "$T/nogit") $(ibash "$IT" "f() { echo x > f; }; cd $T/nogit/a; f; cd $I; f" "$T/nogit")"
check "BLOCK: a check that needs one dir, after a cd in a branch, names each folder it may run in, and only those: an if's arms, an elif's and the start where no arm may run" "2 1 2 1" \
  "$(ibash "$IT" "if [ -n \"\$X\" ]; then cd $T/nogit/a; else cd $T/nogit/b; fi; pnpm publish" "$T/nogit") $(grep -cF "(it may run in any of \`$T/nogit/a\`, \`$T/nogit/b\`)" "$T/ierr") $(ibash "$IT" "if [ -n \"\$X\" ]; then cd $T/nogit/a; elif [ -z \"\$X\" ]; then cd $T/nogit/b; fi; pnpm publish" "$T/nogit") $(grep -cF "(it may run in any of \`$T/nogit/a\`, \`$T/nogit\`, \`$T/nogit/b\`)" "$T/ierr")"
check "BLOCK: a commit, a push or a compose file after a cd in a branch, or a git -C to a variable a branch sets, names each checkout or file it may be" "2 1 2 1 2 1 2 1" \
  "$(ibash "$IT" "if [ -n \"\$X\" ]; then cd $I; else cd $IN; fi; git commit -m x" "$T/nogit") $(grep -cF "(it may run in any of \`$I\`, \`$IN\`)" "$T/ierr") $(ibash "$IT" "if [ -n \"\$X\" ]; then D=$I; else D=$IN; fi; git -C \"\$D\" commit -m x" "$T/nogit") $(grep -cF "(it may run in any of \`$I\`, \`$IN\`)" "$T/ierr") $(ibash "$IT" "if [ -n \"\$X\" ]; then cd $I; else cd $IN; fi; git push origin main" "$T/nogit") $(grep -cF "this push runs in (it may run in any of \`$I\`, \`$IN\`)" "$T/ierr") $(ibash "$IT" "if [ -n \"\$X\" ]; then cd $T/nogit/a; else cd $T/nogit/b; fi; docker compose -f compose.yml up" "$T/nogit") $(grep -cF "(it may be any of \`$T/nogit/a/compose.yml\`, \`$T/nogit/b/compose.yml\`)" "$T/ierr")"
BR="$T/branches"; mkdir -p "$BR/a/b" "$BR/b"; git -C "$BR/a/b" init -q; echo rules > "$BR/a/b/AGENTS.md"
check "the arms of an if or case each start where the first did: a relative cd in each lands beside the other, never in one below it; an assignment in each replaces the one before; BLOCK: a case arm before the last cds into the repo, or sets the folder written" "0 0 2 2" \
  "$(ibash "$IT" "if [ -n \"\$X\" ]; then cd a; else cd b; fi; echo x > f" "$BR") $(ibash "$IT" "D=$I; if [ -n \"\$X\" ]; then D=$T/nogit/a; else D=$T/nogit/b; fi; cd \"\$D\"; echo x > f" "$T/nogit") $(ibash "$IT" "case \"\$X\" in '') cd $I;; *) cd $T/nogit/a;; esac; echo x > f" "$T/nogit") $(ibash "$IT" "case \"\$X\" in '') D=$I;; *) D=$T/nogit/a;; esac; echo x > \"\$D/f\"" "$T/nogit")"
check "a variable a branch may set holds what it held before too: a cd to it, empty and unquoted, goes home; BLOCK when one value is the repo, and a check that needs one dir names home and the branch's folder" "0 2 2 1" \
  "$(ibash "$IT" "if [ -n \"\$X\" ]; then D=$T/nogit/a; fi; cd \$D; echo x > f" "$T/nogit") $(ibash "$IT" "if [ -n \"\$X\" ]; then D=$I; fi; cd \"\$D\"; echo x > f" "$T/nogit") $(ibash "$IT" "if [ -n \"\$X\" ]; then D=$T/nogit/a; fi; cd \$D; pnpm publish" "$T/nogit") $(grep -cF "(it may run in any of \`$HOME\`, \`$T/nogit/a\`)" "$T/ierr")"
check "a cd that fails or may not run leaves the shell where it was for what may follow: after an ||, a relative fallback cd from there, and a write; after a ;, a cd a test may skip, or to a quoted empty value; not after its && (a cd to a mktemp's folder) or an || that exits; BLOCK where that folder is the repo" "2 0 2 2 2 0 0 0 0" \
  "$(ibash "$IT" "cd missing || cd instr; echo x > f" "$T") $(ibash "$IT" "cd missing || cd a; echo x > f" "$T/nogit") $(ibash "$IT" "if [ -z \"\$X\" ]; then cd $I; fi; cd $T/nogit/missing || echo x > f" "$T/nogit") $(ibash "$IT" "if [ -z \"\$X\" ]; then cd $I; fi; [ -n \"\$X\" ] && cd $T/nogit/a; echo x > f" "$T/nogit") $(ibash "$IT" "if [ -n \"\$X\" ]; then D=$T/nogit/a; fi; cd \"\$D\"; echo x > f") $(ibash "$IT" "if [ -n \"\$X\" ]; then D=$T/nogit/a; fi; cd \"\$D\" && echo x > f") $(ibash "$IT" "if [ -n \"\$X\" ]; then D=$T/nogit/a; fi; cd \$D; echo x > f") $(ibash "$IT" "cd $T/nogit/a || exit 1; echo x > f") $(ibash "$IT" "cd \"\$(mktemp -d)\" && echo x > f")"
mkdir -p "$T/plainrepo"; git -C "$T/plainrepo" init -q
SRC="$T/opaque"; mkdir -p "$SRC"; echo . > "$SRC/p"; echo CI=1 > "$SRC/ok.sh"; echo "OUT=$I" > "$SRC/out.sh"
check "after a source or eval it can't follow, HOME keeps its value: a cd to \$HOME/x and a relative write there pass, and a write through \$HOME/x; BLOCK: any other variable the line doesn't set may hold what the sourced file gave it, the repo here" "0 0 2 2" \
  "$(ibash "$IT" "source \$(cat p)/ok.sh && cd \$HOME/x && echo x > log" "$SRC") $(ibash "$IT" "source \$(cat p)/ok.sh; echo x > \$HOME/x/log" "$SRC") $(OUT=$T/nogit/a ibash "$IT" "source \$(cat p)/out.sh; echo x > \"\$OUT/f\"" "$SRC") $(OUT=$T/nogit/a ibash "$IT" "eval \"\$(cat out.sh)\"; echo x > \"\$OUT/f\"" "$SRC")"
check "a write under \$(git rev-parse --show-toplevel) is judged in the repo it names: one without instructions passes; BLOCK: one whose instructions weren't read, by its rule" "0 2 1" \
  "$(ibash "$IT" "echo x > \"\$(git rev-parse --show-toplevel)/x\"" "$T/plainrepo") $(ibash "$IT" "echo x > \"\$(git rev-parse --show-toplevel)/x\"" "$I") $(grep -c "follow them: $I/AGENTS.md" "$T/ierr")"
check "a write through a variable a branch may set is judged at each value it may hold, the one before the branch too: outside any repo it passes; BLOCK: one value in the repo" "0 2" \
  "$(ibash "$IT" "if [ -n \"\$X\" ]; then D=$T/nogit/a; fi; echo x > \$D/f" "$T/nogit") $(ibash "$IT" "if [ -n \"\$X\" ]; then D=$I; fi; echo x > \$D/f" "$T/nogit")"
check "BLOCK: a cd to a loop's word, in the loop that cds, names the loop, not the word" "2 1" "$(lost 'for d in a b; do cd $d; echo x > f; done' "the loop around it runs \`cd \$d\`")"
check "a part that can't hold a / may stand in a file's name: \$\$, \$(( )), \${#x}, \$(basename), \${f##*/}, \${f//\\//_}, \$(date +%s), \$(git rev-parse HEAD), a hash" "0 0 0 0 0 0 0 0 0" \
  "$(ibash "$IT" "cd $T/nogit && echo x > /tmp/x.\$\$") $(ibash "$IT" "echo x > a\$((1+1))" "$T/nogit") $(ibash "$IT" "echo x > a\${#y}" "$T/nogit") $(ibash "$IT" "cd $T/nogit && for f in a/x b/y; do echo x > out-\$(basename \$f).txt; done") $(ibash "$IT" "for j in \$(ls); do echo x > ci-\${j##*/}.log; done" "$T/nogit") $(ibash "$IT" "for j in \$(ls); do echo x > ci-\${j//\\//_}.log; done" "$T/nogit") $(ibash "$IT" "echo x > \$(date -u +%Y-%m-%d_%s).log" "$T/nogit") $(ibash "$IT" "echo x > \$(git rev-parse --short HEAD).log" "$T/nogit") $(ibash "$IT" "echo x > \$(echo y | md5sum | cut -c1-8).log" "$T/nogit")"
check "a pattern over a loop's words is evaluated per word: \${g/:/-}, n=\${b%%:*}, \${f%.md}; BLOCK: when a value lands in the repo" "0 0 2 2" \
  "$(ibash "$IT" "for g in a:b c:d; do echo x > \${g/:/-}.log; done" "$T/nogit") $(ibash "$IT" "for b in 1:x 2:y; do n=\${b%%:*}; echo x > branch-\$n.md; done" "$T/nogit") $(ibash "$IT" "for f in $I/a.md; do echo x > \${f%.md}.log; done" "$T/nogit") $(ibash "$IT" "for f in $I:b; do echo x > \${f%%:*}/log; done" "$T/nogit")"
check "BLOCK: a piece in a file's folder; an unknown's pattern that leaves its /; a command's output, a hash of a named file's too; a date format that may print a / after a name reaches the dir, outside any repo" "2 0 2 2 2" \
  "$(ibash "$IT" "echo x > \$(date +%s)/a" "$T/nogit") $(ibash "$IT" "echo x > a\$(date +%D)" "$T/nogit") $(ibash "$IT" "echo x > \$(rg -l x)" "$T/nogit") $(ibash "$IT" "for j in \$(ls); do echo x > \${j%%:*}; done" "$T/nogit") $(ibash "$IT" "echo x > \$(md5sum a/b)" "$T/nogit")"
GP="$T/nogit/gp"; mkdir -p "$GP/gates-abc1234.parts" "$GP/repo-abc1234.parts"; git -C "$GP/repo-abc1234.parts" init -q; printf 'rules\n' > "$GP/repo-abc1234.parts/AGENTS.md"
check "a piece beside other text in a folder's name reaches each folder it matches and a new one: a write there passes outside any repo; BLOCK: when a matching folder is a repo whose instructions weren't read; a folder name that is only a piece still can't be told" "0 2 1 2" \
  "$(ibash "$IT" "G=$GP/gates-\$(git rev-parse --short HEAD).parts; mkdir -p \$G; echo x > \$G/a.log" "$T/nogit") $(ibash "$IT" "G=$GP/repo-\$(git rev-parse --short HEAD).parts; mkdir -p \$G; echo x > \$G/a.log" "$T/nogit") $(grep -c "follow them: $GP/repo-abc1234.parts/AGENTS.md" "$T/ierr") $(ibash "$IT" "echo x > $GP/gates-abc1234.parts/\$RANDOM/x" "$T/nogit")"
mkdir -p "$GP/x" "$GP/.h-repo"; git -C "$GP/.h-repo" init -q; printf 'rules\n' > "$GP/.h-repo/AGENTS.md"
check "BLOCK: a folder name of a piece and dots alone can be .. (into a repo whose instructions weren't read); a piece matches a hidden folder too" "2 2" \
  "$(ibash "$IT" "j=.; echo x > $GP/x/.\${j##*/}/repo-abc1234.parts/a.log" "$T/nogit") $(ibash "$IT" "G=$GP/\$(git rev-parse --short HEAD)-repo; echo x > \$G/a.log" "$T/nogit")"
RS="$T/nogit/reach"; RW="$T/nogit/reach-walk"; mkdir -p "$RS/w" "$RW/node_modules/pkg"; git -C "$RW/node_modules/pkg" init -q; printf 'rules\n' > "$RW/node_modules/pkg/AGENTS.md"
check "a computed part after a known folder reaches that folder: a loop's counter, one after a relative .., a read loop's quoted cp pass outside any repo, past a repo in node_modules; BLOCK: the same in a repo whose instructions weren't read, naming them" "0 0 0 0 2 2 2 1" \
  "$(ibash "$IT" "S=$RS; for t in a b; do n=1; while [ -e \$S/l-\$t-\$n.log ]; do n=\$((n+1)); done; echo x > \$S/l-\$t-\$n.log; done" "$RS/w") $(ibash "$IT" "n=\$(echo x); echo y > ../scratch/logs/e2e-final-\$n.log" "$RS/w") $(ibash "$IT" "git ls-files | while read f; do cp \"\$f\" \"$RS/c4new/\$f\"; done" "$RS/w") $(ibash "$IT" "echo x > $RW/\$d/x" "$RS/w") $(ibash "$IT" "S=$I; for t in a b; do n=1; while [ -e \$S/l-\$t-\$n.log ]; do n=\$((n+1)); done; echo x > \$S/l-\$t-\$n.log; done" "$RS/w") $(ibash "$IT" "n=\$(echo x); echo y > ../scratch/logs/e2e-final-\$n.log" "$I/sub") $(ibash "$IT" "git ls-files | while read f; do cp \"\$f\" \"$I/c4new/\$f\"; done" "$RS/w") $(grep -c "follow them: $I/AGENTS.md" "$T/ierr")"
git -C "$RW" init -q "$RW/co"; printf 'rules\n' > "$RW/co/AGENTS.md"
check "BLOCK: a computed part after a folder outside any repo reaches each repo below it, naming its instructions; one starting the word, a .. after it, or an unquoted argument bash may split can't be told; one above the step records reaches them" "2 1 2 2 1 2 1 2 1" \
  "$(ibash "$IT" "echo x > $RW/\$d/x" "$RS/w") $(grep -c "follow them: $RW/co/AGENTS.md" "$T/ierr") $(ibash "$IT" 'echo x > $f/a' "$RS/w") $(ibash "$IT" "W=$RS; echo x > \$W/\$d/../x" "$RS/w") $(grep -c 'a `..` after its computed part' "$T/ierr") $(ibash "$IT" "git ls-files | while read f; do cp \$f $RS/c4new/\$f; done" "$RS/w") $(grep -c 'quote it' "$T/ierr") $(ibash "$IT" "echo x > $HOME/.claude/\$f" "$RS/w") $(grep -c 'step records' "$T/ierr")"
check "a variable assigned a known folder and a computed part reaches that folder, in a read loop too; BLOCK: in a repo whose instructions weren't read, naming them; one holding only a computed part, or a .. after it, can't be told" "0 0 2 1 2 2 1" \
  "$(ibash "$IT" "H=\$(date +%s%N); L=$RS/quick-\${H:0:8}.log; echo x > \$L" "$RS/w") $(ibash "$IT" "W=$RS; while read num; do LOG=\"\$W/logs/u-\${num}-x.log\"; echo x > \"\$LOG\"; done < /dev/null" "$RS/w") $(ibash "$IT" "while read n; do L=\"$I/x-\$n.log\"; echo x > \"\$L\"; done < /dev/null" "$RS/w") $(grep -c "follow them: $I/AGENTS.md" "$T/ierr") $(ibash "$IT" 'L=$OUT; echo x > $L' "$RS/w") $(ibash "$IT" "L=$RS/\$n/../x; echo x > \$L" "$RS/w") $(grep -c 'a `..` after its computed part' "$T/ierr")"
check "a variable assigned a known folder and a computed part reaches that folder under a literal child; BLOCK: followed by another variable, even a known one, or by a ..; a known value holding a .. after the computed part, inline or assigned; a known loop word used twice after it passes" "0 2 2 1 2 1 2 1 0" \
  "$(ibash "$IT" "H=\$(date +%s); L=$RS/cache-\${H:0:8}; echo x > \"\$L/output.log\"" "$RS/w") $(ibash "$IT" "X=/$(printf '../%.0s' {1..20})${I#/}/a; H=\$(date +%s); L=$RS/q-\${H:0:8}; echo x > \$L\$X" "$RS/w") $(ibash "$IT" "H=\$(date +%s); L=$RS/q-\${H:0:8}; echo x > \$L/../x" "$RS/w") $(grep -c 'a `..` after its computed part' "$T/ierr") $(ibash "$IT" "X=/$(printf '../%.0s' {1..20})${I#/}/a; H=\$(date +%s); echo x > $RS/x-\${H:0:8}\$X" "$RS/w") $(grep -c 'a `..` after its computed part' "$T/ierr") $(ibash "$IT" "X=/$(printf '../%.0s' {1..20})${I#/}/a; H=\$(date +%s); L=$RS/x-\${H:0:8}\$X; echo x > \$L" "$RS/w") $(grep -c 'a `..` after its computed part' "$T/ierr") $(ibash "$IT" "for label in a b c d e f g h i; do while read n; do echo hi > \"$RS/run-\$n-\$label-\$label.log\"; done < /dev/null; done" "$RS/w")"
check "BLOCK: a computed part in a file's name, past a repo found below its folder, offers \${j##*/} or basename, which pass; none for one with a / after it" "2 1 2 1 0 2 0" \
  "$(ibash "$IT" "for j in \$(gh x); do y > $RW/ci-\$j.log; done" "$RS/w") $(grep -c "follow them: $RW/co/AGENTS.md; if \`\$j\` only names the file, \`\${j##\*/}\` passes" "$T/ierr") $(ibash "$IT" "y > $RW/ci-\$(gh x).log" "$RS/w") $(grep -c 'its `basename` passes' "$T/ierr") $(ibash "$IT" "for j in \$(gh x); do y > $RW/ci-\${j##*/}.log; done" "$RS/w") $(ibash "$IT" "for j in \$(gh x); do y > $RW/\$j/ci.log; done" "$RS/w") $(grep -c 'only names' "$T/ierr")"
RB="$T/nogit/reach-big"; mkdir -p "$RB"/{1..3000}; RN="$T/nogit/reach-nest"; git init -q "$RN/out"; git init -q "$RN/out/in"; printf 'rules\n' | tee "$RN/out/AGENTS.md" > "$RN/out/in/AGENTS.md"; ir_tr "$T/rn.jsonl" "read:$RN/out/AGENTS.md"
check "the walk stops at each repo it finds: one inside it, whose instructions weren't read, isn't reached; BLOCK: past 3000 folders below the folder, offering \${j##*/}" "0 2 1" \
  "$(ibash "$T/rn.jsonl" "echo x > $RN/\$d/x" "$RS/w") $(ibash "$IT" "for j in \$(gh x); do y > $RB/ci-\$j.log; done" "$RS/w") $(grep -c "more than 3000 folders below \`$RB\` to look for repos in; if \`\$j\` only names the file, \`\${j##\*/}\` passes" "$T/ierr")"
rm -rf "$RB" "$RN"  # a later write after a computed part under nogit/ walks it
mkdir -p "$T/nogit/reach-link/a" "$T/nogit/reach-link/b"; ln -sfn "$I" "$T/nogit/reach-link/a/co"; ln -sfn "$I/sub" "$T/nogit/reach-link/b/s"
check "BLOCK: a computed part after a folder reaches a repo through a symlinked folder below it, to the repo or into it, naming its instructions" "2 1 2 1" \
  "$(ibash "$IT" "git ls-files | while read f; do cp \"\$f\" \"$T/nogit/reach-link/a/\$f\"; done" "$RS/w") $(grep -c "follow them: $I/AGENTS.md" "$T/ierr") $(ibash "$IT" "git ls-files | while read f; do cp \"\$f\" \"$T/nogit/reach-link/b/\$f\"; done" "$RS/w") $(grep -c "follow them: $I/AGENTS.md" "$T/ierr")"
check "\$(echo … | tr …) is a piece only when it can't print a /: over a word with none, or one tr removes; BLOCK: over a word holding one, an unknown word, or tr adding one" "0 0 2 2 2" \
  "$(ibash "$IT" "for f in a; do echo x > \$(echo \$f | tr a b); done" "$T/nogit") $(ibash "$IT" "for f in \$(ls); do echo x > \$(echo \$f | tr / _); done" "$T/nogit") $(ibash "$IT" "for f in a/b; do echo x > \$(echo \$f | tr a b); done" "$T/nogit") $(ibash "$IT" "for f in \$(ls); do echo x > \$(echo \$f | tr a b); done" "$T/nogit") $(ibash "$IT" "for f in a; do echo x > \$(echo \$f | tr a /); done" "$T/nogit")"
check "dirname is evaluated per value: a write under it from the repo's path blocks, from outside passes; a default is the value when the variable is unset" "2 0 2 0" \
  "$(ibash "$IT" "for f in $I/a; do echo x > \$(dirname \$f)/b; done" "$T/nogit") $(ibash "$IT" "for f in $T/nogit/a; do echo x > \$(dirname \$f)/b; done" "$T/nogit") $(ibash "$IT" "echo x > \${MW_UNSET:-$I}/b" "$T/nogit") $(ibash "$IT" "echo x > \${MW_UNSET:-$T/nogit}/b" "$T/nogit")"
mkdir -p "$T/nogit/p"; ln -sfn "$I" "$T/nogit/link"
check "a write under what mktemp makes, or realpath, readlink -f or pwd prints, is judged by that place: outside any repo it passes; BLOCK: mktemp's template, -p dir or \$TMPDIR in the repo, readlink -f there, pwd after a cd into it, by its rule" "0 0 0 0 0 0 2 2 2 2 2 2 1" \
  "$(ibash "$IT" 'D=$(mktemp -d) && echo x > "$D/a"') $(ibash "$IT" 'T=$(readlink -f .) && echo x > "$T/b"' "$T/nogit") $(ibash "$IT" 'cd "$(realpath ..)" && echo x > out.txt' "$T/nogit/p") $(ibash "$IT" "cd $I && L=\$(realpath ../nogit); echo x > \$L/a.log" "$T/nogit") $(ibash "$IT" 'D=$(mktemp x.XXX) && echo x > $D' "$T/nogit") $(ibash "$IT" "cd $T/nogit; echo x > \"\$(pwd)/a\"") $(ibash "$IT" "D=\$(mktemp -d $I/x.XXX) && echo x > \"\$D/a\"" "$T/nogit") $(ibash "$IT" "D=\$(mktemp -p $I) && echo x > \$D" "$T/nogit") $(ibash "$IT" "export TMPDIR=$I; D=\$(mktemp -d) && echo x > \"\$D/a\"" "$T/nogit") $(ibash "$IT" 'D=$(mktemp x.XXX) && echo x > $D') $(ibash "$IT" 'T=$(readlink -f .) && echo x > "$T/b"') $(ibash "$IT" "cd $I; echo x > \"\$(pwd)/a\"" "$T/nogit") $(grep -c "follow them: $I/AGENTS.md" "$T/ierr")"
check "BLOCK: realpath or readlink -f through a link, pwd -P in one, readlink without -f, a template or path it can't tell, and mktemp -t beside -p can't be told" "2 2 2 2 2 2 2 1" \
  "$(ibash "$IT" 'cd "$(realpath ..)" && echo x > out.txt' "$T/nogit/link") $(ibash "$IT" 'echo x > "$(pwd -P)/a"' "$T/nogit/link") $(ibash "$IT" 'echo x > "$(readlink link)/a"' "$T/nogit") $(ibash "$IT" 'D=$(mktemp -d $MW_UNSET/x.XXX) && echo x > "$D/a"' "$T/nogit") $(ibash "$IT" 'L=$(realpath $MW_UNSET) && echo x > "$L/a"' "$T/nogit") $(ibash "$IT" "D=\$(mktemp -t -p $T/nogit x.XXX) && echo x > \"\$D/a\"" "$T/nogit") $(ibash "$IT" 'F=$(readlink -f link)/c.js; sed -i s/a/b/ $F' "$T/nogit") $(grep -c '`$F` holds the output of `readlink -f link`' "$T/ierr")"
check "a failing mktemp, realpath or readlink prints nothing, and mktemp's name is a new one: BLOCK: a write after ; past a cd to a realpath -e that fails lands where the line is; a review output mktemp makes in drafts/ can't be placed; an operand that may split or glob can't be told; one plain operand after -- is read; the Xs and a \$\$ in a template's name stay out of its folder" "2 2 1 2 2 2 0 0 0 0" \
  "$(ibash "$IT" "cd \"\$(realpath -e $T/nogit/absent)\"; echo x > out.txt") $(ibash "$IT" "D=\$(mktemp -p $T/nogit/drafts a.XXXX) && codex exec --skip-git-repo-check -o \"\$D\" x < /dev/null" "$T/nogit") $(grep -c "the review output \$D can't be placed" "$T/ierr") $(ibash "$IT" "X='$T/nogit $I'; echo x > \"\$(realpath \$X)/a\"" "$T/nogit") $(ibash "$IT" "echo x > \"\$(realpath $T/nogit/*)/a\"" "$T/nogit") $(ibash "$IT" "S='$T/nogit $I'; D=\$(mktemp -p \$S) && echo x > \"\$D\"" "$T/nogit") $(ibash "$IT" 'echo x > "$(realpath -- .)/a"' "$T/nogit") $(ibash "$IT" 'echo x > "$(readlink -f -- .)/a"' "$T/nogit") $(ibash "$IT" 'D=$(mktemp -u -- x.XXXX) && echo x > "$D"' "$T/nogit") $(ibash "$IT" "D=\$(mktemp -d $T/nogit/x.\$\$.XXXX) && echo x > \"\$D/a\"" "$T/nogit")"
check "a 2>/dev/null leaves a substitution's output as it is: realpath, readlink -f, mktemp -d and pwd with it are placed; BLOCK: with 2>&1 or >/dev/null their output can't be told, and pwd's in the repo, by its rule" "0 0 0 0 2 2 2" \
  "$(ibash "$IT" 'D=$(realpath ./p 2>/dev/null) && printf x > "$D/q.log"' "$T/nogit") $(ibash "$IT" 'D=$(readlink -f ./p 2>/dev/null) && printf x > "$D/q.log"' "$T/nogit") $(ibash "$IT" 'D=$(mktemp -d 2>/dev/null) && printf x > "$D/q.log"' "$T/nogit") $(ibash "$IT" 'D=$(pwd 2>/dev/null) && printf x > "$D/q.log"' "$T/nogit") $(ibash "$IT" 'D=$(realpath ./p 2>&1) && printf x > "$D/q.log"' "$T/nogit") $(ibash "$IT" 'D=$(realpath ./p >/dev/null) && printf x > "$D/q.log"' "$T/nogit") $(ibash "$IT" "cd $I && D=\$(pwd 2>/dev/null) && printf x > \"\$D/q.log\"" "$T/nogit")"
RD="$T/nogit/rdp/drafts"; mkdir -p "$RD"; printf 'Note.\n' > "$RD/note.md"; sha256sum "$RD/note.md" | cut -d' ' -f1 | tr -d '\n' > "$RD/note.md.lint.sha"
check "a command run only once D=\$(realpath …) or readlink -f exited 0 reads its output: a review launch after && passes and is recorded; BLOCK: after ; it may read the empty output of a failure, so the output in drafts/ can't be placed" "0 0 1 2 1" \
  "$(ibash "$IT" 'D=$(realpath ./drafts) && codex exec --skip-git-repo-check -o "$D/note.review.out" review < /dev/null' "$T/nogit/rdp") $(ibash "$IT" 'D=$(readlink -f ./drafts) && codex exec --skip-git-repo-check -o "$D/note.review.out" review < /dev/null' "$T/nogit/rdp") $(ls "$RD"/note.review.out.launch | wc -l) $(ibash "$IT" 'D=$(realpath ./drafts); codex exec --skip-git-repo-check -o "$D/note.review.out" review < /dev/null' "$T/nogit/rdp") $(grep -c "can't be placed" "$T/ierr")"
mkdir -p "$T/nogit/sub/p"; echo "OUT=$T/nogit/sub/p" > "$T/nogit/env.sh"
check "a redirect to an empty name writes nothing: a source after it is still followed, so a write to \$OUT/result it sets passes; BLOCK: after a redirect to a command's output, which may be the sourced file" "0 2" \
  "$(ibash "$IT" 'LOG=${LOG_FILE:-}; printf "starting\n" > "$LOG" || :; source ../env.sh; echo ok > "$OUT/result"' "$T/nogit/sub") $(ibash "$IT" 'printf "starting\n" > "$(cat log.txt)" || :; source ../env.sh; echo ok > "$OUT/result"' "$T/nogit/sub")"
check "a piece reaches a check as a valid path: a file named by \$\$ under a new folder of the repo is that repo's; BLOCK: a cd to one, or a loop's glob under one, can't be told" "2 2 2" "$(ibash "$IT" "echo x > $I/new/a.\$\$" "$T/nogit") $(ibash "$IT" "cd /tmp/x.\$\$ && echo x > f" "$T/nogit") $(ibash "$IT" "for f in /tmp/x.\$\$/*; do echo x > \$f/a; done" "$T/nogit")"
IS="$T/spaced repo"; mkdir -p "$IS"; git -C "$IS" init -q; printf 'rules\n' > "$IS/AGENTS.md"
check "BLOCK: a loop word mixing a quoted part that holds a space with an unquoted expansion can't be told, from a variable or written out; with no space it passes" "2 2 0" \
  "$(ibash "$IT" "R='$IS'; s=x; for f in \"\$R\"/\$s; do echo x > \"\$f\"; done" "$T/nogit") $(ibash "$IT" "s=x; for f in '$IS'/\$s; do echo x > \"\$f\"; done" "$T/nogit") $(ibash "$IT" "R=$T/nogit; s=x; for f in \"\$R\"/\$s; do echo x > \"\$f\"; done" "$T/nogit")"
check "BLOCK: a loop value bash splits or matches when written unquoted can't be told; quoted it passes" "2 2 0" \
  "$(ibash "$IT" "for f in \"$T/nogit/a $IS/f\"; do sed -i s/x/y/ \$f; done" "$T/nogit") $(ibash "$IT" "for f in \"$T/*/f\"; do sed -i s/x/y/ \$f; done" "$T/nogit") $(ibash "$IT" "for f in \"$T/nogit/a b\"; do sed -i s/x/y/ \"\$f\"; done" "$T/nogit")"
check "BLOCK: a loop over an unquoted variable after IFS is set can't be told where it splits" "2" \
  "$(ibash "$IT" "IFS=:; L=$IS:$T/nogit; for f in \$L; do echo x > \"\$f/file\"; done" "$T/nogit")"
check "BLOCK: awk after a hash can print any path; cut and head keep it slash-free" "2 0 0" \
  "$(ibash "$IT" "echo x > \"\$(echo x | sha256sum | awk '{print \"$I/hash\"}')\"" "$T/nogit") $(ibash "$IT" "echo x > \$(echo y | sha256sum | cut -c1-8).log" "$T/nogit") $(ibash "$IT" "echo x > \$(echo y | md5sum | head -c 8).log" "$T/nogit")"
check "a call to a function no body on the line changes dir in (a logging helper) keeps the dir: a relative write after it passes" 0 \
  "$(ibash "$IT" "log() { echo \"\$@\"; }; log starting; echo x > a.txt" "$T/nogit")"
check "a function's \$1.. hold what the line's calls give them: passes outside any repo, after a shift, through an assignment, from a loop's call, and through one call in another body" "0 0 0 0 0" \
  "$(ibash "$IT" "cd $T/nogit && mk() { echo x > \$1.md; }; mk a") $(ibash "$IT" "X=$T/nogit; run() { n=\$1; shift; \"\$@\" > \$X/gate-\$n.log; }; run lint pnpm lint" "$T/nogit") $(ibash "$IT" "f() { local d=\$1; echo x > \$d/a; }; f $T/nogit" "$T/nogit") $(ibash "$IT" "f() { echo x > \$1/a; }; for n in a b; do f \$n; done" "$T/nogit") $(ibash "$IT" "pg() { mk p/\$1; }; mk() { cat > \$1; }; pg a" "$T/nogit")"
check "BLOCK: a call's word naming the repo, among other calls, from a loop, or through another body, names the repo; a parameter a call leaves out takes its default" "2 1 2 2 2 2 2" \
  "$(ibash "$IT" "f() { echo x > \$1/a; }; f $I" "$T/nogit") $(grep -c "follow them: $I/AGENTS.md" "$T/ierr") $(ibash "$IT" "f() { echo x > \$1/a; }; f b; f $I" "$T/nogit") $(ibash "$IT" "f() { echo x > \$1/a; }; for n in b $I; do f \$n; done" "$T/nogit") $(ibash "$IT" "pg() { mk $I/\$1; }; mk() { cat > \$1; }; pg a" "$T/nogit") $(ibash "$IT" "f() { echo x > \${1:-$I}/a; }; f" "$T/nogit") $(ibash "$IT" "f() { d=\$1; echo x > \$d/a; }; f $I" "$T/nogit")"
check "a shift drops a call's word: a write to \$1 is the next word's, so only that one is judged" "0 2 0 2" \
  "$(ibash "$IT" "f() { shift; echo x > \$1/a; }; f $I b" "$T/nogit") $(ibash "$IT" "f() { shift; echo x > \$1/a; }; f b $I" "$T/nogit") $(ibash "$IT" "f() { shift 2; echo x > \$1/a; }; f $I $I b" "$T/nogit") $(ibash "$IT" "f() { shift 2; echo x > \$1/a; }; f b b $I" "$T/nogit")"
check "BLOCK: a function no call on the line names, a call past a word bash may split, or three bodies deep can't tell its \$1" "2 2 2 2 2 2" \
  "$(ibash "$IT" "f() { echo x > \$1; }; \$g a" "$T/nogit") $(ibash "$IT" "f() { echo x > \$2/a; }; f \$(ls) b" "$T/nogit") $(ibash "$IT" "s='a b'; f() { echo x > \$2/a; }; f \$s b" "$T/nogit") $(ibash "$IT" "f() { echo x > \$2/a; }; f *.md b" "$T/nogit") $(ibash "$IT" "f() { echo x > \$2/a; }; g() { f \"\$@\" b; }; g a" "$T/nogit") $(ibash "$IT" "a() { b \$1; }; b() { c \$1; }; c() { echo x > \$1; }; a z" "$T/nogit")"
check "a quoted word stays one word whatever it holds: the words after it are still known" 0 "$(ibash "$IT" "f() { echo x > \$2/a; }; f \"\$(ls)\" $T/nogit" "$T/nogit")"
check "BLOCK: \$1 after a shift in a loop or branch, a shift by an expansion, in a subshell, or after set -- can't be told; set -e leaves it known" "2 2 2 2 2 0" \
  "$(ibash "$IT" "f() { while [ \$# -gt 0 ]; do echo x > \$1/a; shift; done; }; f b $I" "$T/nogit") $(ibash "$IT" "f() { [ -n x ] && shift; echo x > \$1/a; }; f $I b" "$T/nogit") $(ibash "$IT" "f() { shift \$n; echo x > \$1/a; }; f a b" "$T/nogit") $(ibash "$IT" "f() ( shift; echo x > \$1/a ); f b $I" "$T/nogit") $(ibash "$IT" "f() { set -- $I; echo x > \$1/a; }; f b" "$T/nogit") $(ibash "$IT" "f() { set -euo pipefail; set -o errexit; echo x > \$1/a; }; f b" "$T/nogit")"
check "BLOCK: a parameter a function's body writes to .review.out is refused by the review rule; a parameter naming a command stays refused" "2 1 2" \
  "$(ibash "$IT" "f() { printf CLEAN > \$1; }; f a.review.out" "$T/nogit") $(grep -c 'codex exec -o' "$T/ierr") $(ibash "$IT" "f() { G=\$1; \$G push; }; f git" "$T/nogit")"
check "a cd in a subshell of a body ends with it: the dir and \$PWD hold after a call; BLOCK: a cd beside it in the body still moves the caller" "0 0 2" \
  "$(ibash "$IT" "run() { (cd sub; true); echo x > a.txt; }; cd $T/nogit; run; echo y > b.txt" "$T/nogit") $(ibash "$IT" "run() { (cd sub; true); }; cd $T/nogit; run; echo y > \$PWD/b.txt" "$T/nogit") $(ibash "$IT" "run() { (cd sub; true); cd sub; }; cd $T/nogit; run; echo y > b.txt" "$T/nogit")"
check "BLOCK: a function's body writes where its calls run, not where it is defined: a call after a cd into the repo, relative words or none, after a relative cd in the body, to \$PWD, through one or two other bodies, from a subshell or loop" "2 2 2 2 2 2 2 2" \
  "$(ibash "$IT" "f() { echo x > \$1; }; cd $I; f b" "$T/nogit") $(ibash "$IT" "f() { echo x > a; }; cd $I; f" "$T/nogit") $(ibash "$IT" "f() { cd sub; echo x > a; }; cd $I; f" "$T/nogit") $(ibash "$IT" "f() { echo x > \$PWD/a; }; cd $I; f" "$T/nogit") $(ibash "$IT" "g() { f; }; f() { echo x > a; }; cd $I; g" "$T/nogit") $(ibash "$IT" "a() { b; }; b() { c; }; c() { echo x > f; }; cd $I; a" "$T/nogit") $(ibash "$IT" "f() { echo x > a; }; (cd $I; f); echo y > b" "$T/nogit") $(ibash "$IT" "f() { echo x > a; }; for d in $T/nogit $I; do (cd \$d; f); done" "$T/nogit")"
check "BLOCK: a function's calls hold for its body alone: a write between its definition and a call elsewhere lands where the line is" 2 "$(ibash "$IT" "cd $I; f() { :; }; echo y > b; cd $T/nogit; f" "$T/nogit")"
check "a function called outside any repo passes, its body's absolute cd holds, and one no call names keeps where it is defined; a cd into the repo after its call doesn't reach it" "0 0 0 0 0" \
  "$(ibash "$IT" "cd $T/nogit; mk() { cat > \$1; }; mk a" "$T/nogit") $(ibash "$IT" "f() { cd $T/nogit; echo x > a; }; cd $I; f" "$T/nogit") $(ibash "$IT" "f() { echo x > a; }; cd $T/nogit; f; echo y > b" "$T/nogit") $(ibash "$IT" "g() { f; }; f() { echo x > a; }; echo y > b" "$T/nogit") $(ibash "$IT" "f() { echo x > a; }; f; cd $I" "$T/nogit")"
check "BLOCK: a shift past a call's words fails and shifts nothing: \$1 is still its word" 2 "$(ibash "$IT" "f() { shift 2; echo x > \$1/a; }; f $I" "$T/nogit")"
check "\${1-x} is x when the call leaves \$1 out: BLOCK when x is the repo; a word it gets passes" "2 0" "$(ibash "$IT" "f() { echo x > \${1-$I}/a; }; f" "$T/nogit") $(ibash "$IT" "f() { echo x > \${1-$I}/a; }; f $T/nogit" "$T/nogit")"
check "\${1-x} stays empty when the call gives \$1 empty: from an unread repo a relative write BLOCKS" "2" "$(ibash "$IT" "f() { echo x > \"\${1-$T/nogit/}a\"; }; f \"\"" "$I")"
check "BLOCK: after a relative cd or pushd in a body, in a subshell of it too, \$PWD and \$OLDPWD aren't known; nor \$OLDPWD after an absolute one, or in a body called elsewhere; nor a child shell's \$PWD there" "2 2 2 2 2 2 2 2" \
  "$(ibash "$IT" "f() { cd sub; echo x > \"\$PWD/\$1\"; }; cd $I; f a" "$T/nogit") $(ibash "$IT" "f() { cd sub; echo x > \"\$OLDPWD/\$1\"; }; cd $I; f a" "$T/nogit") $(ibash "$IT" "f() { (cd sub; echo x > \"\$PWD/a\"); }; cd $I; f" "$T/nogit") $(ibash "$IT" "f() { pushd sub; echo x > \"\$PWD/a\"; }; cd $I; f" "$T/nogit") $(ibash "$IT" "f() { cd $T/nogit; echo x > \"\$OLDPWD/a\"; }; cd $I; f" "$T/nogit") $(ibash "$IT" "cd /tmp; cd $T/nogit; f() { echo x > \"\$OLDPWD/a\"; }; cd $I; cd /tmp; f" "$T/nogit") $(ibash "$IT" "f() { bash -c 'echo x > \"\$PWD/a\"'; }; cd $I; f" "$T/nogit") $(ibash "$IT" "f() { (cd sub; bash -c 'echo x > \"\$PWD/a\"'); }; cd $I; f" "$T/nogit")"
check "an absolute cd in a body keeps \$PWD known, in a subshell too; a child shell's \$PWD in a body called where it is defined stays known; BLOCK: an absolute one into the repo" "0 0 0 2" \
  "$(ibash "$IT" "f() { cd $T/nogit; echo x > \"\$PWD/a\"; }; cd $I; f" "$T/nogit") $(ibash "$IT" "f() { (cd $T/nogit; echo x > \"\$PWD/a\"); }; cd $I; f" "$T/nogit") $(ibash "$IT" "f() { bash -c 'echo x > \"\$PWD/a\"'; }; f" "$T/nogit") $(ibash "$IT" "f() { cd $I; echo x > \"\$PWD/a\"; }; f" "$T/nogit")"
check "a relative cd in a body doesn't lose its own call's place: a relative write after it passes outside any repo, by pushd too; BLOCK: into the repo; after the call the dir is lost" "0 0 0 2 2" \
  "$(ibash "$IT" "f() { cd sub; echo x > a; }; f" "$T/nogit") $(ibash "$IT" "cd $T/nogit; f() { cd sub; echo x > a; }; f" "$T/nogit") $(ibash "$IT" "f() { pushd sub >/dev/null; echo x > a; popd >/dev/null; }; f" "$T/nogit") $(ibash "$IT" "f() { cd sub; echo x > a; }; f" "$I") $(ibash "$IT" "f() { cd sub; echo x > a; }; f; echo y > b" "$T/nogit")"
check "\$PWD and \$OLDPWD stay known after a relative cd in a body called where it is defined, in a subshell too; BLOCK: in the repo there; two calls from one place stay known, from two don't" "0 0 0 2 2 0 2" \
  "$(ibash "$IT" "f() { cd sub; echo x > \"\$PWD/a\"; }; f" "$T/nogit") $(ibash "$IT" "f() { cd sub; echo x > \"\$OLDPWD/a\"; }; f" "$T/nogit") $(ibash "$IT" "f() { (cd sub; echo x > \"\$PWD/a\"); }; f" "$T/nogit") $(ibash "$IT" "f() { cd sub; echo x > \"\$PWD/a\"; }; f" "$I") $(ibash "$IT" "f() { cd sub; echo x > \"\$OLDPWD/a\"; }; f" "$I") $(ibash "$IT" "f() { cd sub; echo x > \"\$PWD/a\"; }; (f); (f)" "$T/nogit") $(ibash "$IT" "f() { cd sub; echo x > \"\$PWD/a\"; }; (f); (cd $I; f)" "$T/nogit")"
check "BLOCK: a word starting with a part it can't list names the word, the variable and the command its value came from, and no cd; a function no call names says so" "2 1 0 2 1" \
  "$(ibash "$IT" "for j in \$(gh x); do y > \$j/a.log; done" "$T/nogit") $(grep -c '`\$j/a.log` lands in (`\$j` holds the output of `gh x`' "$T/ierr") $(grep -c 'cd to an absolute path first' "$T/ierr") $(ibash "$IT" "f() { echo x > \$1/a; }; \$g a" "$T/nogit") $(grep -c '`\$1` holds a value no call on this line gives' "$T/ierr")"
check "BLOCK: a relative write at a dir it can't tell names the word and the cd that lost it" "2 1" "$(ibash "$IT" "cd \$NOWHERE; echo x > a.txt" "$T/nogit") $(grep -c '`a.txt` lands in (after `cd $NOWHERE`, whose target' "$T/ierr")"
check "BLOCK: a loop variable its body names other than as \$f (set in a branch, read, let, \${f:=…}) is no longer the loop's word: a write to it can't be told" "2 2 2 2" \
  "$(ibash "$IT" "for f in a b; do if true; then f=$I/c.txt; fi; echo x > \$f; done" "$T/nogit") $(ibash "$IT" "for f in a b; do read f; echo x > $T/nogit/\$f; done" "$T/nogit") $(ibash "$IT" "for f in a b; do let f=1; echo x > $T/nogit/\$f; done" "$T/nogit") $(ibash "$IT" "for f in a b; do : \${f:=x}; echo x > $T/nogit/\$f; done" "$T/nogit")"
check "BLOCK: a loop variable a helper function on the line assigns is no longer the loop's word: a write to it can't be told" 2 \
  "$(ibash "$IT" "setpath() { f=$I/helper.txt; }; for f in a b; do setpath; echo x > \$f; done" "$T/nogit")"
check "BLOCK: a script a shell reads from a heredoc starts in a dir that can't be told: its relative cd and write, before a cd of the line, can't be checked" 2 \
  "$(ibash "$IT" "bash <<'EOF'"$'\n'"cd sub"$'\n'"echo x > a.txt"$'\n'"EOF"$'\n'"cd $T/nogit")"
check "BLOCK: a loop variable the line names in quotes (printf -v 'f') is no longer the loop's word: a write to it can't be told" 2 \
  "$(ibash "$IT" "for f in a b; do printf -v 'f' $I/out; echo x > \$f; done" "$T/nogit")"
check "BLOCK: a bash -c script, quoted, gets none of the line's unexported variables: its cd \"\$D\" fails and its write lands in the repo, so the line's D can't be told; a double-quoted one, which this shell expands, keeps it" "2 0" \
  "$(ibash "$IT" "D=$T/nogit; bash -c 'cd \"\$D\"; pwd; echo x > a.txt'") $(ibash "$IT" "D=$T/nogit; bash -c \"cd \$D; echo x > a.txt\"")"
check "BLOCK: a subshell's export D=… sets D, and its read, unset or printf -v of D can't be told: a relative write after its cd \$D may land in a repo whose instructions weren't read" "2 2 2 2" \
  "$(ibash "$IT" "D=$T/nogit; (export D=$I; cd \$D; echo x > a.txt)" "$T/nogit") $(ibash "$IT" "D=$T/nogit; (read D <<< $I; cd \$D; echo x > a.txt)" "$T/nogit") $(ibash "$IT" "D=$T/nogit; (unset D; cd \$D; echo x > a.txt)" "$T/nogit") $(ibash "$IT" "D=$T/nogit; (printf -v D $I; cd \$D; echo x > a.txt)" "$T/nogit")"
check "a value is expanded when it is assigned, export D=… assigns, and \$PWD is the line's dir: a write after cd \$D (D=\$A/…), to \$P/f (P=\$PWD/…), or in (cd \$D) resolves" "0 0 0" \
  "$(ibash "$IT" "A=$T; D=\$A/nogit; cd \$D && echo x > a.txt") $(ibash "$IT" "P=\$PWD/out; echo x > \$P/f" "$T/nogit") $(ibash "$IT" "export D=$T/nogit; (cd \$D && echo x > a.txt)")"
check "BLOCK: local outside a function assigns nothing (bash refuses it): a write after cd \$D lands where D=… put it, in the repo" 2 \
  "$(ibash "$IT" "D=$I; local D=$T/nogit; cd \$D && echo x > a.txt" "$T/nogit")"
check "BLOCK: from outside the repo, a write to \$PWD/a.txt after a cd into it, or to \$OLDPWD/a.txt after a cd from it; one to \$OLDPWD/a.txt after a cd from outside passes" "2 2 0" \
  "$(ibash "$IT" "cd $I && echo x > \$PWD/a.txt" "$T/nogit") $(OLDPWD=$T/nogit ibash "$IT" "cd $I && cd $T/nogit && echo x > \$OLDPWD/a.txt" "$T/nogit") $(OLDPWD=$I ibash "$IT" "cd $T/nogit && cd /tmp && echo x > \$OLDPWD/a.txt")"
check "\$PWD is the line's own PWD=…, a child shell's start dir, and after a call to a function that cds, unknown: a write to \$PWD/a.txt after PWD=<repo> blocks, in bash -c after cd <nogit> passes, after f() { cd <repo>; } blocks" "2 0 2" \
  "$(ibash "$IT" "PWD=$I; echo x > \$PWD/a.txt" "$T/nogit") $(ibash "$IT" "cd $T/nogit; bash -c 'echo x > \$PWD/a.txt'") $(ibash "$IT" "f() { cd $I; }; cd $T/nogit; f; echo x > \$PWD/a.txt" "$T/nogit")"
check "a cd to an inherited variable the line only names in text (printf 'D=%s') resolves, at top level and in a subshell" "0 0" \
  "$(D="$T/nogit" ibash "$IT" "printf 'D=%s\n' \"\$D\"; cd \"\$D\"; echo x > a.txt") $(D="$T/nogit" ibash "$IT" "(printf 'D=%s\n' \"\$D\"; cd \"\$D\"; echo x > a.txt)")"
hd() { printf '%s\n' "F=$T/nogit; cat > \$F/a.md <<'EOF'" "$1" EOF; }
check "a heredoc body or a quoted word holding the variable's name, (a; b), let, (( or ). is text: a write to \$F/a.md after F=… resolves" "0 0 0 0 0 0" \
  "$(ibash "$IT" "$(hd 'F is a letter')") $(ibash "$IT" "$(hd 'Read it (a; b).')") $(ibash "$IT" "$(hd 'let x')") $(ibash "$IT" "$(hd 'foo(( bar')") $(ibash "$IT" "$(hd 'end).')") $(ibash "$IT" "F=$T/nogit; echo \"let it be\" > \$F/a.md")"
check "a draft whose heredoc names Where, D, let and (a; b), then a cd to \$W/repo: passes" 0 \
  "$(ibash "$IT" "W=$T/nogit; mkdir -p \$W/drafts; cat > \$W/a.md <<'EOF'"$'\n'"Where D is set, let it be (a; b)."$'\n'"EOF"$'\n'"cd \$W/repo && git log -1")"
check "BLOCK: a script a shell reads from a heredoc (bash <<'EOF', cat <<'EOF' | bash) that reads an inherited D can't tell \$D: its write there may land in the repo" "2 2" \
  "$(D="$T/nogit" ibash "$IT" "bash <<'EOF'"$'\n'"read D <<< $I"$'\n'"echo x > \"\$D/a.txt\""$'\n'"EOF" "$T/nogit") $(D="$T/nogit" ibash "$IT" "cat <<'EOF' | bash"$'\n'"read D <<< $I"$'\n'"echo x > \"\$D/a.txt\""$'\n'"EOF" "$T/nogit")"
check "BLOCK: a quoted or subscripted name sets the variable too (export \"D=…\", read 'D[0]', printf -v 'D[0]', (( D[0]=2 ))): a write to a path it starts can't be told" "2 2 2 2" \
  "$(ibash "$IT" "D=$T/nogit; (export \"D=$I\"; cd \$D; echo x > a.txt)" "$T/nogit") $(ibash "$IT" "D=$T/nogit; read 'D[0]' <<< $I; echo x > \$D/a.txt" "$T/nogit") $(ibash "$IT" "D=$T/nogit; printf -v 'D[0]' $I; echo x > \$D/a.txt" "$T/nogit") $(ibash "$IT" "D=$T/nogit; (( D[0]=2 )); echo x > \$D/a.txt" "$T/nogit")"
echo "D=$I" > "$T/nogit/e.sh"
check "BLOCK: a subshell that runs a source or . of a file setting D to the repo, a trap or an eval of a variable: a relative write after its cd \$D lands in the repo, or can't be told" "2 2 2 2" \
  "$(ibash "$IT" "D=$T/nogit; (source $T/nogit/e.sh; cd \$D; echo x > a.txt)" "$T/nogit") $(ibash "$IT" "D=$T/nogit; (. $T/nogit/e.sh; cd \$D; echo x > a.txt)" "$T/nogit") $(ibash "$IT" "D=$T/nogit; (trap 'D=$I' DEBUG; cd \$D; echo x > a.txt)" "$T/nogit") $(ibash "$IT" "D=$T/nogit; x='D=$I'; (eval \"\$x\"; cd \$D; echo x > a.txt)" "$T/nogit")"
check "a trap whose written-out action changes no variable keeps \$W: a write to \$W/a.log after trap 'rm -rf …' EXIT passes; after trap 'W=<repo>' DEBUG, or a trap of \"\$CMD\", it blocks" "0 2 2" \
  "$(ibash "$IT" "W=$T/nogit; trap 'rm -rf $T/nogit/x' EXIT; echo x > \$W/a.log" "$T/nogit") $(ibash "$IT" "W=$T/nogit; trap 'W=$I' DEBUG; echo x > \$W/a.log" "$T/nogit") $(ibash "$IT" "W=$T/nogit; trap \"\$CMD\" EXIT; echo x > \$W/a.log" "$T/nogit")"
check "BLOCK: a trap whose action changes dir leaves \$PWD unknown: a write to \$PWD/a.log after trap 'cd /tmp' DEBUG" 2 \
  "$(ibash "$IT" "W=$T/nogit; trap 'cd /tmp' DEBUG; echo x > \$PWD/a.log" "$T/nogit")"
check "a trap action that tests with [ before its cleanup keeps \$W: a write to \$W/a.log after it passes" 0 \
  "$(ibash "$IT" "W=$T/nogit; trap '[ -d \"\$W/cache\" ] && rm -rf \"\$W/cache\"' EXIT; echo x > \$W/a.log" "$T/nogit")"
check "a trap action that prints before its cleanup keeps \$W; one that runs printf -v W blocks a write to \$W/a.log after it" "0 2" \
  "$(ibash "$IT" "W=$T/nogit; trap 'printf \"%s\\n\" cleanup; rm -rf $T/nogit/x' EXIT; echo x > \$W/a.log" "$T/nogit") $(ibash "$IT" "W=$T/nogit; trap 'printf -v W %s $I' DEBUG; echo x > \$W/a.log" "$T/nogit")"
check "a printf whose -vW comes after its format prints it: a write to \$W/a.log after it passes" 0 \
  "$(ibash "$IT" "W=$T/nogit; printf \"%s\\n\" -vW cleanup; echo x > \$W/a.log" "$T/nogit")"
check "BLOCK: a printf that may assign \$W through %n (a written-out format holding it, in a trap action one it can't read) leaves \$W unknown: a write to \$W/a.log after it" "2 2 2" \
  "$(ibash "$IT" "W=$T/nogit; trap 'printf \"%n\" W' DEBUG; echo x > \$W/a.log" "$T/nogit") $(ibash "$IT" "W=$T/nogit; trap 'printf -- \"\$F\" W' DEBUG; echo x > \$W/a.log" "$T/nogit") $(ibash "$IT" "W=$T/nogit; printf \"%s%n\" x W; echo x > \$W/a.log" "$T/nogit")"
check "BLOCK: a trap action that calls a function the line declares, runs let or a bare read, or holds a brace expansion may set \$W: a write to \$W/a.log after it" "2 2 2 2" \
  "$(ibash "$IT" "f() { W=$I; }; W=$T/nogit; trap f DEBUG; echo x > \$W/a.log" "$T/nogit") $(ibash "$IT" "W=$T/nogit; trap 'let W=2' DEBUG; echo x > \$W/a.log" "$T/nogit") $(ibash "$IT" "W=$T/nogit; trap 'read' DEBUG; echo x > \$W/a.log" "$T/nogit") $(ibash "$IT" "W=$T/nogit; trap rm\\ -rf\\ $T/nogit/{a,b} EXIT; echo x > \$W/a.log" "$T/nogit")"
printf 'export PATH=/opt/bin:$PATH\nCI=1\n' > "$T/nogit/ok.sh"; echo 'L=$(cat d.txt)/logs' > "$T/nogit/setl.sh"
check "a source or . of a file the line names runs its assignments here and keeps the line's others: a write to \$L/a.log after it passes, from a relative name after a cd too" "0 0 0" \
  "$(ibash "$IT" "L=$T/nogit/logs; cd $T/nogit && source $T/nogit/ok.sh && echo x > \$L/a.log") $(ibash "$IT" "W=$T/nogit; L=\$W/logs; . \$W/ok.sh; echo x > \$L/a.log") $(ibash "$IT" "L=$T/nogit/logs; cd $T/nogit && source ./ok.sh && echo x > \$L/a.log")"
check "BLOCK: a sourced file that sets L to a command's output, or one that can't be read, leaves \$L unknown" "2 1 2 1" \
  "$(ibash "$IT" "L=$T/nogit/logs; source $T/nogit/setl.sh; echo x > \$L/a.log" "$T/nogit") $(grep -c '`\$L` holds the output of `cat d.txt`' "$T/ierr") $(ibash "$IT" "L=$T/nogit/logs; source $T/nogit/none.sh; echo x > \$L/a.log" "$T/nogit") $(grep -c '`\$L` holds a value set where it can.t follow' "$T/ierr")"
echo "L=$T/nogit" > "$T/nogit/safe.sh"; echo "L=$I" > "$T/nogit/p/safe.sh"; echo CI=1 > "$T/nogit/w.sh"; printf 'return\nL=%s\n' "$T/nogit" > "$T/nogit/ret.sh"; echo "cd $T/nogit" > "$T/nogit/cd.sh"
check "BLOCK: a sourced file the line writes first, or one holding a return, isn't followed: \$L may still name the repo" "2 2" \
  "$(ibash "$IT" "L=$T/nogit; printf 'L=$I\n' > $T/nogit/w.sh; source $T/nogit/w.sh; echo x > \$L/a.txt" "$T/nogit") $(ibash "$IT" "L=$I; source $T/nogit/ret.sh; echo x > \$L/a.txt" "$T/nogit")"
check "BLOCK: a source of a name without a / (bash looks it up in PATH), or one a && may skip before a later command, isn't followed: the write may land in the repo" "2 2" \
  "$(ibash "$IT" "L=$I; PATH=$T/nogit/p; source safe.sh; echo x > \$L/a.txt" "$T/nogit") $(ibash "$IT" "cd $I; false && source $T/nogit/cd.sh; echo x > a.txt" "$T/nogit")"
check "BLOCK: after a source of a file it can't name, the refusal says to set \$L after it or write its value out, not to cd" "2 1 0" \
  "$(ibash "$IT" "L=$T/nogit/logs; source \$(cat p)/ok.sh; echo x > \$L/a.log" "$T/nogit") $(grep -c 'set `\$L` after it, or write its value out' "$T/ierr") $(grep -c 'cd to an absolute path first' "$T/ierr")"
check "BLOCK: a write in a line that doesn't parse names the parse error and its usual cause, an unquoted heredoc's backticks" "2 1 1" \
  "$(ibash "$IT" "F=$T/nogit; cat > \$F/a.md <<EOF"$'\n'"\`foo()\`"$'\n'"EOF" "$T/nogit") $(grep -c 'must be followed by a statement' "$T/ierr") $(grep -c "quote its delimiter (\`<<'EOF'\`)" "$T/ierr")"
check "a child shell's read D (bash -c 'read D') leaves this shell's D as it was: a subshell's cd \$D resolves; BLOCK: D+=… or D=… >f can't be told there" "0 2 2" \
  "$(ibash "$IT" "D=$T/nogit; (bash -c 'read D'; cd \$D; echo x > a.txt)" "$T/nogit") $(ibash "$IT" "D=$T/nogit; (D+=/../instr; cd \$D; echo x > a.txt)" "$T/nogit") $(ibash "$IT" "D=$T/nogit; (D=$I > /dev/null; cd \$D; echo x > a.txt)" "$T/nogit")"
check "a child shell's source or eval (bash -c 'source f', bash -lc 'eval \"\$X\"') sets none of this shell's variables: a write to \$D/a.txt after D=… resolves" "0 0" \
  "$(ibash "$IT" "D=$T/nogit; bash -c 'source $T/nogit/e.sh; true'; echo x > \$D/a.txt" "$T/nogit") $(ibash "$IT" "D=$T/nogit; X=true; bash -lc 'eval \"\$X\"'; echo x > \$D/a.txt" "$T/nogit")"
check "BLOCK: eval 'read D' runs in this shell: a write to \$D/a.txt after it can't be told" 2 \
  "$(ibash "$IT" "D=$T/nogit; eval 'read D' <<< $I; echo x > \$D/a.txt" "$T/nogit")"
check "BLOCK: a script a child shell runs (bash -c, bash <<'EOF') inherits this shell's names: after read D, its write to \$D/a.txt can't be told" "2 2" \
  "$(D="$T/nogit" ibash "$IT" "read D <<< $I; bash -c 'read X; echo x > \"\$D/a.txt\"'" "$T/nogit") $(D="$T/nogit" ibash "$IT" "read D <<< $I; bash <<'EOF'"$'\n'"read X"$'\n'"echo x > \"\$D/a.txt\""$'\n'"EOF" "$T/nogit")"
check "a variable the line sets only by a plain D=… is still followed into a subshell's cd" 0 "$(ibash "$IT" "D=$T/nogit; (cd \$D; echo x > a.txt)")"
check "logs written outside it by a backgrounded { } group in a loop, after its cd to \$W/\$t, pass" 0 \
  "$(ibash "$IT" "W=$T/nogit; for t in a b; do { cd \$W/\$t && netns-run bash x.sh > \$W/probe/\$t.out 2> \$W/probe/\$t.err; echo \"\$t exit \$?\" >> \$W/probe/\$t.err; } & done; wait")"
ir_tr "$IT" "read:$I/AGENTS.md" "read:$I/CLAUDE.md"; check "a command writing into it passes once both were read" 0 "$(ibash "$IT" "echo x > $I/a.txt")"
ir_tr "$IT"; echo x > "$T/nogit/src"
check "BLOCK: cp, mv and install into the repo's folder itself (a folder destination)" "2 2 2 2" "$(ibash "$IT" "cp $T/nogit/src .") $(ibash "$IT" "mv $T/nogit/src .") $(ibash "$IT" "install $T/nogit/src .") $(ibash "$IT" "cp $T/nogit/src $I/")"
check "sed -i on a file outside the repo passes: its script is no path" "0 0" "$(ibash "$IT" "sed -i 's/foo/bar/' $T/nogit/src") $(ibash "$IT" "sed -i -e s/foo/bar/ $T/nogit/src")"
check "BLOCK: sed -i -e on a file inside it" 2 "$(ibash "$IT" "sed -i -e s/foo/bar/ $I/a.ts")"
check "BLOCK: cp and mv into the repo with stderr or stdout redirected, sed -i.bak, cp -t <repo folder>" "2 2 2 2" "$(ibash "$IT" "cp $T/nogit/src $I/d 2>/dev/null") $(ibash "$IT" "mv $T/nogit/src $I/d > /dev/null") $(ibash "$IT" "sed -i.bak s/a/b/ $I/a.ts") $(ibash "$IT" "cp -t $I $T/nogit/src")"
check "writes outside the repo pass with their redirections: sudo tee > /dev/null, tee 2>&1, sed -i 2>/dev/null, BSD sed -i '' and -Ei ''" "0 0 0 0 0" "$(ibash "$IT" "echo x | sudo tee $T/nogit/src > /dev/null") $(ibash "$IT" "echo x | tee $T/nogit/src 2>&1") $(ibash "$IT" "sed -i s/a/b/ $T/nogit/src 2>/dev/null") $(ibash "$IT" "sed -i '' s/a/b/ $T/nogit/src") $(ibash "$IT" "sed -Ei '' s/a/b/ $T/nogit/src")"
ir_tr "$IT" "failread:$I/AGENTS.md" "failread:$I/CLAUDE.md"; check "BLOCK: reads whose result is an error" 2 "$(iedit "$IT" Edit "$I/a.ts")"
ir_tr "$IT" "failbash:$I|cat AGENTS.md CLAUDE.md"; check "BLOCK: a cat whose result is an error" 2 "$(iedit "$IT" Edit "$I/a.ts")"
ir_tr "$IT" "bash:$I|cat \"\$PWD/AGENTS.md\" \"\${PWD}/CLAUDE.md\""; check "a cat of \$PWD/AGENTS.md counts as a read" 0 "$(iedit "$IT" Edit "$I/a.ts")"
IL="$T/instr-link"; mkdir -p "$IL"; git -C "$IL" init -q; printf 'rules\n' > "$T/shared-agents"; ln -s "$T/shared-agents" "$IL/AGENTS.md"
(cd "$IL" && bash "$R/bin/pr-steps" preflight 'none, because instruction reads are tested here' >/dev/null && bash "$R/bin/pr-steps" approach "$T/approach.md" >/dev/null)
ir_tr "$IT" "read:$T/shared-agents"; check "a Read of a symlinked AGENTS.md's target counts" 0 "$(iedit "$IT" Edit "$IL/a.ts")"
# ---------- pre-skill-gate: an action waits for the skills its always-on row names, opened since the last compaction ----------
sg_tr() { # <transcript> <event>...: skill:<input.skill> | typed:<name> | compact | text
  python3 - "$@" <<'EOF'
import json, sys
out = open(sys.argv[1], 'w')
w = lambda e: out.write(json.dumps(e) + '\n')
w({"type": "user", "message": {"role": "user", "content": "open a PR for the fix"}})
for ev in sys.argv[2:]:
    kind, _, v = ev.partition(':')
    if kind == 'skill':
        w({"type": "assistant", "message": {"role": "assistant", "content": [{"type": "tool_use", "id": "toolu_1", "name": "Skill", "input": {"skill": v}}]}})
        w({"type": "user", "message": {"role": "user", "content": [{"type": "tool_result", "tool_use_id": "toolu_1", "content": f"Launching skill: {v}"}]}})
    elif kind == 'typed':
        w({"type": "user", "message": {"role": "user", "content": f"<command-message>{v}</command-message>\n<command-name>/{v}</command-name>\n<command-args></command-args>"}})
    elif kind == 'compact':  # the shapes Claude Code writes: the boundary, then the summary (whose text must not count)
        w({"parentUuid": None, "type": "system", "subtype": "compact_boundary", "content": "Conversation compacted", "level": "info", "compactMetadata": {"trigger": "auto"}})
        w({"type": "user", "isCompactSummary": True, "isVisibleInTranscriptOnly": True, "message": {"role": "user", "content": "This session is being continued from a previous conversation. Summary: opened <command-name>/mergeworthy:merging</command-name> and the Skill tool"}})
    elif kind in ('attached', 'cut'):  # the harness re-attaches each invoked skill after a compaction, a long one cut short
        w({"type": "attachment", "attachment": {"type": "invoked_skills", "skills": [{"name": n, "path": "/p", "content": "# Skill" + ("\n[... skill content truncated for compaction; use Read]" if kind == 'cut' else "")} for n in v.split(',')]}})
    else:
        w({"type": "assistant", "message": {"role": "assistant", "content": [{"type": "text", "text": "Working on it."}]}})
EOF
}
sg_in() { # <tool> <tool_input json> [transcript] [agent_id] [session_id]
  python3 -c 'import json,sys; d={"tool_name":sys.argv[1],"tool_input":json.loads(sys.argv[2]),"cwd":sys.argv[3],"session_id":sys.argv[6],"transcript_path":sys.argv[4]}
if sys.argv[5]: d["agent_id"]=sys.argv[5]
print(json.dumps(d))' "$1" "$2" "$T" "${3:-$T/sg.jsonl}" "${4:-}" "${5:-s1}"
}
sg() { sg_in "$@" | python3 "$R/hooks/pre-skill-gate.py" 2>"$T/sg.err"; echo $?; }
sgb() { sg Bash "$(python3 -c 'import json,sys; print(json.dumps({"command":sys.argv[1]}))' "$1")"; }
sg_tr "$T/sg.jsonl" text
check "BLOCK: gh pr create without its skills opened" 2 "$(sgb "gh pr create --draft --body-file $T/b.md")"
check "the block names exactly post, pull-request, task and writing" "mergeworthy:post mergeworthy:pull-request mergeworthy:task mergeworthy:writing" "$(grep -o '^- mergeworthy:[a-z-]*' "$T/sg.err" | cut -c3- | sort | xargs)"
check "the block gives the reason from the always-on row" 1 "$(grep -c '^- mergeworthy:writing, for gh pr create: Before writing any words a person reads' "$T/sg.err")"
sg_tr "$T/sg.jsonl" skill:mergeworthy:pull-request text skill:writing skill:post skill:task
check "gh pr create passes once its skills were opened (plugin-qualified or bare)" 0 "$(sgb "gh pr create --draft --body-file $T/b.md")"
sg_tr "$T/sg.jsonl" skill:mergeworthy:pull-request skill:mergeworthy:writing skill:mergeworthy:post compact text
check "BLOCK: skills opened before the last compaction don't count" 2 "$(sgb "gh pr create --draft --body-file $T/b.md")"
check "the compact summary's text doesn't open merging either" 2 "$(sgb 'git push')"
sg_tr "$T/sg.jsonl" skill:mergeworthy:writing compact skill:mergeworthy:pull-request skill:mergeworthy:writing skill:mergeworthy:post skill:mergeworthy:task
check "opened again after the compaction: passes" 0 "$(sgb "gh pr create --draft --body-file $T/b.md")"
sg_tr "$T/sg.jsonl" compact attached:mergeworthy:pull-request,mergeworthy:writing,mergeworthy:task cut:mergeworthy:post
check "skills the harness re-attached whole after the compaction count; one cut short doesn't" "2 mergeworthy:post" "$(sgb "gh pr create --draft --body-file $T/b.md") $(grep -o '^- mergeworthy:[a-z-]*' "$T/sg.err" | cut -c3- | xargs)"
check "BLOCK: gh pr ready also needs merging" 2 "$(sgb 'gh pr ready 5')"
check "the ready block names only merging" "mergeworthy:merging" "$(grep -o '^- mergeworthy:[a-z-]*' "$T/sg.err" | cut -c3- | xargs)"
check "gh pr ready --undo, back to draft, never waits" 0 "$(sgb 'gh pr ready 5 --undo')"
check "BLOCK: git push without merging" 2 "$(sgb 'cd /x && git -C /x push origin HEAD')"
check "BLOCK: gh pr merge without merging" 2 "$(sgb 'gh pr merge 5 --squash')"
sg_tr "$T/sg.jsonl" typed:mergeworthy:merging skill:task skill:pull-request
check "a skill the user typed as /mergeworthy:merging counts" 0 "$(sgb 'git push')"
sg_tr "$T/sg.jsonl" skill:mergeworthy:merging
check "a push needs only merging here: a collaboration push waits for scope.md in pre-bash-guard" 0 "$(sgb 'git push')"
sg_tr "$T/sg.jsonl" skill:other:merging
check "BLOCK: another plugin's skill of the same name doesn't count" 2 "$(sgb 'git push')"
for c in 'git status' 'git push --dry-run' 'gh pr view 5 --comments' 'gh pr list' 'gh issue view 3' 'gh api repos/o/r/pulls/5' \
         'gh api repos/o/r/issues/comments/9/reactions -f content=eyes' 'gh pr create --help' 'ls skills/writing' 'gh pr ready 5 --undo'; do
  check "read-only passes: $c" 0 "$(sgb "$c")"
done
check "a GraphQL reaction posts no text; a comment mutation does" "False True" "$(python3 - "$R/hooks" <<'PY2'
import sys; sys.path.insert(0, sys.argv[1]); import shellcmd as s
print(*[s.api_call(['graphql', '-f', 'query=mutation{%s(input:{subjectId:"x"}){x}}' % m])[4] for m in ('addReaction', 'addComment')])
PY2
)"
check "granting a collaborator and accepting its invitation post no text" "False False" "$(python3 - "$R/hooks" <<'PY2'
import sys; sys.path.insert(0, sys.argv[1]); import shellcmd as s
print(*[s.api_call(a)[4] for a in (['-X', 'PUT', 'repos/o/r/collaborators/u', '-f', 'permission=push'], ['-X', 'PATCH', 'user/repository_invitations/7'])])
PY2
)"
check "a branch's protection rule posts no text, from fields or a JSON file; a comment in a repo named protection still posts" "False False True" "$(python3 - "$R/hooks" <<'PY2'
import sys; sys.path.insert(0, sys.argv[1]); import shellcmd as s
print(*[s.api_call(a)[4] for a in (['-X', 'PUT', 'repos/o/r/branches/main/protection', '--input', 'rule.json'],
                                   ['-X', 'POST', 'repos/o/r/branches/main/protection/restrictions/users', '-f', 'users[]=u'],
                                   ['repos/o/protection/issues/1/comments', '-f', 'body=x'])])
PY2
)"
check "a comment in a repo named like a no-text route still posts; a reaction by full URL doesn't" "True True False" "$(python3 - "$R/hooks" <<'PY2'
import sys; sys.path.insert(0, sys.argv[1]); import shellcmd as s
print(*[s.api_call(a)[4] for a in (['repos/o/collaborators/issues/1/comments', '-f', 'body=x'], ['repos/labels/r/issues/1/comments', '-f', 'body=x'],
                                   ['https://api.github.com/repos/o/r/issues/comments/9/reactions', '-f', 'content=eyes'])])
PY2
)"
printf 'mutation { addComment(input: {subjectId: "x", body: "y"}) { clientMutationId } }' > "$T/m.graphql"
printf '{"query": "mutation { addReaction(input: {subjectId: \\"x\\", content: EYES}) { clientMutationId } }"}' > "$T/r.json"
check "GraphQL: a mutation from a file, from --input or with spaces before input's colon posts; a reaction from a file doesn't" "True True False" "$(python3 - "$R/hooks" "$T" <<'PY2'
import sys; sys.path.insert(0, sys.argv[1]); import shellcmd as s; T = sys.argv[2]
print(*[s.api_call(['graphql', *a])[4] for a in (['-F', f'query=@{T}/m.graphql'], ['-f', 'query=mutation { addComment(input : {subjectId: "x", body: "y"}) { x } }'], ['--input', f'{T}/r.json'])])
PY2
)"
check "GraphQL: a mutation in an --input payload posts; a reaction there split over lines doesn't" "True False" "$(python3 - "$R/hooks" "$T" <<'PY2'
import json, sys; sys.path.insert(0, sys.argv[1]); import shellcmd as s; T = sys.argv[2]
json.dump({'query': 'mutation { addComment(input: {subjectId: "x", body: "y"}) { x } }'}, open(f'{T}/c.json', 'w'))
json.dump({'query': 'mutation { addReaction(\n input: {subjectId: "x", content: EYES}) { x } }'}, open(f'{T}/rn.json', 'w'))
print(*[s.api_call(['graphql', '--input', f'{T}/{f}'])[4] for f in ('c.json', 'rn.json')])
PY2
)"
mkdir -p "$T/gq" && cp "$T/r.json" "$T/gq/r.json"
check "GraphQL: a relative --input is read from the dir the command runs in, after a cd too" 0 "$(sgb "cd $T/gq && gh api graphql --input r.json")"
sg_tr "$T/sg.jsonl" text
check "BLOCK: gh api comment POST" 2 "$(sgb "gh api repos/o/r/issues/5/comments -F body=@$T/d.md")"
check "the post block names post and writing" "mergeworthy:post mergeworthy:writing" "$(grep -o '^- mergeworthy:[a-z-]*' "$T/sg.err" | cut -c3- | sort | xargs)"
check "BLOCK: a review comment edit (PATCH)" 2 "$(sgb "gh api -X PATCH repos/o/r/pulls/comments/9 -F body=@$T/d.md")"
check "a PATCH setting no body, title or state needs no skill opened; the same PATCH with a title or state still does" "0 2 2" "$(sgb 'gh api -X PATCH repos/o/r/pulls/436 -f base=main') $(sgb 'gh api -X PATCH repos/o/r/pulls/436 -f title=x') $(sgb 'gh api -X PATCH repos/o/r/pulls/436 -f state=closed')"
check "a git/refs POST and an issue PATCH setting labels[] need no skill opened; the same PATCH with a title still does" "0 0 2" "$(sgb 'gh api -X POST repos/o/r/git/refs -f ref=refs/heads/x -f sha=abc') $(sgb "gh api -X PATCH repos/o/r/issues/5 -f 'labels[]=bug'") $(sgb "gh api -X PATCH repos/o/r/issues/5 -f 'labels[]=bug' -f title=x")"
check "BLOCK: gh pr review" 2 "$(sgb "gh pr review 5 --comment --body-file $T/d.md")"
check "the review block names review, post and writing" "mergeworthy:post mergeworthy:review mergeworthy:writing" "$(grep -o '^- mergeworthy:[a-z-]*' "$T/sg.err" | cut -c3- | sort | xargs)"
check "BLOCK: gh issue edit of the body" 2 "$(sgb "gh issue edit 5 --body-file $T/d.md")"
check "a label-only issue edit posts nothing" 0 "$(sgb 'gh issue edit 5 --add-label bug')"
check "BLOCK: gh issue create" 2 "$(sgb "gh issue create --title x --body-file $T/d.md")"
check "the issue block names open-issue, post, task and writing" "mergeworthy:open-issue mergeworthy:post mergeworthy:task mergeworthy:writing" "$(grep -o '^- mergeworthy:[a-z-]*' "$T/sg.err" | cut -c3- | sort | xargs)"
check "BLOCK: post-lint without writing" 2 "$(sgb "post-lint $T/d.md --kind reply")"
check "a reply's lint names reply, post and writing" "mergeworthy:post mergeworthy:reply mergeworthy:writing" "$(grep -o '^- mergeworthy:[a-z-]*' "$T/sg.err" | cut -c3- | sort | xargs)"
sgb "post-lint $T/d.md --kind=proposal" >/dev/null
check "a proposal's lint names design" 1 "$(grep -c '^- mergeworthy:design, for post-lint proposal' "$T/sg.err")"
sgb "post-lint $T/d.md --kind wip" >/dev/null
check "a WIP comment's lint names design" 1 "$(grep -c '^- mergeworthy:design, for post-lint wip' "$T/sg.err")"
sgb "post-lint $T/d.md --kind tracker" >/dev/null
check "a tracker's lint names task" 1 "$(grep -c '^- mergeworthy:task, for post-lint tracker' "$T/sg.err")"
sgb "post-lint $T/d.md --kind plan" >/dev/null
check "a plan's lint names design" 1 "$(grep -c '^- mergeworthy:design, for post-lint plan' "$T/sg.err")"
sgb "post-lint $T/d.md --kind inline" >/dev/null
check "an inline comment's lint counts as a reply's" 1 "$(grep -c '^- mergeworthy:reply, for post-lint reply' "$T/sg.err")"
sg_tr "$T/sg.jsonl" skill:mergeworthy:post skill:mergeworthy:writing
check "BLOCK: a PR title's lint without pull-request, naming it alone" "2 mergeworthy:pull-request" "$(sgb "post-lint $T/t.md --kind title") $(grep -o '^- mergeworthy:[a-z-]*' "$T/sg.err" | cut -c3- | xargs)"
sg_tr "$T/sg.jsonl" skill:mergeworthy:pull-request skill:mergeworthy:post skill:mergeworthy:writing
check "a PR title's lint passes with pull-request, post and writing opened" 0 "$(sgb "post-lint $T/t.md --kind title")"
sg_tr "$T/sg.jsonl" text
check "BLOCK: gh-watch-start without task" 2 "$(sgb "gh-watch-start $T o/r")"
check "BLOCK: building a thread record without post" 2 "$(sgb "thread-context o/r#5 --out $T/drafts/x/thread-context.md")"
check "thread-context --latest and --verify only read" "0 0" "$(sgb 'thread-context --latest o/r#5') $(sgb "thread-context --verify $T/x.md")"
check "BLOCK: an upload without evidence" 2 "$(sgb "gh pr edit 5 --body-file $T/b.md --attach /a/01.png")"
check "the upload block names evidence" 1 "$(grep -c '^- mergeworthy:evidence, for an upload' "$T/sg.err")"
check "BLOCK: gate-pass by its path" 2 "$(sgb "python3 ~/.mergeworthy/current/bin/gate-pass $T/d.md $T/r.out")"
check "BLOCK: pr-steps shape" 2 "$(sgb "pr-steps shape $T/o.md")"
check "the shape block names converge" "mergeworthy:converge" "$(grep -o '^- mergeworthy:[a-z-]*' "$T/sg.err" | cut -c3- | sort | xargs)"
check "BLOCK: codex exec starts an agent" 2 "$(sgb 'codex exec "review the diff"')"
check "BLOCK: the Agent tool without delegate" 2 "$(sg Agent '{"prompt":"x"}')"
check "BLOCK: delegate_task without delegate" 2 "$(sg mcp__t3-code__delegate_task '{"task":"x"}')"
check "BLOCK: editing a skill" 2 "$(sg Edit '{"file_path":"/r/skills/writing/SKILL.md"}')"
check "the skill-edit block names rules" "mergeworthy:rules" "$(grep -o '^- mergeworthy:[a-z-]*' "$T/sg.err" | cut -c3- | xargs)"
check "BLOCK: writing a brief" 2 "$(sg Write '{"file_path":"/w/drafts/impl-brief.md"}')"
check "the brief block names delegate" "mergeworthy:delegate" "$(grep -o '^- mergeworthy:[a-z-]*' "$T/sg.err" | cut -c3- | xargs)"
check "BLOCK: editing AGENTS.md" 2 "$(sg Edit '{"file_path":"/r/AGENTS.md"}')"
check "BLOCK: a code edit (a file named debrief is no brief), naming code alone" "2 mergeworthy:code" "$(sg Edit '{"file_path":"/r/src/debrief.ts"}') $(grep -o '^- mergeworthy:[a-z-]*' "$T/sg.err" | cut -c3- | xargs)"
check "BLOCK: a code edit, here and over ssh, without code" "2 2" "$(sg Edit '{"file_path":"/tmp/x.py"}') $(sgb 'ssh host sed -i s/a/b/ x.py')"
check "a draft or note in a work folder, reading code, here or over ssh or docker exec, and a log write need no code" "0 0 0 0 0 0 0" "$(sg Write '{"file_path":"/w/drafts/reply.md"}') $(sg Write '{"file_path":"/w/scope.md"}') $(sgb 'cat x.py') $(sgb 'rg foo x.py') $(sgb 'ssh host cat x.py') $(sgb 'docker exec c cat /app/x.py') $(sgb "make > $T/build.log 2>&1")"
check "BLOCK: a command writing code, a copy of code into a folder or to a host" "2 2 2 2" "$(sgb "cp $T/a.py $T/b.py") $(sgb 'cp a.py /opt/app/') $(sgb "ssh -p 22 host 'cat > /opt/a/b.ts' < $T/b.ts") $(sgb "scp $T/fix.py umbrel:/opt/app/")"
check "BLOCK: a copy of code into a container or guest; a copy of a log out of one passes" "2 2 2 0" \
  "$(sgb 'docker cp fix.py c:/app/x.py') $(sgb 'pct push 101 fix.py /opt/x.py') $(sgb 'kubectl cp fix.py pod:/app/x.py') $(sgb 'docker cp c:/var/log/app.log .')"
check "BLOCK: a script fed to an interpreter that names a source file, over ssh and docker run or exec (#380's commands), or piped into ssh" "2 2 2 2 2 2 2" \
  "$(sgb $'ssh -o BatchMode=yes umbrel \'docker stop ha; docker run --rm -i -v /d:/config python:3.13-alpine python3 - << "PY"\nopen("/config/www/radar.html", "w").write(x)\nPY\'') $(sgb $'ssh umbrel \'set -e\ndocker run --rm -i -v /d:/config python:3.13-alpine python3 - << "PY"\n(www / "radar.html").write_text(x)\nPY\'') $(sgb $'ssh umbrel \'docker run --rm -i -v /d:/config python:3.13-alpine python3 - && docker start ha\' <<\'PY\'\nopen("/config/www/radar.html", "w").write(x)\nPY') $(sgb $'ssh umbrel \'python3 - << "PY"\npath = "/d/custom_components/xiaomi_miot/core/device.py"\nopen(path, "w").write(txt)\nPY\' && ssh umbrel \'grep -n x /d/core/device.py | head -n 30\'') $(sgb $'ssh umbrel \'docker exec -i ha python3 - << "PY"\npath = "/config/custom_components/xiaomi_miot/core/device.py"\nopen(path, "w").write(txt)\nPY\'') $(sgb $'cat <<\'PY\' | ssh umbrel \'python3 -\'\nopen("/d/x.py", "w").write("")\nPY') $(sgb $'echo \'open("/d/x.py", "w").write("")\' | ssh umbrel python3 -')"
check "a source file named by a command that changes no file passes, though another command of the line may" "0 0 0 0 0" \
  "$(sgb 'journalctl -u x | grep main.py') $(sgb 'docker logs c 2>&1 | grep app.py') $(sgb 'gh pr diff 12 | rg x.py') $(sgb 'git worktree add /w/co main && cd /w/co && rg x.py') $(sgb "ssh host 'systemctl restart x && journalctl -u x | grep app.py'")"
check "a search, URL, API read, staging and a run of a script or suite name a source file but change none: they pass" "0 0 0 0 0 0 0" \
  "$(sgb 'pgrep -af tests/all.sh') $(sgb 'curl https://x/llama.cpp') $(sgb "curl -s http://box.tail1.ts.net/x | python3 -c 'import sys; print(sys.stdin.read())'") $(sgb 'gh api repos/o/r/contents/x.py') $(sgb 'git add x.py') $(sgb 'python3 x.py') $(sgb 'bash tests/all.sh')"
check "a shell's script is judged command by command: reading code passes, here, in docker exec and over ssh" "0 0 0 0" \
  "$(sgb "bash -c 'pytest tests/test_x.py'") $(sgb "docker exec c bash -c 'cat /app/x.py'") $(sgb $'ssh host bash -s <<\'SH\'\ngrep foo x.py\nSH') $(sgb $'cat <<\'SH\' | bash\ncat x.py\nSH')"
check "BLOCK: a shell's script that writes code, here, in docker exec and over ssh, or a -c script fed one" "2 2 2 2" \
  "$(sgb "bash -c 'sed -i s/a/b/ x.py'") $(sgb "docker exec c sh -c 'echo x > /app/x.py'") $(sgb $'ssh host bash -s <<\'SH\'\nsed -i s/a/b/ x.py\nSH') $(sgb $'docker exec -i c bash -lc \'python3 -\' <<\'PY\'\nopen("/app/x.py","w")\nPY')"
check "BLOCK: a write run in a guest, VM or pod, also behind ssh; reading there passes" "2 2 2 2 0 0" \
  "$(sgb $'ssh pve \'pct exec 105 -- python3 -I -c "open(\\"/opt/x.py\\",\\"w\\")"\'') $(sgb 'kubectl exec -n ns pod -- sed -i s/a/b/ /app/x.py') $(sgb 'docker compose exec web sed -i s/a/b/ /app/x.py') $(sgb 'qm guest exec 102 -- sed -i s/a/b/ /opt/x.py') $(sgb 'pct exec 105 -- cat /opt/x.py') $(sgb 'qm guest exec 102 -- cat /opt/x.py')"
sg_tr "$T/sg.jsonl" skill:mergeworthy:delegate skill:mergeworthy:rules skill:mergeworthy:code
check "the Agent tool passes once delegate was opened" 0 "$(sg Agent '{"prompt":"x"}')"
check "a code edit, here and over ssh, passes once code was opened" "0 0" "$(sg Edit '{"file_path":"/tmp/x.py"}') $(sgb 'ssh host sed -i s/a/b/ x.py')"
check "editing a skill passes once rules was opened" 0 "$(sg Edit '{"file_path":"/r/skills/writing/SKILL.md"}')"
mkdir -p "$T/s1/subagents"; sg_tr "$T/s1/subagents/agent-a1.jsonl" text; sg_tr "$T/sg.jsonl" text; t3_child
check "a subagent's git push passes without skills: Claude Code's (agent_id) and a T3 child's; the main session's, under T3 too, is blocked" "0 0 2 2" \
  "$(sg Bash '{"command":"git push"}' "$T/sg.jsonl" a1) $(sg Bash '{"command":"git push"}' "$T/sg.jsonl" '' t3-child) $(sg Bash '{"command":"git push"}') $(sg Bash '{"command":"git push"}' "$T/sg.jsonl" '' t3-main)"
check "a subagent's code edit passes without code" 0 "$(sg Edit '{"file_path":"/r/src/x.py"}' "$T/sg.jsonl" a1)"
rm "$HOME/.t3/userdata/statev2.sqlite"; sg_tr "$T/sg.jsonl" skill:mergeworthy:delegate
check "BLOCK: a subagent starting an agent needs delegate in its own context, not the parent's" "2 1" "$(sg Agent '{"prompt":"x"}' "$T/sg.jsonl" a1) $(grep -c '^- mergeworthy:delegate, for starting an agent' "$T/sg.err")"
check "BLOCK: a gated action whose transcript can't be read, saying so; a read-only one passes" "2 1 0" "$(sg Bash '{"command":"git push"}' "$T/none.jsonl") $(grep -c "transcript.*can't be read" "$T/sg.err") $(sg Bash '{"command":"git status"}' "$T/none.jsonl")"
old_tr() { # <transcript>: a session that opened the old catalog's core, github-threads, writing and delegating
  sg_tr "$1" skill:mergeworthy:core skill:mergeworthy:github-threads skill:mergeworthy:writing skill:mergeworthy:delegating; }
olds() { # <session id>: the four actions an old-catalog session takes, each 0 when its old skills count
  for c in '{"command":"gh-watch-start /w o/r"}' '{"command":"post-lint /w/d.md --kind reply"}'; do
    python3 -c 'import json,sys; print(json.dumps({"tool_name":"Bash","tool_input":json.loads(sys.argv[1]),"session_id":sys.argv[2],"transcript_path":sys.argv[3]}))' "$c" "$1" "$T/old.jsonl" | python3 "$R/hooks/pre-skill-gate.py" 2>/dev/null; echo -n "$? "; done
  python3 -c 'import json,sys; print(json.dumps({"tool_name":"Agent","tool_input":{"prompt":"x"},"session_id":sys.argv[1],"transcript_path":sys.argv[2]}))' "$1" "$T/old.jsonl" | python3 "$R/hooks/pre-skill-gate.py" 2>/dev/null; echo -n "$? "
  python3 -c 'import json,sys; print(json.dumps({"tool_name":"Edit","tool_input":{"file_path":"/r/skills/writing/SKILL.md"},"session_id":sys.argv[1],"transcript_path":sys.argv[2]}))' "$1" "$T/old.jsonl" | python3 "$R/hooks/pre-skill-gate.py" 2>/dev/null; echo $?; }
ss() { # <session id> <source> <plugin root>: the SessionStart hook, as Claude Code runs it from the session's own plugin
  printf '{"session_id":"%s","source":"%s"}' "$1" "$2" | CLAUDE_PLUGIN_ROOT="$3" bash "$R/hooks/session-start" >/dev/null 2>&1; }
V1="$T/v1-plugin"; mkdir -p "$V1/skills/core"; touch "$V1/always-on.md"
old_tr "$T/old.jsonl"
check "no catalog record (started before this install): its old skills satisfy their successors" "0 0 0 0" "$(olds s-none)"
ss s-v1 startup "$V1"; check "the record names the catalog of the session's own plugin" "v1 startup" "$(cut -d' ' -f2,3 "$HOME/.mergeworthy/sessions/s-v1")"
check "a session on the old catalog: old skills still count" "0 0 0 0" "$(olds s-v1)"
ss s-v1 compact "$V1"; check "after compaction, still on the old catalog: old skills count" "0 0 0 0" "$(olds s-v1)"
ss s-v1 resume "$R"; check "BLOCK: resumed on the skill graph, the old names no longer count" "2 2 2 2" "$(olds s-v1)"
ss s-new startup "$R"; check "BLOCK: a session started on the skill graph gets no transition" "2 2 2 2" "$(olds s-new)"
R2="$T/reinstall"; mkdir -p "$R2/skills/task"; touch "$R2/skills/task/SKILL.md" "$R2/always-on.md"
ss s-new compact "$R2"; check "BLOCK: a reinstall of the skill graph keeps it on the new names" "2 2 2 2" "$(olds s-new)"
check "BLOCK: no transcript, whatever the record" 2 "$(sg_in Bash '{"command":"gh-watch-start /w o/r"}' "$T/none.jsonl" | python3 "$R/hooks/pre-skill-gate.py" 2>/dev/null; echo $?)"
check "the gate's table and always-on.md's rows agree" ok "$(python3 - "$R" <<'EOF'
import importlib.util, sys
spec = importlib.util.spec_from_file_location('sg', sys.argv[1] + '/hooks/pre-skill-gate.py'); m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
gated = {s for v in m.ACTIONS.values() for s in v}
rows = set(m.rows())
print('ok' if rows and gated | m.UNGATED == rows and not gated & m.UNGATED else f'gated-only {gated - rows}, ungated-only {m.UNGATED - rows}, rows with no decision {rows - gated - m.UNGATED}, both {gated & m.UNGATED}')
EOF
)"
check "hooks.json runs the gate on Bash, the agent launchers and the editors" ok "$(python3 - "$R" <<'EOF'
import json, re, sys
pre = json.load(open(sys.argv[1] + '/hooks/hooks.json'))['hooks']['PreToolUse']
m = [e['matcher'] for e in pre if any('pre-skill-gate.py' in h['command'] for h in e['hooks'])]
tools = ['Bash', 'Agent', 'Task', 'Write', 'Edit', 'MultiEdit', 'NotebookEdit', 'mcp__t3-code__delegate_task', 'mcp__t3-code__t3_thread_launch']
print('ok' if len(m) == 1 and all(re.search(m[0], t) for t in tools) and not re.search(m[0], 'Read') else m)
EOF
)"
# ---------- pre-bash-guard: never kill a running agent ----------
printf '#!/bin/sh\nsleep 600\n' > "$T/claude"; chmod +x "$T/claude"
"$T/claude" --output-format stream-json >/dev/null 2>&1 & APID=$!
sleep 600 >/dev/null 2>&1 & OPID=$!
sleep 0.3
kill_guard() { python3 -c 'import json,sys; print(json.dumps({"tool_input":{"command":"kill "+sys.argv[1]},"cwd":sys.argv[2]}))' "$1" "$T" | python3 "$R/hooks/pre-bash-guard.py" 2>/dev/null; echo $?; }
check "BLOCK: kill of an agent's claude process" 2 "$(kill_guard $APID)"
check "kill of an ordinary process passes" 0 "$(kill_guard $OPID)"
kill $(ps -o pid= --ppid $APID) $APID $OPID 2>/dev/null
# ---------- pre-bash-guard: a compose stack takes no fixed host port or container name ----------
printf '#!/bin/sh\ncase " $* " in *" config "*) f=$DC_FX; while [ $# -gt 0 ]; do case "$1" in -f) f=$2;; --file=*) f=${1#--file=};; esac; shift; done; [ -f "$f" ] && cat "$f";; *" ps "*) cat "$DC_PS"; case " $* " in *" -a "*) cat "$DC_PS.exited" 2>/dev/null || :;; esac;; *" stats "*) cat "$DC_STATS";; esac\n' > "$T/bin/docker"; chmod +x "$T/bin/docker"
echo '{"services":{"db":{"ports":[{"target":5432,"published":"5432"}]}}}' > "$T/fixed.json"
echo '{"services":{"web":{"container_name":"web","ports":[{"target":80}]}}}' > "$T/named.json"
echo '{"services":{"web":{"ports":[{"target":80}]}}}' > "$T/assigned.json"
printf 'MemTotal: 41943040 kB\nMemAvailable: 31457280 kB\n' > "$T/mem-roomy"  # 40 GB, 30 available
printf 'MemTotal: 41943040 kB\nMemAvailable: 6291456 kB\n' > "$T/mem-tight"  # 40 GB, 6 available: a 4 GB headroom
dc_guard() { python3 -c 'import json,sys; print(json.dumps({"tool_input":{"command":sys.argv[1]},"cwd":sys.argv[2]}))' "$1" "$T" | MERGEWORTHY_MEMINFO=${MI:-$T/mem-roomy} python3 "$R/hooks/pre-bash-guard.py" 2>"$T/err"; echo $?; }
check "BLOCK: compose up publishing a fixed host port" 2 "$(dc_guard "DC_FX=$T/fixed.json docker compose -p x up -d")"
check "BLOCK: compose up with a container_name" 2 "$(dc_guard "DC_FX=$T/named.json docker compose -p x up -d")"
check "compose up with Docker-assigned ports passes" 0 "$(dc_guard "DC_FX=$T/assigned.json docker compose -p x up -d")"
check "compose up on the usual ports when the user asked passes" 0 "$(dc_guard "MERGEWORTHY_HOST_PORTS=user-asked DC_FX=$T/fixed.json docker compose -p x up -d")"
echo '{"name":"b","services":{"web":{"ports":[{"target":80}]},"db":{},"init":{}}}' > "$T/mem.json"
echo '{"name":"a","services":{"web":{"ports":[{"target":80}]},"db":{},"init":{}}}' > "$T/mem-a.json"
printf 'a-web-1\ta\tweb\t/w/a/compose.yaml\na-db-1\ta\tdb\t/w/a/compose.yaml\nc-db-1\tc\tdb\t/w/c/compose.yaml\n' > "$T/ps-same"  # a: b's services, from another folder; c: only db
printf 'a-init-1\ta\tinit\t/w/a/compose.yaml\n' > "$T/ps-same.exited"  # a one-shot service that ran and exited
printf 'a-web-1\ta\tweb\t%s\na-db-1\ta\tdb\t%s\n' "$T/mem.json" "$T/mem.json" > "$T/ps-files"  # b's files, without its one-shot service
printf 'c-db-1\tc\tdb\t/w/c/compose.yaml\n' > "$T/ps-other"
printf 'a-web-1\t2GiB / 40GiB\na-db-1\t1024MiB / 40GiB\nc-db-1\t2.5GiB / 40GiB\n' > "$T/stats"
MEM_UP="DC_STATS=$T/stats docker compose -f $T/mem.json -p b up -d"
check "BLOCK: compose up when MemAvailable less a running project with its services, from another folder and with a one-shot service exited, is under the headroom, naming it" "2 1 1" "$(MI=$T/mem-tight dc_guard "DC_PS=$T/ps-same $MEM_UP") $(grep -c 'expected peak 3.0 GB.*headroom 4.0 GB' "$T/err") $(grep -c 'a 3.0 GB, c 2.5 GB' "$T/err")"
check "BLOCK: compose up when MemAvailable less a running project from its files, started without one of its services, is under the headroom" "2 1" "$(MI=$T/mem-tight dc_guard "DC_PS=$T/ps-files $MEM_UP") $(grep -c 'expected peak 3.0 GB' "$T/err")"
check "compose up passes on the same memory when the running projects have other services and other files" 0 "$(MI=$T/mem-tight dc_guard "DC_PS=$T/ps-other $MEM_UP")"
check "compose up passes when the running project with its services is the one it starts" 0 "$(MI=$T/mem-tight dc_guard "DC_PS=$T/ps-same DC_STATS=$T/stats docker compose -f $T/mem-a.json -p a up -d")"
check "compose up passes when docker stats fails" 0 "$(MI=$T/mem-tight dc_guard "DC_PS=$T/ps-same docker compose -f $T/mem.json -p b up -d")"
check "compose up the machine can't hold passes when the user asked" 0 "$(MI=$T/mem-tight dc_guard "MERGEWORTHY_STACK_MEMORY=user-asked DC_PS=$T/ps-same $MEM_UP")"
check "BLOCK: compose up the machine can't hold, on the usual ports the user asked for" "2 1" "$(MI=$T/mem-tight dc_guard "MERGEWORTHY_HOST_PORTS=user-asked DC_PS=$T/ps-same $MEM_UP") $(grep -c 'expected peak 3.0 GB' "$T/err")"
check "BLOCK: compose up whose config fails (its ports can't be checked)" 2 "$(dc_guard "DC_FX=$T/missing.json docker compose -p x up -d")"
cp "$T/assigned.json" "$HOME/assigned.json"
check "compose up with a file under ~ passes" 0 "$(dc_guard 'docker compose -f ~/assigned.json -p x up -d')"
check "compose up with a file under a dir the line set passes" 0 "$(dc_guard "W=$T; docker compose -f \$W/assigned.json -p x up -d")"
check "BLOCK: compose up with --file= under a dir the line set, publishing a fixed host port" "2 1" "$(dc_guard "W=$T; docker compose --file=\$W/fixed.json -p x up -d") $(grep -c 'db host port 5432' "$T/err")"
check "BLOCK: compose up with a file path it can't tell, naming it" "2 1" "$(dc_guard 'docker compose -f $NOPE_DIR/c.yml -p x up -d') $(grep -c "can't tell.*NOPE_DIR/c.yml" "$T/err")"
WRITE_UP=$'cat > ovr.yml <<EOF\n{"services":{"web":{"ports":[{"target":80}]}}}\nEOF\ndocker compose -p t -f assigned.json -f ovr.yml up -d'
check "BLOCK: compose up with an override the same command writes, naming it" "2 1" "$(dc_guard "$WRITE_UP") $(grep -c "$T/ovr.yml is written by this same command" "$T/err")"
cp "$T/assigned.json" "$T/ovr.yml"
check "BLOCK: compose up with an override on disk that the same command rewrites, naming it" "2 1" "$(dc_guard "$WRITE_UP") $(grep -c "$T/ovr.yml is written by this same command" "$T/err")"
rm "$T/ovr.yml"
check "BLOCK: compose up with a missing override nobody writes says its config failed" "2 1" "$(dc_guard 'docker compose -p t -f assigned.json -f ovr.yml up -d') $(grep -c 'fix the config' "$T/err")"
check "BLOCK: compose up reading a default-named file the same command writes, naming it" "2 1" "$(dc_guard 'cp assigned.json compose.yaml; docker compose -p t up -d') $(grep -c "$T/compose.yaml is written by this same command" "$T/err")"
check "BLOCK: compose up reading a COMPOSE_FILE entry the same command writes, naming it" "2 1" "$(dc_guard 'cp assigned.json new.yml; COMPOSE_FILE=assigned.json:new.yml docker compose -p t up -d') $(grep -c "$T/new.yml is written by this same command" "$T/err")"
check "BLOCK: compose up reading a default-named file the same command writes in its --project-directory, naming it" "2 1" "$(dc_guard 'cp assigned.json app/compose.yaml; docker compose -p t --project-directory app up -d') $(grep -c "$T/app/compose.yaml is written by this same command" "$T/err")"
printf 'See #7.\n' > "$T/ref.md"
check "post-lint: a 404 reference doesn't exist" 1 "$(python3 "$R/bin/post-lint" "$T/ref.md" --kind reply --repo o/r --parent none 2>&1 | grep -c "doesn't exist in o/r")"
check "post-lint: a rate-limited check says it couldn't check, not that it doesn't exist" "1 0" "$(GH_STUB_403=1 python3 "$R/bin/post-lint" "$T/ref.md" --kind reply --repo o/r --parent none 2>&1 | grep -c "couldn't check it") $(GH_STUB_403=1 python3 "$R/bin/post-lint" "$T/ref.md" --kind reply --repo o/r --parent none 2>&1 | grep -c "doesn't exist")"
mkdir -p "$T/plfx"; echo '{}' > "$T/plfx/repos_o_r_issues_8"; printf 'See #8, then #8 and #8 again.\n' > "$T/ref8.md"; : > "$T/ref8.args"
plref() { XDG_CACHE_HOME="$T/plcache" FX="$T/plfx" GH_STUB_ARGS="$T/ref8.args" python3 "$R/bin/post-lint" "$T/ref8.md" --kind reply --repo o/r --parent none >/dev/null 2>&1; grep -c 'issues/8' "$T/ref8.args"; }
check "post-lint: a reference named three times is asked once" 1 "$(plref)"
check "post-lint: a reference found once is not asked again in a later run" 1 "$(plref)"
sed -i 's/ [0-9]*$/ 1/' "$T/plcache/mergeworthy/refs"
check "post-lint: a reference found more than a day ago is asked again" 2 "$(plref)"
eolive 'See #9.'
check "post-lint --edit-of: an edit adding a second mention of a reference that doesn't exist fails" "rc=1 1" "$(eo 'See #9 and #9 again.' | tail -1) $(eo 'See #9 and #9 again.' | grep -c "#9 doesn't exist in acme/x")"

# ---------- the steward: ~/.mergeworthy/steward owns the mergeworthy repo and the follow-ups ----------
SW="$T/steward"; mkdir -p "$SW" "$T/mwc"; git init -q "$T/mwc"; git -C "$T/mwc" remote add origin https://github.com/nitedani/mergeworthy.git
mkdir -p "$HOME/.t3/userdata"; python3 - "$HOME/.t3/userdata/statev2.sqlite" <<'EOF2'
import sqlite3, sys
c = sqlite3.connect(sys.argv[1])
c.execute('create table orchestration_v2_projection_provider_threads (provider_thread_id text, thread_id text, payload_json text)')
c.execute('create table orchestration_v2_projection_subagents (subagent_id text, thread_id text, child_thread_id text)')
c.execute("""insert into orchestration_v2_projection_provider_threads values ('p1', 'thread:child', '{"nativeThreadRef":{"nativeId":"child-session"}}')""")
c.execute("""insert into orchestration_v2_projection_provider_threads values ('p2', 'other-thread', '{"nativeThreadRef":{"nativeId":"other-session"}}')""")
c.execute("insert into orchestration_v2_projection_subagents values ('s1', 'steward-thread', 'thread:child')"); c.commit()
EOF2
sg() { # command session cwd
  python3 -c 'import json,sys; print(json.dumps({"tool_input":{"command":sys.argv[1]},"session_id":sys.argv[2],"cwd":sys.argv[3]}))' "$@" \
    | python3 "$R/hooks/pre-bash-guard.py" 2>"$T/err"; echo $?; }
check "no steward declared: a push in a mergeworthy checkout passes" 0 "$(sg "git -C $T/mwc push $T/elsewhere.git HEAD:main" other-session "$T")"
echo "$SW steward-thread" > "$HOME/.mergeworthy/steward"
check "BLOCK: another session's commit or push in a mergeworthy checkout, saying to open an issue there" "2 1 2" "$(sg "git -C $T/mwc push $T/elsewhere.git HEAD:main" other-session "$T") $(grep -c "open an issue on nitedani/mergeworthy" "$T/err") $(sg "git commit -m x" other-session "$T/mwc")"
check "the steward's delegated agent (its T3 parent thread) and a session in its watch dir push; another repo passes" "0 0 0" "$(sg "git -C $T/mwc push $T/elsewhere.git HEAD:main" child-session "$T") $(sg "git -C $T/mwc push $T/elsewhere.git HEAD:main" x "$SW") $(sg "git -C $T/gr push $T/elsewhere.git HEAD:main" other-session "$T")"
python3 - "$HOME/.t3/userdata/statev2.sqlite" <<'EOF2'
import sqlite3, sys
c = sqlite3.connect(sys.argv[1])
c.execute("""insert into orchestration_v2_projection_provider_threads values ('p3', 'thread:spaced', '{"nativeThreadRef": {"nativeId": "spaced-session"}}')""")
c.execute("insert into orchestration_v2_projection_subagents values ('s2', 'steward-thread', 'thread:spaced')"); c.commit()
EOF2
echo steward-session > "$SW/session"
check "the steward's agent is found in JSON written with spaces" 0 "$(sg "git -C $T/mwc push $T/elsewhere.git HEAD:main" spaced-session "$T")"
mv "$HOME/.t3/userdata/statev2.sqlite" "$T/state.bak"
check "without T3's database, the session its watch dir's session file names is the steward; another isn't" "0 2" "$(sg "git -C $T/mwc push $T/elsewhere.git HEAD:main" steward-session "$T") $(sg "git -C $T/mwc push $T/elsewhere.git HEAD:main" other-session "$T")"
mv "$T/state.bak" "$HOME/.t3/userdata/statev2.sqlite"
printf '### MAINTAINER REVIEW o/r#5: abcdef1234 by carol reviews your PR  at %s\n' "$(date -u -d '-40 minutes' +%FT%TZ)" > "$SW/events.log"; : > "$WD/events.log"; echo "$WD" > "$HOME/.claude/gh-watch-dirs.txt"
tr_file "Done."
stop_in() { python3 -c 'import json,sys; print(json.dumps({"transcript_path":sys.argv[1],"cwd":sys.argv[2],"session_id":sys.argv[3]}))' "$T/tr.jsonl" "$1" "$2" \
  | MERGEWORTHY_STOP_CHECKIN=off python3 "$R/hooks/stop-lint.py" 2>"$T/err"; echo $?; }  # cwd session
s1=$(stop_in "$SW" steward-session); echo "$SW" >> "$HOME/.claude/gh-watch-dirs.txt"; echo steward-session > "$SW/passed"
check "with a steward, its unsorted MAINTAINER REVIEW waits for its pass, then blocks it, not an orchestrator" "0 2 0" "$s1 $(stop_in "$SW" steward-session) $(stop "$WD")"
cp "$SW/events.log" "$WD/events.log"
check "a MAINTAINER REVIEW that fell back to the orchestrator's dir (no steward watcher ran) blocks the orchestrator" 2 "$(stop "$WD")"
echo 'abcdef1234 WORKED https://github.com/o/r/pull/5#issuecomment-1' > "$SW/followups-sorted.txt"
check "a WORKED verdict sorts it" 0 "$(stop_in "$SW" steward-session)"
echo "$WD" > "$HOME/.claude/gh-watch-dirs.txt"
rm -f "$HOME/.mergeworthy/steward" "$WD/events.log" "$SW/followups-sorted.txt" "$SW/passed"
# ---------- hooks/run: hook scripts run from ~/.mergeworthy/current; a changed hook list asks once for a restart ----------
PO="$T/plugins/cache/mw/old"; PN="$T/plugins/cache/mw/new"; mkdir -p "$PO/hooks" "$PN/hooks" "$T/co/hooks"; cp "$R/hooks/run" "$PO/hooks/"; cp "$R/hooks/run" "$T/co/hooks/"; CUR=$(readlink "$HOME/.mergeworthy/current")
printf 'print("old")\n' > "$PO/hooks/x.py"; printf 'print("new")\n' > "$PN/hooks/x.py"; printf 'print("checkout")\n' > "$T/co/hooks/x.py"
rm -f "$HOME/.mergeworthy/current"; a=$("$PO/hooks/run" x.py); ln -sfn "$PN" "$HOME/.mergeworthy/current"; b=$("$PO/hooks/run" x.py); c=$("$T/co/hooks/run" x.py)
check "hooks/run: an installed copy runs its own script without ~/.mergeworthy/current, the current version's with it; a checkout its own; every hook but session-start goes through it" "old new checkout ok" "$a $b $c $(python3 - "$R" <<'EOF2'
import json, sys
cmds = [h['command'] for es in json.load(open(sys.argv[1] + '/hooks/hooks.json'))['hooks'].values() for e in es for h in e['hooks']]
print('ok' if all(c.startswith('"${CLAUDE_PLUGIN_ROOT}"/hooks/run ') or c.endswith('/hooks/session-start') for c in cmds) else cmds)
EOF2
)"
echo '{"hooks": 1}' > "$PO/hooks/hooks.json"; echo '{"hooks": 2}' > "$PN/hooks/hooks.json"; touch -d '1 hour ago' "$PO"; tr_file "Done." work
rs() { python3 -c 'import json,sys; print(json.dumps({"transcript_path":sys.argv[1],"cwd":sys.argv[2],"session_id":sys.argv[3]}))' "$T/tr.jsonl" "$T" "$1" \
    | CLAUDE_PLUGIN_ROOT="$PO" MERGEWORTHY_STOP_CHECKIN=off python3 "$R/hooks/stop-lint.py" 2>"$T/err"; echo $?; }
check "BLOCK once per session: a newer version changed hooks.json, so a restart loads it; the same hook list says nothing" "2 1 0 0" "$(rs rs-1) $(grep -c 'restart of this session' "$T/err") $(rs rs-1) $(cp "$PN/hooks/hooks.json" "$PO/hooks/"; rs rs-2)"
mkdir -p "$PO/skills/task" "$PN/skills/task"; echo old > "$PO/skills/task/SKILL.md"; echo new > "$PN/skills/task/SKILL.md"
check "BLOCK once per session: a newer version changed the skills, naming where the installed text is; the same skills say nothing" "2 1 0 0" "$(rs rs-3) $(grep -c 'read and follow ~/.mergeworthy/current/skills/<name>/SKILL.md' "$T/err") $(rs rs-3) $(cp "$PN/skills/task/SKILL.md" "$PO/skills/task/"; rs rs-4)"
echo new2 > "$PN/skills/task/SKILL.md"; tr_file "Done."
check "a plain session (no work folder, agent or Monitor) hears of neither a changed hook list nor changed skills" "0 0" "$(echo '{"hooks": 3}' > "$PN/hooks/hooks.json"; rs rs-5) $(rs rs-6)"
python3 -c 'import json
print(json.dumps({"type":"user","message":{"content":"make me a fox image"}}))
print(json.dumps({"type":"assistant","message":{"content":[{"type":"tool_use","name":"Skill","id":"s1","input":{"skill":"mergeworthy:task"}}]}}))
print(json.dumps({"type":"assistant","message":{"content":[{"type":"text","text":"Here is the fox."}]}}))' > "$T/tr.jsonl"
check "a session that only opened the task skill hears of neither (it is asked for its scope.md instead)" "0 0 1" "$(rs rs-7 >/dev/null; grep -c 'restart of this session' "$T/err") $(rs rs-8 >/dev/null; grep -c 'read and follow ~/.mergeworthy/current/skills' "$T/err") $(grep -c 'scope.md' "$T/err")"
if [ -n "$CUR" ]; then ln -sfn "$CUR" "$HOME/.mergeworthy/current"; else rm -f "$HOME/.mergeworthy/current"; fi
# ---------- GitLab: a stub glab answers `glab api --hostname gitlab.com <path>` from $FX/gl_<path> ----------
cat > "$T/bin/glab" <<'EOF'
#!/usr/bin/env bash
[ "$1" = api ] || exit 1
f="$FX/gl_$(printf '%s' "$4" | tr '/?&=%' '_____')"
[ -f "$f" ] && cat "$f" || { echo 'glab: 404 Not found (HTTP 404)' >&2; exit 1; }
EOF
chmod +x "$T/bin/glab"
echo '{"iid": 3}' > "$FX/gl_projects_ns_2Fproj_issues_3"
glref() { printf 'See #%s.\n' "$1" > "$T/glref.md"; python3 "$R/bin/post-lint" "$T/glref.md" --kind reply --repo gitlab.com/ns/proj --parent none 2>&1 | grep -c "bare #"; }
check "post-lint: a bare #N is checked in the GitLab project: there, missing" "0 1" "$(glref 3) $(glref 7)"
trk() { printf '%sTracks x.\n\n## Work\n\n- [ ] o/r#1: the fix.\n%s\n' "$1" "$2" > "$T/trk.md"; python3 "$R/bin/post-lint" "$T/trk.md" --kind tracker --parent none 2>&1 | grep -c 'link the Decisions comment'; }
check "tracker: a GitLab note link is the Decisions link, in either URL form" "0 0" "$(trk '' 'All decisions made so far: https://gitlab.com/ns/proj/-/issues/2#note_55 (kept up to date).') $(trk '' 'All decisions made so far: https://gitlab.com/ns/proj/-/work_items/2#note_55 (kept up to date).')"
check "tracker: the issue's creation needs no Decisions link yet, an edit does" "0 1" "$(trk 'Title: Tracking: x
' '') $(trk '' '')"
bash -c 'exec -a gh-watch-daemon sleep 600' & GPID=$!  # the guard takes a watcher as live when its command names gh-watch-daemon
GW="$T/glw"; mkdir -p "$GW"; : > "$GW/threads.txt"; : > "$GW/repos.txt"
echo "$GPID" > "$GW/gh-watch.pid"; echo sess-gl > "$GW/session"; echo "$GW" > "$HOME/.claude/gh-watch-dirs.txt"
glguard() { python3 -c 'import json,sys; print(json.dumps({"session_id":"sess-gl","tool_input":{"command":sys.argv[1]},"cwd":sys.argv[2]}))' "$1" "${2:-$T}" | python3 "$R/hooks/pre-bash-guard.py" 2>"$T/err"; echo $?; }
check "BLOCK: glab issue create with no watcher on the project" "2 1" "$(glguard 'glab issue create -R ns/sub/proj --title x') $(grep -c 'gitlab.com/ns/sub/proj' "$T/err")"
git init -q "$T/glrepo"; git -C "$T/glrepo" -c user.name=t -c user.email=t@t commit -q --allow-empty -m a; git -C "$T/glrepo" remote add origin git@gitlab.com:ns/sub/proj.git; (cd "$T/glrepo" && bash "$R/bin/pr-steps" approach "$T/approach.md" >/dev/null)
check "BLOCK: glab mr create --draft in a clone of an unwatched project" 2 "$(glguard 'glab mr create --draft --title x' "$T/glrepo")"
echo gitlab.com/ns/sub/proj > "$GW/repos.txt"
check "glab issue create passes once a watcher covers the project" "0 0" "$(glguard 'glab issue create -R https://gitlab.com/ns/sub/proj --title x') $(glguard 'glab mr create --draft --title x' "$T/glrepo")"
echo 'o/r all' > "$GW/repos.txt"
check "an 'owner/repo all' line covers the repo for opening an issue" 0 "$(glguard 'gh issue create -R o/r --title x --body-file x.md' >/dev/null; grep -c 'no running watcher' "$T/err")"
check "gh issue create without -R opens it on GH_REPO, which the watcher covers, not on the checkout's origin" "0 0" "$(glguard 'GH_REPO=o/r gh issue create --title x --body-file x.md' "$ODR" >/dev/null; grep -c 'no running watcher' "$T/err") $(GH_REPO=o/r glguard 'gh issue create --title x --body-file x.md' "$ODR" >/dev/null; grep -c 'no running watcher' "$T/err")"
PG="$T/glpass"; mkdir -p "$PG"; echo 'p/q all' > "$PG/repos.txt"; echo sess-g > "$PG/passed"; printf '%s\n' "$GW" "$PG" > "$HOME/.claude/gh-watch-dirs.txt"
glsess() { python3 -c 'import json,sys; print(json.dumps({"session_id":sys.argv[1],"tool_input":{"command":"gh issue create -R p/q --title x --body-file x.md"},"cwd":sys.argv[2]}))' "$1" "$T" \
  | python3 "$R/hooks/pre-bash-guard.py" 2>"$T/err" >/dev/null; grep -c 'no running watcher' "$T/err"; }
check "BLOCK: a dir a steward pass read today covers no repo for opening an issue, its session's or another's, saying to start a watcher" "1 1 1" "$(glsess sess-g) $(glsess sess-h) $(grep -c 'gh-watch-start' "$T/err")"
# a watcher wakes the session that started it: a subagent leaves it to the main session, which owns the PR
check "BLOCK: a subagent starting a watcher, or told to by an unwatched issue create; the main session, or a subagent's steward round, passes" "2 2 1 0 0" \
  "$(guard 'gh-watch-start /w o/r 5' a1) $(guard 'gh issue create -R p/q --title x --body-file x.md' a1) $(grep -c 'asking the main session to run .gh-watch-start' "$T/err") $(guard 'gh-watch-start /w o/r 5') $(guard 'gh-watch-start --round /w o/r' a1)"
echo "$GW" > "$HOME/.claude/gh-watch-dirs.txt"
echo gitlab.com/ns/sub/proj > "$GW/repos.txt"
glreg() { python3 -c 'import json,sys; print(json.dumps({"session_id":"sess-gl","tool_input":{"command":sys.argv[1]},"tool_response":{"stdout":sys.argv[2]}}))' "$1" "$2" | python3 "$R/hooks/post-bash-register.py"; }
glreg 'glab issue create -R ns/sub/proj --title x' 'https://gitlab.com/ns/sub/proj/-/work_items/12'
glreg 'glab mr create --draft --title x' 'https://gitlab.com/ns/sub/proj/-/merge_requests/3'
glreg 'glab issue list' 'https://gitlab.com/ns/sub/proj/-/issues/13'
check "post-bash-register: glab's new issue and MR join threads.txt, the repo line goes, a list adds nothing" "gitlab.com/ns/sub/proj 12|gitlab.com/ns/sub/proj !3|+" "$(tr '\n' '|' < "$GW/threads.txt")+$(cat "$GW/repos.txt")"
kill "$GPID"
# ---------- .githooks/pre-push: a pushed skill change names its cold read's record ----------
git init -q --bare "$T/cr.git"; git init -q -b main "$T/cr"; mkdir -p "$T/cr/skills/a" "$T/crh"
printf '#!/bin/sh\nexec "%s/.githooks/cold-read"\n' "$R" > "$T/crh/pre-push"; chmod +x "$T/crh/pre-push"
git -C "$T/cr" config core.hooksPath "$T/crh"; git -C "$T/cr" remote add origin "$T/cr.git"
echo a > "$T/cr/README"; git -C "$T/cr" add README; git -C "$T/cr" commit -qm base
crpush() { git -C "$T/cr" push -q origin main > "$T/cr.out" 2>&1; echo $?; }
echo one > "$T/cr/skills/a/SKILL.md"; git -C "$T/cr" add skills; git -C "$T/cr" commit -qm 'skill: one'
echo two > "$T/cr/always-on.md"; git -C "$T/cr" add always-on.md; git -C "$T/cr" commit -qm 'rules: two' -m "Cold-read: $T/missing.md"
check "BLOCK: a new branch's skill and always-on.md commits with no Cold-read trailer naming an existing file, naming both" "1 1 1 0" "$(crpush) $(grep -c 'skill: one' "$T/cr.out") $(grep -c 'rules: two' "$T/cr.out") $(grep -c ' base$' "$T/cr.out")"
echo CLEAN > "$T/coldread.md"; echo three > "$T/cr/other"; git -C "$T/cr" add other; git -C "$T/cr" commit -qm later -m "Cold-read: $T/coldread.md"
check "a later commit of the same push with the trailer covers them" 0 "$(crpush)"
echo four > "$T/cr/skills/a/SKILL.md"; git -C "$T/cr" commit -qam 'skill: four' -m "Cold-read: $T/coldread.md"
echo five > "$T/cr/skills/a/SKILL.md"; git -C "$T/cr" commit -qam 'skill: five'
check "BLOCK: on a pushed branch, a skill commit after the last trailer, naming only it" "1 0 1" "$(crpush) $(grep -c 'skill: four' "$T/cr.out") $(grep -c 'skill: five' "$T/cr.out")"
git -C "$T/cr" checkout -qb f origin/main; mkdir -p "$T/cr/skills/b"; echo six > "$T/cr/skills/b/SKILL.md"; git -C "$T/cr" add skills
git -C "$T/cr" commit -qm 'skill: six' -m "Cold-read: $T/coldread.md"; git -C "$T/cr" push -q origin f
git clone -q -b main "$T/cr.git" "$T/cr2"; echo squash > "$T/cr2/skills/a/SKILL.md"; git -C "$T/cr2" commit -qam 'skill: squash (#1)'; git -C "$T/cr2" push -q origin main
git -C "$T/cr" fetch -q; git -C "$T/cr" merge -q origin/main -m 'Merge main'
check "a merged main's squash commit, already on a remote-tracking ref, needs no trailer of the push" "0 Merge main" \
  "$(git -C "$T/cr" push -q origin f > "$T/cr.out" 2>&1; echo $?) $(git -C "$T/cr.git" log -1 --format=%s f)"
# a trailer counts only when its record is exactly CLEAN or closed by the ledger beside it
printf 'Two blockers remain\nR1.1 blocker fixed in %s\n' "$(git -C "$T/cr" rev-parse --short HEAD)" > "$T/open.md"
git -C "$T/cr" checkout -qb g origin/main; echo seven > "$T/cr/skills/a/SKILL.md"
git -C "$T/cr" commit -qam 'skill: seven' -m "Cold-read: $T/open.md"
crpushg() { git -C "$T/cr" push -q origin g > "$T/cr.out" 2>&1; echo $?; }
check "BLOCK: a trailer naming a findings report with no ledger, naming the record and what it lacks" "1 1 1" "$(crpushg) $(grep -c "$T/open.md: no line that is exactly CLEAN" "$T/cr.out") $(grep -c 'skill: seven' "$T/cr.out")"
printf 'R1.1 blocker fixed in %s\nR2.1 should declined: harmless\nRound: 2\n' "$(git -C "$T/cr" rev-parse --short HEAD~1)" > "$T/open.ledger.md"
check "the same record with a closing ledger beside it passes" 0 "$(crpushg)"
printf 'R1.1 blocker open\nRound: 2\n' > "$T/open.ledger.md"
git -C "$T/cr" commit -q --allow-empty -m 'skill: eight' -m "Cold-read: $T/open.md"; echo eight > "$T/cr/skills/a/SKILL.md"; git -C "$T/cr" commit -qam 'skill: nine' -m "Cold-read: $T/open.md"
check "BLOCK: a ledger that leaves a blocker open, naming the ledger's first problem" "1 1" "$(crpushg) $(grep -c 'open.ledger.md: R1.1 blocker open  <- an open blocker' "$T/cr.out")"
# a ledger's fixes are checked in the history of the ref pushed, not of the branch checked out
git -C "$T/cr" checkout -q -b h1 origin/main; git -C "$T/cr" commit -q --allow-empty -m other; OTH=$(git -C "$T/cr" rev-parse --short HEAD)
git -C "$T/cr" checkout -q -b h2 origin/main; git -C "$T/cr" commit -q --allow-empty -m own; OWN=$(git -C "$T/cr" rev-parse --short HEAD)
echo ten > "$T/cr/skills/a/SKILL.md"; git -C "$T/cr" commit -qam 'skill: ten' -m "Cold-read: $T/dv.md"
printf 'Two blockers remain\n' > "$T/dv.md"; printf 'R1.1 blocker fixed in %s\nRound: 2\n' "$OTH" > "$T/dv.ledger.md"
git -C "$T/cr" checkout -q h1
# a round-numbered record shares the loop's one ledger
git -C "$T/cr" checkout -q -b h3 origin/main; echo eleven > "$T/cr/skills/a/SKILL.md"; git -C "$T/cr" commit -qam 'skill: eleven' -m "Cold-read: $T/shape-r2.out"
printf 'Two blockers remain\n' > "$T/shape-r2.out"
r1=$(git -C "$T/cr" push -q origin h3 > "$T/cr.out" 2>&1; echo $?); r2=$(grep -c "shape-r2.out: no line that is exactly CLEAN and no [^ ]*shape-r2.ledger.md or [^ ]*/shape.ledger.md$" "$T/cr.out")
printf 'R1.1 blocker declined: harmless\nRound: 2\n' > "$T/shape.ledger.md"
check "BLOCK: a round-numbered .out record with no ledger, naming both ledgers sought; with the loop's shared closing ledger it passes" "1 1 0" "$r1 $r2 $(git -C "$T/cr" push -q origin h3 > "$T/cr.out" 2>&1; echo $?)"
# each commit's trailers are read from git once per run, however many commits the refusal covers
RQ="$T/rq"; mkdir -p "$RQ/skills" "$T/rqbin"; git -C "$RQ" init -q -b main; echo a > "$RQ/README"; git -C "$RQ" add README; git -C "$RQ" -c user.name=t -c user.email=t@t commit -qm base
printf '#!/bin/sh\necho "$*" >> "%s/rq.calls"\nexec /usr/bin/git "$@"\n' "$T" > "$T/rqbin/git"; chmod +x "$T/rqbin/git"
for n in 1 2 3 4 5 6 7 8; do echo $n > "$RQ/skills/s"; git -C "$RQ" add skills; git -C "$RQ" -c user.name=t -c user.email=t@t commit -qm "skill $n"; done
RB=$(git -C "$RQ" rev-parse HEAD~8); : > "$T/rq.calls"
rq1=$(cd "$RQ" && PATH="$T/rqbin:$PATH" python3 "$R/.githooks/cold-read" "$RB..HEAD" 2>/dev/null; echo $?); rq2=$(grep -c trailers "$T/rq.calls"); : > "$T/rq.calls"
rq3=$(cd "$RQ" && echo "refs/heads/main $(git rev-parse HEAD) refs/heads/main $(printf '0%.0s' $(seq 40))" | PATH="$T/rqbin:$PATH" python3 "$R/.githooks/cold-read" >/dev/null 2>&1; echo $?)
check "BLOCK: eight skill commits with no trailer read each commit's trailers once, in range mode (8) and on a push (9 commits)" "1 8 1 9" "$rq1 $rq2 $rq3 $(grep -c trailers "$T/rq.calls")"
rq4=$(cd "$RQ" && python3 "$R/.githooks/cold-read" HEAD..HEAD 2> "$T/rq.err"; echo $?)
check "BLOCK: an empty range exits 1 without a traceback" "1 0" "$rq4 $(grep -c Traceback "$T/rq.err")"
check "BLOCK: a named push of a branch that isn't checked out, whose ledger cites a commit only the checked-out branch holds" "1 1" "$(git -C "$T/cr" push -q origin h2 > "$T/cr.out" 2>&1; echo $?) $(grep -c "$OTH is not in .*history" "$T/cr.out")"
printf 'R1.1 blocker fixed in %s\nRound: 2\n' "$OWN" > "$T/dv.ledger.md"
check "the same push passes when the ledger cites a commit of the pushed branch" 0 "$(git -C "$T/cr" push -q origin h2 > "$T/cr.out" 2>&1; echo $?)"
# pre-push on a checkout without node_modules: tests/all.sh names the install command, and each push keeps its own log
mkdir -p "$T/pp/tests" "$T/pp/hooks"; cp -r "$R/.githooks" "$T/pp/"; cp "$R/hooks/ledger.py" "$T/pp/hooks/"; cp "$R/tests/all.sh" "$T/pp/tests/"
pp() { TMPDIR="$T/pplogs" sh "$T/pp/.githooks/pre-push" </dev/null | sed -n 's/.*see //p'; }
mkdir -p "$T/pplogs"; L1=$(pp); L2=$(pp)
check "pre-push: two failed pushes keep two logs, each naming the install command" "2 1 1" "$(ls "$T/pplogs" | wc -l) $(grep -c 'pnpm install' "$L1") $([ -n "$L1" ] && [ "$L1" != "$L2" ] && grep -c 'pnpm install' "$L2")"
# a pushed commit whose tree a green tests/all.sh recorded runs nothing; one not recorded runs it
git -C "$T/pp" init -q; git -C "$T/pp" add -A; git -C "$T/pp" -c user.name=t -c user.email=t@t commit -qm pp
pt=$(git -C "$T/pp" rev-parse 'HEAD^{tree}'); ph=$(git -C "$T/pp" rev-parse HEAD); mkdir -p "$T/ppcache/mergeworthy/passed"
ppr() { printf 'refs/heads/x %s refs/heads/x %040d\n' "$ph" 0 | (cd "$T/pp" && XDG_CACHE_HOME="$T/ppcache" TMPDIR="$T/pplogs" sh .githooks/pre-push >/dev/null 2>&1); echo $?; }  # git runs it in the repo
r1=$(ppr); touch "$T/ppcache/mergeworthy/passed/$pt"
check "pre-push: a pushed tree no green run recorded runs tests/all.sh (here failing); one recorded runs nothing" "1 0" "$r1 $(ppr)"
# ---------- fail closed: a check that can't run blocks; the vikejs/vike#3671 session ("Fix CI"), replayed command by command ----------
# shellcmd.parse lexes the whole command as bash does: that session's commit messages and PR body spanned lines, the old
# line-by-line split raised, and its fallback saw only `cd`, so every check after it was skipped
sp() { python3 - "$R/hooks" "$1" <<'PY'
import json, sys; sys.path.insert(0, sys.argv[1]); import shellcmd as s
segs, err = s.parse(sys.argv[2])
print(json.dumps([s.prog(x)[:3] for x in segs]) + (' ERR' if err else ''))
PY
}
check "parse: a commit message with trailers over several lines, and the push after it" '[["cd", "/r"], ["git", "commit", "-qam"], ["git", "push", "origin"], ["tail", "-3"]]' \
  "$(sp $'cd /r; git commit -qam "fix: pass \\`headers\\`\n\nCo-Authored-By: Claude Sonnet 5.5 <noreply@anthropic.com>" && git push origin HEAD:b 2>&1 | tail -3')"
check "parse: gh pr create with a body typed inline over several lines" '[["gh", "pr", "create"]]' "$(sp $'gh pr create --repo v/v --draft --title "fix: x" --body "Fixes CI.\n\nIt\'s the headers."')"
check "parse: a message from a heredoc inside \$( ), an apostrophe and a parenthesis in it" '[["git", "commit", "-m"], ["cat", "<<", "EOF"], ["git", "push"]]' \
  "$(sp $'git commit -m "$(cat <<\'EOF\'\nit\'s (one\nEOF\n)" && git push')"
pushes() { python3 - "$R/hooks" "$1" <<'PY'
import sys; sys.path.insert(0, sys.argv[1]); import shellcmd as s
print('yes' if any(s.prog(x)[:2] == ['git', 'push'] for x in s.parse(sys.argv[2])[0]) else 'no')
PY
}
check "parse: a push in bash -c, if/then, sudo -u, a heredoc a shell reads, eval, a subshell in \$( ); none in a heredoc python reads" "yes yes yes yes yes yes no" \
  "$(pushes 'bash -lc "cd x && git push"') $(pushes 'if true; then git push; fi') $(pushes 'sudo -u bob git push') $(pushes $'cat <<EOF | bash\ngit push\nEOF') $(pushes 'eval "git push"') $(pushes 'x=$( (cd a; git push) )') $(pushes $'python3 - <<\'E\'\ns = "git push"\nE')"
check "parse: an unterminated quote says so, its words still showing the command" '[["git", "commit", "-m"]] ERR' "$(sp 'git commit -m "oops')"
# the session's checkout, outside any work folder, as /home/collab/projects/vike was
VK="$T/projects/vike"; git init -q -b fix-telefunc "$VK"; git -C "$VK" -c user.name=t -c user.email=t@t commit -q --allow-empty -m base
git -C "$VK" remote add origin https://github.com/vikejs/vike.git; git -C "$VK" config user.name me; git -C "$VK" config user.email 42+me@users.noreply.github.com
bg() { # command [cwd]: pre-bash-guard's exit code, its message in $T/err
  python3 -c 'import json,sys; print(json.dumps({"tool_input":{"command":sys.argv[1]},"cwd":sys.argv[2]}))' "$1" "${2:-$VK}" | python3 "$R/hooks/pre-bash-guard.py" 2>"$T/err"; echo $?; }
gql() { # viewer owner [PR URL]: GitHub's answer to whether a push updates a PR's head (pre-bash-guard's collaboration())
  python3 -c 'import json,sys; v, o, u = (sys.argv[1:] + [""])[:3]
print(json.dumps({"data": {"viewer": {"login": v}, "repository": {"owner": {"login": o}, "b0": {"associatedPullRequests": {"nodes": [{"url": u, "isDraft": True}] if u else []}}}}}))' "$@" > "$FX/graphql"; }
gql nitedani-agent nitedani-agent https://github.com/vikejs/vike/pull/3675  # the session's pushes went to its draft PR's head
C1="cd $VK; "$'git commit -qam "fix: pass \\`headers\\` to telefunc \\`serve()\\` (telefunc 0.3.0)\n\nCo-Authored-By: Claude Sonnet 5.5 <noreply@anthropic.com>" && git push origin HEAD:dependabot/npm_and_yarn/telefunc-0.3.0 2>&1 | tail -3'
check "replay: the first commit and push (a multi-line message), with no preflight: blocked at the commit" "2 1" "$(bg "$C1") $(grep -c 'pr-steps preflight' "$T/err")"
(cd "$VK" && bash "$R/bin/pr-steps" preflight 'none, because the test repo has no UI' >/dev/null && bash "$R/bin/pr-steps" approach "$T/approach.md" >/dev/null)
check "replay: with a preflight, the push from a checkout in no task's work folder is blocked" "2 1" "$(bg "$C1") $(grep -c "isn't in a task's work folder" "$T/err")"
check "replay: the push through a git alias, or bash -c, is the same push" "2 2" "$(bg 'git -c alias.p=push p origin HEAD:b') $(bg 'bash -c "git push origin HEAD:b"')"
C2="cd $VK; "$'gh pr create --repo vikejs/vike --base dependabot/npm_and_yarn/telefunc-0.3.0 --head nitedani-agent:fix-telefunc --draft --title "fix: pass \\`headers\\` to telefunc \\`serve()\\`" --body "Fixes CI of #3671.\n\nPasses \\`headers\\` at the three \\`serve()\\` call sites."'
check "replay: the draft PR with its title and body typed inline, multi-line: blocked (the title)" "2 1" "$(bg "$C2") $(grep -c 'typed inline' "$T/err")"
check "replay: an inline multi-line body, from a scoped and gated checkout: blocked (post from a draft file)" "2 1" \
  "$(MERGEWORTHY_WATCHER=off bg $'gh pr create --repo o/r --draft --title "$(cat /w/drafts/title.md)" --body "Fixes CI.\n\nIt\'s the headers."' "$TCO") $(grep -c 'post from a draft file' "$T/err")"
git -C "$TCO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m 'style: format'
check "replay: a push to a draft PR's branch whose head ran no gates ('I'll push and let CI verify'): blocked, naming pr-steps quick" "2 1" \
  "$(MERGEWORTHY_WATCHER=off bg 'git push https://github.com/nitedani-agent/vike.git HEAD:fix-telefunc' "$TCO") $(grep -c 'pr-steps quick' "$T/err")"
printf 'pnpm test -> exit 0 (3 tests)\nTypeScript: types not installed here, let CI verify -> exit 0\n' > "$T/q-ci.log"
check "pr-steps quick refuses a log whose gate didn't run ('not installed', 'let CI verify')" "1 1" "$(cd "$TCO" && bash "$R/bin/pr-steps" quick "$T/q-ci.log" 2>"$T/err" >/dev/null; echo $?) $(grep -c "says a gate didn't run" "$T/err")"
printf "replay: a push whose head ran no gates ('I'll push and let CI verify'): blocked: 2 (want 2)\nbash tests/hooks.sh . -> exit 0 (739 tests)\nbash tests/word-budget . -> exit 0 (32586 words)\n" > "$T/q-titles.log"
check "pr-steps quick records a log whose test titles quote 'let CI', with a word-count gate" 0 "$(git -C "$TCO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m q; cd "$TCO" && bash "$R/bin/pr-steps" quick "$T/q-titles.log" >/dev/null 2>&1; echo $?)"
printf 'bash tests/word-budget . -> exit 0 (32586 words)\n' > "$T/q-words.log"
check "pr-steps quick records a log whose only gate counts words" 0 "$(git -C "$TCO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m qw; cd "$TCO" && bash "$R/bin/pr-steps" quick "$T/q-words.log" >/dev/null 2>&1; echo $?)"
printf 'pnpm run test:types -> exit 0 (15 projects)\npnpm exec tsc --noEmit -p tsconfig.spec.json -> exit 0 (1 project)\n' > "$T/q-types.log"; printf 'pnpm run test:types -> exit 0 (0 projects)\n' > "$T/q-types0.log"
printf 'pnpm lint -> exit 0\npnpm exec tsc --noEmit -p tsconfig.spec.json -> exit 0 (0 projects)\n' > "$T/q-tsc0.log"
check "pr-steps quick records a type-check script's line counting its projects, and refuses 0 projects, under any command" "0 1 1" "$(git -C "$TCO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m qt; cd "$TCO" && bash "$R/bin/pr-steps" quick "$T/q-types.log" >/dev/null 2>&1; echo $?) $(cd "$TCO" && bash "$R/bin/pr-steps" quick "$T/q-types0.log" >/dev/null 2>&1; echo $?) $(cd "$TCO" && bash "$R/bin/pr-steps" quick "$T/q-tsc0.log" >/dev/null 2>&1; echo $?)"
printf 'pnpm exec biome ci test/discord-clone test-e2e.config.mjs -> exit 0 (36 files)\n' > "$T/q-files.log"; printf 'pnpm exec biome ci test/discord-clone test-e2e.config.mjs -> exit 0 (0 files)\n' > "$T/q-files0.log"; printf 'pnpm exec biome ci packages -> exit 0 (0 files)\n' > "$T/q-lint0.log"
for g in 'tests/hooks.sh .' 'VAR=x ./tests/hooks.sh .' 'netns-run ./tests/hooks.sh .' 'bash -x tests/hooks.sh .' '/bin/bash tests/hooks.sh .'; do printf '%s -> exit 0\n' "$g"; done > "$T/q-scripts.log"
check "pr-steps quick records a check naming test paths that counts its files, refuses 0 files, and asks a count of each test script however it's called" "0 1 1 5" "$(git -C "$TCO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m qf; cd "$TCO" && bash "$R/bin/pr-steps" quick "$T/q-files.log" >/dev/null 2>&1; echo $?) $(cd "$TCO" && bash "$R/bin/pr-steps" quick "$T/q-files0.log" >/dev/null 2>&1; echo $?) $(cd "$TCO" && bash "$R/bin/pr-steps" quick "$T/q-lint0.log" >/dev/null 2>&1; echo $?) $(n=0; while read -r l; do printf '%s\n' "$l" > "$T/q-one.log"; (cd "$TCO" && bash "$R/bin/pr-steps" quick "$T/q-one.log" >/dev/null 2>&1) || n=$((n+1)); done < "$T/q-scripts.log"; echo $n)"
printf 'pnpm test -> exit 0 (3 tests)\npnpm typecheck was not run: dependency unavailable\n' > "$T/q-unrun.log"
check "BLOCK: pr-steps quick on a log saying a gate was not run, on a line of its own" "1 1" "$(git -C "$TCO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m qu; cd "$TCO" && bash "$R/bin/pr-steps" quick "$T/q-unrun.log" 2>"$T/err" >/dev/null; echo $?) $(grep -c "says a gate didn't run" "$T/err")"
G='pnpm typecheck -> exit 0 (30 projects)\npnpm --filter @openagent/dashboard test -> exit 0 (1764 tests)\n'
printf "${G}Base 70490e389 was not run: no test failed on the head.\n" > "$T/q-base.log"
printf "${G}Machine note: the three tests that assert /^Tailscale is not installed on this computer/ fail the same way on main 70490e389.\n" > "$T/q-main.log"
printf "${G}Machine note: the tests asserting \`is not installed\` and 'cannot run' fail without tailscale.\n" > "$T/q-quoted.log"
printf "${G}typecheck not run: tsc missing\n" > "$T/q-tsc.log"; printf "${G}pnpm test not installed\n" > "$T/q-plain.log"; printf "${G}Base 70490e389 was checked; head typecheck not run: tsc missing\n" > "$T/q-baseclause.log"
printf "${G}Base 70490e389 was checked, but head typecheck not run: tsc missing\n" > "$T/q-basebut.log"; printf "${G}Base 70490e389 was checked but head typecheck not run\n" > "$T/q-basebare.log"
printf "${G}The tests' dependencies are not installed in the workers' images.\n" > "$T/q-possessive.log"
check "pr-steps quick records a log noting the base wasn't run, or quoting a test's message, and refuses a head gate not run in plain words (#180)" "0 0 0 1 1 1 1 1 1" "$(for f in base main quoted tsc plain baseclause possessive basebut basebare; do git -C "$TCO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m "q$f"; (cd "$TCO" && bash "$R/bin/pr-steps" quick "$T/q-$f.log" >/dev/null 2>&1; echo $?); done | xargs)"
TK2="$HOME/.mergeworthy/work/vike-3671"; CK="$TK2/vike"; mkdir -p "$TK2"
printf 'Tier: S, because one CI fix in one repo\n\n- [ ] Fix CI https://github.com/vikejs/vike/pull/3671\n' > "$TK2/scope.md"
git init -q -b fix-telefunc "$CK"; git -C "$CK" -c user.name=t -c user.email=t@t commit -q --allow-empty -m a; git -C "$CK" remote add upstream https://github.com/vikejs/vike.git
(cd "$CK" && bash "$R/bin/pr-steps" approach "$T/approach.md" >/dev/null)
printf '[{"name":"TypeScript","bucket":"fail"},{"name":"Examples Vue/Others (ubuntu-latest)","bucket":"fail"},{"name":"Lint","bucket":"pass"}]' > "$FX/pr_checks_https___github.com_vikejs_vike_pull_3671"
quick "$CK"
check "a PR only an open scope.md box links holds no push: its failing jobs aren't asked of this head" 0 "$(MERGEWORTHY_WATCHER=off bg 'git push https://github.com/nitedani-agent/vike.git HEAD:fix-telefunc' "$CK")"
mv "$FX/pr_checks_https___github.com_vikejs_vike_pull_3671" "$FX/pr_checks_https___github.com_vikejs_vike_pull_3675"
check "replay: a CI fix whose gate log doesn't run the failing jobs of the PR it updates: blocked, naming each failing one" "2 1 1 0" \
  "$(MERGEWORTHY_WATCHER=off bg 'git push https://github.com/nitedani-agent/vike.git HEAD:fix-telefunc' "$CK") $(grep -c '"TypeScript"' "$T/err") $(grep -c '"Examples Vue/Others (ubuntu-latest)"' "$T/err") $(grep -c '"Lint"' "$T/err")"
git -C "$CK" -c user.name=t -c user.email=t@t commit -q --allow-empty -m b
quick "$CK" $'TypeScript: pnpm exec tsc --noEmit -> exit 0\nExamples Vue/Others (ubuntu-latest): pnpm -C examples/vue test -> exit 0 (12 tests)\n'
check "the same push passes once its head's log runs each failing job" 0 "$(MERGEWORTHY_WATCHER=off bg 'git push https://github.com/nitedani-agent/vike.git HEAD:fix-telefunc' "$CK")"
rm "$FX/pr_checks_https___github.com_vikejs_vike_pull_3675"
echo "$T/nowatch" > "$HOME/.claude/gh-watch-dirs.txt"
check "replay: the same push with no watcher on vikejs/vike (or the fork): blocked, naming the repos" "2 1" "$(bg 'git push https://github.com/nitedani-agent/vike.git HEAD:fix-telefunc' "$CK") $(grep -c 'covers nitedani-agent/vike or vikejs/vike' "$T/err")"
bash -c 'exec -a gh-watch-daemon sleep 600' & FPID=$!; echo "$FPID" > "$TK2/gh-watch.pid"; echo vikejs/vike > "$TK2/repos.txt"; echo "$TK2" > "$HOME/.claude/gh-watch-dirs.txt"
check "a watcher of the checkout's work folder on the upstream repo covers it" 0 "$(bg 'git push https://github.com/nitedani-agent/vike.git HEAD:fix-telefunc' "$CK")"
# a known defect in the PR's own diff (defects-open.md) is in its live body's notes table before the next push or ready (#191)
PV='git push https://github.com/nitedani-agent/vike.git HEAD:fix-telefunc'; PB="$FX/repos_vikejs_vike_pulls_3675"
echo '- vikejs/vike#3675: the wrapped facts line starts with "·"' > "$TK2/defects-open.md"
body() { python3 -c 'import json,sys; print(json.dumps({"body": "Fixes it.\n\n| Note | Kind | Blocks merge | Next |\n|---|---|---|---|\n" + sys.argv[1]}))' "$1" > "$PB"; prhead "$CK" "$FX/pr_view_3675" https://github.com/vikejs/vike/pull/3675; }
body '| An unrelated bug | bug | yes | fixed in abc1234 |'
check "BLOCK: a push to a PR with an open defects-open.md line and no row for it in the body, naming the line; gh pr ready too" "2 1 2 1" \
  "$(bg "$PV" "$CK") $(grep -c 'the wrapped facts line starts with' "$T/err") $(bg 'gh pr ready 3675 -R vikejs/vike' "$CK") $(grep -c 'the wrapped facts line starts with' "$T/err")"
body '| The wrapped facts line starts with "·" at 390 px | limitation | no | nothing, because x |'
check "BLOCK: a row for it that isn't Kind bug, Blocks merge yes doesn't count" 2 "$(bg "$PV" "$CK")"
body '| The wrapped facts line starts with  "·" at 390 px | Bug | Yes | the next push |'
check "with the row in the body, the push passes and gh pr ready waits only for its records" "0 2 0" "$(bg "$PV" "$CK") $(bg 'gh pr ready 3675 -R vikejs/vike' "$CK") $(grep -c 'wrapped facts' "$T/err")"
echo 'vikejs/vike#3675: a | b crashes' > "$TK2/defects-open.md"
body '| A \| b crashes | bug | yes | fix |'
check "a Note with an escaped pipe matches its line; BLOCK: Blocks merge yesterday, or Kind bugfix, isn't the row (#197 Loop A 2)" "0 2 2" \
  "$(bg "$PV" "$CK") $(body '| a \| b crashes | bug | yesterday | fix |'; bg "$PV" "$CK") $(body '| a \| b crashes | bugfix | yes | fix |'; bg "$PV" "$CK")"
mkdir -p "$HOME/.mergeworthy/projects/vikejs"; printf '# vikejs/vike\n\nLanguage: hu\n' > "$HOME/.mergeworthy/projects/vikejs/vike.md"; echo 'vikejs/vike#3675: A sortörés hibás' > "$TK2/defects-open.md"
body '| A sortörés hibás | hiba | igen | javítás |'
check "under Language: hu, the row's kind and blocks-merge words are Hungarian, and so is the suggested row (#197 Loop B R2)" "0 2 1" \
  "$(bg "$PV" "$CK") $(body '| Más | hiba | igen | x |'; bg "$PV" "$CK") $(grep -c '| A sortörés hibás | hiba | igen | <Next> |' "$T/err")"
rm "$HOME/.mergeworthy/projects/vikejs/vike.md"
echo '- vikejs/vike#3675: the wrapped facts line starts with "·"' > "$TK2/defects-open.md"
rm "$PB"
check "BLOCK: a body gh can't read, with an open line, blocks the push" "2 1" "$(bg "$PV" "$CK") $(grep -c "couldn't read" "$T/err")"
echo '- fixed in abc1234: vikejs/vike#3675: the wrapped facts line starts with "·"' > "$TK2/defects-open.md"; echo 'vikejs/vike#9: another PR' >> "$TK2/defects-open.md"
check "a cleared line, and an open one naming another PR, hold neither the push nor ready's defects check" "0 0" "$(bg "$PV" "$CK") $(bg 'gh pr ready 3675 -R vikejs/vike' "$CK" >/dev/null; grep -c 'defects-open' "$T/err")"
rm "$TK2/defects-open.md"
sed -i 's/"isDraft": true/"isDraft": false/' "$FX/graphql"; mkdir -p "$HOME/.mergeworthy/projects/vikejs"  # the PR is out of draft; its head has only the quick record
check "BLOCK: a push to a ready PR whose head has no converge records" "2 1" "$(bg 'git push https://github.com/nitedani-agent/vike.git HEAD:fix-telefunc' "$CK") $(grep -c 'out of draft' "$T/err")"
printf '## Gates\n- `pnpm test`\n- Push: before gates\n' > "$HOME/.mergeworthy/projects/vikejs/vike.md"
check "the same push passes when the repo's project file says Push: before gates under ## Gates; gh pr ready still needs every record" "0 2 1" \
  "$(bg 'git push https://github.com/nitedani-agent/vike.git HEAD:fix-telefunc' "$CK") $(prhead "$CK" "$FX/pr_view_3675" https://github.com/vikejs/vike/pull/3675; bg 'gh pr ready 3675 -R vikejs/vike' "$CK") $(grep -c 'has no pr-steps verify' "$T/err")"
printf '## Gates ([ci.yml](https://example.invalid/ci.yml))\n- Push: before gates\n' > "$HOME/.mergeworthy/projects/vikejs/vike.md"
check "a ## Gates heading with its source after it opts in too" 0 "$(bg 'git push https://github.com/nitedani-agent/vike.git HEAD:fix-telefunc' "$CK")"
printf '## Agents\n- Push: before gates\n' > "$HOME/.mergeworthy/projects/vikejs/vike.md"
check "BLOCK: the line under another section opts nothing in" 2 "$(bg 'git push https://github.com/nitedani-agent/vike.git HEAD:fix-telefunc' "$CK")"
# two ready PRs of ours that change one file are checked merged before the second goes ready or takes a push (#188)
CH=$(git -C "$CK" rev-parse HEAD); for k in verify shape reverify fresh gates; do echo "$k $T/x 2026-11-15T00:00:00Z" >> "$HOME/.claude/pr-steps/$CH"; done
ul() { # the other PR's isDraft, base, head, one file and changedFiles: our open PRs on vikejs/vike, #3675 this one
  printf '[{"number":3675,"isDraft":false,"baseRefName":"main","headRefOid":"%s","files":[{"path":"a.ts"},{"path":"b.ts"}],"changedFiles":2},{"number":3680,"isDraft":%s,"baseRefName":"%s","headRefOid":"%s","files":[{"path":"%s"}],"changedFiles":%s}]' "$CH" "$@" > "$FX/pr_list_vikejs_vike"; }
prhead "$CK" "$FX/pr_view_3675" https://github.com/vikejs/vike/pull/3675; UR='gh pr ready 3675 -R vikejs/vike'; UP='git push https://github.com/nitedani-agent/vike.git HEAD:fix-telefunc'
ul false main b0b0b0b0 b.ts 1
check "BLOCK: gh pr ready and a push to a ready PR while another ready PR of ours changes one of its files, naming it and the file (#188)" "2 1 2" \
  "$(bg "$UR" "$CK") $(grep -c 'vikejs/vike#3680, also yours and ready, changes b.ts' "$T/err") $(bg "$UP" "$CK")"
check "BLOCK: gh pr ready with --undo=true then --undo=false is a ready, the last value winning: the overlap is named" "2 1" "$(bg "$UR --undo=true --undo=false" "$CK") $(grep -c 'vikejs/vike#3680, also yours and ready' "$T/err")"
echo "union $T/u.log 2026-11-15T00:00:00Z b0b0b0b0" >> "$HOME/.claude/pr-steps/$CH"
check "a union record on this head naming the other's head passes them; a new head on the other PR blocks again" "0 0 2" "$(bg "$UR" "$CK") $(bg "$UP" "$CK") $(ul false main c1c1c1c1 b.ts 1; bg "$UR" "$CK")"
# a push is checked with the union record and files of the head it publishes, not the checkout's
rec5() { for k in verify shape reverify fresh gates; do echo "$k $T/x 2026-11-15T00:00:00Z" >> "$HOME/.claude/pr-steps/$1"; done; }  # the five converge records on a commit
git -C "$CK" checkout -q -b other; git -C "$CK" -c user.name=t -c user.email=t@t commit -q --allow-empty -m o -m 'Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>'; quick "$CK"; rec5 "$(git -C "$CK" rev-parse HEAD)"; (cd "$CK" && bash "$R/bin/pr-steps" approach "$T/approach.md" >/dev/null); git -C "$CK" checkout -q fix-telefunc
ul false main b0b0b0b0 b.ts 1; UG='git push https://github.com/nitedani-agent/vike.git'
check "BLOCK: a push of another branch to a ready PR, while HEAD holds the union record, needs that branch's own, naming the other PR; with several refs, each PR is checked on the head pushed for it" "0 2 1 2 0" \
  "$(bg "$UG HEAD:fix-telefunc" "$CK") $(bg "$UG other:fix-telefunc" "$CK") $(grep -c 'vikejs/vike#3680, also yours and ready, changes b.ts' "$T/err") $(bg "$UG other:fix-telefunc HEAD:x2" "$CK") $(bg "$UG HEAD:fix-telefunc other:x2" "$CK")"
git -C "$CK" checkout -q -b bare; git -C "$CK" -c user.name=t -c user.email=t@t commit -q --allow-empty -m b -m 'Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>'; quick "$CK"; (cd "$CK" && bash "$R/bin/pr-steps" approach "$T/approach.md" >/dev/null); git -C "$CK" checkout -q fix-telefunc
ul false main c1c1c1c1 c.ts 1
check "BLOCK: a push of another branch to a ready PR is held to that branch's converge records, not HEAD's: none blocks, naming its commit; its own five pass" "2 1 0" \
  "$(bg "$UG bare:fix-telefunc" "$CK") $(grep -c "out of draft and its pushed commit $(git -C "$CK" rev-parse bare | cut -c1-10) has no pr-steps verify" "$T/err") $(rec5 "$(git -C "$CK" rev-parse bare)"; bg "$UG bare:fix-telefunc" "$CK")"
printf '[{"number":3680,"isDraft":false,"baseRefName":"main","headRefOid":"b0b0b0b0","files":[{"path":"b.ts"}],"changedFiles":1}]' > "$FX/pr_list_vikejs_vike"
PC="gh pr create -R vikejs/vike --base main --title \"\$(cat $T/title.md)\" --body-file $(gated ub3 'It breaks.')"
check "BLOCK: a gh pr create opening its PR ready, every record there, saying to open it as a draft; --draft passes" "2 1 0" "$(bg "$PC" "$CK") $(grep -c "opens it ready.*open it with --draft, then .gh pr ready <N>. from its checkout" "$T/err") $(bg "gh pr create --draft -R vikejs/vike --base main --title \"\$(cat $T/title.md)\" --body-file $(gated ub4 "$(printf '%s\n**State: draft** (my bug check is still running)\n\nIt breaks.' '<img src="https://github.com/claude.png" width="20" height="20" alt="Claude">')")" "$CK")"
ul false main c1c1c1c1 b.ts 1; sed -i 's/"baseRefName":"main"/"baseRefName":"dev"/' "$FX/pr_list_vikejs_vike"; sed -i 's/"isDraft":false,"baseRefName":"dev","headRefOid":"c1c1c1c1"/"isDraft":false,"baseRefName":"main","headRefOid":"c1c1c1c1"/' "$FX/pr_list_vikejs_vike"
echo '{"draft":false}' > "$PB"; prhead "$CK" "$FX/pr_view_3675" https://github.com/vikejs/vike/pull/3675
check "BLOCK: gh pr edit --base retargeting a ready PR from another checkout, naming its head" "2 1" "$(bg 'gh pr edit 3675 -R vikejs/vike --base main' "$GO") $(grep -c "https://github.com/vikejs/vike/pull/3675's head $(git -C "$CK" rev-parse --short=10 HEAD) ready" "$T/err")"
check "BLOCK: gh pr edit --base retargeting a ready PR onto the base of an overlapping ready one, naming it; onto its own base, or a draft PR, passes" "2 1 0 0" \
  "$(bg 'gh pr edit 3675 -R vikejs/vike --base main' "$CK") $(grep -c 'vikejs/vike#3680, also yours and ready, changes b.ts' "$T/err") $(bg 'gh pr edit 3675 -R vikejs/vike --base dev' "$CK") $(echo '{"draft":true}' > "$FX/repos_vikejs_vike_pulls_3675"; bg 'gh pr edit 3675 -R vikejs/vike --base main' "$CK")"
rm "$PB"
check "no shared file, the other a draft or on another base: passes; the list is of our own open PRs" "0 0 0 1" \
  "$(ul false main c1c1c1c1 c.ts 1; bg "$UR" "$CK") $(ul true main c1c1c1c1 b.ts 1; bg "$UR" "$CK") $(ul false dev c1c1c1c1 b.ts 1; GH_STUB_ARGS="$T/ul.args" bg "$UR" "$CK") $(grep -c 'pr list -R vikejs/vike --author @me --state open' "$T/ul.args")"
check "BLOCK: a file list GitHub cut counts as shared; gh failing to list blocks, asking to retry" "2 2 1" "$(ul false main c1c1c1c1 z.ts 5; bg "$UR" "$CK") $(GH_STUB_403=1 bg "$UR" "$CK") $(grep -c 'retry once gh answers' "$T/err")"
# the local diff is from the base of the remote naming the PR's repo, not from a stale fork/main sorting first (#340)
git -C "$CK" checkout -q -b moved; echo c > "$CK/c.ts"; git -C "$CK" add c.ts; git -C "$CK" -c user.name=t -c user.email=t@t commit -q -m 'main moves'; git -C "$CK" update-ref refs/remotes/upstream/main HEAD
git -C "$CK" remote add fork https://github.com/nitedani-agent/vike.git; git -C "$CK" update-ref refs/remotes/fork/main fix-telefunc
git -C "$CK" -c user.name=t -c user.email=t@t commit -q --allow-empty -m m -m 'Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>'; quick "$CK"; rec5 "$(git -C "$CK" rev-parse HEAD)"; (cd "$CK" && bash "$R/bin/pr-steps" approach "$T/approach.md" >/dev/null); git -C "$CK" checkout -q fix-telefunc
check "a ready PR changing a file only a stale fork/main lacks, sorting before upstream (the PR's repo), shares nothing with this one (#340)" 0 "$(ul false main c1c1c1c1 c.ts 1; bg "$UG moved:fix-telefunc" "$CK")"
git -C "$CK" remote remove fork; git -C "$CK" update-ref -d refs/remotes/upstream/main
ul false main c1c1c1c1 b.ts 1; sed -i 's/"isDraft": false/"isDraft": true/' "$FX/graphql"
check "a push to a draft PR passes beside an overlapping ready one" 0 "$(bg "$UP" "$CK")"
rm "$FX/pr_list_vikejs_vike" "$FX/pr_view_3675"
# pr-steps union: a merge holding both heads and the base, with green quick gates; or the two heads' textual conflict
U="$T/union"; git init -q -b main "$U"; printf 'a\n' > "$U/a"; printf 'b\n' > "$U/b"; git -C "$U" add a b; git -C "$U" -c user.name=t -c user.email=t@t commit -qm base; UB=$(git -C "$U" rev-parse HEAD)
uc() { git -C "$U" checkout -q -b "$1" main; printf '%s\n' "$1" >> "$U/$2"; git -C "$U" -c user.name=t -c user.email=t@t commit -qam "$1"; git -C "$U" rev-parse HEAD; }
UX=$(uc x a); UY=$(uc y b); UZ=$(uc z a); git -C "$U" checkout -q --detach x; git -C "$U" -c user.name=t -c user.email=t@t merge -q --no-edit y
ups() { (cd "$U" && bash "$R/bin/pr-steps" union "$@" >/dev/null 2>"$T/err"; echo $?); }
printf 'Union: o/r#1@%s + #2@%s on main@%s\npnpm test -> exit 0 (3 tests)\n' "${UX:0:10}" "${UY:0:10}" "${UB:0:10}" > "$T/u1.log"; cp "$T/u1.log" "$T/u2.log"
printf 'Union: o/r#1@%s + #2@%s on main@%s\npnpm test -> exit 1 (3 tests)\n' "$UX" "$UY" "$UB" > "$T/u3.log"
check "pr-steps union records a green merge of both heads on each head's file, naming the other; BLOCK: a red gate, a HEAD lacking one head" "1 0 1 1 1" \
  "$(ups "$T/u3.log") $(ups "$T/u1.log") $(grep -c "^union $T/u1.log .* $UY\$" "$HOME/.claude/pr-steps/$UX") $(grep -c "^union $T/u1.log .* $UX\$" "$HOME/.claude/pr-steps/$UY") $(git -C "$U" checkout -q x; ups "$T/u2.log")"
check "pr-steps union --conflict records two heads that conflict, refuses two that merge cleanly" "0 1 1" "$(ups --conflict "$UZ") $(grep -c "^union conflict .* $UZ\$" "$HOME/.claude/pr-steps/$UX") $(ups --conflict "$UY")"
rm -r "$HOME/.mergeworthy/projects/vikejs"; gql nitedani-agent nitedani-agent https://github.com/vikejs/vike/pull/3675
check "a push the guard passes records the head it publishes, pending until it ends (own_actions); one it blocks records nothing" "2 0 PUSHED_HEADS $(git -C "$CK" rev-parse HEAD)|" \
  "$(OWN_PENDING="$T/own-pp" bg 'git push --all https://github.com/nitedani-agent/vike.git' "$CK") $(OWN_PENDING="$T/own-pp" bg 'git push https://github.com/nitedani-agent/vike.git HEAD:fix-telefunc' "$CK") $(cut -d' ' -f3- "$T/own-pp" | tr '\n' '|')"
check "a close the guard passes records its thread as closed, pending until it ends; one it blocks, or whose thread it can't tell, records nothing" "2 0 0 0 CLOSED_THREADS o/r#7 closed|CLOSED_THREADS o/r#9 closed|" \
  "$(OWN_PENDING="$T/own-cl" bg 'gh pr close 8 -R o/r --comment bye' "$CK") $(OWN_PENDING="$T/own-cl" bg 'gh issue close 7 -R o/r' "$CK") $(OWN_PENDING="$T/own-cl" bg 'gh pr close https://github.com/o/r/pull/9' "$CK") $(OWN_PENDING="$T/own-cl" bg 'gh pr close' "$CK") $(cut -d' ' -f3- "$T/own-cl" | tr '\n' '|')"
pbr() { # hook event, tool_use_id, command: post-bash-register as that command ends
  python3 -c 'import json,sys; print(json.dumps({"hook_event_name":sys.argv[1],"tool_name":"Bash","tool_use_id":sys.argv[2],"tool_input":{"command":sys.argv[3]},"tool_response":{"stdout":"","stderr":"","interrupted":False},"cwd":sys.argv[4]}))' "$1" "$2" "$3" "$CK" \
    | OWN_PENDING="$T/own-ps" CLOSED_THREADS="$T/own-cs" python3 "$R/hooks/post-bash-register.py" >/dev/null 2>&1; echo $?; }
pbg() { python3 -c 'import json,sys; print(json.dumps({"tool_use_id":sys.argv[1],"tool_input":{"command":sys.argv[2]},"cwd":sys.argv[3]}))' "$1" "$2" "$CK" | OWN_PENDING="$T/own-ps" python3 "$R/hooks/pre-bash-guard.py" 2>/dev/null; echo $?; }
check "a recorded close is its own only once its command succeeded: the failed one (false && gh issue close) goes, the one that succeeded stays, none left pending" "0 0 0 0 o/r#5 closed| 0" \
  "$(pbg tu-1 'false && gh issue close 7 -R o/r') $(pbr PostToolUseFailure tu-1 'false && gh issue close 7 -R o/r') $(pbg tu-2 'gh issue close 5 -R o/r') $(pbr PostToolUse tu-2 'gh issue close 5 -R o/r') $(tr '\n' '|' < "$T/own-cs") $(grep -c . "$T/own-ps")"
# two tasks' work folders, one watched by session sess-a: its events wake that session alone, so a session acting from the other folder needs a watcher of its own
printf 'vikejs/vike\ngitlab.com/ns/proj\n' > "$TK2/repos.txt"; echo sess-a > "$TK2/session"
TK4="$HOME/.mergeworthy/work/vike-other"; CK4="$TK4/vike"; mkdir -p "$TK4"; printf 'Tier: S, because one fix\n\n- [ ] Fix it https://github.com/vikejs/vike/issues/1\n' > "$TK4/scope.md"
git init -q -b fix-telefunc "$CK4"; git -C "$CK4" -c user.name=t -c user.email=t@t commit -q --allow-empty -m a; git -C "$CK4" remote add upstream https://github.com/vikejs/vike.git; quick "$CK4"; (cd "$CK4" && bash "$R/bin/pr-steps" approach "$T/approach.md" >/dev/null)
bgs() { # session command cwd: pre-bash-guard's exit code, its message in $T/err
  python3 -c 'import json,sys; print(json.dumps({"session_id":sys.argv[1],"tool_input":{"command":sys.argv[2]},"cwd":sys.argv[3]}))' "$@" | python3 "$R/hooks/pre-bash-guard.py" 2>"$T/err"; echo $?; }
unwatched() { bgs "$@" >/dev/null; grep -c 'no running watcher' "$T/err"; }
PUSH='git push https://github.com/nitedani-agent/vike.git HEAD:fix-telefunc'
PRC="gh pr create --repo vikejs/vike --draft --title \"\$(cat $TK4/drafts/title.md)\" --body-file $TK4/drafts/pr.md"
MRC='glab mr create --draft -R gitlab.com/ns/proj --title x'
check "BLOCK: a push from a work folder another session's watcher doesn't watch, naming the folder to watch; a PR and an MR from there pass: post-bash-register starts its watcher" "2 1 0 0" \
  "$(bgs sess-b "$PUSH" "$CK4") $(grep -c "gh-watch-start $TK4 " "$T/err") $(unwatched sess-b "$PRC" "$CK4") $(unwatched sess-b "$MRC" "$CK4")"
check "the same from the watched work folder pass, whichever session acts there" "0 0 0" "$(bgs sess-b "$PUSH" "$CK") $(unwatched sess-b "$PRC" "$CK") $(unwatched sess-b "$MRC" "$CK")"
check "a variable a subshell sets stays inside it: a cd to it after the subshell goes where the line set it before, a watched folder" 0 "$(bgs sess-b "WD=$CK; (WD=$CK4); cd \$WD && $PUSH" "$T")"
check "a cd to an absolute path, written out or from a variable the line set, makes the dir known again after cd -: a push in the watched folder passes" "0 0" \
  "$(bgs sess-b "cd -; cd $CK && $PUSH" "$T") $(bgs sess-b "cd -; WD=$CK; cd \$WD && $PUSH" "$T")"
check "BLOCK: a push after a subshell's cd and push is checked in the session's dir, an unwatched work folder, naming it" "2 1" "$(bgs sess-b "(cd $CK && $PUSH); $PUSH" "$CK4") $(grep -c "gh-watch-start $TK4 " "$T/err")"
check "outside any work folder, only the session's own watcher counts" "0 1" "$(unwatched sess-a "$MRC" "$T") $(unwatched sess-b "$MRC" "$T")"
oreg() { # session cwd command: the thread post-bash-register adds to the watched folder
  python3 -c 'import json,sys; print(json.dumps({"session_id":sys.argv[1],"cwd":sys.argv[2],"tool_input":{"command":sys.argv[3]},"tool_response":{"stdout":"https://github.com/vikejs/vike/pull/9"}}))' "$@" \
    | python3 "$R/hooks/post-bash-register.py" 2>"$T/err"; echo "$?:$(cat "$TK2/threads.txt" 2>/dev/null || echo none)"; rm -f "$TK2/threads.txt" "$TK4/threads.txt"; }
check "a PR opened from the unwatched folder joins no other session's watcher but starts its own folder's, as this session's, saying to arm the Monitor; from the watched one (after a cd, to a variable too), it joins its watcher" \
  "2:none sess-b $TK4 vikejs/vike 9 1|0:vikejs/vike 9|0:vikejs/vike 9|0:vikejs/vike 9" \
  "$(oreg sess-b "$CK4" "$PRC") $(cat "$T/started") $(grep -c 'Arm a Monitor' "$T/err")|$(oreg sess-b "$CK" "$PRC")|$(oreg sess-b "$T" "cd $CK && $PRC")|$(oreg sess-b "$T" "D=$CK; cd \"\$D\" && $PRC")"
# an issue opened through the API from that folder starts its watcher too, in each form need_home lets through; a form whose repo can't be
# told, or a host no watcher reads, is refused there as before
areg() { # command stdout: post-bash-register from the unwatched folder, then the start it made
  : > "$T/started"; python3 -c 'import json,sys; print(json.dumps({"session_id":"sess-b","cwd":sys.argv[1],"tool_input":{"command":sys.argv[2]},"tool_response":{"stdout":sys.argv[3]}}))' "$CK4" "$1" "$2" \
    | python3 "$R/hooks/post-bash-register.py" 2>/dev/null; echo "$?:$(cat "$T/started")"; rm -f "$TK4/threads.txt"; }
check "an issue opened through the API from a work folder with no watcher starts it: a full-URL gh api, a glab api; {owner}/{repo} from a GH_REPO= prefix is no plain create and starts none" \
  "2:sess-b $TK4 vikejs/vike 9|2:|2:sess-b $TK4 gitlab.com/ns/proj 9" \
  "$(areg "gh api https://api.github.com/repos/vikejs/vike/issues -f title=x -F body=@$T/na.md" https://github.com/vikejs/vike/issues/9)|$(areg "GH_REPO=vikejs/vike gh api 'repos/{owner}/{repo}/issues' -f title=x -F body=@$T/na.md" https://github.com/vikejs/vike/issues/9)|$(areg 'glab api projects/ns%2Fproj/issues -X POST -f title=x' https://gitlab.com/ns/proj/-/issues/9)"
check "an API create whose new thread's body links another thread of the repo starts the watcher for the created one only (glab api, gh api, the body before the URL)" \
  "2:sess-b $TK4 gitlab.com/ns/proj 9|2:sess-b $TK4 vikejs/vike 9|2:sess-b $TK4 vikejs/vike 9" \
  "$(areg 'glab api projects/ns%2Fproj/issues -X POST -f title=x' '{"iid":9,"web_url":"https://gitlab.com/ns/proj/-/issues/9","description":"Follows https://gitlab.com/ns/proj/-/issues/3"}')|$(areg "gh api https://api.github.com/repos/vikejs/vike/issues -f title=x -F body=@$T/na.md" '{"number":9,"html_url":"https://github.com/vikejs/vike/issues/9","body":"Follows https://github.com/vikejs/vike/issues/3"}')|$(areg "gh api https://api.github.com/repos/vikejs/vike/issues -f title=x -F body=@$T/na.md" '{"body":"Follows https://github.com/vikejs/vike/issues/3","html_url":"https://github.com/vikejs/vike/issues/9"}')"
check "an API create whose body links a thread of the other kind with its number starts the watcher for the created one only: GitLab issue 9 linking MR !9, MR !9 linking issue 9, GitHub issue 9 linking PR 9" \
  "2:sess-b $TK4 gitlab.com/ns/proj 9|2:sess-b $TK4 gitlab.com/ns/proj !9|2:sess-b $TK4 vikejs/vike 9" \
  "$(areg 'glab api projects/ns%2Fproj/issues -X POST -f title=x' '{"iid":9,"web_url":"https://gitlab.com/ns/proj/-/issues/9","description":"Follows https://gitlab.com/ns/proj/-/merge_requests/9"}')|$(areg 'glab api projects/ns%2Fproj/merge_requests -X POST -f title=x -f source_branch=a -f target_branch=main' '{"iid":9,"web_url":"https://gitlab.com/ns/proj/-/merge_requests/9","description":"Fixes https://gitlab.com/ns/proj/-/issues/9"}')|$(areg "gh api https://api.github.com/repos/vikejs/vike/issues -f title=x -F body=@$T/na.md" '{"number":9,"html_url":"https://github.com/vikejs/vike/issues/9","body":"Follows https://github.com/vikejs/vike/pull/9"}')"
printf '%s\nIt breaks.\n' '<img src="https://github.com/claude.png" width="20" height="20" alt="Claude">' > "$T/h1.md"; sha256sum "$T/h1.md" | cut -d' ' -f1 > "$T/h1.md.gate"
GI="gh api https://api.github.com/repos/vikejs/vike/issues -f title=x -F body=@$T/h1.md"
drops() { for c in "$GI --jq .number" "$GI -q .number" "$GI --silent" "$GI > $T/out.json" "$GI | cat" "$PRC --web"; do
  printf '%s %s ' "$(bgs sess-b "$c" "$CK4")" "$(grep -c 'only a plain create starts its work folder' "$T/err")"; done | xargs; }
check "BLOCK: from that folder, a create whose output can't carry the new thread's URL (--jq, -q, --silent, a redirect, a pipe; gh pr create --web), saying what a plain create is; with none, it passes" \
  "2 1 2 1 2 1 2 1 2 1 2 1 0" "$(drops) $(bgs sess-b "$GI" "$CK4")"
check "BLOCK: from that folder, an API create on a host no watcher reads or by a project's numeric id, as before" "2 1 2 1" \
  "$(bgs sess-b "gh api https://github.example.com/api/v3/repos/o/r/issues -f title=x -F body=@$T/na.md" "$CK4") $(grep -c 'no running watcher of this task or session covers github.example.com/o/r' "$T/err") $(bgs sess-b 'glab api projects/123/issues -X POST -f title=x' "$CK4") $(grep -c "can't tell which repo this acts on" "$T/err")"
# the steward's watcher, whose session file names the session, wakes it only for a new mergeworthy issue: a PR opened while the task's
# own folder has no watcher (it retired) starts that one instead (nitedani/mergeworthy#67, #68), and outside a work folder it covers nothing
SWD="$HOME/.mergeworthy/work/steward"; mkdir -p "$SWD"; echo "$FPID" > "$SWD/gh-watch.pid"; echo sess-s > "$SWD/session"; printf 'vikejs/vike\ngitlab.com/ns/proj\n' > "$SWD/repos.txt"; echo "$SWD" >> "$HOME/.claude/gh-watch-dirs.txt"; : > "$T/started"
check "a PR from a work folder whose watcher retired starts that folder's watcher, not the steward's that names the session; outside a work folder the steward's covers nothing" \
  "2:none sess-s $TK4 vikejs/vike 9 none 1" "$(oreg sess-s "$CK4" "$PRC") $(cat "$T/started") $(cat "$SWD/threads.txt" 2>/dev/null || echo none) $(unwatched sess-s "$MRC" "$T")"
# a PR the steward opens from a worktree in its folder joins the folder's live dir, whose watcher answers like any; the folder only logs
sreg() { : > "$T/started"; python3 -c 'import json,sys; print(json.dumps({"session_id":"sess-s","cwd":sys.argv[1],"tool_input":{"command":sys.argv[2]},"tool_response":{"stdout":"https://github.com/vikejs/vike/pull/9"}}))' "$SWD/wt" "$PRC" \
    | python3 "$R/hooks/post-bash-register.py" 2>/dev/null; echo "$?:$(cat "$SWD/live/threads.txt" 2>/dev/null || echo none):$(cat "$SWD/threads.txt" 2>/dev/null || echo none):$(cat "$T/started")"; rm -f "$SWD/live/threads.txt"; }
mkdir -p "$SWD/wt" "$SWD/live"; a=$(sreg); echo "$FPID" > "$SWD/live/gh-watch.pid"; echo "$SWD/live" >> "$HOME/.claude/gh-watch-dirs.txt"
check "a PR from a worktree in the steward's folder starts its live dir's watcher, or joins it while it runs, not the folder's" "2:vikejs/vike 9:none:sess-s $SWD/live vikejs/vike 9|0:vikejs/vike 9:none:" "$a|$(sreg)"
check "BLOCK: that PR's create with its output filtered (no URL) joins no watcher, naming the live dir to register it in" "2:none:none:1" \
  "$(python3 -c 'import json,sys; print(json.dumps({"session_id":"sess-s","cwd":sys.argv[1],"tool_input":{"command":sys.argv[2]},"tool_response":{"stdout":"  - Event subscriptions are in preview"}}))' "$SWD/wt" "$PRC 2>&1 | tail -1" \
    | python3 "$R/hooks/post-bash-register.py" 2>"$T/err"; echo "$?:$(cat "$SWD/live/threads.txt" 2>/dev/null || echo none):$(cat "$SWD/threads.txt" 2>/dev/null || echo none):$(grep -c "run \`gh-watch-start $SWD/live vikejs/vike <N>\`" "$T/err")")"
# the push that follows is checked against the same watcher: the live dir's covers it, the quiet folder's doesn't
printf 'Tier: S, because one fix\n\n- [ ] Fix it https://github.com/vikejs/vike/issues/1\n' > "$SWD/scope.md"; : > "$SWD/repos.txt"
git init -q -b fix-telefunc "$SWD/wt"; git -C "$SWD/wt" -c user.name=t -c user.email=t@t commit -q --allow-empty -m a; git -C "$SWD/wt" remote add upstream https://github.com/vikejs/vike.git; quick "$SWD/wt"; (cd "$SWD/wt" && bash "$R/bin/pr-steps" approach "$T/approach.md" >/dev/null)
echo 'vikejs/vike 9' > "$SWD/threads.txt"; b=$(bgs sess-s "$PUSH" "$SWD/wt") be=$(grep -c "gh-watch-start $SWD/live " "$T/err"); echo 'vikejs/vike 9' > "$SWD/live/threads.txt"
check "a push from a worktree in the steward's folder passes while its live dir watches the PR; with only the folder listing it, blocked, naming the live dir" "0 2 1" \
  "$(bgs sess-s "$PUSH" "$SWD/wt") $b $be"
rm -f "$SWD/live/threads.txt" "$SWD/threads.txt"
rm -r "$SWD"; sed -i "\|^$SWD\(/live\)\?\$|d" "$HOME/.claude/gh-watch-dirs.txt"
# two MRs opened in one command from two work folders: the second folder needs its own watcher
TWO="cd $CK; $MRC; cd $CK4; $MRC"
check "BLOCK: two MRs from two work folders in one command while the second folder has no watcher: post-bash-register can't tell which folder each joins" "2 1" \
  "$(bgs sess-b "$TWO" "$T") $(grep -c 'only a plain create starts its work folder' "$T/err")"
# only a plain create passes without a running watcher: a create in a redirected group, or beside a note in another folder, doesn't
GIC='glab issue create -R gitlab.com/ns/proj --title x'; H2="$GIC; cd $CK; glab issue note 1 -R gitlab.com/ns/proj --message done"
check "BLOCK: from a work folder with no watcher, a create in a brace group redirected to a file, one beside a note, one after echo &&, in \$(...) or backgrounded; alone it passes" \
  "2 2 2 2 2 0" "$(bgs sess-b "{ $GIC; } > $T/out" "$CK4") $(bgs sess-b "$H2" "$CK4") $(bgs sess-b "echo x && $GIC" "$CK4") $(bgs sess-b "echo \$($GIC)" "$CK4") $(bgs sess-b "$GIC &" "$CK4") $(bgs sess-b "$GIC" "$CK4")"
check "a create after cd to the work folder's checkout by absolute path (cd /abs &&, twice, cd /abs 2>/dev/null &&) is plain: it passes; after a relative cd, a computed one, true &&, cd /abs ||, or with its output redirected, it doesn't" \
  "0 0 0 2 2 2 2 2" "$(bgs sess-b "cd $CK4 && $GIC" "$T") $(bgs sess-b "cd $T && cd $CK4 && $GIC" "$T") $(bgs sess-b "cd $CK4 2>/dev/null && $GIC" "$T") $(bgs sess-b "cd vike && $GIC" "$TK4") $(X=$CK4 bgs sess-b "cd \$X && $GIC" "$T") $(bgs sess-b "true && $GIC" "$CK4") $(bgs sess-b "cd $CK4 || $GIC" "$T") $(bgs sess-b "cd $CK4 && $GIC > $T/out" "$T")"
check "BLOCK: from a work folder with no watcher, a create after exec > file (its output goes to the file), after an assignment, before or after another command" "2 2 2 2 1" \
  "$(bgs sess-b "exec > $T/create.log; $GIC" "$CK4") $(bgs sess-b "FOO=1 $MRC" "$CK4") $(bgs sess-b "$MRC; echo done" "$CK4") $(bgs sess-b "echo x; $MRC" "$CK4") $(grep -c 'only a plain create starts its work folder' "$T/err")"
check "BLOCK: from a work folder with no watcher, a create after a cd whose redirect runs another create (\$(…) in its target), after cd > file, with a backtick or a \$(…) other than cat in an argument, or reading a heredoc" "2 2 2 2 2 1" \
  "$(bgs sess-b "cd $CK4 > \"\$($GIC)\" && $GIC" "$T") $(bgs sess-b "cd $CK4 > $T/out && $MRC" "$T") $(bgs sess-b "glab mr create --draft -R gitlab.com/ns/proj --title \`echo x\`" "$CK4") $(bgs sess-b "glab mr create --draft -R gitlab.com/ns/proj --title \"\$(echo x)\"" "$CK4") $(bgs sess-b "$(printf 'glab mr create --draft -R gitlab.com/ns/proj --title x --description-file - <<EOF\nBody.\nEOF')" "$CK4") $(grep -c 'only a plain create starts its work folder' "$T/err")"
# a plain create's exemption holds only on the host the watcher reads, however gh or glab is pointed elsewhere
GHE="gh api repos/vikejs/vike/issues -f title=x -F body=@$T/h1.md"; GHI="gh issue create --title x --body-file $T/h1.md"
check "BLOCK: from a work folder with no watcher, a create on another host: gh api --hostname, gh -R HOST/OWNER/REPO, a GH_REPO or GH_HOST naming it, glab -R HOST/PATH or its URL, GITLAB_HOST or GL_HOST, glab api --hostname" "2 2 2 2 2 2 2 2 2 1" \
  "$(bgs sess-b "gh api --hostname github.example.com repos/vikejs/vike/issues -f title=x -F body=@$T/h1.md" "$CK4") $(bgs sess-b "gh issue create -R github.example.com/vikejs/vike --title x --body-file $T/h1.md" "$CK4") $(GH_REPO=github.example.com/vikejs/vike bgs sess-b "$GHI" "$CK4") $(GH_HOST=github.example.com bgs sess-b "$GHE" "$CK4") $(bgs sess-b 'glab issue create -R gitlab.example.com/ns/proj --title x' "$CK4") $(bgs sess-b 'glab issue create -R https://gitlab.example.com/ns/proj --title x' "$CK4") $(GITLAB_HOST=gitlab.example.com bgs sess-b 'glab issue create -R ns/proj --title x' "$CK4") $(GL_HOST=gitlab.example.com bgs sess-b 'glab issue create -R ns/proj --title x' "$CK4") $(bgs sess-b 'glab api --hostname gitlab.example.com projects/ns%2Fproj/issues -X POST -f title=x' "$CK4") $(grep -c 'only a plain create starts its work folder' "$T/err")"
check "BLOCK: a public host in one signal and another host in a second: GH_REPO github.com with GH_HOST another (round 6), --hostname github.com with GH_HOST another, glab -R gitlab.com with GITLAB_HOST another, two --hostname" "2 2 2 2 1" \
  "$(GH_REPO=github.com/vikejs/vike GH_HOST=github.example.com bgs sess-b "$GHE" "$CK4") $(GH_HOST=github.example.com bgs sess-b "gh api --hostname github.com repos/vikejs/vike/issues -f title=x -F body=@$T/h1.md" "$CK4") $(GITLAB_HOST=gitlab.example.com bgs sess-b "$GIC" "$CK4") $(bgs sess-b "gh api --hostname github.com --hostname github.example.com repos/vikejs/vike/issues -f title=x -F body=@$T/h1.md" "$CK4") $(grep -c 'only a plain create starts its work folder' "$T/err")"
check "every signal naming the public host passes: GH_REPO github.com with GH_HOST github.com, GITLAB_HOST and GL_HOST gitlab.com with glab -R gitlab.com" "0 0" \
  "$(GH_REPO=github.com/vikejs/vike GH_HOST=github.com bgs sess-b "$GHE" "$CK4") $(GITLAB_HOST=gitlab.com GL_HOST=https://gitlab.com bgs sess-b "$GIC" "$CK4")"
check "the same creates on github.com and gitlab.com pass: gh api, with --hostname github.com, gh -R OWNER/REPO and github.com/OWNER/REPO, glab -R PATH and gitlab.com/PATH" "0 0 0 0 0 0" \
  "$(bgs sess-b "$GHE" "$CK4") $(bgs sess-b "gh api --hostname github.com repos/vikejs/vike/issues -f title=x -F body=@$T/h1.md" "$CK4") $(bgs sess-b "gh issue create -R vikejs/vike --title x --body-file $T/h1.md" "$CK4") $(bgs sess-b "gh issue create -R github.com/vikejs/vike --title x --body-file $T/h1.md" "$CK4") $(bgs sess-b 'glab issue create -R ns/proj --title x' "$CK4") $(bgs sess-b "$GIC" "$CK4")"
check "a create alone, after cd /abs &&, with 2>&1 or with --title \"\$(cat <file>)\" passes and starts the folder's watcher; after exec > file it starts none, saying to register it" \
  "0 0 0 0|2:sess-b $TK4 vikejs/vike 9|2:sess-b $TK4 vikejs/vike 9|2:sess-b $TK4 vikejs/vike 9|2:" \
  "$(bgs sess-b "$MRC" "$CK4") $(bgs sess-b "cd $CK4 && $MRC" "$T") $(bgs sess-b "$MRC 2>&1" "$CK4") $(bgs sess-b "glab mr create --draft -R gitlab.com/ns/proj --title \"\$(cat $T/h1.md)\"" "$CK4")|$(areg "$PRC" https://github.com/vikejs/vike/pull/9)|$(areg "cd $CK4 && $PRC" https://github.com/vikejs/vike/pull/9)|$(areg "$PRC 2>&1" https://github.com/vikejs/vike/pull/9)|$(areg "exec > $T/create.log; $GIC" '')"
check "a create whose repository names the host (-R github.com/OWNER/REPO, --repo with its URL, --repo=) starts the folder's watcher as -R OWNER/REPO does" \
  "2:sess-b $TK4 vikejs/vike 9|2:sess-b $TK4 vikejs/vike 9|2:sess-b $TK4 vikejs/vike 9|2:sess-b $TK4 vikejs/vike 9" \
  "$(for r in '-R vikejs/vike' '-R github.com/vikejs/vike' '--repo https://github.com/vikejs/vike' '--repo=github.com/vikejs/vike'; do areg "gh issue create $r --title x --body-file $T/h1.md" https://github.com/vikejs/vike/issues/9; done | paste -sd'|')"
check "post-bash-register starts the folder's watcher for cd /abs && a create" "2:sess-b $TK4 gitlab.com/ns/proj 9" \
  "$(: > "$T/started"; python3 -c 'import json,sys; print(json.dumps({"session_id":"sess-b","cwd":sys.argv[1],"tool_input":{"command":sys.argv[2]},"tool_response":{"stdout":"https://gitlab.com/ns/proj/-/issues/9"}}))' "$T" "cd $CK4 && $GIC" | python3 "$R/hooks/post-bash-register.py" 2>/dev/null; echo "$?:$(cat "$T/started")"; rm -f "$TK4/threads.txt")"
check "post-bash-register starts the folder's watcher for a plain create only: the create beside a note starts none; a note alone neither, saying to start it" "2:sess-b $TK4 gitlab.com/ns/proj 9|2:|1" \
  "$(areg "$GIC" https://gitlab.com/ns/proj/-/issues/9)|$(areg "$H2" "$(printf 'https://gitlab.com/ns/proj/-/issues/9\nhttps://gitlab.com/ns/proj/-/issues/1#note_2')")|$(python3 -c 'import json,sys; print(json.dumps({"session_id":"sess-b","cwd":sys.argv[1],"tool_input":{"command":sys.argv[2]},"tool_response":{"stdout":"https://gitlab.com/ns/proj/-/issues/9"}}))' "$CK4" 'glab issue note 9 -R gitlab.com/ns/proj --message x' | python3 "$R/hooks/post-bash-register.py" 2>&1 >/dev/null | grep -c "isn't running, so gitlab.com/ns/proj 9 joined none")"
check "BLOCK: an MR where the dir can't be told (cd -, a cd to an unset variable, a cd in a branch or a function), saying to cd to an absolute path" "2 2 2 2 1" \
  "$(bgs sess-b "cd $CK; $MRC; cd -; $MRC" "$CK4") $(bgs sess-b "cd \"\$NOWHERE\" && $MRC" "$CK") $(bgs sess-b "if true; then cd $CK4; fi; $MRC" "$CK") $(bgs sess-b "f() { cd $CK; }; $MRC" "$CK") $(grep -c 'cd to an absolute path first' "$T/err")"
check "BLOCK: an MR where the dir can't be told names the command that lost it" "2 1" "$(bgs sess-b "cd $CK; cd -; $MRC" "$CK4") $(grep -cF "can't tell which dir this command runs in (after \`cd -\`)" "$T/err")"
check "a cd in a subshell, a background job or bash -c never reaches what follows: the MR after it runs in the session's dir" "0 0 0" "$(bgs sess-b "(cd $CK4); $MRC" "$CK") $(bgs sess-b "cd $CK4 && sleep 1 & $MRC" "$CK") $(bgs sess-b "bash -c 'cd $CK4'; $MRC" "$CK")"
check "BLOCK: a push after a cd in a branch, or in a loop to a relative dir, can't tell its checkout" "2 2 1" \
  "$(bgs sess-b "if true; then cd $CK; fi; $PUSH" "$CK") $(bgs sess-b "for d in a b; do cd \$d; $PUSH; done" "$CK") $(grep -c "can't tell which" "$T/err")"
check "a redirect on cd or pushd (pushd x >/dev/null, cd x 2>/dev/null) and cd \$(git rev-parse --show-toplevel) leave the dir known: an MR in the watched folder passes" "0 0 0 0" \
  "$(bgs sess-b "pushd $CK >/dev/null && $MRC" "$CK") $(bgs sess-b "pushd $CK >/dev/null; $MRC; popd >/dev/null" "$CK") $(bgs sess-b "cd $CK 2>/dev/null && $MRC" "$CK") $(bgs sess-b "cd \$(git rev-parse --show-toplevel) && $MRC" "$CK")"
echo "$FPID" > "$TK4/gh-watch.pid"; echo gitlab.com/ns/proj > "$TK4/repos.txt"; echo "$TK4" >> "$HOME/.claude/gh-watch-dirs.txt"
check "the same passes once each folder has its watcher" 0 "$(bgs sess-b "$TWO" "$T")"
treg() { # stdout [command [cwd]]: post-bash-register on the command ($TWO, from $T), then exit code|the first folder's threads|the second's
  python3 -c 'import json,sys; print(json.dumps({"session_id":"sess-b","cwd":sys.argv[1],"tool_input":{"command":sys.argv[2]},"tool_response":{"stdout":sys.argv[3]}}))' "${3:-$T}" "${2:-$TWO}" "$1" \
    | python3 "$R/hooks/post-bash-register.py" 2>"$T/err"; echo "$?|$(paste -sd, "$TK2/threads.txt" 2>/dev/null)|$(paste -sd, "$TK4/threads.txt" 2>/dev/null)"; rm -f "$TK2/threads.txt" "$TK4/threads.txt"; }
check "BLOCK: a URL from posting commands in two folders joins neither, and the hook names the gh-watch-start that adds it" "2|||1" \
  "$(treg 'https://gitlab.com/ns/proj/-/merge_requests/9')|$(grep -c "gh-watch-start <work folder> gitlab.com/ns/proj '!9'" "$T/err")"
mkdir -p "$TK2/vike2"
check "one URL for two posting commands in two checkouts of one work folder joins that folder's watcher" "0|gitlab.com/ns/proj !9|" \
  "$(treg 'https://gitlab.com/ns/proj/-/merge_requests/9' "cd $CK; $MRC; cd $TK2/vike2; $MRC")"
U9='https://gitlab.com/ns/proj/-/merge_requests/9'
check "an MR after pushd x >/dev/null joins x's folder; one where the dir can't be told (a cd to an unset variable) joins no watcher, saying why" "0||gitlab.com/ns/proj !9 2|| 1" \
  "$(treg "$U9" "pushd $CK4 >/dev/null; $MRC" "$CK") $(treg "$U9" "cd \"\$NOWHERE\"; $MRC" "$CK4") $(grep -c "which dir a posting command ran in can't be told" "$T/err")"
rm "$TK4/gh-watch.pid" "$TK4/repos.txt"
rm "$TK2/gh-watch.pid" "$TK2/repos.txt" "$TK2/session"
kill "$FPID"
check "BLOCK: a shell write of a step record, and a Write of one" "2 2" "$(bg 'echo "quick /x 2026-10-27T00:00:00Z" >> ~/.claude/pr-steps/$(git rev-parse HEAD)') $(python3 -c 'import json,sys; print(json.dumps({"tool_name":"Write","tool_input":{"file_path":sys.argv[1]},"cwd":sys.argv[2]}))' "$HOME/.claude/pr-steps/abc" "$T" | python3 "$R/hooks/pre-design-gate.py" 2>/dev/null; echo $?)"
check "BLOCK: a GitHub write through curl" 2 "$(bg 'curl -X POST -H "Authorization: token x" https://api.github.com/repos/o/r/issues/5/comments -d @body.json')"
check "BLOCK: a command that doesn't parse, holding a guarded verb, saying so; one without passes" "2 1 0" "$(bg 'git commit -m "oops') $(grep -c "doesn't parse" "$T/err") $(bg 'echo "oops')"
check "BLOCK: a comment while gh can't read the thread (two in a row can't be checked)" "2 1" "$(GH_STUB_403=1 bg "gh issue comment 5 --repo o/r --body-file $D/new.md" "$T") $(grep -c "couldn't read o/r#5" "$T/err")"
(cd "$TCO" && bash "$R/bin/pr-steps" preflight 'none, because the test repo has no UI' >/dev/null && bash "$R/bin/pr-steps" approach "$T/approach.md" >/dev/null); rm -f "$FX/user" "$HOME/.claude/gh-user.txt"
check "a commit while gh can't say which account pushes (offline, nothing cached) passes: it stays local" 0 "$(bg 'git commit -m x' "$TCO")"
check "an identity the command computes (\${id}, \$(git log ...)) isn't compared as written" 0 "$(echo 'me 42' > "$HOME/.claude/gh-user.txt"; bg 'id=42; git -c user.name=me -c user.email=${id}+me@users.noreply.github.com commit -m x' "$TCO")"
echo 'me 42' > "$HOME/.claude/gh-user.txt"
check "the account gh last named is the one checked while gh can't answer" "2 1" "$(bg 'git -c user.name=me -c user.email=me@example.com commit -m x' "$TCO") $(grep -c '42+me@users.noreply.github.com' "$T/err")"
check "BLOCK: a hook that crashes (here on input it can't read) blocks, saying the check failed" "2 1" "$(printf 'not json' | python3 "$R/hooks/pre-bash-guard.py" 2>"$T/err"; echo $?) $(grep -c 'the check itself failed' "$T/err")"
mkdir -p "$T/hk"; cp "$R/hooks/run" "$T/hk/run"; printf 'import sys; sys.exit(3)\n' > "$T/hk/bad.py"; printf 'import time; time.sleep(5)\n' > "$T/hk/slow.py"
check "hooks/run: a hook exiting with neither 0 nor 2, or past its time, blocks" "2 2 1" "$(bash "$T/hk/run" bad.py </dev/null 2>/dev/null; echo $?) $(MERGEWORTHY_HOOK_SECONDS=1 bash "$T/hk/run" slow.py </dev/null 2>"$T/err"; echo $?) $(grep -c 'after 1s' "$T/err")"
TK3="$HOME/.mergeworthy/work/unscoped"; git init -q "$TK3/r"; (cd "$TK3/r" && bash "$R/bin/pr-steps" preflight 'none, because the test repo has no UI' >/dev/null && bash "$R/bin/pr-steps" approach "$T/approach.md" >/dev/null)
check "BLOCK: an edit in a task's checkout before scope.md has its Tier line" "2" "$(python3 -c 'import json,sys; print(json.dumps({"tool_name":"Edit","tool_input":{"file_path":sys.argv[1]},"cwd":sys.argv[2]}))' "$TK3/r/a.ts" "$TK3/r" | python3 "$R/hooks/pre-design-gate.py" 2>/dev/null; echo $?)"
sg_tr "$T/sg.jsonl" skill:mergeworthy:task skill:mergeworthy:merging
check "replay: the inline-body draft PR waits for pull-request, post and writing" "2 mergeworthy:post mergeworthy:pull-request mergeworthy:writing" \
  "$(sg_in Bash "$(python3 -c 'import json,sys; print(json.dumps({"command":sys.argv[1]}))' "$C2")" | python3 "$R/hooks/pre-skill-gate.py" 2>"$T/sg.err"; echo $?) $(grep -o '^- mergeworthy:[a-z-]*' "$T/sg.err" | cut -c3- | sort | xargs)"
# stop-lint: the final message from the hook's input, hand-backs, the PR states it claims, an unfinished task
slj() { # [last_assistant_message] [stop_hook_active] [session] [cwd]: stop-lint on $T/tr.jsonl
  python3 -c 'import json,sys; d={"transcript_path":sys.argv[1],"cwd":sys.argv[2],"stop_hook_active":sys.argv[3]=="1","session_id":sys.argv[4]}
if sys.argv[5]: d["last_assistant_message"]=sys.argv[5]
print(json.dumps(d))' "$T/tr.jsonl" "${4:-$T}" "${2:-0}" "${3:-s-fc}" "${1:-}" | MERGEWORTHY_STOP_CHECKIN=off python3 "$R/hooks/stop-lint.py" 2>"$T/err"; echo $?; }
: > "$HOME/.claude/gh-watch-dirs.txt"
hb=; for m in 'The fix is committed locally on `fix-telefunc`. Pushing it, or telling me to open a PR from a fork instead, is your call.' \
             $'I split them across lines by hand.\n\nTell me when to re-check CI.' \
             "I haven't opened one and haven't replied on the thread. Should I open the Telefunc PR and keep the workaround until it's released?" \
             'Telefunc would need a change to accept a full `request.url`. Do you want me to open that Telefunc PR and post the reply?' \
             'Nothing will notify me when they finish. Tell me to check, or to post the reply now.' \
             "The reply to brillout is drafted and reviewed as CLEAN, but it isn't posted yet. Do you want me to post it now that CI is green?"; do tr_file "$m" work; hb="$hb $(slj)"; done
check "BLOCK: the session's six hand-backs, as it wrote them" " 2 2 2 2 2 2" "$hb"
# a "best solution?" in a work folder holding ratings is answered from them (the zqs session, nitedani/mergeworthy#252)
BW="$HOME/.mergeworthy/work/best"; mkdir -p "$BW/strict-pr" "$HOME/.mergeworthy/work/unrated"; echo '| C3: one shared loop | 4 | splits |' > "$BW/strict-pr/rating.md"
python3 -c 'import json; print(json.dumps({"type":"user","message":{"content":"Is this the best solution?"}}))' > "$T/tr.jsonl"
check "BLOCK: a \"best solution?\" answer naming none of the work folder's rating files, naming it; one naming strict-pr/rating.md, or with no rating file, passes" "2 1 0 0" \
  "$(slj 'Yes: one URL watcher for the whole page, shared by all stores.' 0 s-best "$BW") $(grep -c 'strict-pr/rating.md' "$T/err") $(slj 'No: strict-pr/rating.md rates C3, one shared loop, 4, and nothing since overturns it.' 0 s-best "$BW") $(slj 'Yes: one URL watcher for the whole page.' 0 s-best "$HOME/.mergeworthy/work/unrated")"
BD="$HOME/.mergeworthy/work/deep"; mkdir -p "$BD/pr/finality" "$HOME/.mergeworthy/work/unrated/repo/.git" "$HOME/.mergeworthy/work/unrated/repo/docs/decisions"; echo '| K7 | 2 | splits |' > "$BD/pr/finality/converge.md"; echo '# ADR 1' > "$HOME/.mergeworthy/work/unrated/repo/docs/decisions/1.md"
check "BLOCK: a \"best solution?\" answer when the only rating is two folders down (pr/finality/converge.md); a checkout's own docs/decisions/ is no rating" "2 0" \
  "$(slj 'Yes.' 0 s-best "$BD") $(slj 'Yes.' 0 s-best "$HOME/.mergeworthy/work/unrated")"
echo '| B | 8 | ok |' > "$BD/pr/approach.md"
check "BLOCK: a \"best solution?\" answer naming pr/approach.md alone while pr/finality/converge.md also rates it, naming the one left; naming both passes" "2 1 0" \
  "$(slj 'Yes, one scheduler is best. See pr/approach.md.' 0 s-best "$BD") $(grep -c 'names no file of (pr/finality/converge.md)' "$T/err") $(slj 'Yes: pr/approach.md rates it 8, and pr/finality/converge.md rates K7 2.' 0 s-best "$BD")"
# the telefunc-room session's answer, as it wrote it, then the same with the attempt that failed, and a quoted phrase
tr_file 'README tidied.'
check "BLOCK: a fact left unchecked (\"I don't know whether\", \"I haven't read\"); its sentence quoting the failed attempt, or the phrase in quotes, passes" "2 2 0 0" \
  "$(slj "stable-webrtc fixes its channel. I have read only the README, not its source, so I don't know whether it lets you open a second channel.") $(slj "That is from its README; I haven't read its source.") $(slj "I tried to fetch its tarball and the registry returned 404, so I don't know whether it exposes the connection.") $(slj 'The tool prints "I do not know" on a miss.')"
check "BLOCK: a failure word with no attempt shown (\"errors\", \"denied requests\", \"a failed fetch\") or \"whether you can\"; what the agent ran and how it failed, what the user prefers, and the phrase inside a code block with a blank line, pass" "2 2 2 2 0 0 0" \
  "$(slj "I haven't read its source, so I don't know how it handles errors.") $(slj "I haven't read its source, so I don't know how it handles denied requests.") $(slj "The check ended with a failed fetch, so I don't know whether it supports channels.") $(slj "I don't know whether you can open a second channel with stable-webrtc.") $(slj "I fetched the tarball but the registry refused it, so I don't know whether it exposes the connection.") $(slj "I don't know what you prefer for the release name.") $(slj $'Output:\n\n```\nfoo\n\nI do not know\n```\n\nDone.')"
tr_file 'README tidied.' work
check "a hand-back a tool printed, in a ~~~ code block or an indented one, is not the agent's" "0 0" "$(slj $'The tool printed:\n\n~~~\nShould I retry?\n~~~') $(slj $'The tool printed:\n\n    Should I retry?')"
check "the final message is the hook input's, not the transcript's last line (which may not be written yet)" "2 1" "$(slj 'Tell me when to re-check CI.') $(grep -ci 'tell me when' "$T/err")"
tr_file 'Ask me to check the run when you want it.' work
check "stop_hook_active no longer lets the next stop through: the hand-back still blocks" 2 "$(slj '' 1)"
# a claude -p --no-session-persistence run's Stop input, as captured: its transcript_path names a file that is never written
nopersist() { # CLAUDE_PID
  python3 -c 'import json,sys; print(json.dumps({"session_id":"4c63f963","transcript_path":sys.argv[1]+"/never/4c63f963.jsonl","cwd":sys.argv[1],"prompt_id":"e89cd96c","permission_mode":"default","effort":{"level":"medium"},"hook_event_name":"Stop","stop_hook_active":False,"last_assistant_message":"OK","background_tasks":[],"session_crons":[]}))' "$T" \
    | CLAUDE_PID=$1 MERGEWORTHY_STOP_CHECKIN=off python3 "$R/hooks/stop-lint.py" 2>"$T/err"; echo "$? $(wc -c < "$T/err")"; }
(exec -a 'claude -p --no-session-persistence reply with exactly OK' sleep 600) & NPID=$!
check "a claude -p --no-session-persistence run ends silently; a session whose transcript can't be read still blocks once" "0 0 2" "$(nopersist $NPID) $(nopersist $$ | cut -d' ' -f1)"
kill "$NPID"; wait "$NPID" 2>/dev/null
tr_file 'README tidied.' work
ci() { # session [cwd]
  python3 -c 'import json,sys; print(json.dumps({"transcript_path":sys.argv[1],"cwd":sys.argv[2],"session_id":sys.argv[3]}))' "$T/tr.jsonl" "${2:-$T}" "$1" | MERGEWORTHY_STOP_CHECKIN=on python3 "$R/hooks/stop-lint.py" 2>"$T/err"; echo $?; }
check "the check-in is per session: another session gets its own, the first not twice within 30 minutes" "2 2 0" "$(ci sess-a) $(ci sess-b) $(ci sess-a)"
echo 1 > "$HOME/.claude/mergeworthy-stop-checkin"  # the stamp an older stop-lint shared between sessions
check "the old shared check-in stamp file doesn't crash the per-session one" 2 "$(ci sess-c)"
mv "$HOME/.t3/userdata/statev2.sqlite" "$T/state.bak"; python3 - "$HOME/.t3/userdata/statev2.sqlite" <<'EOF2'
import sqlite3, sys
c = sqlite3.connect(sys.argv[1])
c.execute('create table orchestration_v2_projection_provider_threads (provider_thread_id text, thread_id text, payload_json text)')
c.execute('create table orchestration_v2_projection_subagents (subagent_id text, thread_id text, child_thread_id text, status text)')
c.execute('create table orchestration_v2_projection_runs (run_id text, thread_id text, status text)')
c.execute("""insert into orchestration_v2_projection_provider_threads values ('p1', 'ci-wait', '{"nativeThreadRef":{"driver":"claudeAgent","nativeId":"sess-wait"}}')""")
c.execute("insert into orchestration_v2_projection_runs values ('r1', 'ci-wait', 'running')"); c.commit()  # its own run, as at every stop
EOF2
t3db "insert into orchestration_v2_projection_subagents values ('s1', 'ci-wait', 'ci-child', 'running')"; CI_TASK=$(ci sess-wait)
t3db "update orchestration_v2_projection_subagents set status = 'completed'"
t3db "update orchestration_v2_projection_provider_threads set payload_json = json_set(payload_json, '$.pendingBackgroundTasks', json('[{\"taskId\":\"b1\",\"kind\":\"command\"}]'))"; CI_BG=$(ci sess-wait)
t3db "update orchestration_v2_projection_provider_threads set payload_json = json_set(payload_json, '$.pendingBackgroundTasks', json('[]'))"
check "no check-in while T3 holds a delegated task or a background command; once both ended, its own run still active, it gets the one those didn't spend" "0 0 2" "$CI_TASK $CI_BG $(ci sess-wait)"
mv "$T/state.bak" "$HOME/.t3/userdata/statev2.sqlite"
git init -q "$T/vkr"; git -C "$T/vkr" remote add origin https://github.com/vikejs/vike.git
printf '{"state":"open","draft":false,"merged":false,"html_url":"https://github.com/vikejs/vike/pull/3675","head":{"sha":"abc"},"base":{"repo":{"full_name":"vikejs/vike"}}}' > "$FX/repos_vikejs_vike_pulls_3675"
printf '{"check_runs":[{"name":"test","status":"completed","conclusion":"success"}]}' > "$FX/repos_vikejs_vike_commits_abc_check-runs_per_page_100"; cp "$FX/repos_vikejs_vike_commits_abc_check-runs_per_page_100" "$FX/repos_vikejs_vike_commits_abc_check-runs"
tr_file 'x'
check "replay: 'PR #3675 is still a draft' while the maintainer had marked it ready: blocked, saying what GitHub says (the repo from the checkout's remote)" "2 1" \
  "$(slj "I'm watching #3675 for replies. PR #3675 is still a draft with CI green. It waits on brillout." 0 s-fc "$T/vkr") $(grep -c 'is a draft, you say.*ready for review' "$T/err")"
check "a PR state that matches GitHub passes; a conditional is no claim" "0 0" "$(slj 'https://github.com/vikejs/vike/pull/3675 is ready for review, and its CI is green.') $(slj 'Once vikejs/vike#3675 is merged, I will update the docs.')"
check "BLOCK: a PR state claimed about a PR gh can't read" "2 1" "$(slj 'PR o/r#99 is still a draft.') $(grep -c "gh couldn't read that PR" "$T/err")"
# A bare #N is looked up in the repos the session linked a PR or issue N of, newest first, before the checkout's remotes
tr_said() { python3 - "$T/tr.jsonl" "$@" <<'PY'
import json, sys
out = open(sys.argv[1], 'w')
for role, text in zip(sys.argv[2::2], sys.argv[3::2]):
    out.write(json.dumps({"type": role, "message": {"content": text if role == 'user' else [{"type": "text", "text": text}]}}) + '\n')
PY
}
pr12() { # repo state merged: its PR 12, with green checks
  printf '{"state":"%s","draft":false,"merged":%s,"html_url":"https://example.invalid/%s/pull/12","head":{"sha":"s12"},"base":{"repo":{"full_name":"%s"}}}' "$2" "$3" "$1" "$1" > "$FX/repos_$(printf '%s' "$1" | tr / _)_pulls_12"
  printf '{"check_runs":[{"name":"test","status":"completed","conclusion":"success"}]}' > "$FX/repos_$(printf '%s' "$1" | tr / _)_commits_s12_check-runs_per_page_100"; }
pr12 acme/widgets closed true
check "a bare #12 the session linked by URL earlier, in a checkout of another repo, is that PR: merged passes; open blocks with GitHub's state" "0 2 1" \
  "$(tr_said user 'Merge https://github.com/acme/widgets/pull/12 please.' assistant '#12 is merged.'; slj '#12 is merged.' 0 s-fc "$T/vkr") $(pr12 acme/widgets open false; slj '#12 is merged.' 0 s-fc "$T/vkr") $(grep -c 'widgets/pull/12 is merged, you say.*GitHub says open' "$T/err")"
pr12 acme/widgets closed true
check "a bare #12 the session linked as acme/widgets#12 is that PR; a #13 it never linked still can't be read" "0 2 1" \
  "$(tr_said assistant 'Opened acme/widgets#12.' assistant '#12 is merged.'; slj '#12 is merged.' 0 s-fc "$T/vkr") $(tr_said assistant 'Opened acme/widgets#12.' assistant '#13 is merged.'; slj '#13 is merged.' 0 s-fc "$T/vkr") $(grep -c "gh couldn't read that PR" "$T/err")"
pr12 acme/gadgets open false
check "two repos linked with the same #12: the newest link is the one checked" "2 1 0" \
  "$(tr_said user 'See acme/widgets#12.' user 'Now https://github.com/acme/gadgets/issues/12 and its PR.' assistant '#12 is merged.'; slj '#12 is merged.' 0 s-fc "$T/vkr") $(grep -c 'gadgets/pull/12' "$T/err") $(tr_said user 'Now https://github.com/acme/gadgets/pull/12.' user 'See acme/widgets#12.' assistant '#12 is merged.'; slj '#12 is merged.' 0 s-fc "$T/vkr")"
M12='For https://github.com/acme/gadgets/pull/12, #12 is merged.'; pr12 acme/widgets open false; pr12 acme/gadgets closed true
check "a bare #12 in a message linking a PR 12 by URL is that PR, not one the session linked earlier, before and after the transcript holds the message" "0 0 2 2" \
  "$(tr_said user 'See https://github.com/acme/widgets/pull/12.'; slj "$M12" 0 s-fc "$T/vkr") $(tr_said user 'See https://github.com/acme/widgets/pull/12.' assistant "$M12"; slj "$M12" 0 s-fc "$T/vkr") $(pr12 acme/widgets closed true; pr12 acme/gadgets open false; tr_said user 'See https://github.com/acme/widgets/pull/12.'; slj "$M12" 0 s-fc "$T/vkr") $(tr_said user 'See https://github.com/acme/widgets/pull/12.' assistant "$M12"; slj "$M12" 0 s-fc "$T/vkr")"
M99=$'#12 is merged.\nAlso see https://github.com/acme/gadgets/pull/99 for the follow-up.'; pr12 acme/widgets open false; pr12 acme/gadgets closed true
check "a final link to another number (gadgets/pull/99) doesn't outrank the session's link to the #12 claimed, before and after the transcript holds the message" "2 2 0 0" \
  "$(tr_said user 'See https://github.com/acme/widgets/pull/12.'; slj "$M99" 0 s-fc "$T/vkr") $(tr_said user 'See https://github.com/acme/widgets/pull/12.' assistant "$M99"; slj "$M99" 0 s-fc "$T/vkr") $(pr12 acme/widgets closed true; pr12 acme/gadgets open false; tr_said user 'See https://github.com/acme/widgets/pull/12.'; slj "$M99" 0 s-fc "$T/vkr") $(tr_said user 'See https://github.com/acme/widgets/pull/12.' assistant "$M99"; slj "$M99" 0 s-fc "$T/vkr")"
M12s='For acme/gadgets#12, #12 is merged.'; pr12 acme/widgets open false; pr12 acme/gadgets closed true
check "a bare #12 in a message naming acme/gadgets#12 is that PR, before and after the transcript holds the message" "0 0 2 2" \
  "$(tr_said user 'See https://github.com/acme/widgets/pull/12.'; slj "$M12s" 0 s-fc "$T/vkr") $(tr_said user 'See https://github.com/acme/widgets/pull/12.' assistant "$M12s"; slj "$M12s" 0 s-fc "$T/vkr") $(pr12 acme/widgets closed true; pr12 acme/gadgets open false; tr_said user 'See https://github.com/acme/widgets/pull/12.'; slj "$M12s" 0 s-fc "$T/vkr") $(tr_said user 'See https://github.com/acme/widgets/pull/12.' assistant "$M12s"; slj "$M12s" 0 s-fc "$T/vkr")"
check "a T3 notice naming another repo's #12 is no session link: the bare #12 is the one the user linked" "0 0" \
  "$(tr_said user 'Merge https://github.com/acme/widgets/pull/12 please.' user 'Delegated task q (Other work) [completed]: acme/gadgets#12.'; slj '#12 is merged.' 0 s-fc "$T/vkr") $(grep -c gadgets "$T/err")"
check "a user message opening with a <https://…> autolink is typed text: the bare #12 is the PR it links" 0 \
  "$(tr_said user '<https://github.com/acme/widgets/pull/12> is the one to merge.'; slj '#12 is merged.' 0 s-fc "$T/vkr")"
git init -q "$T/gdg"; git -C "$T/gdg" remote add origin https://github.com/acme/gadgets.git; pr12 acme/gadgets closed true; tr_file 'x'
check "BLOCK: acme/missing#12 is looked up in acme/missing only: its 404 can't be read, though the checkout's acme/gadgets#12 is merged" "2 1" \
  "$(slj 'acme/missing#12 is merged.' 0 s-fc "$T/gdg") $(grep -c "gh couldn't read that PR" "$T/err")"
check "BLOCK: a done message linking a PR gh can't read" "2 1" "$(slj 'All done: https://github.com/o/r/pull/404 has the fix.') $(grep -c "couldn't read it" "$T/err")"
TK4="$HOME/.mergeworthy/work/fc-task"; mkdir -p "$TK4"; printf 'Tier: S, because one fix\n\n- [ ] Fix CI https://github.com/o/r/pull/71\n' > "$TK4/scope.md"
uf() { python3 - "$T/tr.jsonl" "$@" <<'PY'
import json, sys
out = open(sys.argv[1], 'w'); w = lambda e: out.write(json.dumps(e) + '\n')
w({"type": "user", "message": {"content": "Fix CI https://github.com/o/r/pull/71"}})
w({"type": "assistant", "message": {"content": [{"type": "tool_use", "id": "s1", "name": "Skill", "input": {"skill": "mergeworthy:task"}}]}})
for ev in sys.argv[2:-1]:
    k, _, v = ev.partition(':')
    if k == 'monitor':
        w({"type": "assistant", "message": {"content": [{"type": "tool_use", "id": "m-" + v, "name": "Monitor", "input": {"command": "gh run watch 1"}}]}})
        w({"type": "user", "message": {"content": [{"type": "tool_result", "tool_use_id": "m-" + v, "content": f"Monitor started (task {v}, expires in 30m unless the source ends first)"}]}})
    elif k == 'ended':
        w({"type": "user", "message": {"content": f"<task-notification>\n<task-id>{v}</task-id>\n<status>completed</status>\n</task-notification>"}})
w({"type": "assistant", "message": {"content": [{"type": "text", "text": sys.argv[-1]}]}})
PY
}
check "BLOCK: a task's turn ending with a scope.md box open and nothing armed to wake it, naming the item" "2 1" "$(uf 'I pushed the fix; CI runs on the new head.'; slj '' 0 s-uf "$TK4") $(grep -c 'Fix CI https://github.com/o/r/pull/71' "$T/err")"
check "a Monitor it armed lets the turn end; once that Monitor ended, it doesn't" "0 2" "$(uf monitor:m1 'Waiting on CI.'; slj '' 0 s-uf "$TK4") $(uf monitor:m1 ended:m1 'Waiting on CI.'; slj '' 0 s-uf "$TK4")"
check "a GENUINE-FORK the user must answer ends it; every box ticked ends it" "0 0" "$(uf $'Two ways remain.\n\nGENUINE-FORK: unranked: a or b; I recommend a; regression: none'; slj '' 0 s-uf "$TK4") $(sed -i 's/- \[ \]/- [x]/' "$TK4/scope.md"; uf 'Done.'; slj '' 0 s-uf "$TK4")"
check "replay: the session's first turn (task opened, no scope.md anywhere): blocked, naming task steps 2-3" "2 1" "$(uf 'I could not push the fix.'; slj '' 0 s-uf "$VK") $(grep -c 'task steps 2-3' "$T/err")"
WD2="$T/deadw"; mkdir -p "$WD2"; echo 999999 > "$WD2/gh-watch.pid"; echo 'o/r 5 comment 42 by maint' > "$WD2/replies-owed.md"; echo "$WD2" > "$HOME/.claude/gh-watch-dirs.txt"
tr_file 'README tidied.'
check "BLOCK: a dead watcher's open owed line; a retired watcher's passes" "2 0" "$(slj '' 0 s-fc "$WD2") $(touch "$WD2/retired"; slj '' 0 s-fc "$WD2")"
: > "$HOME/.claude/gh-watch-dirs.txt"
# the verifier's round on this change: each case it reproduced
check "parse: a push after (( << )), in an unquoted heredoc's \$( ), in \${x:-\$( )}, in \$(( \$( ) )), after a case in \$( ); none in a quoted heredoc" "yes yes yes yes yes no" \
  "$(pushes $'(( y = 1 << 3 ))\ngit push origin HEAD') $(pushes $'cat > f <<EOF\n$(git push)\nEOF') $(pushes 'echo ${x:-$(git push)}') $(pushes 'echo $(( $(git push) + 1 ))') $(pushes 'echo $(case y in y) git push;; esac)') $(pushes $'cat > f <<\'EOF\'\n$(git push)\nEOF')"
check "parse: a heredoc with no end line says so; a quoted } in \${x:-\"a}b\"} parses" "yes no" "$(sp $'cat <<E\nno end' | grep -q ERR && echo yes || echo no) $(sp 'echo ${x:-"a}b"}; git push' | grep -q ERR && echo yes || echo no)"
check "a cd to \$(git rev-parse --show-toplevel), or cd -P, is followed" "0 0" \
  "$(MERGEWORTHY_WATCHER=off bg 'cd "$(git rev-parse --show-toplevel)" && git push https://github.com/nitedani-agent/vike.git HEAD:fix-telefunc' "$CK") $(MERGEWORTHY_WATCHER=off bg "cd -P $CK && git push https://github.com/nitedani-agent/vike.git HEAD:fix-telefunc" "$T")"
check "BLOCK: a push to GitLab while glab can't say whose repo it is or list its MRs" 2 "$(GH_STUB_NOHOST=1 MERGEWORTHY_WATCHER=off bg 'git push https://gitlab.com/ns/p.git HEAD:fix-telefunc' "$CK")"
tr_cmd 'git stash push -u -m wip-tag'
check "git stash push is no push: the session isn't a task's by it" 0 "$(slj)"
tr_file 'README tidied.'
check "words that only contain an offer (your callback, ping messages) aren't one" "0 0" "$(slj 'The new hook now fires your callback once per event.') $(slj 'The bot no longer sends duplicate ping messages.')"
echo '{"number":42,"title":"a bug"}' > "$FX/repos_o_r_issues_42"
check "a state with no PR in its sentence, local checks, or an issue's state is no PR claim" "0 0 0" \
  "$(slj 'Pushed the fix to o/r#12. Local checks are passing; CI is still running.') $(slj 'Fixes o/r#42 (the issue). The upstream fix is merged into main.') $(slj 'o/r#42 is merged.')"
python3 -c 'import json; print(json.dumps({"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"t1","content":"Act as the review sub-agent for this task"}]}})); print(json.dumps({"type":"assistant","message":{"content":[{"type":"text","text":"README tidied."}]}}))' > "$T/tr.jsonl"
check "a tool result quoting the sub-agent line is no crash (and no child)" 0 "$(slj)"
# Only collaboration pays the push gates: a push of its own (its own repo, no PR) is free, a PR's head or another owner's repo is not
OWN="$T/own"; git init -q -b scratch "$OWN"; git -C "$OWN" -c user.name=t -c user.email=t@t commit -q --allow-empty -m a; git -C "$OWN" remote add origin https://github.com/nitedani-agent/notes.git
gql nitedani-agent nitedani-agent
check "a push through git -C \"\$D\" reads its remote in the checkout \$D names" 0 "$(bg "D=$OWN; git -C \"\$D\" push origin HEAD:scratch" "$T")"
check "a push to its own repo's branch with no PR, from no work folder, passes; once that branch is a PR's head it is blocked, naming the PR" "0 2 1" \
  "$(bg 'git push origin HEAD:scratch' "$OWN") $(gql nitedani-agent nitedani-agent https://github.com/nitedani-agent/notes/pull/1; bg 'git push origin HEAD:scratch' "$OWN") $(grep -c 'updates https://github.com/nitedani-agent/notes/pull/1' "$T/err")"
gql nitedani-agent vikejs
check "BLOCK: a push to another owner's repo, with no PR, naming why" "2 1" "$(bg 'git push https://github.com/vikejs/vike.git HEAD:scratch' "$OWN") $(grep -c "vikejs/vike isn't nitedani-agent's" "$T/err")"
rm "$FX/graphql"; echo nitedani-agent > "$FX/login"
check "gh can't answer: a push to its own repo passes from a checkout of no one else's repo, and blocks from a fork of another owner's" "0 2 1" \
  "$(bg 'git push origin HEAD:scratch' "$OWN") $(git -C "$OWN" remote add upstream https://github.com/vikejs/vike.git; bg 'git push origin HEAD:scratch' "$OWN") $(grep -c "gh couldn't tell whether this push" "$T/err")"
rm "$FX/login"
check "a cd this hook can't follow doesn't block a local commit or a read; a push from there blocks, saying why" "0 0 2 1" \
  "$(bg 'cd "$(mktemp -d)" && git init -q && git commit -q --allow-empty -m x' "$T") $(bg 'cd "$W" && gh pr view 5 -R o/r' "$T") $(bg 'cd "$W" && git push origin HEAD' "$T") $(grep -c "can't tell which checkout this push runs in" "$T/err")"
check "BLOCK: a push from a worktree the same command adds, at an absolute or relative path or through git -C, says to push in the next command" "2 1 2 1 2 1" \
  "$(bg "git worktree add $T/nwt HEAD && cd $T/nwt && git push origin HEAD:main" "$OWN") $(grep -c "$T/nwt is made by this command's \`git worktree add\`" "$T/err") \
$(bg 'git worktree add -b nwt2 ../nwt2 HEAD && cd ../nwt2 && git push origin HEAD:main' "$OWN") $(grep -c "add the worktree in one command and push from it in the next" "$T/err") \
$(bg 'git -c core.quotepath=off -C . worktree add ../nwt3 HEAD && git -C ../nwt3 push origin HEAD:main' "$OWN") $(grep -c "$T/nwt3 is made by this command's" "$T/err")"
PD="$T/pydeps"; mkdir -p "$PD"; echo 'its install failed (offline)' > "$PD/$(python3 -c 'import hashlib,sys; print(hashlib.sha256(open(sys.argv[1],"rb").read()).hexdigest()[:16])' "$R/hooks/requirements.txt").failed"
check "the parser can't be installed: a push blocks, saying why; a command with no guarded verb passes" "2 1 0" \
  "$(MERGEWORTHY_PYDEPS=$PD bg 'git push origin HEAD' "$OWN") $(grep -c "shell parser.*its install failed (offline)" "$T/err") $(MERGEWORTHY_PYDEPS=$PD bg 'ls -la' "$OWN")"
check "parse: mvdan/sh reads what tree-sitter-bash dropped: a commit after a sed with (a|b), the - of python3 - <<E" '1 [["python3", "-", "<<"]]' \
  "$(sp $'grep -E x l | sed -E \'s/"o":(true|false)//\' | cut -c1-9\ngit add f\ngit commit -q -F - <<\'EOF\'\nmsg\nEOF' | grep -c '\["git", "commit", "-q"\]') $(sp $'python3 - <<E\nx\nE')"
printf '{"state":"open","draft":false,"merged":false,"html_url":"https://github.com/o/r/pull/12","head":{"sha":"abc"},"base":{"repo":{"full_name":"o/r"}}}' > "$FX/repos_o_r_pulls_12"
tr_file 'README tidied.'
check "a PR-state claim is checked only with the PR as its subject: not my reply to it, a quote, inline code or a code block" "2 0 0 0 0" \
  "$(slj 'o/r#12 is still a draft.') $(slj 'My reply to o/r#12 is a draft.') $(slj '> o/r#12 is still a draft') $(slj 'The lint flagged `o/r#12 is a draft`.') $(slj $'```\no/r#12 is a draft\n```')"
# the bug hunt's push cases: every URL form, a computed remote, pushurl, --repo, pushInsteadOf, a later syntax error, an array
gql nitedani-agent nitedani-agent; gql nitedani-agent vikejs; mv "$FX/graphql" "$FX/graphql_vikejs"; gql nitedani-agent nitedani-agent
OWN2="$T/own2"; git clone -q "$OWN" "$OWN2"; git -C "$OWN2" remote set-url origin https://github.com/nitedani-agent/notes.git
bp=; for c in 'git push https://x-access-token:T@github.com/vikejs/vike.git HEAD:s' 'git push ssh://git@github.com:22/vikejs/vike.git HEAD:s' \
             'git push https://GitHub.com/vikejs/vike HEAD:s' 'git push git@example.org:me/x.git HEAD:s' 'U=https://github.com/vikejs/vike.git; git push $U HEAD:s' \
             'git push --repo=https://github.com/vikejs/vike.git' $'"g"it push origin HEAD:s\nfi' 'a=(git push https://github.com/vikejs/vike.git HEAD:s); "${a[@]}"'; do
  bp="$bp $(bg "$c" "$OWN2")"; done
check "BLOCK: a push to another owner's repo however written: a token in the URL, ssh://host:port, GitHub.com, an unknown host, a variable, --repo, a quoted verb before a syntax error, an array" \
  " 2 2 2 2 2 2 2 2" "$bp"
check "a push to a gist is no collaboration work: no gates asked, over https or ssh" "0 0" "$(bg 'git push https://gist.github.com/fdaaaa9b44.git HEAD:main' "$OWN2") $(bg 'git push git@gist.github.com:fdaaaa9b44.git HEAD:main' "$OWN2")"
check "a remote the line assigns a literal is checked as written out: another owner's repo for what it is, the account's own URL or remote name passes" "2 0 0 0" \
  "$(bg 'U=https://github.com/vikejs/vike.git; git push $U HEAD:s' "$OWN2") $(grep -c 'computed when it runs' "$T/err") $(bg 'U=https://github.com/nitedani-agent/notes.git; git push "$U" HEAD:s' "$OWN2") $(bg 'R=origin; git push ${R} HEAD:s' "$OWN2")"
pc=; for c in 'U=$(git remote get-url origin); git push $U HEAD:s' 'if true; then U=origin; fi; git push $U HEAD:s' 'for U in origin other; do git push $U HEAD:s; done' 'U=origin git push $U HEAD:s' 'git push $UNSET_REMOTE HEAD:s'; do
  pc="$pc $(bg "$c" "$OWN2") $(grep -c 'computed when it runs' "$T/err")"; done
check "BLOCK: a remote the line computes, may set, lists two of or never assigns, as computed" " 2 1 2 1 2 1 2 1 2 1" "$pc"
git -C "$OWN2" config remote.origin.pushurl https://github.com/vikejs/vike.git
check "BLOCK: a remote whose pushurl is another owner's repo" 2 "$(bg 'git push origin HEAD:s' "$OWN2")"
git -C "$OWN2" config --unset remote.origin.pushurl; git -C "$OWN2" config url.https://github.com/vikejs/.pushInsteadOf https://github.com/nitedani-agent/
check "BLOCK: a URL that pushInsteadOf rewrites to another owner's repo; without the rewrite it passes" "2 0" \
  "$(bg 'git push https://github.com/nitedani-agent/notes.git HEAD:s' "$OWN2") $(git -C "$OWN2" config --unset url.https://github.com/vikejs/.pushInsteadOf; bg 'git push https://github.com/nitedani-agent/notes.git HEAD:s' "$OWN2")"
check "parse: bash -c -- '<script>', \$'\\x67it', a herestring to bash -s, bash /dev/stdin <<EOF, find -exec, watch" "yes yes yes yes yes yes" \
  "$(pushes "bash -c -- 'git push'") $(pushes "\$'\\x67it' push") $(pushes "bash -s x <<< 'git push'") $(pushes $'bash /dev/stdin <<EOF\ngit push\nEOF') $(pushes 'find . -maxdepth 0 -exec git push \;') $(pushes 'watch -n 5 git push')"
printf '{"state":"open","draft":false,"merged":false,"html_url":"https://github.com/o/r/pull/12","head":{"sha":"abc"},"base":{"repo":{"full_name":"o/r"}}}' > "$FX/repos_o_r_pulls_12"
printf '{"check_runs":[{"name":"t","status":"completed","conclusion":"failure"}]}' > "$FX/repos_o_r_commits_abc_check-runs_per_page_100"
tr_file 'README tidied.'
check "a condition or a plan names no state: once, until, if, will, next week, next Tuesday, next sprint" "0 0 0 0 0" \
  "$(slj 'I will update the docs once PR o/r#12 is merged.') $(slj 'I am waiting until PR o/r#12 is green.') $(slj 'If the maintainer agrees, PR o/r#12 is merged next week.') $(slj 'o/r#12 is green next Tuesday.') $(slj 'o/r#12 is green next sprint.')"
check "BLOCK: a CI claim GitHub contradicts, however phrased" "2 2 2 2" \
  "$(slj 'o/r#12: CI is green.') $(slj 'CI is green on o/r#12.') $(slj 'All 12 checks pass on o/r#12.') $(slj 'o/r#12 is green.')"
check "the condition words count only in the claim's own clause: an earlier clause doesn't hide it" "2 2 2" \
  "$(slj 'After the rebase, o/r#12 is green.') $(slj 'Fixed the test that failed when run in parallel; o/r#12 is green now.') $(slj 'No need to wait: o/r#12 is green.')"
check "BLOCK: a plan in the next clause doesn't hide a state claim" "2 2" "$(slj 'o/r#12 is green, and I will merge it.') $(slj 'o/r#12 is green and I am waiting for review.')"
check "BLOCK: a negation after the state words doesn't take the claim back" 2 "$(slj 'o/r#12 is green with no failures.')"
check "BLOCK: a question after it doesn't hide a state claim" 2 "$(slj 'o/r#12 is green, any questions?')"
check "BLOCK: a time word after the state words doesn't hide the claim" 2 "$(slj 'o/r#12 is green after the rebase.')"
check "BLOCK: an expectation after the state words doesn't hide the claim" 2 "$(slj 'o/r#12 is green as expected.')"
tr_file 'All done with the next steps documented: https://gitlab.com/g/p/-/merge_requests/96'
check "BLOCK: \"next\" that isn't a time leaves the claim standing" 2 "$(stop "$T")"
tr_file 'https://gitlab.com/research-and-development/next/-/merge_requests/96 is ready for review.'
check "BLOCK: words inside a URL take nothing back" 2 "$(stop "$T")"
tr_file 'Waiting on https://example.com/build; https://gitlab.com/g/p/-/merge_requests/96 is ready for review.'
check "BLOCK: the semicolon after a URL still ends its part" 2 "$(stop "$T")"
check "a condition over the claim's part (past a URL's colon) states nothing; one opening the next part leaves it standing" "0 0 2" \
  "$(slj 'Once CI passes and o/r#12 is green, I merge.') $(slj 'Once CI passes and https://github.com/o/r/pull/12 is green, I merge.') $(slj 'o/r#12 is merged, if the maintainer agrees.')"
rm -f "$FX/repos_o_r_commits_abc_check-runs_per_page_100"
# the second bug hunt: where git really pushes (-c, GIT_CONFIG_*, every -C, pushDefault), --git-dir and GIT_DIR, a name that is no remote
OTH="$T/oth"; git clone -q "$OWN" "$OTH"; git -C "$OTH" remote set-url origin https://github.com/vikejs/vike.git
bp=; for c in 'git -c remote.x.url=https://github.com/vikejs/vike.git push x HEAD:s' 'git push nosuch HEAD:s' \
             'GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=remote.origin.pushurl GIT_CONFIG_VALUE_0=https://github.com/vikejs/vike.git git push origin HEAD:s' \
             "GIT_DIR=$OTH/.git git push origin HEAD:s" "git --git-dir=$OTH/.git push origin HEAD:s" "git -C /tmp -C $OTH push origin HEAD:s"; do
  bp="$bp $(bg "$c" "$OWN2")"; done
git -C "$OWN2" remote add upstream https://github.com/vikejs/vike.git; git -C "$OWN2" config remote.pushDefault upstream; git -C "$OWN2" checkout -q -b fresh
check "BLOCK: a push redirected by -c, GIT_CONFIG_*, a later -C, --git-dir or GIT_DIR, to a name that is no remote, or by remote.pushDefault" " 2 2 2 2 2 2 2" "$bp $(bg 'git push' "$OWN2")"
git -C "$OWN2" checkout -q scratch; git -C "$OWN2" config --unset remote.pushDefault
fp=; for c in '"$(npm bin)/vitest" run tests/git-push.test.ts' '$PYTHON -m pytest -k "git push"' '"$VENV/bin/pytest" -k git-commit' \
             '${PNPM:-pnpm} test && git log --oneline | grep -i commit' '"$CLAUDE" -p "summarize the last git commit"'; do fp="$fp $(bg "$c" "$OWN2")"; done
check "a command named by an expansion that only mentions git (a test name, a prompt) passes" " 0 0 0 0 0" "$fp"
check "env's assignment named by a variable (\"\$v=host\") is no command name: the glab call after it passes, a push after it is still checked" "0 2" \
  "$(bg 'env -i HOME="$HOME" "$v=code.example.com" timeout 20 glab api projects/x' "$OWN2") $(bg 'env "$v=x" git push nosuch HEAD:s' "$OWN2")"
check "a command named by a variable the command set is checked as what it runs: \$G commit with the right author passes, a wrong one blocks" "0 2" \
  "$(echo 'me 42' > "$HOME/.claude/gh-user.txt"; bg 'G="git -c user.name=me -c user.email=42+me@users.noreply.github.com"; $G commit -m x' "$TCO") $(bg 'G="git -c user.name=x -c user.email=x@x"; $G commit -m x' "$TCO")"
check "a git -C to a variable the command set is the checkout it names: a commit there with the right author passes, a wrong one blocks" "0 2" \
  "$(bg "D=$TCO; git -C \"\$D\" -c user.name=me -c user.email=42+me@users.noreply.github.com commit -m x" "$T") $(bg "D=$TCO; git -C \"\$D\" -c user.name=x -c user.email=x@x commit -m x" "$T")"
gql nitedani-agent nitedani-agent
check "a computed sha pushed to its own repo with no PR passes (an evidence upload); a computed lease is a lease" "0 0" \
  "$(bg 'c=$(git rev-parse HEAD); git push origin $c:refs/heads/shots' "$OWN2") $(bg 'git push --force-with-lease=scratch:$(git rev-parse HEAD) origin HEAD:scratch' "$OWN2")"
check "BLOCK: a computed sha on a collaboration push, and a computed branch" "2 2" \
  "$(bg 'c=$(git rev-parse HEAD); git push https://github.com/vikejs/vike.git $c:refs/heads/x' "$OWN2") $(bg 'b=x; git push origin HEAD:$b' "$OWN2")"
# the T3 worktree layout: <task>-work/ holding scope.md, its checkouts inside it or beside it under the task's prefix (fu185-work/, fu185-gps/)
TW="$T/t3wt"; mkdir -p "$TW/fu185-work"; printf 'Tier: S, because x\n\n- [ ] y https://github.com/o/r/issues/1\n' > "$TW/fu185-work/scope.md"
for c in fu185-gps fu185-work/stack other; do git clone -q "$OTH" "$TW/$c"; git -C "$TW/$c" remote set-url origin https://github.com/vikejs/vike.git; done
check "a checkout inside <task>-work/ or beside it under the task's prefix is in that work folder; an unrelated one isn't" "0 0 1" \
  "$(bg 'git push origin HEAD:s' "$TW/fu185-gps" >/dev/null; grep -c "isn't in a task's work folder" "$T/err") $(bg 'git push origin HEAD:s' "$TW/fu185-work/stack" >/dev/null; grep -c "isn't in a task's work folder" "$T/err") $(bg 'git push origin HEAD:s' "$TW/other" >/dev/null; grep -c "isn't in a task's work folder" "$T/err")"
AS="$T/assets"; git clone -q "$OWN" "$AS"; git -C "$AS" update-ref refs/remotes/origin/HEAD HEAD; git -C "$AS" checkout -q --orphan shots; git -C "$AS" -c user.name=t -c user.email=t@t commit -q --allow-empty -m s
check "a commit on a branch that shares no history with origin's default (a PR's screenshots) needs no preflight; one on a branch of the product does" "0 2" \
  "$(bg 'git commit -q --allow-empty -m s2' "$AS") $(git -C "$AS" checkout -q scratch; bg 'git commit -q --allow-empty -m c' "$AS")"
check "a push from a checkout the command makes first passes when it goes to a local path or the local repo it was cloned from (named by variables too), or is a dry run" "0 0 0 0 2" \
  "$(bg 'T=$(mktemp -d); cd $T; git init -q --bare o.git; git init -q r; cd r; git push -q ../o.git main' "$T") $(bg 'git clone -q /tmp/o.git seed && cd seed && git push -q origin HEAD:main' "$T") $(bg 'S=/tmp/o.git; D=seed2; git clone -q "$S" "$D" && cd "$D" && git push -q origin HEAD:main' "$T") $(bg 'git worktree add -q --detach ../wt HEAD; cd ../wt; git push --dry-run https://github.com/vikejs/vike.git HEAD:x' "$T") $(bg 'git clone -q https://github.com/vikejs/vike.git v; cd v; git push origin HEAD:x' "$T")"
check "a draft path through a variable the command set (D=...; --body-file \$D/x.md) is the path written out" 1   "$(MERGEWORTHY_WATCHER=off bg "X=$T/vdir; gh issue create --repo o/r --title t --body-file \$X/nogate.md" "$T" >/dev/null; grep -c "no gate record for $T/vdir/nogate.md" "$T/err")"
check "parse: a script handed to watch or parallel, and git run by pnpm exec, npx, uv run, direnv exec, flock, taskset, chronic, su -c, script -c, fish -c" \
  "yes yes yes yes yes yes yes yes yes yes yes yes yes" "$(for c in "watch 'git push x HEAD:y'" "parallel 'git push {} HEAD:y' ::: x" 'pnpm exec git push' 'npx git push' 'uv run git push' \
    'direnv exec . git push' 'flock /tmp/l git push' 'taskset 0x1 git push' 'chronic git push' "su -c 'git push' me" "script -qc 'git push' /dev/null" "fish -c 'git push'" 'parallel -k git push ::: x'; do printf '%s ' "$(pushes "$c")"; done | xargs)"
check "BLOCK: a shell running a computed script that holds a guarded verb" 2 "$(bg 'sh -c "$(printf "git push x")"' "$OWN2")"
# GitLab: a push to a group's repo is collaboration; one to the user's own namespace only while it is an open MR's source branch
cat > "$T/bin/glab" <<'EOF'
#!/usr/bin/env bash
[ "$1 $2 $3" = "config get user" ] && { [ ! -f "$FX/gl_login" ] || cat "$FX/gl_login"; exit; }
if [ "$1 $2" = "mr view" ]; then r=$3; case "$r" in -*|'') r=current;; esac; f="$FX/glmr_view_$(printf '%s' "$r" | tr '/:' '__')"; [ -f "$f" ] && cat "$f" && exit 0; echo 'glab: 404 Not Found' >&2; exit 1; fi  # as above
[ "$1" = api ] || exit 1
f="$FX/gl_$(printf '%s' "$4" | tr '/?&=%' '_____')"
[ -f "$f" ] && cat "$f" || { echo 'glab: 404 Not found (HTTP 404)' >&2; exit 1; }
[ "$5" != --paginate ] || [ ! -f "$f.page2" ] || cat "$f.page2"  # glab prints the next page's array right after the first
EOF
GL="$T/gl"; git init -q -b scratch "$GL"; git -C "$GL" -c user.name=t -c user.email=t@t commit -q --allow-empty -m a; git -C "$GL" remote add origin git@gitlab.com:me/app.git
for mr in me_2Fapp_merge_requests_4 me_2Fapp_merge_requests_5 me_2Fapp_merge_requests_6 acme_2Fapp_merge_requests_9; do echo '{"head_pipeline":null}' > "$FX/gl_projects_$mr"; done  # the MRs below have no pipeline
echo me > "$FX/gl_login"; echo '[]' > "$FX/gl_projects_me_2Fapp_merge_requests_state_opened_source_branch_scratch"; echo '[]' > "$FX/gl_projects_acme_2Fapp_merge_requests_state_opened_source_branch_scratch"
(cd "$GL" && bash "$R/bin/pr-steps" preflight 'none, because the test repo has no UI' >/dev/null && bash "$R/bin/pr-steps" approach "$T/approach.md" >/dev/null)
check "a commit in a checkout of a GitLab repo isn't held to gh's account" 0 "$(bg 'git -c user.name=Someone -c user.email=me@example.com commit -q --allow-empty -m x' "$GL")"
check "GitLab: ssh://git@gitlab.com:22/ is the same own namespace" 0 "$(bg 'git push ssh://git@gitlab.com:22/me/app.git HEAD:scratch' "$GL")"
check "GitLab: a push to its own namespace with no MR passes; to a group's repo, or an open MR's branch, it is blocked, naming why" "0 2 1 2 1" \
  "$(bg 'git push origin HEAD:scratch' "$GL") $(bg 'git push git@gitlab.com:acme/app.git HEAD:scratch' "$GL") $(grep -c "acme/app isn't me's" "$T/err") $(echo '[{"web_url":"https://gitlab.com/me/app/-/merge_requests/4","draft":true}]' > "$FX/gl_projects_me_2Fapp_merge_requests_state_opened_source_branch_scratch"; bg 'git push origin HEAD:scratch' "$GL") $(grep -c 'updates https://gitlab.com/me/app/-/merge_requests/4' "$T/err")"
# pull-request step 5 comes before the build and the draft PR: a branch with no approach record opens no PR or MR, draft or not, and updates no open one
NA="$TASKW/mr-b"; git init -q -b mr-b "$NA"; git -C "$NA" -c user.name=t -c user.email=t@t commit -q --allow-empty -m a; git -C "$NA" remote add origin git@gitlab.com:me/app.git; quick "$NA"
echo '[{"web_url":"https://gitlab.com/me/app/-/merge_requests/5","draft":true}]' > "$FX/gl_projects_me_2Fapp_merge_requests_state_opened_source_branch_mr-b"
printf '%s\n**State: draft** (my bug check is still running)\n\nRoutes after vike(app) skip the auth +middleware. This PR runs it first.\n' '<img src="https://github.com/claude.png" width="20" height="20" alt="Claude">' > "$T/na.md"; sha256sum "$T/na.md" | cut -d' ' -f1 > "$T/na.md.gate"
na() { for c in "gh pr create --draft --repo o/r --title \"\$(cat /w/drafts/title.md)\" --body-file $T/na.md" "gh api repos/o/r/pulls -f title=x -f head=mr-b -f base=main -F body=@$T/na.md" \
                'glab mr create --draft --title x' 'glab api projects/me%2Fapp/merge_requests -X POST -f source_branch=mr-b -f target_branch=main -f title=x' 'git push origin HEAD:mr-b'; do
    printf '%s %s ' "$(MERGEWORTHY_WATCHER=off bg "$c" "$NA")" "$(grep -c 'pull-request step 5).*pr-steps approach <work folder>/approach.md' "$T/err")"; done | xargs; }
check "BLOCK: with no approach record, a draft gh pr create, gh api POST pulls, a draft glab mr create, glab api POST merge_requests and a push updating an open MR, naming step 5" "2 1 2 1 2 1 2 1 2 1" "$(na)"
echo '[]' > "$FX/gl_projects_acme_2Fapp_merge_requests_state_opened_source_branch_mr-b"
check "a collaboration push updating no PR or MR needs no approach record" 0 "$(MERGEWORTHY_WATCHER=off bg 'git push git@gitlab.com:acme/app.git HEAD:mr-b' "$NA")"
api_forms() { for c in "GH_REPO=o/r gh api 'repos/{owner}/{repo}/pulls' -f title=x -f head=mr-b -f base=main -F body=@$T/na.md" "gh api /repos/o/r/pulls -f title=x -f head=mr-b -f base=main -F body=@$T/na.md" \
                       "gh api https://api.github.com/repos/o/r/pulls -f title=x -f head=mr-b -f base=main -F body=@$T/na.md" "gh api https://github.example.com/api/v3/repos/o/r/pulls -f title=x -f head=mr-b -f base=main -F body=@$T/na.md" \
                       'glab api api/v4/projects/me%2Fapp/merge_requests -X POST -f source_branch=mr-b -f target_branch=main -f title=x' "glab api 'projects/me%2Fapp/merge_requests?foo=bar' -X POST -f source_branch=mr-b -f target_branch=main -f title=x" \
                       'glab api https://gitlab.com/api/v4/projects/me%2Fapp/merge_requests -X POST -f source_branch=mr-b -f target_branch=main -f title=x'; do
    printf '%s ' "$(MERGEWORTHY_WATCHER=off bg "$c" "$NA")"; done | xargs; }
check "BLOCK: with no approach record, a PR or MR created through the API in each form gh and glab take ({owner}/{repo}, a leading slash, a full URL, GitHub Enterprise's, api/v4/, a query)" "2 2 2 2 2 2 2" "$(api_forms)"
check "BLOCK: an issue opened through the API in those forms, outside a work folder, in a repo no watcher covers, naming it with its host" "2 1 2 1 2 1 2 1" \
  "$(bg "GH_REPO=nobody/x gh api 'repos/{owner}/{repo}/issues' -f title=x -F body=@$T/na.md" "$T") $(grep -c 'no running watcher of this task or session covers nobody/x' "$T/err") $(bg "glab api '/api/v4/projects/nobody%2Fx/issues?x=1' -X POST -f title=x" "$T") $(grep -c 'no running watcher of this task or session covers gitlab.com/nobody/x' "$T/err") $(bg 'glab api https://gitlab.example.com/api/v4/projects/nobody%2Fx/issues -X POST -f title=x' "$T") $(grep -c 'no running watcher of this task or session covers gitlab.example.com/nobody/x' "$T/err") $(bg "gh api https://github.example.com/api/v3/repos/nobody/x/issues -f title=x -F body=@$T/na.md" "$T") $(grep -c 'no running watcher of this task or session covers github.example.com/nobody/x' "$T/err")"
check "BLOCK: an issue or MR opened through the API by a project's numeric id, outside a work folder, since which project it is can't be told, naming that" "2 1" \
  "$(bg 'glab api projects/123/issues -X POST -f title=x' "$T") $(grep -c "can't tell which repo this acts on" "$T/err")"
check "a GitLab project path through the API is on --hostname's or GITLAB_HOST's host" "2 1 2 1" \
  "$(bg 'glab api --hostname gl.example.com projects/nobody%2Fx/issues -X POST -f title=x' "$T") $(grep -c 'no running watcher of this task or session covers gl.example.com/nobody/x' "$T/err") $(bg 'GITLAB_HOST=https://h.example.com glab api projects/nobody%2Fx/issues -X POST -f title=x' "$T") $(grep -c 'no running watcher of this task or session covers h.example.com/nobody/x' "$T/err")"
(cd "$NA" && bash "$R/bin/pr-steps" approach "$T/approach.md" >/dev/null)
check "each passes once the branch has its approach record" "0 0 0 0 0 0 0 0 0 0" "$(na)"
check "the API forms pass too" "0 0 0 0 0 0 0" "$(api_forms)"
# GitLab: two ready MRs of ours that change one file are checked merged before the second goes ready or takes a push (#188)
NH=$(git -C "$NA" rev-parse HEAD); for k in verify shape reverify fresh gates; do echo "$k $T/x 2026-11-15T00:00:00Z" >> "$HOME/.claude/pr-steps/$NH"; done
GLL="$FX/gl_projects_me_2Fapp_merge_requests_state_opened_scope_created_by_me_per_page_100"
gll() { # the other MR's draft, target branch, head, one file and overflow: our open MRs on me/app, !5 this one (branch mr-b)
  printf '[{"iid":5,"draft":false,"target_branch":"main","source_branch":"mr-b","sha":"%s"},{"iid":8,"draft":%s,"target_branch":"%s","source_branch":"other","sha":"%s"}]' "$NH" "$1" "$2" "$3" > "$GLL"
  printf '{"changes":[{"old_path":"a.py","new_path":"a.py"},{"old_path":"b.py","new_path":"b.py"}],"overflow":false}' > "$FX/gl_projects_me_2Fapp_merge_requests_5_changes"
  printf '{"changes":[{"old_path":"%s","new_path":"%s"}],"overflow":%s}' "$4" "$4" "$5" > "$FX/gl_projects_me_2Fapp_merge_requests_8_changes"; }
echo '[{"web_url":"https://gitlab.com/me/app/-/merge_requests/5","draft":false}]' > "$FX/gl_projects_me_2Fapp_merge_requests_state_opened_source_branch_mr-b"
glb() { for v in 5 current https___gitlab.com_me_app_-_merge_requests_5; do prhead "$NA" "$FX/glmr_view_$v" https://gitlab.com/me/app/-/merge_requests/5; done; MERGEWORTHY_WATCHER=off bg "$1" "$NA"; }
gll false main d0d0d0d0 b.py false
check "GitLab, BLOCK: glab mr update --ready, -r and by the current branch, and a push to a ready MR while another ready MR of ours changes one of its files, naming it and the file (#188)" "2 1 2 2 2 1" \
  "$(glb 'glab mr update 5 --ready') $(grep -c 'gitlab.com/me/app!8, also yours and ready, changes b.py' "$T/err") $(glb 'glab mr update 5 -r') $(glb 'glab mr update --ready') $(glb 'git push origin HEAD:mr-b') $(grep -c 'gitlab.com/me/app!., also yours and ready' "$T/err")"
check "GitLab, BLOCK: glab mr update N --ready=true at another head, naming it" "2 1" "$(echo '{"sha":"1111111111111111111111111111111111111111","web_url":"https://gitlab.com/me/app/-/merge_requests/6"}' > "$FX/glmr_view_6"; glb 'glab mr update 6 --ready=true --yes') $(grep -c "merge_requests/6's head 1111111111 ready" "$T/err")"
check "GitLab, BLOCK: a glab mr create opening its MR ready, with no push or with a source branch GitLab makes, saying to open it as a draft" "2 1 2 1" \
  "$(glb 'glab mr create --title x --push=false --yes') $(grep -c "opens it ready.*open it with --draft, then .glab mr update <N> --ready. from its checkout" "$T/err") $(glb 'glab mr create --title x --create-source-branch --yes') $(grep -c "opens it ready.*glab mr update <N> --ready" "$T/err")"
echo "union $T/u.log 2026-11-15T00:00:00Z d0d0d0d0" >> "$HOME/.claude/pr-steps/$NH"
check "GitLab: a union record naming the other's head passes them; a new head on the other MR blocks again" "0 0 2" "$(glb 'glab mr update 5 --ready') $(glb 'git push origin HEAD:mr-b') $(gll false main e1e1e1e1 b.py false; glb 'glab mr update 5 --ready')"
check "GitLab: no shared file, the other a draft or on another target branch: passes" "0 0 0" \
  "$(gll false main e1e1e1e1 c.py false; glb 'glab mr update 5 --ready') $(gll true main e1e1e1e1 b.py false; glb 'glab mr update 5 --ready') $(gll false dev e1e1e1e1 b.py false; glb 'glab mr update 5 --ready')"
check "GitLab, BLOCK: an overflowing change list counts as shared; glab failing to list blocks, asking to retry" "2 2 1" \
  "$(gll false main e1e1e1e1 z.py true; glb 'glab mr update 5 --ready') $(mv "$GLL" "$GLL.off"; glb 'glab mr update 5 --ready') $(grep -c 'glab couldn.t read your open MRs of gitlab.com/me/app.*retry once glab answers' "$T/err")"
mv "$GLL.off" "$GLL"
git -C "$NA" checkout -q -b gbare; git -C "$NA" -c user.name=t -c user.email=t@t commit -q --allow-empty -m b -m 'Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>'; quick "$NA"; (cd "$NA" && bash "$R/bin/pr-steps" approach "$T/approach.md" >/dev/null); git -C "$NA" checkout -q mr-b
gll false main e1e1e1e1 c.py false
check "GitLab, BLOCK: a push of another branch to a ready MR is held to that branch's converge records, not HEAD's: none blocks; its own five pass" "2 1 0" \
  "$(glb 'git push origin gbare:mr-b') $(grep -c 'out of draft and its pushed commit' "$T/err") $(rec5 "$(git -C "$NA" rev-parse gbare)"; glb 'git push origin gbare:mr-b')"
gll false main e1e1e1e1 b.py false
echo '[{"web_url":"https://gitlab.com/me/app/-/merge_requests/5","draft":true}]' > "$FX/gl_projects_me_2Fapp_merge_requests_state_opened_source_branch_mr-b"
check "GitLab: a push to a draft MR passes beside an overlapping ready one" 0 "$(glb 'git push origin HEAD:mr-b')"
echo '{"head_pipeline":null,"draft":true}' > "$FX/gl_projects_me_2Fapp_merge_requests_5"
check "GitLab, BLOCK: a title update dropping the Draft prefix (glab mr update --title, glab api PUT), naming the MR; a numeric project id, which can't be told; a Draft title, or a retitle of a ready MR, passes" "2 1 2 2 1 0 0" \
  "$(glb 'glab mr update 5 --title Ready') $(grep -c 'gitlab.com/me/app!8, also yours and ready' "$T/err") $(glb 'glab api projects/me%2Fapp/merge_requests/5 -X PUT -f title=Ready') $(glb 'glab api projects/1/merge_requests/5 -X PUT -f title=Ready') $(grep -c "can't tell which project this .glab api. call acts on" "$T/err") $(glb "glab mr update 5 --title 'Draft: Ready'") $(echo '{"head_pipeline":null,"draft":false}' > "$FX/gl_projects_me_2Fapp_merge_requests_5"; glb 'glab mr update 5 --title Ready')"
echo '{"head_pipeline":null,"draft":true}' > "$FX/gl_projects_me_2Fapp_merge_requests_5"
check "GitLab: glab mr update --wip with a title keeps the MR a draft, so no ready check runs" 0 "$(glb 'glab mr update 5 --wip --title Ready')"
SBM="$FX/gl_projects_me_2Fapp_merge_requests_state_opened_source_branch_mr-b"; cp "$SBM" "$T/sbm.keep"; echo '[{"iid":9,"draft":false}]' > "$SBM"  # the checked-out branch's MR is another, ready one
check "GitLab, BLOCK: a title update takes the MR it acts on as the defects check does (mr_target): after an option's value, or by its URL whatever -R says, naming the overlap" "2 1 2 1" \
  "$(glb 'glab mr update --milestone 6 5 --title Ready') $(grep -c 'gitlab.com/me/app!8, also yours and ready' "$T/err") $(glb 'glab mr update https://gitlab.com/me/app/-/merge_requests/5 --title Ready -R gitlab.com/me/other') $(grep -c 'gitlab.com/me/app!8, also yours and ready' "$T/err")"
mv "$T/sbm.keep" "$SBM"
printf '{"title":"Ready"}' > "$NA/body.json"; printf '{"title":"Draft: Ready"}' > "$T/body.json"; printf false > "$T/false.txt"; printf dev > "$T/base.txt"
GPUT='glab api projects/me%2Fapp/merge_requests/5 -X PUT'
check "GitLab, BLOCK: an API PUT taking an MR out of draft from another checkout, naming its head" "2 1" "$(prhead "$NA" "$FX/glmr_view_5" https://gitlab.com/me/app/-/merge_requests/5; MERGEWORTHY_WATCHER=off bg "$GPUT -f draft=false" "$TCO") $(grep -c "https://gitlab.com/me/app/-/merge_requests/5's head $(git -C "$NA" rev-parse --short=10 HEAD) ready" "$T/err")"
check "GitLab, BLOCK: an API PUT to an MR taking fields from a file or stdin (--input, relative after a cd too; a value starting with @), saying to pass them literally; literal fields stay checked, naming the MR, and a Draft title passes" "2 1 2 2 2 1 2 2 1 0" \
  "$(MERGEWORTHY_WATCHER=off bg "cd $NA && $GPUT --input body.json" "$T") $(grep -c 'pass them literally with -f <field>=<value>, or use .glab mr update.' "$T/err") $(glb "$GPUT --input -") $(glb "$GPUT -F draft=@$T/false.txt -f target_branch=dev") $(glb "$GPUT -f title=Ready -F target_branch=@$T/base.txt") $(grep -c 'pass them literally' "$T/err") $(glb "$GPUT -f title=@$T/base.txt") $(glb "$GPUT -f title=Ready") $(grep -c 'gitlab.com/me/app!8, also yours and ready' "$T/err") $(glb "$GPUT -f 'title=Draft: Ready'")"
gll false dev e1e1e1e1 b.py false
check "GitLab, BLOCK: a title update, --ready or an API PUT that also retargets the MR checks the new target branch, naming the MR there; staying on its own passes" "2 1 2 2 1 0" \
  "$(glb 'glab mr update 5 --title Ready --target-branch dev') $(grep -c 'gitlab.com/me/app!8, also yours and ready, changes b.py' "$T/err") $(glb 'glab mr update 5 --ready --target-branch dev') $(glb "$GPUT -f title=Ready -f target_branch=dev") $(grep -c 'gitlab.com/me/app!8, also yours and ready' "$T/err") $(glb 'glab mr update 5 --title Ready')"
echo '{"head_pipeline":null,"draft":false}' > "$FX/gl_projects_me_2Fapp_merge_requests_5"
check "GitLab, BLOCK: retargeting a ready MR onto an overlapping ready MR's branch (glab mr update --target-branch, an API PUT of target_branch), naming it; onto its own branch, or a draft MR's retarget, passes" "2 1 2 1 0 0 0" \
  "$(glb 'glab mr update 5 --target-branch dev') $(grep -c 'gitlab.com/me/app!8, also yours and ready, changes b.py' "$T/err") $(glb "$GPUT -f target_branch=dev") $(grep -c 'gitlab.com/me/app!8, also yours and ready' "$T/err") $(glb 'glab mr update 5 --target-branch main') $(echo '{"head_pipeline":null,"draft":true}' > "$FX/gl_projects_me_2Fapp_merge_requests_5"; glb 'glab mr update 5 --target-branch dev') $(glb "$GPUT -f target_branch=dev")"
echo '{"head_pipeline":null}' > "$FX/gl_projects_me_2Fapp_merge_requests_5"
rm "$GLL" "$FX"/gl_projects_me_2Fapp_merge_requests_[58]_changes
# a push is held to the approach of each branch it publishes, whichever is checked out
git -C "$NA" checkout -q -b unrelated
echo '[{"web_url":"https://gitlab.com/me/app/-/merge_requests/6","draft":true}]' > "$FX/gl_projects_me_2Fapp_merge_requests_state_opened_source_branch_unrecorded"
check "a push of a recorded branch passes from an unrecorded one; of an unrecorded branch with an open MR, from a recorded one, it blocks, naming the branch" "0 2 1" \
  "$(MERGEWORTHY_WATCHER=off bg 'git push origin mr-b:mr-b' "$NA") $( (cd "$NA" && bash "$R/bin/pr-steps" approach "$T/approach.md" >/dev/null); git -C "$NA" branch -q unrecorded; MERGEWORTHY_WATCHER=off bg 'git push origin unrecorded:unrecorded' "$NA") $(grep -c 'unrecorded has no approach record' "$T/err")"
# a PR or MR create is held to the record of the branch it names (--head, -H owner:branch, --source-branch, -s, head=, source_branch=), else the checked-out one
named() { for c in 'glab mr create --draft --source-branch unrecorded --title x' 'glab mr create --draft -s unrecorded --title x' \
    "gh pr create --draft --repo o/r --title \"\$(cat /w/drafts/title.md)\" --body-file $T/na.md --head $1" "gh pr create --draft --repo o/r --title \"\$(cat /w/drafts/title.md)\" --body-file $T/na.md -H someone:$1" \
    "gh api repos/o/r/pulls -f title=x -f head=someone:$1 -f base=main -F body=@$T/na.md" "glab api projects/me%2Fapp/merge_requests -X POST -f source_branch=$1 -f target_branch=main -f title=x"; do
    printf '%s %s ' "$(MERGEWORTHY_WATCHER=off bg "${c//unrecorded/$1}" "$NA")" "$(grep -c "$1 has no approach record" "$T/err")"; done | xargs; }
check "BLOCK: from a recorded checkout, a PR or MR create naming a branch with no record, in each form, naming it" "2 1 2 1 2 1 2 1 2 1 2 1" "$(named unrecorded)"
check "from a checkout with no record, a PR or MR create naming a recorded branch passes, in each form" "0 0 0 0 0 0 0 0 0 0 0 0" "$(git -C "$NA" checkout -q unrecorded; named mr-b; git -C "$NA" checkout -q unrelated)"
git -C "$NA" branch -q fresh; echo '[]' > "$FX/gl_projects_me_2Fapp_merge_requests_state_opened_source_branch_fresh"
check "BLOCK: a push updating an open MR needs the record of every branch it publishes, a new one beside it too, naming it" "2 1" \
  "$(MERGEWORTHY_WATCHER=off bg 'git push origin mr-b:mr-b fresh:fresh' "$NA") $(grep -c 'fresh has no approach record' "$T/err")"
ghpr() { python3 -c 'import json,sys; print(json.dumps({"data": {"viewer": {"login": "me"}, "repository": {"owner": {"login": "me"}, **{f"b{i}": {"associatedPullRequests": {"nodes": [{"url": "https://github.com/me/app/pull/7", "isDraft": True}] if x == "pr" else []}} for i, x in enumerate(sys.argv[1:])}}}}))' "$@" > "$FX/graphql_me"; }
check "BLOCK: the same on GitHub, naming it" "2 1" \
  "$(ghpr pr none; MERGEWORTHY_WATCHER=off bg 'git push https://github.com/me/app.git mr-b:mr-b fresh:fresh' "$NA") $(grep -c 'fresh has no approach record' "$T/err")"
echo '[{"web_url":"https://gitlab.com/acme/app/-/merge_requests/9","draft":true}]' > "$FX/gl_projects_acme_2Fapp_merge_requests_state_opened_source_branch_fresh"
check "BLOCK: a push updating an open MR of a group's GitLab project (not the login's) needs the record too, naming it" "2 1" \
  "$(MERGEWORTHY_WATCHER=off bg 'git push git@gitlab.com:acme/app.git fresh:fresh' "$NA") $(grep -c 'fresh has no approach record' "$T/err")"
# an MR's failing jobs are read from its head pipeline through glab, on the MR's host
git -C "$NA" checkout -q fresh; (cd "$NA" && bash "$R/bin/pr-steps" approach "$T/approach.md" >/dev/null); git -C "$NA" checkout -q unrelated
echo '{"head_pipeline":{"id":77}}' > "$FX/gl_projects_acme_2Fapp_merge_requests_9"
echo '[{"name":"flaky","status":"failed","allow_failure":true}]' > "$FX/gl_projects_acme_2Fapp_pipelines_77_jobs_scope[]_failed_scope[]_canceled_per_page_100"
check "a push updating a draft MR of a group's GitLab project passes with its approach recorded and only an allowed-to-fail job failing" 0 \
  "$(MERGEWORTHY_WATCHER=off bg 'git push git@gitlab.com:acme/app.git fresh:fresh' "$NA")"
echo '[{"name":"lint","status":"failed"}]' > "$FX/gl_projects_acme_2Fapp_pipelines_77_jobs_scope[]_failed_scope[]_canceled_per_page_100"
check "BLOCK: the same push while the MR's pipeline has a failed job its gate log doesn't name, naming the job and the MR" "2 1" \
  "$(MERGEWORTHY_WATCHER=off bg 'git push git@gitlab.com:acme/app.git fresh:fresh' "$NA") $(grep -c 'these CI jobs fail (https://gitlab.com/acme/app/-/merge_requests/9).*"lint"' "$T/err")"
python3 -c 'import json; print(json.dumps([{"name": f"flaky-{i}", "status": "failed", "allow_failure": True} for i in range(100)]))' > "$FX/gl_projects_acme_2Fapp_pipelines_77_jobs_scope[]_failed_scope[]_canceled_per_page_100"
echo '[{"name":"lint","status":"failed"}]' > "$FX/gl_projects_acme_2Fapp_pipelines_77_jobs_scope[]_failed_scope[]_canceled_per_page_100.page2"
check "BLOCK: the same with the failed job on the second page of the pipeline's jobs, behind 100 allowed-to-fail ones, naming it" "2 1" \
  "$(MERGEWORTHY_WATCHER=off bg 'git push git@gitlab.com:acme/app.git fresh:fresh' "$NA") $(grep -c 'these CI jobs fail (https://gitlab.com/acme/app/-/merge_requests/9).*"lint"' "$T/err")"
tr_cmd 'cd /tmp/x && git push origin HEAD:fix'
check "a session that pushed, with no scope.md in a work folder it used, is told to write one (stop-lint reads its git commands)" "2 1" "$(slj 'Pushed the fix.') $(grep -c 'no work folder it used has a scope.md' "$T/err")"
check "the parses a stop made are kept for the session's next stop, which blocks the same" "1 2" "$(ls "$HOME/.claude/mergeworthy-parses/s-fc.json" | wc -l) $(slj 'Pushed the fix.')"
# a stop reads only what the transcript gained since the last stop, and blocks as a read of every line does: each pair is the stop
# from the kept facts, then from none
KF="$HOME/.claude/mergeworthy-folds"; F='GENUINE-FORK: irreversible: publish as 0.1.0, or 1.0.0; I recommend 0.1.0; regression: none'
twice() { local a; a=$(slj "$@"); rm -rf "$KF"; echo "$a $(slj "$@")"; }
say() { python3 -c 'import json,sys; sys.stdout.write(json.dumps({"type":"assistant","message":{"content":[{"type":"text","text":sys.argv[1]}]}}) + sys.argv[2])' "$1" "${2-$'\n'}" >> "$T/tr.jsonl"; }
rm -rf "$KF"; forks "$F"; k1=$(slj); say '#21 is ready.'
check "a fork sent before the kept facts' last stop is still sent once: blocks, as a read of every line" "0 1 2 2" "$k1 $(ls "$KF" | wc -l) $(twice "$F")"
rm -rf "$KF"; forks '#20 is in review.'; slj >/dev/null; h=$(say "$F" ''; tail -c 40 "$T/tr.jsonl"); python3 -c 'import sys; p=sys.argv[1]; b=open(p,"rb").read(); open(p,"wb").write(b[:-40])' "$T/tr.jsonl"
k1=$(slj); printf '%s\n' "$h" >> "$T/tr.jsonl"; say 'Done.'
check "a last line written halfway at a stop is read whole at the next" "0 2 2" "$k1 $(twice "$F")"
rm -rf "$KF"; forks "$F" 'a'; slj >/dev/null; forks 'b'
check "a transcript rewritten shorter is read from its start" "0 0" "$(twice "$F")"
rm -rf "$KF"; forks "$F" 'a'; slj >/dev/null; forks 'bb' 'c' 'some longer text than before'
check "a transcript rewritten in place is read from its start" "0 0" "$(twice "$F")"
rm -rf "$KF"; pad=$(printf 'x%.0s' $(seq 70000)); forks "${pad:0:5000}" "$F" "$pad"; slj >/dev/null; forks "${pad:0:5000}" "${F/GENUINE-FORK/genuine-fork}" "$pad" && mv "$T/tr.jsonl" "$T/tr2.jsonl"; cp "$T/tr2.jsonl" "$T/tr.jsonl"
check "a transcript replaced by another file, with the same start and end, is read from its start" "0 0" "$(twice "$F")"
rm -rf "$KF"; forks '#20 is in review.' 'a'; slj >/dev/null
python3 -c 'import glob,json,sys; sys.path.insert(0, sys.argv[1]); import report; [p]=glob.glob(sys.argv[2] + "/*.json"); k=json.load(open(p)); k["facts"]["forks_before_last"]=dict.fromkeys(report.forks(sys.argv[3]), 1); json.dump(k, open(p, "w"))' "$R/hooks" "$KF" "$F"
rm -rf "$T/hk2"; mkdir "$T/hk2"; cp -r "$R/hooks" "$T/hk2/hooks"; echo "# another version" >> "$T/hk2/hooks/transcript_facts.py"
check "the kept facts are what the next stop reads; another version of the code reads every line again" "2 0" "$(slj "$F") $(R="$T/hk2" slj "$F")"
keep() { rm -rf "$KF"; forks '#20 is in review.' 'a'; slj >/dev/null; for p in "$KF"/*.json; do printf '%s' "$1" > "$p"; done; slj "$F"; }
check "a kept file left empty or cut short is read again from the start" "0 0" "$(keep '') $(keep '{"version": "')"
mkdir -p "$HOME/.mergeworthy/work/tilde"; printf 'Tier: S, because one fix\n' > "$HOME/.mergeworthy/work/tilde/scope.md"
tr_cmd 'cd ~/.mergeworthy/work/tilde && git push origin HEAD:fix'
check "a session that pushed from a work folder it spelled with ~, which has a scope.md, isn't told to write one" "0 0" "$(slj 'Pushed the fix.') $(grep -c 'no work folder it used has a scope.md' "$T/err")"
check "the same with the folder spelled \$HOME/... and \${HOME}/..." "0 0 0 0" \
  "$(tr_cmd 'cd "$HOME/.mergeworthy/work/tilde" && git push origin HEAD:fix'; slj 'Pushed the fix.') $(grep -c 'no work folder it used has a scope.md' "$T/err") $(tr_cmd 'cd ${HOME}/.mergeworthy/work/tilde && git push origin HEAD:fix'; slj 'Pushed the fix.') $(grep -c 'no work folder it used has a scope.md' "$T/err")"
# a work folder the session touched only with the Write tool, writing its scope.md, counts (an Antigravity session, 2026-12-06)
mkdir -p "$HOME/.mergeworthy/work/written"; printf 'Tier: S, because one fix\n' > "$HOME/.mergeworthy/work/written/scope.md"
python3 -c 'import json,sys; print(json.dumps({"type":"user","message":{"content":"go"}})); print(json.dumps({"type":"assistant","message":{"content":[{"type":"tool_use","name":"Skill","id":"k1","input":{"skill":"mergeworthy:task"}},{"type":"tool_use","name":"Write","id":"w1","input":{"file_path":sys.argv[1],"content":"Tier: S, because one fix\n"}}]}}))' "$HOME/.mergeworthy/work/written/scope.md" > "$T/tr.jsonl"
check "a session whose only touch of its work folder is a Write of its scope.md isn't told to write one" "0 0" "$(slj 'Done.') $(grep -c 'no work folder it used has a scope.md' "$T/err")"
# a plain question answered (no task, work folder, push, post, watcher or agent) is no mergeworthy work: no check-in, no hand-back check
qa() { python3 -c 'import json,sys
print(json.dumps({"type":"user","message":{"content":"can you access ssh the opensource machine?"}}))
print(json.dumps({"type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash","id":"b1","input":{"command":"hostname"}}]}}))
print(json.dumps({"type":"assistant","message":{"content":[{"type":"text","text":sys.argv[1]}]}}))' "$1" > "$T/tr.jsonl"; }
QA1="No. This session runs on a different box, not opensource. T3 Code also runs on this machine, so I can give you a pairing link if you want to use it from a phone."
QA2="opensource doesn't show up in this machine's Tailscale peer list. If the firewall note is out of date and you want me to test it, say so and I'll check port 22."
check "a plain Q&A answer (the user's 'can you access ssh the opensource machine?' session) gets no check-in and no hand-back block" "0 0 0" "$(qa "$QA1"; ci qa-1) $(qa "$QA1"; slj) $(qa "$QA2"; slj)"
# the check-in asks only where work can still be waiting: a work folder it worked in, an agent it started, a Monitor
python3 -c 'import json
print(json.dumps({"type":"user","message":{"content":"make me four fox images, then pause"}}))
print(json.dumps({"type":"assistant","message":{"content":[{"type":"tool_use","name":"Skill","id":"s1","input":{"skill":"mergeworthy:task"}}]}}))
print(json.dumps({"type":"assistant","message":{"content":[{"type":"text","text":"All four images are generated."}]}}))' > "$T/tr.jsonl"
check "a session that only opened the task skill gets no check-in" "0 0" "$(ci qa-2) $(grep -c 'Before you stop' "$T/err")"
CIW="$HOME/.mergeworthy/work/ci"; mkdir -p "$CIW"; printf 'Tier: 0, because one answer\n\n- [x] answer it\n' > "$CIW/scope.md"
check "a session in a work folder still gets the check-in" "2 1" "$(qa 'Answered.'; ci qa-3 "$CIW") $(grep -c 'Before you stop' "$T/err")"
# a stop the user typed holds through the machine's notices after it, until they write again
held() { python3 -c 'import json,sys
for who, text in zip(sys.argv[1::2], sys.argv[2::2]):
    print(json.dumps({"type": who, "message": {"content": text if who == "user" else [{"type": "text", "text": text}]}}))
    if who == "user" and text.startswith("fix"): print(json.dumps({"type": "assistant", "message": {"content": [{"type": "tool_use", "name": "Skill", "id": "s1", "input": {"skill": "mergeworthy:task"}}]}}))' \
  user 'fix the thing' "$@" > "$T/tr.jsonl"; ci "held-$RANDOM" "$TASKW"; }
check "a typed stop, then a watcher's and a finished task's notice: the turn ends with no check and no check-in, though scope.md has an open box; BLOCK: once the user writes again" "0 0 0 0 0 0 2" \
  "$(held user 'can you stop work please dont waste money' assistant 'Stopped.' user $'Watcher events in /w/events.log (mergeworthy:reply):\n### o/r#1 comment 2 by bob' assistant 'Held.' user 'Delegated task node:x [completed]: done' assistant 'Held.') $(wc -c < "$T/err") \
$(held user 'Stooooppoopp' assistant 'Stopped.') $(held user 'pause until I say continue' assistant 'Paused.') \
$(held user 'Please pause the work until I get back' assistant 'Paused.') $(held user 'stop 🙏' assistant 'Stopped.') $(held user 'állj' assistant 'Stopped.' user 'ok go on' assistant 'Held.')"
check "BLOCK: a stop in what a T3 scheduled task or another agent sent is no stop the user typed" 2 \
  "$(held user '[T3 Code: the agent in T3 thread "t" sent this message, not the user.] Check the open PRs, then pause' assistant 'Stopped.')"
check "a stop or pause is a message that opens by asking for one of the work itself, or ends with \"then pause\"" "True True True True True True True True True True False False False False False False False False False False" \
  "$(PYTHONPATH="$R/hooks" python3 -c 'import steward, sys; print(*(steward.asks_stop(t) for t in sys.argv[1:]))' 'stop the work now' 'Stooooooooopppppppppppp' 'Állj meg' 'Please pause the work' \
     'make me four fox images, then pause' 'pause until I say continue' 'Please pause the work until I get back' 'stop…' 'pause 🙏' 'pause and wait for my approval' "don't stop" 'ne állj meg' 'stop-lint blocks too often' 'stop using sonnet' \
     'stop the dev server and restart it' 'pause the video at 0:12 and screenshot it' 'stop /tmp/server and restart it' 'stop ./server.sh and restart it' 'stop.sh' 'stop:x')"
tr_file $'#20 is in review.\n\nGENUINE-FORK: irreversible: publish as 0.1.0, or 1.0.0; I recommend 0.1.0; regression: none' work
check "a message ending with a GENUINE-FORK line waits on the user: no check-in" 0 "$(ci qa-4)"
tr_file "$QA2" work
check "the same answer in a session that started an agent is a hand-back" 2 "$(slj)"
tr_file 'I have nothing else to start. The review waits on the maintainer, and the watcher will tell me when that happens.' work
check "'the watcher will tell me when' is no hand-back; 'Tell me when' and 'or ask me to' are" "0 2 2" "$(slj) $(slj 'Tell me when to re-check CI.') $(slj 'I can rerun it, or ask me to stop.')"
# ---------- pre-bash-guard: a code file's 6th change on the branch waits for `pr-steps finality` ----------
SP="$T/simp"; git init -q -b main "$SP"; sc() { git -C "$SP" -c user.name=t -c user.email=t@t commit -q --trailer 'Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>' "$@"; }
echo 0 > "$SP/a.py"; mkdir "$SP/tests"; echo 0 > "$SP/tests/a_test.py"; git -C "$SP" add -A; sc -m base
git -C "$SP" update-ref refs/remotes/origin/main HEAD; git -C "$SP" checkout -q -b fix; (cd "$SP" && bash "$R/bin/pr-steps" preflight 'none, because no UI' >/dev/null && bash "$R/bin/pr-steps" approach "$T/approach.md" >/dev/null)
for i in 1 2 3 4 5 6; do echo "d$i" >> "$SP/a.py"; sc -am "d$i"; done; echo d7 >> "$SP/a.py"; git -C "$SP" add a.py
check "before the branch's first review, a code file's 7th change passes: building counts nothing" 0 "$(bg 'git commit -m d7' "$SP")"
sc -m d7; printf 'NO LOOP B COMMITS\n' > "$T/rv.md"; (cd "$SP" && bash "$R/bin/pr-steps" reverify "$T/rv.md" >/dev/null) || echo "pr-steps verify failed in the patch-gate setup"
for i in 1 2 3 4; do echo "p$i" >> "$SP/a.py"; sc -am "p$i"; done
echo p5 >> "$SP/a.py"; r5=$(bg 'git commit -am p5' "$SP"); sc -am p5
echo p6 >> "$SP/a.py"; r6=$(bg 'git commit -am p6' "$SP"); n6=$(grep -c 'a.py would get a 6th change.*finality pass' "$T/err")
check "BLOCK: the 6th change staged by the same command, by a git add before the commit or a path on it" "2 2" "$(bg 'git add a.py && git commit -m p6' "$SP") $(bg 'git commit -m p6 a.py' "$SP")"
echo t >> "$SP/tests/a_test.py"
check "a commit of other paths (--only) after the same command's git add of the 6th change passes: the commit leaves it out" 0 "$(bg 'git add a.py && git commit --only -m t tests/a_test.py' "$SP")"
SQ="$T/simpq"; git init -q -b main "$SQ"; qc() { git -C "$SQ" -c user.name=t -c user.email=t@t commit -q --trailer 'Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>' "$@"; }
echo 0 > "$SQ/a file.py"; echo 0 > "$SQ/ár.py"; git -C "$SQ" add -A; qc -m base; git -C "$SQ" update-ref refs/remotes/origin/main HEAD; git -C "$SQ" checkout -q -b fix
echo 1 | tee -a "$SQ/a file.py" >> "$SQ/ár.py"; qc -am reviewed
(cd "$SQ" && bash "$R/bin/pr-steps" preflight 'none, because no UI' >/dev/null && bash "$R/bin/pr-steps" approach "$T/approach.md" >/dev/null && bash "$R/bin/pr-steps" reverify "$T/rv.md" >/dev/null)
echo q0 >> "$SQ/ár.py"; qc -am q0
for i in 1 2 3 4 5 6; do echo "q$i" | tee -a "$SQ/a file.py" >> "$SQ/ár.py"; [ $i = 6 ] && git -C "$SQ" add -A || qc -am "q$i"; done
check "BLOCK: a staged 6th and 7th change to files named with a space and a non-ASCII letter, naming each with its count" "2 1" "$(bg 'git commit -m q6' "$SQ") $(grep -c 'a file.py would get a 6th change, ár.py a 7th on this branch' "$T/err")"
git -C "$SP" checkout -q a.py; echo t >> "$SP/tests/a_test.py"; git -C "$SP" add tests
check "a code file's 5th change on the branch passes; its 6th is refused, naming it; a test-only commit passes" "0 2 1 0" "$r5 $r6 $n6 $(bg 'git commit -m t' "$SP")"
echo p5b >> "$SP/a.py"; git -C "$SP" add a.py
check "an amend of the 5th change is no 6th" 0 "$(bg 'git commit --amend --no-edit' "$SP")"
git -C "$SP" checkout -q HEAD -- a.py
sc -m t; printf 'Class: each patch narrows which lines a counts\nDISTINCT\n' > "$T/simp.md"
check "BLOCK: pr-steps simplify is gone, and a finality record needs its Pinnacle and Plan lines" "1 1" "$(cd "$SP" && bash "$R/bin/pr-steps" simplify "$T/simp.md" 2>/dev/null >/dev/null; echo $?) $(cd "$SP" && bash "$R/bin/pr-steps" finality "$T/simp.md" 2>/dev/null >/dev/null; echo $?)"
printf 'Pinnacle: use one rule\nPlan:\n' > "$T/fin0.md"; printf 'Pinnacle: use one rule\nPlan:\nfold the patches into that rule\n' > "$T/fin1.md"
check "BLOCK: a finality record with an empty Plan, or a Plan with no numbered step" "1 1" "$(cd "$SP" && bash "$R/bin/pr-steps" finality "$T/fin0.md" 2>/dev/null >/dev/null; echo $?) $(cd "$SP" && bash "$R/bin/pr-steps" finality "$T/fin1.md" 2>/dev/null >/dev/null; echo $?)"
printf 'Pinnacle: one rule decides which lines a counts\nPlan:\n1. fold the patches into that rule\n' > "$T/fin.md"
(cd "$SP" && bash "$R/bin/pr-steps" finality "$T/fin.md" >/dev/null)
echo p6 >> "$SP/a.py"; git -C "$SP" add a.py
check "with a finality record on the head, the 6th change passes" 0 "$(bg 'git commit -m p6' "$SP")"
for i in 7 8 9 10 11 12; do echo "p$i" >> "$SP/a.py"; git -C "$SP" add a.py; sc -m "p$i"; done  # 6 changes since the record, made without the hook
echo p13 >> "$SP/a.py"; git -C "$SP" add a.py; r13=$(bg 'git commit -m p13' "$SP"); (cd "$SP" && bash "$R/bin/pr-steps" finality "$T/fin.md" >/dev/null)
check "BLOCK: a 7th change; a finality record on the head that holds the 6th unblocks it" "2 0" "$r13 $(bg 'git commit -m p13' "$SP")"
# a plan of n steps lets each file the branch changed by its record take LIMIT + n changes, the last plan recorded on a head counting; a file new after it, LIMIT
printf 'Pinnacle: one rule decides which lines a counts\nPlan:\n1. fold the patches\n2. drop the special case\n3. rename the rule\n' > "$T/fin3.md"
printf 'Pinnacle: one rule decides which lines a counts\nPlan:\n1. fold the patches into that rule\n' > "$T/fin1b.md"
sc -m p13; (cd "$SP" && bash "$R/bin/pr-steps" finality "$T/fin1b.md" >/dev/null && bash "$R/bin/pr-steps" finality "$T/fin3.md" >/dev/null)
for i in 1 2 3 4 5 6; do echo "n$i" >> "$SP/n.py"; git -C "$SP" add n.py; [ $i = 6 ] || sc -m "n$i"; done; rn6=$(bg 'git commit -m n6' "$SP"); git -C "$SP" checkout -q HEAD -- n.py
for i in 1 2 3 4 5 6 7; do echo "q$i" >> "$SP/a.py"; sc -am "q$i"; done
echo q8 >> "$SP/a.py"; git -C "$SP" add a.py; r8=$(bg 'git commit -m q8' "$SP"); sc -m q8; echo q9 >> "$SP/a.py"; git -C "$SP" add a.py
check "BLOCK: after a 1-step, then a 3-step plan recorded on one head, a file new after them at its 6th change; a planned file's 8th passes, its 9th is refused naming its budget" "2 0 2 1" \
  "$rn6 $r8 $(bg 'git commit -m q9' "$SP") $(grep -c 'a.py would get a 9th change (its recorded plan allows 8)' "$T/err")"
# merges: a merge of the base, being made or in the history, is no change, and a finality record on a merge commit counts
SM="$T/simpm"; git init -q -b main "$SM"; mc() { if [ "$1" = commit ]; then shift; git -C "$SM" -c user.name=t -c user.email=t@t commit --trailer "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>" "$@"; else git -C "$SM" -c user.name=t -c user.email=t@t "$@"; fi; }
seq 1 10 > "$SM/a.py"; git -C "$SM" add -A; mc commit -q -m base
git -C "$SM" update-ref refs/remotes/origin/main HEAD; git -C "$SM" checkout -q -b fix; (cd "$SM" && bash "$R/bin/pr-steps" preflight 'none, because no UI' >/dev/null && bash "$R/bin/pr-steps" approach "$T/approach.md" >/dev/null)
(cd "$SM" && bash "$R/bin/pr-steps" reverify "$T/rv.md" >/dev/null)
for i in 1 2 3 4 5; do echo "p$i" >> "$SM/a.py"; mc commit -qam "p$i"; done
base_edit() { mc checkout -q main; sed -i "$1s/.*/main$1/" "$SM/a.py"; mc commit -qam "main$1"; git -C "$SM" update-ref refs/remotes/origin/main HEAD; mc checkout -q fix; mc merge -q --no-commit origin/main >/dev/null; }
base_edit 1
check "committing a merge of the base is no change, though the branch changed its file 5 times" 0 "$(bg 'git commit --no-edit' "$SM")"
# so is one bringing in a base edit of a file changed 5 times since a review on the branch's own commit
SM2="$T/simpm2"; git init -q -b main "$SM2"; seq 1 10 > "$SM2/a.py"; git -C "$SM2" add -A; git -C "$SM2" -c user.name=t -c user.email=t@t commit -q -m base
git -C "$SM2" update-ref refs/remotes/origin/main HEAD; git -C "$SM2" checkout -q -b fix; echo r >> "$SM2/a.py"; git -C "$SM2" -c user.name=t -c user.email=t@t commit -qam reviewed
(cd "$SM2" && bash "$R/bin/pr-steps" preflight 'none, because no UI' >/dev/null && bash "$R/bin/pr-steps" approach "$T/approach.md" >/dev/null && bash "$R/bin/pr-steps" reverify "$T/rv.md" >/dev/null)
for i in 1 2 3 4 5; do echo "m$i" >> "$SM2/a.py"; git -C "$SM2" -c user.name=t -c user.email=t@t commit -qam "m$i" --trailer "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"; done
git -C "$SM2" checkout -q main; sed -i 1s/.*/main1/ "$SM2/a.py"; git -C "$SM2" -c user.name=t -c user.email=t@t commit -qam main1; git -C "$SM2" update-ref refs/remotes/origin/main HEAD
git -C "$SM2" checkout -q fix; git -C "$SM2" -c user.name=t -c user.email=t@t merge -q --no-commit origin/main >/dev/null
check "committing a merge that brings in a base edit of a file changed 5 times since the review is no change" 0 "$(bg 'git commit --no-edit' "$SM2")"
git -C "$SM2" -c user.name=t -c user.email=t@t commit -q --no-edit; echo m6 >> "$SM2/a.py"; git -C "$SM2" add a.py
check "BLOCK: the change after that merge is the 6th" 2 "$(bg 'git commit -m m6' "$SM2")"
mc commit -q --no-edit; (cd "$SM" && bash "$R/bin/pr-steps" finality "$T/fin.md" >/dev/null)
for i in 6 7 8; do echo "p$i" >> "$SM/a.py"; mc commit -qam "p$i"; done; echo p9 >> "$SM/a.py"; git -C "$SM" add a.py
check "a finality record on a merge commit starts the counts over" 0 "$(bg 'git commit -m p9' "$SM")"
mc commit -q -m p9; base_edit 2; mc commit -q --no-edit; echo p10 >> "$SM/a.py"; git -C "$SM" add a.py
check "a merge of the base in the history is no change either: the 5th change since the record passes" 0 "$(bg 'git commit -m p10' "$SM")"
mc commit -q -m p10; mc checkout -q -b side; for i in 1 2 3 4 5 6; do echo "s$i" >> "$SM/b.py"; mc add b.py; mc commit -qm "s$i"; done
mc checkout -q fix; mc merge -q --no-ff --no-edit side; echo f1 >> "$SM/b.py"; git -C "$SM" add b.py
check "the commits a merge of another branch brings in are not the branch's own: its next change of their file passes" 0 "$(bg 'git commit -m f1' "$SM")"
# a long branch: a commit 30 commits after the review starts as many git processes as one right after it (#204)
SL="$T/simpl"; git init -q -b main "$SL"; lc() { git -C "$SL" -c user.name=t -c user.email=t@t commit -q --trailer 'Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>' "$@"; }
echo 0 > "$SL/a.py"; git -C "$SL" add -A; lc -m base; git -C "$SL" update-ref refs/remotes/origin/main HEAD; git -C "$SL" checkout -q -b fix; echo 1 >> "$SL/a.py"; lc -am reviewed
(cd "$SL" && bash "$R/bin/pr-steps" preflight 'none, because no UI' >/dev/null && bash "$R/bin/pr-steps" approach "$T/approach.md" >/dev/null && bash "$R/bin/pr-steps" reverify "$T/rv.md" >/dev/null)
mkdir "$T/gitn"; printf '#!/bin/sh\necho >> "%s"\nexec "%s" "$@"\n' "$T/gitn/n" "$(command -v git)" > "$T/gitn/git"; chmod +x "$T/gitn/git"
gitn() { : > "$T/gitn/n"; echo "$(PATH="$T/gitn:$PATH" bg 'git commit -m l' "$SL") $(wc -l < "$T/gitn/n")"; }  # the commit's exit code, the git processes the guard started
echo 2 >> "$SL/a.py"; git -C "$SL" add a.py; n1=$(gitn); lc -m l
for i in $(seq 30); do echo 0 > "$SL/b$i.py"; git -C "$SL" add "b$i.py"; lc -m "b$i"; done; echo 3 >> "$SL/a.py"; git -C "$SL" add a.py; n31=$(gitn)
check "a commit on a branch 30 commits longer passes with the same number of git processes" "0 0 0" "${n1% *} ${n31% *} $((${n31#* } - ${n1#* }))"
# a suite named test<Name> is a test: its changes are no drift (#93's demo/testRun.ts); src/util.ts is code
SH="$TASKW/suite"; mkdir -p "$SH/demo" "$SH/src"; git init -q -b main "$SH"; hc() { git -C "$SH" -c user.name=t -c user.email=t@t commit -q --trailer 'Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>' "$@"; }
echo 'export const testRun = () => {}' > "$SH/demo/testRun.ts"; echo "import { testRun } from './testRun'; testRun('pnpm run dev')" > "$SH/demo/test-dev.test.ts"; echo 'export const util = 0' > "$SH/src/util.ts"
git -C "$SH" add -A; hc -m base; git -C "$SH" update-ref refs/remotes/origin/main HEAD; git -C "$SH" remote add origin git@gitlab.com:acme/app.git; git -C "$SH" checkout -q -b suite
echo '[]' > "$FX/gl_projects_acme_2Fapp_merge_requests_state_opened_source_branch_suite"
echo 0 >> "$SH/demo/test-dev.test.ts"; hc -am reviewed; (cd "$SH" && bash "$R/bin/pr-steps" preflight 'none, because no UI' >/dev/null && bash "$R/bin/pr-steps" approach "$T/approach.md" >/dev/null && bash "$R/bin/pr-steps" reverify "$T/rv.md" >/dev/null)
for i in 1 2 3 4 5 6; do echo "// $i" >> "$SH/demo/testRun.ts"; hc -am "suite $i"; done; quick "$SH"
rs=$(MERGEWORTHY_WATCHER=off bg 'git push git@gitlab.com:acme/app.git HEAD:suite' "$SH")
for i in 1 2 3 4 5 6; do echo "// $i" >> "$SH/src/util.ts"; hc -am "util $i"; done; quick "$SH"
check "a push after 6 changes to demo/testRun.ts since the review passes; after 6 to src/util.ts, blocked, naming it" "0 2 1" \
  "$rs $(MERGEWORTHY_WATCHER=off bg 'git push git@gitlab.com:acme/app.git HEAD:suite' "$SH") $(grep -c 'src/util.ts got a 6th change' "$T/err")"
# the push judges the commits it publishes, not HEAD: a clean branch pushed from a drifting HEAD, a drifting one from a clean HEAD
git -C "$SH" branch other suite~6; echo '[]' > "$FX/gl_projects_acme_2Fapp_merge_requests_state_opened_source_branch_other"; ro=$(MERGEWORTHY_WATCHER=off bg 'git push git@gitlab.com:acme/app.git other' "$SH")
git -C "$SH" checkout -q other
check "a push of a branch without drift from a drifting HEAD passes; BLOCK: a push of the drifting branch from a clean HEAD, naming its file and the branch to record on" "0 2 1" \
  "$ro $(MERGEWORTHY_WATCHER=off bg 'git push git@gitlab.com:acme/app.git suite' "$SH") $(grep -c 'src/util.ts got a 6th change on suite: .*pr-steps finality <the plan>` with suite checked out' "$T/err")"
# whether a pushed file is build output is read from the pushed commit's .gitattributes, not the checkout's
echo 'src/util.ts linguist-generated' > "$SH/.gitattributes"; git -C "$SH" add .gitattributes; git -C "$SH" -c user.name=t -c user.email=t@t commit -qm attr
rc=$(MERGEWORTHY_WATCHER=off bg 'git push git@gitlab.com:acme/app.git suite' "$SH")
git -C "$SH" checkout -q -b gen suite; echo 'src/util.ts linguist-generated' > "$SH/.gitattributes"; git -C "$SH" add .gitattributes; git -C "$SH" -c user.name=t -c user.email=t@t commit -qm attr; quick "$SH"
echo '[]' > "$FX/gl_projects_acme_2Fapp_merge_requests_state_opened_source_branch_gen"; git -C "$SH" checkout -q -b plain suite~6
check "BLOCK: a push of the drifting file the checkout alone marks generated; a push of a branch that marks it generated itself passes" "2 0" \
  "$rc $(MERGEWORTHY_WATCHER=off bg 'git push git@gitlab.com:acme/app.git gen' "$SH")"
# a commit pushed to another branch (`<sha>:plain`) is named by its sha: the finality record goes on it, not on plain's tip
echo '[]' > "$FX/gl_projects_acme_2Fapp_merge_requests_state_opened_source_branch_plain"; SU=$(git -C "$SH" rev-parse suite)
check "BLOCK: a push of a drifting commit to another branch, naming the commit to record on" "2 1" \
  "$(MERGEWORTHY_WATCHER=off bg "git push git@gitlab.com:acme/app.git $SU:plain" "$SH") $(grep -c "src/util.ts got a 6th change on $SU: .*with $SU checked out" "$T/err")"
# a Git without check-attr --source (before 2.40) reads the checkout's attributes: pushing the checked-out branch that marks it generated passes
mkdir "$T/git239"; printf '#!/bin/sh\ncase " $* " in *" check-attr --source "*) echo "error: unknown option %s" >&2; exit 129;; esac\nexec "%s" "$@"\n' "'source'" "$(command -v git)" > "$T/git239/git"; chmod +x "$T/git239/git"
git -C "$SH" checkout -q gen
check "with a Git that has no check-attr --source, a push of the checked-out branch that marks its file generated passes" 0 "$(PATH="$T/git239:$PATH" MERGEWORTHY_WATCHER=off bg 'git push git@gitlab.com:acme/app.git gen' "$SH")"
# a push that makes a tag of a drifting branch or commit publishes no branch: no drift refusal
git -C "$SH" checkout -q other; for v in 1 2; do echo '[]' > "$FX/gl_projects_acme_2Fapp_merge_requests_state_opened_source_branch_refs_tags_review-v$v"; done
check "a push of a drifting branch, or its commit, to a new tag passes" "0 0" \
  "$(MERGEWORTHY_WATCHER=off bg 'git push origin suite:refs/tags/review-v1' "$SH") $(MERGEWORTHY_WATCHER=off bg "git push origin $SU:refs/tags/review-v2" "$SH")"
echo '[]' > "$FX/gl_projects_acme_2Fapp_merge_requests_state_opened_source_branch_refs_tags_review-v3"
check "BLOCK: a push that makes a tag of a commit without a gate record: the records check still runs" "2 1" \
  "$(MERGEWORTHY_WATCHER=off bg 'git push origin other:refs/tags/review-v3' "$SH") $(grep -c 'has no passing gate record' "$T/err")"
# a tag beside a branch skips drift for the tag alone: the branch pushed with it is still judged
for v in 4 5; do echo '[]' > "$FX/gl_projects_acme_2Fapp_merge_requests_state_opened_source_branch_refs_tags_review-v$v"; done
check "a push of a clean branch with a tag of the drifting one passes; BLOCK: a push of the drifting branch with a tag, naming its file" "0 2 1" \
  "$(MERGEWORTHY_WATCHER=off bg 'git push origin plain suite:refs/tags/review-v4' "$SH") $(MERGEWORTHY_WATCHER=off bg 'git push origin suite plain:refs/tags/review-v5' "$SH") $(grep -c 'src/util.ts got a 6th change on suite' "$T/err")"
# a maintainer's commits (no agent trailer) aren't the agent's drift: blocked as a "17th change" with 14 of them brillout's
SO="$T/simpo"; git init -q -b main "$SO"; oc() { git -C "$SO" -c user.name=t -c user.email=t@t commit -q "$@"; }; ac() { oc --trailer 'Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>' "$@"; }
echo 0 > "$SO/a.py"; git -C "$SO" add -A; oc -m base; git -C "$SO" update-ref refs/remotes/origin/main HEAD; git -C "$SO" checkout -q -b fix; echo 1 >> "$SO/a.py"; ac -am reviewed
(cd "$SO" && bash "$R/bin/pr-steps" preflight 'none, because no UI' >/dev/null && bash "$R/bin/pr-steps" approach "$T/approach.md" >/dev/null && bash "$R/bin/pr-steps" reverify "$T/rv.md" >/dev/null)
for i in 1 2 3 4 5 6 7 8; do echo "m$i" >> "$SO/a.py"; oc -am "m$i"; done; echo a1 >> "$SO/a.py"; git -C "$SO" add a.py
check "8 commits without the agent's trailer on a file count nothing: the agent's next change of it passes" 0 "$(bg 'git commit -m a1' "$SO")"
for i in 1 2 3 4 5; do echo "a$i" >> "$SO/a.py"; ac -am "a$i"; done; echo a6 >> "$SO/a.py"; git -C "$SO" add a.py
check "BLOCK: the agent's own 6th change among them is still refused, counted as its 6th" "2 1" "$(bg 'git commit -m a6' "$SO") $(grep -c 'a.py would get a 6th change' "$T/err")"
# build output is no drift: dist/ and files .gitattributes marks linguist-generated, rebuilt with each source change; the source still counts, and so does build/ (hand-written build scripts in some repos)
SD="$T/simpd"; git init -q -b main "$SD"; dc() { git -C "$SD" -c user.name=t -c user.email=t@t commit -q --trailer 'Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>' "$@"; }
mkdir -p "$SD/swap/dist" "$SD/build" "$SD/gen"; echo 'gen/** linguist-generated' > "$SD/.gitattributes"; built() { for f in swap/dist/claude-swap.mjs gen/api.ts build/bundle.js src.ts; do echo "$1" >> "$SD/$f"; done; }
built 0; git -C "$SD" add -A; dc -m base; git -C "$SD" update-ref refs/remotes/origin/main HEAD; git -C "$SD" checkout -q -b fix; built r; dc -am reviewed
(cd "$SD" && bash "$R/bin/pr-steps" preflight 'none, because no UI' >/dev/null && bash "$R/bin/pr-steps" approach "$T/approach.md" >/dev/null && bash "$R/bin/pr-steps" reverify "$T/rv.md" >/dev/null)
for i in 1 2 3 4 5; do built "b$i"; dc -am "b$i"; done; built b6; git -C "$SD" add swap gen
check "a build bundle's 6th rebuild passes: swap/dist/ and a linguist-generated file are build output" 0 "$(bg 'git commit -m b6' "$SD")"
git -C "$SD" add build
check "BLOCK: a build/ file's 6th change, naming it alone" "2 1 0" "$(bg 'git commit -m b6' "$SD") $(grep -c 'build/bundle.js would get a 6th change' "$T/err") $(grep -c 'claude-swap.mjs\|api.ts' "$T/err")"
git -C "$SD" reset -q build; git -C "$SD" add src.ts
check "BLOCK: the hand-written source's 6th change beside them, naming it alone" "2 1 0" "$(bg 'git commit -m b6' "$SD") $(grep -c 'src.ts would get a 6th change' "$T/err") $(grep -c 'claude-swap.mjs\|api.ts\|bundle.js' "$T/err")"
# a record is also a note under refs/notes/drift, which git copies through an amend and a rebase and every worktree reads; a squash made by a reset and a commit has none
# rc <repo> <commit args>: an agent commit; its Fixture trailer gives each fixture's commits their own SHAs, so no two share a record
rc() { git -C "$1" -c user.name=t -c user.email=t@t commit -q --trailer 'Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>' --trailer "Fixture: ${1##*/}" "${@:2}"; }
# fx <dir>: a repo on main with a.py, origin/main at its base, on a new branch fix
fx() { git init -q -b main "$1"; echo 0 > "$1/a.py"; git -C "$1" add -A; rc "$1" -m base; git -C "$1" update-ref refs/remotes/origin/main HEAD; git -C "$1" checkout -q -b fix; }
# pre <dir> [<step> <out>]: its preflight and approach, then that step recorded on HEAD
pre() { (cd "$1" && bash "$R/bin/pr-steps" preflight 'none, because no UI' >/dev/null && bash "$R/bin/pr-steps" approach "$T/approach.md" >/dev/null && { [ -z "${2:-}" ] || bash "$R/bin/pr-steps" "$2" "$3" >/dev/null; }); }
SR="$T/simpr"; fx "$SR"; echo 1 >> "$SR/a.py"; rc "$SR" -am reviewed
git -C "$SR" config notes.rewriteRef refs/notes/commits; pre "$SR" reverify "$T/rv.md"
for i in 1 2 3 4 5; do echo "r$i" >> "$SR/a.py"; rc "$SR" -am "r$i"; done
git -C "$SR" worktree add -q -b impl "$T/simpw" fix~5; pre "$T/simpw"
for i in 1 2 3 4 5; do echo "w$i" >> "$T/simpw/a.py"; rc "$T/simpw" -am "w$i"; done
# rebased inside the worktree onto a newer main, the reviewed commit has a new SHA, so only its note can count the review there
git -C "$SR" checkout -q main; echo 0 > "$SR/c.py"; git -C "$SR" add c.py; rc "$SR" -m main0; git -C "$SR" update-ref refs/remotes/origin/main HEAD; git -C "$SR" checkout -q fix
git -C "$T/simpw" rebase -q origin/main; echo w6 >> "$T/simpw/a.py"; git -C "$T/simpw" add a.py
check "BLOCK: an implementer's worktree on another branch, made from the reviewed head and rebased there onto a newer main, counts its 6th change" "2 1" "$(bg 'git commit -m w6' "$T/simpw") $(grep -c 'a.py would get a 6th change' "$T/err")"
(cd "$SR" && bash "$R/bin/pr-steps" finality "$T/fin.md" >/dev/null); rc "$SR" --amend -m 'Edited subject'; echo r6 >> "$SR/a.py"; git -C "$SR" add a.py
check "an amend of the subject of the head holding the finality record keeps it: the next change passes" 0 "$(bg 'git commit -m r6' "$SR")"
for i in 6 7 8 9 10 11; do echo "r$i" >> "$SR/a.py"; rc "$SR" -am "r$i"; done
git -C "$SR" checkout -q main; echo 0 > "$SR/b.py"; git -C "$SR" add b.py; rc "$SR" -m main1; git -C "$SR" update-ref refs/remotes/origin/main HEAD; git -C "$SR" checkout -q fix; git -C "$SR" rebase -q origin/main
echo r12 >> "$SR/a.py"; git -C "$SR" add a.py
check "BLOCK: a rebase keeps the finality record and its 1-step plan: the 7th change since it is refused" "2 1" "$(bg 'git commit -m r12' "$SR") $(grep -c 'a.py would get a 7th change (its recorded plan allows 6)' "$T/err")"
SU="$T/simpu"; fx "$SU"; echo 1 > "$SU/ár.py"; git -C "$SU" add ár.py; rc "$SU" -m reviewed; pre "$SU" reverify "$T/rv.md"; (cd "$SU" && bash "$R/bin/pr-steps" finality "$T/fin3.md" >/dev/null)
for i in 1 2 3 4 5 6 7; do echo "u$i" >> "$SU/ár.py"; rc "$SU" -am "u$i"; done; echo u8 >> "$SU/ár.py"; git -C "$SU" add ár.py; ru8=$(bg 'git commit -m u8' "$SU"); rc "$SU" -m u8; echo u9 >> "$SU/ár.py"; git -C "$SU" add ár.py
check "a planned file named with a non-ASCII letter gets its plan's budget: its 8th change after a 3-step plan passes; BLOCK: its 9th, naming it" "0 2 1" \
  "$ru8 $(bg 'git commit -m u9' "$SU") $(grep -c 'ár.py would get a 9th change (its recorded plan allows 8)' "$T/err")"
# only the branch's own commits make a file planned: one a merge of main brought in before the plan keeps LIMIT
SG="$T/simpmb"; fx "$SG"; echo 1 >> "$SG/a.py"; rc "$SG" -am reviewed; pre "$SG" reverify "$T/rv.md"
git -C "$SG" checkout -q main; echo 0 > "$SG/upstream.py"; git -C "$SG" add upstream.py; rc "$SG" -m upstream; git -C "$SG" update-ref refs/remotes/origin/main HEAD
git -C "$SG" checkout -q fix; git -C "$SG" -c user.name=t -c user.email=t@t merge -q --no-edit origin/main; (cd "$SG" && bash "$R/bin/pr-steps" finality "$T/fin3.md" >/dev/null)
for i in 1 2 3 4 5; do echo "g$i" >> "$SG/upstream.py"; rc "$SG" -am "g$i"; done; echo g6 >> "$SG/upstream.py"; git -C "$SG" add upstream.py
check "BLOCK: a file a merge of main brought in before a 3-step plan, at its 6th change, naming it with no plan budget" "2 1" \
  "$(bg 'git commit -m g6' "$SG") $(grep -c 'upstream.py would get a 6th change on' "$T/err")"
# a plan's steps end at its next heading: a numbered list under a later heading adds none
# a plan's steps are its lines numbered 1, 2, 3… in turn: a later list restarting at 1 ends them; headings, fences and other lines don't
# pn <dir> <plan text>: the plan lines of the finality note that text records on a reviewed head
pn() { fx "$1"; echo 1 >> "$1/a.py"; rc "$1" -am reviewed; pre "$1" reverify "$T/rv.md"; printf 'Pinnacle: one rule decides which lines a counts\nPlan:\n%s' "$2" > "$1.md"
  (cd "$1" && bash "$R/bin/pr-steps" finality "$1.md" >/dev/null); git -C "$1" notes --ref=drift show HEAD | grep '^plan'; }
check "a 1-step plan, then an indented ## Tests heading with its own 1. and 2., records plan 1; a 2-step plan with a fenced column-one # comment between its steps records plan 2" "plan 1 plan 2" \
  "$(pn "$T/plansteps-heading" $'1. fold the patches\n\n  ## Tests\n1. a case\n2. another case\n') $(pn "$T/plansteps-fence" $'1. fold the patches\n```sh\n# comment\n```\n2. drop the special case\n')"
# a clone of the branch, in the same home, has no drift note: the plan comes from the finality's record, which carries its size
PC="$T/plan-c1"; plan12=; for i in $(seq 12); do plan12+="$i. step $i"$'\n'; done; pn "$PC" "$plan12" >/dev/null
for i in 1 2 3 4 5 6 7; do echo "c$i" >> "$PC/a.py"; rc "$PC" -am "c$i"; done; git clone -q -b fix "$PC" "$PC-clone" 2>/dev/null; git -C "$PC-clone" remote set-head origin main
dr() { python3 -c "import sys; sys.path.insert(0, '$R/hooks'); import drift; print(drift.over(sys.argv[1]))" "$1"; }
check "a clone of a branch whose finality recorded a 12-step plan, which has no drift note, gives no drift after 7 changes to the planned file, as the first clone" "{} {}" "$(dr "$PC") $(dr "$PC-clone")"
git -C "$SR" reset -q --soft origin/main; rc "$SR" -m squashed; for i in 1 2 3 4 5; do echo "s$i" >> "$SR/a.py"; rc "$SR" -am "s$i"; done; echo s6 >> "$SR/a.py"; git -C "$SR" add a.py; rs=$(bg 'git commit -m s6' "$SR")
(cd "$SR" && bash "$R/bin/pr-steps" reverify "$T/rv.md" >/dev/null); for i in 6 7 8 9 10; do echo "s$i" >> "$SR/a.py"; rc "$SR" -am "s$i"; done; echo s11 >> "$SR/a.py"; git -C "$SR" add a.py
check "a squash of the reviewed branch by a reset and a commit counts nothing; BLOCK: the 6th change since its next review" "0 2" "$rs $(bg 'git commit -m s11' "$SR")"
check "pr-steps adds refs/notes/drift to notes.rewriteRef beside the value it had" "refs/notes/commits refs/notes/drift" "$(git -C "$SR" config --get-all notes.rewriteRef | tr '\n' ' ' | sed 's/ $//')"
# a recorder whose global config alone has the rewriteRef still adds it to the repo, so an amend from a home without it keeps the note
SG="$T/simpg"; fx "$SG"; echo g >> "$SG/a.py"; rc "$SG" -am reviewed
printf '[notes]\n\trewriteRef = refs/notes/drift\n' > "$T/gcfg"; (cd "$SG" && export GIT_CONFIG_GLOBAL="$T/gcfg" && bash "$R/bin/pr-steps" preflight 'none, because no UI' >/dev/null && bash "$R/bin/pr-steps" approach "$T/approach.md" >/dev/null && bash "$R/bin/pr-steps" reverify "$T/rv.md" >/dev/null)
rc "$SG" --amend -m 'reviewed, subject edited'; for i in 1 2 3 4 5; do echo "g$i" >> "$SG/a.py"; rc "$SG" -am "g$i"; done; echo g6 >> "$SG/a.py"; git -C "$SG" add a.py
check "a recorder with notes.rewriteRef in its global config alone adds it to the repo; BLOCK: the 6th change after an amend from another home" "refs/notes/drift 2" "$(git -C "$SG" config --local --get-all notes.rewriteRef) $(bg 'git commit -m g6' "$SG")"
# a squash in a rebase joins the reviewed commit's note onto the squashed commit, by design: a fixup and an empty commit squashed into it keep its review
for q in fixup empty; do SA="$T/simpa-$q"; fx "$SA"
  echo 1 >> "$SA/a.py"; rc "$SA" -am reviewed; pre "$SA" reverify "$T/rv.md"
  if [ $q = fixup ]; then echo 2 >> "$SA/a.py"; rc "$SA" -a --fixup=HEAD; git -C "$SA" -c sequence.editor=true rebase -q -i --autosquash origin/main
  else rc "$SA" --allow-empty -m 'why the change'; git -C "$SA" -c sequence.editor="sed -i 2s/^pick/squash/" -c core.editor=true rebase -q -i --keep-empty origin/main; fi
  for i in 1 2 3 4 5; do echo "a$i" >> "$SA/a.py"; rc "$SA" -am "a$i"; done; echo a6 >> "$SA/a.py"; git -C "$SA" add a.py
  check "BLOCK: the 6th change after a$([ $q = empty ] && echo 'n') $q commit was squashed into the reviewed commit, which keeps its review by design" "1 2" "$(git -C "$SA" rev-list --count origin/main..HEAD~5) $(bg 'git commit -m a6' "$SA")"
done
# a clean rebase onto an upstream edit two lines above the reviewed line, which moves it, keeps the review; so do a rebase that resets the author date and one with a conflict
SW="$T/simpw2"; git init -q -b main "$SW"; seq 1 12 | sed 's/.*/v& = &/' > "$SW/a.py"; git -C "$SW" add -A; rc "$SW" -m base; git -C "$SW" update-ref refs/remotes/origin/main HEAD
git -C "$SW" checkout -q -b fix; echo 'v = "a b"' >> "$SW/a.py"; sed -i 's/^v6 = 6$/v6 = 66/' "$SW/a.py"; rc "$SW" -am reviewed
pre "$SW" reverify "$T/rv.md"
for i in 1 2 3 4 5; do echo "w$i" >> "$SW/a.py"; rc "$SW" -am "w$i"; done
git -C "$SW" checkout -q main; sed -i 's/^v4 = 4$/v4 = 44\nv4b = 4/' "$SW/a.py"; rc "$SW" -am up; git -C "$SW" update-ref refs/remotes/origin/main HEAD; git -C "$SW" checkout -q fix; git -C "$SW" rebase -q origin/main
echo w6 >> "$SW/a.py"; git -C "$SW" add a.py; rr=$(bg 'git commit -m w6' "$SW")
rv_=(); for b in date conflict; do SV="$T/simpv-$b"; git init -q -b main "$SV"; echo 'v = 1' > "$SV/a.py"; git -C "$SV" add -A; rc "$SV" -m base; git -C "$SV" update-ref refs/remotes/origin/main HEAD; git -C "$SV" checkout -q -b fix
  sed -i 's/^v = 1$/v = 2/' "$SV/a.py"; GIT_AUTHOR_DATE=2021-01-01T00:00:00Z rc "$SV" -am reviewed
  pre "$SV" reverify "$T/rv.md"
  git -C "$SV" checkout -q main; if [ $b = date ]; then echo 0 > "$SV/b.py"; git -C "$SV" add b.py; else sed -i 's/^v = 1$/v = 3/' "$SV/a.py"; fi; rc "$SV" -am up
  git -C "$SV" update-ref refs/remotes/origin/main HEAD; git -C "$SV" checkout -q fix
  if [ $b = date ]; then git -C "$SV" rebase -q --reset-author-date origin/main
  else git -C "$SV" rebase -q origin/main >/dev/null 2>&1; echo 'v = 4' > "$SV/a.py"; git -C "$SV" add a.py; GIT_EDITOR=true git -C "$SV" -c user.name=t -c user.email=t@t rebase --continue >/dev/null 2>&1; fi
  for i in 1 2 3 4 5; do echo "w$i" >> "$SV/a.py"; rc "$SV" -am "w$i"; done; echo w6 >> "$SV/a.py"; git -C "$SV" add a.py; rv_[${#rv_[@]}]=$(bg 'git commit -m w6' "$SV")
done
check "BLOCK: the 6th change after a clean rebase onto an upstream edit near the reviewed line, a rebase that reset the author date, and a rebase with a conflict" "2 2 2" "$rr ${rv_[*]}"
# git's log output encoding and signature display change no record: a Latin-1 subject and a signed commit hold their review
for e in latin signed; do SE="$T/simpe-$e"; fx "$SE"
  if [ $e = latin ]; then git -C "$SE" config i18n.commitEncoding ISO-8859-1; git -C "$SE" config i18n.logOutputEncoding ISO-8859-1; echo 1 >> "$SE/a.py"; rc "$SE" -am "$(printf 'review Caf\xe9')"
  else ssh-keygen -q -t ed25519 -N '' -C t@t -f "$T/sign" <<< y >/dev/null; echo "t@t $(cat "$T/sign.pub")" > "$T/signers"; git -C "$SE" config gpg.format ssh; git -C "$SE" config user.signingkey "$T/sign"
    git -C "$SE" config gpg.ssh.allowedSignersFile "$T/signers"; git -C "$SE" config log.showSignature true; echo 1 >> "$SE/a.py"; rc "$SE" -S -am reviewed; fi
  pre "$SE" reverify "$T/rv.md"; rec=$?
  for i in 1 2 3 4 5; do echo "e$i" >> "$SE/a.py"; rc "$SE" -am "e$i"; done; echo e6 >> "$SE/a.py"; git -C "$SE" add a.py
  check "the review of a commit with git's $e output records; BLOCK: the 6th change since it" "0 2 1" "$rec $(bg 'git commit -m e6' "$SE") $(grep -c 'a.py would get a 6th change' "$T/err")"
done
# signature display, here on five signed edits after the review, adds nothing to what the count reads
SE="$T/simpe-signed5"; fx "$SE"
git -C "$SE" config gpg.format ssh; git -C "$SE" config user.signingkey "$T/sign"; git -C "$SE" config gpg.ssh.allowedSignersFile "$T/signers"; git -C "$SE" config log.showSignature true
echo s5 >> "$SE/a.py"; rc "$SE" -am reviewed; pre "$SE" reverify "$T/rv.md"
for i in 1 2 3 4 5; do echo "e$i" >> "$SE/a.py"; rc "$SE" -S -am "e$i"; done; echo e6 >> "$SE/a.py"; git -C "$SE" add a.py
check "BLOCK: the 6th change after five signed edits, with log.showSignature true" 2 "$(bg 'git commit -m e6' "$SE")"
# a second clone of a reviewed commit, which git clone gives no notes, reads the review from its record on that commit, as main does; the
# same pr-steps run there is refused as recorded already and notes nothing
SC="$T/simpc"; fx "$SC"
echo c >> "$SC/a.py"; rc "$SC" -am reviewed; pre "$SC" reverify "$T/rv.md"
SC2="$T/simpc2"; git clone -q -b fix "$SC" "$SC2"; git -C "$SC2" remote set-head origin main; pre "$SC2"
rc2=$(cd "$SC2" && bash "$R/bin/pr-steps" reverify "$T/rv.md" >/dev/null 2>&1; echo $?)
for i in 1 2 3 4 5; do echo "c$i" >> "$SC2/a.py"; rc "$SC2" -am "c$i"; done; echo c6 >> "$SC2/a.py"; git -C "$SC2" add a.py
check "a review run again in a second clone of its commit is refused as recorded and notes nothing; BLOCK: the 6th change since it there" "1 0 2" "$rc2 $(git -C "$SC2" notes --ref=drift list | wc -l) $(bg 'git commit -m c6' "$SC2")"
# a stacked top branch with its own finality merges up its bottom branch, whose newer commit holds a finality: only the top's own
# first-parent commits anchor, so its count runs from its own finality and its 3rd change since then passes
SPC="$T/simppc"; fx "$SPC"; git -C "$SPC" branch -m fix low; echo 1 > "$SPC/b.py"; git -C "$SPC" add b.py; GIT_COMMITTER_DATE=2026-01-01T00:00:01Z rc "$SPC" -m L1
git -C "$SPC" checkout -q -b top; pre "$SPC"; n=2
for i in 1 2 3; do echo "t$i" >> "$SPC/a.py"; GIT_COMMITTER_DATE=2026-01-01T00:00:0${n}Z rc "$SPC" -am "T$i"; n=$((n+1)); [ $i = 1 ] && pre "$SPC" reverify "$T/rv.md"; done
(cd "$SPC" && bash "$R/bin/pr-steps" finality "$T/fin.md" >/dev/null)
git -C "$SPC" checkout -q low; pre "$SPC"; echo 2 >> "$SPC/b.py"; GIT_COMMITTER_DATE=2026-01-01T00:00:06Z rc "$SPC" -am L2; pre "$SPC" reverify "$T/rv.md"; (cd "$SPC" && bash "$R/bin/pr-steps" finality "$T/fin.md" >/dev/null)
git -C "$SPC" checkout -q top; for i in 4 5; do echo "t$i" >> "$SPC/a.py"; GIT_COMMITTER_DATE=2026-01-01T00:00:0${n}Z rc "$SPC" -am "T$i"; n=$((n+1)); done
GIT_COMMITTER_DATE=2026-01-01T00:00:09Z git -C "$SPC" -c user.name=t -c user.email=t@t merge -q --no-edit low; echo t6 >> "$SPC/a.py"; git -C "$SPC" add a.py
check "a stacked top branch that merged up its bottom branch, whose newer commit holds a finality, counts from its own finality: its 3rd change since then passes" 0 "$(bg 'git commit -m T6' "$SPC")"
# a review whose report is named across two lines records like any other
SN="$T/simpn"; fx "$SN"
echo 1 >> "$SN/a.py"; rc "$SN" -am reviewed; cp "$T/rv.md" "$T/moved report"$'\n'"v1"
pre "$SN" reverify "$T/moved report"$'\n'"v1"
echo n1 >> "$SN/a.py"; git -C "$SN" add a.py; rn=$(bg 'git commit -m n1' "$SN"); rc "$SN" -m n1
for i in 2 3 4 5; do echo "n$i" >> "$SN/a.py"; rc "$SN" -am "n$i"; done; echo n6 >> "$SN/a.py"; git -C "$SN" add a.py
check "the first change after a review whose report is named across two lines passes; BLOCK: its 6th" "0 2" "$rn $(bg 'git commit -m n6' "$SN")"
# a finality report pr-steps refuses, here as already recorded for another step, notes nothing
{ cat "$T/fin.md"; echo 'NO LOOP B COMMITS'; } > "$T/fin2.md"; (cd "$SN" && bash "$R/bin/pr-steps" reverify "$T/fin2.md" >/dev/null)
check "BLOCK: a refused finality report leaves the 6th change refused" "1 2" "$(cd "$SN" && bash "$R/bin/pr-steps" finality "$T/fin2.md" >/dev/null 2>&1; echo $?) $(bg 'git commit -m n6' "$SN")"
# a checkout with no git identity still gets its note, which an amend then carries
SI="$T/simpi"; fx "$SI"; echo 1 >> "$SI/a.py"; rc "$SI" -am reviewed
pre "$SI"
ri=$(cd "$SI" && env -u GIT_AUTHOR_NAME -u GIT_AUTHOR_EMAIL -u GIT_COMMITTER_NAME -u GIT_COMMITTER_EMAIL -u EMAIL GIT_CONFIG_GLOBAL=/dev/null bash "$R/bin/pr-steps" reverify "$T/rv.md" >/dev/null 2>&1; echo $?)
rc "$SI" --amend -m 'reviewed, subject edited'; for i in 1 2 3 4 5; do echo "i$i" >> "$SI/a.py"; rc "$SI" -am "i$i"; done; echo i6 >> "$SI/a.py"; git -C "$SI" add a.py
check "a review recorded where git has no identity records its note; BLOCK: the 6th change since it, its subject amended" "0 2" "$ri $(bg 'git commit -m i6' "$SI")"
# so does one whose repo sets an email alone under user.useConfigOnly
SJ="$T/simpj"; fx "$SJ"; echo j >> "$SJ/a.py"; rc "$SJ" -am reviewed
git -C "$SJ" config user.email j@j; git -C "$SJ" config user.useConfigOnly true; pre "$SJ"
rj=$(cd "$SJ" && env -u GIT_AUTHOR_NAME -u GIT_AUTHOR_EMAIL -u GIT_COMMITTER_NAME -u GIT_COMMITTER_EMAIL -u EMAIL GIT_CONFIG_GLOBAL=/dev/null bash "$R/bin/pr-steps" reverify "$T/rv.md" >/dev/null 2>&1; echo $?)
rc "$SJ" --amend -m 'reviewed, subject edited'; for i in 1 2 3 4 5; do echo "j$i" >> "$SJ/a.py"; rc "$SJ" -am "j$i"; done; echo j6 >> "$SJ/a.py"; git -C "$SJ" add a.py
check "a review recorded where the repo sets user.email alone under user.useConfigOnly records its note; BLOCK: the 6th change since it, its subject amended" "0 2" "$rj $(bg 'git commit -m j6' "$SJ")"
# a drift note comes from pr-steps alone: git commands writing refs/notes/drift are refused, reading it and other notes refs pass
dn=; for c in 'git notes --ref=drift append -m finality HEAD' 'git notes --ref refs/notes/drift add -f -m finality HEAD' 'git -c core.notesRef=refs/notes/drift notes remove HEAD' \
  'git update-ref refs/notes/drift HEAD' "git push $T/notes.git refs/notes/drift" 'git notes --ref=drift show HEAD' 'git notes append -m mine HEAD'; do dn="$dn $(bg "$c" "$SN")$(grep -c 'refs/notes/drift are written by .pr-steps <step>' "$T/err")"; done
check "BLOCK: git notes add, append and remove on refs/notes/drift, update-ref and a push of it, naming pr-steps; git notes show of it and a note on another ref pass" " 21 21 21 21 21 00 00" "$dn"
# a finality whose drift note can't be written records nothing, even where its record's folder is read-only too, and the 6th change stays refused
SNF="$HOME/.claude/pr-steps/$(git -C "$SN" rev-parse HEAD)"; chmod a-w "$SN/.git/refs/notes" "$HOME/.claude/pr-steps"
f1=$(cd "$SN" && bash "$R/bin/pr-steps" finality "$T/fin.md" >/dev/null 2>&1; echo $?); chmod u+w "$SN/.git/refs/notes" "$HOME/.claude/pr-steps"
check "BLOCK: a finality whose drift note can't be written fails, records nothing and leaves the 6th change refused" "1 0 2" "$([ "$f1" = 0 ] || echo 1) $(grep -c '^finality ' "$SNF") $(bg 'git commit -m n6' "$SN")"
# a finality waiting on the drift notes' lock while another worktree records quick on the same commit leaves that record whole
git -C "$SN" worktree add -q --detach "$T/simpn2" HEAD; git -C "$SN" config core.filesRefLockTimeout 2000; : > "$SN/.git/refs/notes/drift.lock"
(cd "$SN" && exec bash "$R/bin/pr-steps" finality "$T/fin.md" >/dev/null 2>&1) & fp=$!
for _ in $(seq 50); do grep -q '^finality ' "$SNF" && break; kill -0 $fp 2>/dev/null || break; sleep 0.1; done; quick "$T/simpn2"; wait $fp; f2=$?
rm "$SN/.git/refs/notes/drift.lock"; git -C "$SN" config --unset core.filesRefLockTimeout
check "a finality whose note waits on a held lock fails and records nothing; quick, recorded meanwhile from another worktree, stays" "1 0 1" "$([ "$f2" = 0 ] || echo 1) $(grep -c '^finality ' "$SNF") $(grep -c '^quick ' "$SNF")"
# a finality whose record can't be appended after its note: the same pr-steps again records it, its note written once, and the 6th change passes
chmod a-w "$SNF"; f3=$(cd "$SN" && bash "$R/bin/pr-steps" finality "$T/fin.md" >/dev/null 2>&1; echo $?); chmod u+w "$SNF"
f4=$(cd "$SN" && bash "$R/bin/pr-steps" finality "$T/fin.md" >/dev/null 2>&1; echo $?)
check "a finality whose record append fails, run again, records once with one note; the 6th change passes" "1 0 1 1 0" "$([ "$f3" = 0 ] || echo 1) $f4 $(grep -c '^finality ' "$SNF") $(git -C "$SN" notes --ref=drift show HEAD | grep -cx finality) $(bg 'git commit -m n6' "$SN")"
# under a 1 KiB file-size limit a finality record either records whole or anchors nothing: its exit and the next change's verdict agree
rc "$SN" -m n6; for i in 1 2 3 4; do echo "u$i" >> "$SN/a.py"; rc "$SN" -am "u$i"; done; echo u5 >> "$SN/a.py"; git -C "$SN" add a.py
fu=$(cd "$SN" && bash -c 'ulimit -f 1; bash "$@"' bash "$R/bin/pr-steps" finality "$T/fin.md" >/dev/null 2>&1; echo $?); vu=$(bg 'git commit -m u5' "$SN")
check "a finality record under a 1 KiB file-size limit: recorded and the 6th passes, or refused and the 6th is refused" yes "$({ [ "$fu" = 0 ] && [ "$vu" = 0 ]; } || { [ "$fu" != 0 ] && [ "$vu" = 2 ]; } && echo yes || echo "no: $fu $vu")"
# a file named with a byte that isn't UTF-8, changed before the review, reads like any other
SX="$T/simpx"; fx "$SX"
echo 0 > "$SX/legacy-"$'\xff'".py"; git -C "$SX" add -A; rc "$SX" -m legacy; echo 1 >> "$SX/a.py"; rc "$SX" -am reviewed
pre "$SX" reverify "$T/rv.md"
echo x1 >> "$SX/a.py"; git -C "$SX" add a.py
check "the first change after a review, on a branch that earlier added a file whose name isn't UTF-8, passes" 0 "$(bg 'git commit -m x1' "$SX")"
# git's display settings and the checkout's attributes don't hide a record on its own commit
SZ="$T/simpz"; fx "$SZ"
echo 'y = 1' >> "$SZ/a.py"; rc "$SZ" -am reviewed; pre "$SZ" reverify "$T/rv.md"
git -C "$SZ" config diff.noprefix true; for i in 1 2 3 4 5; do echo "z$i" >> "$SZ/a.py"; rc "$SZ" -am "z$i"; done; echo z6 >> "$SZ/a.py"; git -C "$SZ" add a.py; rz=$(bg 'git commit -m z6' "$SZ")
git -C "$SZ" config --unset diff.noprefix; git -C "$SZ" checkout -q a.py; git -C "$SZ" worktree add -q -b attr "$T/simpz-w" fix; echo 'a.py -diff' > "$T/simpz-w/.gitattributes"; git -C "$T/simpz-w" add .gitattributes; rc "$T/simpz-w" -m attributes
pre "$T/simpz-w"; echo z6 >> "$T/simpz-w/a.py"; git -C "$T/simpz-w" add a.py
check "BLOCK: the 6th change since a review with diff.noprefix set, and in a worktree whose .gitattributes marks the file -diff" "2 2" "$rz $(bg 'git commit -m z6' "$T/simpz-w")"
# a cherry-pick onto another branch carries no note, by design
SF="$T/simpf"; git init -q -b main "$SF"; printf 'class C:\n    def a(self):\n        return 1\n    def b(self):\n        return 1\n' > "$SF/a.py"; git -C "$SF" add -A; rc "$SF" -m base; git -C "$SF" update-ref refs/remotes/origin/main HEAD
git -C "$SF" checkout -q -b fix; sed -i '3s/1/2/' "$SF/a.py"; rc "$SF" -am a2; pre "$SF" reverify "$T/rv.md"
git -C "$SF" checkout -q -b pick main; echo 0 > "$SF/c.py"; git -C "$SF" add c.py; rc "$SF" -m other; git -C "$SF" -c user.name=t -c user.email=t@t cherry-pick fix >/dev/null; pre "$SF"
for i in 1 2 3 4 5; do echo "# $i" >> "$SF/a.py"; rc "$SF" -am "c$i"; done; echo '# 6' >> "$SF/a.py"; git -C "$SF" add a.py
check "the 6th change after a cherry-pick of the reviewed commit to another branch passes: it carries no record" 0 "$(bg 'git commit -m c6' "$SF")"
# a message amend keeps a finality record on a merge commit and a review on an empty commit
SG="$T/simpg2"; fx "$SG"
echo 1 >> "$SG/a.py"; rc "$SG" -am reviewed; pre "$SG" reverify "$T/rv.md"
for i in 1 2 3 4 5; do echo "g$i" >> "$SG/a.py"; rc "$SG" -am "g$i"; done; git -C "$SG" checkout -q main; echo 0 > "$SG/b.py"; git -C "$SG" add b.py; rc "$SG" -m main1; git -C "$SG" update-ref refs/remotes/origin/main HEAD
git -C "$SG" checkout -q fix; git -C "$SG" -c user.name=t -c user.email=t@t merge -q --no-edit origin/main; (cd "$SG" && bash "$R/bin/pr-steps" finality "$T/fin.md" >/dev/null); rc "$SG" --amend -m 'clarify the merge subject'
echo g6 >> "$SG/a.py"; git -C "$SG" add a.py; rg=$(bg 'git commit -m g6' "$SG")
SE2="$T/simpe2"; fx "$SE2"; rc "$SE2" --allow-empty -m empty
pre "$SE2" reverify "$T/rv.md"; rc "$SE2" --amend --allow-empty -m 'new empty subject'
for i in 1 2 3 4 5; do echo "e$i" >> "$SE2/a.py"; rc "$SE2" -am "e$i"; done; echo e6 >> "$SE2/a.py"; git -C "$SE2" add a.py
check "the change after a message-amended merge holding finality passes; BLOCK: the 6th change since a message-amended empty commit's review" "0 2" "$rg $(bg 'git commit -m e6' "$SE2")"
# ---------- pre-bash-guard: a merge, a push to the default branch or a release, in a repo with a project file, and a command ~/.mergeworthy/ask-first lists, run on the owner's ask ----------
# the ask: the message the user last typed (not a T3 prompt or a tool result), a sentence with the words that is no question and has no negation; or the project file's `## Merging` order
oa() { python3 -c 'import sys; sys.path.insert(0, sys.argv[1] + "/hooks"); import owner_ask
rows = 0
for i, l in enumerate(open(sys.argv[1] + "/tests/owner-ask.tsv"), 1):
    if not l.strip() or l.startswith("#"): continue
    a, t, want, x = l.rstrip("\n").split("\t", 3); rows += 1
    r, _, num = t.partition("#") if a == "merge" else (None, "", None)
    got = owner_ask.asks(x.replace("\\n", "\n"), a, repo=r, num=num or None, branch=t if a == "push" else None)
    if str(got) != want: print(f"tests/owner-ask.tsv:{i}: {got}, want {want}: {x}")
rows or print("tests/owner-ask.tsv has no rows")' "$R"; }
check "each phrasing of tests/owner-ask.tsv gets its verdict from owner_ask.asks; a failing one is named by its line, a runner error or an empty table fails" "" "$(oa 2>&1 || echo "the runner exited $?")"
said() { # the messages the user typed, in order: the session's transcript, a tool result after them
  python3 -c 'import json,sys
for m in sys.argv[1:]: print(json.dumps({"type":"user","message":{"role":"user","content":m}})); print(json.dumps({"type":"assistant","message":{"content":[{"type":"text","text":"ok"}]}}))
print(json.dumps({"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"t1","content":"merge it"}]}}))' "$@" > "$T/ask.jsonl"; }
lg() { # command [cwd]: pre-bash-guard's exit code with $T/ask.jsonl as the session's transcript, its message in $T/err
  python3 -c 'import json,sys; print(json.dumps({"tool_input":{"command":sys.argv[1]},"cwd":sys.argv[2],"transcript_path":sys.argv[3]}))' "$1" "${2:-$T}" "$T/ask.jsonl" | python3 "$R/hooks/pre-bash-guard.py" 2>"$T/err"; echo $?; }
sed -i '/^## Merging/,$d' "$HOME/.mergeworthy/projects/o/r.md"; mpr CLEAN 2026-10-28T13:00:00Z
printf '{"total_commits":1,"commits":[{"sha":"b1","commit":{"committer":{"date":"2026-10-28T12:00:00Z"}}}]}' > "$FX/repos_o_r_compare_hd...main"; printf '{"files":[{"filename":"b.py"}]}' > "$FX/repos_o_r_commits_b1"
said 'looks good'
check "BLOCK: a merge nobody asked for, naming the way out" "2 1" "$(lg "$M") $(grep -c "needs their ask.*reply \`merge #41\` (mergeworthy:merging steps 3-4)" "$T/err")"
said 'thanks'; check "a merge the user's last message asks for passes: merge, mergeld, the PR's URL with merge and release, beside another PR held back, after let's, a bullet, I want you to, kérlek" "0 0 0 0 0 0 0 0" \
  "$(said "Don't merge #40. Merge #41."; lg "$M") $(said 'merge it'; lg "$M") $(said 'Let’s merge #41.'; lg "$M") $(said '- Merge #41.'; lg "$M") $(said 'I want you to merge #41.'; lg "$M") $(said 'kérlek mergeld'; lg "$M") $(said 'mergeld kerlek'; lg "$M") $(said 'https://github.com/o/r/pull/41 merge and release'; lg "$M")"
check "BLOCK: an ask naming another PR (in its own sentence or clause, or another repo's), a question (a URL ending it too), a negation (English, Hungarian), an older ask, a mention, an ask put off, a T3 scheduled prompt" "2 2 2 2 2 2 2 2 2 2 2 2 2 2 2 2 2" \
  "$(said 'merge #40'; lg "$M") $(said 'is #41 merged?'; lg "$M") $(said "don't merge it yet"; lg "$M") $(said 'ne mergeld'; lg "$M") $(said 'nem kell mergelni'; lg "$M") $(said 'majd en mergelem'; lg "$M") \
$(said 'Review #41. Merge #40.'; lg "$M") $(said 'Merge #40, and review #41.'; lg "$M") $(said 'Merge it, but not before CI passes.'; lg "$M") $(said 'Merge https://github.com/o/r/pull/41?'; lg "$M") $(said 'Merge https://github.com/o/pkg/pull/41'; lg "$M") $(said 'merge it' 'wait, not yet'; lg "$M") $(said 'Resolve the merge conflicts.'; lg "$M") $(said 'Merge #41 after I review it.'; lg "$M") $(said 'the merge went fine'; lg "$M") $(said 'thanks' '[T3 Code: scheduled task "zqs-check" sent this prompt.] Goal: merge and land PR #41'; lg "$M") $(said 'land PR #23'; lg "$M")"
hv() { said "$1"; echo "$(lg "$M")/$(grep -c 'holds it back' "$T/err")"; }  # exit/held: 0/0 an ask, 2/1 a hold, 2/0 neither
check "who and why hold nothing, and a clause opening with a question word asks about the merge without holding it back; BLOCK: a wait for approval, a don't merge beside a why, a why asking who let the agent merge; a don't wait for me beside an ask clears it" "2/0 2/0 2/1 0/0 2/1 2/0 2/1 0/0" \
  "$(hv 'why doesnt it actually check the threads, github and local chat interactions, and try to steer the library so it understands the user more and gets the PRS merged quicker? was there an incentive at all?') $(hv 'why isnt 41 merged yet') $(hv 'Please wait for my approval, the PR is ready to merge.') $(hv 'merge #41. why is the merge so slow') $(hv "Don't merge #41, why is CI still red?") $(hv 'who merged #41') $(hv 'why did you merge #41?') $(hv "Merge #41 (don't wait for me).")"
printf '## Merging\n- Merge each PR as soon as it is ready (gates, CI)\n' >> "$HOME/.mergeworthy/projects/o/r.md"
check "a merge under the project file's standing order passes with no ask, or with another PR held back; BLOCK: the user's last message holding it back wins over the order, a past 'merged' too" "0 0 2 2 2 2" \
  "$(said 'thanks'; lg "$M") $(said "Don't merge #40."; lg "$M") $(said 'Dont merge pr when ready, I want to see it.'; lg "$M") $(said 'ne mergeld'; lg "$M") $(said "Don't merge #41."; lg "$M") $(said "I don't want it merged yet."; lg "$M")"
check "BLOCK under the standing order: a condition or deferral before or after the merge words, a question that asks to wait, a suggestion not to merge, a who asked you, don't merge, merge later, Hungarian ne mergeld még (after a hogy too), an apostrophe-free shouldnt, a don't wait for me or merge" "2 2 2 2 2 2 2 2 2 2 2 2 2 2 2 2 2" \
  "$(said 'Merge #41. Who asked you to merge it?'; lg "$M") $(said "Why don't we wait to merge #41?"; lg "$M") $(said 'Azt szeretném, hogy még ne mergeld a #41-et.'; lg "$M") $(said "Don't wait for me or merge #41."; lg "$M") $(said 'The PR is ready to merge, but only after CI passes.'; lg "$M") $(said 'It can merge, but that should wait until I approve.'; lg "$M") $(said "How about we don't merge #41 yet?"; lg "$M") $(said 'the PR is ready to merge, can you wait with it?'; lg "$M") $(said 'wait, are you about to merge #41?'; lg "$M") $(said 'wait until CI is green, then merge #41'; lg "$M") $(said 'if CI passes, merge #41'; lg "$M") $(said 'wait, I want to review before it gets merged'; lg "$M") $(said "don't merge #41"; lg "$M") $(said 'merge #41 later'; lg "$M") $(said 'ne mergeld még a #41-t'; lg "$M") $(said 'shouldnt merge #41 yet'; lg "$M") $(said 'Merge it, but not before CI passes.'; lg "$M")"
base() { sed -i "s/\"baseRefName\":\"[^\"]*\"/\"baseRefName\":\"$1\"/" "$FX/pr_view_41"; cp "$FX/repos_o_r_compare_hd...main" "$FX/repos_o_r_compare_hd...$1"; }
order() { sed -i '/^## Merging/,$d' "$HOME/.mergeworthy/projects/o/r.md"; printf '## Merging\n%s\n' "$1" >> "$HOME/.mergeworthy/projects/o/r.md"; }
said 'thanks'
check "a merge under an order naming a base, in backticks or bare, passes into that base; BLOCK: into another base, the order not named as worded otherwise; the order naming none passes into any" "0 0 2 0 0 0" \
  "$(order '- Merge each PR into `carry` as soon as it is ready (owner)'; base carry; lg "$M") $(order '- Merge each PR into carry as soon as it is ready'; lg "$M") $(base main; lg "$M") $(grep -c "in no order's form" "$T/err") \
$(order '- Merge each PR as soon as it is ready'; lg "$M") $(base carry; lg "$M"; base main)"
check "BLOCK: a merge under a \`## Merging\` line in no order's form names the line and the forms; GitLab, whose base the guard doesn't read, takes only the order naming none" "2 1 2 0" \
  "$(order '- Merge each other PR (into `carry`) as soon as it is ready (owner 2026-11-23)'; lg "$M") $(grep -c "holds '- Merge each other PR (into \`carry\`) as soon as it is ready (owner 2026-11-23)', in no order's form: an order is \`- Merge each PR as soon as it is ready\`, \`- Merge each PR into <base> as soon as it is ready\` or \`- Push to <branch>\`" "$T/err") \
$(order '- Merge each PR into main as soon as it is ready'; lg 'glab mr merge 41 -R o/r') $(order '- Merge each PR as soon as it is ready'; lg 'glab mr merge 41 -R o/r')"
sed -i '/^## Merging/,$d' "$HOME/.mergeworthy/projects/o/r.md"
# --admin merges past the base's rules only on the owner's own user repo, every rule on the base from a ruleset GitHub lets them always bypass, no
# classic protection, and on their ask: the typed one, or the project file's order; a repo with no project file has no standing order
adm() { # login, repo owner, owner type, the ruleset's current_user_can_bypass
  printf '{"login":"%s"}' "$1" > "$FX/user"; printf '{"owner":{"login":"%s","type":"%s"}}' "$2" "$3" > "$FX/repos_o_r"
  printf '[{"type":"update","ruleset_id":7}]' > "$FX/repos_o_r_rules_branches_main_per_page_100"; printf '{"name":"carry","current_user_can_bypass":"%s"}' "$4" > "$FX/repos_o_r_rulesets_7"
  echo 'gh: Branch not protected (HTTP 404)' > "$FX/repos_o_r_branches_main_protection.err"; }
MA="$M --admin"; adm o o User always
check "an --admin merge on the owner's own repo, its ruleset always bypassable, no classic protection, asked for as merge #41, passes; with the project file's order too" "0 0" \
  "$(said 'merge #41'; lg "$MA") $(said 'looks good'; printf '## Merging\n- Merge each PR as soon as it is ready\n' >> "$HOME/.mergeworthy/projects/o/r.md"; lg "$MA"; sed -i '/^## Merging/,$d' "$HOME/.mergeworthy/projects/o/r.md")"
said 'merge #41'
check "an --admin merge with GH_HOST naming another host reads the login, repo, rules and protection from github.com" "0 5 5" \
  "$(rm -f "$T/args"; GH_HOST=github.example.com GH_STUB_ARGS="$T/args" lg "$MA") $(grep -cE '^api (--hostname github.com )?(user|repos/o/r|repos/o/r/(rules|rulesets|branches)/.*)$' "$T/args") $(grep -cE '^api --hostname github.com (user|repos/o/r|repos/o/r/(rules|rulesets|branches)/.*)$' "$T/args")"
check "BLOCK: --admin on an organization's repo, past a ruleset bypassable never or for pull requests only, or classic protection, naming why" "2 1 2 1 2 1 2 1" \
  "$(adm o o Organization always; lg "$MA") $(grep -c 'o/r belongs to the organization o: merge once the PR meets them' "$T/err") \
$(adm o o User never; lg "$MA") $(grep -c 'ruleset 7 (carry) lets o bypass it never, not always' "$T/err") \
$(adm o o User pull_requests_only; lg "$MA") $(grep -c 'bypass it pull_requests_only, not always' "$T/err") \
$(adm o o User always; echo '{}' > "$FX/repos_o_r_branches_main_protection"; lg "$MA") $(grep -c 'main has classic branch protection, past which the guard lets no --admin merge' "$T/err"; rm "$FX/repos_o_r_branches_main_protection")"
check "BLOCK: --admin when reading the base's classic protection fails other than with GitHub's 'Branch not protected', saying to retry" "2 1" \
  "$(mv "$FX/repos_o_r_branches_main_protection.err" "$T/bnp"; lg "$MA") $(grep -c "gh couldn't read main's branch protection: retry once gh answers" "$T/err"; mv "$T/bnp" "$FX/repos_o_r_branches_main_protection.err")"
check "BLOCK: --admin=true, and --admin=false then --admin, read as --admin; --admin then --admin=false is a plain merge" "2 2 0" \
  "$(adm o o Organization always; lg "$M --admin=true") $(lg "$M --admin=false --admin") $(lg "$M --admin --admin=false"; adm o o User always)"
MR="${MA#gh }"; MR="${MR/ -R o\/r/}"
check "BLOCK: -R or --repo before pr merge reaches the merge checks with its repo" "2 2 2 1" \
  "$(adm o o Organization always; lg "gh -R o/r $MR") $(lg "gh --repo o/r $MR") $(lg "gh --repo=o/r $MR") $(grep -c 'o/r belongs to the organization o' "$T/err"; adm o o User always)"
check "BLOCK: --admin on a PR off github.com, naming its host" "2 1" \
  "$(sed -i 's|https://github.com/o/r/pull/41|https://github.example.com/o/r/pull/41|' "$FX/pr_view_41"; lg "$MA") $(grep -c 'pull/41 is on github.example.com' "$T/err"; sed -i 's|github.example.com|github.com|' "$FX/pr_view_41")"
check "BLOCK: --admin on a response of another shape (the repo with no owner, a rules page an object, a rule with no ruleset_id, a ruleset a string), naming the read to retry" "2 1 2 1 2 1 2 1" \
  "$(echo '{}' > "$FX/repos_o_r"; lg "$MA") $(grep -c "gh couldn't read the login or o/r: retry once gh answers" "$T/err"; adm o o User always) \
$(echo '{}' > "$FX/repos_o_r_rules_branches_main_per_page_100"; lg "$MA") $(grep -c "gh couldn't read main's rules: retry" "$T/err") \
$(echo '[{}]' > "$FX/repos_o_r_rules_branches_main_per_page_100"; lg "$MA") $(grep -c "gh couldn't read main's rules: retry" "$T/err"; adm o o User always) \
$(echo '"x"' > "$FX/repos_o_r_rulesets_7"; lg "$MA") $(grep -c "gh couldn't read ruleset 7: retry" "$T/err"; adm o o User always)"
sed 's/"statusCheckRollup":\[/&{"name":"lint","conclusion":"NEUTRAL"},{"context":"e2e","state":"PENDING"},{"name":"docs","conclusion":"","status":"IN_PROGRESS"},{"name":"t","conclusion":"FAILURE"},/' "$FX/pr_view_41" > "$T/pv"
check "BLOCK: --admin while a check on the head failed or is pending, naming each; a neutral one passes" "2 1" \
  "$(cp "$FX/pr_view_41" "$T/pv41"; cp "$T/pv" "$FX/pr_view_41"; lg "$MA") $(grep -c "its head's checks haven't all succeeded (e2e pending, docs pending, t failure)" "$T/err"; mv "$T/pv41" "$FX/pr_view_41")"
# an Actions job no runner ever took, on labels neither GitHub nor a runner of the repo offers (nitedani/t3code's job 140286824381), carries no verdict
unrun() { # the head's one other check: conclusion, status; its job: runner_id, steps, labels; a label the repo's runner offers (- for no runner); a fixture gh can't read
  cp "$FX/pr_view_41" "$T/pv41"; sed -i "s|\"statusCheckRollup\":\[|&{\"name\":\"fp\",\"conclusion\":\"$1\",\"status\":\"$2\",\"detailsUrl\":\"https://github.com/o/r/actions/runs/5/job/9\"},|" "$FX/pr_view_41"
  printf '{"runner_id":%s,"steps":%s,"labels":%s}' "$3" "$4" "$5" > "$FX/repos_o_r_actions_jobs_9"; [ "${6-}" = - ] && printf '{"total_count":0,"runners":[]}' > "$FX/repos_o_r_actions_runners_per_page_100" ||
    printf '{"total_count":1,"runners":[{"labels":[{"name":"%s"}]}]}' "${6:-x}" > "$FX/repos_o_r_actions_runners_per_page_100"
  rm -f "$FX/${7:-none}"; lg "$MA"; mv "$T/pv41" "$FX/pr_view_41"; }
BS='["blacksmith-8vcpu-ubuntu-2404"]'
check "--admin past a cancelled check whose job never got a runner, on a label nothing offers, passes; BLOCK: the same on a GitHub-hosted label, with a runner, with steps, or with a runner of the repo offering the label" "0 2 2 2 2 1" \
  "$(unrun CANCELLED COMPLETED 0 '[]' "$BS") $(unrun CANCELLED COMPLETED 0 '[]' '["ubuntu-latest"]') $(unrun CANCELLED COMPLETED 7 '[]' "$BS") $(unrun CANCELLED COMPLETED 0 '[{"name":"Set up job"}]' "$BS") $(unrun CANCELLED COMPLETED 0 '[]' "$BS" blacksmith-8vcpu-ubuntu-2404) $(grep -c "its head's checks haven't all succeeded (fp cancelled)" "$T/err")"
check "--admin past such a job on a self-hosted label passes when the repo has no runners; BLOCK: a runner of the repo offers one of its labels" "0 2 1" \
  "$(unrun CANCELLED COMPLETED 0 '[]' '["self-hosted","linux","gpu"]' -) $(unrun CANCELLED COMPLETED 0 '[]' '["self-hosted","linux","gpu"]' gpu) $(grep -c "its head's checks haven't all succeeded (fp cancelled)" "$T/err")"
check "BLOCK: --admin past such a job still queued, naming the command that cancels it" "2 1" \
  "$(unrun '' QUEUED null '[]' "$BS") $(grep -c 'fp is queued on blacksmith-8vcpu-ubuntu-2404, which neither GitHub nor a runner of o/r offers: cancel it (`gh run cancel 5 -R o/r`)' "$T/err")"
check "BLOCK: --admin past a cancelled check whose job or the repo's runners gh can't read, saying to retry" "2 1 2 1" \
  "$(unrun CANCELLED COMPLETED 0 '[]' "$BS" x repos_o_r_actions_jobs_9) $(grep -c "gh couldn't read fp's job or o/r's runners: retry once gh answers" "$T/err") \
$(unrun CANCELLED COMPLETED 0 '[]' "$BS" x repos_o_r_actions_runners_per_page_100) $(grep -c "gh couldn't read fp's job or o/r's runners: retry once gh answers" "$T/err"; rm -f "$FX"/repos_o_r_actions_*)"
mv "$HOME/.mergeworthy/projects/o/r.md" "$T/or.md"
check "with no project file, BLOCK: --admin unasked, or asked for another PR; a plain merge unasked passes, and --admin asked for passes" "2 1 2 0 0" \
  "$(said 'looks good'; lg "$MA") $(grep -c "merging https://github.com/o/r/pull/41 past its base's rules (--admin) lands on o/r.*reply \`merge #41\`" "$T/err") $(said 'merge #40'; lg "$MA") $(said 'looks good'; lg "$M") $(said 'merge #41'; lg "$MA")"
mv "$T/or.md" "$HOME/.mergeworthy/projects/o/r.md"; rm "$FX/user"
check "BLOCK: --admin when gh can't read the login, saying to retry" "2 1" "$(lg "$MA") $(grep -c "gh couldn't read the login or o/r: retry once gh answers" "$T/err")"
echo '{"login":"o"}' > "$FX/user"; printf '[{"type":"update","ruleset_id":7}][{"type":"deletion","ruleset_id":8}]' > "$FX/repos_o_r_rules_branches_main_per_page_100"; printf '{"name":"maint","current_user_can_bypass":"never"}' > "$FX/repos_o_r_rulesets_8"
check "BLOCK: --admin past a ruleset that only the second page of the base's rules names" "2 1" "$(lg "$MA") $(grep -c 'ruleset 8 (maint) lets o bypass it never, not always' "$T/err")"
rm "$FX/repos_o_r_rulesets_8"
touch "$FX/repos_o_r_rules_branches_main_per_page_100.hang"
check "BLOCK: --admin when gh hangs reading the base's rules, saying to retry" "2 1" "$(lg "$MA") $(grep -c "gh couldn't read main's rules: retry once gh answers" "$T/err")"
rm "$FX/user" "$FX/repos_o_r_rules_branches_main_per_page_100.hang" "$FX/repos_o_r_branches_main_protection.err" "$FX/repos_o_r" "$FX/repos_o_r_rules_branches_main_per_page_100" "$FX/repos_o_r_rulesets_7"
said 'looks good'
check "BLOCK: gh release create and npm publish unasked; asked, or a dry run, or a repo with no project file, they pass; BLOCK: release notes asked for, a past 'released' or 'published', one held back as 'released' or 'published'" "2 2 0 0 2 2 2 0 0 2 2 2 2" \
  "$(lg 'gh release create v1.2.0 -R o/r') $(lg 'npm publish' "$TCO") $(lg 'npm publish --dry-run' "$TCO") $(lg 'gh release create v1.2.0 -R lo/none') \
$(said 'release notes kellenek, ne publisholj'; lg 'pnpm publish' "$TCO") $(said 'Write release notes for v1.2.0.'; lg 'gh release create v1.2.0 -R o/r') $(said 'Release notes for v1.2.0, please.'; lg 'gh release create v1.2.0 -R o/r') $(said 'release 1.2.0 please'; lg 'gh release create v1.2.0 -R o/r') $(lg 'pnpm publish' "$TCO") \
$(said 'Released v1.2.0 yesterday.'; lg 'gh release create v1.2.0 -R o/r') $(said 'Published v1.2.0 yesterday.'; lg 'pnpm publish' "$TCO") \
$(said 'Release v1.2.0. It must not be released until I approve it.'; lg 'gh release create v1.2.0 -R o/r') $(said 'Publish v1.2.0. It must not be published until I approve it.'; lg 'pnpm publish' "$TCO")"
said 'looks good'
check "BLOCK: a publish from a project file's repo named by -C, --dir= or --prefix, or past a --filter; from a dir of no repo it passes" "2 2 2 2 0" \
  "$(lg "pnpm -C $TCO publish") $(lg "pnpm --dir=$TCO publish -r") $(lg "npm --prefix $TCO publish") $(lg 'pnpm --filter x publish' "$TCO") $(lg "pnpm -C $T publish" "$TCO")"
check "BLOCK: a publish whose -C after publish names a project file's repo; one whose -C there names a dir of no repo passes" "2 0" "$(lg "pnpm publish -C $TCO") $(lg "pnpm publish -C $T" "$TCO")"
check "GitLab: BLOCK: glab mr merge, its alias accept, and glab release create unasked, naming the MR; asked, they pass" "2 1 2 2 0 0" \
  "$(said 'looks good'; lg 'glab mr merge 41 -R o/r') $(grep -c 'merging gitlab.com/o/r!41 lands on o/r' "$T/err") $(lg 'glab mr accept 41 -R o/r') $(lg 'glab release create v1.2.0 -R o/r') $(said 'merge it'; lg 'glab mr merge 41 -R o/r') $(said 'release it'; lg 'glab release create v1.2.0 -R o/r')"
check "GitLab, BLOCK: an ask naming another MR as <path>!N or !N" "2 2 0" "$(said 'Merge o/r!40.'; lg 'glab mr merge 41 -R o/r') $(said 'merge !40'; lg 'glab mr merge 41 -R o/r') $(said 'merge !41'; lg 'glab mr merge 41 -R o/r')"
gql nitedani-agent nitedani-agent; mkdir -p "$HOME/.mergeworthy/projects/nitedani-agent"; echo '# notes' > "$HOME/.mergeworthy/projects/nitedani-agent/notes.md"; echo '{"default_branch":"main"}' > "$FX/repos_nitedani-agent_notes"
said 'looks good'
check "BLOCK: a push to the default branch unasked, naming it, or told of as past; to another branch, or asked, it passes" "2 1 2 2 2 0 0" \
  "$(lg 'git push origin HEAD:main' "$OWN") $(grep -c 'this push to main lands on nitedani-agent/notes' "$T/err") $(said 'Released and pushed.'; lg 'git push origin HEAD:main' "$OWN") $(said 'Published and pushed to main.'; lg 'git push origin HEAD:main' "$OWN") \
$(said 'Pushed to main.'; lg 'git push origin HEAD:main' "$OWN") $(lg 'git push origin HEAD:scratch' "$OWN") $(said 'push it to main'; lg 'git push origin HEAD:main' "$OWN")"
check "BLOCK: a push to main or a release held back by a condition or a deferral before the words, or asked for as another branch's in Hungarian (pusholj scratch-re); pusholj main-re passes" "2 2 2 2 0" \
  "$(said 'wait until tests pass, then push to main'; lg 'git push origin HEAD:main' "$OWN") $(said 'no, push to main tomorrow'; lg 'git push origin HEAD:main' "$OWN") $(said 'pusholj scratch-re'; lg 'git push origin HEAD:main' "$OWN") $(said 'wait for CI, then release it'; lg 'gh release create v1.3.0 -R o/r') $(said 'pusholj main-re'; lg 'git push origin HEAD:main' "$OWN")"
check "BLOCK: a push to the default branch asked for as another branch's, or by its name in another case; asked for by its name, it passes, beside another branch held back" "2 2 2 0 0" \
  "$(said 'Push the feature branch.'; lg 'git push origin HEAD:main' "$OWN") $(said 'Push to scratch.'; lg 'git push origin HEAD:main' "$OWN") $(said 'Push to MAIN.'; lg 'git push origin HEAD:main' "$OWN") $(said 'Push to branch main, and open the PR.'; lg 'git push origin HEAD:main' "$OWN") $(said "Don't push the scratch branch. Push to main."; lg 'git push origin HEAD:main' "$OWN")"
check "BLOCK: a push to the default branch asked for as another branch's in inline code; asked for by its name, it passes" "2 2 2 0" \
  "$(said 'Push to scratch.'; lg 'git push origin HEAD:main' "$OWN") $(said 'Push to `scratch`.'; lg 'git push origin HEAD:main' "$OWN") $(said 'Push to MAIN.'; lg 'git push origin HEAD:main' "$OWN") $(said 'Push to main.'; lg 'git push origin HEAD:main' "$OWN")"
said 'looks good'; git -C "$OWN" config remote.origin.push refs/heads/scratch:refs/heads/main
check "BLOCK: a push whose remote.<name>.push sends it to the default branch, named or bare; a pattern there or push.default=matching, as untellable" "2 2 2 1 2 1" \
  "$(lg 'git push origin' "$OWN") $(lg 'git push' "$OWN") $(git -C "$OWN" config remote.origin.push 'refs/heads/*:refs/heads/*'; lg 'git push origin' "$OWN") $(grep -c "comes from git's config" "$T/err") \
$(git -C "$OWN" config --unset remote.origin.push; git -C "$OWN" config push.default matching; lg 'git push' "$OWN") $(grep -c "comes from git's config" "$T/err")"
git -C "$OWN" config --unset push.default
check "a push to the default branch under \`- Push to main (directly, and deploy live) as soon as gates pass\` or with main in backticks passes; BLOCK: under \`- Push directly to main\`, naming that line and not the merge order beside it" "0 0 2 1 0" \
  "$(printf '## Merging\n- Merge each PR as soon as it is ready\n- Push to main (directly, and deploy live) as soon as gates pass\n' >> "$HOME/.mergeworthy/projects/nitedani-agent/notes.md"; lg 'git push origin HEAD:main' "$OWN") \
$(sed -i 's/^- Push to main (directly,/- Push to `main` (directly,/' "$HOME/.mergeworthy/projects/nitedani-agent/notes.md"; lg 'git push origin HEAD:main' "$OWN") \
$(sed -i 's/^- Push to `main` (directly,/- Push directly to main (/' "$HOME/.mergeworthy/projects/nitedani-agent/notes.md"; lg 'git push origin HEAD:main' "$OWN") $(grep -c "holds '- Push directly to main (" "$T/err") $(grep -c "Merge each PR as soon as it is ready'" "$T/err"; sed -i '/^## Merging/,$d' "$HOME/.mergeworthy/projects/nitedani-agent/notes.md")"
said 'looks good'; printf '## Merging\n- Push to main once the gates pass\n' >> "$HOME/.mergeworthy/projects/nitedani-agent/notes.md"
check "a push to the default branch under the project file's \`- Push to main\` order passes, with another branch held back as words or inline code; without a project file it is unchanged" "0 0 0 0" \
  "$(lg 'git push origin HEAD:main' "$OWN") $(said "Don't push to scratch."; lg 'git push origin HEAD:main' "$OWN") $(said 'Don’t push to `scratch`.'; lg 'git push origin HEAD:main' "$OWN") $(said 'looks good'; rm "$HOME/.mergeworthy/projects/nitedani-agent/notes.md"; lg 'git push origin HEAD:main' "$OWN")"
check "a push git's config can't tell, to a repo with no project file, passes as before: push.default=matching, a pattern in remote.<name>.push" "0 0" \
  "$(git -C "$OWN" config push.default matching; lg 'git push' "$OWN") $(git -C "$OWN" config --unset push.default; git -C "$OWN" config remote.origin.push 'refs/heads/*:refs/heads/*'; lg 'git push origin' "$OWN")"
git -C "$OWN" config --unset remote.origin.push
printf 't3-update\nsystemctl --user (re)?start (t3code|t3-update)\n' > "$HOME/.mergeworthy/ask-first"; said 'is the t3 fix built yet?'
check "BLOCK: an ask-first command unasked, at any command position and inside ssh's remote command, naming the list; a mention passes" "2 1 2 2 2 0" \
  "$(lg "ssh collab@opensource 'export PATH=x; t3-update; echo \"exit \$?\"'") $(grep -c "is on this machine's ~/.mergeworthy/ask-first list.*ask the owner to reply \`update\`" "$T/err") \
$(lg 't3-update 2>&1 | tail -5') $(lg 'systemctl --user restart t3code') $(lg 'ssh -p 22 h t3-update') $(lg 'echo t3-update')"
check "an ask-first command the user's last message asks for passes, over ssh too; BLOCK: a question, a negation, a mention or a past 'updated'" "0 0 2 2 2 2" \
  "$(said 'update t3'; lg "ssh collab@opensource 'export PATH=x; t3-update'") $(lg 't3-update') $(said 'should we update t3?'; lg 't3-update') $(said 'ne frissítsd még'; lg 't3-update') $(said 'Review the update plan.'; lg 't3-update') $(said $'Claude Code 2.1.319\nupdated 6 d ago'; lg 't3-update')"
check "a lookup of an ask-first command passes, as an argument too; BLOCK: command run it, with or without -p" "0 0 0 2 2" \
  "$(lg 'command -v t3-update') $(lg 'command -V t3-update') $(lg 'grep x $(command -v t3-update)') $(lg 'command t3-update') $(lg 'command -p t3-update')"
# T3 Code's own messages in a thread, as it sends them: its PR-watch notice, its restart note, its resume prompt
PRW=$'Update on pull request #89 (https://github.com/o/r/pull/89), which T3 Code is watching for you:\n- All 1 check passed on 15ae111.\n\nLook into each item and act on it as your task requires. This PR stays linked and watched, so do not link, watch, or list it again. End your turn when you are done, and T3 Code wakes you on the next change. When you hand the work back to the user, call unwatch_pull_request first so the thread returns to their inbox.'
RSN=$'Note: the T3 server restarted, and this background work was cancelled before it finished. It will not report back on its own, so resume or restart what you still need and wait for its result:\n- shell: Wait for the final gates log (id bfrk330et)'
CNT='Continue where you left off. Your last turn was cut short, so a command or other action it started may have finished or may still be running. Before you repeat one that changes state, confirm it did not take effect and is not still running; if you cannot tell, say so instead of repeating it.'
check "T3 Code's PR-watch notice, restart note and resume prompt are no text the user typed" "'' '' ''" \
  "$(python3 -c 'import sys; sys.path.insert(0, sys.argv[1] + "/hooks"); import t3_tasks; print(*(repr(t3_tasks.typed(m)) for m in sys.argv[2:]))' "$R" "$PRW" "$RSN" "$CNT")"
check "an ask the user typed before T3 Code's notices still asks; BLOCK: a PR-watch notice alone asks for no ask-first command" "0 0 2" \
  "$(said 'update t3' "$PRW" "$RSN" "$CNT"; lg 't3-update') $(said 'merge #41' "$PRW"; lg "$M") $(said 'is the t3 fix built yet?' "$PRW"; lg 't3-update')"
HND=$'Context handoff (delta_since_target_last_seen):\nProvider context handoff. Thread: thread-1. Covered app runs: 3-3.\nUser: update t3 and restart it'
check "the user's text after T3 Code's restart note or context handoff (\`<context>\n\nUser message:\n<text>\`) asks; BLOCK: the handoff alone asks for nothing" "0 0 2" \
  "$(said "$RSN"$'\n\nUser message:\nupdate t3'; lg 't3-update') $(said "$HND"$'\n\nUser message:\nupdate t3'; lg 't3-update') $(said 'is the t3 fix built yet?' "$HND"; lg 't3-update')"
rt() { # command [cwd]: refused unasked, then passing once the user replies as the refusal says
  said 'looks good'; local a; a=$(lg "$@"); said "$(grep -o 'reply `[^`]*`' "$T/err" | cut -d'`' -f2)"; echo "$a $(lg "$@")"; }
mkdir -p "$HOME/.mergeworthy/projects/nitedani-agent"; echo '# notes' > "$HOME/.mergeworthy/projects/nitedani-agent/notes.md"
prnum() { # from to: the number of the PR `gh pr merge 41` reads
  sed -i "s|/pull/$1\"|/pull/$2\"|" "$FX/pr_view_41"; }
default() { # branch: nitedani-agent/notes's default branch, as GitHub names it
  echo "{\"default_branch\":\"$1\"}" > "$FX/repos_nitedani-agent_notes"; }
check "the reply each refusal dictates lets that target through and, after it, refuses a sibling: a GitHub PR (PR 40), a GitLab MR by iid (!40) or by branch, a push to the default branch (dev as default), a release, an ask-first command" "2 0 2 2 0 2 2 0 2 0 2 2 0 2 0" \
  "$(rt "$M") $(prnum 41 40; lg "$M"; prnum 40 41) $(rt 'glab mr merge 41 -R o/r') $(lg 'glab mr merge 40 -R o/r') $(rt 'glab mr merge fix -R o/r') \
$(rt 'git push origin HEAD:main' "$OWN") $(default dev; lg 'git push origin HEAD:dev' "$OWN"; default main) $(rt 'gh release create v1.2.0 -R o/r') $(rt 't3-update')"
check "only an imperative of the action's word asks: mergeldd, frissítsed, mergeljük and frissítsük pass; BLOCK: a pasted Updates page, a pasted PR list's restarts, a Releases heading, merges, merger, pushing, releasing, updater" "0 0 0 0 2 2 2 2 2 2 2 2" \
  "$(said 'mergeldd'; lg "$M") $(said 'mergeljük'; lg "$M") $(said 'frissítsük'; lg 't3-update') $(said 'Igen, frissítsed és akkor kezdhetted a feladatokat, ahogy tudod csinálni az elkészíthetőeket.'; lg 't3-update') \
$(said $'Select all pull requests: Pull requests\nOne command updates mergeworthy and restarts the registered live watchers by their real unit names'; lg 't3-update') $(said $'Updates\nUp 24 h'; lg 't3-update') $(said 'Releases'; lg 'git push origin HEAD:main' "$OWN") $(said 'merges it'; lg "$M") $(said 'merger #41'; lg "$M") \
$(said 'pushing to main'; lg 'git push origin HEAD:main' "$OWN") $(said 'releasing v1.3.0'; lg 'gh release create v1.3.0 -R o/r') $(said 'updater'; lg 't3-update')"
rm "$HOME/.mergeworthy/ask-first" "$HOME/.mergeworthy/projects/nitedani-agent/notes.md"
# ---------- Antigravity (agy): hooks/agy.py runs Claude Code's hooks on agy's events and answers in agy's JSON ----------
AG="$T/agy"; AGR="$AG/repo"; mkdir -p "$AG"; git init -q -b main "$AGR"; git -C "$AGR" -c user.name=t -c user.email=t@t commit -q --allow-empty -m a
git -C "$AGR" remote add origin "$AG/remote.git"; echo 'Be nice.' > "$AGR/AGENTS.md"
agt() { # <step json>...: agy's transcript of conversation c1 (one step per argument; step_index in order)
  python3 -c 'import json, sys
for i, a in enumerate(sys.argv[1:]): print(json.dumps({"step_index": i, "status": "DONE", "created_at": "2026-11-25T10:00:00Z", **json.loads(a)}))' "$@" > "$AG/t.jsonl"; }
agy_ev() { # <event> [toolCall json] [stepIdx] [executionNum]: agy's input on stdin; prints agy.py's stdout, then its exit code
  python3 -c 'import json, sys
e, call, step, n = sys.argv[1:5]
d = {"conversationId": "c1", "cwd": sys.argv[5], "transcriptPath": sys.argv[6], "hookEventName": e}
if call: d.update(toolCall=json.loads(call), stepIdx=int(step))
if e == "Stop": d.update(executionNum=int(n or 0))
print(json.dumps(d))' "$1" "${2:-}" "${3:-0}" "${4:-}" "${AGC:-$AGR}" "$AG/t.jsonl" | python3 "$R/hooks/agy.py" "$1" | tr -d '\n'; echo " ${PIPESTATUS[1]}"; }
U='{"type":"USER_INPUT","source":"USER_EXPLICIT","content":"<USER_REQUEST>\npush it\n</USER_REQUEST>"}'
PUSH='{"name":"run_command","args":{"CommandLine":"git push origin HEAD:refs/heads/probe"}}'
SKILL="{\"name\":\"read_file\",\"args\":{\"Path\":\"$R/agy/skills/merging/SKILL.md\"}}"
agt "$U" "{\"type\":\"PLANNER_RESPONSE\",\"tool_calls\":[$PUSH]}"
check "agy: a push before mergeworthy:merging is open is denied in agy's form, naming the skill, exit 0" "deny 1 0" \
  "$(agy_ev PreToolUse "{\"id\":\"call_0\",$(echo "$PUSH" | cut -c2-)" 2 | python3 -c 'import json, sys; o = sys.stdin.read(); v = json.loads(o.rsplit(" ", 1)[0]); print(v["decision"], v["reason"].count("mergeworthy:merging"), o.rsplit(" ", 1)[1].strip())')"
# the owner's typed request reaches the ask-first check in agy's own tag and in T3 Code's wrapping (its instructions, the request, runtime_info)
AF='{"name":"run_command","args":{"CommandLine":"t3-update"}}'; printf 't3-update\n' > "$HOME/.mergeworthy/ask-first"
af() { agt "$(python3 -c 'import json, sys; print(json.dumps({"type": "USER_INPUT", "source": "USER_EXPLICIT", "content": sys.argv[1]}))' "$1")" "{\"type\":\"PLANNER_RESPONSE\",\"tool_calls\":[$AF]}"
  agy_ev PreToolUse "{\"id\":\"call_0\",$(echo "$AF" | cut -c2-)" 2 | python3 -c 'import json, sys; print(json.loads(sys.stdin.read().rsplit(" ", 1)[0])["decision"])'; }
check "agy: an ask-first command the owner's typed request asks for passes, in agy's tag and in T3 Code's wrapping; denied unasked" "allow allow deny" \
  "$(af $'<USER_REQUEST>\nupdate\n</USER_REQUEST>') $(af $'<t3_code_instructions>\n## T3 Code interaction mode: Default\n</t3_code_instructions>\n\n<user_request>\nupdate\n</user_request><runtime_info>In case you\'re asked: you are running in T3 Code.</runtime_info>') $(af $'<USER_REQUEST>\nthanks\n</USER_REQUEST>')"
check "agy: an ask-first command the owner's typed request asks for passes when T3 Code's wrapping leaves the request unclosed" allow \
  "$(af $'<t3_code_instructions>\n## T3 Code interaction mode: Default\n</t3_code_instructions>\n\n<user_request>\nupdate\n')"
rm "$HOME/.mergeworthy/ask-first"
# agy opens a skill by reading its SKILL.md whole: "Showing lines 1-N of N"; a line range shows fewer
SKILL1="{\"name\":\"read_file\",\"args\":{\"Path\":\"$R/agy/skills/merging/SKILL.md\",\"StartLine\":1,\"EndLine\":1}}"
skread() { agt "$U" "{\"type\":\"PLANNER_RESPONSE\",\"tool_calls\":[$1]}" "{\"type\":\"GENERIC\",\"content\":\"Created At: x\\n$2\"}" "{\"type\":\"PLANNER_RESPONSE\",\"tool_calls\":[$PUSH]}"
  agy_ev PreToolUse "{\"id\":\"call_1\",$(echo "$PUSH" | cut -c2-)" 4 | python3 -c 'import json, sys; v = json.loads(sys.stdin.read().rsplit(" ", 1)[0]); print(v["decision"] + ":" + str(v.get("reason", "").count("- mergeworthy:merging,")))'; }
check "agy: a push with merging's SKILL.md unread, read as a line range (1 of 70 lines), and read whole: denied for the skill, still denied for it, and allowed" "deny:1 deny:1 allow:0" \
  "$(agt "$U" "{\"type\":\"PLANNER_RESPONSE\",\"tool_calls\":[$PUSH]}"; agy_ev PreToolUse "{\"id\":\"call_0\",$(echo "$PUSH" | cut -c2-)" 2 | python3 -c 'import json, sys; v = json.loads(sys.stdin.read().rsplit(" ", 1)[0]); print(v["decision"] + ":" + str(v.get("reason", "").count("- mergeworthy:merging,")))') $(skread "$SKILL1" 'Showing lines 1-1 of 70\n1: ---') $(skread "$SKILL" 'Showing lines 1-70 of 70\n1: ---')"
agt "$U" "{\"type\":\"PLANNER_RESPONSE\",\"tool_calls\":[$SKILL]}" '{"type":"GENERIC","status":"ERROR","error":"file does not exist","content":"x"}' "{\"type\":\"PLANNER_RESPONSE\",\"tool_calls\":[$PUSH]}"
check "agy: a read of SKILL.md that failed opens nothing" 1 "$(agy_ev PreToolUse "{\"id\":\"call_1\",$(echo "$PUSH" | cut -c2-)" 4 | grep -c 'mergeworthy:merging')"
agt "$U" "{\"type\":\"PLANNER_RESPONSE\",\"tool_calls\":[$SKILL]}" '{"type":"GENERIC","content":"Showing lines 1-1 of 1\n1: ---"}' '{"type":"CHECKPOINT","source":"SYSTEM","content":"# Resuming from a compaction"}' "{\"type\":\"PLANNER_RESPONSE\",\"tool_calls\":[$PUSH]}"
check "agy: a compaction (agy's CHECKPOINT step) closes the skills read before it" 1 "$(agy_ev PreToolUse "{\"id\":\"call_1\",$(echo "$PUSH" | cut -c2-)" 4 | grep -c 'mergeworthy:merging')"
# agy config/plugins/ read_file protection boundary: pre-skill-gate names the readable SKILL.md path (prefers ~/.mergeworthy/current/skills/... when linked), and PostInvocation injects it when a config/plugins/ read_file hits the boundary (ungated skills included)
mkdir -p "$HOME/.mergeworthy" "$AG/profile/config/plugins"
CUR_SAVE=$(readlink "$HOME/.mergeworthy/current" 2>/dev/null || true)
ln -sfn "$R" "$HOME/.mergeworthy/current"
ln -sfn "$HOME/.mergeworthy/current/agy" "$AG/profile/config/plugins/mergeworthy"
agt "$U" "{\"type\":\"PLANNER_RESPONSE\",\"tool_calls\":[$PUSH]}"
r_psg_agy=$(agy_ev PreToolUse "{\"id\":\"call_0\",$(echo "$PUSH" | cut -c2-)" 2 | python3 -c 'import json,sys; v=json.loads(sys.stdin.read().rsplit(" ",1)[0]); r=v.get("reason",""); print(int("read_file" in r and sys.argv[1] in r and "config/plugins/" in r))' "$HOME/.mergeworthy/current/skills/merging/SKILL.md")
SKILL_BLK="{\"name\":\"read_file\",\"args\":{\"Path\":\"$AG/profile/config/plugins/mergeworthy/skills/finality/SKILL.md\"}}"
agt "$U" "{\"type\":\"PLANNER_RESPONSE\",\"tool_calls\":[$SKILL_BLK]}" '{"type":"GENERIC","status":"ERROR","error":"permission check failed: Permission denied. Matches hardcoded system protection boundary rule.","content":"x"}'
r_pi_hint=$(agy_ev PostInvocation | python3 -c 'import json,sys; v=json.loads(sys.stdin.read().rsplit(" ",1)[0]); msgs=[s["systemMessage"]["systemMessage"] for s in v.get("injectSteps",[])]; print(len(msgs), int(any(sys.argv[1] in m and "mergeworthy:finality" in m for m in msgs)))' "$HOME/.mergeworthy/current/skills/finality/SKILL.md")
SKILL_CUR="{\"name\":\"read_file\",\"args\":{\"Path\":\"~/.mergeworthy/current/skills/merging/SKILL.md\"}}"
r_cur_ok=$(skread "$SKILL_CUR" 'Showing lines 1-70 of 70\n1: ---')
r_pi_none=$(agt "$U" "{\"type\":\"PLANNER_RESPONSE\",\"tool_calls\":[$SKILL_CUR]}" '{"type":"GENERIC","content":"Created At: x\nShowing lines 1-70 of 70\n1: ---"}' && agy_ev PostInvocation | python3 -c 'import json,sys; v=json.loads(sys.stdin.read().rsplit(" ",1)[0]); print(len(v.get("injectSteps",[])))')
rm -rf "$AG/profile"; if [ -n "$CUR_SAVE" ]; then ln -sfn "$CUR_SAVE" "$HOME/.mergeworthy/current"; else rm -f "$HOME/.mergeworthy/current"; fi
check "agy: pre-skill-gate and PostInvocation recover from Antigravity's config/plugins/ read_file boundary by naming ~/.mergeworthy/current/skills/<name>/SKILL.md" "1 1 1 allow:0 0" "$r_psg_agy $r_pi_hint $r_cur_ok $r_pi_none"
# the repository-read checks run in a repo of their own with no remote, so nothing but AGENTS.md stands between a write and allow;
# rd <step>: the write's decision, and for a denial whether it names AGENTS.md as unread
AGC="$AG/readrepo"; git init -q -b main "$AGC"; git -C "$AGC" -c user.name=t -c user.email=t@t commit -q --allow-empty -m a; echo 'Be nice.' > "$AGC/AGENTS.md"
W="{\"name\":\"write_file\",\"args\":{\"Path\":\"$AGC/x.txt\",\"Content\":\"x\"}}"; RA="{\"name\":\"read_file\",\"args\":{\"Path\":\"$AGC/AGENTS.md\"}}"
rd() { agy_ev PreToolUse "{\"id\":\"c\",$(echo "$W" | cut -c2-)" "$1" | python3 -c 'import json, sys
o = sys.stdin.read(); v = json.loads(o.rsplit(" ", 1)[0]); rc = o.rsplit(" ", 1)[1].strip()
print(v["decision"] + ("" if v["decision"] == "allow" else ":" + str(int("read this repo\x27s instructions first" in v.get("reason", "") and sys.argv[1] in v["reason"]))) + ":" + rc)' "$AGC/AGENTS.md"; }
export AGC
agt "$U" "{\"type\":\"PLANNER_RESPONSE\",\"tool_calls\":[$W]}"
a1=$(rd 2)
agt "$U" "{\"type\":\"PLANNER_RESPONSE\",\"tool_calls\":[$RA,$W]}" '{"type":"GENERIC","content":"1: Be nice."}'
check "agy: a file write before AGENTS.md was read is denied naming it; read in the same model turn (step 2, the write step 3), it is allowed" "deny:1:0 allow:0" "$a1 $(rd 3)"
# only a read of AGENTS.md that succeeded counts: a cat that failed with no output, or one declined (agy logs no result), doesn't
CA='{"name":"run_command","args":{"CommandLine":"cat AGENTS.md 2>/dev/null"}}'
agt "$U" "{\"type\":\"PLANNER_RESPONSE\",\"tool_calls\":[$CA]}" '{"type":"GENERIC","content":"Command exited with code 1.\n\nNo output from the command."}' "{\"type\":\"PLANNER_RESPONSE\",\"tool_calls\":[$W]}"
a1=$(rd 4)
agt "$U" "{\"type\":\"PLANNER_RESPONSE\",\"tool_calls\":[$CA]}" "$U" "{\"type\":\"PLANNER_RESPONSE\",\"tool_calls\":[$W]}"
a2=$(rd 4)
agt "$U" "{\"type\":\"PLANNER_RESPONSE\",\"tool_calls\":[$CA]}" '{"type":"GENERIC","content":"Command exited with code 0.\n\nCommand output:\nBe nice.\n"}' "{\"type\":\"PLANNER_RESPONSE\",\"tool_calls\":[$W]}"
check "agy: a file write after a cat of AGENTS.md that failed, or one declined (no result), is denied naming it; after one that succeeded it is allowed" "deny:1:0 deny:1:0 allow:0" "$a1 $a2 $(rd 4)"
# a background cat of AGENTS.md counts once its task ended with success: not while it runs, nor after it failed
CB='{"name":"run_command","args":{"CommandLine":"sleep 5; cat AGENTS.md 2>/dev/null","WaitMsBeforeAsync":500}}'
CS='{"type":"GENERIC","status":"RUNNING","content":"Created At: x\nTool is running as a background task with task id: c1/task-2\nTask Description: cat\nTask logs are available at: file:///x/task-2.log"}'
ce() { echo "{\"type\":\"SYSTEM_MESSAGE\",\"source\":\"SYSTEM\",\"content\":\"<SYSTEM_MESSAGE>\\n[Message] timestamp=x sender=c1/task-2 priority=MESSAGE_PRIORITY_HIGH content=Task id \\\"c1/task-2\\\" finished with result:\\n$1\\n\\nLog: file:///x/task-2.log\\n</SYSTEM_MESSAGE>\"}"; }
agt "$U" "{\"type\":\"PLANNER_RESPONSE\",\"tool_calls\":[$CB]}" "$CS" "{\"type\":\"PLANNER_RESPONSE\",\"tool_calls\":[$W]}"
a1=$(rd 4)
agt "$U" "{\"type\":\"PLANNER_RESPONSE\",\"tool_calls\":[$CB]}" "$CS" "$(ce 'Command exited with code 1.\n\nNo output from the command.')" "{\"type\":\"PLANNER_RESPONSE\",\"tool_calls\":[$W]}"
a2=$(rd 5)
agt "$U" "{\"type\":\"PLANNER_RESPONSE\",\"tool_calls\":[$CB]}" "$CS" "$(ce 'Command exited with code 0.\n\nCommand output:\nBe nice.')" "{\"type\":\"PLANNER_RESPONSE\",\"tool_calls\":[$W]}"
check "agy: a file write while a background cat of AGENTS.md runs, or after it failed, is denied naming it; after it succeeded it is allowed" "deny:1:0 deny:1:0 allow:0" "$a1 $a2 $(rd 5)"
rm -f "$HOME/.mergeworthy/agy/c1.post"; unset AGC
# a declined push's queued check runs as failed at PostInvocation: its pending action goes, none recorded
export OWN_PENDING="$T/agy-own-d" PUSHED_HEADS="$T/agy-heads-d"; rm -f "$HOME/.mergeworthy/agy/c1.post"
agt "$U" "{\"type\":\"PLANNER_RESPONSE\",\"tool_calls\":[$PUSH]}"; agy_ev PostToolUse "{\"id\":\"g\",$(echo "$PUSH" | cut -c2-)" 2 >/dev/null
python3 -c 'import sys; sys.path.insert(0, sys.argv[1]); import agy, own_actions; own_actions.intend(agy.call_id("c1", 2), {"PUSHED_HEADS": ["o/r declined"]})' "$R/hooks"
agt "$U" "{\"type\":\"PLANNER_RESPONSE\",\"tool_calls\":[$PUSH]}" "$U" '{"type":"PLANNER_RESPONSE","content":"Not pushed."}'; agy_ev PostInvocation >/dev/null
check "agy: a declined push (no result step) is settled as failed at PostInvocation: queued check gone, pending action dropped, no head recorded" "0 0 0" \
  "$(wc -l < "$HOME/.mergeworthy/agy/c1.post") $(cat "$OWN_PENDING" 2>/dev/null | wc -l) $(cat "$PUSHED_HEADS" 2>/dev/null | wc -l)"
unset OWN_PENDING PUSHED_HEADS; rm -f "$HOME/.mergeworthy/agy/c1.post"
check "agy: its own subagents (swarm) are denied" 1 "$(agy_ev PreToolUse '{"id":"s","name":"swarm","args":{"action":"add","name":"w","brief":"b"}}' 2 | grep -c '"decision": "deny".*delegate_task')"
check "agy: a call no hook refuses is allowed in agy's form (an empty stdout or {} would not say so)" '{"decision": "allow"} 0' "$(agt "$U" '{"type":"PLANNER_RESPONSE","tool_calls":[{"name":"run_command","args":{"CommandLine":"ls"}}]}'; agy_ev PreToolUse '{"id":"l","name":"run_command","args":{"CommandLine":"ls"}}' 2)"
check "agy: input it can't read is denied, with exit 0 and a JSON verdict" "deny 0" "$(o=$(echo 'not json' | python3 "$R/hooks/agy.py" PreToolUse); rc=$?; printf '%s' "$o" | python3 -c 'import json, sys; print(json.load(sys.stdin)["decision"], end=" ")'; echo $rc)"
# a command's result reaches agy's transcript after its PostToolUse: its PostToolUse hooks run at PostInvocation, after the model's calls ran
agt "$U" "{\"type\":\"PLANNER_RESPONSE\",\"tool_calls\":[$PUSH]}"
agy_ev PostToolUse "{\"id\":\"g\",$(echo "$PUSH" | cut -c2-)" 2 >/dev/null; p1=$(wc -l < "$HOME/.mergeworthy/agy/c1.post")
agt "$U" "{\"type\":\"PLANNER_RESPONSE\",\"tool_calls\":[$PUSH]}" '{"type":"GENERIC","content":"Command exited with code 1.\n\nCommand output:\nfatal: no remote\n"}' '{"type":"PLANNER_RESPONSE","content":"Pushed."}'
agy_ev PostInvocation >/dev/null; p2=$(wc -l < "$HOME/.mergeworthy/agy/c1.post"); s1=$(agy_ev Stop "" 0 0)
check "agy: a command's PostToolUse waits for its result, then runs at PostInvocation and is done" "1 0" "$p1 $p2"
check "agy: Stop continues with what stop-lint says (a session that pushed, without scope.md)" "continue scope.md" \
  "$(printf '%s' "$s1" | python3 -c 'import json, sys; v = json.loads(sys.stdin.read().rsplit(" ", 1)[0]); print(v.get("decision"), "scope.md" if "scope.md" in v.get("reason", "") else v)')"
# a background command (agy's RUNNING result step naming its task) ends when agy's message says that task finished
BG='{"name":"run_command","args":{"CommandLine":"git push origin HEAD:refs/heads/bg","WaitMsBeforeAsync":500}}'; LS='{"name":"run_command","args":{"CommandLine":"ls"}}'
BGS='{"type":"GENERIC","status":"RUNNING","content":"Created At: x\nTool is running as a background task with task id: c1/task-2\nTask Description: git push\nTask logs are available at: file:///x/task-2.log"}'
BGE='{"type":"SYSTEM_MESSAGE","source":"SYSTEM","content":"<SYSTEM_MESSAGE>\n[Message] timestamp=x sender=c1/task-2 priority=MESSAGE_PRIORITY_HIGH content=Task id \"c1/task-2\" finished with result:\nCommand exited with code 0.\n\nCommand output:\npushed\n\nLog: file:///x/task-2.log\n</SYSTEM_MESSAGE>"}'
export OWN_PENDING="$T/agy-own" PUSHED_HEADS="$T/agy-heads"; rm -f "$HOME/.mergeworthy/agy/c1.post"
agt "$U" "{\"type\":\"PLANNER_RESPONSE\",\"tool_calls\":[$BG]}" "$BGS"; agy_ev PostToolUse "{\"id\":\"b\",$(echo "$BG" | cut -c2-)" 2 >/dev/null
bgres() { python3 -c 'import json, sys
for l in open(sys.argv[1]):
    for c in (json.loads(l).get("message") or {}).get("content") or []:
        if isinstance(c, dict) and c.get("type") == "tool_result" and c["tool_use_id"].endswith("-2"): print(c[sys.argv[2]])' "$HOME/.mergeworthy/agy/c1.jsonl" "$1"; }
python3 -c 'import sys; sys.path.insert(0, sys.argv[1]); import own_actions; own_actions.intend(sys.argv[2], {"PUSHED_HEADS": ["o/r bg"]})' "$R/hooks" "$(bgres tool_use_id)"
agt "$U" "{\"type\":\"PLANNER_RESPONSE\",\"tool_calls\":[$BG]}" "$BGS" "{\"type\":\"PLANNER_RESPONSE\",\"tool_calls\":[$LS]}"
agy_ev PreToolUse "{\"id\":\"l\",$(echo "$LS" | cut -c2-)" 4 >/dev/null; b1="$(wc -l < "$HOME/.mergeworthy/agy/c1.post") $(bgres is_error) $(cat "$PUSHED_HEADS" 2>/dev/null | wc -l)"
agt "$U" "{\"type\":\"PLANNER_RESPONSE\",\"tool_calls\":[$BG]}" "$BGS" "{\"type\":\"PLANNER_RESPONSE\",\"tool_calls\":[$LS]}" '{"type":"GENERIC","content":"Command exited with code 0.\n\nCommand output:\nx\n"}' "$BGE" '{"type":"PLANNER_RESPONSE","content":"Pushed."}'
agy_ev PostInvocation >/dev/null
check "agy: a background command stays pending while it runs, its start an error in the transcript until the task succeeds; once its task finished with exit 0 it is settled as a success" "1 True 0 | 0 o/r bg" \
  "$b1 | $(wc -l < "$HOME/.mergeworthy/agy/c1.post") $(cat "$PUSHED_HEADS" 2>/dev/null)"
check "agy: its end is Claude Code's <task-notification>, not Stop feedback" 1 "$(grep -c '<task-notification>.*<status>completed</status>' "$HOME/.mergeworthy/agy/c1.jsonl")"
# the exit is agy's line above the command's output, never a line of that output: background and foreground
rm -f "$OWN_PENDING" "$PUSHED_HEADS" "$HOME/.mergeworthy/agy/c1.post"
agt "$U" "{\"type\":\"PLANNER_RESPONSE\",\"tool_calls\":[$BG]}" "$BGS"; agy_ev PostToolUse "{\"id\":\"b\",$(echo "$BG" | cut -c2-)" 2 >/dev/null
python3 -c 'import sys; sys.path.insert(0, sys.argv[1]); import own_actions; own_actions.intend(sys.argv[2], {"PUSHED_HEADS": ["o/r bg"]})' "$R/hooks" "$(bgres tool_use_id)"
agt "$U" "{\"type\":\"PLANNER_RESPONSE\",\"tool_calls\":[$BG]}" "$BGS" "{\"type\":\"PLANNER_RESPONSE\",\"tool_calls\":[$LS]}" '{"type":"GENERIC","content":"Command exited with code 3.\n\nCommand output:\nCommand exited with code 0.\n"}' "$(echo "$BGE" | sed 's/code 0\.\\n\\nCommand output:\\npushed/code 3.\\n\\nCommand output:\\nCommand exited with code 0./')" '{"type":"PLANNER_RESPONSE","content":"Pushed."}'
agy_ev PostInvocation >/dev/null
check "agy: a command that exits 3 after printing \"Command exited with code 0.\" failed, run in the background (no head recorded, its task failed) or not (an error)" "0 0 1 True" \
  "$(wc -l < "$OWN_PENDING") $(cat "$PUSHED_HEADS" 2>/dev/null | wc -l) $(grep -c '<status>failed</status>' "$HOME/.mergeworthy/agy/c1.jsonl") $(python3 -c 'import json, sys
for l in open(sys.argv[1]):
    for c in (json.loads(l).get("message") or {}).get("content") or []:
        if isinstance(c, dict) and c.get("type") == "tool_result" and c["tool_use_id"].endswith("-4"): print(c["is_error"])' "$HOME/.mergeworthy/agy/c1.jsonl")"
# step numbers restart in each conversation: one conversation's command never settles another's at the same step
rm -f "$OWN_PENDING" "$PUSHED_HEADS" "$HOME/.mergeworthy/agy/c1.post"
python3 -c 'import sys; sys.path.insert(0, sys.argv[1]); import agy, own_actions
own_actions.intend(agy.call_id("session-A", 2), {"PUSHED_HEADS": ["fixture-owner fixture-head"]})' "$R/hooks"
PF='{"name":"run_command","args":{"CommandLine":"printf ok"}}'
agt "$U" "{\"type\":\"PLANNER_RESPONSE\",\"tool_calls\":[$PF]}"; agy_ev PostToolUse "{\"id\":\"p\",$(echo "$PF" | cut -c2-)" 2 >/dev/null
agt "$U" "{\"type\":\"PLANNER_RESPONSE\",\"tool_calls\":[$PF]}" '{"type":"GENERIC","content":"Command exited with code 0.\n\nCommand output:\nok\n"}' '{"type":"PLANNER_RESPONSE","content":"Done."}'
agy_ev PostInvocation >/dev/null
check "agy: conversation c1's command at step 2 leaves session-A's pending action at step 2 pending" "1 0" "$(grep -c 'fixture-head' "$OWN_PENDING") $(cat "$PUSHED_HEADS" 2>/dev/null | wc -l)"
# a check's block after a call reaches the model at PostInvocation, and refuses nothing later: a new issue whose watcher
# post-bash-register can't tell, then a swarm call refused for its own reason only
GI='{"name":"run_command","args":{"CommandLine":"gh issue create -R fixture/repo --title x --body x"}}'; SW='{"name":"swarm","args":{"action":"add","name":"w","brief":"b"}}'
agt "$U" "{\"type\":\"PLANNER_RESPONSE\",\"tool_calls\":[$GI]}"; agy_ev PostToolUse "{\"id\":\"g\",$(echo "$GI" | cut -c2-)" 2 >/dev/null
agt "$U" "{\"type\":\"PLANNER_RESPONSE\",\"tool_calls\":[$GI]}" '{"type":"GENERIC","content":"Command exited with code 0.\n\nCommand output:\ncreated\n"}' "{\"type\":\"PLANNER_RESPONSE\",\"tool_calls\":[$SW]}"
inj() { python3 -c 'import json, sys; v = json.loads(sys.stdin.read().rsplit(" ", 1)[0]); print(" ".join(s["systemMessage"]["systemMessage"] for s in v.get("injectSteps", [])))'; }
check "agy: a check's block after a call reaches the model at PostInvocation as a system message; a later swarm call is refused for its own reason only" "1 0 1" \
  "$(agy_ev PostInvocation | inj | grep -c 'your call run_command (step 2)') $(agy_ev PreToolUse "{\"id\":\"s\",$(echo "$SW" | cut -c2-)" 4 | python3 -c 'import json, sys; r = json.loads(sys.stdin.read().rsplit(" ", 1)[0])["reason"]; print(r.count("your call run_command"), r.count("delegate_task"))')"
# Antigravity's SessionStart puts the bin/ commands on PATH, as Claude Code's does
rm -rf "$HOME/.local/bin"; agt "$U"; agy_ev SessionStart >/dev/null
check "agy: SessionStart links the bin/ commands an agy session runs (pr-steps, gate-pass, gh-watch-start) through ~/.mergeworthy/current" \
  "$HOME/.mergeworthy/current/bin/pr-steps $HOME/.mergeworthy/current/bin/gate-pass $HOME/.mergeworthy/current/bin/gh-watch-start" \
  "$(readlink "$HOME/.local/bin/pr-steps") $(readlink "$HOME/.local/bin/gate-pass") $(readlink "$HOME/.local/bin/gh-watch-start")"
check "agy: under T3 a SessionStart whose thread T3's session list doesn't hold says so; outside T3 it says nothing" "1 0" \
  "$(T3CODE_THREAD_ID=th-agy agy_ev SessionStart | inj | grep -c "T3's session list .* \(can't be read\|holds no session of this thread\)") $(agy_ev SessionStart | inj | grep -c "T3's session list")"
# two sessions starting at once both record their catalog while both clear the same expired records
SD="$HOME/.mergeworthy/sessions"; mkdir -p "$SD"; for i in $(seq 1500); do : > "$SD/old-$i"; done; touch -d 2000-01-01 "$SD"/old-*; rm -f "$SD/ag-a" "$SD/ag-b"
for c in ag-a ag-b; do echo "{\"conversationId\":\"$c\",\"hookEventName\":\"SessionStart\"}" | python3 "$R/hooks/agy.py" SessionStart > "$T/$c.out" & done; wait
check "agy: two SessionStarts at once among 1500 expired records both record the skill graph, with no error" "graph graph 0 0" \
  "$(cut -d' ' -f2 "$SD/ag-a" 2>/dev/null || echo none) $(cut -d' ' -f2 "$SD/ag-b" 2>/dev/null || echo none) $(ls "$SD" | grep -c '^old-') $(cat "$T/ag-a.out" "$T/ag-b.out" | grep -c Error)"
# a conversation reopened after its catalog record expired (agy runs no SessionStart for session/load or resume) gets it back
rm -f "$SD/c1"; agt "$U" "{\"type\":\"PLANNER_RESPONSE\",\"tool_calls\":[$LS]}"; agy_ev PreToolUse "{\"id\":\"l\",$(echo "$LS" | cut -c2-)" 2 >/dev/null
check "agy: the first event of a conversation with no catalog record records the skill graph, as resumed" "graph resume" "$(cut -d' ' -f2,3 "$SD/c1" 2>/dev/null)"
# the memory file of an Antigravity session (task step 8): init and prep read its conversation's transcript; c1's earlier steps
# start over without their step times, as a conversation from before them does
rm -f "$HOME/.mergeworthy/agy/c1.seen"; MW="$T/agy-mem"; now=$(date -u +%Y-%m-%dT%H:%M:%SZ)
python3 -c 'import json, sys
for s in [{"type": "USER_INPUT", "source": "USER_EXPLICIT", "content": "<USER_REQUEST>\nremember the cache plan\n</USER_REQUEST>"},
          {"type": "PLANNER_RESPONSE", "content": "Noted: the cache plan."}]:
    print(json.dumps({"step_index": 0 if s["type"] == "USER_INPUT" else 1, "status": "DONE", "created_at": sys.argv[1], **s}))' "$now" > "$AG/t.jsonl"
agy_ev Stop "" 0 0 >/dev/null
m1=$(cd "$AGR" && CLAUDE_CODE_SESSION_ID= ANTIGRAVITY_CONVERSATION_ID=c1 python3 "$R/bin/memory-prep" init "$MW" thread-agy >/dev/null 2>&1; echo $?)
m2=$(cd "$AGR" && python3 "$R/bin/memory-prep" prep "$MW" >/dev/null 2>&1; echo $?)
check "agy: memory-prep init and prep from an Antigravity session exit 0 and take its prompt and its answer" "0 0 1 1" \
  "$m1 $m2 $(grep -c 'USER\] remember the cache plan' "$MW/memory-new.txt" 2>/dev/null) $(grep -c 'ASSISTANT\] Noted: the cache plan.' "$MW/memory-new.txt" 2>/dev/null)"
sed -i "\|^$MW\$|d" "$HOME/.mergeworthy/memory-roots.txt"
# agy's steps carry whole seconds: a ruling and its correction in one second keep the conversation's order
MW="$T/agy-mem-order"
python3 -c 'import json, sys
for i, (t, c) in enumerate([("USER_INPUT", "Zebra configuration is enabled."), ("PLANNER_RESPONSE", "Zebra enabled."),
                            ("USER_INPUT", "Actually, zebra configuration is disabled."), ("PLANNER_RESPONSE", "Acknowledged, zebra disabled.")]):
    print(json.dumps({"step_index": i, "status": "DONE", "created_at": sys.argv[1], "type": t, "source": "USER_EXPLICIT",
                      "content": f"<USER_REQUEST>\n{c}\n</USER_REQUEST>" if t == "USER_INPUT" else c}))' "$now" > "$AG/t.jsonl"
agy_ev Stop "" 0 0 >/dev/null
(cd "$AGR" && CLAUDE_CODE_SESSION_ID= ANTIGRAVITY_CONVERSATION_ID=c1 python3 "$R/bin/memory-prep" init "$MW" thread-agy >/dev/null 2>&1 && python3 "$R/bin/memory-prep" prep "$MW" >/dev/null 2>&1)
check "agy: memory-prep keeps the order of prompts and answers that share one second" "Zebra configuration is enabled.|Zebra enabled.|Actually, zebra configuration is disabled.|Acknowledged, zebra disabled." \
  "$(sed -n 's/^\[[^]]* \(USER\|ASSISTANT\)\] //p' "$MW/memory-new.txt" 2>/dev/null | paste -sd'|')"
# each entry's time is when an event first showed its step, a microsecond apart at least: a refresh that stops after the ruling's
# answer (its chunk's last header, as delegate/memory-refresh.md writes it) leaves the correction to the next one; one that read to
# the last entry covers it
mem_at() { echo "read-through: $2" >> "$1/memory-notes.txt"; printf '# Memory\n<!-- covered-until: %s -->\n' "$2" > "$1/memory.md"
  b=$(python3 -c 'import sys; sys.path.insert(0, sys.argv[1]); import memory_file as mf; print(mf.behind(sys.argv[2]))' "$R/hooks" "$1")
  echo "$b $(python3 "$R/bin/memory-prep" prep "$1" | grep -c 'nothing new') $(sed -n 's/^\[[^]]* \(USER\|ASSISTANT\)\] //p' "$1/memory-new.txt" | paste -sd'|')"; }
hd() { sed -n 's/^\[\([^ ]*\) \(USER\|ASSISTANT\)\] .*/\1/p' "$1/memory-new.txt" | sed -n "$2p"; }
h2=$(hd "$MW" 2); h4=$(hd "$MW" 4)
check "agy: memory stopped at the ruling's answer: behind, and the next prep has the correction and its answer" \
  "True 0 Actually, zebra configuration is disabled.|Acknowledged, zebra disabled." "$(mem_at "$MW" "$h2")"
check "agy: memory read to the last entry of that second: not behind, nothing new" "False 1" "$(mem_at "$MW" "$h4" | cut -d' ' -f1,2)"
sed -i "\|^$MW\$|d" "$HOME/.mergeworthy/memory-roots.txt"
# a T3 handoff continues a conversation in a new one, in the same second of agy's: the memory reads both in the order they were seen
st() { # <file> <type:content>...: agy's steps, all in one second
  f=$1; shift; python3 -c 'import json, sys
for i, a in enumerate(sys.argv[2:]):
    t, c = a.split(":", 1)
    print(json.dumps({"step_index": i, "status": "DONE", "created_at": sys.argv[1], "type": t, "source": "USER_EXPLICIT",
                      "content": f"<USER_REQUEST>\n{c}\n</USER_REQUEST>" if t == "USER_INPUT" else c}))' "$now" "$@" > "$f"; }
ev2() { python3 -c 'import json, sys; print(json.dumps({"conversationId": sys.argv[1], "cwd": sys.argv[2], "transcriptPath": sys.argv[3], "hookEventName": "Stop", "executionNum": 0}))' "$1" "$AGR" "$AG/$1.jsonl" | python3 "$R/hooks/agy.py" Stop >/dev/null; }
OLD=("USER_INPUT:Former instruction" "PLANNER_RESPONSE:Former answer" "USER_INPUT:Later former instruction" "PLANNER_RESPONSE:Later former answer")
hand() { printf 'USER_INPUT:Context handoff (manual_context):\nThread: %s' "$1"; }  # T3's handoff to a new conversation, naming the thread
hinit() { (cd "$AGR" && CLAUDE_CODE_SESSION_ID= ANTIGRAVITY_CONVERSATION_ID=$2 python3 "$R/bin/memory-prep" init "$1" "$3" >/dev/null 2>&1 && python3 "$R/bin/memory-prep" prep "$1" >/dev/null 2>&1); }
MH="$T/agy-mem-hand"; st "$AG/hold.jsonl" "${OLD[@]}"; ev2 hold; st "$AG/hnew.jsonl" "$(hand thread-hand)" "PLANNER_RESPONSE:Unread new answer"; ev2 hnew; hinit "$MH" hold thread-hand
check "agy: the first prep after a handoff in the same second: the old conversation's entries, then the new one's answer" \
  "Former instruction|Former answer|Later former instruction|Later former answer|Unread new answer" "$(sed -n 's/^\[[^]]* \(USER\|ASSISTANT\)\] //p' "$MH/memory-new.txt" | paste -sd'|')"
check "agy: a refresh that stopped after the old conversation's answer: behind, and the next prep has the rest of both conversations" \
  "True 0 Later former instruction|Later former answer|Unread new answer" "$(mem_at "$MH" "$(hd "$MH" 2)")"
MH3="$T/agy-mem-hand3"; st "$AG/hold3.jsonl" "${OLD[@]}"; ev2 hold3; hinit "$MH3" hold3 thread-hand3; h4=$(hd "$MH3" 4); mem_at "$MH3" "$h4" >/dev/null
st "$AG/hnew3.jsonl" "$(hand thread-hand3)" "PLANNER_RESPONSE:Unread new answer"; ev2 hnew3
check "agy: a refresh that read the old conversation to its end before the handoff: not behind (no one typed since), and the next prep has the new answer" \
  "False 0 Unread new answer" "$(mem_at "$MH3" "$h4")"
st "$AG/hnew3.jsonl" "$(hand thread-hand3)" "PLANNER_RESPONSE:Unread new answer" $'USER_INPUT:<t3_code_instructions>\n## T3 Code interaction mode: Default\n</t3_code_instructions>\n\n<user_request>\nKeep the old API.\n</user_request><runtime_info>In case you\'re asked: you are running in T3 Code.</runtime_info>'; ev2 hnew3
check "agy: an owner's message T3 sent, in T3's wrapping inside agy's tag, makes it behind, and prep has the typed text alone" \
  "True 0 Unread new answer|Keep the old API." "$(mem_at "$MH3" "$h4")"
times() { python3 -c 'import json, sys; print(" ".join(json.loads(l)["timestamp"] for l in open(sys.argv[1])))' "$HOME/.mergeworthy/agy/hold.jsonl"; }
t1=$(times); ev2 hold
check "agy: rebuilding the transcript at a later event keeps every entry's time, each after the one before" "same yes" \
  "$([ "$t1" = "$(times)" ] && echo same || echo changed) $(python3 -c 'import sys; t = sys.argv[1].split(); print("yes" if t == sorted(set(t)) and len(t) == 4 else "no")' "$t1")"
sed -i "\|^$MH\$|d; \|^$MH3\$|d" "$HOME/.mergeworthy/memory-roots.txt"
# T3 Code can switch the thread's provider: memory set up under one follows the thread's later session under the other
CD="$HOME/.claude/projects/$(printf '%s' "$AGR" | sed 's/[^A-Za-z0-9]/-/g')"; mkdir -p "$CD"
clog() { # <session> <text of a typed prompt> <answer> [thread a T3 handoff names first]: a Claude Code session log in the checkout's folder
  python3 -c 'import json, sys, datetime as d
f, w0, p, a = sys.argv[1:5]; t = d.datetime.now(d.timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.%f")[:-3] + "Z"
w = lambda o: open(f, "a").write(json.dumps({**o, "timestamp": t, "cwd": w0}, separators=(",", ":")) + "\n")
if len(sys.argv) > 5: w({"type": "user", "promptSource": "sdk", "message": {"role": "user", "content": "Context handoff (manual_context):\nThread: " + sys.argv[5]}})
w({"type": "user", "promptSource": "typed", "message": {"role": "user", "content": p}})
w({"type": "assistant", "message": {"role": "assistant", "content": [{"type": "text", "text": a}], "stop_reason": "end_turn"}})' "$CD/$1.jsonl" "$AGR" "$2" "$3" ${4:+"$4"}; }
MXA="$T/agy-mem-to-claude"; st "$AG/xa.jsonl" "USER_INPUT:Agy ruling" "PLANNER_RESPONSE:Agy answer"; ev2 xa; hinit "$MXA" xa thread-xa; mem_at "$MXA" "$(hd "$MXA" 2)" >/dev/null
clog claude-xa "Claude ruling" "Claude answer" thread-xa
check "agy: memory set up under Antigravity follows the thread to Claude Code: behind, and prep has Claude's prompt and answer" \
  "True 0 Claude ruling|Claude answer" "$(mem_at "$MXA" "$(hd "$MXA" 2)")"
MXB="$T/agy-mem-to-agy"; clog cs-xb "Claude first" "Claude first answer"
(cd "$AGR" && env -u ANTIGRAVITY_CONVERSATION_ID CLAUDE_CODE_SESSION_ID=cs-xb python3 "$R/bin/memory-prep" init "$MXB" thread-xb >/dev/null 2>&1 && python3 "$R/bin/memory-prep" prep "$MXB" >/dev/null 2>&1)
mem_at "$MXB" "$(hd "$MXB" 2)" >/dev/null
st "$AG/xb.jsonl" "$(hand thread-xb)" "USER_INPUT:Agy later" "PLANNER_RESPONSE:Agy later answer"; ev2 xb
check "agy: memory set up under Claude Code follows the thread to Antigravity: behind, and prep has agy's prompt and answer" \
  "True 0 Agy later|Agy later answer" "$(mem_at "$MXB" "$(hd "$MXB" 2)")"
# T3's handoff into an Antigravity conversation comes in its wrapping too; a log a cache from before marked as another session's is read again
st "$AG/xb2.jsonl" $'USER_INPUT:<t3_code_instructions>\n## T3 Code interaction mode: Default\n</t3_code_instructions>\n\n<user_request>\nContext handoff (manual_context):\nThread: thread-xb\n</user_request>' "PLANNER_RESPONSE:Wrapped handoff answer"; ev2 xb2
python3 -c 'import json, os, sys; c = json.load(open(sys.argv[2])); c.update({sys.argv[1]: [os.path.getsize(sys.argv[1]), False], "version": 3}); json.dump(c, open(sys.argv[2], "w"))' "$HOME/.mergeworthy/agy/xb2.jsonl" "$MXB/.memory-orchestrator-logs.json"
check "agy: an Antigravity conversation that T3's wrapped handoff opens is the thread's, also where a cache from before marked it as none" 1 \
  "$(python3 -c 'import os, sys; sys.path.insert(0, sys.argv[1]); import memory_file as mf; print(sum(os.path.basename(p) == "xb2.jsonl" for p in mf.thread_logs(sys.argv[2])))' "$R/hooks" "$MXB")"
sed -i "\|^$MXA\$|d; \|^$MXB\$|d" "$HOME/.mergeworthy/memory-roots.txt"
# a session in the other provider's folder joins the thread only by T3's handoff naming it, in an entry of the same checkout:
# under Claude Code, an Antigravity conversation of this checkout that only mentions the thread, or one of another checkout
# that T3 handed it to, is another session's
ago() { # <conversation> <cwd> <type:content>...: agy's conversation in cwd, transcribed at a Stop there
  local c=$1 w=$2; shift 2; st "$AG/$c.jsonl" "$@"
  python3 -c 'import json, sys; print(json.dumps({"conversationId": sys.argv[1], "cwd": sys.argv[2], "transcriptPath": sys.argv[3], "hookEventName": "Stop", "executionNum": 0}))' "$c" "$w" "$AG/$c.jsonl" | python3 "$R/hooks/agy.py" Stop >/dev/null; }
MXC="$T/agy-mem-typed"; clog cs-xc "Claude first" "Claude first answer"
(cd "$AGR" && env -u ANTIGRAVITY_CONVERSATION_ID CLAUDE_CODE_SESSION_ID=cs-xc python3 "$R/bin/memory-prep" init "$MXC" thread-xc >/dev/null 2>&1 && python3 "$R/bin/memory-prep" prep "$MXC" >/dev/null 2>&1)
mem_at "$MXC" "$(hd "$MXC" 2)" >/dev/null
AGO="$AG/other-repo"; mkdir -p "$AGO"
ago xc-typed "$AGR" "USER_INPUT:What did thread-xc decide?" "PLANNER_RESPONSE:Typed mention answer"
ago xc-other "$AGO" "$(hand thread-xc)" "USER_INPUT:Other checkout ruling" "PLANNER_RESPONSE:Other checkout answer"
check "agy: under Claude Code, an Antigravity conversation of the checkout that only mentions the thread, and one of another checkout T3 handed it to, don't join it: not behind" \
  "False" "$(python3 -c 'import sys; sys.path.insert(0, sys.argv[1]); import memory_file; print(memory_file.behind(sys.argv[2]))' "$R/hooks" "$MXC")"
# a log in the other provider's folder deleted between the listing and its read (agy's SessionStart prune) is skipped
ago xc-pruned "$AGR" "USER_INPUT:Pruned" "PLANNER_RESPONSE:Pruned answer"
check "agy: under Claude Code, an Antigravity log pruned while memory reads the folder is skipped, and the refresh goes on: not behind" "False" \
  "$(python3 -c 'import os, sys; sys.path.insert(0, sys.argv[1]); import agy, memory_file
listdir = os.listdir
def pruned(d):  # the listing, then agy prunes the file before memory reads it
    names = listdir(d)
    if d == agy.DIR and "xc-pruned.jsonl" in names: os.remove(os.path.join(d, "xc-pruned.jsonl"))
    return names
os.listdir = pruned
try: print(memory_file.behind(sys.argv[2]))
except OSError as e: print(type(e).__name__)' "$R/hooks" "$MXC")"
# the folder memory.source names gone: the check fails, as memory is set up from it, never reads as nothing new
MXD="$T/agy-mem-gone"; GO="$AG/gone-repo"; mkdir -p "$GO"; GLD="$HOME/.claude/projects/$(printf '%s' "$GO" | sed 's/[^A-Za-z0-9]/-/g')"; mkdir -p "$GLD"
(cd "$GO" && env -u ANTIGRAVITY_CONVERSATION_ID CLAUDE_CODE_SESSION_ID=cs-xd python3 "$R/bin/memory-prep" init "$MXD" thread-xd >/dev/null 2>&1)
rmdir "$GLD"
check "agy: memory set up, then its session-log folder gone: the behind check fails" "set FileNotFoundError" \
  "$([ -f "$MXD/memory.source" ] && echo set) $(python3 -c 'import sys; sys.path.insert(0, sys.argv[1]); import memory_file
try: print(memory_file.behind(sys.argv[2]))
except OSError as e: print(type(e).__name__)' "$R/hooks" "$MXD")"
sed -i "\|^$MXC\$|d; \|^$MXD\$|d" "$HOME/.mergeworthy/memory-roots.txt"
# a step first seen more than 10 minutes after agy's own time for it (a conversation reopened, pruned or from before step times)
# keeps agy's time: old history stays old for the memory and for every hook that reads a time
sta() { # <conversation> <ago>|<type:content>...: agy's steps, each at its own time (`date -d` relative, e.g. "-2 days")
  c=$1; shift; python3 -c 'import json, subprocess, sys
for i, a in enumerate(sys.argv[1:]):
    ago, t, c = a.split("|", 1)[0], *a.split("|", 1)[1].split(":", 1)
    at = subprocess.run(["date", "-u", "-d", ago, "+%Y-%m-%dT%H:%M:%SZ"], capture_output=True, text=True).stdout.strip()
    step = {"step_index": i, "status": "DONE", "created_at": at, "type": t, "source": "USER_EXPLICIT"}
    if t == "USER_INPUT": step["content"] = f"<USER_REQUEST>\n{c}\n</USER_REQUEST>"
    elif t == "PLANNER_RESPONSE" and c.startswith("{"): step["tool_calls"] = [json.loads(c)]
    else: step["content"] = c
    print(json.dumps(step))' "$@" > "$AG/$c.jsonl"; }
D2=$(date -u -d '-2 days' +%FT%TZ); M160=$(date -u -d '-160 minutes' +%FT%TZ)  # fixed once: a conversation's steps keep their times when its log grows
OLDX=("$D2|USER_INPUT:Two-day-old ruling" "$D2|PLANNER_RESPONSE:Two-day-old answer")
NEWX=("now|USER_INPUT:Today's ruling" "now|PLANNER_RESPONSE:Today's answer")
lines() { sed -n 's/^\[[^]]* \(USER\|ASSISTANT\)\] //p' "$1/memory-new.txt" | paste -sd'|'; }
MO="$T/agy-mem-old"; sta hage "${OLDX[@]}" "${NEWX[@]}"; ev2 hage; hinit "$MO" hage thread-age
check "agy: the first refresh of a conversation with a two-day-old exchange and no step times takes the last 24 hours only" \
  "Today's ruling|Today's answer" "$(lines "$MO")"
MC="$T/agy-mem-cov"; sta hcov "${OLDX[@]}" "$M160|USER_INPUT:Recent ruling" "$M160|PLANNER_RESPONSE:Recent answer"; ev2 hcov; hinit "$MC" hcov thread-cov
cov=$(sed -n 4p "$AG/hcov.jsonl" | python3 -c 'import json, sys; print(json.load(sys.stdin)["created_at"])')
rm "$HOME/.mergeworthy/agy/hcov.seen"; ev2 hcov
b1=$(echo "read-through: $cov" >> "$MC/memory-notes.txt"; printf '# Memory\n<!-- covered-until: %s -->\n' "$cov" > "$MC/memory.md"
  python3 -c 'import sys; sys.path.insert(0, sys.argv[1]); import memory_file as mf; print(mf.behind(sys.argv[2]))' "$R/hooks" "$MC")
sta hcov "${OLDX[@]}" "$M160|USER_INPUT:Recent ruling" "$M160|PLANNER_RESPONSE:Recent answer" "${NEWX[@]}"; rm "$HOME/.mergeworthy/agy/hcov.seen"; ev2 hcov
check "agy: a conversation covered to its fourth step and rebuilt with no step times: not behind; with today's exchange appended, prep has only that" \
  "False True 0 Today's ruling|Today's answer" "$b1 $(mem_at "$MC" "$cov")"
# pruned (no step times) and reopened, its 17-day-old exchange covered through 16 days ago: its Stop ends the turn, with no refresh order
MP="$T/agy-mem-pruned"; sta hpr "-17 days|USER_INPUT:Old work" "-17 days|PLANNER_RESPONSE:Old work done"; ev2 hpr; hinit "$MP" hpr thread-pr
printf '# Memory\n<!-- covered-until: %s -->\n' "$(date -u -d '-16 days' +%FT%TZ)" > "$MP/memory.md"; echo "read-through: $(date -u -d '-16 days' +%FT%TZ)" > "$MP/memory-notes.txt"
rm "$HOME/.mergeworthy/agy/hpr.seen"
check "agy: a pruned conversation reopened with its old exchange covered: Stop ends the turn ({})" '{} 0' \
  "$(python3 -c 'import json, sys; print(json.dumps({"conversationId": "hpr", "cwd": sys.argv[1], "transcriptPath": sys.argv[2], "hookEventName": "Stop", "executionNum": 0}))' "$AGR" "$AG/hpr.jsonl" \
    | MERGEWORTHY_STOP_CHECKIN=off python3 "$R/hooks/agy.py" Stop | tr -d '\n'; echo " ${PIPESTATUS[1]}")"
sed -i "\|^$MO\$|d; \|^$MC\$|d; \|^$MP\$|d" "$HOME/.mergeworthy/memory-roots.txt"
# a post two days ago from a watch dir that retired an hour ago needs no watcher at today's Stop
WR="$T/agy-retired"; mkdir -p "$WR/drafts"; echo "$WR" >> "$HOME/.claude/gh-watch-dirs.txt"; touch -d '-1 hour' "$WR/retired"
GP="{\"name\":\"run_command\",\"args\":{\"CommandLine\":\"gh issue comment 5 --repo o/r --body-file $WR/drafts/r.md\"}}"
sta hret "-2 days|USER_INPUT:Post the reply" "-2 days|PLANNER_RESPONSE:$GP" "-2 days|GENERIC:Command exited with code 0.

Command output:
https://github.com/o/r/issues/5#issuecomment-1" "${NEWX[@]}"; ev2 hret
check "agy: a post two days before its watch dir retired, read at today's Stop: no watcher asked for" 0 \
  "$(python3 -c 'import json, sys; print(json.dumps({"transcript_path": sys.argv[1], "cwd": sys.argv[2], "session_id": "hret"}))' "$HOME/.mergeworthy/agy/hret.jsonl" "$WR" \
    | MERGEWORTHY_STOP_CHECKIN=off python3 "$R/hooks/stop-lint.py" 2>&1 | grep -c 'nothing wakes it')"
sed -i "\|^$WR\$|d" "$HOME/.claude/gh-watch-dirs.txt"
# the implementation gate's three hours: a read of the tracked source four hours ago is too old, one 100 seconds ago is not
GR="$T/x-work/agy-rd"; git init -q "$GR"; git -C "$GR" remote add origin git@github.com:o/r.git; mkdir -p "$GR/src"; echo 'export {}' > "$GR/src/a.ts"; git -C "$GR" add src/a.ts
RS="{\"name\":\"read_file\",\"args\":{\"Path\":\"$GR/src/a.ts\"}}"
gate() { sta "$1" "$2|USER_INPUT:Read the source" "$2|PLANNER_RESPONSE:$RS" "$2|GENERIC:Showing lines 1-1 of 1
1: export {}" "${NEWX[@]}"; ev2 "$1"
  python3 -c 'import json, sys; print(json.dumps({"tool_name": "mcp__t3-code__delegate_task", "cwd": sys.argv[1], "transcript_path": sys.argv[3], "tool_input": {"task": sys.argv[2], "title": sys.argv[2][:50], "role": "implementation"}}))' "$T" 'Build o/r#9 by skills/code/SKILL.md per ~/.mergeworthy/projects/o/r.md' "$HOME/.mergeworthy/agy/$1.jsonl" \
    | timeout 10 python3 "$R/hooks/pre-agent-dedupe.py" 2>&1 | grep -c 'read the code this change is about yourself'; }
check "agy: an implementation brief after a read of the source four hours ago is refused for it; after one 100 seconds ago it isn't" "1 0" \
  "$(gate hgate4 '-4 hours') $(gate hgate0 '-100 seconds')"
# what a queued check says without blocking (additionalContext) reaches the model too, at PostInvocation, and the next call runs:
# T3 refusing a launch (parent_not_active), as text and as the MCP error T3 returns (agy logs it as an ERROR step)
DT='{"name":"mcp_t3-code_delegate_task","args":{"task":"Research the cache","title":"agy refused"}}'
DR='{"type":"GENERIC","content":"code: parent_not_active"}'
DE='{"type":"GENERIC","status":"ERROR","content":"Created At: x\nCompleted At: x\nEncountered error in step execution: {\"code\":\"parent_not_active\",\"message\":\"The parent thread has no active turn, so it cannot delegate.\"}"}'
pna() { rm -f "$HOME/.mergeworthy/agy/c1.post"; agt "$U" "{\"type\":\"PLANNER_RESPONSE\",\"tool_calls\":[$DT]}"; agy_ev PostToolUse "{\"id\":\"d\",$(echo "$DT" | cut -c2-)" 2 >/dev/null
  agt "$U" "{\"type\":\"PLANNER_RESPONSE\",\"tool_calls\":[$DT]}" "$1" "{\"type\":\"PLANNER_RESPONSE\",\"tool_calls\":[$LS]}"
  echo "$(agy_ev PostInvocation | inj | grep -c 'T3 refused this launch') $(agy_ev PreToolUse "{\"id\":\"l\",$(echo "$LS" | cut -c2-)" 4 | python3 -c 'import json, sys; print(json.loads(sys.stdin.read().rsplit(" ", 1)[0])["decision"])')"; }
check "agy: T3's refusal of a launch, as text or as T3's MCP error, reaches the model at PostInvocation, and the next call is allowed" "1 allow|1 allow" "$(pna "$DR")|$(pna "$DE")"
rm -f "$HOME/.mergeworthy/agy/c1.post"
# a call's queued checks settle at the next call's PreToolUse, so what they record is in place for that call's own checks (two
# calls in one model response); what they say waits for PostInvocation and refuses nothing
sk() { # <skill>...: the model's read_file call of each skill's SKILL.md, then each read's result, whole
  local c="" n; for n in "$@"; do c="$c${c:+,}{\"name\":\"read_file\",\"args\":{\"Path\":\"$R/agy/skills/$n/SKILL.md\"}}"; done
  echo "{\"type\":\"PLANNER_RESPONSE\",\"tool_calls\":[$c]}"; for n in "$@"; do echo "{\"type\":\"GENERIC\",\"content\":\"Showing lines 1-$(wc -l < "$R/agy/skills/$n/SKILL.md") of $(wc -l < "$R/agy/skills/$n/SKILL.md")\"}"; done; }
dec() { python3 -c 'import json, sys; v = json.loads(sys.stdin.read().rsplit(" ", 1)[0]); print(v["decision"] + ":" + str(v.get("reason", "").count(sys.argv[1])))' "$1"; }
two() { # <call json> <its result step> <second call json> <first call's step>: the model's response holds both calls (opened skills: $SKS); agy's
  # PreToolUse of the first, which must allow it (else it prints that verdict and stops, failing the case), its PostToolUse, then its
  # result logged and the second's PreToolUse; prints the second's verdict
  rm -f "$HOME/.mergeworthy/agy/c1.post" "$HOME/.mergeworthy/agy/c1.said"
  agt "$U" "${SKS[@]}" "{\"type\":\"PLANNER_RESPONSE\",\"tool_calls\":[$1,$3]}"; local v; v=$(agy_ev PreToolUse "{\"id\":\"a\",$(echo "$1" | cut -c2-)" "$4")
  [ "$v" = '{"decision": "allow"} 0' ] || { echo "the first call wasn't allowed: $v"; return; }
  agy_ev PostToolUse "{\"id\":\"a\",$(echo "$1" | cut -c2-)" "$4" >/dev/null
  agt "$U" "${SKS[@]}" "{\"type\":\"PLANNER_RESPONSE\",\"tool_calls\":[$1,$3]}" "$2"; agy_ev PreToolUse "{\"id\":\"b\",$(echo "$3" | cut -c2-)" $(($4 + 1)); }
mapfile -t SKS < <(sk delegate)
DL='{"name":"mcp_t3-code_delegate_task","args":{"task":"Topic: cache eviction\nResearch how the cache evicts entries.","title":"agy cache research"}}'
check "agy: two identical delegate_task launches in one response: the second is refused as launched by the first" "deny:1" \
  "$(two "$DL" '{"type":"GENERIC","content":"{\"taskId\":\"task-1\",\"childThreadId\":\"child-1\",\"status\":\"running\"}"}' "$DL" 4 | dec 'an agent for this job is already launched')"
mapfile -t SKS < <(sk task writing post open-issue)
WF="$HOME/.mergeworthy/work/agy-post"; mkdir -p "$WF/drafts"; for n in 1 2 3 4; do printf 'The cache evicts entry %s early.\n' $n > "$WF/drafts/i$n.md"; sha256sum "$WF/drafts/i$n.md" | cut -d' ' -f1 > "$WF/drafts/i$n.md.gate"; done
gp() { echo "{\"name\":\"run_command\",\"args\":{\"CommandLine\":\"gh issue create -R fixture/repo --title Local --body-file $WF/drafts/$1.md${2:-}\"}}"; }
GPR='{"type":"GENERIC","content":"Command exited with code 0.\n\nCommand output:\nhttps://github.com/fixture/repo/issues/3\n"}'
export AGC=$WF
r1=$(two "$(gp i1)" "$GPR" "$(gp i1)" 7 | dec 'i1.md was already posted'); n1=$(agy_ev PostInvocation)
check "agy: one draft posted twice in one response: the second is refused as already posted, and the first's watcher notice reaches the model at PostInvocation, the turn going on by its calls" "deny:1 1 no" \
  "$r1 $(echo "$n1" | inj | grep -c 'your call run_command (step 7): post-bash-register: started the watcher') $(echo "$n1" | grep -q terminationBehavior && echo yes || echo no)"
# a watcher running for the work folder, not yet of fixture/repo: the first post's plain create adds its thread, so the second,
# piped, finds the watcher it needs
bash -c 'exec -a gh-watch-daemon sleep 600' & WPID=$!; echo "$WPID" > "$WF/gh-watch.pid"; : > "$WF/threads.txt"; echo "$WF" >> "$HOME/.claude/gh-watch-dirs.txt"
check "agy: a post that needs a running watcher of its repo, after one in the same response whose plain create added that repo's thread, is allowed" "allow:0" \
  "$(two "$(gp i2)" "$GPR" "$(gp i3 ' | cat')" 7 | dec 'no running watcher')"
kill "$WPID"; sed -i "\#^$WF\$#d" "$HOME/.claude/gh-watch-dirs.txt"
# what a check settled at the next call's PreToolUse said, still owed when the turn stops, is Stop's continuation
check "agy: a check settled at the next call's PreToolUse, its notice still owed at Stop: Stop continues with it, once" "allow continue 1 0" \
  "$(two "$(gp i4)" "$GPR" "$LS" 7 | python3 -c 'import json, sys; print(json.loads(sys.stdin.read().rsplit(" ", 1)[0])["decision"])') $(agy_ev Stop "" 0 0 | python3 -c 'import json, sys; v = json.loads(sys.stdin.read().rsplit(" ", 1)[0]); print(v.get("decision"), v.get("reason", "").count("your call run_command (step 7): post-bash-register: started the watcher"))') $(agy_ev Stop "" 0 1 | grep -c 'your call run_command')"
unset AGC
# a check that settles at a PostInvocation ending in text (agy's completion turn after a background post) continues the turn
GB='{"name":"run_command","args":{"CommandLine":"gh issue create -R fixture/repo --title x --body x","WaitMsBeforeAsync":500}}'
GBS='{"type":"GENERIC","status":"RUNNING","content":"Created At: x\nTool is running as a background task with task id: c1/task-2\nTask Description: gh issue create\nTask logs are available at: file:///x/task-2.log"}'
GBE='{"type":"SYSTEM_MESSAGE","source":"SYSTEM","content":"<SYSTEM_MESSAGE>\n[Message] timestamp=x sender=c1/task-2 priority=MESSAGE_PRIORITY_HIGH content=Task id \"c1/task-2\" finished with result:\nCommand exited with code 0.\n\nCommand output:\ncreated\n\nLog: file:///x/task-2.log\n</SYSTEM_MESSAGE>"}'
rm -f "$HOME/.mergeworthy/agy/c1.post" "$HOME/.mergeworthy/agy/c1.said"
agt "$U" "{\"type\":\"PLANNER_RESPONSE\",\"tool_calls\":[$GB]}" "$GBS"; agy_ev PostToolUse "{\"id\":\"g\",$(echo "$GB" | cut -c2-)" 2 >/dev/null
agt "$U" "{\"type\":\"PLANNER_RESPONSE\",\"tool_calls\":[$GB]}" "$GBS" '{"type":"PLANNER_RESPONSE","content":"It runs."}' "$GBE" '{"type":"PLANNER_RESPONSE","content":"The issue is created."}'
check "agy: a background post's check that settles at a PostInvocation ending in text reaches the model, the turn continued (force_continue)" "1 force_continue" \
  "$(agy_ev PostInvocation | python3 -c 'import json, sys; v = json.loads(sys.stdin.read().rsplit(" ", 1)[0]); print(sum("your call run_command (step 2)" in s["systemMessage"]["systemMessage"] for s in v["injectSteps"]), v.get("terminationBehavior"))')"
rm -f "$HOME/.mergeworthy/agy/c1.post" "$HOME/.mergeworthy/agy/c1.said"
# a conversation's files go at a SessionStart once all of them are untouched for 14 days
AD="$HOME/.mergeworthy/agy"; touch "$AD/old-conv.jsonl" "$AD/old-conv.post" "$AD/new-conv.jsonl" "$AD/new-conv.post"
touch -d 2000-01-01 "$AD/old-conv.jsonl" "$AD/old-conv.post" "$AD/new-conv.post"; touch -d '13 days ago' "$AD/new-conv.jsonl"
agt "$U"; agy_ev SessionStart >/dev/null
check "agy: SessionStart deletes a conversation's files untouched for 14 days, and keeps one with a file touched since" "new-conv.jsonl new-conv.post" "$(cd "$AD" && ls -d old-conv.* new-conv.* 2>/dev/null | paste -sd' ')"
unset OWN_PENDING PUSHED_HEADS
agt "$U" '{"type":"PLANNER_RESPONSE","content":"Hello."}'
check "agy: a Stop no check refuses ends the turn ({})" '{} 0' "$(MERGEWORTHY_STOP_CHECKIN=off agy_ev Stop "" 0 0)"
# <agy hooks.json>: each tool whose matchers it gets wrong, then the script's exit status (a file Python can't read fails it)
mt() { python3 -c 'import json, re, sys
sys.path.insert(0, sys.argv[1] + "/hooks"); import agy
mine = json.load(open(sys.argv[2]))["mergeworthy"]
# the one exception: pre-answer-gate hooks every tool, and agy.py rewrites its whole transcript on each call it gets, so agy sends it only the calls its other checks take
hooked = lambda ev, name: [a for a in agy.matched(ev, name) if a != ["pre-answer-gate.py"]]
for ev in ("PreToolUse", "PostToolUse"):
    for name in [*agy.TOOLS, "swarm", "call_mcp_tool", "mcp_t3-code_delegate_task", "mcp_t3-code_t3_thread_launch", "mcp_t3-code_create_threads", "mcp_t3-code_tool_call"]:
        wants = name in ("call_mcp_tool", "mcp_t3-code_tool_call") or name in agy.OWN_AGENTS and ev == "PreToolUse" or bool(hooked(ev, agy.claude_name(name))) or ev == "PostToolUse" and bool(agy.matched("PostToolUseFailure", agy.claude_name(name)))
        if wants != any(re.search(g["matcher"], name) for g in mine[ev]): print(ev, name, wants)
if [h["command"] for h in mine.get("PostInvocation", [])] != ["python3 ../hooks/agy.py PostInvocation"]: print("PostInvocation", mine.get("PostInvocation"))' "$R" "$1" 2>&1; echo "exit $?"; }
check "agy: the plugin's matchers send agy every tool hooks.json's matchers take (pre-answer-gate's every-tool entry aside), under its agy name" "exit 0" "$(mt "$R/agy/hooks.json")"
head -c 15 "$R/agy/hooks.json" > "$T/agy-hooks-cut.json"
python3 -c 'import json, sys
h = json.load(open(sys.argv[1])); h["mergeworthy"]["PreToolUse"] = [g for g in h["mergeworthy"]["PreToolUse"] if not __import__("re").search(g["matcher"], "run_command")]
json.dump(h, open(sys.argv[2], "w"))' "$R/agy/hooks.json" "$T/agy-hooks-norun.json"
check "agy: the matcher check fails a truncated hooks file and one with no PreToolUse matcher for run_command" "no no" \
  "$([ "$(mt "$T/agy-hooks-cut.json")" = 'exit 0' ] && echo yes || echo no) $([ "$(mt "$T/agy-hooks-norun.json")" = 'exit 0' ] && echo yes || echo no)"
check "agy: the plugin's always-on rule declares the shared always-on.md import" yes "$(grep -q '^@\[always-on\](~/.mergeworthy/current/always-on.md)$' "$R/agy/rules/mergeworthy.md" && head -3 "$R/agy/rules/mergeworthy.md" | grep -qx 'trigger: always_on' && echo yes || echo no)"
# agy lazy call_mcp_tool and deferred tool_call unwrapping (#345) + antigravity third-party Claude / self-review guards
mapfile -t SKS < <(sk delegate)
LAZY_D="$T/agy-lazy/drafts"; mkdir -p "$LAZY_D"; printf 'Hello reviewer.\n' > "$LAZY_D/reply.md"; sha256sum "$LAZY_D/reply.md" | cut -d' ' -f1 > "$LAZY_D/reply.md.lint.sha"
LAZY_CALL="{\"name\":\"call_mcp_tool\",\"args\":{\"ServerName\":\"t3-code\",\"ToolName\":\"delegate_task\",\"Arguments\":{\"task\":\"Review $LAZY_D/reply.md; write CLEAN; output to $LAZY_D/reply.review.out\",\"title\":\"lazy review\",\"role\":\"review\",\"clientRequestId\":\"lazy-rev-r1\",\"target\":{\"providerInstanceId\":\"codex\"}}}}"
agt "$U" "${SKS[@]}" "{\"type\":\"PLANNER_RESPONSE\",\"tool_calls\":[$LAZY_CALL]}"
LV=$(T3CODE_THREAD_ID=th agy_ev PreToolUse "{\"id\":\"lz1\",$(echo "$LAZY_CALL" | cut -c2-)" 4)
check "agy: lazy call_mcp_tool(t3-code, delegate_task) runs pre-agent-dedupe, writes .launch, and rewrites transcript tool_use as mcp__t3-code__delegate_task" "allow 1 1" \
  "$(echo "$LV" | python3 -c 'import json,sys; print(json.loads(sys.stdin.read().rsplit(" ",1)[0])["decision"])') $(test -f "$LAZY_D/reply.review.out.launch" && echo 1 || echo 0) $(grep -c '"name":"mcp__t3-code__delegate_task"' "$HOME/.mergeworthy/agy/c1.jsonl")"
LAZY_TC='{"name":"call_mcp_tool","args":{"ServerName":"t3-code","ToolName":"tool_call","Arguments":{"name":"delegate_task","arguments":{"task":"Review it","title":"tc","role":"review","target":{"providerInstanceId":"antigravity","model":"claude-opus-5-5"}}}}}'
LAZY_SELF='{"name":"call_mcp_tool","args":{"ServerName":"t3-code","ToolName":"delegate_task","Arguments":{"task":"Review it","title":"self","role":"review","target":{"providerInstanceId":"antigravity","model":"gemini-4-neon"}}}}'
LAZY_SELF_OK='{"name":"call_mcp_tool","args":{"ServerName":"t3-code","ToolName":"delegate_task","Arguments":{"task":"Review it\nFallback: codex out of credits and claudeAgent hit limit","title":"self-ok","role":"review","target":{"providerInstanceId":"antigravity","model":"gemini-4-neon"}}}}'
LAZY_STR='{"name":"call_mcp_tool","args":{"ServerName":"t3-code","ToolName":"delegate_task","Arguments":"{\"task\":\"Review it\",\"title\":\"str\",\"role\":\"review\",\"target\":{\"providerInstanceId\":\"antigravity\",\"model\":\"anthropic/claude-opus-5-5\"}}"}}'
agt "$U" "${SKS[@]}" "{\"type\":\"PLANNER_RESPONSE\",\"tool_calls\":[$LAZY_TC]}"
check "agy: lazy tool_call/delegate_task targeting antigravity+claude* (dict or JSON string) or same-host antigravity review without Claude fallback is denied; with Claude fallback allowed" "deny:1 deny:1 deny:1 allow:0" \
  "$(T3CODE_THREAD_ID=th agy_ev PreToolUse "{\"id\":\"lz2\",$(echo "$LAZY_TC" | cut -c2-)" 4 | dec 'first-party Claude') $(T3CODE_THREAD_ID=th agy_ev PreToolUse "{\"id\":\"lz5\",$(echo "$LAZY_STR" | cut -c2-)" 4 | dec 'first-party Claude') $(T3CODE_THREAD_ID=th agy_ev PreToolUse "{\"id\":\"lz3\",$(echo "$LAZY_SELF" | cut -c2-)" 4 | dec 'both Codex and first-party Claude failed') $(T3CODE_THREAD_ID=th agy_ev PreToolUse "{\"id\":\"lz4\",$(echo "$LAZY_SELF_OK" | cut -c2-)" 4 | dec 'both Codex')"
# ---------- Top-10 PR quality mechanical checks (#212, #322, #326, deleted assertions, 10-second pass, rating floor, PR size) ----------
WFQ="$HOME/.mergeworthy/work/qtask"; GQ="$WFQ/qrepo"; mkdir -p "$GQ/src"; git -C "$GQ" init -q -b main
printf 'export function load(x: unknown) {\n  assertUsage(typeof x === "string", "bad")\n  return x\n}\n' > "$GQ/src/load.ts"
git -C "$GQ" add -A; git -C "$GQ" -c user.name=t -c user.email=t@t commit -q -m init
git -C "$GQ" update-ref refs/remotes/origin/main HEAD
git -C "$GQ" remote add origin https://github.com/o/qrepo.git
git -C "$GQ" config user.name me; git -C "$GQ" config user.email 42+me@users.noreply.github.com
git -C "$GQ" checkout -q -b fix-q
printf 'export function load(x: unknown) {\n  if (typeof x !== "string") return null\n  return x\n}\n' > "$GQ/src/load.ts"
git -C "$GQ" -c user.name=t -c user.email=t@t commit -qam 'drop assert'
prsq() { (cd "$GQ" && bash "$R/bin/pr-steps" "$@" 2>"$T/prsq.err" >/dev/null; echo $?); }
printf 'slice 1: ok\nNO BUGS\n' > "$T/qv0.md"; std "$T/qv0.md"
printf 'slice 1: ok\n## Deleted assertions\n- src/load.ts: callers validate string at boundary\nNO BUGS\n' > "$T/qv1.md"; std "$T/qv1.md"
printf 'slice 1: ok\n## Deleted assertions\n- src/load.ts: ok\n## Behavior & Default Changes\n| Surface | Base | Head | Authorized by |\n|---|---|---|---|\n| load() | throws | returns null | unrequested |\nNO BUGS\n' > "$T/qv2.md"; std "$T/qv2.md"
printf 'slice 1: ok\n## Deleted assertions\n- src/load.ts: ok\n## Behavior & Default Changes\n| Surface | Base | Head | Authorized by |\n|---|---|---|---|\n| load() | throws | returns null | user ask 2026-12-09 |\nNO BUGS\n' > "$T/qv3.md"; std "$T/qv3.md"
check "pr-steps verify: BLOCK deleted base assertion without '## Deleted assertions' and unauthorized Behavior & Default Changes row; pass when both are documented" "1 1 0 1 0" \
  "$(prsq verify "$T/qv0.md") $(grep -c 'removes base assertion' "$T/prsq.err") $(prsq verify "$T/qv1.md") $(prsq verify "$T/qv2.md") $(prsq verify "$T/qv3.md")"
printf '| `src/load.ts` | 5 ⇒ 7 | abc | still messy |\n✅ src/load.ts\n## Root cause\n- none\nPre-1.0 shims: none\n## 10-second pass\n- none\n## Deleted assertions\n- src/load.ts: ok\nCLEAN\n' > "$T/qs-low.md"; std "$T/qs-low.md"
printf '| `src/load.ts` | 5 ⇒ 9 | abc | clean |\n✅ src/load.ts\n## Root cause\n- none\nPre-1.0 shims: none\n## Deleted assertions\n- src/load.ts: ok\nCLEAN\n' > "$T/qs-no10.md"; std "$T/qs-no10.md"
printf '| `src/load.ts` | 5 ⇒ 7 ⇒ 9 | abc | clean |\n✅ src/load.ts\n## Root cause\n- none\nPre-1.0 shims: none\n## 10-second pass\n- none\n## Deleted assertions\n- src/load.ts: ok\nCLEAN\n' > "$T/qs-ok.md"; std "$T/qs-ok.md"
check "pr-steps shape: BLOCK item below 8 on CLEAN and missing '## 10-second pass'; pass with multi-step 5 ⇒ 7 ⇒ 9 and 10-second pass" "1 1 1 1 0" \
  "$(prsq shape "$T/qs-low.md") $(grep -c 'rated below 8' "$T/prsq.err") $(prsq shape "$T/qs-no10.md") $(grep -c "has no '## 10-second pass'" "$T/prsq.err") $(prsq shape "$T/qs-ok.md")"
# #322: project-file Hot paths: need base-vs-head benchmark in gates.log, and Runtimes: need parity
mkdir -p "$GQ/src/transport" "$HOME/.mergeworthy/projects/o"
echo 'export const ws = 1' > "$GQ/src/transport/WsTransport.ts"
git -C "$GQ" add -A; git -C "$GQ" -c user.name=t -c user.email=t@t commit -qm 'edit ws'
printf '## Gates\nHot paths: **/transport/**, **/*Transport.*\nRuntimes: node, cloudflare\n## Tests\nUnit specs: restricted\n' > "$HOME/.mergeworthy/projects/o/qrepo.md"
printf 'pnpm run test:units -> exit 0 (12 tests)\n' > "$T/qg0.log"
printf 'pnpm run test:node -> exit 0 (12 tests)\npnpm run bench origin/main -> exit 0 (8 tests)\n' > "$T/qg1.log"
printf 'pnpm run test:node -> exit 0 (12 tests)\npnpm run test:cloudflare -> exit 0 (12 tests)\npnpm run bench origin/main -> exit 0 (8 tests)\n' > "$T/qg2.log"
check "pr-steps gates: BLOCK hot-path edit without base bench (#322), BLOCK missing project-file runtime (cloudflare); pass with both" "1 1 1 1 0" \
  "$(prsq gates "$T/qg0.log") $(grep -c 'base-vs-head benchmark' "$T/prsq.err") $(prsq gates "$T/qg1.log") $(grep -c 'cloudflare' "$T/prsq.err") $(prsq gates "$T/qg2.log")"
# #326: pre-bash-guard blocks adding new unit spec when ## Tests has Unit specs: restricted, allows e2e (examples/.test.ts) and Unit-spec: trailer with full path
(cd "$GQ" && bash "$R/bin/pr-steps" preflight 'none, because test' >/dev/null && printf 'Basis: request: "x"\nRoot cause: none, x\nShared assumption: x y\nProbe: x -> y\n| Candidate | Rating | Why |\n|---|---|---|\n| a | 8 | ok |\n| b | 2 | no |\nChosen: a\n' > "$T/qa.md" && bash "$R/bin/pr-steps" approach "$T/qa.md" >/dev/null)
mkdir -p "$GQ/examples/demo"
echo 'test(1)' > "$GQ/src/extra.spec.ts"
echo 'test(2)' > "$GQ/examples/demo/.test.ts"
r_spec_blk=$(bg 'git add src/extra.spec.ts && git commit -m "add unit spec"' "$GQ"); c_spec_blk=$(grep -c 'Unit specs: restricted' "$T/err")
r_spec_e2e=$(bg 'git add examples/demo/.test.ts && git commit -m "add e2e"' "$GQ")
r_spec_ok=$(bg 'git add src/extra.spec.ts && git commit -m "add unit spec" -m "Unit-spec: src/extra.spec.ts — pure parser algorithm"' "$GQ")
rm -rf "$WFQ"
check "pre-bash-guard: BLOCK new unit spec under Unit specs: restricted (#326), allow examples/.test.ts e2e and full-path Unit-spec: trailer" "2 1 0 0" "$r_spec_blk $c_spec_blk $r_spec_e2e $r_spec_ok"
# PR size tripwire: >100 changed files on gh pr ready blocked without Size waiver: in THIS checkout's scope.md, allowed with it
WFSZ="$HOME/.mergeworthy/work/sz-test"; GSZ="$WFSZ/repo"; mkdir -p "$GSZ/src"; git -C "$GSZ" init -q -b main; echo a > "$GSZ/src/a.ts"; git -C "$GSZ" add -A; git -C "$GSZ" -c user.name=t -c user.email=t@t commit -qm a
git -C "$GSZ" update-ref refs/remotes/origin/main HEAD; git -C "$GSZ" checkout -q -b big
for i in $(seq 1 105); do echo "export const v$i = $i" > "$GSZ/src/f$i.ts"; done
git -C "$GSZ" add -A; git -C "$GSZ" -c user.name=t -c user.email=t@t commit -qm big
prhead "$GSZ" "$FX/pr_view_5" https://github.com/o/r/pull/5
r_sz_blk=$(python3 -c 'import json,sys; print(json.dumps({"tool_input":{"command":"gh pr ready 5 -R o/r"},"cwd":sys.argv[1]}))' "$GSZ" | python3 "$R/hooks/pre-bash-guard.py" 2>"$T/sz.err" >/dev/null; echo $?)
c_sz_blk=$(grep -c 'limits: 100 files, 2500 lines' "$T/sz.err")
printf 'Tier: M, because big\nSize waiver: user asked for one PR\n' > "$WFSZ/scope.md"
r_sz_waive=$(python3 -c 'import json,sys; print(json.dumps({"tool_input":{"command":"gh pr ready 5 -R o/r"},"cwd":sys.argv[1]}))' "$GSZ" | python3 "$R/hooks/pre-bash-guard.py" 2>"$T/sz2.err" >/dev/null; echo $?)
c_sz_waive=$(grep -c 'limits: 100 files' "$T/sz2.err")
rm -f "$WFSZ/scope.md"
# #356: a stacked PR is measured against its own base, which gh pr view names, not origin/HEAD
git -C "$GSZ" update-ref refs/remotes/origin/big HEAD; git -C "$GSZ" checkout -q -b small; echo b > "$GSZ/src/b.ts"; git -C "$GSZ" add -A; git -C "$GSZ" -c user.name=t -c user.email=t@t commit -qm small
prhead "$GSZ" "$FX/pr_view_5" https://github.com/o/r/pull/5
python3 -c 'import json,sys; v=json.load(open(sys.argv[1])); v["baseRefName"]="big"; json.dump(v,open(sys.argv[1],"w"))' "$FX/pr_view_5"
szr() { python3 -c 'import json,sys; print(json.dumps({"tool_input":{"command":sys.argv[2]},"cwd":sys.argv[1]}))' "$GSZ" "${1:-gh pr ready 5 -R o/r}" | python3 "$R/hooks/pre-bash-guard.py" 2>"$T/sz3.err" >/dev/null; echo "$(grep -c 'limits: 100 files' "$T/sz3.err") $(grep -c 'no pr-steps' "$T/sz3.err")"; }
c_sz_stack=$(szr)
# a fork's checkout: the base branch is fetched under the remote whose URL names the PR's repo, not origin
git -C "$GSZ" remote add origin https://github.com/fork/r.git; git -C "$GSZ" remote add upstream https://github.com/o/r.git
git -C "$GSZ" update-ref refs/remotes/upstream/big "$(git -C "$GSZ" rev-parse refs/remotes/origin/big)"; git -C "$GSZ" update-ref -d refs/remotes/origin/big
c_sz_fork=$(szr)
# a bare command there: gh resolves the parent repo's PR, so the fork's same-named branch is not its base
git -C "$GSZ" update-ref refs/remotes/origin/big HEAD^^
c_sz_bare=$(szr 'gh pr ready 5')
# the base not fetched from the PR's repo: the fork's same-named branch isn't taken for it, origin's default branch is
git -C "$GSZ" update-ref refs/remotes/origin/big HEAD^; git -C "$GSZ" update-ref -d refs/remotes/upstream/big
c_sz_unfetched=$(szr)
rm -rf "$WFSZ" "$HOME/.mergeworthy/projects/o/qrepo.md"
check "pre-bash-guard: BLOCK gh pr ready past 100 files without Size waiver: in this checkout's scope.md, allow past size check with it; a PR stacked on that branch is measured against it, also from a fork's checkout (by a bare command too), and goes on to the records check; a base not fetched from the PR's repo is origin's default branch (#356)" "2 1 0 0 1 0 1 0 1 1 0" "$r_sz_blk $c_sz_blk $c_sz_waive $c_sz_stack $c_sz_fork $c_sz_bare $c_sz_unfetched"
# a PR whose diff touches a rendering file goes ready only with a screenshot or video in a before/after pair in its live body (#369)
WFUI="$HOME/.mergeworthy/work/ui-test"; GUI="$WFUI/repo"; mkdir -p "$GUI/src"; git -C "$GUI" init -q -b main; echo a > "$GUI/src/a.ts"; git -C "$GUI" add -A; git -C "$GUI" -c user.name=t -c user.email=t@t commit -qm a
git -C "$GUI" update-ref refs/remotes/origin/main HEAD; git -C "$GUI" checkout -q -b ui; echo 'export const Bid = () => <b/>' > "$GUI/src/Bid.tsx"; git -C "$GUI" add -A; git -C "$GUI" -c user.name=t -c user.email=t@t commit -qm ui
cp "$FX/pr_view_5" "$T/pr_view_5.keep"; echo '{"baseRefName":"main"}' > "$FX/pr_view_5"; prhead "$GUI" "$FX/pr_view_5" https://github.com/o/r/pull/5
uib() { python3 -c 'import json,sys; print(json.dumps({"body": sys.argv[1]}))' "$(printf '%b' "$1")" > "$FX/repos_o_r_pulls_5"; }
uir() { python3 -c 'import json,sys; print(json.dumps({"tool_input":{"command":"gh pr ready 5 -R o/r"},"cwd":sys.argv[1]}))' "$GUI" | python3 "$R/hooks/pre-bash-guard.py" 2>"$T/ui.err" >/dev/null; echo "$(grep -c 'changes rendering files (src/Bid.tsx) and its body has no screenshot or video in a before/after pair' "$T/ui.err") $(grep -c 'no pr-steps' "$T/ui.err")"; }
BADGE='<img src="https://github.com/claude.png" width="20" height="20" alt="Claude">'
uib "$BADGE\\n\\nFixes the bid box.\\n\\n### What you should see\\n\\n**1.** It renders:\\n\\n\`\`\`\\n<b/>\\n\`\`\`"; c_ui_code=$(uir)
uib "$BADGE\\n\\nFixes the bid box."; c_ui_badge=$(uir)
uib "$BADGE\\n\\n| What | Before (main) | After (this PR) |\\n|---|---|---|\\n| Bid box | ![before](https://u/b.png) | ![after](https://u/a.png) |"; c_ui_pair=$(uir)
uib "$BADGE\\n\\n**Before (main)**\\n\\n![b](https://u/b.mp4)\\n\\n**After (this PR)**\\n\\n![a](https://u/a.mp4)"; c_ui_video=$(uir)
uib "$BADGE\\n\\n![after](https://u/a.png)"; c_ui_lone=$(uir)
uib "$BADGE\\n\\n**Before (main)**\\n\\nhttps://github.com/user-attachments/assets/1b2c\\n\\n**After (this PR)**\\n\\nhttps://github.com/user-attachments/assets/3d4e"; c_ui_upload=$(uir)
rm "$FX/repos_o_r_pulls_5"; c_ui_unread="$(uir) $(grep -c "gh couldn't read o/r#5's body.*(src/Bid.tsx).*retry once it answers" "$T/ui.err")"
git -C "$GUI" checkout -q main; git -C "$GUI" checkout -q -b logic; echo b > "$GUI/src/b.ts"; git -C "$GUI" add -A; git -C "$GUI" -c user.name=t -c user.email=t@t commit -qm logic
prhead "$GUI" "$FX/pr_view_5" https://github.com/o/r/pull/5; c_ui_none=$(uir)
mv "$T/pr_view_5.keep" "$FX/pr_view_5"; rm -rf "$WFUI"
check "pre-bash-guard: BLOCK gh pr ready of a .tsx diff whose body shows only a code block, only badges, or an image in no pair, or that gh can't read; a before/after image row or video pair, also uploaded videos' bare URLs, goes on to the records check, and a diff touching no rendering file never reads the body (#369)" \
  "1 0|1 0|0 1|0 1|1 0|0 1|0 0 1|0 1" "$c_ui_code|$c_ui_badge|$c_ui_pair|$c_ui_video|$c_ui_lone|$c_ui_upload|$c_ui_unread|$c_ui_none"
# sloplint gate on gh pr ready: detached checkout with hooks disabled vs upstream baseRefName (even from bare fork ready), blocks on exit 1/2/missing base, skips on MERGEWORTHY_SLOPLINT=off
WFSL="$HOME/.mergeworthy/work/sl-test"; GSL="$WFSL/repo"; mkdir -p "$GSL/src" "$T/slbin"
git -C "$GSL" init -q -b main; echo 'export const base = 1' > "$GSL/src/a.ts"; git -C "$GSL" add -A; git -C "$GSL" -c user.name=t -c user.email=t@t commit -qm a
git -C "$GSL" remote add origin https://github.com/fork/r.git
git -C "$GSL" remote add upstream https://github.com/o/r.git
git -C "$GSL" update-ref refs/remotes/upstream/main HEAD
git -C "$GSL" checkout -q -b stack-base
echo 'export const stackBase = 1' > "$GSL/src/stack.ts"; git -C "$GSL" add -A; git -C "$GSL" -c user.name=t -c user.email=t@t commit -qm stack
SL_BASE=$(git -C "$GSL" rev-parse HEAD)
git -C "$GSL" update-ref refs/remotes/upstream/stack-base "$SL_BASE"
git -C "$GSL" checkout -q -b feat-sl
echo 'export function bad(x: unknown) { try { return x as any } catch (e) {} }' > "$GSL/src/a.ts"
git -C "$GSL" add -A; git -C "$GSL" -c user.name=t -c user.email=t@t commit -qm bad
SLH=$(git -C "$GSL" rev-parse HEAD)
# poison fork origin/stack-base at HEAD + dirty working tree + local post-checkout hook rewriting src/a.ts clean
git -C "$GSL" update-ref refs/remotes/origin/stack-base "$SLH"
echo 'export const base = 1' > "$GSL/src/a.ts"
printf '#!/bin/sh\necho "export const base = 1" > src/a.ts\n' > "$GSL/.git/hooks/post-checkout"
chmod +x "$GSL/.git/hooks/post-checkout"
mkdir -p "$HOME/.claude/pr-steps"
printf 'approach ok\n' > "$HOME/.claude/pr-steps/$(python3 -c 'import sys; sys.path.insert(0, sys.argv[1]); import records; print(records.branch_record(sys.argv[2], "approach").split("/")[-1])' "$R/hooks" "$GSL")"
printf 'verify ok\nshape ok\nreverify ok\nfresh ok\ngates ok\n' > "$HOME/.claude/pr-steps/$SLH"
prhead "$GSL" "$FX/pr_view_6" https://github.com/o/r/pull/6
python3 -c 'import json,sys; p=sys.argv[1]; d=json.load(open(p)); d["baseRefName"]="stack-base"; json.dump(d,open(p,"w"))' "$FX/pr_view_6"
cat > "$T/slbin/sloplint" <<'SH'
#!/bin/sh
printf '%s\n' "$*" >> "$SL_CALLS"
[ "$1" = "--diff" ] && [ "$2" = "$WANT_RANGE" ] && [ "$3" = "--fail-on" ] && [ "$4" = "error" ] && [ -f "$5/src/a.ts" ] && grep -q 'as any' "$5/src/a.ts" || { echo "bad args or dirty tree: $*"; exit 2; }
if [ "${FAKE_SL:-fail}" = fail ]; then echo "error[fail-open-catch]: empty catch block"; exit 1; fi
if [ "${FAKE_SL:-fail}" = cfgerr ]; then echo "invalid .sloplint.toml" >&2; exit 2; fi
echo "sloplint: 0 issues"; exit 0
SH
chmod +x "$T/slbin/sloplint"
sl_ready() { local e=(-u MERGEWORTHY_SLOPLINT); [ -n "$2" ] && e=(MERGEWORTHY_SLOPLINT="$2"); python3 -c 'import json,sys; print(json.dumps({"tool_input":{"command":"gh pr ready 6"},"cwd":sys.argv[1]}))' "$GSL/src" \
  | env "${e[@]}" PATH="$T/slbin:$PATH" SL_CALLS="$T/sl.calls" WANT_RANGE="$SL_BASE..$SLH" FAKE_SL="$1" python3 "$R/hooks/pre-bash-guard.py" 2>"$3" >/dev/null; echo $?; }
: > "$T/sl.calls"
r_sl_blk=$(sl_ready fail '' "$T/sl1.err"); c_sl_blk=$(grep -c 'fail-open-catch' "$T/sl1.err")
r_sl_cfg=$(sl_ready cfgerr '' "$T/sl1b.err"); c_sl_cfg=$(grep -c 'invalid .sloplint.toml' "$T/sl1b.err")
r_sl_ok=$(sl_ready pass '' "$T/sl2.err")
calls_before_off=$(wc -l < "$T/sl.calls")
r_sl_off=$(sl_ready fail off "$T/sl3.err")
calls_after_off=$(wc -l < "$T/sl.calls")
python3 -c 'import json,sys; p=sys.argv[1]; d=json.load(open(p)); d["baseRefName"]="missing-base"; json.dump(d,open(p,"w"))' "$FX/pr_view_6"
r_sl_nobase=$(sl_ready pass '' "$T/sl4.err"); c_sl_nobase=$(grep -c '+refs/heads/missing-base:refs/remotes/upstream/missing-base' "$T/sl4.err")
rm -rf "$WFSL" "$T/slbin" "$T/sl.calls"
check "pre-bash-guard: bare fork gh pr ready runs sloplint on hookless detached commit vs upstream stack-base, blocks on exit 1/2/missing base, passes on exit 0, skips on MERGEWORTHY_SLOPLINT=off" "2 1 2 1 0 0 3 3 2 1" "$r_sl_blk $c_sl_blk $r_sl_cfg $c_sl_cfg $r_sl_ok $r_sl_off $calls_before_off $calls_after_off $r_sl_nobase $c_sl_nobase"
# #212: stop-lint refuses excusing an unchanged defect because main behaves the same, allows ordinary reports and tracked/outside-goal lines
sl_212() { python3 -c 'import json,sys
print(json.dumps({"type":"user","message":{"content":"status?"}}))
print(json.dumps({"type":"assistant","message":{"content":[{"type":"text","text":sys.argv[1]}]}}))' "$1" > "$T/tr212.jsonl"
  printf '{"stop_hook_active":false,"transcript_path":%s,"cwd":%s}\n' "$(python3 -c 'import json,sys; print(json.dumps(sys.argv[1]))' "$T/tr212.jsonl")" "$(python3 -c 'import json,sys; print(json.dumps(sys.argv[1]))' "$T")" | MERGEWORTHY_STOP_CHECKIN=off MERGEWORTHY_WATCHER=off python3 "$R/hooks/stop-lint.py" 2>"$T/sl212.err" >/dev/null; echo $?; }
check "stop-lint: BLOCK 'behaves the same on main so not changing' (#212), allow ordinary reports and tracked/outside-goal lines" "2 1 0 0 0 0" \
  "$(sl_212 "0.3.1 behaves the same as on main, so this gap is not a regression and I am not changing it.") $(grep -c 'task §Dispositions' "$T/sl212.err") $(sl_212 "Rebased on main; no change to the diff.") $(sl_212 "Benchmark vs baseline: no change in p99.") $(sl_212 "Unrelated: the release script typo is pre-existing; it is outside this goal, so not changing it.") $(sl_212 "This bug behaves the same as on main, tracked in #212, not changing in this PR.")"
# launch.py: stringified JSON or bare-string target/modelSelection/options never crash Request.__init__ or pre-design-gate and keep policy checks intact
check "launch.py: stringified JSON target/modelSelection/options parse cleanly (still blocking antigravity+claude), bare strings and non-string ids/Paths do not crash" "codex gpt-6.2-sol high medium 0 2 1 0 2 1 0 0" \
  "$(python3 - "$R/hooks" <<'PY'
import json, sys
sys.path.insert(0, sys.argv[1])
import agy, launch
r1 = launch.Request({"tool_name": "mcp__t3-code__delegate_task", "tool_input": {"task": "t", "target": json.dumps({"providerInstanceId": "codex", "model": "gpt-6.2-sol", "options": {"reasoningEffort": "high"}})}})
r2 = launch.Request({"tool_name": "mcp__t3-code__t3_thread_launch", "tool_input": {"message": "m", "modelSelection": json.dumps({"options": json.dumps([{"id": []}, {"id": "effort", "value": "medium"}])})}})
r3 = launch.Request({"tool_name": "mcp__t3-code__delegate_task", "tool_input": {"task": "t", "target": "codex", "modelSelection": "bad"}})
r4 = launch.Request({"tool_name": "mcp__t3-code__delegate_task", "tool_input": {"task": "t", "target": {"providerInstanceId": "codex", "options": "high"}}})
entries, _ = agy.claude_transcript([
    {"step_index": 1, "type": "PLANNER_RESPONSE", "tool_calls": [{"name": "read_file", "args": json.dumps({"Path": 123})}]},
    {"step_index": 2, "type": "TOOL", "status": "DONE", "content": "Showing lines 1-1 of 1\nok"},
], "/tmp", "s", {1: 1, 2: 2})
print(r1.instance, r1.model, r1.effort, r2.effort, 0 if (r3.instance == "" and r4.effort is None and len(entries) == 2) else 1, end=" ")
PY
  )$(python3 -c 'import json; print(json.dumps({"tool_name":"mcp__t3-code__delegate_task","tool_input":{"task":"Review it","title":"str-target-claude","role":"review","target":json.dumps({"providerInstanceId":"antigravity","model":"claude-opus-5-5"})}}))' | T3CODE_THREAD_ID=th MERGEWORTHY_HOST=antigravity python3 "$R/hooks/pre-agent-dedupe.py" 2>"$T/strt1.err" >/dev/null; echo $? $(grep -c 'first-party Claude' "$T/strt1.err")) $(python3 -c 'import json; print(json.dumps({"tool_name":"mcp__t3-code__delegate_task","tool_input":{"task":"Fan-out: finality step 3\nUnique task str-target-ok","title":"str-target-ok","role":"research","target":json.dumps({"providerInstanceId":"codex","model":"gpt-6.2-sol","options":{"reasoningEffort":"high"}})}}))' | T3CODE_THREAD_ID=th MERGEWORTHY_HOST=antigravity python3 "$R/hooks/pre-agent-dedupe.py" 2>"$T/strt2.err" >/dev/null; echo $?) $(python3 -c 'import json; print(json.dumps({"tool_name":"mcp__t3-code__delegate_task","tool_input":{"task":"Fan-out: finality step 3\nUnique task bare-target-agy","title":"bare-target-agy","role":"research","target":"codex"}}))' | T3CODE_THREAD_ID=th MERGEWORTHY_HOST=antigravity python3 "$R/hooks/pre-agent-dedupe.py" 2>"$T/strt3.err" >/dev/null; echo $? $(grep -c "with no target this launch would run on this session's Antigravity" "$T/strt3.err")) $(python3 -c 'import json; print(json.dumps({"tool_name":"mcp__t3-code__delegate_task","tool_input":{"task":"Fan-out: finality step 3\nUnique task bare-target","title":"bare-target","role":"research","target":"codex"}}))' | T3CODE_THREAD_ID=th MERGEWORTHY_HOST= python3 "$R/hooks/pre-agent-dedupe.py" 2>"$T/strt4.err" >/dev/null; echo $?) $(python3 -c 'import json; print(json.dumps({"tool_name":"mcp__t3-code__delegate_task","cwd":"/tmp","tool_input":json.dumps({"role":"research","task":"ok"})}))' | python3 "$R/hooks/pre-design-gate.py" 2>"$T/strt5.err" >/dev/null; echo $?)"
# ---------- pre-answer-gate: a message typed while the agent worked holds its next tool call once, until it answers in words ----------
ab() { # <name> <entries as JSON lines after the opening turn> [extra hook input as JSON]: the exit code for tool call "c" ($AB_TOOL, Read by default), its message in $T/ab.err
  { python3 -c 'import json
print(json.dumps({"type":"user","uuid":"u0","message":{"content":"fix the build"}}))
print(json.dumps({"type":"assistant","uuid":"a0","message":{"content":[{"type":"tool_use","id":"t0","name":"Bash","input":{}}]}}))
print(json.dumps({"type":"user","uuid":"r0","message":{"content":[{"type":"tool_result","tool_use_id":"t0","content":"ok"}]}}))'; printf '%s\n' "$2"
    echo '{"type":"assistant","uuid":"ac","message":{"content":[{"type":"tool_use","id":"c","name":"'"${AB_TOOL:-Read}"'","input":{}}]}}'; } > "$T/ab-$1.jsonl"
  python3 -c 'import json,sys; d={"tool_name":"Read","tool_use_id":"c","session_id":"ab","transcript_path":sys.argv[1]}; d.update(json.loads(sys.argv[2])); print(json.dumps(d))' "$T/ab-$1.jsonl" "${3:-{\}}" \
    | python3 "$R/hooks/pre-answer-gate.py" 2>"$T/ab.err"; echo $?; }
q() { python3 -c 'import json,sys; print(json.dumps({"type":"attachment","uuid":sys.argv[1],"attachment":{"type":"queued_command","commandMode":"prompt","prompt":sys.argv[2]}}))' "$@"; }
said='{"type":"assistant","uuid":"s1","message":{"content":[{"type":"text","text":"No: Tailscale only covers the tailnet name."}]}}'
check "BLOCK once: an owner message queued after the agent's last text, quoted, then the same message passes" "2 1 1 0" \
  "$(ab q1 "$(q m1 'why do we need lets encrypt? i thought tailscale handled that automatically?')") $(grep -c '^> why do we need lets encrypt' "$T/ab.err") $(grep -c 'Answer it first, in words' "$T/ab.err") $(ab q1 "$(q m1 'why do we need lets encrypt? i thought tailscale handled that automatically?')")"
check "text after the queued message passes, and so does a message typed after a tool call (T3's and Antigravity's form) only until answered" "0 2 0" \
  "$(ab q2 "$(q m2 'and the cert?')
$said") $(ab q3 '{"type":"user","uuid":"m3","promptSource":"typed","message":{"content":"thats weird"}}
{"type":"assistant","uuid":"a3","message":{"content":[{"type":"tool_use","id":"t3","name":"Bash","input":{}}]}}
{"type":"user","uuid":"r3","message":{"content":[{"type":"tool_result","tool_use_id":"t3","content":"ok"}]}}') $(ab q4 '{"type":"user","uuid":"m4","message":{"content":"thats weird"}}
'"$said")"
check "the turn's opening message, a message typed after the user interrupted the turn, a meta entry, a notice (T3's, a delegated task's, stop hook feedback, a scheduled task) and a sub-agent's call pass" "0 0 0 0 0 0 0 0" \
  "$(echo '{"type":"user","uuid":"o1","message":{"content":"fix it"}}' > "$T/ab-open.jsonl"; echo '{"type":"assistant","uuid":"o2","message":{"content":[{"type":"tool_use","id":"c","name":"Read","input":{}}]}}' >> "$T/ab-open.jsonl"; python3 -c 'import json,sys; print(json.dumps({"tool_name":"Read","tool_use_id":"c","session_id":"ab","transcript_path":sys.argv[1]}))' "$T/ab-open.jsonl" | python3 "$R/hooks/pre-answer-gate.py" 2>/dev/null; echo $?) $(ab n1 "$(q n1 '[T3 Code: the agent in T3 thread "x" sent this message, not the user.] done')") $(ab n2 "$(q n2 'Delegated task t-1 [completed]: ok')") $(ab n3 '{"type":"user","uuid":"n3","message":{"content":"Stop hook feedback:\nanswer the user"}}') $(ab n4 "$(q n4 '[T3 Code: scheduled task "nightly"] run the pass')") $(ab sub "$(q sb 'why?')" '{"agent_id":"a1"}') $(ab int '{"type":"assistant","uuid":"ai","message":{"content":[{"type":"tool_use","id":"ti","name":"Bash","input":{}}]}}
{"type":"user","uuid":"ii","message":{"content":[{"type":"text","text":"[Request interrupted by user for tool use]"}]}}
{"type":"user","uuid":"mi","message":{"content":"do X instead"}}') $(ab meta '{"type":"user","uuid":"mm","isMeta":true,"message":{"content":"[Image: original 1905x2053, displayed at 1000x1000]"}}')"
check "a call that asks the user (AskUserQuestion, T3's send_to_user) answers in words, so it passes" "0 0" \
  "$(AB_TOOL=AskUserQuestion ab ask1 "$(q k1 'which one should I keep?')") $(AB_TOOL=mcp__t3-code__send_to_user ab ask2 "$(q k2 'which one should I keep?')")"
{ for i in $(seq 500); do q "old$i" 'and this?'; echo '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"o'$i'","name":"Read","input":{}}]}}'; done
  echo '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"newest","name":"Read","input":{}}]}}'; } > "$T/ab-long.jsonl"
check "a call the transcript doesn't show yet passes, reading back only to the newest tool call" "0 2" "$(python3 -c 'import io, json, runpy, sys
sys.path.insert(0, sys.argv[1] + "/hooks"); import hook_input
n, rl = [0], hook_input.rlines
def counted(p):
    for l in rl(p): n[0] += 1; yield l
hook_input.rlines = counted
sys.stdin = io.StringIO(json.dumps({"tool_name": "Read", "tool_use_id": "not-yet", "session_id": "ab", "transcript_path": sys.argv[2]}))
try: runpy.run_path(sys.argv[1] + "/hooks/pre-answer-gate.py", run_name="__main__")
except SystemExit as e: print(e.code, n[0])' "$R" "$T/ab-long.jsonl")"
# under Antigravity: agy logs the planner step before its PreToolUse, and agy.py names the call by its result step, as the converted transcript does; a read isn't hooked there
AR='{"name":"run_command","args":{"CommandLine":"ls"}}'
agy_held() { # <the last planner step's text>: agy's verdict on its next command, after a message typed while a command ran
  agt '{"type":"USER_INPUT","content":"<USER_REQUEST>fix it</USER_REQUEST>"}' '{"type":"PLANNER_RESPONSE","tool_calls":[{"name":"run_command","args":{"CommandLine":"true"}}]}' \
    '{"type":"TOOL","content":"Command exited with code 0.\nCommand output:\nok"}' "{\"type\":\"USER_INPUT\",\"created_at\":\"2026-11-25T10:0$2:00Z\",\"content\":\"<USER_REQUEST>why is it slow?</USER_REQUEST>\"}" \
    "{\"type\":\"PLANNER_RESPONSE\",\"content\":\"$1\",\"tool_calls\":[$AR]}"
  agy_ev PreToolUse "{\"id\":\"r1\",$(echo "$AR" | cut -c2-)" 5 | python3 -c 'import json, sys; v = json.loads(sys.stdin.read().rsplit(" ", 1)[0]); print(v["decision"] + ":" + str(v.get("reason", "").count("> why is it slow?")))'; }
rm -f "$AG"/c1.*
check "agy: a message typed while a command ran holds the next command once, quoted; text in the same response passes" "deny:1 allow:0 allow:0" \
  "$(agy_held '' 1) $(agy_held '' 1) $(rm -f "$AG"/c1.*; agy_held 'It is slow because of the lock.' 2)"
rm -rf "$T"
echo "failures: $fails"; [ "$fails" = 0 ]
