#!/usr/bin/env python3
"""The jobs pre-agent-dedupe registered (~/.claude/agent-jobs, one JSON file each: key, started, and the task, role, the linked
worktrees its brief names, the launcher's session and transcript, and the handle the platform returned for its agent) and whether
each one's agent has finished. T3's notices miss a run that ended interrupted or failed and was revived, or that wrote its report
without a final message, so the agent's own transcript decides: the one its handle names, or, for a job registered without one,
the earliest-started one under ~/.claude/projects or ~/.codex/sessions that started at or after the launch and whose first prompt
carries the job's whole task (or, for a job an older hook registered with only its key and start, every ticket path in the key).
It has finished when that transcript has been quiet for QUIET
seconds with no tool call pending, for LONG seconds whatever it was doing (no foreground tool call runs ten minutes),
Claude Code stopped it, or its launcher was told it ended (noticed), while T3 Code shows no active run or background command of its thread and no agent it launched is still at work.
It also holds the stores pre-agent-dedupe's other checks keep: CIDS, ROUNDS and BUILT."""
import datetime, fcntl, glob, hashlib, itertools, json, os, re, sys, time
sys.path.insert(0, os.path.dirname(os.path.realpath(__file__)))
import memory_file, steward, t3_tasks
from shellcmd import rlines

JOBS = os.path.expanduser('~/.claude/agent-jobs')
REPORTED = os.path.expanduser('~/.claude/agent-jobs-reported')  # <job file>-<transcript mtime>: reported once per finish
LAUNCHED = os.path.expanduser('~/.claude/agent-jobs-launch')  # <job file>: pre-agent-dedupe's decision on a launch it let through (its docstring lists the fields)
LAUNCH = re.compile(rb'"name": ?"(Agent|Task|mcp__[^"]*(delegate_task|t3_thread_launch))"')  # pre-agent-dedupe's matcher
CIDS = os.path.expanduser('~/.claude/agent-client-request-ids.json')  # {clientRequestId, or one with its request's hash: when its launch registered}
ROUNDS = os.path.expanduser('~/.claude/review-rounds.json')  # {loop: [[round, heads its brief pinned], ...]}
BUILT = os.path.expanduser('~/.claude/approach-builds')  # per approach record: the time of the record the PR's last build was briefed on, and the session that launched it
QUIET, LONG, OPEN = 180, 660, 24 * 3600  # OPEN: pre-agent-dedupe's window, after which a job no longer counts
TASK_NOTICE = re.compile(r'<task-notification>\s*<task-id>(\w+)</task-id>')  # Claude Code's, for a background agent or command
KILLED = re.compile(TASK_NOTICE.pattern + r'.*?<status>killed</status>', re.S)
CODEX = '~/.codex/sessions/*/*/*/rollout-*.jsonl'  # T3 Code's Codex agents

def registered():
    """(file name, job) for each job file, open or past OPEN, skipping a file that isn't a job (a key and a numeric start)."""
    out = []
    for f in sorted(os.listdir(JOBS)) if os.path.isdir(JOBS) else ():
        try: j = json.load(open(os.path.join(JOBS, f)))
        except (OSError, ValueError): continue
        if isinstance(j, dict) and j.get('key') and type(j.get('started')) in (int, float): out.append((f, j))
    return out

def jobs(now=None):
    """(file name, job) for each open job: registered in the last day and not released."""
    now = now or time.time()
    return [(f, j) for f, j in registered() if now - j.get('started', 0) < OPEN]

def locked_update(path, change):
    """Applies change to the JSON object in path (an empty one while it is missing) and writes it back, under path's lock:
    concurrent launches update it one at a time."""
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path + '.lock', 'a') as held:
        fcntl.flock(held, fcntl.LOCK_EX)
        data = json.load(open(path)) if os.path.exists(path) else {}
        change(data)
        with open(path + '.tmp', 'w') as o: json.dump(data, o)
        os.replace(path + '.tmp', path)

def remove(path):
    """Deletes path; one another process deleted first is gone already."""
    try: os.remove(path)
    except FileNotFoundError: pass

def stamp(s):
    return datetime.datetime.fromisoformat(s.replace('Z', '+00:00')).timestamp()

