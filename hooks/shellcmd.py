"""Shell command parsing and transcript reading shared by the hooks (pre-bash-guard, pre-design-gate, pre-skill-gate,
post-bash-register, stop-lint).
parse() reads a command with mvdan/sh, bash's syntax as shfmt parses it (hooks/requirements.txt, installed on first use into
~/.mergeworthy/pydeps): every simple command it runs, in substitutions, heredocs a shell reads, `bash -c` and `eval` too. A
command that doesn't parse, or a parser that can't be installed, yields the command's words split roughly, with the error,
so a hook checks what it can and blocks a guarded verb it can't check."""
import collections, fnmatch, functools, glob, hashlib, itertools, json, os, re, subprocess, sys
import work_folder
from hook_input import rlines, by_agent  # re-exported: the hooks import them from here


def folder(path):
    """path when it is a folder, else its nearest existing parent (a new file's folder may not exist yet)."""
    return next(p for p in work_folder.ancestors(os.path.realpath(path)) if os.path.isdir(p))


SHELLS = ('bash', 'sh', 'zsh', 'dash', 'ksh', 'fish')
REQUIREMENTS = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'requirements.txt')


def _deps():
    """The folder holding the pinned parser, installed on first use with uv, else pip, one install at a time. After a failed
    install its error is raised again at once for 5 minutes, then the install is retried."""
    import fcntl, shutil, tempfile, time
    base = os.environ.get('MERGEWORTHY_PYDEPS') or os.path.expanduser('~/.mergeworthy/pydeps')
    target = os.path.join(base, hashlib.sha256(open(REQUIREMENTS, 'rb').read()).hexdigest()[:16])
    if os.path.isdir(target):
        return target
    os.makedirs(base, exist_ok=True)
    with open(os.path.join(base, '.lock'), 'w') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        failed = target + '.failed'
        if os.path.isdir(target):
            return target
        if os.path.exists(failed) and time.time() - os.path.getmtime(failed) < 300:
            raise RuntimeError(open(failed).read())
        uv = shutil.which('uv') or next((p for p in map(os.path.expanduser, ('~/.local/bin/uv', '~/.cargo/bin/uv')) if os.access(p, os.X_OK)), None)
        tmp = tempfile.mkdtemp(dir=base)
        cmd = ([uv, 'pip', 'install', '--python', sys.executable] if uv else [sys.executable, '-m', 'pip', 'install']) + \
              ['--quiet', '--only-binary', ':all:', '--require-hashes', '--target', tmp, '-r', REQUIREMENTS]
        try: r = subprocess.run(cmd, capture_output=True, text=True, timeout=240)
        except (OSError, subprocess.TimeoutExpired) as e: r = subprocess.CompletedProcess(cmd, 1, '', str(e))
        if r.returncode:
            shutil.rmtree(tmp, ignore_errors=True)
            open(failed, 'w').write(f"its install failed ({(r.stderr or r.stdout).strip()[-300:]}); install uv (https://docs.astral.sh/uv/) "
                                    f"or pip, or run `{' '.join(cmd).replace(tmp, target)}`, then retry")
            raise RuntimeError(open(failed).read())
        os.rename(tmp, target)
    return target


MARK = re.compile('\x01(\\d+)\x02')  # in a child shell's script (_marked), an expansion its parent does first
_outer = {}  # each mark: the part (Word.parts) it stands for, and that part as written
SOURCE = re.compile(r'[^\w./+@%:=,-]')  # in a value a parent puts in a script, anything but plain path text: the child shell may read it as syntax


def _unmarked(text):
    return MARK.sub(lambda m: _outer[int(m[1])][1], text)


def _src(n, src):
    return _unmarked(src[n['Pos']['Offset']:n['End']['Offset']].decode(errors='replace'))


class Word(str):
    """A word as bash passes it (_word), with parts, each a tuple its kind leads: ('lit', text), where a $ is literal, ('var', name), ('exp', name, op, its word),
    ('repl', name, all, pattern, replacement), ('sub', each pipeline stage's argv, None when it's anything else), ('piece',), a number, ('opaque',), or ('outer', part), a part of the
    script word its child shell reads, which the parent expanded first (_marked).
    written: each part's text, expansions as written; bare: its literal text outside quotes, where bash reads braces and globs; splits: whether an
    expansion stands outside double quotes; quoted: whether a part is quoted or escaped, which bash doesn't split."""
    def __new__(cls, written, parts, bare='', splits=False, quoted=False):
        w = super().__new__(cls, ''.join(written))
        w.written, w.parts, w.bare, w.splits, w.quoted = tuple(written), tuple(parts), bare, splits, quoted
        return w

    def __getitem__(self, i):
        """w[n:] is the word past its first n characters, with its parts (an option's value, `--body-file=$F`); any other index is text."""
        if not isinstance(i, slice) or i.stop is not None or i.step is not None or not i.start or i.start < 0:
            return super().__getitem__(i)
        n, written, parts = i.start, [], []
        for text, part in zip(self.written, self.parts):
            if n < len(text):
                written.append(text[n:])
                parts.append(part if not n else ('lit', text[n:]) if part[0] == 'lit' else ('opaque',))
            n = max(n - len(text), 0)
        return Word(written, parts, self.bare, self.splits, self.quoted)


def _plain(text):
    """text as a Word, for text no parser split (a command that doesn't parse): an expansion in it can't be read."""
    return text if isinstance(text, Word) else Word([text], [('opaque',) if re.search(r'[$`]', text) else ('lit', text)])


def _stages(s, src):
    """The argv of each stage of the statement s, a plain pipeline with no redirect but 2>/dev/null, which leaves its output as it is; None for anything else."""
    c = s.get('Cmd') or {}
    quiet = lambda r: (r.get('N') or {}).get('Value') == '2' and r['Op'] == '>' and _word(r.get('Word') or {}, src).parts == (('lit', '/dev/null'),)
    if not all(map(quiet, s.get('Redirs') or [])) or s.get('Negated') or s.get('Background'):
        return None
    if c.get('Type') == 'CallExpr' and not c.get('Assigns'):
        return [[_word(a, src) for a in c.get('Args') or []]]
    if c.get('Type') != 'BinaryCmd' or c.get('Op') != '|':
        return None
    x, y = _stages(c['X'], src), _stages(c['Y'], src)
    return x + y if x and y else None


def _expansion(p, src):
    """The part (Word.parts) of an expansion's node."""
    t, name = p.get('Type'), (p.get('Param') or {}).get('Value')
    if t == 'ArithmExp' or t == 'ParamExp' and p.get('Length'):
        return ('piece',)
    if t == 'CmdSubst' and not p.get('Backquotes'):
        stmts = p.get('Stmts') or []
        return ('sub', _stages(stmts[0], src) if len(stmts) == 1 else None)
    if t != 'ParamExp' or not name or any(p.get(k) for k in ('Excl', 'Width', 'Index', 'Slice', 'Names')):
        return ('opaque',)
    if e := p.get('Exp'):
        return ('exp', name, e['Op'], _word(e.get('Word') or {}, src))
    if r := p.get('Repl'):
        return ('repl', name, bool(r.get('All')), _word(r.get('Orig') or {}, src), _word(r.get('With') or {}, src))
    return ('var', name)


def _word(w, src):
    """A word as bash passes it: quotes and escapes removed; expansions and substitutions as written."""
    out, parts, bare, splits, quoted = [], [], '', False, False
    def add(text, part=None):
        for i, x in enumerate([text] if part else MARK.split(text)):
            out.append(_outer[int(x)][1] if i % 2 else x)
            parts.append(part or (('outer', _outer[int(x)][0]) if i % 2 else ('lit', x)))
    for p in w.get('Parts') or []:
        t, v = p.get('Type'), p.get('Value', '')
        if t == 'Lit':
            bare, quoted, splits = bare + v, quoted or '\\' in v, splits or MARK.search(v) is not None  # its child shell splits what its parent put in
            add(re.sub(r'\\(.)', r'\1', v.replace('\\\n', ''), flags=re.S))
        elif t == 'SglQuoted':
            quoted = True
            add(v.encode('latin-1', 'backslashreplace').decode('unicode_escape', 'replace') if p.get('Dollar') else v)
        elif t == 'DblQuoted':
            quoted = True
            for x in p.get('Parts') or []:
                if x.get('Type') == 'Lit': add(re.sub(r'\\([$`"\\])', r'\1', x.get('Value', '').replace('\\\n', '')))
                else: add(_src(x, src), _expansion(x, src))
        else:
            splits = True
            add(_src(p, src), _expansion(p, src))
    return Word(out, parts, bare, splits, quoted)


def _assign(a, src):
    if a.get('Naked'):
        return a['Name']['Value'] if a.get('Name') else _word(a['Value'], src)
    name = a['Name']['Value'] + '='
    if a.get('Array'):
        return Word([name, _src(a['Array'], src)], [('lit', name), ('opaque',)])
    w = _word(a.get('Value') or {}, src)
    return Word([name, *w.written], [('lit', name), *w.parts])


# The kinds of scope a command runs in (Seg.scopes): a cd in an isolating one never reaches what follows it (Where)
ISOLATING, CONDITIONAL, LOOP = 'isolating', 'conditional', 'loop'
_ids = itertools.count()
STDIN, CHILD = '<<', '-c'


def _scope(kind, name='', items=()):
    """A new scope of kind, for Seg.scopes; name: the function whose body it is, a for loop's variable, CHILD for the script a child
    shell runs (`bash -c`), which gets none of the line's unexported variables, so it starts with them unknown, or STDIN for the script
    a shell reads from a heredoc or <<<, which may run after later commands of the line moved, so it starts knowing nothing; items: the
    words the loop's variable takes, or a child shell's $0 and arguments (None where they can't be told)."""
    return ((next(_ids), kind, name, items),)


class Seg(list):
    """A simple command's argv; scopes: the (id, kind, function name) of each scope it runs in, outermost first, for Where; loop: whether it
    runs inside a while or until loop; sets, sets_any: the names it sets where Where can't follow, and whether it may set any (_effects), which
    Where takes from then on; after: each statement that exited 0 if this
    one runs at all, being before it in a chain of && (_passed); stmt: the statement it runs as, for after to name; piped: whether its output
    goes into a pipe, which also hides its exit; heredoc: the text of the heredocs it reads; around: the commands whose script it is in, the
    outermost first."""
    scopes, loop, sets, sets_any, after, stmt, piped, heredoc, around = (), False, frozenset(), False, (), None, False, '', ()


def _seg(argv, scopes=(), loop=False, after=(), stmt=None, piped=False):
    s = Seg(map(_plain, argv))
    s.scopes, s.loop, s.after, s.stmt, s.piped = scopes, loop, after, stmt, piped
    return s


def _kind(x, k):
    """The kind of scope node x's child k runs in of its own, or None when it runs in x's."""
    t = x.get('Type')
    if t in ('Subshell', 'CmdSubst', 'ProcSubst', 'CoprocClause') or k == 'Cmd' and x.get('Background') or t == 'BinaryCmd' and x.get('Op') in ('|', '|&'):
        return ISOLATING
    if t in ('WhileClause', 'ForClause'):
        return LOOP
    if t == 'FuncDecl' or 'Cond' in x and 'Then' in x or 'Patterns' in x and k == 'Stmts' or k == 'Cmd' and x.get('Negated') or t == 'BinaryCmd' and x.get('Op') == '||' and k == 'Y':
        return CONDITIONAL
    return None


def _arm(x, k, arms, src):
    """The items of the branch scope node x's child k runs in, for one of the arms of an if or case, which Where starts each where the first did:
    (the if or case, how many arms it has when one of them always runs, else None); for the right side of a ||, also the statements of its left
    side whose failure runs it (_passed), which Where starts it where those started; () for any other branch. arms: each case arm's, by its id."""
    if x.get('Op') == '||' and k == 'Y':
        return (id(x), None, _passed(x['X'], src))
    return (id(x), 2 if x.get('Else') else None) if k in ('Then', 'Else') and 'Cond' in x else arms.get(id(x), ())


SETTERS = ('read', 'mapfile', 'readarray', 'unset', 'getopts', 'wait')  # builtins that set the variables they name (printf: -v's)
DECLARING = ('export', 'readonly', 'declare', 'typeset', 'local')  # `D=x export D` keeps D=x
PARAMS = tuple('123456789')
ASSIGNS = ('=', '+=', '-=', '*=', '/=', '%=', '<<=', '>>=', '&=', '^=', '|=', '++', '--')


def _name(w):
    """The variable a word names, its identifier prefix (`D=x`, `D[0]` -> D), or None for a word that names none (-r, 5)."""
    m = re.match(r'[A-Za-z_]\w*', w)
    return m and m[0]


def _written(w):
    """Whether bash passes word w as it is written: no expansion, brace, glob or tilde."""
    return all(p[0] == 'lit' for p in w.parts) and not re.search(r'[{*?[~]', w.bare)


def _printf_sets(argv):
    """(the variables a printf argv sets: its -v's before the format, also written -vNAME, from `--` or the format on words being data; whether
    its format assigns the words after it through %n: True for a written-out format holding one, None for a format not written out)."""
    names, i = set(), 1
    while i < len(argv) - 1 and argv[i][:2] == '-v':
        names.add(_name(argv[i + 1] if argv[i] == '-v' else argv[i][2:]))
        i += 2 if argv[i] == '-v' else 1
    fmt = argv[i + (argv[i:i + 1] == ['--']):][:1]
    if not fmt:
        return names, False
    return names, bool(re.search(r"(?<!%)(?:%%)*%[-+ #0'\d.*]*[hlLqjzt]*n", fmt[0])) if _written(fmt[0]) else None  # %% is no conversion


