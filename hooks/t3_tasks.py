#!/usr/bin/env python3
"""T3 Code: whether the session runs under it, which of its instances load mergeworthy by its session list, and its delegated
tasks as the session's transcript reports them: its tool calls and results (delegate_task, task_status, t3_thread_send) and T3's
notices. A thread is all its tasks: the first, each message sent
to it, each turn T3 continues on its own (provider-continuation)."""
import contextlib, functools, json, os, pathlib, re, sqlite3, time
import session_catalog

# T3's notice is `Delegated task <id>[ (<title>)][ in child thread <thread id>] [<status>]:` with its result, or
# `Delegated task <id> reached a terminal state` for a task it no longer knows (its formatter, delegatedCompletionWakeDetail)
NOTICE = re.compile(r'(?:\A|\n\n)Delegated task (\S+)(?: \(.*?\))?(?: in child thread \S+)? (?:reached a terminal state|\[(\w+)\]:?)')

def notices(text):
    """(task id, status or None, its result) for each notice of T3's message, which starts with one and holds one per finished task,
    each after a blank line: a result quoting a notice on a line of its own stays that task's result"""
    ms = list(NOTICE.finditer(text)) if NOTICE.match(text) else []
    for m, nxt in zip(ms, ms[1:] + [None]): yield m[1], m[2], text[m.end():nxt.start() if nxt else len(text)]

# What the harness, T3, a hook or the watcher writes into a session as a user message: a tag (`<task-notification>`), not an autolink (`<https://…>`)
TAG = re.compile(r'<[A-Za-z][\w-]*[\s>/]')
NOTICES = ('Stop hook feedback', 'Watcher events in ', 'Delegated task ', 'Skill /', 'Base directory for this skill',
           'This session is being continued', '[Your previous response had no visible output', '[T3 Code: ',
           'Update on pull request #', 'Note: the T3 server restarted, and this background work was cancelled', 'Continue where you left off.',
           'Context handoff (')


def typed(content):
    """The text a person typed in a user entry's content, or '' for a tool result or a machine's notice; T3 puts its restart note or
    context handoff ahead of the person's text as `<context>\n\nUser message:\n<text>`."""
    t = content if isinstance(content, str) else ' '.join(x.get('text', '') for x in content or [] if isinstance(x, dict) and x.get('type') == 'text')
    t = t.rpartition('\n\nUser message:\n')[2]
    return '' if not t.strip() or t.lstrip().startswith(NOTICES) or TAG.match(t.lstrip()) else t


def under_t3():
    """The hook's session was opened by T3 Code, so T3's MCP tools (delegate_task) are its own: T3 sets T3CODE_THREAD_ID in the
    environment of every Claude session it opens, and passes its MCP server outside the command line."""
    return bool(os.environ.get('T3CODE_THREAD_ID'))


def agents_cgroup():
    """The cgroup folder of the slice T3 Code runs its agents in, under its memory limit; it exists only where T3 Code made one."""
    return os.environ.get('MERGEWORTHY_AGENTS_CGROUP') or (f'/sys/fs/cgroup/user.slice/user-{os.getuid()}.slice/user@{os.getuid()}.service'
                                                           '/app.slice/app-t3code.slice/app-t3code-agents.slice')


def t3_home():
    """T3 Code's data directory as its resolveBaseDir gives it: T3CODE_HOME trimmed, a leading `~` or `~/` for the home folder
    (expandHomePath), made absolute; else ~/.t3."""
    raw, home = (os.environ.get('T3CODE_HOME') or '').strip(), os.path.expanduser('~')
    if not raw: return os.path.join(home, '.t3')
    return os.path.abspath(home if raw == '~' else os.path.join(home, raw[2:]) if raw.startswith('~/') else raw)


def userdata(*path):
    """A path in T3 Code's state folder, `userdata` in its data directory."""
    return os.path.join(t3_home(), 'userdata', *path)


def here(environment):
    """Whether a launch naming T3 environment `environment` (or none) runs on this machine, whose id is its userdata's environment-id."""
    try: return not environment or environment == open(userdata('environment-id')).read().strip()
    except OSError: return False


