#!/usr/bin/env python3
"""ledger.py [--post] <ledger> [<checkout> [<base>]]: exits 0 when a review loop's ledger (delegate §Review rounds) closes its last
completed round, else prints what stands and exits 1. problems() is the verdict of pr-steps (`--ledger`, this command), gate-pass
and pre-agent-dedupe (through review_launch.answers) and .githooks/cold-read; steward shipped counts the findings rows() reads.
- row: `<id> <label> <outcome>`, one finding. Its id is R<round>.<n>, the round that first raised it; a row with another id (a word
  starting with a letter, with a digit) stands. Its label is blocker, should or nit.
- outcome: `fixed in <proof>`, `declined: <why>` or `listed: <where>` (never a blocker); anything else is open. With <base>
  (pr-steps: the PR's merge-base), a blocker or should declined because main has it too names where it comes from, as a RULED line
  does (main_too.excuse).
- proof, the word after `fixed in` less trailing `.,;:)`: a draft, `<draft>.md` (ledger-relative) whose .gate's first line is its current
  sha256; a commit, a sha in the checkout's HEAD history (problems()'s `head` ref instead); or a round, `r<N>`, a later one up to the
  completed one that confirmed the fix.
- dialect: a code loop's ledger takes a draft or a commit; a post's (--post, gate-pass) a commit or a round.
- completed round: the larger of a line `Round: <N>` and the highest id round. It closes from round 2 on; a code loop's round 1 closes
  too when every row is declined.
- source: `hit-by: <source>` (code §Earn every line), which a blocker or should fixed in a commit also carries: a URL, or a path with a
  :line it has, either an absolute or ~ one outside the repo and ~/.mergeworthy/work, or a test or docs file of the repo whose line is
  there at the fix commit and not added by it."""
import collections, hashlib, os, re, subprocess, sys
import main_too, testpaths, work_folder

LINE = re.compile(r'^[\s>*-]*`?(?:R(?P<round>\d+)\.\d+|[a-z][^\s`]*\d[^\s`]*)`?\s+`?(?P<label>blocker|should|nit)`?:?(?=\s|$)\s*(?P<outcome>.*?)\s*$', re.I)
# A finding's line: text the line stripped, round None when its id isn't R<round>.<n>, label in lower case, outcome the rest of the line,
# proof the word after its `fixed in`, else None
Row = collections.namedtuple('Row', 'text round label outcome proof')
# A decline saying main has the same defect; "the main panel", "main's bundle" and an aside ("it loads at startup, on main too, …") don't
MAIN_HAS_IT = re.compile(r"(?<!\bthe )(?<!, on )\b(main|master)\b(?!')[^.,;:]*\b(too|as well)\b(?=\s*($|[.,;:()—–-]|from\b))|\bsame as (on )?(main|master)\b"
                         r"|(^\W*(\S+ )?|[(,:]\s*|\b(is|are|was) )pre-?existing\b|(^\W*|[(,:]\s*)not a regression\b(?=\s*($|[.,;:)]|vs\b|against\b))", re.I)
ROUND = re.compile(r'^[\s>*-]*`?Round:\s*(\d+)', re.I | re.M)
SOURCE = ('a URL, or the use it breaks as a path with a :line it has: an absolute or ~ one outside ~/.mergeworthy/work, '
          'or a test or docs file of the repo, whose line is there at {fixed} and not added by it')


def rows(text):
    found = []
    for m in filter(None, map(LINE.match, text.splitlines())):
        fixed = re.match(r'fixed in (\S+)', m['outcome'])
        found.append(Row(m[0].strip(), m['round'] and int(m['round']), m['label'].lower(), m['outcome'], fixed and fixed[1].rstrip('.,;:)')))
    return found


def git(at, *args):
    return subprocess.run(['git', '-C', at, *args], capture_output=True, text=True)


def gated(draft):
    try: return hashlib.sha256(open(draft, 'rb').read()).hexdigest() == open(draft + '.gate').read().split('\n')[0].strip()
    except OSError: return False


def lines(path):
    try: return sum(1 for _ in open(path, 'rb'))
    except OSError: return 0


