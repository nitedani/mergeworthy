#!/usr/bin/env bash
# Tests for the watcher's T3 delivery (gh-watch.py's wake_thread). Usage: tests/t3-wake.sh [repo root]
# Temp HOME; T3 is a scratch database and a stub `t3` that records each send in it, as T3 does. Every case has a watch dir and a database
# of its own. Prints "case: <got> (want <want>)"; exits 0 only when every case matches.
set -eu
R=$(readlink -f "${1:-$(dirname "$0")/..}")
T=$(mktemp -d -p /tmp); trap 'rm -rf "$T"' EXIT; export HOME="$T/home"; mkdir -p "$HOME/.t3/userdata"; export GH_WATCH_ME=me
unset T3CODE_HOME  # T3 Code's data directory, which a run under T3 inherits; the cases use $HOME/.t3
fails=0
check() { echo "$1: $3 (want $2)"; [ "$2" = "$3" ] || fails=$((fails+1)); }

cat > "$T/t3" <<'EOF'
#!/usr/bin/env python3
# stub t3: `t3 thread send <thread> -` adds the message and its run, r1, r2 ..., still starting, at the case's time ($NOW); <here>/refuse holds the error it fails with
import json, os, sqlite3, sys, time
refuse = os.path.join(os.path.dirname(os.path.realpath(__file__)), 'refuse')
if os.path.exists(refuse): sys.exit(open(refuse).read())
c = sqlite3.connect(os.path.expanduser('~/.t3/userdata/statev2.sqlite'))
n = c.execute("select count(*) from orchestration_v2_projection_messages where message_id like 'm%'").fetchone()[0] + 1
at = time.strftime('%Y-%m-%dT%H:%M:%S', time.gmtime(int(os.environ['NOW']))) + f'.{n:03}Z'  # sends in one second keep their order
c.execute('insert into orchestration_v2_projection_messages values (?, ?, ?, ?, ?)', (f'm{n}', sys.argv[3], 'user', at, json.dumps({'text': sys.stdin.read(), 'createdBy': 'agent'})))
c.execute('insert into orchestration_v2_projection_runs values (?, ?, ?, ?)', (f'r{n}', sys.argv[3], 'starting', json.dumps({'ordinal': 100 + n, 'userMessageId': f'm{n}'}))); c.commit()
EOF
chmod +x "$T/t3"

cat > "$T/cases.py" <<'EOF'
import contextlib, importlib.util, io, json, os, sqlite3, sys, tempfile, time
spec = importlib.util.spec_from_file_location('ghw', sys.argv[1]); m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
T = sys.argv[2]; T3, REFUSE, DB = f'{T}/t3', f'{T}/refuse', os.path.expanduser('~/.t3/userdata/statev2.sqlite')
m.HERE = tempfile.mkdtemp(dir=T); m.STATE, m.THREADS = os.path.join(m.HERE, 'gh-watch-state.json'), os.path.join(m.HERE, 'threads.txt')
NOW = 1800000000; os.environ['NOW'] = str(NOW); time.time = lambda: int(os.environ['NOW'])  # the stub reads it too
with contextlib.suppress(FileNotFoundError): os.remove(DB)
c = sqlite3.connect(DB, isolation_level=None)
for table, columns in {'runs': 'run_id, thread_id, status, payload_json', 'messages': 'message_id, thread_id, role, created_at, payload_json', 'threads': 'thread_id, archived_at, deleted_at, payload_json',
                       'subagents': 'subagent_id, thread_id, child_thread_id, status', 'provider_threads': 'thread_id, payload_json', 'turn_items': 'run_id, ordinal, type, status, payload_json'}.items():
    c.execute(f'create table orchestration_v2_projection_{table} ({columns})')
c.execute("insert into orchestration_v2_projection_threads values ('thr', null, null, '{}')")
out = io.StringIO()

