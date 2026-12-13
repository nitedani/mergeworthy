"""The step records pr-steps writes under ~/.claude/pr-steps and the hooks read: one file per commit (quick, the converge steps, gates,
union) and one per repo and branch (preflight, approach)."""
import functools, hashlib, os, re, subprocess, sys
from shellcmd import folder

STORE = os.path.expanduser('~/.claude/pr-steps')
# a review or finality is also noted on its commit under DRIFT_REF, which git carries through an amend or a rebase: the note's kind per step
DRIFT_REF = 'refs/notes/drift'
NOTE_KIND = {'verify': 'review', 'shape': 'review', 'reverify': 'review', 'fresh': 'review', 'small': 'review', 'finality': 'finality'}
LIMIT = 5  # the changes a code file may get after its branch's anchor (drift.py): the next one is drift


def commit_file(sha):
    """The record file of commit sha."""
    return os.path.join(STORE, sha)


def git(d, *a):
    """The output of git -C d with arguments a, stripped."""
    return subprocess.run(['git', '-C', d, *a], capture_output=True, text=True).stdout.strip()


def record(root, kind, branch):
    """The path of branch's record of kind in the clone whose git directory is root."""
    return os.path.join(STORE, f'{kind}.' + hashlib.sha256((root + '\n' + branch).encode()).hexdigest()[:40])


def branch_name(ref):
    """refs/heads/<b> or refs/remotes/<remote>/<b> as <b>."""
    return re.sub(r'^refs/(remotes/[^/]+|heads)/', '', ref)


def branch_record(d, kind, branch=None, transcript=None):
    """The pr-steps record kept once per repo and branch (preflight, approach; bin/pr-steps writes through it) of branch, by default the
    checked-out one; None outside git. Given the transcript of the session asking, a branch with neither its own record nor its upstream's
    takes those of briefed_branch."""
    common = git(d, 'rev-parse', '--git-common-dir')
    if not common:
        return None
    root = os.path.realpath(os.path.join(d, common))
    branch = branch or git(d, 'symbolic-ref', '--short', '-q', 'HEAD') or 'HEAD'
    # a worktree on its own local branch tracking the PR's branch, pushed (refs/remotes/<remote>/…) or local, shares that branch's records
    up = branch_name(git(d, 'for-each-ref', '--format=%(upstream)', f'refs/heads/{branch}'))
    found = next((record(root, kind, b) for b in (branch, up) if b and os.path.exists(record(root, kind, b))), None)
    return found or record(root, kind, transcript and briefed_branch(d, root, transcript) or branch)


@functools.cache  # the preflight and approach checks of one hook call ask alike
def briefed_branch(d, root, transcript):
    """The only branch of the clone at git directory root whose approach record names the approach the session at transcript was briefed
    on for this checkout (briefed_approach), when HEAD at d shares a commit with it beyond a known base_ref; else None. So an implementer's
    own branch, not yet tracking the PR's, shares its records, and a stacked branch's session names no approach of its parent."""
    if not (briefed := briefed_approach(d, transcript)):
        return None
    # refs/heads sort last, so a local branch wins over a remote-tracking one of its name
    named = {branch_name(r): r for r in git(d, 'for-each-ref', '--sort=-refname', '--format=%(refname)', 'refs/heads', 'refs/remotes').split()
             if os.path.exists(p := record(root, 'approach', branch_name(r))) and recorded_approach(p) == briefed}
    if len(named) != 1:
        return None
    (b, ref), = named.items()
    fork, base = git(d, 'merge-base', 'HEAD', ref), base_ref(d)
    return b if fork and base and subprocess.run(['git', '-C', d, 'merge-base', '--is-ancestor', fork, base]).returncode == 1 else None


def recorded_approach(record):
    """The real path of the approach.md an approach record's newest line names, or None."""
    rows = [l.split() for l in open(record) if len(l.split()) >= 3]
    return os.path.realpath(rows[-1][1]) if rows else None