def state_uri():
    """T3 Code's state database as a read-only SQLite URI."""
    return pathlib.Path(userdata('statev2.sqlite')).absolute().as_uri() + '?mode=ro'


@contextlib.contextmanager
def _state():
    """A read-only connection to T3 Code's state, or None when it can't be opened. It is closed after: an unclosed one stays
    open until the cycle collector runs, so a watcher that asks for days runs out of file handles."""
    try: c = sqlite3.connect(state_uri(), uri=True, timeout=2)
    except sqlite3.Error: c = None
    try:
        yield c
    finally:
        if c: c.close()


def _answer(c, ask, default):
    """ask(connection c), or default without one or on an error."""
    try:
        return ask(c) if c else default
    except sqlite3.Error:
        return default


def _db(ask, default):
    """ask(read-only connection to T3 Code's state), or default on an error."""
    with _state() as c:
        return _answer(c, ask, default)


# T3's session list: one row per session with its instance, driver, native session id and start time; every column it names is here
SESSIONS = ("select provider_instance_id, driver, json_extract(payload_json, '$.nativeThreadRef.nativeId') native, "
            "json_extract(payload_json, '$.createdAt') at from orchestration_v2_projection_provider_threads")
GRACE = 60  # seconds a starting session may take to leave its record


def _iso(t):
    return time.strftime('%Y-%m-%dT%H:%M:%S', time.gmtime(t))


@functools.cache
def sessions():
    """The session list's sessions younger than a record is kept, newest first, as (instance, driver, native session id, whether
    that id has a record); [] when T3's state can't be read."""
    rows = _db(lambda c: c.execute(f'{SESSIONS} where at >= ? and native is not null order by at desc', (_iso(time.time() - session_catalog.KEEP),)).fetchall(), [])
    try: records = set(os.listdir(session_catalog.folder()))
    except OSError: records = set()
    young = _iso(time.time() - GRACE)
    return [(i, d, n, n in records) for i, d, n, at in rows if n in records or at < young]


def witness(instance, kind):
    """follows, plain or unseen: whether instance `instance`'s newest counted session on driver `kind` (any but an unrecorded one in
    its grace) left the record a mergeworthy session writes at start, or none is counted."""
    return next((('follows' if r else 'plain') for i, d, _, r in sessions() if (i, d) == (instance, kind)), 'unseen')


def judged(kind):
    """Whether a counted session of driver `kind` left a record, so its instances are judged by witness."""
    return any(r for _, d, _, r in sessions() if d == kind)


@functools.cache
def caller():
    """(instance, driver) of the hook's own T3 thread (T3CODE_THREAD_ID), from its newest session there, or None."""
    r = _db(lambda c: c.execute(f'{SESSIONS} where thread_id = ? order by at desc limit 1', (os.environ.get('T3CODE_THREAD_ID'),)).fetchone(), None)
    return r and r[:2]


def unlisted():
    """Under T3, the line a session says at start when T3's session list can't be read (its state moved or its schema changed), so the
    instance check judges nothing, or holds no session of its own thread, so no refusal names its own instance; else None."""
    if not under_t3() or caller(): return None
    where = f"mergeworthy: T3's session list ({userdata('statev2.sqlite')})"
    if _db(lambda c: c.execute(f'{SESSIONS} limit 1').fetchall(), None) is None:
        return f"{where} can't be read, so the check that keeps delegated agents on instances that load mergeworthy lets every launch through; tell the user."
    return f"{where} holds no session of this thread, so a refused delegation is never sent to this session's own instance."


def instead(kind):
    """The one instance a refused launch on driver `kind` is sent to, among those the instance check lets through: the caller's own
    when it runs that driver, else the one with that driver's newest session; else None for a judged driver, else its id."""
    own = caller()
    candidates = ([own[0]] if own and own[1] == kind else []) + list(dict.fromkeys(i for i, d, _, _ in sessions() if d == kind))
    return next((i for i in candidates if not runs_plain(i, kind)), None if judged(kind) else kind)