def put(name, text): open(os.path.join(m.HERE, name), 'w').write(text)
def log(text): open(os.path.join(m.HERE, 'events.log'), 'a').write(text)
def run(rid, status, ordinal=1, **payload): c.execute('insert into orchestration_v2_projection_runs values (?, ?, ?, ?)', (rid, 'thr', status, json.dumps({'ordinal': ordinal, **payload})))
def became(rid, status, **payload): c.execute('update orchestration_v2_projection_runs set status = ?, payload_json = json_patch(payload_json, ?) where run_id = ?', (status, json.dumps(payload), rid))
def failed(rid, message):  # as T3 ends a run whose provider session didn't open
    became(rid, 'failed'); c.execute("insert into orchestration_v2_projection_turn_items values (?, 2, 'error', 'failed', ?)", (rid, json.dumps({'failure': {'class': 'provider_error', 'message': message}})))
def settle(how='settled'): c.execute("update orchestration_v2_projection_threads set payload_json = ?", (json.dumps({'settledOverride': how}),))
def later(seconds): os.environ['NOW'] = str(time.time() + seconds)
def wake():
    with contextlib.redirect_stdout(out): return m.wake_thread()
def sent(): return [json.loads(p)['text'].replace(m.HERE, '<wd>') for p, in c.execute("select payload_json from orchestration_v2_projection_messages where message_id like 'm%' order by created_at")]
def files(): return ' '.join(f"{f}={open(os.path.join(m.HERE, f)).read()!r}" for f in sorted(os.listdir(m.HERE)) if f.startswith('t3-') and f != 't3-thread')
def failing(): return sorted(json.load(open(os.path.join(m.HERE, 'gh-watch-failing.json')))) if os.path.exists(os.path.join(m.HERE, 'gh-watch-failing.json')) else []

put('events.log', ''); put('t3-wake.cursor', '0\n'); put('t3-thread', f'thr\n{T3}\n')
EOF
py() { rm -f "$T/refuse"; { cat "$T/cases.py"; cat; } | python3 - "$R/watcher/gh-watch.py" "$T"; }

got=$(py <<'EOF'
log('### e1\n'); print(wake(), files())
log('### e2\n'); print(wake(), files())
became('r1', 'running', startedAt='now'); log('### e3\n### ha'); print(wake(), files())
print(sent(), repr(out.getvalue()), failing())
EOF
)
check "a wake whose run hasn't started holds the events after it too; once it starts, the cursor moves past them and only later whole lines go" \
"False t3-wake.cursor='0\n' t3-wake.held='r1 7 0 0 thr\n'
False t3-wake.cursor='0\n' t3-wake.held='r1 14 0 0 thr\n'
False t3-wake.cursor='14\n' t3-wake.held='r2 21 0 0 thr\n'
['Watcher events in <wd>/events.log (mergeworthy:reply):\n### e1', 'Watcher events in <wd>/events.log (mergeworthy:reply):\n### e3'] '' []" "$got"

got=$(py <<'EOF'
c.execute("insert into orchestration_v2_projection_messages values ('q', 'thr', 'user', '2026-01-01', ?)", (json.dumps({'text': f'Watcher events in {m.HERE}/events.log (mergeworthy:reply):\n### e1'}),))
run('q1', 'queued', userMessageId='q'); log('### e1\n### e2\n'); print(wake(), files(), sent())
EOF
)
check "a wake still queued that no t3-wake.held names (a crash after the send) is held, not sent again" "False t3-wake.cursor='0\n' t3-wake.held='q1 14 0 0 thr\n' []" "$got"

for held in 'old 7 2 1799999000 thr' 'old 7 2 1799999000 other'; do
  got="$(HELD=$held py <<'EOF'
run('old', 'starting'); log('### e1\n### e2\n'); put('t3-wake.held', os.environ['HELD'] + '\n'); print(wake(), files(), len(sent()))
EOF
)"
  case $held in
    *other) want="False t3-wake.cursor='0\n' t3-wake.held='r1 14 0 0 thr\n' 1" ;;
    *) want="False t3-wake.cursor='0\n' t3-wake.held='old 14 2 1799999000 thr\n' 0" ;;
  esac
  check "t3-wake.held '$held': a hold keeps its count, and one for another thread is no hold" "$want" "$got"