def _effects(tree, src):
    """What each statement sets where Where's walk can't follow, by its id: (the names, whether it may set any), read from its syntax. A name is set
    so when assigned other than by a command of only `NAME=value` words, or those after export, readonly, declare or a function's local (export -n D=x,
    typeset, D+=x, D[1]=x), by a command's own `D=x` for a function or a shell's script to read or a declaring builtin to keep, which `D=x cmd` for any
    other cmd is not, by a builtin that sets it (read, mapfile, printf -v, unset, getopts, wait -p), ${D:=x} or an arithmetic assignment ((( )), $(( )),
    let); the parameters after `set --` or a shift that isn't a statement of a function's own { }, with a number or nothing (Where.step's); eval,
    source, ., a printf whose written-out format holds %n and a trap whose action may change a variable or the dir (_trap_keeps) may set any. A trap's action written out as one word is parsed
    only to tell that; other quoted text and heredoc bodies are words, never read as commands."""
    out, shifts, funcs, envs, traps, todo = {}, set(), set(), [], [], [(tree, None, False)]  # each node, the statement it is part of, and whether it is in a function's body
    while todo:
        y, stmt, body = todo.pop()
        if isinstance(y, list):
            todo += [(x, stmt, body) for x in y]
            continue
        if not isinstance(y, dict):
            continue
        stmt = id(y) if 'Cmd' in y else stmt
        names = out.setdefault(stmt, [set(), False])[0]
        cmd, t = y.get('Cmd') or {}, y.get('Type')
        plain = lambda assigns: not y.get('Redirs') and not any(a.get('Index') or a.get('Append') or a.get('Naked') for a in assigns)  # Where.step's: D=x, not D[1]=x, D+=x or D=x >f
        if cmd.get('Type') == 'CallExpr':
            assigns = [a['Name']['Value'] for a in cmd.get('Assigns') or [] if a.get('Name')]
            argv = prog([_word(w, src) for w in cmd.get('Args') or []])
            if cmd.get('Args'): envs.append((stmt, assigns, argv))
            elif not plain(cmd.get('Assigns') or []): names.update(assigns)
            name = os.path.basename(argv[0]) if argv else ''
            if name in ('eval', 'source', '.'):
                out[stmt][1] = True
            if name == 'trap':
                traps.append((stmt, argv[1:]))
            if name == 'shift' and (id(y) not in shifts or len(argv) > 2 or argv[1:] and not argv[1].isdigit()) or \
                    name == 'set' and any(x in ('-', '--') or x[:1] not in ('-', '+') and not re.fullmatch(r'[-+]\w*o', argv[i]) for i, x in enumerate(argv[1:])):
                names.update(PARAMS)
            if name in SETTERS:
                names.update(map(_name, argv[1:]))
            elif name == 'printf':
                names.update((p := _printf_sets(argv))[0])
                out[stmt][1] = out[stmt][1] or p[1] is True
        elif cmd.get('Type') == 'DeclClause':
            args = cmd.get('Args') or []
            variant = cmd['Variant']['Value']
            if not ((variant in ('export', 'readonly', 'declare') or variant == 'local' and body) and plain(args)):  # Where.step's: export D=x, not export -n D=x
                names.update(a['Name']['Value'] if a.get('Name') else _name(_word(a['Value'], src)) for a in args)
        if t == 'ParamExp' and (y.get('Exp') or {}).get('Op') in ('=', ':=') and y.get('Param'):
            names.add(y['Param']['Value'])
        if t in ('BinaryArithm', 'UnaryArithm') and y.get('Op') in ASSIGNS and (y.get('X') or {}).get('Type') == 'Word':
            names.add(_name(_word(y['X'], src)))
        if t == 'FuncDecl':
            funcs.add(y['Name']['Value'])
        if t == 'FuncDecl' and y['Body']['Cmd'].get('Type') == 'Block':
            shifts.update(map(id, y['Body']['Cmd'].get('Stmts') or []))
        todo += [(v, stmt, body or t == 'FuncDecl') for v in y.values() if isinstance(v, (dict, list))]
    for stmt, assigns, argv in envs:
        if argv[:1] and (argv[0] in funcs or argv[0] in DECLARING) or _nested(argv) is not None or reads_stdin(argv):
            out[stmt][0].update(assigns)
    for stmt, a in traps:  # after the walk, which has then met every function the line declares
        out[stmt][1] = out[stmt][1] or not _trap_keeps(a, funcs)
    return {k: (frozenset(n - {None}), a) for k, (n, a) in out.items() if k is not None and (n - {None} or a)}


# Builtins that set variables or change the dir, or run text as commands (a trap's action reading as one of them may set any)
STATEFUL = (*SETTERS, *DECLARING, 'cd', 'pushd', 'popd', 'eval', 'source', '.', 'set', 'shift', 'let', 'alias', 'enable', 'builtin', 'exec', 'trap')


def _trap_keeps(a, funcs):
    """Whether a trap with operands a leaves every variable and the dir as they are: `trap -`, `trap ''`, -p, -l, no action, one only on EXIT
    or 0 (it runs after the line's last command), or an action written out as one word that assigns nothing and calls no STATEFUL builtin, no
    printf that may set a name (_printf_sets), no function funcs or the action declares, and no command named by an expansion."""
    a = a[1:] if a[:1] == ['--'] else a
    if not a or a[0] in ('-', '') or re.fullmatch(r'-[lp]+', a[0]) or a[1:] and all(x in ('EXIT', '0') for x in a[1:]):
        return True
    if not _written(a[0]):
        return False
    try: tree = _tree(a[0])
    except Exception: return False
    nodes, todo, src = [], [tree], a[0].encode()
    while todo:
        y = todo.pop()
        if isinstance(y, (dict, list)):
            nodes.append(y)
            todo += y if isinstance(y, list) else y.values()
    funcs = set(funcs) | {y['Name']['Value'] for y in nodes if isinstance(y, dict) and y.get('Type') == 'FuncDecl'}
    for y in nodes:
        if not isinstance(y, dict):
            continue
        t, cmd = y.get('Type'), y.get('Cmd') or {}
        if t in ('ForClause', 'LetClause', 'CoprocClause') or cmd.get('Type') in ('DeclClause', 'LetClause', 'CoprocClause') or \
                t == 'ParamExp' and (y.get('Exp') or {}).get('Op') in ('=', ':=') or t in ('BinaryArithm', 'UnaryArithm') and y.get('Op') in ASSIGNS or \
                any(((r.get('N') or {}).get('Value') or '')[:1] == '{' for r in y.get('Redirs') or []):  # {fd}>file sets fd
            return False
        if cmd.get('Type') == 'CallExpr':
            argv = [_word(w, src) for w in cmd.get('Args') or []]
            if cmd.get('Assigns') or argv and argv[0] != '[' and not _written(argv[0]):  # [ is the test builtin, not a glob
                return False
            if any(x[:1] and (x[0] in STATEFUL or x[0] in funcs) for x in (argv, prog(argv))):
                return False
            if prog(argv)[:1] == ['printf'] and _printf_sets(prog(argv)) != (set(), False):  # sets a name, or its format may
                return False
    return True


def _passed(s, src):
    """Each plain command's statement that exited 0 when statement s did: s itself, or each side of a &&; none under a negation, pipe or ||."""
    c = s.get('Cmd') or {}
    if s.get('Negated'):
        return ()
    if c.get('Type') == 'CallExpr':
        return (s,)
    return _passed(c['X'], src) + _passed(c['Y'], src) if c.get('Type') == 'BinaryCmd' and c.get('Op') == '&&' else ()


def _calls(node, src, effects={}):
    """(the argv of every simple command under node, in order, each a Seg with its effects (_effects'), and an empty one for any other statement that
    has one, `(( n++ ))`; the statements each heredoc of them is read by: (redirect, top statement, whether it is in a loop))."""
    segs, docs, stack, arms = [], [], [(node, None, (), False, (), False)], {}
    while stack:
        x, top, n, loop, after, piped = stack.pop()
        if isinstance(x, list):
            stack += [(y, top, n, loop, after, piped) for y in reversed(x)]
            continue
        if not isinstance(x, dict):
            continue
        loop = loop or x.get('Type') == 'WhileClause'  # shfmt's node for until too
        var = ((x.get('Loop') or {}).get('Name') or {}).get('Value', '') if x.get('Type') == 'ForClause' else ''
        items = tuple(_word(w, src) for w in x['Loop'].get('Items') or []) if var else ()
        name = x['Name']['Value'] if x.get('Type') == 'FuncDecl' else var
        if x.get('Type') == 'CaseClause':  # a `*)` arm makes one of them always run; after a `;&` or `;;&` the next arm may run too, so each is a branch of its own
            cases, falls = x.get('Items') or [], any(i.get('Op') != ';;' for i in x.get('Items') or [])
            every = any(p == '*' == p.bare for p in (_word(w, src) for i in cases for w in i.get('Patterns') or []))  # an unquoted * alone
            arms |= {id(i): (id(i) if falls else id(x), len(cases) if every and not falls else None) for i in cases}
        inner = {k: n + _scope(kind, name, items or _arm(x, k, arms, src)) if (kind := _kind(x, k)) else n for k, v in x.items() if isinstance(v, (dict, list))}
        cmd, redirs = x.get('Cmd') or {}, x.get('Redirs') or []
        words = [w for r in redirs for w in ((r.get('N') or {}).get('Value', '') + r['Op'], _word(r.get('Word') or {}, src))]
        if cmd.get('Type') == 'CallExpr':
            segs.append(_seg([_assign(a, src) for a in cmd.get('Assigns') or []] + [_word(a, src) for a in cmd.get('Args') or []] + words, inner['Cmd'], loop, after, x, piped))
            segs[-1].heredoc = ''.join(_src(p, src) for r in redirs if r.get('Hdoc') for p in r['Hdoc'].get('Parts') or [])
        elif cmd.get('Type') == 'DeclClause':
            segs.append(_seg([cmd['Variant']['Value']] + [_assign(a, src) for a in cmd.get('Args') or []] + words, inner['Cmd'], loop, after, x, piped))
        elif id(x) in effects:
            segs.append(_seg([], inner['Cmd'], loop, after, x, piped))
        if id(x) in effects: segs[-1].sets, segs[-1].sets_any = effects[id(x)]
        docs += [(r, top or x, loop) for r in redirs if r.get('Hdoc')]
        chained = _passed(x['X'], src) if x.get('Type') == 'BinaryCmd' and x.get('Op') == '&&' else ()
        stack += [(v, None if k == 'Stmts' else (top or x) if 'Cmd' in x else top, inner[k], loop, after + chained if k == 'Y' else after,  # each statement of a list is a top statement
                   piped or k == 'X' and x.get('Op') in ('|', '|&'))
                  for k, v in reversed(x.items()) if isinstance(v, (dict, list)) and k not in ('Pos', 'End', 'Hdoc')]
    return segs, docs


def _segments(tree, src, depth, effects):
    """(every simple command the tree runs, with each heredoc's commands: its substitutions, or all of it when a shell
    without a script reads it (`bash <<EOF`, `cat <<EOF | sh`); the error of a heredoc script that doesn't parse)."""
    (segs, docs), err = _calls(tree, src, effects), ''
    for r, top, loop in docs:
        if any(reads_stdin(a) for a in _calls(top, src)[0]) and depth < 4:
            s, e = parse(''.join(_src(p, src) for p in r['Hdoc'].get('Parts') or []), depth + 1, _scope(ISOLATING, STDIN), loop)
        else:
            s, e = _segments(r['Hdoc'], src, depth, effects)
        segs, err = segs + s, err or e
    return segs, err


def _execs(t):
    """The argv of each command a find argv t runs: what follows -exec, -execdir, -ok or -okdir, up to its ; or +."""
    out, cmd = [], None
    for w in t[1:]:
        if cmd is None:
            cmd = [] if w in ('-exec', '-execdir', '-ok', '-okdir') else None
        elif cmd and w in (';', '+'):
            out, cmd = out + [cmd], None
        else:
            cmd.append(w)
    return out


def reads_stdin(t):
    """Whether argv t is a shell that runs what its stdin carries: no script operand, `-s`, or the script /dev/stdin."""
    t = prog(t)
    if not t or os.path.basename(t[0]) not in SHELLS or _nested(t) is not None: return False
    ops = [x for x in operands(t[1:]) if not x.startswith(('-', '+'))]
    return not ops or ops[0] in ('/dev/stdin', '-') or any(re.fullmatch(r'-[a-zA-Z]*s[a-zA-Z]*', x) for x in t[1:])


REDIR = re.compile(r'\d*(?:&>>?|<<<|<<-?|<>|<&|>&|>>|>\||<|>)')


def operands(a):
    """An argv's words minus its redirections and their targets."""
    out, skip = [], False
    for w in a:
        if skip: skip = False
        elif REDIR.fullmatch(w): skip = True
        else: out.append(w)
    return out


def _rough(cmd):
    """Words of a command that doesn't parse: quotes dropped, split at every separator; a guarded verb still shows."""
    return [p.split() for p in re.split(r'[;&|()\n`]+', unquoted(_unmarked(cmd))) if p.split()]


def unquoted(cmd):
    """cmd with its quote characters and escapes dropped: `"g"it push` reads git push."""
    return re.sub(r'[\'"\\]', '', cmd)


def _marked(w):
    """Script word w as its child shell reads it: each expansion in it a mark, which _word reads back as an ('outer', part), since the parent shell
    does them before the script is read, in any quotes the script itself has (`bash -c "echo x > '$P/a'; echo \\$?"`)."""
    out = []
    for part, text in zip(w.parts, w.written):
        if part[0] != 'lit':
            _outer[len(_outer)] = part, text
            text = f'\x01{len(_outer) - 1}\x02'
        out.append(text)
    return ''.join(out)


def _nested(t):
    """The script a segment runs as a further command: `bash -c '<script>'`, `eval <words>`; else None."""
    t = prog(t)
    name, a = (os.path.basename(t[0]), t[1:]) if t else ('', [])
    if name == 'eval' or t[:1] and ' ' in t[0]:  # eval's words, or a script handed to a wrapper as one word
        return ' '.join(t if ' ' in t[0] else a)
    if name in ('su', 'runuser', 'script'):  # -c <command>, also in a flag group (`script -qc`)
        return next((a[i + 1] for i in range(len(a) - 1) if re.fullmatch(r'-[a-zA-Z]*c|--command', a[i])), None)
    if name in SHELLS:
        i, c = 0, False
        while i < len(a) and a[i][:1] in '-+' and a[i] != '-':
            if a[i] == '--': i += 1; break
            c = c or re.fullmatch(r'-[a-zA-Z]*c[a-zA-Z]*', a[i]) is not None
            i += 2 if a[i] in ('-o', '+o', '-O', '+O') else 1
        return a[i] if c and i < len(a) else None
    return None


def _tree(cmd):
    """cmd's syntax tree as shfmt reads it; ValueError when it doesn't parse."""
    r = subprocess.run([os.path.join(_deps(), 'bin', 'shfmt'), '--to-json', '-ln', 'bash'], input=cmd.encode(), capture_output=True, timeout=60)
    if r.returncode:
        raise ValueError('bash syntax error at ' + r.stderr.decode(errors='replace').strip().replace('<standard input>:', ''))
    return json.loads(r.stdout)


def parse(cmd, depth=0, scopes=(), loop=False):
    """(segments, error): the argv of every simple command cmd runs, each a Seg (in scopes, loop: all of them), command substitutions and
    the scripts of `bash -c` and `eval` included; error is '' when it parsed, else why not (the segments are then _rough's, each in a
    conditional scope of its own)."""
    try:
        tree = _tree(cmd)
        segs, err = _segments(tree, cmd.encode(), depth, _effects(tree, cmd.encode()))
    except ValueError as e:  # also a JSON error
        segs, err = _unparsed(cmd), str(e)
    except Exception as e:  # no parser: nothing is checked as parsed, and a guarded verb blocks
        segs, err = _unparsed(cmd), f"mergeworthy's shell parser (shfmt, {REQUIREMENTS}) can't run: {e}"
    for x in segs: x.scopes, x.loop = scopes + x.scopes, x.loop or loop
    out = []
    for s in segs:  # each command, then what it runs: find's -exec commands, a script
        out.append(s)
        t = prog(s)
        if t[:1] and os.path.basename(t[0]) == 'find':  # find -exec <command> ;
            out += [_seg(x, s.scopes + _scope(ISOLATING), s.loop) for x in _execs(t)]
        here = [s[i + 1] for i in range(len(s) - 1) if s[i] == '<<<']  # `bash <<< '<script>'`
        script = _nested(s) if depth < 4 else None
        stdin = not script and depth < 4 and here and reads_stdin(s)
        script = here[0] if stdin else script
        if script:
            same = t[:1] and os.path.basename(t[0]) == 'eval'  # eval runs its words in this shell; a child shell, in its own
            wrapped = {os.path.basename(x) for x in s[:len(s) - len(t)]}  # xargs, parallel and watch add words or join them into a script
            args = next((operands(t[i + 1:]) for i, x in enumerate(t) if x is script), None) if os.path.basename(t[0]) in SHELLS and not wrapped & {'xargs', 'parallel', 'watch'} else None
            inner, e = parse(_marked(script) if isinstance(script, Word) and not stdin else script, depth + 1,
                             s.scopes + (() if same else _scope(ISOLATING, STDIN) if stdin else _scope(ISOLATING, CHILD, args)), s.loop)
            for x in inner: x.piped, x.around = x.piped or s.piped, (s, *x.around)
            out += inner
            err = err or e
    return out, err


