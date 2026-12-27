#!/usr/bin/env python3
"""How a watch dir's events reach the T3 thread it is bound to (steward.bind_watcher): deliver() is one pass, which gh-watch.py's
wake_thread runs and reports. What depends on T3's database and command line is in View and send(); decide() orders the reasons not to send."""
import collections, contextlib, functools, os, re, subprocess, time
import steward
from t3_tasks import _answer, _db, _state

EVENT = re.compile(r'###|WATCH ERROR')  # the lines gh-watch-start's Monitor delivers
WAKES = re.compile(rf'### NEW ISSUE {steward.STEWARD_REPO}#')  # the one event a steward's dir delivers (rules step 2: a session's report of a mergeworthy fault)
# the events a person caused by addressing the agent: a comment to answer (its line starts with the thread), and the kinds named here
PERSON = re.compile(r'### (?:\S+[#!]\d+ |ACK |AGENT COMMAND |UNROUTED /agent |NEW (?:ISSUE|PR) |THUMBS (?:UP|DOWN) |MAINTAINER COMMITS )')
SEND_TIMEOUT = 60  # seconds a `t3 thread send` gets before it is stopped and T3's record decides whether it arrived


class View:
    """What T3's database says of the thread now, over one connection: each question is asked when it is first read, and once.
    One it can't answer gives the default beside it."""
    def __init__(self, c, tid, run, head):
        self._c, self._tid, self._run, self._head = c, tid, run, head

    @functools.cached_property
    def started(self):
        """True once T3 started the held run, False while it can still start, None when it ended without starting, is gone or can't be read."""
        def ask(c):
            r = c.execute("select status, json_extract(payload_json, '$.startedAt') from orchestration_v2_projection_runs where run_id = ?", (self._run,)).fetchone()
            return None if not r else True if r[1] else False if r[0] in steward.ACTIVE_RUNS else None
        return _answer(self._c, ask, None)

    @functools.cached_property
    def queued(self):
        """The run still queued for a message starting with head, or None."""
        r = _answer(self._c, lambda c: c.execute(
            "select r.run_id from orchestration_v2_projection_runs r join orchestration_v2_projection_messages m on m.message_id = json_extract(r.payload_json, '$.userMessageId') "
            "where r.thread_id = ? and r.status = 'queued' and substr(json_extract(m.payload_json, '$.text'), 1, ?) = ?", (self._tid, len(self._head), self._head)).fetchone(), None)
        return r and r[0]

    @functools.cached_property
    def settled(self):
        """True while the thread is settled, by the user or by T3 after a week idle, or archived (steward.thread_state): any message it
        receives brings it back."""
        return _answer(self._c, lambda c: steward._thread_state(c, self._tid) == 'settled', False)

    @functools.cached_property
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

    @functools.cached_property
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
    """The run, whatever its status, on T3 thread tid of the last message received(tid, text, since) finds, or None."""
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


# <wd>/t3-wake.held: the wake whose run hasn't been seen to start, how far the events it will read go, how many times in a row a wake was
# sent again and when last, and the thread
Hold = collections.namedtuple('Hold', 'run upto resends resent_at tid')


def read_hold(path, tid):
    """The Hold at path for thread tid; its run is '' without one or when it is held for a thread the folder was bound to before."""
    fields = steward.first_line(path).split() or ['']
    run, upto, resends, resent_at, owner = fields + ['0', '0', '0', tid][len(fields) - 1:]  # a hold written before the last three fields keeps working
    return Hold(run, upto, int(resends), resent_at, tid) if owner == tid else Hold('', 0, 0, 0, tid)


def write(path, text):
    with open(path + '.tmp', 'w') as f:
        f.write(text + '\n')
    os.replace(path + '.tmp', path)


def write_hold(path, hold):
    write(path, ' '.join(map(str, hold)))


def waits(at, n):
    """Whether the next send still waits, the nth in a row having gone at `at`: it goes 1, 2, 4 ... hours later, at most a day."""
    return time.time() - int(at) < min(3600 << int(n) - 1, 86400)


# owed: delivery will still do something by itself, so the watcher must not retire; notes, for the watcher to report: ('worked', call),
# ('failed', call, error) and ('unbound', its WATCH ERROR line)
Result = collections.namedtuple('Result', 'owed notes')


def unsent(wd):
    """(offset, bytes): the whole lines of events.log past t3-wake.cursor, which deliver() hasn't sent yet; none outside T3 Code."""
    if not steward.first_line(os.path.join(wd, 't3-thread')):
        return 0, b''
    with open(os.path.join(wd, 'events.log'), 'rb') as f:
        size = os.fstat(f.fileno()).st_size
        try:
            start = int(steward.first_line(os.path.join(wd, 't3-wake.cursor')))
        except ValueError:  # gh-watch-start writes it with the thread; without it, nothing before now is sent
            start = size
        start = start if start <= size else 0  # the log was cut
        f.seek(start)
        data = f.read(size - start)
    return start, data[:data.rfind(b'\n') + 1]  # a line still being written goes with the next pass