_head = {}
def head(path):
    """(first prompt, start time, start folder) of a transcript, None for a start or folder it doesn't record: the first entry's
    `timestamp` (a Codex rollout's session_meta, a Claude transcript's first queued prompt) and the first `cwd` (a Codex
    session_meta's, a Claude entry's). None changes once the agent's first reply (Codex) or the first prompt (Claude) is written,
    so such a head is read once; one written before it is read again on the next call."""
    if path in _head: return _head[path]
    prompt, start, cwd, done, n = '', None, None, False, 0
    with open(path, errors='replace') as fh:
        for line in itertools.islice(fh, 50):
            if not line.endswith('\n'): break  # a line still being written
            n += 1
            try: o = json.loads(line)
            except ValueError: continue
            if not isinstance(o, dict): continue
            if start is None and isinstance(o.get('timestamp'), str): start = stamp(o['timestamp'])
            p = o.get('payload') or {}
            cwd = cwd or o.get('cwd') or p.get('cwd')
            if o.get('type') == 'response_item' and p.get('role') == 'user':
                prompt += ' '.join(b.get('text', '') for b in p.get('content') or [] if isinstance(b, dict)) + '\n'
                continue
            if o.get('type') == 'response_item' and (p.get('role') == 'assistant' or p.get('type') == 'reasoning' or str(p.get('type')).endswith('_call')):
                done = True
                break
            if o.get('type') == 'user' and not o.get('isMeta'):
                c = (o.get('message') or {}).get('content')
                t = c if isinstance(c, str) else ' '.join(b.get('text', '') for b in c or [] if isinstance(b, dict) and b.get('type') == 'text')
                if t.strip():
                    prompt, done = t, True
                    break
    if done or n == 50: _head[path] = (prompt, start, cwd)
    return prompt, start, cwd

def needles(job):
    """What the agent's first prompt carries: the whole task, else the ticket paths the key lists (a title-only key has none)."""
    return [job['brief'].strip()] if job.get('brief') else [w for w in job['key'].split() if w.startswith('/')]

_launch = {}
def launched(job):
    """When the job's launch began (pre-agent-dedupe's PreToolUse). A job an older hook registered records only its
    registration, after its agent's transcript began: its launch call's time in the launcher's transcript (the latest call
    naming every needle, at or before the registration), else the registration."""
    if job.get('launched'): return job['launched']
    k = (job['key'], job['started'])
    if k not in _launch:
        _launch[k], ns = job['started'], needles(job)
        try:
            for l in rlines(job.get('transcript') or '/nonexistent') if ns else ():
                if b'"tool_use"' not in l or not LAUNCH.search(l): continue
                try: e = json.loads(l); at = stamp(e['timestamp'])
                except (ValueError, KeyError, TypeError, AttributeError): continue
                c = (e.get('message') or {}).get('content') if isinstance(e.get('message'), dict) else None
                calls = [' '.join(map(str, b['input'].values())) for b in c if isinstance(b, dict) and b.get('type') == 'tool_use'
                         and isinstance(b.get('input'), dict)] if isinstance(c, list) else []
                if at <= job['started'] and any(all(n in t for n in ns) for t in calls):
                    _launch[k] = at
                    break
        except OSError: pass
    return _launch[k]

def job_id(job):
    return hashlib.sha256(f"{job['key']}\0{launched(job)}".encode()).hexdigest()[:16]

def handle(response):
    """What the platform's PostToolUse result names the launched agent by: `t3:<taskId>/<childThreadId>` for T3's delegate_task,
    `claude:<agentId>` for Claude Code's Agent tool, else None."""
    if isinstance(response, dict) and response.get('agentId'): return f"claude:{response['agentId']}"
    r = t3_tasks.result(response) or {}
    return f"t3:{r['taskId']}/{r['childThreadId']}" if r.get('taskId') and r.get('childThreadId') else None