done

got=$(py <<'EOF'
log('### e1\n'); wake(); became('r1', 'failed'); log('### e2\n')
c.execute('begin exclusive'); print(wake(), files(), repr(out.getvalue())); c.execute('commit')
print(wake(), len(sent()))
EOF
)
check "while T3's database is locked, a pass keeps the open wake as it is and owes its events; the next one that can read it sends them again" \
"False t3-wake.cursor='0\n' t3-wake.held='r1 7 0 0 thr\n' ''
False 2" "$got"

got=$(py <<'EOF'
def step(): print(wake(), files(), len(sent()))
log('### e1\n'); wake(); failed('r1', 'The agent did not accept\nthe model "x".'); later(16); step()
became('r2', 'cancelled'); later(16); step()
later(3600); open(REFUSE, 'w').write('T3 is restarting'); step(); os.remove(REFUSE)
run('stop', 'interrupted', 200); step(); became('stop', 'completed')
settle(); step(); settle(None); step()
became('r3', 'running', startedAt='now'); step()
EOF
)
check "a wake that ended without starting is recorded on the next pass with T3's reason, else its run's status; the count, its start and the reason stay through a refused send, a stop and a settle, until a run starts" \
"False t3-wake.cursor='0\n' t3-wake.held='r2 7 1 1800000016 thr 2027-01-15T08:00:16Z The agent did not accept the model \"x\".\n' 2
False t3-wake.cursor='0\n' t3-wake.held='- 7 2 1800000016 thr 2027-01-15T08:00:16Z run cancelled\n' 2
False t3-wake.cursor='0\n' t3-wake.held='- 7 2 1800000016 thr 2027-01-15T08:00:16Z run cancelled\n' 2
False t3-wake.cursor='0\n' t3-wake.held='- 7 2 1800000016 thr 2027-01-15T08:00:16Z run cancelled\n' 2
True t3-wake.cursor='0\n' t3-wake.held='- 7 2 1800000016 thr 2027-01-15T08:00:16Z run cancelled\n' 2
False t3-wake.cursor='0\n' t3-wake.held='r3 7 2 1800003632 thr 2027-01-15T08:00:16Z run cancelled\n' 3
True t3-wake.cursor='7\n' 3" "$got"

got=$(py <<'EOF'
log('### e1\n'); out = open(f'{m.HERE}/events.log', 'a')  # the daemon's stdout
wake(); failed('r1', 'no such model'); wake(); failed('r2', 'no such model'); wake()
later(3600); wake(); failed('r3', 'no such model'); wake(); later(7200); wake()
print(open(f'{m.HERE}/events.log').read(), end=''); print(len(sent()), set(sent()), failing())
EOF
)
check "each wake that ended without starting is a note in the log, with the count, its start and T3's reason; no resend carries it, and the watcher's failed calls don't count it" \
"### e1
note: t3 wake thr failed 1 times since 2027-01-15T08:00:00Z: no such model
note: t3 wake thr failed 2 times since 2027-01-15T08:00:00Z: no such model
note: t3 wake thr failed 3 times since 2027-01-15T08:00:00Z: no such model
4 {'Watcher events in <wd>/events.log (mergeworthy:reply):\\n### e1'} []" "$got"

got=$(py <<'EOF'
log('### e1\n'); run('before', 'completed', startedAt=m.iso(NOW - 60)); put('t3-wake.held', f'- 7 6 {NOW} thr {m.iso(NOW)} no such model\n')
later(60); print(wake(), files(), len(sent()))
run('person', 'running', 200, startedAt=m.iso(NOW + 61)); later(10); print(wake(), files(), sent())
EOF
)
check "a run of the thread that started since its wakes began to fail ends the wait and the count, and the waiting events go on that pass; one that started before doesn't" \
"False t3-wake.cursor='0\n' t3-wake.held='- 7 6 1800000000 thr 2027-01-15T08:00:00Z no such model\n' 0
False t3-wake.cursor='0\n' t3-wake.held='r1 7 0 0 thr\n' ['Watcher events in <wd>/events.log (mergeworthy:reply):\n### e1']" "$got"