def _unparsed(cmd):
    """The segments of a command that doesn't parse: _rough's, each in a conditional scope of its own and taken to set any variable."""
    segs = [_seg(x, _scope(CONDITIONAL)) for x in _rough(cmd)]
    for x in segs: x.sets_any = True
    return segs


def segments(cmd):
    """parse()'s segments."""
    return parse(cmd)[0]


# The verbs the hooks check: a command holding one that doesn't parse is blocked (pre-bash-guard), never let through unchecked
GUARDED = re.compile(r'\b(?:git\b.*?\b(?:push|commit)|gh\s+(?:pr|issue|api|release)|discussion-post|glab\s+(?:issue|mr)|(?:curl|wget|xh|https?)\b.*?\bapi\.github\.com)\b', re.S)

# Wrappers that run the command after them, with the options each takes a value for (`timeout 200`, `nice -n 19`, `env -u X`)
WRAPPERS = {'sudo': ('-u', '-g', '-h', '-p', '-C', '-D', '-r', '-t', '-U'), 'env': ('-u', '-C', '--unset', '--chdir'), 'command': (),
            'time': (), 'exec': (), 'nohup': (), 'setsid': (), 'netns-run': (), 'heavy': (), 'builtin': (),
            'nice': ('-n',), 'ionice': ('-c', '-n'), 'stdbuf': (), 'timeout': ('-s', '-k', '--signal', '--kill-after'),
            'watch': ('-n', '-d', '--interval'), 'parallel': ('-j', '--jobs'), 'xargs': ('-I', '-n', '-P', '-L', '-d', '-a', '-E', '-s', '--max-args', '--max-procs', '--delimiter', '--arg-file')}
WRAPPERS.update({'npx': (), 'pnpx': (), 'bunx': (), 'chronic': (), 'taskset': (), 'flock': ('-w', '-E'), 'direnv': (), 'runuser': ('-u', '-g'),
                 'systemd-run': ('-u', '--unit', '-p', '--property', '-E', '--setenv', '--slice', '--description', '--working-directory', '--nice', '-M', '-H', '--uid', '--gid')})
POSITIONAL = {'timeout': 1, 'taskset': 1, 'flock': 1, 'direnv': 2}  # `timeout 20`, `taskset 0x1`, `flock <file>`, `direnv exec <dir>`
RUNNERS = {'pnpm': ('exec', 'dlx'), 'npm': ('exec',), 'yarn': ('exec', 'dlx'), 'bun': ('x',), 'uv': ('run',), 'uvx': ()}  # `pnpm exec git ...`
KEYWORDS = ('!', '{', 'if', 'then', 'else', 'elif', 'do', 'while', 'until')  # a command after these still runs


def script(t):
    """The argv of the script an interpreter runs (`python3 -u /x/gate-pass a b` -> `/x/gate-pass a b`), so a mergeworthy command run through
    one is that command; t itself for any other argv, and for code or a module an interpreter runs (-c, -m)."""
    if not t or not re.fullmatch(r'python[\d.]*|bash|sh', os.path.basename(t[0])):
        return t
    i = 1
    while i < len(t) and t[i].startswith('-'):
        if t[i] in ('-c', '-m'): return t
        i += 2 if t[i] in ('-X', '-W') else 1
    return t[i:] or t

def prog(t):
    """Drop env assignments, shell keywords and wrappers (with their options, and timeout's duration); return the command's argv."""
    while t:
        if re.match(r'^(\w+|\$\{?\w+\}?)=', t[0]) or t[0] in KEYWORDS:  # `env "$v=x" cmd` assigns too
            t = t[1:]
            continue
        w = os.path.basename(t[0])
        if w in RUNNERS and (not RUNNERS[w] or t[1:2] and t[1] in RUNNERS[w]):
            t = t[1 + bool(RUNNERS[w]):]
            while t and t[0].startswith('-'): t = t[1:]
            continue
        if w not in WRAPPERS:
            return t
        if w == 'command' and any(re.fullmatch(r'-\w*[vV]\w*', o) for o in itertools.takewhile(lambda o: o.startswith('-'), t[1:])):
            return t  # `command -v X` only looks X up
        t = t[1:]
        while t and t[0].startswith('-'):
            t = t[2:] if t[0] in WRAPPERS[w] else t[1:]
        t = t[POSITIONAL.get(w, 0):]
    return t


_git_builtins = None


def _builtins():
    """git's own commands, which no alias can replace (git ignores one that would)."""
    global _git_builtins
    if _git_builtins is None:
        _git_builtins = set(subprocess.run(['git', '--list-cmds=builtins'], capture_output=True, text=True).stdout.split())
    return _git_builtins


def git_globals(t):
    """The global options of a git argv, before its subcommand (-C dir, -c k=v, --git-dir ...)."""
    a, out = t[1:], []
    while a and a[0].startswith('-'):
        n = 2 if a[0] in ('-C', '-c', '--git-dir', '--work-tree', '--namespace', '--config-env') else 1
        out, a = out + a[:n], a[n:]
    return out


TOPLEVEL = [['git', 'rev-parse', '--show-toplevel']]  # the one substitution Where runs itself, in a path: `cd "$(git rev-parse --show-toplevel)/sub"`


class Maybe(str):
    """A value a variable may hold or not (set in a branch or loop): Where.expand leaves the variable as written."""


class Unseen(Maybe):
    """A variable's value after a command set it where Where can't follow (Seg.sets)."""


class Unknown(str):
    """What Where.values and Where.files give for a word the line doesn't list the values of; its text says why, when there is more to say."""
    def __bool__(self): return False


class Below(str):
    """A folder Where.reach gives for a written word with a part it can't list: the file may be anywhere below it."""


class Walked(str):
    """A repo Where.reach found below a Below, which the file may not go into; way_out: what passes then, or ''."""
    def __new__(cls, path, way_out):
        s = super().__new__(cls, path)
        s.way_out = way_out
        return s


class Lost(Unknown):
    """An Unknown for where a command runs, once Where lost it: its text names the command that lost it."""


PIECE = '\0'  # in a value, a part known only to hold no /: it may stand in a file's name, which can't change the file's folder
NEW = '\3'  # in a value, the name of a file or folder the line makes: neither . nor .., so it may stand in a folder too
SPECIALS = ('$', '!', '?', '#', 'RANDOM', 'SECONDS')  # the shell's variables that only ever hold a number
HASHES = ('md5sum', 'sha1sum', 'sha256sum', 'sha512sum', 'b2sum', 'cksum')
CAP = 64  # a word's values and a file's candidates: the check runs git for each folder
WALK = 20000  # the folders and symlinks _repos_below reads before it gives up: about a second
NAMED = re.compile(r'(?!(?<=:)//)(?<![\w./#%*?)}\]\0`$])(?:~?/+[\w.@%+~=-][\w./@%+~=-]*|~/|/(?=[$`{?[]|\*+/)|~(?![\w./@%+~=-]))')  # not a URL's, not one inside a word
VAR = re.compile(r'\$\{?(\w+)\}?')
UNKNOWN, CAPPED = Unknown("a value it can't read"), Unknown(f'more than {CAP} values: name the files, or run a command per folder')


def _whole(vals):
    """vals without each that is the end of another from a / on: the `/o` a failed `$(mktemp -d)/o` leaves names no folder of the line's."""
    ends = {x[i:] for x in vals for i, c in enumerate(x) if i and c == '/'}
    return [x for x in vals if x not in ends]


def _repos_below(folders, nested=False):
    """The git repos below each of folders that exists outside any repo, or with nested inside one too (the checkouts it holds: linked
    worktrees, submodules, clones): a walk that follows symlinked folders, stops at each repo (a symlink into one gives its top) and
    skips node_modules; an Unknown past WALK folders and symlinks below one, or with nested below all of them together."""
    out, top_of, count = [], functools.cache(work_folder.git_top), itertools.count(1)
    for top in dict.fromkeys(os.path.realpath(x) for x in folders if os.path.isdir(x)):
        if not nested and work_folder.git_top(top):
            continue
        count, todo = count if nested else itertools.count(1), [top]
        while todo:
            d = todo.pop()
            try:
                entries = list(os.scandir(d))
            except OSError:
                entries = []
            links = [e for e in entries if e.is_symlink()]  # each takes about as long as a folder
            if any(next(count) > WALK for _ in (d, *links)):
                return Unknown(f'more than {WALK} folders below `{top}` to look for repos in')
            if d != top and any(e.name == '.git' for e in entries):
                out.append(d)
                continue
            for e in entries:
                if e.name in ('.git', 'node_modules'):
                    continue
                if e.is_symlink():
                    to = os.path.realpath(e.path)
                    if linked := top_of(to if os.path.isdir(to) else os.path.dirname(to)):
                        out.append(linked)
                        continue
                try:
                    if e.is_dir():
                        todo.append(e.path)
                except OSError:  # a symlink loop
                    pass
    return sorted(set(out))


class Many(Maybe):
    """A variable's value that Where.values reads, and Where._before its end: the values it may hold here (vals), or Unknown; ok: (the statement that set it, the
    values it holds once that statement exited 0), or None; end: for Unknown vals, what Where._before gives for the assigned word, or None;
    unset: whether it may be unset, its '' then the nothing an unset one expands to; empty: whether it may also be set to ''. As a str it is the text as written, so each other reader
    of a Maybe sees what it saw."""
    unset, empty = False, True
    def __new__(cls, text, vals, ok=None, end=None):
        m = super().__new__(cls, text)
        m.vals, m.ok, m.end = vals, ok, end
        return m


# A cd or an assignment that runs only once the commands of its chain before it exited 0, or a cd that may fail: what follows runs where the chain
# may have stopped too. stops: (dirs, variables, any) at each place it may stop; depth: how many scopes it ran in; after: the statements it runs
# after (Seg.after); sure: whether only they may stop it.
Skip = collections.namedtuple('Skip', 'stmt stops depth after sure')


