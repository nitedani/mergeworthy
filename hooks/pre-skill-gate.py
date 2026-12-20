#!/usr/bin/env python3
"""Claude Code PreToolUse hook (matcher: Bash, the agent launchers, the file editors). Exit 2 blocks; stderr goes to the agent.
Always-on rule 1, run the skill, don't recall it: an action waits until every skill its always-on row names was opened
with the Skill tool (or typed as /mergeworthy:<name>) in this session since the last compaction. The transcript is read
back to its last compact_boundary. A subagent opens only what its brief names, so its actions pass, except starting an agent,
which it checks in its own transcript. Read-only actions pass; a gated action whose transcript can't be read is blocked, as
nothing shows which skills are open."""
import json, os, re, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import failclosed
from shellcmd import segments, prog, script, opt, api_call, git_argv, rlines, transcript, by_agent, written_files, ssh_remote, in_place, operands, reads_stdin, _nested, git_globals, Seg, SHELLS, Unknown, Where

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
WRITE = ('post', 'writing')
# The one table of actions and the skills they need. Every skill named here is a row of always-on.md, and every row
# no action can be told by is in UNGATED; tests/hooks.sh fails when the two disagree.
ACTIONS = {
    'gh-watch-start':        ('task',),                     # task step 5, the first command of a GitHub task
    'gh pr create':          ('task', 'pull-request') + WRITE,  # pull-request step 7
    'gh pr edit':            ('pull-request',) + WRITE,     # pull-request step 10
    'gh pr ready':           ('pull-request', 'merging'),   # merging step 3
    'gh pr merge':           ('merging',),                  # merging step 4
    'git push':              ('merging',),                  # merging step 1; a collaboration push also needs scope.md (pre-bash-guard)
    'gh issue create':       ('task', 'open-issue') + WRITE,  # open-issue step 4
    'gh pr review':          ('review',) + WRITE,           # review step 4
    'a post in a thread':    WRITE,                         # comments, replies, body edits, gh api writes
    'thread-context':        ('post',),                     # post step 1
    'post-lint reply':       ('reply',) + WRITE,            # --kind reply or inline
    'post-lint proposal':    ('design',) + WRITE,           # design step 8
    'post-lint wip':         ('design',) + WRITE,           # design §WIP comment
    'post-lint pr':          ('pull-request',) + WRITE,
    'post-lint title':       ('pull-request',) + WRITE,     # pull-request step 7
    'post-lint issue':       ('open-issue',) + WRITE,
    'post-lint plan':        ('design',) + WRITE,           # a design plan posted as an issue
    'post-lint tracker':     ('task',) + WRITE,             # task step 7
    'gate-pass':             WRITE,
    'an upload':             ('evidence',),                 # a gh command with --attach, evidence step 5
    'pr-steps approach':     ('pull-request',),
    'pr-steps verify':       ('converge',),
    'pr-steps reverify':     ('converge',),
    'pr-steps shape':        ('converge',),
    'pr-steps fresh':        ('converge',),
    'pr-steps gates':        ('converge',),
    'starting an agent':     ('delegate',),
    'editing a brief or prompt file': ('delegate',),
    'editing a skill or rules file':  ('rules',),
    'editing code':          ('code',),                     # an edit or command writing a source file, here, over ssh or in a container or guest
}
TEXT = ('--body', '-b', '--body-file', '-F', '--title', '-t')  # an issue edit that changes what a person reads
# A source file by its name alone, as a path on another host can be told by nothing else; drafts, notes and logs aren't.
# report.py's _NON_SRC_EXT differs on purpose: it tells a cited file:line in prose, where an .html is no source to cite
SOURCE = r'\.(py|ipynb|[cm]?[jt]sx?|sh|bash|zsh|rs|go|java|kt|rb|php|c|h|cc|cpp|hpp|cs|swift|lua|pl|sql|vue|svelte|astro|html?|css|scss|sass|less)'
CODE, NAMES_CODE = re.compile(SOURCE + '$'), re.compile(r'[\w*-]' + SOURCE + r'(?!\.?\w)')  # not a host (x.ts.net) or a backup (x.py.bak)
# Programs that change the files a command names: these, perl -i, git apply or am, and an interpreter given its script inline (INLINE) or on stdin;
# sed -i and tee are judged by the files written_files reports, as their words and input name other files too
WRITERS = {'cp', 'mv', 'install', 'scp', 'rsync', 'dd', 'patch'}
COPIES = {('docker', 'cp'), ('pct', 'push'), ('kubectl', 'cp')}  # a copy into a container or guest
INLINE = {'python': r'-\w*c', 'node': r'-e|--eval|-p|--print', 'bun': r'-e|--eval', 'deno': r'eval', 'ruby': r'-\w*e', 'perl': r'-\w*[eE]', 'php': r'-r'}
UNGATED = {'finality', 'docs'}  # finality is checked by what it leaves (pre-bash-guard: pr-steps finality's plan) and its agents need delegate; no tool call tells docs apart