_hit = {}
def transcript(job):
    """The agent's transcript; None until it starts. By its handle: Claude Code writes a subagent's under its launcher's session
    (or wherever that session's project directory moved), and T3 names its thread's provider session (a Claude transcript, a Codex rollout)."""
    h = job.get('handle') or ''
    if h.startswith('claude:'):
        launcher, name = job.get('transcript'), f"agent-{h[len('claude:'):]}.jsonl"
        p = launcher and f"{launcher[:-len('.jsonl')]}/subagents/{name}"
        if p and os.path.exists(p): return p
        moved = glob.glob(os.path.expanduser(f'~/.claude/projects/*/*/subagents/{name}'))
        return moved[0] if moved else None
    if h.startswith('t3:'):
        sid = steward.native(h.rpartition('/')[2])
        found = sid and (glob.glob(os.path.expanduser(f'~/.claude/projects/*/{sid}.jsonl'))
                         + glob.glob(os.path.expanduser(CODEX.replace('*.jsonl', f'*-{sid}.jsonl'))))
        return found[0] if found else None
    ns, jid = needles(job), job_id(job)
    if not ns: return None
    if os.path.exists(_hit.get(jid) or '/nonexistent'):
        return _hit[jid]
    root, found = os.path.expanduser('~/.claude/projects'), []
    for p in glob.glob(f'{root}/*/*.jsonl') + glob.glob(f'{root}/*/*/subagents/*.jsonl') + glob.glob(os.path.expanduser(CODEX)):
        try:
            if os.path.getmtime(p) < launched(job): continue
            prompt, start, _ = head(p)
            if start is not None and start >= launched(job) and all(n in prompt for n in ns): found.append((start, p))
        except OSError: pass
    if found:
        _hit[jid] = min(found)[1]
        return _hit[jid]
    return None

def launchers(items):
    """{file name: launcher transcript} for (file name, job, agent transcript) items whose job recorded no launcher: the
    session transcript written since the launch, not the agent's, with a launch call naming every needle (a transcript
    that only lists the job doesn't count). Each transcript is read once."""
    out, todo = {}, [(f, j, c, [n.encode() for n in needles(j)]) for f, j, c in items if needles(j)]
    for p in glob.glob(os.path.expanduser('~/.claude/projects/*/*.jsonl')) if todo else ():
        try:
            m = os.path.getmtime(p)
            want = [t for t in todo if t[0] not in out and m >= t[1]['started'] - 60 and p != t[2]]
            calls = [l for l in open(p, 'rb') if b'"tool_use"' in l and LAUNCH.search(l)] if want else []
        except OSError: continue
        for f, j, c, ns in want:
            if any(all(n in l for n in ns) for l in calls): out[f] = p
    return out

def session_id(path):
    """The provider's id of the session a transcript records, the one T3 Code names it by: a Codex rollout's session_meta id,
    else (Claude) the file's name."""
    try:
        with open(path) as fh: o = json.loads(fh.readline())
        if isinstance(o, dict) and o.get('type') == 'session_meta': return str((o.get('payload') or {}).get('id') or '')
    except (OSError, ValueError): pass
    return os.path.basename(path)[:-len('.jsonl')]

def pending(path):
    """The transcript's last turn is a tool call still running (or cut off by a crash: LONG covers that)."""
    with open(path, 'rb') as fh:
        fh.seek(max(0, os.path.getsize(path) - 65536))
        for line in reversed(fh.read().splitlines()):
            try: o = json.loads(line)
            except ValueError: continue
            if isinstance(o, dict) and o.get('type') == 'event_msg':
                return (o.get('payload') or {}).get('type') not in ('task_complete', 'turn_aborted')
            if isinstance(o, dict) and o.get('type') in ('user', 'assistant'):
                c = (o.get('message') or {}).get('content')
                return o['type'] == 'assistant' and any(isinstance(b, dict) and b.get('type') == 'tool_use' for b in c or [] if not isinstance(c, str))
    return False

def since(launcher, after):
    """The entries of the launcher's transcript from time `after` on, last first, so only those are read."""
    try:
        for l in rlines(launcher or '/nonexistent'):
            if b'"timestamp"' not in l: continue
            try: e = json.loads(l); at = stamp(e['timestamp'])
            except (ValueError, KeyError, TypeError, AttributeError): continue
            if at < after: return
            yield e
    except OSError: pass

def prompted(path):
    """When the agent last got a prompt (its task, a message sent to it), 0 with none. Stopping it writes a text line too."""
    for l in rlines(path):
        if b'"user"' not in l: continue
        try:
            o = json.loads(l)
            if o['type'] == 'user' and any(t.strip() and not t.startswith('[Request interrupted') for t in memory_file.texts(o)):
                return stamp(o['timestamp'])
        except (ValueError, KeyError, TypeError, AttributeError): continue
    return 0

