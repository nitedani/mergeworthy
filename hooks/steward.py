#!/usr/bin/env python3
"""The steward, declared in ~/.mergeworthy/steward as `<watch dir> <T3 thread id>`: the session that sorts follow-ups and owns
the mergeworthy repo. Without the file each main session sorts its own follow-ups, and the mergeworthy repo stays the
steward's, found by its folder, ~/.mergeworthy/work/steward."""
import contextlib, datetime, os, re, shutil, sqlite3, time
from t3_tasks import _db

def read():
    """(watch dir, T3 thread id), or None."""
    try: wd, tid = open(os.path.expanduser('~/.mergeworthy/steward')).read().split()[:2]
    except (OSError, ValueError): return None
    return os.path.expanduser(wd).rstrip('/'), tid

def folder():
    """The steward's folder: the first word of ~/.mergeworthy/steward, else ~/.mergeworthy/work/steward (mergeworthy:steward)."""
    return (read() or (os.path.expanduser('~/.mergeworthy/work/steward'),))[0]

def in_folder(path):
    """True for the steward's folder or a dir in it (<S>, <S>/live): disk-sweep's w-done keeps it, and its watchers don't stop when T3
    deletes the steward's thread, since T3 can settle and then delete that thread while the steward's PRs are open."""
    own, p = os.path.realpath(folder()), os.path.realpath(path)
    return p == own or p.startswith(own + os.sep)

def live():
    """The live dir, <folder>/live: the watcher a pass leaves on what it posted (mergeworthy:steward), which answers like any work folder's."""
    return os.path.join(folder(), 'live')

def quiet(d):
    """True for the steward's folder and the watch dirs inside it but live(): their watcher reacts to nothing, owes no reply and wakes
    its thread only for a new mergeworthy issue (gh-watch.py's WAKES); the rest of their events.log waits for the next pass."""
    s, d = os.path.realpath(folder()), os.path.realpath(d)
    return (d == s or d.startswith(s + '/')) and d != os.path.realpath(live())

def home(wf):
    """The watch dir a thread posted from work folder wf joins: live() for the steward's folder (its PR worktrees), else wf."""
    return live() if wf and os.path.realpath(wf) == os.path.realpath(folder()) else wf

def passed_by(wd):
    """The session whose watcher round in wd passed in the last day (gh-watch-start --round writes <wd>/passed), or None."""
    try:
        p = os.path.join(wd, 'passed')
        return open(p).read().split()[0] if time.time() - os.path.getmtime(p) < 86400 else None
    except (OSError, IndexError):
        return None

def sorted_verdicts(path):
    """{key: verdict} of a followups-sorted.txt's `<key> MISS|TASTE|DIRECTION|WORKED <link or reason>` lines (mergeworthy:rules step 6);
    a commit's URL is keyed by its sha."""
    try: text = open(path, errors='replace').read()
    except OSError: return {}
    return {re.sub(r'^https?://\S+/commit/(?=[0-9a-f]{7,40}$)', '', k): v
            for k, v in re.findall(r'^(\S+)\s+(MISS|TASTE|DIRECTION|WORKED)\s+\S', text, re.M)}

def sorted_as(ref, verdicts):
    """The verdict of a FOLLOW-UP or review ref: its exact key, or a sha prefix of 7+ characters either way; else None."""
    sha = lambda x: re.fullmatch(r'[0-9a-f]{7,40}', x)
    return next((v for k, v in verdicts.items() if k == ref or sha(k) and sha(ref) and (k.startswith(ref) or ref.startswith(k))), None)

def unsorted(wd, older=0):
    """(line, key, epoch) of each MAINTAINER REVIEW in wd's events.log more than older seconds old with no verdict in its
    followups-sorted.txt (mergeworthy:rules step 6)."""
    try: log = open(os.path.join(wd, 'events.log'), errors='replace').read()
    except OSError: return []
    done = sorted_verdicts(os.path.join(wd, 'followups-sorted.txt'))
    events = ((m[0], m[1], datetime.datetime.fromisoformat(m[2].replace('Z', '+00:00')).timestamp())
              for m in re.finditer(r'^### MAINTAINER REVIEW [^:\n]+: (\S+) by .*  at (\S+Z)$', log, re.M))
    return [e for e in dict.fromkeys(events) if time.time() - e[2] > older and not sorted_as(e[1], done)]

# The statuses T3 Code counts as active: a run's (its orchestration_v2_projection_runs_recovery_idx) and a delegated task's (its binary's widest set)
ACTIVE_RUNS = ('queued', 'preparing', 'starting', 'running', 'waiting')
ACTIVE_TASKS = ('pending', 'starting', 'running', 'waiting')