def worktree_top(file, checkout):
    """The top of the worktree holding file when it is one of checkout's repo, '' in its .git folder; else None."""
    at = os.path.dirname(file)
    if not os.path.isdir(at): return None
    common = lambda d: git(d, 'rev-parse', '--path-format=absolute', '--git-common-dir').stdout.strip()
    here = common(at)
    if not here or here != common(checkout): return None
    return git(at, 'rev-parse', '--show-toplevel').stdout.strip()


def there_before(fixed, path, line, checkout):
    """Whether the repo's path has that line at the commit fixed, and the commit didn't add it: it left the line or edited it."""
    count = git(checkout, 'grep', '-ac', '', fixed, '--', f':/{path}').stdout.strip().rpartition(':')[2]  # <sha>:<path>:<lines>
    if not 1 <= line <= int(count or 0): return False
    hunks = git(checkout, 'show', '--format=', '-U0', fixed, '--', f':/{path}').stdout
    # a hunk replacing b lines with d: its first b new lines are edits, the rest additions
    hunk = [(int(b or 1), int(c), int(d or 1)) for b, c, d in re.findall(r'^@@ -\d+(?:,(\d+))? \+(\d+)(?:,(\d+))? @@', hunks, re.M)]
    return not any(c + b <= line < c + d for b, c, d in hunk)


def sourced(outcome, checkout, fixed):
    """Whether outcome's `hit-by:` names a SOURCE that exists without the commit fixed."""
    m = re.search(r'\bhit-by:\s*`?([^\s`]+)', outcome)
    if not m: return False
    if re.match(r'https?://\S', m[1]): return True
    path, line = re.fullmatch(r'(.*?)(?::(\d+)\S*)?', m[1]).groups()
    if not line: return False
    if path.startswith(('/', '~')):
        file = os.path.expanduser(path)
        top = worktree_top(file, checkout)
        if top is None: return not work_folder.of(file) and 1 <= int(line) <= lines(file)
        if top == '': return False  # in the repo's .git folder, which no commit holds
        path = os.path.relpath(file, top)
    return bool(re.search(testpaths.NOT_CODE, path)) and there_before(fixed, path, int(line), checkout)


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

    def closing(r):
        """The kind of proof r's `fixed in` names, None when it names none this loop takes, and whether that proof holds: a code
        loop takes a gated draft or a commit, a post's a commit or a later round that confirmed the fix."""
        if not r.proof: return None, False
        if r.proof.endswith('.md') and not post: return 'draft', gated(os.path.join(os.path.dirname(path), r.proof))
        if re.fullmatch(r'[0-9a-f]{7,40}', r.proof): return 'commit', git(checkout, 'merge-base', '--is-ancestor', r.proof, head).returncode == 0
        if post and (n := re.fullmatch(r'r(\d+)', r.proof)): return 'round', r.round < int(n[1]) <= last
        return None, False

    def stands(r):
        """Why r keeps the round open, the first reason in the rules' order; None when it is closed."""
        kind, holds = closing(r)
        if kind == 'commit' and holds and r.label != 'nit' and not sourced(r.outcome, checkout, r.proof):
            return f'no `hit-by: <source>` saying who hits it without the fix ({SOURCE.format(fixed=r.proof)}): add it, or relabel the finding nit and write `declined: contrived`'
        if holds: return None
        if kind == 'draft': return f'{r.proof} has no gate-pass record of its current text'
        if kind == 'commit': return f"{r.proof} is not in {head}'s history"
        declined = r.outcome.startswith('declined:')
        if r.label == 'blocker' and not declined: return 'an open blocker keeps the PR in draft'
        if not re.match(r'(declined|listed):\s*\S', r.outcome): return f'not {fix}, declined: <why> or listed: <where>'
        if base is not None and r.label != 'nit' and declined and (bad := main_too.excuse(re.sub(r'^declined:|[*`]', '', r.outcome), base, MAIN_HAS_IT)):
            return f'main having it excuses nothing here: {bad}'
        return None

    return out + [f'{r.text}  <- {why}' for r in named if (why := stands(r))]


if __name__ == '__main__':
    post = sys.argv[1:2] == ['--post']
    found = problems(*sys.argv[1 + post:4 + post], post=post)
    if found:
        print('the ledger leaves this round open (mergeworthy:delegate §Review rounds):\n' + '\n'.join(found), file=sys.stderr)
    sys.exit(1 if found else 0)