got=$(py <<'EOF'
settle(); run('stop', 'interrupted'); log('### PR CHANGED o/r#5: open -> merged\n'); print(wake(), files(), len(sent()))
log('### o/r#5 comment 1 by bob\n'); print(wake(), files(), len(sent()))
EOF
)
check "a thread both settled and stopped gets nothing: the watcher may retire (True) while no person's line waits, and not (False) once one does" \
"True t3-wake.cursor='0\n' 0
False t3-wake.cursor='0\n' 0" "$got"

got=$(py <<'EOF'
log(f'### MAINTAINER REVIEW o/r#5: abcdef1 by carol  at {m.iso(NOW - 2400)}\n'); end = os.path.getsize(os.path.join(m.HERE, 'events.log')); put('t3-wake.cursor', f'{end}\n')
run('old', 'failed'); put('t3-wake.held', f'old {end} 1 {NOW} thr\n')
later(3599); print(wake(), files(), len(sent()), failing())
later(1); print(wake(), files(), sent(), failing()); print(out.getvalue(), end='')
EOF
)
check "an unsorted review waits while the last wake's back-off runs, then goes alone, under its own line" \
"False t3-wake.cursor='71\n' t3-wake.held='- 71 2 1800000000 thr 2027-01-15T08:59:59Z run failed\n' 0 []
False t3-wake.cursor='71\n' t3-wake.held='r1 71 2 1800003600 thr 2027-01-15T08:59:59Z run failed\n' t3-wake.resent='1800003600 1\n' ['Watcher events in <wd>/events.log (mergeworthy:reply):\nUnsorted after 30 minutes (mergeworthy:rules step 6):\n### MAINTAINER REVIEW o/r#5: abcdef1 by carol  at 2027-01-15T07:20:00Z'] []
note: t3 wake thr failed 2 times since 2027-01-15T08:59:59Z: run failed" "$got"

got=$(py <<'EOF'
put('t3', f'#!/bin/sh\ncp {m.HERE}/events.log {m.HERE}/at-send; exec {T3} "$@"\n'); os.chmod(f'{m.HERE}/t3', 0o755); put('t3-thread', f'thr\n{m.HERE}/t3\n')
run('old', 'failed'); log('### e1\n'); put('t3-wake.held', 'old 7 0 0 thr\n')
with open(f'{m.HERE}/events.log', 'a') as out: wake()  # as the daemon's stdout
print(open(f'{m.HERE}/at-send').read(), end='')
EOF
)
check "a wake whose run ended without starting is reported before it is sent again, so the run that reads events.log sees why" \
"### e1
note: t3 wake thr failed 1 times since 2027-01-15T08:00:00Z: run failed" "$got"

got=$(py <<'EOF'
settle(); run('old', 'failed'); log('### closed\n'); put('t3-wake.held', f'old 11 1 {NOW} thr\n'); print(wake(), files(), len(sent()))
log('### o/r#5 comment 1 by bob\n'); print(wake(), files(), len(sent()))
EOF
)
check "during a back-off, a settled thread still lets the watcher retire (True) while no person's line waits; with one it waits (False); the failure stays recorded" \
"True t3-wake.cursor='0\n' t3-wake.held='- 11 2 1800000000 thr 2027-01-15T08:00:00Z run failed\n' 0
False t3-wake.cursor='0\n' t3-wake.held='- 11 2 1800000000 thr 2027-01-15T08:00:00Z run failed\n' 0" "$got"