def _ask(session_id, ask, default):
    """ask(connection, the T3 thread a Claude session runs in), or default without that thread or on an error."""
    def run(c):
        r = c.execute("select thread_id from orchestration_v2_projection_provider_threads where json_extract(payload_json, '$.nativeThreadRef.nativeId') = ?",
                      (session_id,)).fetchone()
        return ask(c, r[0]) if r else default
    return _db(run, default)

def queued(tid, text):
    """The run on T3 thread tid still queued for a message starting with text, or None."""
    r = _db(lambda c: c.execute(
        "select r.run_id from orchestration_v2_projection_runs r join orchestration_v2_projection_messages m on m.message_id = json_extract(r.payload_json, '$.userMessageId') "
        "where r.thread_id = ? and r.status = 'queued' and substr(json_extract(m.payload_json, '$.text'), 1, ?) = ?", (tid, len(text), text)).fetchone(), None)
    return r and r[0]

def received(tid, text, since):
    """True when T3 thread tid holds a message with exactly this text, created at or after since (UTC, ISO)."""
    return bool(_db(lambda c: c.execute("select 1 from orchestration_v2_projection_messages where thread_id = ? and created_at >= ? "
                                        "and json_extract(payload_json, '$.text') = ? limit 1", (tid, since, text)).fetchone(), None))

def sent(tid, text, since):
    """The run, whatever its status, on T3 thread tid of the last message received(tid, text, since) finds, or None."""
    r = _db(lambda c: c.execute(
        "select r.run_id from orchestration_v2_projection_runs r join orchestration_v2_projection_messages m on m.message_id = json_extract(r.payload_json, '$.userMessageId') "
        "where r.thread_id = ? and m.created_at >= ? and json_extract(m.payload_json, '$.text') = ? order by m.created_at desc limit 1", (tid, since, text)).fetchone(), None)
    return r and r[0]

# A message that opens by asking to stop or pause the work itself ("can you stop work please", "Stooooppoopp", "állj", "stop the work
# now", "pause until I say continue") or ends with it ("…, then pause"); not "don't stop", "stop-lint …", "stop the dev server" or
# "stop /tmp/server", and not a stop said mid-sentence
STOP = re.compile(r"^\W*(?:(?:please|pls|ok(?:ay)?|hey|(?:can|could|would) you)[\s,]+)*(?:st+o+p+[op]*|pause|áll(?:j|jál|jatok|jon)(?:\s+(?:meg|le))?)"
                  r"(?:\s+(?:the work|work(?:ing)?|(?:right |for )?now|it|that|this|everything|all|here|immediately|what you['’]?re doing|doing (?:that|this|it)))*"
                  r"(?:\s+(?:please|pls|until|and (?:wait|hold))\b|\s+for (?:a (?:bit|moment|while|minute|second)|\d+ (?:minutes?|hours?))\b|\s*(?:[.!?,;:…。！？]+(?=\s|$)|[^\w/\\.:-]*$))"
                  r"|\bthen\s+(?:stop|pause)\W*$", re.I)

def asks_stop(text):
    return bool(STOP.search(text or ''))

def stopped(tid):
    """True while the user has T3 thread tid stopped: its latest run is one someone stopped (status interrupted: the stop button or
    t3_thread_interrupt; a T3 restart leaves none), or the latest message a person wrote in it asks to stop. A wake would restart work
    the user stopped; their next message ends it."""
    def ask(c):
        r = c.execute("select status from orchestration_v2_projection_runs where thread_id = ? "
                      "order by json_extract(payload_json, '$.ordinal') desc limit 1", (tid,)).fetchone()
        m = c.execute("select json_extract(payload_json, '$.text') from orchestration_v2_projection_messages where thread_id = ? and role = 'user' "
                      "and coalesce(json_extract(payload_json, '$.createdBy'), 'user') = 'user' order by created_at desc limit 1", (tid,)).fetchone()
        return bool(r) and r[0] == 'interrupted' or bool(m) and asks_stop(m[0])
    return _db(ask, False)

def settled(tid):
    """True while T3 thread tid is settled, by the user or by T3 after a week idle, or archived (thread_state): any message it receives
    brings it back."""
    return thread_state(tid) == 'settled'

def thread_of(wd):
    """The T3 thread a watch dir is bound to: its t3-thread, else the t3-gone T3 once reported not found; '' without either."""
    return first(os.path.join(wd, 't3-thread')) or first(os.path.join(wd, 't3-gone'))