class Where:
    """Where each simple command of one command line runs, walk() taking them in order, with the variables the line set
    (`D=~/x; cd "$D"`). It follows the forms agents write: a cd or pushd to a path (`cd /abs/dir && ...`, or relative to a dir it
    knows), a path holding `$(git rev-parse --show-toplevel)`, `git -C <dir>` and the commands of a file a `source` or `.` names. A cd holds for the later commands of its scope (Seg.scopes) and
    the scopes inside it; leaving an isolating scope restores the dir and the line's variables from before it, leaving a branch or
    loop makes each variable set in it a Maybe, but the arms of an if or case each start where the first did, and leaving them gives each
    variable set and each folder left in any arm, with what it held before them too where no arm may run. After
    any other dir change (a call to a function the line defines, when one of their bodies changes dir; a loop's body that changes dir, at
    its start; a target holding an expansion it can't resolve; `cd -`, popd or a stack rotation) the dir is lost until a cd to an
    absolute path, and a check that needs it blocks.
    dirs: the folders the current command may run in, each judged for a relative write: each value a cd's target lists (_spots), each
    folder a branch's cd may leave, each caller's in a function's body; a Lost naming the command that lost them where it can't list them.
    dir: the one folder a check that needs one reads, else a Lost saying why.
    A function's body is walked where it is defined, so its $1.. and dirs hold what the line's calls of it give them: two dry walks first
    (walk), the second for a call in another body, each recording every call's dirs and words (called)."""
    def __init__(self, cwd):
        self.line = []  # every command walked so far, and those after them in the same text
        self.funcs, self.func_vars, self.func_moves = set(), set(), False  # the functions the line defines, the variables their bodies set, whether one changes dir
        self.dry, self.depth = False, 0  # depth: the `source`s the walk is in
        self.after, self.passed = (), False  # the current command's Seg.after; whether the values read are of a command that exited 0
        self.wrote = set()  # the files the commands walked so far write (written_files), None for one it can't place
        self.args, self.called = {}, {}  # each function's calls, each (its dirs, the values of its parameters: _args, the names it sets for the body): from the dry walk before this one, and seen by this walk
        self.func_any = False  # whether a body may set any variable
        self.started, self.sure, self.skip, self.dead, self.made = {}, set(), None, False, {}  # (dirs, variables, any) where a chain stops when each statement fails: where it started, an assignment's after it; the statements that can't fail (a cd, an assignment with no command substitution); the pending Skip; whether an exit, return, continue or break ended this path; the folders the line's mkdir, git clone and git worktree add make, each with the scopes it ran in
        self.dirs, self.moved, self.vars, self.scopes, self.any = (cwd,), False, {'PWD': cwd}, [], False  # any: whether a command may have set any variable; each scope entered: [(id, kind, name), dirs before it, whether a cd ran in it, variables before it, variables set in it, any before it, where each arm of its if or case before it ends]

    @property
    def dir(self):
        return self.dirs if isinstance(self.dirs, Lost) else _one(self.dirs)

    def expand(self, w, fill=None):
        """Word w with what it can read put in (_read), every other part as written, or as fill."""
        w = _plain(w)
        return ''.join((text if fill is None else fill) if (v := self._read(p)) is None else v for p, text in zip(w.parts, w.written))

    def path(self, w, base=''):
        """Word w resolved from base (default: the dir), or None when it can't be told (a part it can't read, or no base)."""
        base = (self.dir or None) if base == '' else base
        vals = [self._read(p) for p in _plain(w).parts]
        if None in vals:
            return None
        p = os.path.expanduser(''.join(vals))
        return p if os.path.isabs(p) else None if base is None else os.path.join(base, p)

    def _read(self, part):
        """The text of a part of a word (Word.parts) when it holds one value (_part) that is all text, else None."""
        vals = self._part(*part)
        return None if isinstance(vals, Unknown) or len(vals) != 1 or PIECE in vals[0] or NEW in vals[0] else vals[0]

    def _in_parent(self, read):
        """What read gives in the shell that started the current child shell, with its variables and dirs as they stood then."""
        was = self.vars, self.any, self.dirs
        self.vars, self.any, self.dirs = next(((x[3], x[5], x[1]) for x in reversed(self.scopes) if x[0][2] == CHILD), was)
        try: return read()
        finally: self.vars, self.any, self.dirs = was

    def reach(self, w, redirect=False):
        """files(w) for a check that reads only the folder a written file lands in: a folder name holding a piece beside other text, which
        can't make it . or .., stands for each existing folder its pattern matches and for a new one, a folder of the same parent. A word
        with a part it can't list reaches the folder before that part, or before the computed part of the value a variable it starts with was
        assigned, a Below, and each repo found below one outside any repo (_repos_below):
        text after a folder leaves it only through a `..` or a symlink, which the walk follows, so a computed part holding a `..` at run time
        is the write this doesn't check. Still an Unknown when the word starts with that part, a literal `..` follows it, bash may split it
        (redirect: a redirect target, which bash doesn't write once split), or the walk gives up."""
        vals = self.values(w)
        below = isinstance(vals, Unknown)
        if below:
            vals = self._before(w, redirect, vals)
            if isinstance(vals, Unknown):
                return vals
        out = []
        for v in map(os.path.expanduser, vals):
            *dirs, name = v.split('/')
            if not os.path.isabs(v) and not self.dirs or not any(PIECE in d for d in dirs) or any(not d.strip(PIECE + NEW + '.') for d in dirs if PIECE in d):
                out.append(v)  # files tells why it can't place it, or places it
                continue
            heads = [''] if os.path.isabs(v) else [x + '/' for x in self.dirs]
            for d in dirs:
                heads = [h + x + '/' for h in heads for x in ([d] if PIECE not in d else [d.replace(PIECE, '_'), *(
                    os.path.basename(g[:-1]) for g in glob.glob(glob.escape(h) + glob.escape(d).replace(PIECE, '*') + '/', include_hidden=True))])]
            out += [h + name for h in heads]
        out = self.files(w, tuple(dict.fromkeys(out)))
        if not below or isinstance(out, Unknown):
            return out
        found, way_out = _repos_below(out), self._way_out(w)
        return Unknown(found + way_out) if isinstance(found, Unknown) else [*map(Below, out), *(Walked(x, way_out) for x in found)]

    def leads(self, w, redirect, text):
        """reach(w, redirect), or for a word it can't place, everywhere it may land: a Below for each of dirs, unless it can only be absolute, for each
        absolute path that text, the command line, names or that Where computes on the way to w's value, for each folder whose name such a path
        starts, and each repo found below any of them, one inside another repo too. Still reach's Unknown without a text, or when a run alone
        gives its value, a piece in its folder may be a `..`, or a sourced file writes it; another when the dir is lost, a `..` on the line may
        lead anywhere, or there is too much to search."""
        lost, w = self.reach(w, redirect), _plain(w)
        if not isinstance(lost, Unknown) or not text:
            return lost
        vals = [self._part(*p) for p in w.parts]
        pieces = [i for i, v in enumerate(vals) if not isinstance(v, Unknown) and PIECE in ''.join(v)]
        if self.depth or (traced := self._traced(w)) is None or pieces and any(p[0] == 'lit' and '/' in p[1] for p in w.parts[pieces[0] + 1:]):
            return lost
        if not self.dirs:
            return self.dirs
        texts = self._named(text) + traced
        if any(re.search(r'(?<![\w.])\.\.(?![\w.])', x) for x in texts):
            return Unknown(f'{lost}, and a `..` on the line may lead anywhere')
        spots = dict.fromkeys(() if self._absolute(w) else self.dirs)
        for path in dict.fromkeys(os.path.expanduser(p) for x in texts for p in ([x] if x == '/' else NAMED.findall(x))):
            spots[path] = None  # and every folder whose name it starts: text glued after it may name one
            if not path.endswith('/'):  # the walk below it finds those
                started = glob.glob(glob.escape(path) + '*/', include_hidden=True)
                spots.update(dict.fromkeys(sorted(x.rstrip('/') for x in started)))
        if len(spots) > CAP:
            return CAPPED
        found = _repos_below(spots, nested=True)
        return found if isinstance(found, Unknown) else [*map(Below, spots), *(Walked(x, '') for x in found)]

    def _absolute(self, w, seen=()):
        """Whether word w starts with a variable, alone or before a /, that the line alone sets, each time to an absolute path, a mktemp's or
        such a variable's value."""
        m = re.match(r'\$\{?(\w+)\}?(?=/|$)', re.sub('["\']', '', w))
        given = m and m[1] not in seen and m[1] not in os.environ and self._given(m[1])
        return bool(given) and all(re.match(r'([/~]|\$\{?HOME\b|\$\(mktemp( -d)?( /[^\s)]*)?\))\S*$', x) or self._absolute(x, (*seen, m[1]))
                                   for x in (re.sub(r'^\w+\+?=|["\']', '', x) for x in given))

    def _named(self, text):
        """The texts to look for the absolute paths of the command line text in: text without its quotes, the environment's variables filled in,
        and each value the line's variables hold, $PWD's and $OLDPWD's, which a cd sets, only when text reads the dir."""
        cds = re.search('pwd', text, re.I)
        held = [x for n, v in self.vars.items() if cds or n not in ('PWD', 'OLDPWD') for x in (str(v), *_whole(getattr(v, 'vals', None) or ()))]
        text = VAR.sub(lambda m: os.environ.get(m[1], m[0]), re.sub(r'["\'\\]', '', text))
        return [x.replace(NEW, '_') for x in (text, *held)]

    def _traced(self, w):
        """The values of each part Where can read of word w and of every word the line gives a variable w can't tell, or None when a run alone
        gives part of it: a command's output it can't read, a value set where Where can't follow, or an absolute path cut there (`${S%/*}`). A
        parameter in one of those words is its function's, whatever it holds here."""
        todo, seen, out = [(_plain(w), False)], set(), []  # each word, and whether a cut takes part of its value
        while todo:
            (x, cut), lost, start = todo.pop(), '', ('',)  # start: what stands before the first part it can't read, or whose values are too many
            for p, text in zip(x.parts, x.written):
                vals = UNKNOWN if seen and p[0] in ('var', 'exp', 'repl') and p[1] in PARAMS else self._part(*p)
                if isinstance(vals, Unknown) or not lost and len(start) * len(vals) > CAP:
                    lost += ' ' + text
                elif not lost:
                    start = tuple(dict.fromkeys(a + b for a in start for b in vals))
            out += _whole([re.sub(r'^\w+\+?=', '', v) for v in start])
            if re.search(r'`|\$\(', lost) or cut and any(map(NAMED.search, (*start, lost))):
                return None  # what a cut leaves of an absolute path may be a folder no text names
            cuts = set(re.findall(r'\$\{(\w+|[@*])(?:\[[^]]*\])?(?:[%/]|:(?![-=+?]))', lost))
            for n, c in {(n, cut or n in cuts) for n in re.findall(r'\$\{?[!#]?(\w+|[@*])', lost)} - seen:
                seen.add((n, c))
                given = None if self.any else self._given(n)
                if given is None:
                    return None
                todo += [(x, c) for x in given]
        return [v.replace(NEW, '_') for v in out if v]

    def _given(self, n):
        """Every word the line gives variable n, or None when a command sets it in a way that gives no word."""
        out, param = [], n.isdigit() or n in '@*'
        for t in self.line:
            p = prog(t)
            name = p[0] if p else ''
            given = [x for x in t if re.match(rf'{re.escape(n)}\+?=', x)]
            if name in ('read', 'mapfile', 'readarray') and n in ('REPLY', 'MAPFILE') or n in t.sets and not given and name not in ('set', 'shift', *DECLARING):
                return None
            out += given
            if param and (name == 'set' or name in self.funcs):
                out += p[1:]
            for _, kind, name, items in t.scopes:
                if param and name == CHILD and items is None:  # the command starting it gives its words, as xargs does
                    return None
                if kind == LOOP and name == n and not items:  # `for x; do` takes the words of the function or shell it is in
                    return None
                if kind == LOOP and name == n or param and name == CHILD:
                    out += items
        return out

    def _before(self, w, redirect, default):
        """The folders, each ending in /, standing before the first part of word w it can't list, or for a word starting with a variable and
        only literal text after it, those of the variable's value (Many.end); default when no folder does, else an Unknown saying why the text after it may leave them."""
        w = _plain(w)
        i = self._unlisted(w)
        if i:
            heads = self.values(Word(w.written[:i], w.parts[:i]))
            heads = None if isinstance(heads, Unknown) or '' in heads else [h[:h.rfind('/') + 1] or './' for h in heads]
        else:
            var = w.parts[0][0] == 'var' and all(p[0] == 'lit' for p in w.parts[1:]) and self.vars.get(w.parts[0][1])
            heads = getattr(var, 'end', None)
        if heads is None or isinstance(heads, Unknown):
            return default if heads is None else heads
        known = [v for p in w.parts[i + 1:] if p[0] != 'lit' and not isinstance(v := self._part(*p), Unknown)]
        if '..' in ''.join(p[1] if p[0] == 'lit' else PIECE for p in w.parts[i:]).split('/') or any('..' in x.split('/') for v in known for x in v):
            return Unknown('a `..` after its computed part may leave the folder before it')
        if w.splits and not redirect:
            return Unknown('bash may split its computed part into other paths: quote it')
        return tuple(dict.fromkeys(heads))

    def _unlisted(self, w):
        """The index of the first part of Word w it can't list, 0 when there is none."""
        return next((i for i, p in enumerate(w.parts) if isinstance(self._part(*p), Unknown)), 0)

    def _way_out(self, w):
        """What passes when the first part of word w it can't list only names the file: one after other text, with no / after it; else ''."""
        w = _plain(w)
        i = self._unlisted(w)
        if not i or w.parts[i][0] not in ('var', 'sub') or any(p[0] == 'lit' and '/' in p[1] for p in w.parts[i + 1:]):
            return ''
        return f"; if `{w.written[i]}` only names the file, {f'`${{{w.parts[i][1]}##*/}}`' if w.parts[i][0] == 'var' else 'its `basename`'} passes"

    def files(self, w, vals=None):
        """The paths a file the current command names, word w, may be, each resolved from each of dirs. An Unknown when one's folder can't be told:
        lost dirs for a relative one, a piece in its folder, or a value the line doesn't list."""
        vals = self.values(w) if vals is None else vals
        if isinstance(vals, Unknown):
            return vals
        out = []
        for v in map(os.path.expanduser, vals):
            if not v:  # bash opens no file of an empty name
                continue
            if PIECE in os.path.dirname(v):
                return Unknown('a computed part stands in its folder')
            if getattr(w, 'splits', False) and re.search(r'[\s*?[]', v):
                return Unknown('bash would split or match its value: other paths')
            v = v.replace(PIECE, '_')
            if os.path.isabs(v):
                out.append(v)
            elif not self.dirs:
                return self.dirs
            else:
                out += [os.path.join(x, v) for x in self.dirs]
        return CAPPED if len(out) > CAP else [x.replace(NEW, '_') for x in out]

    def values(self, w):
        """The values word w may hold here, what the line itself gives it, a PIECE for each part known only to hold no /; an Unknown when it
        doesn't list them or holds more than CAP."""
        out = ('',)
        for p in _plain(w).parts:
            vals = self._part(*p)
            if isinstance(vals, Unknown):
                return vals
            if len(out) * len(vals) > CAP:
                return CAPPED
            out = tuple(a + b for a in out for b in vals)
        return tuple(dict.fromkeys(out))

    def _part(self, kind, *a):
        """The values a part of a word (Word.parts) may hold."""
        if kind == 'lit': return (a[0],)
        if kind == 'piece': return (PIECE,)
        if kind == 'outer':
            vals = self._in_parent(lambda: self._part(*a[0]))
            return vals if isinstance(vals, Unknown) or not any(SOURCE.search(v) for v in vals) else Unknown('its value is script source to the child shell')
        if kind == 'var': return self._var(a[0])
        if kind == 'exp': return self._exp(*a)
        if kind == 'repl': return self._repl(*a)
        if kind == 'sub':
            vals = self._sub(a[0]) if a[0] else UNKNOWN
            return vals if vals is not UNKNOWN else Unknown('the output of `' + ' | '.join(map(' '.join, a[0])) + '`' if a[0] else "a command's output")
        return UNKNOWN

    def _exp(self, n, op, word):
        """${n<op><word>}: its default, or what a pattern leaves of each value; of a value it can't tell, only ${n##*/} and ${n%%/*} are known."""
        vals = self._var(n)
        lost = isinstance(vals, Unknown)
        if op in ('-', ':-') and lost and n.isidentifier() and n not in self.vars and n not in os.environ and not self.any:
            return self.values(word)
        if op in ('-', ':-', '?', ':?'):
            if lost or '' not in vals or op != ':-' and not (op == '-' and (n in PARAMS or getattr(self.vars.get(n), 'unset', False))):  # '' in a parameter may be a word the call left out
                return vals
            other = self.values(word)
            keep = op == '-' and (n in PARAMS or getattr(self.vars.get(n), 'empty', True))  # ${1-x} keeps a word given empty
            return other if isinstance(other, Unknown) else (*(v for v in vals if v or keep), *other)
        pat = self.values(word)
        if op not in ('#', '##', '%', '%%') or isinstance(pat, Unknown) or len(pat) != 1:
            return UNKNOWN
        if lost:
            return (PIECE,) if (op, pat[0]) in (('##', '*/'), ('%%', '/*')) else vals
        return tuple(_trim(v, op, pat[0]) for v in vals)

    def _repl(self, n, every, pattern, new):
        """${n/pattern/new} or ${n//pattern/new}; of a value it can't tell, only one replacing every / with no / is known."""
        vals, pat, to = self._var(n), self.values(pattern), self.values(new)
        if isinstance(pat, Unknown) or isinstance(to, Unknown) or len(pat) != 1 or len(to) != 1 or pat[0][:1] in ('#', '%'):
            return UNKNOWN
        if isinstance(vals, Unknown):
            return (PIECE,) if every and fnmatch.fnmatchcase('/', pat[0]) and '/' not in to[0] else vals
        return tuple(_replaced(v, pat[0], to[0], every) for v in vals)

    def _sub(self, stages):
        """A substitution's values: basename and dirname per value; the place mktemp makes, and the one realpath, readlink -f or pwd prints; a
        piece for what can't print a /; else unknown, as any other command's output."""
        t, names = stages[0], [os.path.basename(x[0]) if x else '' for x in stages]
        if stages == TOPLEVEL:
            vals = tuple(_toplevel(d) for d in self.dirs) if self.dirs else (None,)
            return UNKNOWN if None in vals else tuple(dict.fromkeys(vals))
        if names in (['mktemp'], ['pwd'], ['realpath'], ['readlink']):
            return self._place(names[0], self._argv(t[1:], ('-p', '--tmpdir=', '--suffix=') if names == ['mktemp'] else ()))
        if names in (['basename'], ['dirname']):
            vals = self.values(t[1]) if len(t) == 2 and not t[1].startswith('-') else UNKNOWN
            if names == ['basename']:
                return (PIECE,) if isinstance(vals, Unknown) else tuple(os.path.basename(v.rstrip('/')) or v[:1] for v in vals)
            return vals if isinstance(vals, Unknown) else tuple(os.path.dirname(v.rstrip('/')) or ('/' if v[:1] == '/' else '.') for v in vals)
        if names == ['date']:
            fmt = [x for x in t[1:] if x not in ('-u', '--utc')]
            return (PIECE,) if not fmt or len(fmt) == 1 and re.fullmatch(r'\+[^/$`]*', fmt[0]) and not re.search(r'%[-_0^#]*\d*[Dxc]', fmt[0]) else UNKNOWN
        if names == ['git']:
            a = t[1 + len(git_globals(t)):]
            return (PIECE,) if a[:1] == ['rev-parse'] and a[-1:] == ['HEAD'] and (len(a) == 2 or len(a) == 3 and re.fullmatch(r'--short(=\d+)?', a[1])) else UNKNOWN
        hash_at = next((i for i, x in enumerate(names) if x in HASHES and len(stages[i]) == 1), None)
        if hash_at is not None and set(names[hash_at + 1:]) <= {'cut', 'head'}:
            return (PIECE,)
        return self._tr(stages) if names == ['echo', 'tr'] else UNKNOWN

    def _tr(self, stages):
        """$(echo <words> | tr <sets>): a piece when it can't print a /: tr adds none, and the words hold none or tr removes it."""
        said = [self.values(x) for x in stages[0][1:] if x != '-n']
        flag = lambda x: re.fullmatch(r'-[sd]+', x)
        flags, sets = ''.join(filter(flag, stages[1][1:])), [x for x in stages[1][1:] if not flag(x)]
        if not sets or len(sets) > 2 or re.search(r'[$`]', ''.join(sets)) or 'd' not in flags and '/' in ''.join(sets[1:]):
            return UNKNOWN
        gone = '/' in sets[0] and ('d' in flags or len(sets) == 2)
        return (PIECE,) if gone or not any(isinstance(v, Unknown) or any('/' in y for y in v) for v in said) else UNKNOWN

    def _place(self, name, argv):
        """$(<name> <argv>), argv as _argv gives it: the place mktemp makes, or realpath, readlink -f or pwd prints, with '' for the nothing a
        failing mktemp, realpath or readlink prints."""
        if argv is None:
            return UNKNOWN
        opts, ops = argv
        if name == 'pwd':
            return UNKNOWN if ops or opts not in ([], ['-L'], ['-P']) else self._resolved(('.',)) if opts == ['-P'] else self.dirs or UNKNOWN
        vals = self._mktemp(opts, ops) if name == 'mktemp' else UNKNOWN if len(ops) != 1 or not (
            set(opts) <= {'-e', '-m', '-q'} if name == 'realpath' else opts in (['-f'], ['-e'], ['-m'])) else self._resolved(ops[0])
        return vals if isinstance(vals, Unknown) or self.passed else (*vals, '')

    def _argv(self, a, takes=()):
        """A command's words a as (its options, each operand's values), options ending at --; an option in takes is (it, the values of its
        value: the next word, or the rest of the word for one ending in =). None where bash may pass other words: a computed option, or a word
        that may split, match or vanish, or read as an option."""
        opts, ops, it, end = [], [], iter(a), False
        for w in it:
            if end or w[:1] != '-':
                vals = self.values(w)
                if self._splits(w, vals) or not end and not isinstance(vals, Unknown) and any(v[:1] == '-' for v in vals):
                    return None
                ops.append(vals)
                continue
            k = next((k for k in takes if w == k or k[-1] == '=' and w.startswith(k)), None)
            if w.parts[0][0] != 'lit' or not w.written[0].startswith(k or w) or k is None and len(w.parts) > 1:
                return None
            if k:
                v = next(it, None) if w == k else w[len(k):]
                vals = None if v is None else self.values(v)
                if vals is None or self._splits(v, vals):
                    return None
                opts.append((k, vals))
            elif w == '--':
                end = True
            else:
                opts.append(str(w))
        return opts, ops

    def _resolved(self, vals):
        """What realpath prints for vals, relative ones from each of dirs; unknown when a link lies on its way, which may lead anywhere."""
        if isinstance(vals, Unknown) or any(PIECE in v for v in vals) or not self.dirs and not all(os.path.isabs(os.path.expanduser(v)) for v in vals):
            return UNKNOWN
        out = [os.path.join(x, os.path.expanduser(v)) for v in vals for x in self.dirs or ('/',)]
        return tuple(dict.fromkeys(map(os.path.normpath, out))) if all(os.path.realpath(p) == os.path.normpath(p) for p in out) else UNKNOWN

    def _mktemp(self, opts, ops):
        """$(mktemp ...) over its options and operands (_argv's): a new name in the folder its template names from where it runs; with no
        template, -p, --tmpdir or -t, in -p's dir, else in ${TMPDIR:-/tmp}."""
        at, under, t = None, not ops, False
        for o in opts:
            name = o[0] if isinstance(o, tuple) else o
            if name in ('-p', '--tmpdir='):
                at, under = o[1], True
            elif re.fullmatch(r'-[dqu]*t|--tmpdir', name):
                under, t = True, t or name != '--tmpdir'
            elif name != '--suffix=' and not re.fullmatch(r'-[dqu]+|--(directory|dry-run|quiet)', name):
                return UNKNOWN
        if len(ops) > 1 or t and at is not None:  # -t takes $TMPDIR before -p's dir
            return UNKNOWN
        vals = ops[0] if ops else ('tmp.XXXXXXXXXX',)
        if isinstance(vals, Unknown):
            return vals
        if under:
            dirs = self._exp('TMPDIR', ':-', _plain('/tmp')) if at is None else at
            if isinstance(dirs, Unknown) or '' in dirs or any(os.path.isabs(v) for v in vals):
                return UNKNOWN
            vals = [os.path.join(d, v) for d in dirs for v in vals]
        return tuple(dict.fromkeys(os.path.join(os.path.dirname(v), NEW) for v in vals))

    def _var(self, n):
        """The values variable n holds here (none set where it can't follow: Unseen, any, but the HOME of a line that never assigns it)."""
        if n in SPECIALS and n not in self.vars:
            return (PIECE,)
        v = self.vars.get(n, os.environ.get(n))
        if isinstance(v, Unseen) or self.any and n not in self.vars and n != 'HOME':
            return Unknown(f"`${n}` holds a value set where it can't follow" + (f" (a source, ., trap or eval may set any variable): set `${n}` after it, or write its value out" if self.any else ''))
        if v is None: return Unknown(f"`${n}` isn't set on this line")
        if isinstance(v, Many) and v.ok and any(x is v.ok[0] for x in self.after): return v.ok[1]
        if isinstance(v, Many): return Unknown(f'`${n}` holds {v.vals}') if isinstance(v.vals, Unknown) else v.vals
        if isinstance(v, Maybe): return Unknown(f'`${n}` may hold another value here: a branch, loop or function sets it, or a child shell reads it')
        return (v,)

    def _listed(self, words):
        """What a for loop's variable holds over words: each word's values, split and matched on disk as bash does."""
        out = []
        for w in words:
            vals = UNKNOWN if '{' in w.bare else self.values(w)
            if isinstance(vals, Unknown):
                return Many('', vals)
            if w.splits and ('IFS' in self.vars or w.quoted and any(re.search(r'\s', v) for v in vals)):  # where bash splits it can't be told from the value
                return Many('', UNKNOWN)
            for v in (y for x in vals for y in (x.split() if w.splits else [x])):
                if (w.splits or re.search(r'[*?[]', w.bare)) and re.search(r'[*?[]', v) and PIECE not in v:
                    if not os.path.isabs(os.path.expanduser(v)) and not self.dirs:
                        return Many('', UNKNOWN)
                    out += [x for d in self.dirs or (None,) for x in glob.glob(os.path.expanduser(v), root_dir=d)] or [v]
                else:
                    out.append(v)
        return Many('', tuple(dict.fromkeys(out)) if words else UNKNOWN)

    def walk(self, segs):
        """Each of segs (parse()'s), with self moved to where it runs; self takes it once the caller is done with it."""
        funcs = {x[2] for t in segs for x in t.scopes if x[2] and x[1] == CONDITIONAL}
        self.args = {f: [(None, [UNKNOWN] * CAP, ())] for f in funcs}  # the first dry walk knows nothing of any call
        for _ in range(2 if funcs else 0):
            dry = Where(self.dir)
            dry.dry, dry.funcs, dry.args = True, set(funcs), self.args  # one body may call a function defined after it
            for _ in dry._walk(segs): pass
            self.args = dry.called
        yield from self._walk(segs)

    def _walk(self, segs):
        self.segs = segs
        self.line += segs
        for self.at, t in enumerate(segs):
            self.after = t.after
            self.enter(t.scopes)
            if t.stmt is not None: self.started[id(t.stmt)] = (self.dirs, dict(self.vars), self.any)
            yield t
            for x in written_files(prog(t)):
                self.wrote |= {None} if isinstance(fs := self.files(x), Unknown) else set(map(os.path.normpath, fs))  # an empty name writes nothing
            self.step(t)
            if (inner := self._sourced(t)) is None:
                a = operands(prog(t)[1:])
                if prog(t)[:1] in (['source'], ['.']) and a and not isinstance(self.dirs, Lost) and len(self.dirs) > 1 and not os.path.isabs(os.path.expanduser(self.expand(a[0]))):  # which file runs, and where it may cd, depends on the folder
                    self.dirs, self.vars['PWD'] = Lost(f"after `{' '.join(prog(t))}`, a file in any of several folders"), Maybe('')
                    self.changed(); self.changed('PWD')
                self._took(t.sets, t.sets_any)
                continue
            self._took(t.sets)
            self.depth += 1
            yield from self._walk(inner)
            self.segs, self.depth = segs, self.depth - 1

    def _sourced(self, t):
        """The commands a `source` or `.` of one file runs in this shell, read from that file, when bash certainly runs all of it: None for a name
        without a / (bash looks it up in PATH), a file it can't place, read or parse or that the line may have written, a file holding a return
        or exit, past parse()'s depth, and a source after a && that a later command doesn't follow (one in a branch, loop or function holds only inside it)."""
        p = prog(t)
        a = operands(p[1:])
        if not p or os.path.basename(p[0]) not in ('source', '.') or len(a) != 1 or self.depth >= 4:
            return None
        if t.after and (self.depth or any(not any(y is t.stmt for y in x.after) for x in self.segs[self.at + 1:])):
            return None
        f = self.path(a[0])
        f = f and os.path.normpath(f)
        if not f or '/' not in self.expand(a[0]) or None in self.wrote or any(f == w or f.startswith(w + '/') for w in self.wrote):
            return None
        try: text = open(f, errors='replace').read()
        except OSError: return None
        segs, err = parse(text, self.depth + 1, t.scopes, t.loop)
        for x in segs: x.piped = x.piped or t.piped
        return None if err or any(prog(x)[:1] in (['return'], ['exit']) for x in segs) else segs

    def _took(self, names, every=False):
        """Make names, or with every each variable, unknown from here on: a command set them where it can't follow (Seg.sets)."""
        if every:
            self.any, self.vars = True, {k: Unseen(v) for k, v in self.vars.items()}
            for k in self.vars: self.changed(k)
        for n in names:
            self.vars[n] = Unseen(self.vars.get(n, ''))
            self.changed(n)
        if self.in_body(): self.func_vars.update(names); self.func_any = self.func_any or every

    def _repeat(self, loop):
        """Enter a loop's body, which runs again after itself: what it changes is unknown at its start. That is what its commands change outside
        their own isolating scopes and function bodies, the variables of the loops inside it, the bodies of functions defined before it that it calls,
        and, when it calls any function, the body of each function it defines."""
        def reach(t, scope):  # the scopes inside scope that t's effects pass on their way out to it, and the one that stops them, if any
            inner = t.scopes[t.scopes.index(scope) + 1:]
            n = next((i for i, x in enumerate(inner) if x[1] == ISOLATING or x[1] == CONDITIONAL and x[2]), len(inner))
            return inner[:n], inner[n:n + 1]
        body, defined = [t for t in self.segs[self.at:] if loop in t.scopes], {}
        for t in body:  # each function the body defines: its commands whose effects reach its caller, with the scopes they pass
            if (stop := reach(t, loop)[1]) and stop[0][1] == CONDITIONAL and not (r := reach(t, stop[0]))[1]:
                defined.setdefault(stop[0][2], []).append((t, r[0]))
        def take(t, near):
            p = prog(t)
            call = bool(p[:1]) and p[0] in self.funcs
            names = {x.split('=', 1)[0] for x in self._assignments(t)} | {x[2] for x in near if x[1] == LOOP and x[2]} | (self.func_vars if call else set())
            for n in names: self.vars[n] = Maybe(self.vars.get(n, '')); self.changed(n)
            self._took(t.sets, t.sets_any or call and self.func_any)
            if p[:1] in (['cd'], ['pushd'], ['popd']) or call and self.func_moves:
                self.dirs, self.vars['PWD'], self.vars['OLDPWD'] = Lost(f"the loop around it runs `{' '.join(p)}`" + (', a function that runs a cd' if call else '')), Maybe(''), Maybe('')
                self.changed(); self.changed('PWD'); self.changed('OLDPWD')
        calls = False
        for t in body:
            if not (r := reach(t, loop))[1]:
                take(t, r[0])
                calls = calls or prog(t)[:1] and (prog(t)[0] in defined or prog(t)[0] in self.funcs)
        for t, near in [f for fs in defined.values() for f in fs] if calls else ():
            take(t, near)

    def enter(self, scopes):
        """Leave the scopes not in scopes, innermost first, and enter the new ones."""
        n = 0
        while n < min(len(self.scopes), len(scopes)) and self.scopes[n][0] == scopes[n]: n += 1
        ran = scopes[n][3][2] if scopes[n:] and scopes[n][1] == CONDITIONAL and not scopes[n][2] and len(scopes[n][3]) > 2 else None  # entering the right side of a ||
        k = self.skip
        lingers = k and not any(x is k.stmt for x in self.after) and not (k.sure and _within(k.after, self.after))  # a command not run only after it runs where its chain may stop too
        if lingers and ran is not None: self.skip = lingers = None  # the right side of an || runs only where it stopped
        carry = None
        for i in range(len(self.scopes) - 1, n - 1, -1):
            if lingers and i < k.depth:  # leaving the scope it ran in: the chain stopped in it
                self.skip, lingers = self._stopped(self.scopes[:i + 1]), None
            rec = self.scopes[i]
            (sid, kind, name, items), before, moved, vars, set_in, any_, ends = rec
            if kind == CONDITIONAL and not name:  # a branch: what follows runs where any arm of its if or case ends, or where it began when none may run
                group, arms = items[:2] or (sid, None)
                ends, self.dead = ends + [None if self.dead else (self.dirs, self.vars, self.any)], False
                if i == n and scopes[n:] and scopes[n][1] == CONDITIONAL and not scopes[n][2] and scopes[n][3][:1] == (group,):
                    carry = before, vars, set_in, any_, ends  # the next arm starts where this one did
                    self.dirs, self.vars, self.any = before, dict(vars), any_
                    continue
                states = ([(before, vars, any_)] if arms is None or len(ends) < arms else []) + [x for x in ends if x]  # an arm without a command isn't walked
                states = states or [(before, vars, any_)]  # every arm exits: nothing after it runs
                self.dirs, self.any = _union(*(x[0] for x in states)), any(x[2] for x in states)
                self.vars = {**vars, **{v: self._join(v, states) for v in set_in}}
                continue
            if kind == ISOLATING or not moved or self.dry and kind == CONDITIONAL and name:  # a body takes its callers' dirs; a call's aren't lost to a body not yet called
                self.dirs = before
            elif moved:
                self.dirs = Lost('after a loop that runs a cd' if kind == LOOP else f'after the function `{name}`, whose body runs a cd')
            self.vars = vars if kind == ISOLATING else {**self.vars, **{v: Maybe(self.vars.get(v, '')) for v in set_in}}
            self.any, self.dead = any_ if kind == ISOLATING else self.any, False
        if lingers and len(scopes) == n: self.skip, lingers = self._stopped(self.scopes[:n]), None
        self.funcs |= {x[2] for x in scopes[n:] if x[2] and x[1] == CONDITIONAL}
        self.scopes = self.scopes[:n]
        for x in scopes[n:]:
            if carry and x is scopes[n]:
                self.scopes.append([x, carry[0], False, *carry[1:]])
            else:
                self.scopes.append([x, self.dirs, False, dict(self.vars), set(), self.any, []])
            if ran is not None and x is scopes[n] and (starts := [self.started[id(s)] for s in ran if id(s) in self.started]):  # where the left side may have failed
                self._resume(starts)
            if x[1] == LOOP:
                words = x[2] and self._listed(x[3])  # its words are expanded once, before the first pass
                self._repeat(x)
                if x[2]: self.vars[x[2]] = words; self.changed(x[2])  # each pass gives it another of its words
            if x[1] == CONDITIONAL and x[2]: self._bind(x[2]); self._at_calls(x[2])
            if x[2] == STDIN: self.dirs = Lost('in a script a shell reads from a heredoc or <<<')
            if x[2] == CHILD: args = [Unknown('a word the command starting this shell may give it')] * CAP if x[3] is None else self._args(x[3])[1:]  # past its $0
            if x[2] in (STDIN, CHILD): self.vars = {k: Maybe(v) for k, v in self.vars.items()} | {'PWD': _dir(self.dirs)}  # a shell's PWD is where it starts
            if x[2] == CHILD: self.vars |= {n: Many(f'${n}', args[i] if i < len(args) else ('',)) for i, n in enumerate(PARAMS)}
        if lingers: self._stopped(self.scopes)  # a scope it enters, whose leaving restores the cd's dirs, or the cd's own substitution

    def _join(self, n, states):
        """Variable n where the arms of an if or case meet, states: (dirs, variables, any) where each may end: a Many over what it holds in each, a Maybe
        where one can't be listed."""
        was, vals, unset, empty = (self.vars, self.any), [], False, False
        try:
            for _, self.vars, self.any in states:
                gone = n not in self.vars and n not in os.environ and not self.any
                v = ('',) if gone else self._var(n)  # bash expands an unset one to nothing
                if isinstance(v, Unknown):
                    return Maybe(was[0].get(n, ''))
                prev = self.vars.get(n)
                vals, unset = vals + list(v), unset or gone or getattr(prev, 'unset', False)
                empty = empty or not gone and '' in v and getattr(prev, 'empty', True)
        finally: self.vars, self.any = was
        m = Many(self.vars.get(n, ''), tuple(dict.fromkeys(vals)))
        m.unset, m.empty = unset, empty
        return m

    def _stopped(self, scopes):
        """What follows the pending Skip runs where its chain may have stopped too, recorded in scopes, the ones it runs in."""
        self._resume([(self.dirs, self.vars, self.any), *self.skip.stops], scopes)

    def _resume(self, states, scopes=None):
        """Go on where any of states, (dirs, variables, any), may stand: their dirs, each variable as any of them holds it (_join), recorded in scopes."""
        names = {k for x in states for k in {*x[1], *self.vars} if x[1].get(k) is not self.vars.get(k)}
        self.vars = {**self.vars, **{k: self._join(k, states) for k in names}}
        self.dirs, self.any = _union(*(x[0] for x in states)), any(x[2] for x in states)
        for k in names: self.changed(k, scopes)

    def _may_stop(self, t, before=None, sure=True):
        """After t, a cd or an assignment, what follows may run where its chain stopped (skip): at each command of the chain before it that
        may fail, at a pending Skip it continues, and at before, the state before t, when t itself may fail; sure: whether t can't fail for a
        command chained after it."""
        if sure: self.sure.add(id(t.stmt))
        on = self.skip and any(x is self.skip.stmt for x in t.after)
        if self.skip and not on:  # a command of a scope inside the pending one's chain: that one still holds
            return
        stops = [self.started[id(x)] for x in t.after if id(x) not in self.sure and id(x) in self.started] + (self.skip.stops if on else []) + [before] * bool(before)
        self.skip = Skip(t.stmt, stops, len(self.scopes), t.after, not before and (not on or self.skip.sure)) if stops else None

    def changed(self, var=None, scopes=None):
        """Record a cd (var None) or an assignment of var here in the scopes it changes what they leave behind (scopes: those it runs in, by
        default all entered), up to the innermost isolating one."""
        for x in reversed(self.scopes if scopes is None else scopes):
            if var is None: x[2] = True
            else: x[4].add(var)
            if x[0][1] == ISOLATING: return

    def in_body(self):
        """Whether the current command is in a function's body."""
        return any(x[0][2] and x[0][1] == CONDITIONAL for x in self.scopes)

    def reaches_caller(self):
        """Whether a cd here outlives the function body it is in: no isolating scope lies between them."""
        for x in reversed(self.scopes):
            if x[0][1] == ISOLATING: return False
            if x[0][2] and x[0][1] == CONDITIONAL: return True
        return False

    def _bind(self, f):
        """$1.. in function f's body: what any call of it gives each, '' past a call's words, nothing known without a call; a name a call sets for it
        (`D=x f`) can't be told."""
        calls = [c for _, c, _ in self.args.get(f, ())] or [[Unknown('a value no call on this line gives')] * CAP]
        for n in {n for *_, env in self.args.get(f, ()) for n in env}: self.vars[n] = Maybe(self.vars.get(n, '')); self.changed(n)
        for i, n in enumerate(PARAMS):
            vals = [c[i] if i < len(c) else ('',) for c in calls]
            lost = next((v for v in vals if isinstance(v, Unknown)), None)
            self.vars[n] = Many(f'${n}', tuple(dict.fromkeys(y for v in vals for y in v)) if lost is None else lost)  # as written, for each other reader
            self.changed(n)

    def _at_calls(self, f):
        """Function f's body runs where its calls run: every call's dirs, lost when one's are, the definition's without a call."""
        dirs = [d for d, *_ in self.args.get(f, ())]
        dirs = Lost(f"in the function `{f}`, called where it can't tell the dir") if not all(dirs) else tuple(dict.fromkeys(x for d in dirs for x in d)) or self.dirs
        if dirs != self.dirs:
            self.dirs, self.vars['PWD'], self.vars['OLDPWD'] = dirs, Many('$PWD', dirs or UNKNOWN), Maybe('')
            self.changed('PWD'); self.changed('OLDPWD')

    def _args(self, words):
        """The values a call's words give its parameters in turn; past a word bash may make other than one word of, none can be told."""
        out = []
        for w in words:
            vals = self.values(w)
            if self._splits(w, vals):
                return out + [vals if isinstance(vals, Unknown) else UNKNOWN] * CAP
            out.append(vals)
        return out

    def _splits(self, w, vals):
        """Whether bash may make other than one word of word w, which holds vals: a brace or glob, $@, or an unquoted value that may split, match or vanish."""
        return bool(re.search(r'[{*?[]', w.bare) or any(x[0] == 'opaque' or x[:2] in (('var', '@'), ('var', '*')) for x in w.parts) or
                    w.splits and ('IFS' in self.vars or isinstance(vals, Unknown) or any(not v or re.search(r'[\s*?[]', v) for v in vals)))

    def _assignments(self, t):
        """The NAME=value words of argv t that Where follows: a command of only those, or those after export, readonly, declare or a function's local."""
        words = t[1:] if t[:1] in (['export'], ['readonly'], ['declare']) or t[:1] == ['local'] and self.in_body() else t  # local fails outside a function
        return words if words and all(re.match(r'^\w+=', x) for x in words) else []

    def step(self, t):
        if words := self._assignments(t):
            for x in words:  # each value expanded as it is assigned
                n = x.split('=', 1)[0]
                v, vals = x[len(n) + 1:], self.values(x)
                text = self.expand(v)
                vals = vals if isinstance(vals, Unknown) else tuple(y[len(n) + 1:] for y in vals)
                self.passed = words is t and len(t) == 1  # D=$(x) exits as x does: what runs only after it exited 0 reads x's output
                ok = self.passed and self.values(v)
                self.passed = False
                end = self._before(v, True, None) if isinstance(vals, Unknown) else None  # bash doesn't split an assigned value
                self.vars[n] = text if vals == (text,) else Many(text, vals, ok and not isinstance(ok, Unknown) and ok != vals and (t.stmt, ok) or None, end)
                self.changed(n)
            if self.in_body(): self.func_vars.update(x.split('=', 1)[0] for x in words)
            sure = not any('$(' in x or '`' in x for x in words)  # D=$(x) fails as x does, and D is assigned all the same
            if not sure: self.started[id(t.stmt)] = (self.dirs, dict(self.vars), self.any)
            self._may_stop(t, sure=sure)
            return
        p = prog(t)
        self.dead = self.dead or p[:1] in (['exit'], ['return'], ['continue'], ['break']) and not t.after
        if p[:1] == ['shift'] and self.scopes and self.scopes[-1][0][2] in self.funcs:  # any other shift is unseen
            f, a = self.scopes[-1][0][2], operands(p[1:])
            n = int(a[0]) if a and a[0].isdigit() else 1
            self.args[f] = [(s, c[n:] if len(c) >= n else c, env) for s, c, env in self.args.get(f, [])]  # bash's shift past the words fails and shifts nothing
            self._bind(f)
            return
        if p[:1] and p[0] in self.funcs:  # a call runs a body here, maybe calling another: what any of them changes can't be told
            env = [x.split('=', 1)[0] for x in t[:len(t) - len(p)] if re.match(r'^\w+=', x)]
            self.called.setdefault(p[0], []).append((self.dirs, self._args(operands(p[1:])), env))
            if self.func_moves:
                self.dirs, self.moved = Lost(f'after `{p[0]}`, a function that runs a cd'), True
                self.changed()
            for v in self.func_vars: self.vars[v] = Maybe(self.vars.get(v, '')); self.changed(v)
            if self.func_any: self._took((), True)
            return
        if not t.after: self.made.update((m[1], [x[0] for x in self.scopes]) for m in makes(p, self))  # a mkdir a test may skip makes none
        if p[:1] not in (['cd'], ['pushd'], ['popd']):
            return
        self.moved, self.func_moves = True, self.func_moves or self.reaches_caller()
        a = [x for x in operands(p[1:]) if x not in ('-P', '-L', '-e', '--')]
        to = a[0] if a else '~' if p[0] == 'cd' else '-'
        self.changed()
        old, back, spots, before = self.dirs, p[0] == 'popd' or to[:1] in '-+', self._spots(p[0], to), (self.dirs, dict(self.vars), self.any)
        if spots is not None:
            self.dirs = spots[0] or old
        elif old:  # a cd from a lost dir keeps the cause that lost it
            self.dirs = Lost(f"after `{' '.join(p)}`" + ('' if back else ", whose target it can't read"))
        for n, dirs in (('OLDPWD', old), ('PWD', self.dirs)):
            self.vars[n] = _dir(dirs)
            self.changed(n)
        if spots and spots[0]: self._may_stop(t, spots[1] and before)
        else: self.sure.add(id(t.stmt)); self.skip = None
        if self.reaches_caller(): self.func_vars.update(('PWD', 'OLDPWD'))

    def _spots(self, verb, to):
        """(the folders a cd, verb to word to, may land in: each value it lists, from each of dirs; whether it may fail), or None for a target the
        line doesn't list or a piece may name. An empty value unquoted goes home, as a cd with no word; quoted, bash refuses it, as a
        folder that isn't there and no mkdir, git clone or git worktree add surely run before it on the line makes (unchained, in a scope it runs in)."""
        vals = None if verb == 'popd' or to[:1] in '-+' else self.values(to)
        if vals is None or isinstance(vals, Unknown):
            return None
        splits = getattr(to, 'splits', False)
        out = []
        for v in (os.path.expanduser(v or '~') for v in vals if v or splits):
            if PIECE in v or not os.path.isabs(v) and not self.dirs:
                return None
            out += [os.path.normpath(os.path.join(x, v)) for x in ((v,) if os.path.isabs(v) else self.dirs)]
        here = [x[0] for x in self.scopes]  # a folder made in a scope this command isn't in (an arm, a loop) may not be there
        there = lambda d: os.path.isdir(d) or any((m == d or m.startswith(d + '/')) and here[:len(s)] == s for m, s in self.made.items())
        return tuple(dict.fromkeys(out)), '' in vals and not splits or not all(map(there, out))