def rows():
    """{skill: its When cell} from always-on.md's table."""
    try:
        text = open(os.path.join(ROOT, 'always-on.md')).read()
    except OSError:
        return {}
    return {m.group(2): m.group(1) for m in re.finditer(r'^\|\s*(.+?)\s*\|\s*`mergeworthy:([\w-]+)`\s*\|', text, re.M)}


def exec_cmd(t):
    """The argv a container or guest runs for t (after prog): `docker|podman exec|run [options] <container or image> <command...>`,
    `docker compose exec [options] <service> <command...>`, `pct exec <id> -- <command...>`, `qm guest exec <vmid> -- <command...>`,
    `kubectl exec ... -- <command...>`; [] else."""
    name = os.path.basename(t[0]) if t else ''
    if name in ('pct', 'kubectl') and t[1:2] == ['exec'] or name == 'qm' and t[1:3] == ['guest', 'exec']:
        return t[t.index('--') + 1:] if '--' in t else []
    if name == 'docker' and t[1:3] == ['compose', 'exec']:
        i = 3
    elif name in ('docker', 'podman') and t[1:2] in (['exec'], ['run']):
        i = 2
    else:
        return []
    while i < len(t) and t[i].startswith('-'):
        i += 2 if re.fullmatch(r'-[euwvplhm]|--(?!(rm|init|privileged|interactive|tty|detach|read-only)$)[\w-]+', t[i]) else 1
    return t[i + 1:]


def changes(t, fed):
    """Argv t (after prog), fed the text fed (a heredoc or what is piped into it), is a program that changes files (WRITERS); an interpreter
    running a script file it names (`python3 x.py`) is not one."""
    name, a = (os.path.basename(t[0]), t[1:]) if t else ('', [])
    ops = operands(a)
    if name == 'perl' and in_place(a):
        return True
    if (lang := re.sub(r'[\d.]+$', '', name)) in INLINE:
        return any(re.fullmatch(INLINE[lang], x) for x in ops) or '-' in ops or bool(fed) and all(x.startswith('-') for x in ops)
    return name in WRITERS or (name, a[0] if a else '') in COPIES or name == 'git' and t[1 + len(git_globals(t)):][:1] in (['apply'], ['am'])


def edits(s, fed, names):
    """Simple command s, fed the text fed, writes a source file: one is among its written files (names gives the names each word may be), or it changes files
    and names one in its words, heredoc or what it is fed. The script a shell is given (-c, or fed on stdin) and what ssh or exec_cmd runs are
    judged command by command, fed what they are fed."""
    t, fed = prog(s), '\n'.join(x for x in (s.heredoc, fed) if x)
    if any(CODE.search(v) for x in written_files(t) for v in names(x)):
        return True
    if t and os.path.basename(t[0]) in SHELLS:
        c = _nested(t)
        return any_edits(segments(c), fed) if c is not None else reads_stdin(t) and any_edits(segments(fed), '')
    if remote := ssh_remote(t) or ([Seg(d)] if (d := exec_cmd(t)) else []):
        return any_edits(remote, fed)
    return changes(t, fed) and bool(NAMES_CODE.search(' '.join([*t, fed])))


def any_edits(segs, fed):
    """Whether one of segs, a script's commands, edits() a source file, each fed fed and what the one before pipes into it."""
    piped = ''
    for s in segs:
        if edits(s, '\n'.join(x for x in (fed, piped) if x), lambda x: (x,)):
            return True
        piped = (s.heredoc or ' '.join(prog(s)[1:])) if s.piped else ''
    return False