def thread_state(tid):
    """What T3's database says of thread tid, the one reader of it for the watcher's tick and disk-sweep's w-done: 'deleted' once its
    row holds a deleted_at or T3 has no row for it, 'settled' while it is settled as T3 counts it (settledOverride 'settled' or a
    settledAt, ThreadPullRequestService) or archived (archived_at), else 'live'; None without a thread or when the database can't be read."""
    if not tid:
        return None
    row = _db(lambda c: [c.execute("select deleted_at, archived_at, json_extract(payload_json, '$.settledOverride'), json_extract(payload_json, '$.settledAt')"
                                   " from orchestration_v2_projection_threads where thread_id = ?", (tid,)).fetchone()], None)
    if row is None:
        return None
    if row[0] is None or row[0][0] is not None:
        return 'deleted'
    _, archived, override, settled_at = row[0]
    return 'settled' if archived is not None or override == 'settled' or settled_at is not None else 'live'

def started(run_id):
    """True once T3 started the run, False while it can still start, None when it ended without starting, is gone or can't be read."""
    def ask(c):
        r = c.execute("select status, json_extract(payload_json, '$.startedAt') from orchestration_v2_projection_runs where run_id = ?", (run_id,)).fetchone()
        return None if not r else True if r[1] else False if r[0] in ACTIVE_RUNS else None
    return _db(ask, None)

START_WITHIN = 120  # seconds within which T3 starts a run it can start (mergeworthy:delegate step 5)
HOLD = 1800  # seconds an unstarted Codex run holds Codex: the next review then goes there as a probe

def unstarted(run_id):
    """True while T3 holds the run and never started it, whether it can still start or ended first."""
    return bool(_db(lambda c: c.execute("select 1 from orchestration_v2_projection_runs where run_id = ? and json_extract(payload_json, '$.startedAt') is null",
                                        (run_id,)).fetchone(), None))

def codex_held():
    """When (UTC, ISO) this machine's T3 was asked for its latest Codex run older than START_WITHIN, if it started neither that run nor any
    Codex run since and that was under HOLD ago; else None. Only a thread's first run counts: a later one may wait for the run before it;
    and none that ended within START_WITHIN of its request, as one cancelled at once does: T3 had no time to start it."""
    iso = lambda t: time.strftime('%Y-%m-%dT%H:%M:%S', time.gmtime(t))
    now = time.time()
    r = _db(lambda c: c.execute(
        "with codex as (select requested_at, completed_at, ordinal, json_extract(payload_json, '$.startedAt') started_at from orchestration_v2_projection_runs where provider_instance_id in "
        "(select provider_instance_id from orchestration_v2_projection_provider_threads where driver = 'codex')), "
        "latest as (select * from codex where ordinal = 1 and requested_at < ? "
        "and (completed_at is null or strftime('%s', completed_at) - strftime('%s', requested_at) >= ?) order by requested_at desc limit 1) "
        "select requested_at from latest where requested_at > ? and started_at is null and not exists (select 1 from codex where codex.started_at > latest.requested_at)",
        (iso(now - START_WITHIN), START_WITHIN, iso(now - HOLD))).fetchone(), None)
    return r and r[0]

def _in(values):
    return f"({','.join('?' * len(values))})"

def _chain(c, tid):
    out = []
    try:
        while tid and tid not in out and len(out) < 8:
            out.append(tid)
            r = c.execute('select thread_id from orchestration_v2_projection_subagents where child_thread_id = ?', (tid,)).fetchone()
            tid = r and r[0]
    except sqlite3.Error:
        pass
    return out

def native(tid):
    """The provider's id of the session T3 thread tid runs in (a Claude session's, a Codex rollout's), one for all its runs; None before
    its first run starts or without T3's database."""
    return _db(lambda c: (c.execute("select json_extract(payload_json, '$.nativeThreadRef.nativeId') from orchestration_v2_projection_provider_threads "
                                    "where thread_id = ?", (tid,)).fetchone() or (None,))[0], None)

def threads(session_id):
    """The T3 thread a Claude session runs in, then the threads that delegated it, read from T3 Code's state."""
    return _ask(session_id, _chain, [])

def bind_watcher(wd):
    """Under T3 Code <wd>/t3-thread names the main session's thread (the last of the threads that delegated the session in
    <wd>/session), then t3's full path, for gh-watch.py's wake_thread. t3-wake.cursor starts at events.log's end when there is none
    or the thread replaces another, else it stays, so what came while t3 was missing still goes. Without t3, t3-thread goes; without
    a thread, or for the one wake_thread found deleted (<wd>/t3-gone), the cursor too."""
    s = first(os.path.join(wd, 'session'))
    tid, t3 = s and (threads(s) or [''])[-1], shutil.which('t3')  # its full path: cron revives the daemon with a PATH that may not hold it
    cursor, bound = os.path.join(wd, 't3-wake.cursor'), first(os.path.join(wd, 't3-thread'))
    drop = not tid or tid == first(os.path.join(wd, 't3-gone'))
    if drop or not t3:
        for f in ['t3-thread', 't3-wake.cursor'][:1 + drop]:
            with contextlib.suppress(FileNotFoundError): os.remove(os.path.join(wd, f))
        return
    if bound and bound != tid or not os.path.exists(cursor):
        with open(cursor, 'w') as f: f.write(f"{os.path.getsize(os.path.join(wd, 'events.log'))}\n")
    with open(os.path.join(wd, 't3-thread'), 'w') as f: f.write(f"{tid}\n{t3}\n")

