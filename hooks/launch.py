#!/usr/bin/env python3
"""A launch (Agent, Task, delegate_task, t3_thread_launch) parsed once: what the hook reads of its input (Request), and its
brief, what the agent is told (the launch's own text plus each file it executes: one it says to follow, execute or do, or whose
path names it a brief, ticket or prompt; never an installed skill or a project file), the checkouts its brief names, those it
says it works in, the work folder it serves and the linked worktrees it may change."""
import functools, hashlib, json, os, re
import change
from shellcmd import transcript
from t3_tasks import driver, here, under_t3
from work_folder import git_top, task_of

MW = os.path.abspath(os.path.expanduser('~/.mergeworthy')) + os.sep
READ_ONLY = (MW + 'current' + os.sep, MW + 'projects' + os.sep)
MD = r'(?<![\w.~/-])(~?/[^\s`\'"]+\.md)\b'
PATH = r'~?/[^\s`\'"()<>,;]+'
CLAUSE = r'[.;!?,]\s+|\n'  # what separates clauses
# an implementer brief's `Approach: <abs path of approach.md>` (delegate/implementer.md): the path in one of groups 1-4, the rest of the line in 5
APPROACH = re.compile(r'''^[ \t>*-]*Approach:\s*(?:`([^`\n]+?\.md)`|"([^"\n]+?\.md)"|'([^'\n]+?\.md)'|(\S+\.md)\b)(.*)$''', re.M)


def obj(v):
    """A dict, or a JSON-encoded dict string (as Antigravity occasionally serializes nested tool arguments), else {}."""
    if isinstance(v, dict): return v
    if isinstance(v, str):
        try: d = json.loads(v)
        except ValueError: return {}
        return d if isinstance(d, dict) else {}
    return {}


def text_of(ti):
    """The launch's own text: every field of the tool input an agent reads."""
    ti = obj(ti)
    return '\n'.join(str(ti.get(k) or '') for k in ('prompt', 'task', 'message', 'description', 'title', 'workspaceStrategy'))


def path_set(t):
    return {q for p in re.findall(f'({PATH})', t) if (q := os.path.expanduser(p.rstrip('/.,:')))}


def bound(text, verbs):
    """The first path after one of verbs in the same clause, at most four words between them, quoted or not
    (`Follow <p> exactly`, `Read and do the brief at <p>`), or the path the clause says to read and then to <verb> (`Read <p>
    and follow it`, `read <p> and follow its steps`); a verb elsewhere in the sentence, or one a negation comes right before,
    a word between allowed (`Do not edit <p>`, `never ever follow <p>`, `Read <p> and don't follow it`), binds nothing."""
    quote, neg = '[`\'"(<]*', r"\b(?:not|never|no|don['’]t|doesn['’]t)\s+(?:\S+\s+)?$"
    lead = lambda v: rf'\b(?:{v})\b(?!\s+not\b)(?:\s+(?!{quote}~?/)\S+){{0,4}}\s+{quote}({PATH})'
    said = set()
    for c in re.split(CLAUSE, text):
        said |= {m[1] for m in re.finditer(rf'(?={lead(verbs)})', c, re.I) if not re.search(neg, c[:m.start()], re.I)}
        for m in re.finditer(lead('read'), c, re.I):
            then = re.search(rf'\b(?:{verbs})\s+(?:it|its steps|them)\b', c[m.end():], re.I)
            if then and not re.search(neg, c[:m.start()], re.I) and not re.search(neg, c[m.end():m.end() + then.start()], re.I):
                said.add(m[1])
    return {os.path.abspath(os.path.expanduser(p.rstrip('/.,:'))) for p in said}


def cited(text):
    """The paths in a clause that negates something or calls them background (`Do not follow <p>`, `Background: <p>`, `Read <p> for context`);
    a word inside a path (`context-menu.prompt.md`) says neither."""
    aside = r"\b(?:not|never|don['’]t|background|context|reference)\b"
    return {os.path.abspath(p) for c in re.split(CLAUSE, text) if re.search(aside, re.sub(PATH, '', c), re.I) for p in path_set(c)}


def checkouts(paths):
    """The checkouts holding paths, outside the installed plugin."""
    return sorted({git_top(os.path.realpath(p)) for p in paths
                   if not p.startswith('//') and not (os.path.abspath(p) + os.sep).startswith(MW + 'current' + os.sep)} - {None})


def own_path(f):
    """f below the checkout or work folder holding it, else its name: a checkout's own files are no brief by their folder's name."""
    base = git_top(f) or task_of(f)
    return os.path.relpath(f, base) if base else os.path.basename(f)