def reviews_due(wd, view):
    """The MAINTAINER REVIEW lines still unsorted 30 minutes after their time, once they are due again (t3-wake.resent); none in a steward's dir."""
    late = [] if steward.quiet(wd) else [l for l, _, at in steward.unsorted(wd, 1800) if time.time() - at < 60 * 86400]
    resent = os.path.join(wd, 't3-wake.resent')
    if not late:
        with contextlib.suppress(FileNotFoundError): os.remove(resent)
        return []
    at, _, n = steward.first_line(resent).partition(' ')
    return [] if at and waits(at, n) or view.active else late  # a thread at work meets stop-lint at its stop


def unbind(wd, tid, deleted):
    """The watch dir goes on as outside T3 Code."""
    if deleted:  # steward.bind_watcher doesn't bind it again
        with open(os.path.join(wd, 't3-gone'), 'w') as f:
            f.write(tid + '\n')
    for f in ('t3-thread', 't3-wake.cursor')[:1 + deleted]:  # a kept cursor: once t3 is back, the rebound thread gets what it missed
        with contextlib.suppress(FileNotFoundError):
            os.remove(os.path.join(wd, f))


def deliver(wd, missing_twice):
    """Under T3 Code (steward.bind_watcher wrote the main session's thread, then t3's path, to <wd>/t3-thread) the event lines events.log got
    since the last pass, from any writer, go to that thread as one message; t3-wake.cursor holds the byte offset sent up to.
    - A failed send is retried, except when the thread is gone, or the t3 binary on two passes in a row (missing_twice; a `t3 update`
      relinks it for an instant): then t3-thread goes, and events.log alone keeps the events, as outside T3 Code.
    - While the run of a wake of ours hasn't started, nothing is sent (t3-wake.held; a wake held for another thread is dropped). Once it
      starts, the cursor moves to where it read; if it ends without starting, the next pass sends its events, or for a wake already
      sent again, the pass 1, 2, 4 ... hours after that, at most a day. A send whose run T3's database doesn't show moves the cursor.
    - While the user has the thread stopped (View.stopped), nothing is sent and the cursor stays: once they write in it again, the next
      pass sends every event since in one wake.
    - While the thread is settled, by hand or by T3, or archived (View.settled), which any message ends, nothing is sent and the cursor
      stays unless an unsent line is one a person caused (PERSON): that wake carries the waiting lines too. Nothing is owed meanwhile:
      events.log keeps them for the session's next start.
    - A MAINTAINER REVIEW still unsorted 30 minutes after its time (steward.unsorted) goes again while the thread is idle and not
      settled, an hour after the last such send (t3-wake.resent), the gap doubling to a day."""
    tid, _, t3 = steward.first_line(os.path.join(wd, 't3-thread')).partition('\n')
    cursor, held, resent = (os.path.join(wd, f't3-wake.{x}') for x in ('cursor', 'held', 'resent'))
    if not tid:
        return Result(False, [])
    notes, backoff = [], False
    start, data = unsent(wd)
    hold = read_hold(held, tid)
    head = f"Watcher events in {wd}/events.log (mergeworthy:reply):\n"
    with thread_view(tid, hold.run, head) as view:
        if hold.run:
            if view.started is False:
                write_hold(held, hold._replace(upto=start + len(data)))
                return Result(True, notes)
            backoff = not view.started and hold.resends > 0 and waits(hold.resent_at, hold.resends)
            if not backoff:
                os.remove(held)
            if view.started:  # the session read events.log up to upto when that run started
                with open(cursor, 'w') as f:
                    f.write(f"{max(start, int(hold.upto))}\n")
                start, data = unsent(wd)
                notes.append(('worked', f"t3 wake {tid}"))
                hold = hold._replace(resends=0)
            elif not backoff:
                notes.append(('failed', f"t3 wake {tid}", f"run {hold.run} ended without starting"))
                hold = hold._replace(resends=hold.resends + 1, resent_at=int(time.time()))
        end = start + len(data)
        lines = [l for l in data.decode(errors='replace').splitlines() if (WAKES if steward.quiet(wd) else EVENT).match(l)]
        late = [l for l in reviews_due(wd, view) if l not in lines]
        action = decide(view, lines, late, backoff)
        if action == 'queued':
            write_hold(held, hold._replace(run=view.queued, upto=end))
    if action in ('queued', 'wait'):
        return Result(True, notes)
    if action == 'park':
        return Result(False, notes)
    if action == 'send':
        msg = head + '\n'.join(lines + (['Unsorted after 30 minutes (mergeworthy:rules step 6):'] + late if late else []))
        outcome, detail = send(t3, tid, msg)
        deleted, call = outcome == 'deleted', f"t3 thread send {tid}"
        if deleted or outcome == 'no tool' and missing_twice:
            unbind(wd, tid, deleted)
            return Result(False, notes + [('unbound', f"WATCH ERROR {call}: {detail[:200]}; the watcher no longer sends to T3, events.log keeps every event")])
        if outcome not in ('sent', 'accepted'):
            return Result(True, notes + [('failed', call, detail[:200])])
        notes.append(('worked', call))
        if late:
            _, _, n = steward.first_line(resent).partition(' ')
            write(resent, f"{int(time.time())} {int(n or 0) + 1}")
        if outcome == 'sent':  # a run can still fail before it starts, and the session reads nothing then
            write_hold(held, hold._replace(run=detail, upto=end))
            return Result(True, notes)
    if steward.first_line(cursor) != str(end):
        write(cursor, str(end))
    return Result(False, notes)