def _trim(v, op, pat):
    """${v<op>pat}, op one of # ## % %%: v without the shortest or longest start or end that the glob pat matches."""
    start = op[0] == '#'
    for i in range(len(v) + 1) if op in ('#', '%%') else range(len(v), -1, -1):
        if fnmatch.fnmatchcase(v[:i] if start else v[i:], pat):
            return v[i:] if start else v[:i]
    return v


def _replaced(v, pat, new, every):
    """${v/pat/new}, or with every ${v//pat/new}: each longest match of the glob pat replaced, from the left."""
    out, i = '', 0
    while i < len(v):
        j = next((j for j in range(len(v), i, -1) if fnmatch.fnmatchcase(v[i:j], pat)), None)
        if j is None:
            out, i = out + v[i], i + 1
        else:
            out, i = out + new, j
            if not every:
                break
    return out + v[i:]


def _union(*dirs):
    """Where.dirs of a command that may run where any of dirs says: their folders, or the first Lost."""
    lost = [d for d in dirs if isinstance(d, Lost)]
    return lost[0] if lost else tuple(dict.fromkeys(x for d in dirs for x in d))


def _within(guard, after):
    """Whether a command running after the statements after (Seg.after) only runs once every statement of guard exited 0."""
    return all(any(y is x for y in after) for x in guard)