def bash_actions(cmd, cwd='.'):
    out, where, edit, piped = [], Where(cwd), False, ''
    for s in where.walk(segments(cmd)):
        edit = edit or edits(s, piped, lambda x: (where.expand(x),) if isinstance(v := where.values(x), Unknown) else v)
        piped = (s.heredoc or ' '.join(prog(s)[1:])) if s.piped else ''  # what s writes into the next command's stdin
        t = script(prog(s))
        name = os.path.basename(t[0]) if t else ''
        a = t[1:]
        if '--help' in a or '-h' in a:
            continue
        if name == 'gh' and opt(a, ['--attach']):
            out.append('an upload')
        if name == 'git':
            _, _, sub, rest = git_argv(t, where)
            if sub == 'push' and not {'--dry-run', '-n'} & set(rest):
                out.append('git push')
        elif name == 'gh' and len(a) >= 2 and a[0] in ('pr', 'issue'):
            sub, rest = a[1], a[2:]
            text = bool(opt(rest, list(TEXT)))
            if a[0] == 'pr' and sub in ('create', 'edit', 'merge'):
                out.append(f'gh pr {sub}')
            elif a[0] == 'pr' and sub == 'ready' and '--undo' not in rest:
                out.append('gh pr ready')
            elif a[0] == 'issue' and sub == 'create':
                out.append('gh issue create')
            elif a[0] == 'pr' and sub == 'review':
                out.append('gh pr review')
            elif sub == 'comment' or (sub == 'edit' and text) or (sub == 'close' and opt(rest, ['--comment', '-c'])):
                out.append('a post in a thread')
        elif name == 'gh' and a[:1] == ['api']:
            method, ep, fields, inputs, posts = api_call(a[1:], where.dir or None)
            if not posts:
                continue
            if ep == 'graphql':
                out.append('a post in a thread')
            elif re.fullmatch(r'/?repos/[\w.-]+/[\w.-]+/issues', ep) and method == 'POST':
                out.append('gh issue create')
            elif re.fullmatch(r'/?repos/[\w.-]+/[\w.-]+/pulls', ep) and method == 'POST':
                out.append('gh pr create')
            elif re.fullmatch(r'/?repos/[\w.-]+/[\w.-]+/(issues|pulls)(/.*)?', ep):
                out.append('a post in a thread')
        elif name == 'post-lint':
            kind = (opt(a, ['--kind']) or ['reply'])[-1]
            out.append(f'post-lint {kind}' if f'post-lint {kind}' in ACTIONS else 'post-lint reply')  # inline and a missing --kind: reply
        elif name in ('gate-pass', 'gh-watch-start'):
            out.append(name)
        elif name == 'discussion-post':
            out.append('a post in a thread')
        elif name == 'thread-context' and not {'--latest', '--verify', '--ref', '--items'} & set(a):
            out.append(name)
        elif name == 'pr-steps' and a and f'pr-steps {a[0]}' in ACTIONS:
            out.append(f'pr-steps {a[0]}')
        elif (name == 'codex' and a[:1] == ['exec']) or (name == 'claude' and {'-p', '--print'} & set(a)):
            out.append('starting an agent')
    if edit:
        out.append('editing code')
    return out


def actions(d):
    tool, ti = d.get('tool_name', ''), d.get('tool_input') or {}
    if tool == 'Bash':
        return bash_actions(ti.get('command', ''), d.get('cwd') or '.')
    if tool in ('Agent', 'Task') or re.search(r'(delegate_task|t3_thread_launch|create_threads)$', tool):
        return ['starting an agent']
    path = str(ti.get('file_path') or ti.get('notebook_path') or '')
    parts = os.path.normpath(path).split(os.sep) if path else []
    if parts and ('skills' in parts[:-1] or parts[-1] in ('AGENTS.md', 'CLAUDE.md', 'always-on.md')):
        return ['editing a skill or rules file']
    if parts and re.search(r'(^|[-_.])(prompt|brief)s?([-_.]|$)', parts[-1], re.I):
        return ['editing a brief or prompt file']
    return ['editing code'] if parts and CODE.search(parts[-1]) else []


# A session still on the old skill catalog can open only the old skills: an old name it opened satisfies the new skill
# that took over its steps. session-start records the catalog each session loaded; no record means the session
# started before this version was installed.
OLD_NAMES = {'task': {'core'}, 'post': {'github-threads'}, 'reply': {'github-threads'}, 'design': {'design-loop'},
             'delegate': {'delegating'}, 'rules': {'delegating'}}


