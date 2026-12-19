"""What a hook reads about its call that needs nothing heavy: the transcript's lines, last first, and whether a subagent makes the
call. shellcmd re-exports both; a hook that runs on every tool imports this alone, as importing shellcmd costs every call."""
import steward


def rlines(path, chunk=1 << 20):
    """The file's lines, last first."""
    with open(path, 'rb') as f:
        f.seek(0, 2)
        pos, rest = f.tell(), b''
        while pos > 0:
            n = min(chunk, pos); pos -= n; f.seek(pos)
            lines = (f.read(n) + rest).split(b'\n')
            rest = lines.pop(0)
            yield from reversed(lines)
        yield rest


def by_agent(d):
    """A subagent's tool call: Claude Code's (agent_id), or a T3 child's (its thread has a parent)."""
    return bool(d.get('agent_id')) or len(steward.threads(d.get('session_id'))) > 1