def _one(dirs):
    """The one folder of dirs, else a Lost naming them."""
    return dirs[0] if len(dirs) == 1 else Lost('it may run in any of ' + ', '.join(f'`{x}`' for x in dirs))


def _dir(dirs):
    """Where.dirs as $PWD's value: its one folder, a Many over several, a Maybe when they can't be told."""
    return Maybe('') if not dirs else dirs[0] if len(dirs) == 1 else Many('$PWD', dirs)


def _toplevel(d):
    return subprocess.run(['git', '-C', d, 'rev-parse', '--show-toplevel'], capture_output=True, text=True).stdout.strip() or None


def git_argv(t, where):
    """(git dir, -c overrides, subcommand, its arguments) of a git argv run at where (a Where), past its global options (each -C
    applies in turn, from each folder the one before may name; the dir is a Lost naming them when it may be several, None when Where can't
    tell it); a configured alias (`git config alias.p push`, or `-c alias.p=push`) is expanded, so `git p` is checked as the push it runs."""
    g = git_globals(t)
    overrides = dict(g[i + 1].split('=', 1) for i in range(len(g) - 1) if g[i] == '-c' and '=' in g[i + 1])
    dirs = where.dirs
    for i in range(len(g) - 1):
        if g[i] == '-C' and dirs is not None:
            vals = where.values(g[i + 1])
            vals = None if isinstance(vals, Unknown) or any(PIECE in v or NEW in v for v in vals) else [os.path.expanduser(v) for v in vals]
            dirs = None if vals is None or not dirs and not all(map(os.path.isabs, vals)) else tuple(dict.fromkeys(os.path.normpath(os.path.join(d, v)) for v in vals for d in ((v,) if os.path.isabs(v) else dirs)))
    git_dir = _one(dirs) if dirs else None
    a = t[1 + len(g):]
    if not a:
        return git_dir, overrides, '', []
    sub, rest = a[0], a[1:]
    alias = '' if sub in _builtins() else overrides.get(f'alias.{sub}') or \
        subprocess.run(['git', '-C', git_dir or '/', 'config', '--get', f'alias.{sub}'], capture_output=True, text=True).stdout.strip()
    if alias and not alias.startswith('!'):
        words = alias.split()
        sub, rest = words[0], words[1:] + rest
    elif alias:  # a shell alias: its first command's verb
        inner = prog((segments(alias[1:]) or [['']])[0])
        if inner[:1] == ['git']:
            return git_argv(inner + rest, where)
    return git_dir, overrides, sub, rest


