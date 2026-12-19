#!/usr/bin/env python3
"""Claude Code PreToolUse hook (every tool). Exit 2 blocks; stderr goes to the agent.
Always-on: answer every user message first, including ones typed while you worked. The messages the user typed while the agent
was working (Claude Code's queued_command attachment, or a typed user entry after a tool call, as T3 and Antigravity write one)
that no text of the agent's follows hold the next tool call once, quoting them. The turn's opening message holds nothing:
the reply that ends the turn answers it first. A subagent's calls pass, as the main session is the one talking to the user.
Antigravity runs it only on the calls agy/hooks.json hooks (a command, a write or edit, an MCP call), not on a read."""
import json, os, re, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import failclosed
from hook_input import rlines, by_agent
from t3_tasks import typed

HELD = os.path.expanduser('~/.mergeworthy/held')  # one file per message that held a call: <session id>-<entry key>
KEEP = 30 * 86400
SPEAKS = re.compile(r'AskUserQuestion|mcp__.*send_to_user')  # tools whose call puts the agent's words in front of the user


def spoke(blocks):
    return any(b.get('type') == 'text' and b.get('text', '').strip() or b.get('type') == 'tool_use' and SPEAKS.fullmatch(b.get('name', ''))
               for b in blocks)


def unanswered(path, call):
    """[(entry key, text)] of the messages typed mid-turn after the agent last spoke, newest first; [] until the call is the
    transcript's newest tool call, as Claude Code logs a response's text before its tool call."""
    seen, out, maybe = False, [], []
    for l in rlines(path):
        try: e = json.loads(l)
        except ValueError: continue
        if not isinstance(e, dict) or e.get('isSidechain'): continue
        key = e.get('uuid') or e.get('timestamp')
        c = (e.get('message') or {}).get('content')
        if e.get('type') == 'assistant':
            blocks = [b for b in c if isinstance(b, dict)] if isinstance(c, list) else []
            uses = any(b.get('type') == 'tool_use' for b in blocks)
            if not seen and uses:
                seen = any(b.get('id') == call for b in blocks)
                if not seen: return []  # the call isn't logged yet: nothing tells what the agent said before it
            if not seen: continue
            if uses: out, maybe = out + maybe, []  # typed while the agent was working
            if spoke(blocks): return out
        elif not seen: continue
        elif e.get('type') == 'attachment' and (e.get('attachment') or {}).get('type') == 'queued_command':
            if t := typed(e['attachment'].get('prompt')): out.append((key, t))
        elif e.get('type') == 'user' and not e.get('isMeta') and (t := typed(c)):
            if t.startswith('[Request interrupted'): return out  # the user stopped the turn: what they type next opens one
            maybe.append((key, t))  # mid-turn only if a tool call comes before it
    return out


d = json.load(sys.stdin)
path = d.get('transcript_path') or ''
typed_since = unanswered(path, d.get('tool_use_id')) if os.path.isfile(path) else []
if not typed_since or by_agent(d): sys.exit(0)  # by_agent reads T3's state, which most calls needn't pay for
new = []
for key, text in typed_since:
    f = os.path.join(HELD, re.sub(r'[^\w.-]', '_', f"{d.get('session_id')}-{key}"))
    try:
        os.makedirs(HELD, exist_ok=True)
        os.close(os.open(f, os.O_CREAT | os.O_EXCL | os.O_WRONLY))  # a second call for the same message, in this response or later, passes
    except FileExistsError: continue
    new.append(text)
if not new: sys.exit(0)
for f in os.scandir(HELD):
    try:
        if f.stat().st_mtime < time.time() - KEEP: os.remove(f.path)
    except FileNotFoundError: pass  # another session's block took it
flat = [' '.join(t.split()) for t in reversed(new)]
quotes = '\n'.join(f"> {t[:200]}{'…' if len(t) > 200 else ''}" for t in flat)
sys.stderr.write(f"BLOCKED: the user wrote while you worked, and you haven't answered:\n{quotes}\n"
                 "Answer it first, in words, before the next tool call (always-on: Answer every user message first).\n")
sys.exit(2)
