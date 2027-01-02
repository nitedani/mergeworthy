#!/usr/bin/env python3
"""How a watch dir's events reach the T3 thread it is bound to (steward.bind_watcher): deliver() is one pass, which gh-watch.py's
wake_thread runs and reports. What depends on T3's database and command line is in View and send(); decide() orders the reasons not to send."""
import collections, contextlib, functools, os, re, subprocess, time
import steward
from gh_common import iso
from t3_tasks import _answer, _db, _state

EVENT = re.compile(r'###|WATCH ERROR')  # the lines gh-watch-start's Monitor delivers
WAKES = re.compile(rf'### NEW ISSUE {steward.STEWARD_REPO}#')  # the one event a steward's dir delivers (rules step 2: a session's report of a mergeworthy fault)
# the events a person caused by addressing the agent: a comment to answer (its line starts with the thread), and the kinds named here
PERSON = re.compile(r'### (?:\S+[#!]\d+ |ACK |AGENT COMMAND |UNROUTED /agent |NEW (?:ISSUE|PR) |THUMBS (?:UP|DOWN) |MAINTAINER COMMITS )')
SEND_TIMEOUT = 60  # seconds a `t3 thread send` gets before it is stopped and T3's record decides whether it arrived


class View:
    """What T3's database says of the thread now, over one connection: a question is asked when it is read, queued,
    which a pass reads again, only the first time. One it can't answer gives the default beside it."""
    def __init__(self, c, tid, run, head):
        self._c, self._tid, self._run, self._head = c, tid, run, head

    @property
    def outcome(self):
        """What became of the held run: 'pending' while it can still start, 'started' once T3 started it, 'ended' when it ended without
        starting or is gone, 'unknown' while T3's database can't be read."""
        return _answer(self._c, lambda c: {False: 'pending', True: 'started', None: 'ended'}[steward._started(c, self._run)], 'unknown')

    @property
    def reason(self):
        """Why the held run ended without starting, on one line: T3's message on its error, else its status."""
        r = _answer(self._c, lambda c: c.execute(
            "select coalesce((select json_extract(payload_json, '$.failure.message') from orchestration_v2_projection_turn_items "
            "where run_id = r.run_id and type = 'error' and status = 'failed' order by ordinal desc limit 1), 'run ' || r.status) "
            "from orchestration_v2_projection_runs r where r.run_id = ?", (self._run,)).fetchone(), None)
        return ' '.join(r[0].split())[:200] if r else 'T3 gives no reason'

    def started_since(self, at):
        """True once a run of the thread started after at (UTC, ISO)."""
        return bool(_answer(self._c, lambda c: c.execute("select 1 from orchestration_v2_projection_runs where thread_id = ? and json_extract(payload_json, '$.startedAt') > ? limit 1",
                                                         (self._tid, at)).fetchone(), None))

    @functools.cached_property
    def queued(self):
        """The run still queued for a message starting with head, or None."""
        r = _answer(self._c, lambda c: c.execute(
            "select r.run_id from orchestration_v2_projection_runs r join orchestration_v2_projection_messages m on m.message_id = json_extract(r.payload_json, '$.userMessageId') "
            "where r.thread_id = ? and r.status = 'queued' and substr(json_extract(m.payload_json, '$.text'), 1, ?) = ?", (self._tid, len(self._head), self._head)).fetchone(), None)
        return r and r[0]

    @property
    def settled(self):
        """True while the thread is settled, by the user or by T3 after a week idle, or archived (steward.thread_state): any message it
        receives brings it back."""
        return _answer(self._c, lambda c: steward._thread_state(c, self._tid) == 'settled', False)

    @property
    def stopped(self):
        """True while the user has the thread stopped: its latest run is one someone stopped (status interrupted: the stop button or
        t3_thread_interrupt; a T3 restart leaves none), or the latest message a person wrote in it asks to stop. A wake would restart work
        the user stopped; their next message ends it."""
        def ask(c):
            r = c.execute("select status from orchestration_v2_projection_runs where thread_id = ? "
                          "order by json_extract(payload_json, '$.ordinal') desc limit 1", (self._tid,)).fetchone()
            m = c.execute("select json_extract(payload_json, '$.text') from orchestration_v2_projection_messages where thread_id = ? and role = 'user' "
                          "and coalesce(json_extract(payload_json, '$.createdBy'), 'user') = 'user' order by created_at desc limit 1", (self._tid,)).fetchone()
            return bool(r) and r[0] == 'interrupted' or bool(m) and steward.asks_stop(m[0])
        return _answer(self._c, ask, False)

    @property
    def active(self):
        """True while the thread has what steward.busy counts as active; without T3's database, False: nothing can be waited for."""
        return _answer(self._c, lambda c: steward._busy(c, self._tid), False)