VALUED = {'mkdir': ('-m', '--mode', '--context'), 'worktree': ('-b', '-B', '--reason'),
          'clone': ('-b', '--branch', '-o', '--origin', '-c', '--config', '-u', '--upload-pack', '-j', '--jobs', '--depth', '--reference', '--reference-if-able',
                    '--separate-git-dir', '--template', '--shallow-since', '--shallow-exclude', '--filter', '--server-option', '--bundle-uri', '--ref-format', '--revision')}  # the options that take the next word


def makes(t, where):
    """The folders argv t makes, run at where (a Where): a mkdir's, a git clone's (its folder, else its source's name) and a git worktree add's,
    each read from the folder git -C names, as (kind, folder, base, source): base the folder it is read from, source a clone's URL or path as
    written; none for a word or a folder it can't tell."""
    g = git_argv(t, where) if t[:1] and os.path.basename(t[0]) == 'git' and {'clone', 'worktree'} & set(t) else (None, {}, '', [])
    if t[:1] == ['mkdir']:
        kind, bases, a = 'mkdir', where.dirs or (), t[1:]
    elif g[2] == 'clone' or g[2] == 'worktree' and g[3][:1] == ['add']:
        kind, bases, a = g[2], (g[0],) if g[0] else (), g[3][g[2] == 'worktree':]
    else:
        return []
    a = operands(a)
    words = [x for i, x in enumerate(a) if x[:1] != '-' and (a[i - 1] if i else '') not in VALUED[kind]]
    vals = [() if isinstance(v := where.values(x), Unknown) else [os.path.expanduser(y) for y in v] for x in words]
    if kind == 'mkdir':
        pairs = [('', x) for v in vals for x in v]
    elif kind == 'worktree':
        pairs = [('', x) for x in vals[0]] if vals else []
    else:  # git clone's folder, else its source's name
        pairs = [(src, x) for src in vals[0] for x in (vals[1] if vals[1:] else [re.sub(r'(\.git)?/*$', '', src).rsplit('/', 1)[-1]])] if vals else []
    return [(kind, os.path.normpath(os.path.join(d, x)), d, src) for d in bases or ('',) for src, x in pairs if d or os.path.isabs(x)]


def opt(t, names):
    """Values of options in names, in --x v, --x=v and -Xv forms."""
    vals = []
    for i, a in enumerate(t):
        for n in names:
            if a == n and i + 1 < len(t): vals.append(t[i + 1])
            elif n.startswith('--') and a.startswith(n + '='): vals.append(a[len(n) + 1:])
            elif not n.startswith('--') and a.startswith(n) and len(a) > len(n): vals.append(a[len(n):])
    return vals

NO_TEXT = re.compile(r'(?:repos/[^/]+/[^/]+/(?:.+/)?(?:reactions|rerun[\w-]*|dispatches|labels|assignees|requested_reviewers)(?:/[^/]+)?'
                     r'|repos/[^/]+/[^/]+/(?:collaborators|invitations)/[^/]+|user/repository_invitations/\d+'
                     r'|repos/[^/]+/[^/]+/branches/[^/]+/protection(?:/.+)?'
                     r'|repos/[^/]+/[^/]+/actions/(?:runs/\d+/(?:cancel|force-cancel)|workflows/[^/]+/(?:enable|disable)))')
TEXT_FREE = {
    'default_branch', 'delete_branch_on_merge', 'allow_squash_merge', 'allow_merge_commit', 'allow_rebase_merge',  # PATCH repos/o/r
    'allow_auto_merge', 'allow_update_branch', 'has_issues', 'has_projects', 'has_wiki', 'has_discussions',  # PATCH repos/o/r
    'ref', 'sha', 'force',  # repos/o/r/git/refs
    'enabled', 'allowed_actions', 'default_workflow_permissions', 'can_approve_pull_request_reviews',  # repos/o/r/actions/permissions...
    'github_owned_allowed', 'verified_allowed',  # repos/o/r/actions/permissions/selected-actions
    'permission', 'permissions',  # collaborators, teams
    'base', 'milestone', 'labels', 'assignees', 'assignee', 'maintainer_can_modify',  # PATCH repos/o/r/issues/N and pulls/N
    'type',  # PATCH repos/o/r/issues/N
    'reviewers', 'team_reviewers',  # repos/o/r/pulls/N/requested_reviewers
}

def field_name(v):
    """The name a `gh api` field value sets: its text before `=`, cut at the first `[` (`labels[]=x`, `permissions[push]=true`)."""
    return v.split('=', 1)[0].split('[', 1)[0]

TEXT_FREE_MUTATIONS = {'addReaction', 'removeReaction', 'resolveReviewThread', 'unresolveReviewThread'}
# an innermost `{...}` of a GraphQL document with what opens it: a mutation or a fragment on Mutation (own), an inline fragment, or else a field
SELECTION = re.compile(r'(?:(?P<own>\bmutation\b\s*\w*|\bfragment\s+\w+\s+on\s+Mutation)|(?P<inline>\.\.\.(?:\s*on\s+\w+)?))?\s*\{(?P<body>[^{}]*)\}')

def mutation_fields(q):
    """The fields a GraphQL document's mutations run, fragments included, not those they select in the results; q: its text without strings, comments and commas."""
    q = re.sub(r'@\s*\w+|\((?:[^()]|\([^()]*\))*\)', ' ', q)  # directives and arguments
    names = []
    while m := SELECTION.search(q):
        if m['own']: names += re.sub(r'\.\.\.\s*\w+|\w+\s*:', ' ', m['body']).split()  # without fragment spreads and aliases
        q = f"{q[:m.start()]} {m['body'] if m['inline'] else ''} {q[m.end():]}"
    return names

def graphql_posts(fields, inputs, cwd):
    """A GraphQL call posts text when its query, literal or read from a file (relative to cwd, the dir the command runs in), is a mutation with any
    operation outside TEXT_FREE_MUTATIONS."""
    queries = [v for v in fields if not v.startswith('query=@')]
    try:
        path = lambda f: os.path.join(cwd or '', os.path.expanduser(f)) if cwd or os.path.isabs(os.path.expanduser(f)) else None
        queries += [open(path(v[len('query=@'):])).read() for v in fields if v.startswith('query=@')]
        queries += [str(json.load(open(path(f))).get('query', '')) for f in inputs]  # --input is a JSON request body
    except (OSError, ValueError, AttributeError, TypeError):
        return True  # stdin, an unreadable file or a body that isn't a JSON object: treated as a post
    for q in queries:
        q = re.sub(r'"""[\s\S]*?"""|"(?:\\.|[^"\\])*"|#[^\n]*|,', ' ', q)  # a field name hides in neither a string nor a comment; a comma is a space
        if re.search(r'\bmutation\b', q):
            names = mutation_fields(q)
            if not names or set(names) - TEXT_FREE_MUTATIONS:
                return True
    return False

DISCUSSION_MUTATION = re.compile(r'\b(?:add|update)DiscussionComment\b')

def graphql_endpoint(ep):
    """Whether a `gh api` endpoint is GitHub's GraphQL one, in each form gh takes: graphql, /graphql, a full URL, GHES's api/graphql."""
    return bool(re.fullmatch(r'(?:https?://[^/]+)?/?(?:api/)?graphql', ep.split('?')[0]))

def names_discussion_mutation(rest, cwd, mutation=DISCUSSION_MUTATION):
    """Whether a `gh api` GraphQL request's query names mutation (by default one that posts or edits a GitHub Discussion comment, discussion-post makes
    those) anywhere, as GitHub reads it: a query field's text, the file a -F query=@ field reads, or the --input body's query, JSON-decoded
    (files relative to cwd); None when a file can't be read, so it can't be told."""
    queries = [v[len('query='):] for v in opt(rest, ['-f', '--raw-field', '-F', '--field']) if v.startswith('query=')]
    try:
        path = lambda f: os.path.join(cwd or '', os.path.expanduser(f)) if cwd or os.path.isabs(os.path.expanduser(f)) else None
        queries += [open(path(v[len('query=@'):])).read() for v in opt(rest, ['-F', '--field']) if v.startswith('query=@')]
        for f in opt(rest, ['--input']):
            body = open(path(f)).read()
            try: body = json.loads(body)
            except ValueError: pass  # GitHub refuses a body that isn't JSON; its text is searched as it stands
            queries.append(str(body.get('query', '')) if isinstance(body, dict) else str(body))
    except (OSError, TypeError):
        return None
    return any(mutation.search(q) for q in queries)

def discussion_post(t):
    """('add', <discussion URL or owner/repo#N>, draft) or ('edit', <comment node id>, draft) of a `discussion-post` argv; None for any
    other argv, or its --help."""
    t = script(prog(t))
    if not t or os.path.basename(t[0]) != 'discussion-post' or '--help' in t or '-h' in t:
        return None
    a = t[1:]
    if a[:1] == ['--edit']:
        return ('edit', *a[1:3]) if len(a) == 3 else ('edit', '', '')
    return ('add', *a[:2]) if len(a) == 2 else ('add', '', '')

@functools.cache
def discussion_thread_of(ref):
    """owner/repo#N a discussion reference names (thread-context --ref: owner/repo#N or a discussion URL, an organization's too); None
    when it names none or can't be read."""
    tc = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), 'bin', 'thread-context')
    try: r = subprocess.run([tc, '--ref', ref], capture_output=True, text=True, timeout=60)
    except (OSError, subprocess.TimeoutExpired): return None
    return r.stdout.strip() if r.returncode == 0 and re.fullmatch(r'[\w.-]+/[\w.-]+#\d+', r.stdout.strip()) else None

def api_call(rest, cwd=None):
    """(method, endpoint, fields, inputs, posts) of `gh api <rest>`. It posts text when it is a GraphQL mutation, or a POST,
    PATCH or PUT that isn't a reaction, rerun, dispatch, label, assignee, review request, collaborator, invitation, branch protection, run
    cancel or workflow enable or disable, nor one with fields and no --input whose every field name is in TEXT_FREE (a name computed when it
    runs is none). cwd: where the command runs, for the files a GraphQL query is read from; None when unknown, so a relative file counts as a post."""
    method = (opt(rest, ['-X', '--method']) or [''])[-1].upper()
    fields = opt(rest, ['-f', '--raw-field', '-F', '--field'])
    inputs = opt(rest, ['--input'])
    if not method: method = 'POST' if fields or inputs else 'GET'
    pos = [x for i, x in enumerate(rest) if not x.startswith('-') and (i == 0 or rest[i - 1] not in
           ('-X', '--method', '-f', '--raw-field', '-F', '--field', '--input', '-H', '--header', '-q', '--jq', '-t', '--template', '--hostname', '--cache', '-p', '--preview'))]
    ep = pos[0] if pos else ''
    if ep == 'graphql':
        posts = graphql_posts(fields, inputs, cwd)
    else:
        path = re.sub(r'^(?:https?://[^/]+)?/?(?:api/v3/)?', '', ep).split('?')[0]
        merges = re.fullmatch(r'repos/[^/]+/[^/]+/(?:pulls/\d+/merge.*|merges)', path)  # it merges, and the merge checks run only on `gh pr merge`
        no_text = fields and not inputs and not merges and all(field_name(v) in TEXT_FREE for v in fields)
        posts = method in ('POST', 'PATCH', 'PUT') and not NO_TEXT.fullmatch(path) and not no_text
    return method, ep, fields, inputs, posts

def repo_name(r):
    """owner/repo a gh repository value names: [HOST/]OWNER/REPO or a URL."""
    return '/'.join(re.sub(r'(\.git)?/*$', '', r).split('/')[-2:])

def gh_repo(args, env, origin):
    """owner/repo a gh command with args acts on, as gh picks it: its -R, else GH_REPO set on the command or inherited (both
    [HOST/]OWNER/REPO or a URL), else the checkout's origin (origin(): its URL, read only then)."""
    if r := (opt(args, ['--repo', '-R']) or [None])[-1] or env.get('GH_REPO', os.environ.get('GH_REPO')):
        return repo_name(r)
    m = re.search(r'github\.com[:/]([\w.-]+/[\w.-]+?)(\.git)?$', origin())
    return m.group(1) if m else None

def gitlab_repo(a, origin):
    """`gitlab.com/<namespace>/<project>` a glab command acts on: its -R value (a path or URL), else the cwd's origin."""
    repo = (opt(a, ['--repo', '-R']) or [None])[-1]
    if repo:
        repo = re.sub(r'^(https://)?gitlab\.com/', '', repo)
    else:
        repo = (re.search(r'gitlab\.com[:/](.+?)(?:\.git)?$', origin()) or [None, None])[1]
    return 'gitlab.com/' + repo.strip('/') if repo and '://' not in repo else None