def briefed_approach(d, transcript):
    """The real path of the approach.md that the session's first prompt, with the brief files it executes, names on an `Approach:` line
    (delegate/implementer.md), when that brief works in the checkout holding d or the session started there (a T3 isolation worktree,
    which no brief can name); else None."""
    import agent_jobs, launch, work_folder  # only the hooks read briefs, not bin/pr-steps
    try:
        text, _, cwd = agent_jobs.head(transcript)
    except OSError:
        return None
    brief = launch.Brief(text)
    started = cwd and work_folder.git_top(os.path.realpath(cwd))
    if not (m := brief.approach) or work_folder.git_top(os.path.realpath(d)) not in {*brief.targets, *brief.worktrees, started}:
        return None
    return os.path.realpath(os.path.expanduser(m[1] or m[2] or m[3] or m[4]))


GIST = re.compile(r'^(?:[a-z][\w+.-]*://)?(?:[^@/]*@)?gist\.github\.com[:/]', re.I)


def base_ref(d):
    """origin's default branch as the clone at d knows it: origin/HEAD, else origin/main; None when it has neither."""
    return next((r for r in ('refs/remotes/origin/HEAD', 'refs/remotes/origin/main')
                 if subprocess.run(['git', '-C', d, 'rev-parse', '-q', '--verify', r + '^{commit}'], capture_output=True).returncode == 0), None)


def owes(d):
    """Whether work in the checkout at d can become a PR, and so owes its preflight and approach: not with no remote or only
    gist.github.com ones, nor on a branch sharing no history with base_ref, such as one holding a PR's screenshots. With a
    remote whose base_ref is unknown, it owes."""
    urls = subprocess.run(['git', '-C', d, 'remote', '-v'], capture_output=True, text=True).stdout.split()[1::3]
    if all(GIST.search(u) for u in urls):
        return False
    base = base_ref(d)
    return not base or subprocess.run(['git', '-C', d, 'merge-base', 'HEAD', base], capture_output=True).returncode != 1


def waits_for(path, kind, transcript=None):
    """Whether code in the repo and branch holding path waits for its kind of record (preflight, approach), for the session whose
    transcript that is (branch_record): outside git or where nothing is owed (owes), it doesn't."""
    d = folder(path)
    rec = branch_record(d, kind, transcript=transcript)
    return bool(rec) and not os.path.exists(rec) and owes(d)


def unknown_base(path):
    """What settles a wait that only an unknown base_ref imposes on the checkout holding path, or ''."""
    return '' if base_ref(folder(path)) else (". This clone doesn't know origin's default branch, so the branch counts as a PR's: "
                                              "`git remote set-head origin -a` records it")


TRACK = ("A worktree of this clone on its own branch for a PR's work shares that branch's records: run `git branch -u <the PR's branch, or "
         "<remote>/<it>>` there and retry. Else, ")


def no_preflight(path, transcript=None):
    """Why code can't start yet in the repo and branch holding path for want of its preflight (pull-request step 2), or ''."""
    return waits_for(path, 'preflight', transcript) and ("no `pr-steps preflight` record for this repo and branch. " + TRACK + "before any code, start the app, then run "
            "`pr-steps preflight <its URL> [Chrome flags]` (or `<PNG the session's browser MCP just took>`), "
            "or `pr-steps preflight 'none, because <why there is no UI or browser-run code>'`" + unknown_base(path)) or ''


def no_approach(path, transcript=None):
    """Why code can't start yet in the repo and branch holding path for want of its approach (pull-request step 5), or ''."""
    return waits_for(path, 'approach', transcript) and (
        "no `pr-steps approach` record for this repo and branch. " + TRACK + "before any code, rate the approaches (mergeworthy:pull-request step 5), "
        "then `pr-steps approach <work folder>/approach.md`" + unknown_base(path)) or ''


if __name__ == '__main__' and sys.argv[1] == 'drift-note':  # bin/pr-steps: `<DRIFT_REF> <kind>` of step sys.argv[2], or nothing
    print(f'{DRIFT_REF} {NOTE_KIND[sys.argv[2]]}' if sys.argv[2] in NOTE_KIND else '')
elif __name__ == '__main__':  # bin/pr-steps: the record path of the checked-out branch for kind sys.argv[1]
    print(branch_record(os.getcwd(), sys.argv[1]) or sys.exit(f'{os.getcwd()} is not in a git work tree'))