class Request:
    """What the hook reads of a launch's hook input, whichever tool made it (its PostToolUse call's adds the response)."""
    def __init__(self, d):
        d = obj(d)
        ti = obj(d.get('tool_input'))
        self.tool, self.t3, self.text = d.get('tool_name'), under_t3(), text_of(ti)
        self.task = str(ti.get('task') or ti.get('prompt') or '')  # delegate_task's task, the Agent tool's prompt
        self.description = str(ti.get('description') or '')
        self.title = str(ti.get('title') or self.description).strip()  # the Agent tool names its launch by its description
        self.client_id = str(ti.get('clientRequestId') or '')
        self.round_name = (self.client_id or self.description).strip()
        self.replay = self.client_id and f'{self.client_id} {hashlib.sha256(json.dumps(ti, sort_keys=True).encode()).hexdigest()[:16]}'  # this exact request
        self.role, self.background = ti.get('role') if isinstance(ti.get('role'), str) else None, ti.get('run_in_background') is not False
        target = obj(ti.get('target'))
        self.model = str(target.get('model') or '')
        self.instance = str(target.get('providerInstanceId') or '')  # the T3 provider instance delegate_task's target names
        self.kind = k = target.get('driverKind') if isinstance(target.get('driverKind'), str) else None
        self.providers = {p for p in (self.instance, k) if p}
        self.environment = target.get('environmentId') if isinstance(target.get('environmentId'), str) else None  # the linked T3 environment it runs in, if not this one
        self.here = here(self.environment)  # it runs on this machine, whose T3 session list the instance check reads
        # the driver it runs on: the driverKind it names (T3 refuses an instance running another), else here the named instance's
        # newest session's, else None; the provider checks take an instance no driver is known for as its id's, a built-in one's
        self.driver = k or (driver(self.instance) if self.instance and self.here else None)
        self.drivers = {self.driver or self.instance} - {None, ''}
        # the Agent tool's `effort`, delegate_task's target.options or t3_thread_launch's modelSelection.options, as a list of
        # {id, value} or an object, `effort`, `reasoningEffort` or Antigravity's `thought_level`
        opts = (target or obj(ti.get('modelSelection'))).get('options')
        if isinstance(opts, str):
            try: opts = json.loads(opts)
            except ValueError: opts = {}
        opts = {o['id']: o.get('value') for o in opts if isinstance(o, dict) and isinstance(o.get('id'), str)} if isinstance(opts, list) else (opts if isinstance(opts, dict) else {})
        self.effort = ti.get('effort') or opts.get('effort') or opts.get('reasoningEffort') or opts.get('thought_level')
        self.session, self.transcript, self.cwd = d.get('session_id'), d.get('transcript_path'), d.get('cwd') or ''
        self.caller = transcript(d)  # the transcript of the session or subagent making the call
        # a call that failed (PostToolUseFailure, as T3 returns a refused launch: an MCP error) has its error instead of a response
        self.tool_use_id, self.response = d.get('tool_use_id'), d.get('tool_response') or d.get('error')
        self.failed = d.get('hook_event_name') == 'PostToolUseFailure'
        self.fresh_copy = ti.get('isolation') == 'worktree'  # T3 or Claude Code gives the agent a checkout of its own


class Brief:
    def __init__(self, text, cwd=''):
        self.text = text
        md = lambda s: {os.path.abspath(os.path.expanduser(m)) for m in re.findall(MD, s)}
        said = bound(text, 'follow|execute|do')
        named = sorted(md(text))
        self.files = [f for f in named if os.path.isfile(f) and not f.startswith(READ_ONLY)
                      and (f in said or re.search(r'brief|ticket|prompt', own_path(f)))]
        # its brief: the files it says to follow, else the one brief it names other than as background
        briefs = [f for f in self.files if f not in cited(text)]
        told = [f for f in self.files if f in said] or (briefs if len(briefs) == 1 else [])
        # the work folder it serves: the one holding its brief, else (none, or several) the launcher's, or None
        folders = {task_of(f) for f in told} - {None}
        self.folder = folders.pop() if len(folders) == 1 else task_of(cwd or '/')
        # the job's key: the files it names outside ~/.mergeworthy (no project file, installed skill or work folder file is a ticket)
        self.tickets = [f for f in named if not f.startswith(MW)]
        body = {f: open(f, errors='replace').read() for f in self.files}
        self.brief = '\n'.join([text, *body.values()])
        self.instructions = '\n'.join([text, *(body[f] for f in told)])  # what it is told to do
        self.paths = path_set(self.brief)
        self.checkouts = checkouts(self.paths)
        # where the change goes (`work only in <p>`, `implement the fix in <p>`), not a checkout it names for reference
        self.targets = checkouts(bound(self.brief, r'implement|work|edit|build|fix|in the checkout'))
        self.worktrees = [c for c in self.checkouts if os.path.isfile(os.path.join(c, '.git'))]
        self.approach = APPROACH.search(self.instructions)

    @functools.cached_property
    def changes(self):
        """{checkout its brief names: the change that checkout works on}."""
        return {top: c for top in self.checkouts if (c := change.bound_change(top))}

    @functools.cached_property
    def change(self):
        """The change whose newest approach its `Approach:` line names, or ''."""
        m = self.approach
        return change.change_of(m[1] or m[2] or m[3] or m[4], self.changes.values()) if m else ''

    @functools.cached_property
    def writes(self):
        """The linked worktrees its brief names that work on the change it builds."""
        return [w for w in self.worktrees if self.change and self.changes.get(w) == self.change]


def parse(ti):
    return Brief(text_of(ti))