def stopped(job, path):
    """The launcher's transcript says Claude Code stopped the job's subagent (its `killed` notice, or TaskStop's result),
    and no prompt has resumed it since."""
    agent = re.fullmatch(r'agent-(\w+)\.jsonl', os.path.basename(path))
    if not agent: return False
    for e in since(job.get('transcript'), prompted(path)):
        r = e.get('toolUseResult')
        if isinstance(r, dict) and r.get('task_id') == agent[1]: return True
        c = e.get('content') if e.get('type') == 'queue-operation' else (e.get('message') or {}).get('content') if e.get('type') == 'user' else (e.get('attachment') or {}).get('prompt')
        k = isinstance(c, str) and KILLED.match(c)
        if k and k[1] == agent[1]: return True
    return False

def finished(job, now=None, _seen=()):
    """(transcript, its mtime) when the job's agent has finished, else None: quiet, stopped, or ended by a notice the launcher got; None too when its transcript vanished mid-check. An agent whose T3 thread has an active run
    (waiting on an approval) or background command still running, or that launched agents of its own, hasn't finished."""
    p = transcript(job)
    if not p: return None
    try:
        m = os.path.getmtime(p); quiet = (now or time.time()) - m
        if not (quiet >= LONG or (quiet >= QUIET and not pending(p)) or stopped(job, p) or noticed(job.get('transcript'), p)): return None
    except OSError: return None
    sid = session_id(p)
    if not os.path.exists(p): return None  # gone before its id was read: the file name's fallback names no T3 run
    if steward.busy(sid) or sid not in _seen and any(j.get('session') == sid and not finished(j, now, _seen + (sid,)) for _, j in jobs(now)):
        return None
    return (p, m)

def wrote(path):
    """When the agent last wrote to its run: the transcript's newest timestamp, else its mtime. A Claude session's closing lines
    (`last-prompt`, `cost-state`) carry none and come up to half an hour after its end."""
    for l in rlines(path):
        try: return stamp(json.loads(l)['timestamp'])
        except (ValueError, KeyError, TypeError, AttributeError): continue
    return os.path.getmtime(path)

def noticed(launcher, path):
    """The launcher's transcript got a notice of the agent's end after the agent last wrote: T3 Code's for a task of the agent's
    thread (its launch, a message sent to it, a continuation), as a notice or a tool result with its terminal status, or Claude Code's <task-notification> or Agent result for its
    subagent. A run revived after it, or one that ended with no notice, wrote after the last one. False when the transcript vanished."""
    ids = steward.tasks(session_id(path))
    agent = re.fullmatch(r'agent-(\w+)\.jsonl', os.path.basename(path))
    try: after = wrote(path)
    except OSError: return False
    for e in since(launcher, after):
        r = e.get('toolUseResult')
        if agent and isinstance(r, dict) and r.get('agentId') == agent[1] and r.get('status') == 'completed': return True
        # T3's delegate_task or task_status result naming a terminal status, as a launch that fails at once returns
        t = t3_tasks.result(r) if isinstance(r, (str, list)) else None
        if t and t.get('taskId') in ids and t.get('status') in ('completed', 'failed', 'cancelled', 'interrupted'): return True
        # delivered as a prompt, or mid-turn as a queued_command attachment
        c = (e.get('message') or {}).get('content') if e.get('type') == 'user' else (e.get('attachment') or {}).get('prompt')
        cn = isinstance(c, str) and TASK_NOTICE.match(c)
        if isinstance(c, str) and any(task in ids for task, _, _ in t3_tasks.notices(c)) or agent and cn and cn[1] == agent[1]: return True
    return False

def reported(f, mtime):
    return os.path.exists(os.path.join(REPORTED, f'{f}-{int(mtime)}'))

def claim(f, mtime):
    """True once per job and finish: the first caller reports it."""
    os.makedirs(REPORTED, exist_ok=True)
    try: os.close(os.open(os.path.join(REPORTED, f'{f}-{int(mtime)}'), os.O_CREAT | os.O_EXCL)); return True
    except FileExistsError: return False