def api_opens(ep, rest, env, origin):
    """(repo, 'issue' or 'pr') a `gh api` or `glab api` POST to ep opens, in each form the CLIs take (a full URL, a leading slash, an api/v3/
    or api/v4/ prefix, a query, gh's {owner}/{repo} from GH_REPO or the checkout (origin, as gh_repo), glab's :fullpath or :id, a GitLab host from --hostname or GITLAB_HOST);
    None for any other endpoint, repo None when it can't be told (a project's numeric id)."""
    host, path = re.match(r'(?:https?://([^/]+))?/?(?:api/v[34]/)?([^?]*)', ep).groups()
    if (m := re.fullmatch(r'repos/([^/]+/[^/]+)/(issues|pulls)', path)):
        base = gh_repo(rest, env, origin) or ''
        repo = m[1].replace('{owner}', base.split('/')[0]).replace('{repo}', base.split('/')[-1]) if base else m[1]
        return (None if '{' in repo else repo if host in (None, 'api.github.com') else f'{host}/{repo}'), 'pr' if m[2] == 'pulls' else 'issue'
    if (m := re.fullmatch(r'projects/([^/]+)/(issues|merge_requests)', path)):
        import urllib.parse
        project = urllib.parse.unquote(m[1])
        host = host or (opt(rest, ['--hostname']) or [None])[-1] or env.get('GITLAB_HOST') or os.environ.get('GITLAB_HOST') or 'gitlab.com'
        repo = gitlab_repo(rest, origin) if project in (':fullpath', ':id') else f"{re.sub(r'^https?://|/+$', '', host)}/{project}" if '/' in project else None
        return repo, 'pr' if m[2] == 'merge_requests' else 'issue'
    return None

def env_of(t):
    """The variables a simple command sets for itself (`GH_REPO=o/r gh ...`)."""
    return {x.split('=', 1)[0]: x[x.index('=') + 1:] for x in t[:len(t) - len(prog(t))] if re.match(r'^\w+=', x)}

def origin(d):
    """The origin remote's URL of the checkout at d; '' without one."""
    return subprocess.run(['git', '-C', d, 'remote', 'get-url', 'origin'], capture_output=True, text=True).stdout.strip()

def _named_host(r, p):
    """The host a -R or GH_REPO value names (a URL, git@host:path, gh's HOST/OWNER/REPO, a glab path whose first part has a dot,
    which glab can't tell from a dotted group either); None when it names none, '' when it can't be read."""
    if m := re.match(r'(?:[a-z][\w+.-]*://)?[^@/]+@([^/:]+)[:/]|[a-z][\w+.-]*://([^/:]+)', r):
        return m[1] or m[2]
    if '://' in r or '@' in r: return ''
    parts = r.strip('/').split('/')
    return parts[0] if (len(parts) >= 3 if p == 'gh' else '.' in parts[0]) else None

def public_host(t):
    """Whether every host the gh or glab command t names is the CLI's public one (github.com, api.github.com; gitlab.com): an API
    endpoint's URL, each --hostname, a host in each -R or in GH_REPO, and GH_HOST (gh) or GITLAB_HOST and GL_HOST (glab), set on
    the command or in this environment. One naming another host, or one that can't be read, and it isn't; which of them the CLI
    would use isn't guessed."""
    env, a = env_of(t), prog(t)
    p, rest = os.path.basename(a[0]), a[1:]
    get = lambda k: env.get(k, os.environ.get(k))
    ep = api_call(rest[1:])[1] if rest[:1] == ['api'] else ''
    hosts = ([(re.match(r'https?://([^/]+)', ep) or [None, ''])[1]] if '://' in ep else []) + opt(rest, ['--hostname']) \
        + [h for r in opt(rest, ['--repo', '-R']) + ([get('GH_REPO')] if p == 'gh' and get('GH_REPO') else []) if (h := _named_host(r, p)) is not None] \
        + [v for k in (('GH_HOST',) if p == 'gh' else ('GITLAB_HOST', 'GL_HOST')) if (v := get(k))]
    public = ('github.com', 'api.github.com') if p == 'gh' else ('gitlab.com',)
    return all(re.sub(r'^https?://|/+$', '', h).lower() in public for h in hosts)

def watchable(repo):
    """True for a repo a watcher reads: owner/repo on github.com, or gitlab.com/<path>."""
    return bool(repo) and (repo.startswith('gitlab.com/') or bool(re.fullmatch(r'[\w.-]+/[\w.-]+', repo)))

def opened(t, d):
    """(repo, the options that keep its URL out of the output) of the issue, PR or MR the simple command t, run in d, opens (gh or
    glab create, or an API POST, as api_opens reads it); None when it opens none. repo is None when it can't be told."""
    env, a = env_of(t), prog(t)
    if not a or os.path.basename(a[0]) not in ('gh', 'glab') or '--help' in a or '-h' in a:
        return None
    p, a, here = os.path.basename(a[0]), a[1:], lambda: origin(d) if d else ''
    if a[:1] == ['api']:
        method, ep = api_call(a[1:])[:2]
        if method != 'POST' or not (o := api_opens(ep, a[1:], env, here)):
            return None
        return o[0], ('--jq', '-q', '--template', '-t', '--silent')
    if a[1:2] == ['create'] and a[0] in (('issue', 'pr') if p == 'gh' else ('issue', 'mr')):
        return gh_repo(a[2:], env, here) if p == 'gh' else gitlab_repo(a[2:], here), ('--web', '-w') if p == 'gh' else ('--web',)
    return None

PLAIN = ("only a plain create starts its work folder's watcher by itself: the command is exactly zero or more `cd /abs/dir && `, then "
         "gh or glab and its words (bare, '…', \"…\" without $, ` or \\, or \"$(cat <file>)\"), then at most one stderr redirect (2>&1, "
         "2>/dev/null, 2>/abs/file); no other $, `, >, <, ;, |, &, newline or parenthesis, and no output filter (--jq, -q, --silent, "
         "--template, --web); run in a task's work folder, on github.com or gitlab.com: every host it names (its URL, "
         "--hostname, -R, GH_REPO, GH_HOST, GITLAB_HOST, GL_HOST) is that one")
_BARE = r"[A-Za-z0-9_./:@=+,%-]"  # one character of a bare word
_ERR = rf"2>(?:&1|/dev/null|\s?/{_BARE}+)"
PLAIN_TEXT = re.compile(rf"""[ \t]*(?:cd[ \t]+/{_BARE}+(?:[ \t]+{_ERR})?[ \t]+&&[ \t]+)*(?:gh|glab)"""  # each piece of a word one way only: no backtracking blowup
                        rf"""(?:[ \t]+(?:{_BARE}|'[^'\n]*'|"[^"$`\\\n]*"|"\$\(cat {_BARE}+\)")+)*(?:[ \t]+{_ERR})?[ \t]*""")

def plain_create(cmd, cwd):
    """The task's work folder whose watcher post-bash-register adds the thread to, starting or reviving it, when the command text
    (run from cwd) is a plain create, the whole of it matching PLAIN_TEXT (PLAIN says which); None for any other command."""
    if not PLAIN_TEXT.fullmatch(cmd):
        return None
    where = Where(cwd)
    for t in where.walk(segments(cmd)):
        if t[:1] in (['gh'], ['glab']) and (o := opened(t, where.dir)):
            repo, filters = o
            ok = watchable(repo) and public_host(t) and not any(f in t or opt(t, [f]) for f in filters)
            return ok and where.dir and work_folder.task_of(where.dir) or None
    return None

def lint_kind(path):
    """The `--kind` the draft at path was last linted with (its <path>.lint), or None."""
    try: flags = open(path + '.lint').read().split()
    except OSError: return None
    return next(iter(flags[flags.index('--kind') + 1:][:1]), None) if '--kind' in flags else None


def new_post_drafts(t):
    """Draft files a gh or discussion-post argv posts as something new (an issue, PR, comment or review): each draft is posted as new once, edits may repeat."""
    if (dp := discussion_post(t)) and dp[0] == 'add':
        return [dp[2]]
    t = prog(t)
    if not t or os.path.basename(t[0]) != 'gh' or '--help' in t or '-h' in t:
        return []
    a = t[1:]
    if a[:1] in (['issue'], ['pr']) and a[1:2] and a[1] in ('comment', 'create', 'review'):
        return [] if '--edit-last' in a and '--create-if-none' not in a else opt(a[2:], ['--body-file', '-F'])  # --create-if-none may create
    if a[:1] == ['api']:
        method, _, _, inputs, posts = api_call(a[1:])
        if posts and method == 'POST':
            return [v[len('body=@'):] for v in opt(a[1:], ['-F', '--field']) if v.startswith('body=@')] + inputs
    return []


def transcript(d):
    path = d.get('transcript_path') or ''
    if d.get('agent_id'):  # a subagent's context holds only its own reads and skills
        path = d.get('agent_transcript_path') or os.path.join(os.path.dirname(path), d.get('session_id', ''), 'subagents', f"agent-{d['agent_id']}.jsonl")
    return path if path and os.path.isfile(path) else None


def in_place(a):
    """sed arguments a edit their files in place: -i, -i.bak, -ni, --in-place[=suffix]."""
    return any(re.fullmatch(r'-[A-Za-z]*i.*|--in-place(=.*)?', x) for x in a)


def sed_files(a):
    """sed's file operands in its arguments a: its script (each -e or -f value, else the first operand) is not one, nor
    BSD sed's empty suffix after -i (`sed -i '' ...`)."""
    files, script, it, prev = [], False, iter(a), ''
    for x in it:
        if x in ('-e', '-f', '--expression', '--file') or re.fullmatch(r'-[A-Za-z]*[ef]', x):
            script = next(it, None) is not None
        elif x.startswith(('--expression=', '--file=')) or re.fullmatch(r'-[A-Za-z]*[ef].+', x):
            script = True
        elif x == '' and re.fullmatch(r'-[A-Za-z]*i', prev):
            pass
        elif not x.startswith('-'):
            files.append(x)
        prev = x
    return files if script else files[1:]


WRITES = re.compile(r'\d*(>>?|>\||&>>?|>&)')  # a redirect that writes to the word after it


def written_files(t):
    """The files a command (argv t, after prog) writes: its redirect targets, tee's files, an in-place sed's files, cp, mv
    and install's destination (-t <dir> included). Redirect operators and their targets are not operands; /dev/ and &N aren't files."""
    out, args, i = [], [], 1
    while i < len(t):
        x, nxt = t[i], t[i + 1] if i + 1 < len(t) else None
        if re.fullmatch(r'\d+', x) and nxt is not None and nxt[:1] in '<>&':  # the fd number of `2>`
            i += 1
        elif WRITES.fullmatch(x):
            if nxt is not None and not nxt.startswith('/dev/') and not re.fullmatch(r'\d+|-', nxt):
                out.append(nxt)
            i += 2
        elif re.fullmatch(r'\d*(<<?<?|<&|<>)', x):
            i += 2
        else:
            args.append(x)
            i += 1
    p, files = os.path.basename(t[0]) if t else '', [x for x in args if not x.startswith('-')]
    if p == 'tee':
        out += files
    elif p == 'sed' and in_place(args):
        out += sed_files(args)
    elif p in ('cp', 'mv', 'install'):
        out += opt(args, ['-t', '--target-directory'])[-1:] or files[-1:]
    elif p == 'rsync':
        out += files[-1:]
    elif p == 'tar' and (any(a in ('-x', '--extract', '--get') or (a.startswith('-') and not a.startswith('--') and 'x' in a[1:]) for a in args)
                         or (args and not args[0].startswith('-') and 'x' in args[0])):
        out += opt(args, ['-C', '--directory'])[-1:] or ['.']
    return out


def ssh_remote(t):
    """The segments of the command an `ssh [options] <host> <command...>` (argv t, after prog) runs there; [] for a login or another command."""
    if not t or os.path.basename(t[0]) != 'ssh':
        return []
    i = 1
    while i < len(t) and t[i].startswith('-'): i += 2 if re.fullmatch(r'-[BbcDEeFIiJLlmOoPpQRSWw]', t[i]) else 1
    return segments(' '.join(t[i + 1:])) if t[i + 1:] else []


def unread_instructions(paths, d):
    """For each of paths (a file, or a folder written into) that can't change yet: the AGENTS.md and CLAUDE.md at its git repo's root that
    this session's transcript shows no successful Read, cat or sed of since its last compaction. A path outside git, or in a repo whose
    root has neither, has none."""
    need = {}
    for path in paths:
        root = subprocess.run(['git', '-C', folder(path), 'rev-parse', '--show-toplevel'], capture_output=True, text=True).stdout.strip()
        need[path] = [f for f in (os.path.join(root, n) for n in ('AGENTS.md', 'CLAUDE.md')) if root and os.path.isfile(f)]
    names = {os.path.basename(g).encode() for files in need.values() for f in files for g in (f, os.path.realpath(f))}  # a symlink's target too
    t = names and transcript(d)
    seen = files_read(t, names) if t else set()
    unread = {path: [f for f in files if os.path.realpath(f) not in seen] for path, files in need.items()}
    return {path: files for path, files in unread.items() if files}


def read_first(unread):
    """The refusal naming every file of unread (unread_instructions'), or '' when there is none."""
    files = list(dict.fromkeys(f for x in unread.values() for f in x))
    whose = "this repo's" if len(set(map(os.path.dirname, files))) == 1 else "these repos'"
    return f"read {whose} instructions first, with the Read tool, and follow them: {', '.join(files)}" if files else ''


def files_read(path, names):
    """Real paths the transcript's Read calls, and its Bash cat and sed (not sed -i), read since its last compaction, leaving
    out calls whose result is an error; only lines naming one of names, or holding an error, are parsed."""
    seen, failed = set(), set()
    for l in rlines(path):  # last first: a call's result comes before the call
        if not any(k in l for k in (b'compact_boundary', b'isCompactSummary', b'"is_error":true', *names)):
            continue
        try:
            e = json.loads(l)
        except ValueError:
            continue
        if e.get('subtype') == 'compact_boundary' or e.get('isCompactSummary'):
            break
        content = (e.get('message') or {}).get('content') if isinstance(e.get('message'), dict) else None
        if not isinstance(content, list):
            continue
        for b in content:
            if not isinstance(b, dict):
                continue
            if b.get('type') == 'tool_result' and b.get('is_error'):
                failed.add(b.get('tool_use_id'))
            if b.get('type') != 'tool_use' or e.get('type') != 'assistant' or b.get('id') in failed:
                continue
            i, cwd = b.get('input') or {}, e.get('cwd') or '/'
            at = lambda x: os.path.realpath(os.path.join(cwd, os.path.expanduser(re.sub(r'^\$(PWD\b|\{PWD\})', lambda _: cwd, x))))
            if b.get('name') == 'Read' and i.get('file_path'):
                seen.add(at(str(i['file_path'])))
            elif b.get('name') == 'Bash':
                try:
                    segs = segments(str(i.get('command') or ''))
                except ValueError:
                    continue
                for s in segs:  # `cd <dir>` moves where the later commands' relative paths point
                    t = prog(s)
                    p, a = (os.path.basename(t[0]), t[1:]) if t else ('', [])
                    if p in ('cd', 'pushd') and a:
                        cwd = at(a[0])
                    elif p == 'cat':
                        seen |= {at(x) for x in a if not x.startswith('-')}
                    elif p == 'sed' and not in_place(a):
                        seen |= {at(x) for x in sed_files(a)}
    return seen
