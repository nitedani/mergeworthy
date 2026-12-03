"""pr-steps small's check that a diff changes docs or comments alone: the first changed line of the paths on stdin (a line each, from the
top of the checkout) that is code, printed as `-<line>` from base or `+<line>` from head, or nothing. A changed line isn't code when it is
blank or starts like a comment (//, /*, *, # , -- , <!--), or when git's hunk pairs it with a removed line and it is that line, trailing
blanks aside, followed by a comment that runs to its end and that the lexer finds starting in code in the head's file of a language in
LANGS. Where the lexer can't tell (a / or < that may start a regex literal or JSX, a quote left open at the end of its line, a heredoc, a
YAML block scalar, text not in the file's encoding), and on a `#!` first line, only the first rule holds.
Usage: codeline.py <base> <head> < paths"""
import io, os, re, subprocess, sys, tokenize
from functools import cache, partial

WHOLE_LINE = re.compile(rb'\s*(//|/\*|\*(\s|/|$)|(#|--)(\s|$)|<!--|$)')
# line: its line comment; block: a block comment's ends; quotes: those a string opens with; multi: those whose string may span lines;
# word: the characters after which a line comment may start (None: after any)
JS = dict(line='//', block=('/*', '*/'), quotes='"\'`', multi='`', word=None)
CSS = dict(line=None, block=('/*', '*/'), quotes='"\'', multi='', word=None)
SH = dict(line='#', block=None, quotes='"\'', multi='"\'', word=' \t;')
YAML = dict(line='#', block=None, quotes='"\'', multi='', word=' \t')
# words after which a / or < starts an expression, not a division or a comparison
KEYWORDS = {'return', 'typeof', 'case', 'in', 'of', 'delete', 'void', 'throw', 'new', 'yield', 'await', 'else', 'do', 'instanceof'}


class Unresolved(Exception):
    """The text holds syntax the lexer doesn't model."""


def expression_start(code):
    """Whether a / or < after code (its line so far) starts an expression."""
    code = code.rstrip(); word = re.search(r'[\w$]+$', code)
    return word[0] in KEYWORDS if word else not code.endswith((')', ']'))


def lex(text, L):
    """The (line, byte column) of each comment in text that starts in code and runs to its line's end."""
    text = text.decode()
    # bol: where the line starts; cut: where its line comment starts; esc: the index after the last escape; state: the open string's quote
    starts, row, bol, cut, esc, i, n, state = set(), 1, 0, None, -1, 0, len(text), None
    while i < n:
        c = text[i]
        if c == '\n':
            if state and state not in L['multi']: raise Unresolved
            if L is YAML and not state and re.search(r'(^|[\s:-])[|>][-+0-9]*$', text[bol:i if cut is None else cut].rstrip()): raise Unresolved
            row += 1; bol = i = i + 1; cut = None
        elif state:
            if c == '\\' and text[i + 1:i + 2] not in ('', '\n') and not (L['word'] and state == "'"): i += 1
            elif c == state: state = None
            i += 1
        elif c == '\\' and text[i + 1:i + 2] not in ('', '\n'): i += 2; esc = i
        elif L['block'] and text.startswith(L['block'][0], i):
            end, eol = text.find(L['block'][1], i + len(L['block'][0])), text.find('\n', i)
            if end < 0: raise Unresolved
            if eol < 0: eol = n
            if end > eol or not text[end + len(L['block'][1]):eol].strip(): starts.add((row, len(text[bol:i].encode())))
            if end > eol: row += text.count('\n', i, end); bol = text.rfind('\n', i, end) + 1
            i = end + len(L['block'][1])
        elif L['line'] and text.startswith(L['line'], i) and (not L['word'] or i == bol or text[i - 1] in L['word'] and i != esc):
            starts.add((row, len(text[bol:i].encode()))); cut = i
            while i < n and text[i] != '\n': i += 1
        elif L is JS and (c == '/' or c == '<' and re.match(r'[A-Za-z>]', text[i + 1:i + 2])) and expression_start(text[bol:i]): raise Unresolved
        elif L is SH and text.startswith('<<', i): raise Unresolved
        else:
            if c in L['quotes']: state = c
            i += 1
    if state: raise Unresolved
    return starts


def lex_python(text):
    """The (line, byte column) of each comment in text, by Python's own tokenizer and the encoding text declares."""
    encoding = tokenize.detect_encoding(io.BytesIO(text).readline)[0]
    return {(t.start[0], len(t.line[:t.start[1]].encode(encoding)))
            for t in tokenize.tokenize(io.BytesIO(text).readline) if t.type == tokenize.COMMENT}


LANGS = {**dict.fromkeys(('ts', 'tsx', 'mts', 'cts', 'js', 'jsx', 'mjs', 'cjs'), partial(lex, L=JS)), 'css': partial(lex, L=CSS),
         **dict.fromkeys(('sh', 'bash'), partial(lex, L=SH)), **dict.fromkeys(('yml', 'yaml'), partial(lex, L=YAML)), 'py': lex_python}


def git(*args):
    return subprocess.run(['git', '--literal-pathspecs', *args], capture_output=True, check=True).stdout


@cache
def comment_starts(rev, path):
    """The (line, byte column) of each comment that starts in code in path's file at rev; none where the lexer can't tell."""
    lexer = LANGS.get(os.fsdecode(path).rpartition('.')[2].lower())
    if not lexer: return set()
    text = git('cat-file', 'blob', os.fsencode(rev) + b':' + path)
    try:
        starts = lexer(text)
    except (Unresolved, SyntaxError, ValueError, tokenize.TokenError):
        return set()
    return {s for s in starts if s[0] > 1 or not text.startswith(b'#!')}


def appends_comment(removed, added, head, path, row):
    """Whether added, line row of path at head, is removed (its trailing blanks aside) followed by blanks and a comment that starts there."""
    cr = removed.endswith(b'\r')
    if cr != added.endswith(b'\r'): return False
    code = removed[:len(removed) - cr].rstrip(b' \t'); rest = added[len(code):len(added) - cr]
    col = len(added) - cr - len(rest.lstrip(b' \t'))
    return added.startswith(code) and bool(rest.strip(b' \t')) and (row, col) in comment_starts(head, path)


def first_code_line(base, head, path):
    hunks = []  # (the line its added lines start at in head, its removed lines, its added lines)
    for line in git('diff', '-U0', base, head, '--', path).split(b'\n'):
        if line.startswith(b'@@'): hunks.append((int(re.search(rb'\+(\d+)', line)[1]), [], []))
        elif hunks and line[:1] in (b'-', b'+'): hunks[-1][1 if line[:1] == b'-' else 2].append(line[1:])
    for row, removed, added in hunks:
        for i, r in enumerate(removed):
            if not WHOLE_LINE.match(r) and not (i < len(added) and appends_comment(r, added[i], head, path, row + i)): return b'-' + r
        for i, a in enumerate(added):
            if not WHOLE_LINE.match(a) and not (i < len(removed) and appends_comment(removed[i], a, head, path, row + i)): return b'+' + a


if __name__ == '__main__':
    base, head = sys.argv[1:]
    os.chdir(git('rev-parse', '--show-toplevel').strip())
    line = next((l for p in sys.stdin.buffer.read().split(b'\n') if p and (l := first_code_line(base, head, p))), None)
    if line: sys.stdout.buffer.write(line + b'\n')
