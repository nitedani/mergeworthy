#!/usr/bin/env python3
"""ledger.py [--post] <ledger> [<checkout> [<base>]]: exits 0 when a review loop's ledger (delegate §Review rounds: `<id> <label> <outcome>`, ids
R<round>.<n> from a finding's first round, and a line `Round: <N>` naming the last completed round) closes a round 2 or later whose
verdict wasn't clean — or, without --post, a round 1 where every finding is `declined: <why>` on unchanged code: the completed round is the larger of `Round: <N>` and the highest id round, each finding of every round is
`fixed in <sha>` with the sha in the checkout's HEAD history (problems()'s `head` ref instead), `declined: <why>` or `listed: <where>`, and no blocker of any round
is listed or open; a row whose id (a word starting with a letter, with a digit) isn't R<round>.<n> stands too. With --post
(gate-pass) `fixed in r<N>`, a later round up to the completed one that confirmed the fix, closes a finding too. Without it,
`fixed in <draft>.md` (ledger-relative) closes a finding while <draft>.md.gate's first line is its current sha256.
`fixed in`'s word, less trailing `.,;:)`, is one form: .md, else sha, else r<N>. A blocker or should `fixed in <sha>` also carries
`hit-by: <source>` (code §Earn every line): a URL, or a path with a :line it has: an absolute or ~ one outside ~/.mergeworthy/work, or a test or docs
file of the repo, whose line is there at the fix commit and not added by it. With <base> (pr-steps: the PR's merge-base), one `declined:`
because main has it too names where it comes from, as a RULED line does (main_too.excuse). Used by pr-steps and gate-pass (`--ledger`);
else it prints what stands and exits 1."""
import collections, hashlib, os, re, subprocess, sys
import main_too, testpaths, work_folder

LINE = re.compile(r'^[\s>*-]*`?(?:R(?P<round>\d+)\.\d+|[a-z][^\s`]*\d[^\s`]*)`?\s+`?(?P<label>blocker|should|nit)`?:?(?=\s|$)\s*(?P<outcome>.*?)\s*$', re.I)
# A finding's line: text as written, round None when its id isn't R<round>.<n>, label in lower case, outcome the rest of the line
Row = collections.namedtuple('Row', 'text round label outcome')
# A decline saying main has the same defect; "the main panel", "main's bundle" and an aside ("it loads at startup, on main too, …") don't
MAIN_HAS_IT = re.compile(r"(?<!\bthe )(?<!, on )\b(main|master)\b(?!')[^.,;:]*\b(too|as well)\b(?=\s*($|[.,;:()—–-]|from\b))|\bsame as (on )?(main|master)\b"
                         r"|(^\W*(\S+ )?|[(,:]\s*|\b(is|are|was) )pre-?existing\b|(^\W*|[(,:]\s*)not a regression\b(?=\s*($|[.,;:)]|vs\b|against\b))", re.I)
ROUND = re.compile(r'^[\s>*-]*`?Round:\s*(\d+)', re.I | re.M)


def rows(text):
    return [Row(m[0].strip(), m['round'] and int(m['round']), m['label'].lower(), m['outcome']) for m in map(LINE.match, text.splitlines()) if m]


def gated(draft):
    try: return hashlib.sha256(open(draft, 'rb').read()).hexdigest() == open(draft + '.gate').read().split('\n')[0].strip()
    except OSError: return False


def lines(path):
    try: return sum(1 for _ in open(path, 'rb'))
    except OSError: return 0