def driver(instance):
    """The driver of T3 Code's provider instance `instance` by its newest session in T3's session list, or None."""
    r = _db(lambda c: c.execute(f'{SESSIONS} where provider_instance_id = ? order by at desc limit 1', (instance,)).fetchone(), None)
    return r and r[1]


def runs_plain(instance, kind):
    """Whether a launch on driver `kind` naming instance `instance`, or none, may run without mergeworthy: the driver is judged and
    the instance doesn't follow, or no instance is named and T3 picks one."""
    return bool(kind) and judged(kind) and (not instance or witness(instance, kind) != 'follows')


def result(content):
    """A T3 tool's result, the JSON object in its text (alone, or in content blocks as a PostToolUse hook gets it), else None."""
    r = ''.join(x.get('text', '') for x in content if isinstance(x, dict)) if isinstance(content, list) else str(content or '')
    try: r = json.loads(r)
    except ValueError: return None
    return r if isinstance(r, dict) else None


class Observer:
    """Fed each entry of a session's transcript in turn, result() is (status, thread, seen, launched): each task's (status, title),
    in the order last heard of; the name of its thread; the tasks heard of since the user's last message; whether the session
    launched or messaged one (a read with task_status alone doesn't). json() is what it has seen, as Observer(j) takes it back."""
    def __init__(self, j=None):
        j = j or {}
        self.titles, self.status, self.thread = j.get('titles', {}), j.get('status', {}), j.get('thread', {})
        self.seen, self.launched = set(j.get('seen', ())), j.get('launched', False)

    def json(self):
        return {'titles': self.titles, 'status': self.status, 'thread': self.thread, 'seen': sorted(self.seen), 'launched': self.launched}

    def feed(self, e):
        titles, status, thread = self.titles, self.status, self.thread
        c = (e.get('message') or {}).get('content')
        if e.get('type') == 'user' and isinstance(c, str) and not c.startswith('<'):
            # T3's own completion notice isn't the user (typed): it marks its task terminal
            for task, st, res in notices(c):
                # a sub-agent whose turn ends while its own background work runs says so, and T3 continues it later: not finished
                waits = re.search(r"\b(?:still running|I'll (?:continue|wait|resume)|I will (?:continue|wait|resume)|I'm waiting|wakes? (?:me )?when)\b", res[:400], re.I)
                status[task] = ('waiting' if waits else st or 'completed', status.pop(task, ('', ''))[1])
        if e.get('type') == 'user' and typed(c): self.seen = set()
        for b in c if isinstance(c, list) else []:
            if not isinstance(b, dict): continue
            if b.get('type') == 'tool_use' and re.search(r'(delegate_task|task_status|thread_send)$', b.get('name', '')):
                titles[b['id']] = (b.get('name', '').endswith('task_status'), str((b.get('input') or {}).get('title') or ''))
                self.launched = self.launched or not titles[b['id']][0]
            elif b.get('type') == 'tool_result' and b.get('tool_use_id') in titles:
                r = result(b.get('content')) or {}
                if r.get('threadId') and not r.get('taskId'):  # a message sent to a task's thread runs it again
                    r = {'taskId': r['threadId'] + '#sent', 'childThreadId': r['threadId'], 'status': r.get('status') or 'running'}
                if r.get('taskId'):
                    is_read, title = titles[b['tool_use_id']]
                    old = status.pop(r['taskId'], ('', ''))
                    status[r['taskId']] = (str(r.get('status') or ''), title or old[1])
                    thread[r['taskId']] = str(r.get('childThreadId') or r.get('threadId') or thread.get(r['taskId']) or r['taskId'])  # a follow-up message is a new task of its thread
                    self.seen.add(r['taskId'])

    def result(self):
        def name_of(i):
            m = re.search(r'%25253A([^%]+)%3Aordinal', i)  # a continuation's id holds its thread's, encoded twice
            return (m[1] if m else self.thread.get(i, i).rsplit('%3A', 1)[-1]).lower()
        return {i: tuple(s) for i, s in self.status.items()}, {i: name_of(i) for i in self.status}, self.seen, self.launched