def old_catalog(session_id):
    try:
        return open(os.path.expanduser(f'~/.mergeworthy/sessions/{session_id}')).read().split()[1] != 'graph'
    except OSError:
        return True
    except IndexError:
        return False


def opened(path):
    """Skills opened since the transcript's last compaction: Skill tool calls, /<skill> launches, and the skills the harness
    re-attaches whole right after a compaction (an invoked_skills attachment; one cut "for compaction" doesn't count)."""
    names = set()
    for l in rlines(path):
        if not any(k in l for k in (b'compact_boundary', b'isCompactSummary', b'"Skill"', b'<command-name>', b'"invoked_skills"')):
            continue
        try:
            e = json.loads(l)
        except ValueError:
            continue
        if e.get('subtype') == 'compact_boundary' or e.get('isCompactSummary'):
            break
        a = e.get('attachment') if isinstance(e.get('attachment'), dict) else {}
        if a.get('type') == 'invoked_skills':
            names |= {str(k.get('name', '')) for k in a.get('skills') or [] if isinstance(k, dict)
                      and 'truncated for compaction' not in str(k.get('content', ''))[-300:]}
        content = (e.get('message') or {}).get('content') if isinstance(e.get('message'), dict) else None
        if e.get('type') == 'assistant' and isinstance(content, list):
            names |= {str((b.get('input') or {}).get('skill', '')) for b in content
                      if isinstance(b, dict) and b.get('type') == 'tool_use' and b.get('name') == 'Skill'}
        elif e.get('type') == 'user':
            text = content if isinstance(content, str) else ' '.join(b.get('text', '') for b in content or [] if isinstance(b, dict))
            names |= set(re.findall(r'<command-name>/([\w:-]+)</command-name>', text))
    return {n.split(':', 1)[1] if n.startswith('mergeworthy:') else n for n in names if ':' not in n or n.startswith('mergeworthy:')}


def skill_path(name):
    """Readable SKILL.md path outside Antigravity's protected config/plugins/ tree."""
    cur = os.path.expanduser(f'~/.mergeworthy/current/skills/{name}/SKILL.md')
    own = os.path.join(ROOT, 'skills', name, 'SKILL.md')
    return cur if os.path.realpath(cur) == os.path.realpath(own) else own


def main():
    d = json.load(sys.stdin)
    acts = actions(d)
    if acts and by_agent(d):
        acts = [a for a in acts if a == 'starting an agent']
    if not acts:
        return 0
    path = transcript(d)
    if not path:
        sys.stderr.write(f"BLOCKED by pre-skill-gate: this session's transcript ({d.get('agent_transcript_path') or d.get('transcript_path') or 'none given'}) "
                         f"can't be read, so whether the skills for {' and '.join(dict.fromkeys(acts))} are open can't be checked. Retry once; if it "
                         "fails again, tell the user and do other work meanwhile.\n")
        return 2
    have = opened(path)
    if have & set().union(*OLD_NAMES.values()) and old_catalog(d.get('session_id') or ''):
        have |= {new for new, old in OLD_NAMES.items() if have & old}
    need = {}
    for a in acts:
        for s in ACTIONS[a]:
            if s not in have:
                need.setdefault(s, []).append(a)
    if not need:
        return 0
    when = rows()
    if os.environ.get('MERGEWORTHY_HOST') == 'antigravity':
        lines = '\n'.join(f"- mergeworthy:{s}, for {' and '.join(dict.fromkeys(a))} (read {skill_path(s)}): {when.get(s, '')}" for s, a in need.items())
        how = "read_file on each path below (whole file, no line range; never the config/plugins/ path in Available skills, which Antigravity's config boundary blocks)"
    else:
        lines = '\n'.join(f"- mergeworthy:{s}, for {' and '.join(dict.fromkeys(a))}: {when.get(s, '')}" for s, a in need.items())
        how = "the Skill tool"
    sys.stderr.write(f"BLOCKED by pre-skill-gate: always-on rule 1, run the skill, don't recall it. Open each of these with {how} "
                     f"(not opened since this session's last compaction), put its steps in your todo list and run them, then retry:\n{lines}\n")
    return 2


if __name__ == '__main__':
    sys.exit(main())