def sourced(outcome, checkout, fixed):
    m = re.search(r'\bhit-by:\s*`?([^\s`]+)', outcome)
    if not m: return False
    path, line = re.fullmatch(r'(.*?)(?::(\d+)\S*)?', m[1].rstrip('.,;:)')).groups()
    git = lambda *a, at=checkout: subprocess.run(['git', '-C', at, *a], capture_output=True, text=True).stdout.strip()
    if path.startswith(('/', '~')):
        full = os.path.expanduser(path); at = os.path.dirname(full)
        common = lambda d: git('rev-parse', '--path-format=absolute', '--git-common-dir', at=d) if os.path.isdir(d) else ''
        if not line or not common(at) or common(at) != common(checkout): return bool(line) and not work_folder.of(full) and 1 <= int(line) <= lines(full)
        path = os.path.relpath(full, git('rev-parse', '--show-toplevel', at=at))  # a file of this repo, in any of its worktrees
    elif re.match(r'https?://\S', m[1]): return True
    if not re.search(testpaths.NOT_CODE, path): return False
    count = git('grep', '-ac', '', fixed, '--', f':/{path}').rpartition(':')[2]  # the file's lines at the fix commit
    if not line or not 1 <= int(line) <= int(count or 0): return False
    # the use exists without the fix: in a file the fix commit changes, only a line it didn't add (one it left or edited)
    hunks = git('show', '--format=', '-U0', fixed, '--', f':/{path}')
    # a hunk replacing b lines with d: its first b new lines are edits, the rest additions
    hunk = [(int(b or 1), int(c), int(d or 1)) for b, c, d in re.findall(r'^@@ -\d+(?:,(\d+))? \+(\d+)(?:,(\d+))? @@', hunks, re.M)]
    return not any(c + b <= int(line) < c + d for b, c, d in hunk)


def problems(path, checkout='.', base=None, post=False, head='HEAD'):
    fix = 'fixed in r<N>' if post else 'fixed in <sha>'
    try: text = open(path, errors='replace').read()
    except OSError as e: return [f'{path}: {e.strerror}']
    found = rows(text)
    named = [r for r in found if r.round is not None]
    misnamed = [f'{r.text}  <- its id is not R<round>.<n>' for r in found if r.round is None]
    if not named: return misnamed + [f"{path} has no '<id> <label> <outcome>' lines (R<round>.<n> blocker|should|nit {fix}|declined: <why>|listed: <where>)"]
    last = max([r.round for r in named] + [int(n) for n in ROUND.findall(text)])
    all_declined = all(re.match(r'declined:\s*\S', r.outcome) for r in named)
    out = misnamed + ([] if last >= 2 or (not post and last == 1 and all_declined) else [f'{path} closes round {last}: a verdict that is not clean gets round 2 first'])
    for r in named:
        op = (o := re.match(r'fixed in (\S+)', r.outcome)) and o[1].rstrip('.,;:)')
        body = fixed = confirmed = None
        if op and op.endswith('.md'): body = not post and os.path.join(os.path.dirname(path), op)
        elif op and re.fullmatch(r'[0-9a-f]{7,40}', op): fixed = op
        elif op and post and (n := re.fullmatch(r'r(\d+)', op)): confirmed = r.round < int(n[1]) <= last
        closed = confirmed or body and gated(body) or fixed and subprocess.run(['git', '-C', checkout, 'merge-base', '--is-ancestor', fixed, head], capture_output=True).returncode == 0
        if body and not closed:
            out.append(f'{r.text}  <- {op} has no gate-pass record of its current text')
        elif fixed and not closed:
            out.append(f'{r.text}  <- {fixed} is not in {head}\'s history')
        elif r.label == 'blocker' and not closed and not r.outcome.startswith('declined:'):
            out.append(f'{r.text}  <- an open blocker keeps the PR in draft')
        elif not closed and not re.match(r'(declined|listed):\s*\S', r.outcome):
            out.append(f'{r.text}  <- not {fix}, declined: <why> or listed: <where>')
        elif fixed and r.label != 'nit' and not sourced(r.outcome, checkout, fixed):
            out.append(f'{r.text}  <- no `hit-by: <source>` saying who hits it without the fix (a URL, or the use it breaks as a path with a :line it has: an absolute or ~ one outside ~/.mergeworthy/work, or a test or docs file of the repo, whose line is there at {fixed} and not added by it): add it, or relabel the finding nit and write `declined: contrived`')
        elif base is not None and r.label != 'nit' and r.outcome.startswith('declined:') and (bad := main_too.excuse(re.sub(r'^declined:|[*`]', '', r.outcome), base, MAIN_HAS_IT)):
            out.append(f'{r.text}  <- main having it excuses nothing here: {bad}')
    return out


if __name__ == '__main__':
    post = sys.argv[1:2] == ['--post']
    found = problems(*sys.argv[1 + post:4 + post], post=post)
    if found:
        print('the ledger leaves this round open (mergeworthy:delegate §Review rounds):\n' + '\n'.join(found), file=sys.stderr)
    sys.exit(1 if found else 0)