got=$(py <<'EOF'
bound = lambda: os.path.exists(os.path.join(m.HERE, 't3-thread'))
put('t3-thread', 'thr\n/nowhere/t3\n'); log('### e1\n')
m._ticks[0] += 1; print(wake(), wake(), bound(), files(), failing())
m._ticks[0] += 1; print(wake(), bound(), files(), failing()); print(out.getvalue(), end='')
EOF
)
check "a t3 missing for one pass, however many wakes the pass tries, is a failed send; on the next pass the thread is unbound and its cursor stays" \
"False False True t3-wake.cursor='0\n' ['t3 thread send thr']
True False t3-wake.cursor='0\n' ['t3 thread send thr']
note: t3 thread send thr failed: [Errno 2] No such file or directory: '/nowhere/t3'
note: t3 thread send thr failed: [Errno 2] No such file or directory: '/nowhere/t3'
WATCH ERROR t3 thread send thr: [Errno 2] No such file or directory: '/nowhere/t3'; the watcher no longer sends to T3, events.log keeps every event" "$got"

got=$(py <<'EOF'
log('### e1\n'); open(REFUSE, 'w').write('first line\n' + 'x' * 300); print(wake(), files(), failing())
os.remove(REFUSE); print(wake(), files(), failing())
became('r1', 'running', startedAt='now'); log('### e2\n'); open(REFUSE, 'w').write('Thread thr was not found.'); print(wake(), files())
print(out.getvalue().replace('x' * 200, '<200 x>'), end='')
EOF
)
check "a refused send names the last line of its error, cut to 200 characters, and one that goes clears it; a thread T3 no longer finds goes to t3-gone, its cursor with it" \
"False t3-wake.cursor='0\n' ['t3 thread send thr']
False t3-wake.cursor='0\n' t3-wake.held='r1 7 0 0 thr\n' []
True t3-gone='thr\n'
note: t3 thread send thr failed: <200 x>
WATCH ERROR t3 thread send thr: Thread thr was not found.; the watcher no longer sends to T3, events.log keeps every event" "$got"

got=$(py <<'EOF'
put('threads.txt', 'o/r 5\n'); m.stop_watcher = lambda: None
m.save_state({'prs': {'o/r#5': {'state': 'closed'}}, 'author': {}, 'ci': {}, 'is_pr': {}, 'since_by': {}, 'seen': {}, 'since': '2026-01-01T00:00:00Z'})
def retire():
    with contextlib.redirect_stdout(out): m.retire_if_done()
    return 'retired' if os.path.exists(os.path.join(m.HERE, 'retired')) else 'kept'
log('### o/r#5 closed\n'); print(retire(), retire(), len(sent())); became('r1', 'running', startedAt='now'); print(retire(), len(sent()))
EOF
)
check "retire_if_done keeps the watcher until the run of its last wake starts" "kept kept 1
retired 1" "$got"

# each row: the answers T3's database gives, the only ones the decision may ask for, then the lines, the reviews due again and whether a back-off runs
got=$(PYTHONPATH="$R/hooks" python3 - <<'EOF'
import types, t3_wake
machine, person, late = ['### PR CHANGED o/r#5: open -> merged'], ['### PR CHANGED o/r#5: open -> merged', '### o/r#5 comment 1 by bob'], ['### MAINTAINER REVIEW o/r#5: abc by carol']
no = dict(queued=None, settled=False, stopped=False)
for answers, *rest in [({}, [], [], True),
                       ({'queued': 'r1'}, person, late, True),
                       ({'queued': None, 'settled': True}, machine, [], True), ({'settled': True}, [], late, False),
                       ({'queued': None, 'stopped': False}, person, [], False), ({'queued': None, 'stopped': True}, person, [], False), ({'queued': None}, person, [], True),
                       ({'queued': None, 'settled': False}, machine, [], True), ({**no, 'stopped': True}, machine, late, False), (no, machine, late, False)]:
    print(t3_wake.decide(types.SimpleNamespace(**answers), *rest), end=' ')
EOF
)
check "decide: nothing to send; a queued wake before all else; a settled thread parks what no person caused, back-off or not; a person's line passes settled but not stopped or a back-off; what is left goes" \
"idle queued park park send wait wait wait wait send " "$got"

echo "failures: $fails"; [ "$fails" = 0 ]
