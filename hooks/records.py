"""The step records pr-steps writes under ~/.claude/pr-steps and the hooks read: one file per commit (quick, the converge steps, gates,
union) and one per change (hooks/change.py)."""
import os, re, subprocess, sys
from shellcmd import folder

STORE = os.path.expanduser('~/.claude/pr-steps')


def commit_file(sha):
    """The record file of commit sha."""
    return os.path.join(STORE, sha)


def lines(path):
    """The lines of the record file at path, blank ones left out; [] with no file."""
    return [l for l in open(path) if l.strip()] if os.path.isfile(path) else []


def rows(path):
    """The lines of the record file at path, each as its fields: the step, its output, the time and what the step adds."""
    return [re.split(r'[ \t]+', l.strip(' \t\n')) for l in lines(path)]  # fields split as awk does: a non-breaking space stays in a name


def names_output(path, out):
    """Whether a line of the record file at path names the output out, between spaces."""
    return any(f' {out} ' in l for l in lines(path))


def git(d, *a):
    """The output of git -C d with arguments a, stripped."""
    return subprocess.run(['git', '-C', d, *a], capture_output=True, text=True).stdout.strip()


def clone_root(d):
    """The git directory that every worktree of the clone at d shares, or None outside git."""
    common = git(d, 'rev-parse', '--git-common-dir')
    return os.path.realpath(os.path.join(d, common)) if common else None


GIST = re.compile(r'^(?:[a-z][\w+.-]*://)?(?:[^@/]*@)?gist\.github\.com[:/]', re.I)


def base_ref(d):
    """origin's default branch as the clone at d knows it: origin/HEAD, else origin/main; None when it has neither."""
    return next((r for r in ('refs/remotes/origin/HEAD', 'refs/remotes/origin/main')
                 if subprocess.run(['git', '-C', d, 'rev-parse', '-q', '--verify', r + '^{commit}'], capture_output=True).returncode == 0), None)


def owes(d, head='HEAD'):
    """Whether work on commit head of the checkout at d can become a PR, and so owes its preflight and approach: not with no remote or only
    gist.github.com ones, nor on one sharing no history with base_ref, such as one holding a PR's screenshots. With a
    remote whose base_ref is unknown, it owes."""
    urls = subprocess.run(['git', '-C', d, 'remote', '-v'], capture_output=True, text=True).stdout.split()[1::3]
    if all(GIST.search(u) for u in urls):
        return False
    base = base_ref(d)
    return not base or subprocess.run(['git', '-C', d, 'merge-base', head, base], capture_output=True).returncode != 1


def unknown_base(path):
    """What settles a wait that only an unknown base_ref imposes on the checkout holding path, or ''."""
    return '' if base_ref(folder(path)) else (". This clone doesn't know origin's default branch, so the branch counts as a PR's: "
                                              "`git remote set-head origin -a` records it")


if __name__ == '__main__' and sys.argv[1] == 'store':  # bin/pr-steps: the folder of the records
    print(STORE)
elif __name__ == '__main__' and sys.argv[1] == 'rows':  # bin/pr-steps: the lines of record file sys.argv[2], of the kinds after it when given
    for r in rows(sys.argv[2]):
        if not sys.argv[3:] or r[0] in sys.argv[3:]: print(*r)
elif __name__ == '__main__' and sys.argv[1] == 'names-output':  # bin/pr-steps: exits 0 when record file sys.argv[2] names output sys.argv[3]
    sys.exit(0 if names_output(sys.argv[2], sys.argv[3]) else 1)
