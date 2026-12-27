#!/usr/bin/env python3
"""How the watcher's events reach the T3 thread its watch dir is bound to (steward.bind_watcher)."""
import contextlib, functools
import steward
from t3_tasks import _answer, _state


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
