#!/usr/bin/env python3
"""Whether main's having a defect excuses it, decided by where the defect comes from (converge step 1, evidence step 4): a ruling
that says main has it, and a defect line left in a layout check, names the `path:line` (or `path:a-b`) it comes from, a file HEAD
tracks, outside every function the branch changes since the PR's base (`git diff -W`), else it excuses nothing. pr-steps reads it,
in the file a step is given and no other.
`main_too.py layout <a layout check> <base>`: prints each line of it that fails, and exits 1 when one does."""
import functools, os, re, subprocess, sys

MAIN = re.compile(r"not a regression|pre-?existing|\b(default|base) branch\b|\bbaseline\b|not caused by (this|the) (pr|change)|masteren is|same as (on )?(main|master)"
                  r"|\b(on|in) (main|master)\b(?! session| thread)|\b(main|master)('s\b| (too|as well|does|has|had|shows))", re.I)
LINES = re.compile(r':(\d+)(?:-(\d+))?')  # the `:12` or `:5-6` a citation ends with
WORD = re.compile(r'[\w./@~+-]*$')  # the path-like word a text ends with: src/panel.tsx, ./panel.tsx, /abs/path.ts, Makefile

def git(*a):
    return subprocess.run(['git', '-c', 'core.quotePath=false', *a], capture_output=True, text=True).stdout


def changed(base):
    """{path: [(first, last)]}: HEAD's lines of each function the branch changes since base, a hunk of `git diff -W` each."""
    out, path = {}, None
    for l in git('-c', 'diff.noprefix=false', 'diff', '-U0', '-W', '--no-color', '--no-ext-diff', f'{base}...HEAD').splitlines():
        if l.startswith('+++ '): path = l[6:].rstrip('\t') if l.startswith('+++ b/') else None  # git ends a name holding a space with a tab
        elif path and (m := re.match(r'@@ -\S+ \+(\d+)(?:,(\d+))? @@', l)):
            a, n = int(m[1]), int(m[2] or 1)
            out.setdefault(path, []).append((a, a + max(n, 1) - 1))
    return out


def excuse(why, base, says=MAIN):
    """None when a ruling's text, after its candidate, is a bug, a reason no user meets it, or says nothing of main (doesn't match says); else why it excuses nothing."""
    if re.search(r'earn every line|no realistic usage|contrived|staged race', why, re.I) or re.match(r'\s*(a bug|bug|fix(ed)?\b)', why, re.I): return None
    return place(why, base) if says.search(why) else None


@functools.cache
def tracked():
    """(the repo's top, {path: [the files HEAD tracks that it names]}): a file by its whole path and by each end of it after a `/`."""
    top, ends = git('rev-parse', '--show-toplevel').strip(), {}
    for f in git('-C', top, 'ls-files').splitlines():
        for i, c in enumerate('/' + f):
            if c == '/': ends.setdefault(f[i:], []).append(f)
    return top, ends


def cited(text):
    """[(the words, the tracked files they name, first line, last line)]: each place text names, a `:N` or `:a-b` with a path before it."""
    (top, ends), places = tracked(), []
    for m in LINES.finditer(text):
        head, a = text[:m.start()], int(m[1])
        # the longest tracked path right before the line number, whatever characters it holds; ./x and /<repo>/x are x
        for i in range(len(head)):
            q, pre = head[i:], WORD.search(head[:i])[0]
            if q in ends and (not pre or head[:i].endswith(top + '/') or os.path.normpath(pre + q) == q):
                places.append((q, ends[q], a, int(m[2] or a)))
                break
        else:
            # no tracked file: a path or a file name with an extension is still a citation, of a file HEAD doesn't track; `10:30` is none
            p = WORD.search(head)[0]
            if p[-1:] not in ('', '.', '/') and ('/' in p or re.search(r'\w\.\w+$', p)): places.append((p, [], a, int(m[2] or a)))
    return places


def place(text, base):
    """None when text names a place the defect comes from, each outside the functions the branch changes; else why not."""
    places = cited(text)
    if not places: return 'it names no `path:line` the defect comes from'
    if not base: return "there is no merge-base with the PR's base branch to check its place against"
    funcs = changed(base)
    for p, files, a, b in places:
        if not files: return f'it names {p}, which HEAD does not track'
        if all(b > len(git('show', f'HEAD:{f}').splitlines()) for f in files): return f'it names {p}:{b}, past the end of the file'
        for f in files:
            if any(a <= z and x <= b for x, z in funcs.get(f, ())):
                return f'{p}:{a} is inside a function this branch changes, so the defect is this change\'s to fix'
    return None


def layout(file, base):
    """Each failing line of a layout check, '<line>  <- <why>': a line is `<file name> — OK`, or `<file name> — <the defect>` naming
    the place the defect comes from, outside the functions the branch changes; a heading or a blank line is neither."""
    bad = []
    for l in open(file, errors='replace').read().splitlines():
        if not l.strip() or l.startswith('#'): continue
        m = re.match(r'(.+?)\s[—–-]\s+(OK\b)?(.*)$', l.strip())
        if not m: why = 'no layout line: write `<file name> — OK` or `<file name> — <the defect>`'
        elif m[2]: why = m[3].strip(' .') and f'a screenshot with anything after OK: write it `{m[1]} — OK`, or each defect it shows as its own line `{m[1]} — <the defect>`'
        else: why = (w := place(m[3], base)) and f'a defect left in the check names the place it comes from, `{m[1]} — <the defect>, from <path:line>`: {w}'
        if why: bad.append(f'{l}  <- {why}')
    return bad


if __name__ == '__main__' and sys.argv[1:2] == ['layout']:
    bad = layout(sys.argv[2], sys.argv[3] if len(sys.argv) > 3 else '')
    for b in bad: print(b)
    sys.exit(1 if bad else 0)
