"""pr-steps small's check that a diff changes docs or comments alone: the first changed line of the paths on stdin (a line each, from the
top of the checkout) that is code, printed as `-<line>` from base or `+<line>` from head, or nothing. A file in LANGS is compared whole,
base against head, with its comments cut, so a comment after code on its line is a comment too, and a `#!` first line is code. A file
of another language, or one holding what the lexer doesn't model (a / or < that may start a regex literal or JSX, a quote left open at
the end of its line, a heredoc, a YAML block scalar), gets the whole-line rule on its diff: a line that is blank or starts like a
comment (//, /*, *, # , -- , <!--) isn't code.
Usage: codeline.py <base> <head> < paths"""
import difflib, io, os, re, subprocess, sys, tokenize
from functools import partial

WHOLE_LINE = re.compile(r'\s*(//|/\*|\*(\s|/|$)|(#|--)(\s|$)|<!--|$)')
# line: its line comment; block: a block comment's ends; quotes: those a string opens with; multi: those whose string may span lines;
# word: a line comment starts only a word
JS = dict(line='//', block=('/*', '*/'), quotes='"\'`', multi='`', word=False)
CSS = dict(line=None, block=('/*', '*/'), quotes='"\'', multi='', word=False)
SH = dict(line='#', block=None, quotes='"\'', multi='"\'', word=True)
YAML = dict(line='#', block=None, quotes='"\'', multi='', word=True)
# words after which a / or < starts an expression, not a division or a comparison
KEYWORDS = {'return', 'typeof', 'case', 'in', 'of', 'delete', 'void', 'throw', 'new', 'yield', 'await', 'else', 'do', 'instanceof'}


class Unresolved(Exception):
    """The text holds syntax the lexer doesn't model."""


def expression_start(code):
    """Whether a / or < after code (its line so far, comments cut) starts an expression."""
    code = code.rstrip(); word = re.search(r'[\w$]+$', code)
    return word[0] in KEYWORDS if word else not code.endswith((')', ']'))


def lex(text, L):
    """text's lines with each comment cut (a block comment leaves a space)."""
    out, cur, i, n, state = [], [], 0, len(text), None  # state: None, 'block', or the quote of the open string
    while i < n:
        c = text[i]
        if c == '\n':
            if state and state != 'block' and state not in L['multi']: raise Unresolved
            line = ''.join(cur)
            if L is YAML and not state and re.search(r'(^|[\s:-])[|>][-+0-9]*$', line.rstrip()): raise Unresolved
            out.append(line); cur = []; i += 1
        elif state == 'block':
            end = text.startswith(L['block'][1], i)
            if end: state = None; cur.append(' ')
            i += len(L['block'][1]) if end else 1
        elif state:
            cur.append(c)
            if c == '\\' and text[i + 1:i + 2] not in ('', '\n') and not (L['word'] and state == "'"): cur.append(text[i + 1]); i += 1
            elif c == state: state = None
            i += 1
        elif c == '\\' and text[i + 1:i + 2] not in ('', '\n'): cur.append(text[i:i + 2]); i += 2
        elif L['block'] and text.startswith(L['block'][0], i): state = 'block'; i += len(L['block'][0])
        elif L['line'] and text.startswith(L['line'], i) and (not L['word'] or i == 0 or text[i - 1] in ' \t\n;'):
            while i < n and text[i] != '\n': i += 1
        elif L is JS and (c == '/' or c == '<' and re.match(r'[A-Za-z>]', text[i + 1:i + 2])) and expression_start(''.join(cur)): raise Unresolved
        elif L is SH and text.startswith('<<', i): raise Unresolved
        else:
            if c in L['quotes']: state = c
            cur.append(c); i += 1
    if state: raise Unresolved
    return out + [''.join(cur)]


def lex_python(text):
    """text's lines with each comment cut, by Python's own tokenizer."""
    lines = text.split('\n')
    try:
        for t in tokenize.generate_tokens(io.StringIO(text).readline):
            if t.type == tokenize.COMMENT: row, col = t.start; lines[row - 1] = lines[row - 1][:col]
    except (tokenize.TokenError, SyntaxError) as e:
        raise Unresolved from e
    return lines


LANGS = {**dict.fromkeys(('ts', 'tsx', 'mts', 'cts', 'js', 'jsx', 'mjs', 'cjs'), partial(lex, L=JS)), 'css': partial(lex, L=CSS),
         **dict.fromkeys(('sh', 'bash'), partial(lex, L=SH)), **dict.fromkeys(('yml', 'yaml'), partial(lex, L=YAML)), 'py': lex_python}


def code(text, lexer):
    """(the line with its comments cut, the line) of each line of text that holds code."""
    raw = text.split('\n'); shebang = text.startswith('#!')
    cut = lexer(text[len(raw[0]):] if shebang else text)
    if shebang: cut[0] = raw[0]
    return [(c.rstrip(), r) for c, r in zip(cut, raw) if c.strip()]


def git(*args):
    return subprocess.run(['git', '--literal-pathspecs', *args], capture_output=True, check=True).stdout.decode(errors='surrogateescape')


def blob(rev, path):
    """path's text at rev, '' where rev has no such file."""
    return git('cat-file', 'blob', f'{rev}:{path}') if git('ls-tree', rev, '--', path) else ''


def first_code_line(base, head, path):
    lexer = LANGS.get(path.rpartition('.')[2].lower())
    if lexer:
        try:
            a, b = code(blob(base, path), lexer), code(blob(head, path), lexer)
        except Unresolved:
            pass
        else:
            for op, i1, i2, j1, j2 in difflib.SequenceMatcher(None, [c for c, _ in a], [c for c, _ in b], autojunk=False).get_opcodes():
                if op != 'equal': return '-' + a[i1][1] if i2 > i1 else '+' + b[j1][1]
            return None
    hunk = False
    for line in git('diff', '-U0', base, head, '--', path).splitlines():
        hunk = hunk or line.startswith('@@')
        if hunk and line[:1] in '-+' and not WHOLE_LINE.match(line[1:]): return line


if __name__ == '__main__':
    base, head = sys.argv[1:]
    os.chdir(git('rev-parse', '--show-toplevel').strip())
    sys.stdout.reconfigure(errors='surrogateescape')
    line = next((l for p in sys.stdin.read().splitlines() if (l := first_code_line(base, head, p))), None)
    if line: print(line)