def follow_live(wd):
    """When wd is live() and bind_watcher bound it to a thread, the steward's folder, whose watcher wakes only for a new issue, wakes
    that thread too: every pass starts its live dir, often in a new thread. Its cursor stays, so an issue not yet sent goes to the new
    thread, and a wake still held for another thread is dropped. Its session file stays: who the steward is doesn't change here."""
    s, bound = folder(), ''
    if os.path.realpath(wd) == os.path.realpath(live()):
        with contextlib.suppress(OSError): bound = open(os.path.join(wd, 't3-thread')).read()
    if not bound.strip() or not os.path.exists(os.path.join(s, 'events.log')):
        return
    if first(os.path.join(s, 't3-thread')) != bound.split()[0]:
        with contextlib.suppress(FileNotFoundError): os.remove(os.path.join(s, 't3-wake.held'))
    cursor = os.path.join(s, 't3-wake.cursor')
    if not os.path.exists(cursor):
        with open(cursor, 'w') as f: f.write(f"{os.path.getsize(os.path.join(s, 'events.log'))}\n")
    with open(os.path.join(s, 't3-thread.tmp'), 'w') as f: f.write(bound)
    os.replace(os.path.join(s, 't3-thread.tmp'), os.path.join(s, 't3-thread'))

def _pending(c, tid):
    return bool(c.execute(f"select 1 from orchestration_v2_projection_subagents where ? in (thread_id, child_thread_id) and status in {_in(ACTIVE_TASKS)}",
                          (tid, *ACTIVE_TASKS)).fetchone()
                or c.execute("select 1 from orchestration_v2_projection_provider_threads where thread_id = ? and case when json_valid(payload_json) "
                             "then json_array_length(payload_json, '$.pendingBackgroundTasks') > 0 else 0 end", (tid,)).fetchone())

def _busy(c, tid):
    return bool(c.execute(f"select 1 from orchestration_v2_projection_runs where thread_id = ? and status in {_in(ACTIVE_RUNS)}", (tid, *ACTIVE_RUNS)).fetchone()) or _pending(c, tid)

def busy(session_id):
    """True when the Claude session's T3 thread has an active run, a task it delegated still active, a background command still
    running (T3's waiting_for_children), or, as a delegated task, is still active itself: T3 will act on it again."""
    return _ask(session_id, _busy, False)

def pending(session_id):
    """What busy() counts but the thread's runs: a Stop hook runs inside the session's own run, so busy() is true at every stop."""
    return _ask(session_id, _pending, False)

def active(tid):
    """True while T3 thread tid has what busy() counts as active; without T3's database, False: nothing can be waited for."""
    return _db(lambda c: _busy(c, tid), False)

def delegators(tid):
    """T3 thread tid, then the threads that delegated it, read from T3 Code's state."""
    return _db(lambda c: _chain(c, tid), [tid]) if tid else []

def tasks(session_id):
    """The ids of the delegated tasks T3 ran in the Claude or Codex session's thread: its launch, each message sent to it, each continuation."""
    return _ask(session_id, lambda c, tid: [r[0] for r in c.execute("select subagent_id from orchestration_v2_projection_subagents where child_thread_id = ?", (tid,))], [])

def first(path):
    try: return open(path).read().split()[0]
    except (OSError, IndexError): return ''

def is_steward(session_id, cwd):
    """True for the steward's session and the agents it delegated: a cwd in its folder, the session gh-watch-start recorded
    there, or, with a declared steward, its T3 thread."""
    s = read()
    return bool(cwd) and in_folder(cwd) or bool(session_id) and (
        first(os.path.join(folder(), 'session')) == session_id or bool(s) and s[1] in threads(session_id))

def recipient(dirs):
    """Where a follow-up goes: the steward's watch dir while its watcher runs (someone reads it), else dirs."""
    s = read()
    try: os.kill(int(first(os.path.join(s[0], 'gh-watch.pid'))), 0)
    except (TypeError, ValueError, OSError): return dirs
    return [s[0]]