@contextlib.contextmanager
def thread_view(tid, run, head):
    """The View of thread tid, with run the wake held for it ('' for none) and head how a wake of this watch dir starts."""
    with _state() as c:
        yield View(c, tid, run, head)


def decide(view, lines, late, backoff):
    """What a pass does with the thread's new event lines and the reviews due again (late), its open wake settled:
    'idle': there are none;
    'queued': a wake of ours is queued already, and reads every event past the session's cursor when it runs;
    'park': the thread is settled and no person caused a line, so they wait in events.log, which any message would end;
    'wait': until the next resend is due (backoff), or once the user stopped the thread, until they write in it again;
    'send'."""
    if not lines and not late:
        return 'idle'
    if lines and view.queued:
        return 'queued'
    if not any(PERSON.match(l) for l in lines) and view.settled:
        return 'park'
    if backoff or view.stopped:
        return 'wait'
    return 'send'


def received(tid, text, since):
    """True when T3 thread tid holds a message with exactly this text, created at or after since (UTC, ISO)."""
    return bool(_db(lambda c: c.execute("select 1 from orchestration_v2_projection_messages where thread_id = ? and created_at >= ? "
                                        "and json_extract(payload_json, '$.text') = ? limit 1", (tid, since, text)).fetchone(), None))


def sent(tid, text, since):
    """The run, whatever its status, of the newest message on T3 thread tid that has one, with exactly this text and created at or after since, or None."""
    r = _db(lambda c: c.execute(
        "select r.run_id from orchestration_v2_projection_runs r join orchestration_v2_projection_messages m on m.message_id = json_extract(r.payload_json, '$.userMessageId') "
        "where r.thread_id = ? and m.created_at >= ? and json_extract(m.payload_json, '$.text') = ? order by m.created_at desc limit 1", (tid, since, text)).fetchone(), None)
    return r and r[0]


def send(t3, tid, msg):
    """What became of `t3 thread send` of msg to T3 thread tid: ('sent', its run), ('accepted', None) when T3's database doesn't show
    the run, or ('refused', the error), ('deleted', the error) for a thread T3 no longer finds, ('no tool', the error) without a t3."""
    since = time.strftime('%Y-%m-%dT%H:%M:%S', time.gmtime(time.time() - 5))  # T3's created_at, UTC, a little before the send
    try:
        p = subprocess.Popen([t3, 'thread', 'send', tid, '-'], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        try:
            _, out = p.communicate(msg, timeout=SEND_TIMEOUT)
        except subprocess.TimeoutExpired:  # SIGTERM, on which the CLI revokes the auth session it opened; a SIGKILL leaves it active (pingdotgg/t3code#36050)
            p.terminate()
            try: p.communicate(timeout=30)
            except subprocess.TimeoutExpired: p.kill(); p.communicate()
            if not received(tid, msg, since):
                return 'refused', f"no answer in {SEND_TIMEOUT} s, and the thread doesn't hold the message"
        else:
            if p.returncode:
                err = (out.strip().splitlines() or [f"exit {p.returncode}"])[-1]
                return 'deleted' if err == f"Thread {tid} was not found." else 'refused', err  # t3's answer for a deleted thread, exit 1
    except (OSError, subprocess.SubprocessError) as e:
        return 'no tool' if isinstance(e, FileNotFoundError) else 'refused', str(e)
    run = sent(tid, msg, since)
    return ('sent', run) if run else ('accepted', None)


# <wd>/t3-wake.held: the run of the wake in flight ('-' once it ended without starting), how far the events it will read go, how many wakes in
# a row ended that way, when one was last sent again, and the thread; then, since the first of them, when that was and T3's reason for the last
Hold = collections.namedtuple('Hold', 'run upto failures resent_at tid since reason', defaults=('', ''))


def read_hold(path, tid):
    """The Hold at path for thread tid, its run '' when no wake is in flight; an empty one without a file or when that is for a thread the
    folder was bound to before."""
    fields = steward.read_stripped(path).split(maxsplit=6)
    if fields[4:5] != [tid]:
        return Hold('', 0, 0, 0, tid)
    run, upto, failures, resent_at, _, *failure = fields
    return Hold(run if run != '-' else '', int(upto), int(failures), int(resent_at), tid, *failure)


def write(path, text):
    with open(path + '.tmp', 'w') as f:
        f.write(text + '\n')
    os.replace(path + '.tmp', path)


def save_hold(path, hold):
    """Keep hold at path, or nothing once it holds neither a run nor a failure."""
    if hold.run or hold.failures:
        write(path, ' '.join(map(str, hold._replace(run=hold.run or '-'))).rstrip())
    else:
        os.remove(path)


def waits(at, n):
    """Whether the next send still waits, the nth in a row having gone at `at`: it goes 1, 2, 4 ... hours later, at most a day."""
    return time.time() - int(at) < min(3600 << int(n) - 1, 86400)


def unsent(wd):
    """(offset, bytes): the whole lines of events.log past t3-wake.cursor, which deliver() hasn't sent yet; none outside T3 Code."""
    if not steward.read_stripped(os.path.join(wd, 't3-thread')):
        return 0, b''
    with open(os.path.join(wd, 'events.log'), 'rb') as f:
        size = os.fstat(f.fileno()).st_size
        try:
            start = int(steward.read_stripped(os.path.join(wd, 't3-wake.cursor')))
        except ValueError:  # gh-watch-start writes it with the thread; without it, nothing before now is sent
            start = size
        start = start if start <= size else 0  # the log was cut
        f.seek(start)
        data = f.read(size - start)
    return start, data[:data.rfind(b'\n') + 1]  # a line still being written goes with the next pass


def events(data, quiet):
    """The lines of data (unsent()'s bytes) that wake a thread, quiet for a steward's dir."""
    return [l for l in data.decode(errors='replace').splitlines() if (WAKES if quiet else EVENT).match(l)]


def reviews_due(wd, view, quiet):
    """The MAINTAINER REVIEW lines still unsorted 30 minutes after their time, once they are due again (t3-wake.resent); none in a steward's dir."""
    late = [] if quiet else [l for l, _, at in steward.unsorted(wd, 1800) if time.time() - at < 60 * 86400]
    resent = os.path.join(wd, 't3-wake.resent')
    if not late:
        with contextlib.suppress(FileNotFoundError): os.remove(resent)
        return []
    at, _, n = steward.read_stripped(resent).partition(' ')
    return [] if at and waits(at, n) or view.active else late  # a thread at work meets stop-lint at its stop


def unbind(wd, tid, deleted):
    """The watch dir goes on as outside T3 Code."""
    if deleted:  # steward.bind_watcher doesn't bind it again
        with open(os.path.join(wd, 't3-gone'), 'w') as f:
            f.write(tid + '\n')
    for f in ('t3-thread', 't3-wake.cursor')[:1 + deleted]:  # a kept cursor: once t3 is back, the rebound thread gets what it missed
        with contextlib.suppress(FileNotFoundError):
            os.remove(os.path.join(wd, f))


def deliver(wd, tid, t3, missing_twice, worked, fail, emit, unbound):
    """One pass to T3 thread tid ('' for none), with t3 the path of its command line: True while it still owes the thread something, so the
    watcher must not retire. It calls worked(call), fail(call, error), emit(a line for events.log) and unbound(its WATCH ERROR line) as each
    happens: the run of a resend reads in events.log why it was sent again."""
    if not tid:
        return False
    path = os.path.join(wd, 't3-wake.held')
    held = read_hold(path, tid)
    owed, hold = run_pass(wd, held, t3, missing_twice, worked, fail, emit, unbound)
    if hold != held:
        save_hold(path, hold)
    return owed


def run_pass(wd, hold, t3, missing_twice, worked, fail, emit, unbound):
    """deliver()'s pass, with hold the thread's wake held so far: (True while it still owes the thread something, the Hold to keep). The
    first wake after one that ended without starting goes at once, the next ones by waits()."""
    tid, cursor, resent = hold.tid, os.path.join(wd, 't3-wake.cursor'), os.path.join(wd, 't3-wake.resent')
    start, data = unsent(wd)
    head = f"Watcher events in {wd}/events.log (mergeworthy:reply):\n"
    with thread_view(tid, hold.run, head) as view:
        outcome = view.outcome if hold.run else None
        if outcome == 'unknown':
            return True, hold
        if outcome == 'pending':
            return True, hold._replace(upto=start + len(data))
        if outcome == 'started':  # the session read events.log up to upto when that run started
            write(cursor, str(max(start, hold.upto)))
            start, data = unsent(wd)
            hold = Hold('', 0, 0, 0, tid)
        if outcome == 'ended':
            hold = hold._replace(run='', failures=hold.failures + 1, since=hold.since or iso(time.time()), reason=view.reason)
            emit(f"note: t3 wake {tid} failed {hold.failures} times since {hold.since}: {hold.reason}")  # no WATCH ERROR: a resend would carry it
        if hold.failures and view.started_since(hold.since):  # not a wake's own run, none of which started: the thread works again
            hold = Hold('', 0, 0, 0, tid)
        backoff = hold.failures > 1 and waits(hold.resent_at, hold.failures - 1)
        end = start + len(data)
        quiet = steward.quiet(wd)
        lines = events(data, quiet)
        late = [l for l in reviews_due(wd, view, quiet) if l not in lines]
        action = decide(view, lines, late, backoff)
        if action == 'queued':
            return True, hold._replace(run=view.queued, upto=end)
    if action == 'wait':
        return True, hold
    if action == 'park':
        return False, hold
    if action == 'send':
        msg = head + '\n'.join(lines + (['Unsorted after 30 minutes (mergeworthy:rules step 6):'] + late if late else []))
        result, detail = send(t3, tid, msg)
        deleted, call = result == 'deleted', f"t3 thread send {tid}"
        if deleted or result == 'no tool' and missing_twice:
            unbound(f"WATCH ERROR {call}: {detail[:200]}; the watcher no longer sends to T3, events.log keeps every event")
            unbind(wd, tid, deleted)
            return False, hold
        if result not in ('sent', 'accepted'):
            fail(call, detail[:200])
            return True, hold
        worked(call)
        if late:
            _, _, n = steward.read_stripped(resent).partition(' ')
            write(resent, f"{int(time.time())} {int(n or 0) + 1}")
        if result == 'sent':  # a run can still fail before it starts, and the session reads nothing then
            return True, hold._replace(run=detail, upto=end, resent_at=int(time.time()) if hold.failures else 0)
    if steward.read_stripped(cursor) != str(end):
        write(cursor, str(end))
    return False, hold
