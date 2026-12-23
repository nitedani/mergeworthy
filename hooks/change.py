"""A change: one would-be PR, under an id bin/pr-steps mints. Its proofs are the lines of ~/.claude/pr-steps/change.<id>: `preflight` and
`approach` (pr-steps) and `bound`, one per branch or checkout that took it on, each with the HEAD it was made at, and `built` (pre-agent-dedupe). A branch
names its change, and the HEAD it was bound at, in the clone's git config (branch.<b>.mwchange, branch.<b>.mwtip), which git moves with a
rename and deletes with the branch; a detached checkout names them in its own git directory, except in a rebase, which detaches HEAD but
works on its branch. No branch name, upstream or commit says which change a checkout works on."""
import fcntl, glob, hashlib, os, re, secrets, subprocess, sys, time
from records import STORE, base_ref, clone_root, git, owes, rows, unknown_base
from shellcmd import folder


def place(d, branch=None):
    """Where branch, by default the one checked out or being rebased at d, names its change: (clone_root, branch), or (d's own git
    directory, None) when it is detached; None outside git."""
    if not (root := clone_root(d)): return None
    own = git(d, 'rev-parse', '--absolute-git-dir')
    name = branch if branch and branch != 'HEAD' else git(d, 'symbolic-ref', '--short', '-q', 'HEAD') or rebasing(own)
    return (root, name) if name else (own, None)


def rebasing(gitdir):
    """The branch that the rebase stopped in the checkout with git directory gitdir works on, or ''."""
    for file in (os.path.join(gitdir, backend, 'head-name') for backend in ('rebase-merge', 'rebase-apply')):
        if os.path.exists(file) and (m := re.match('refs/heads/(.+)', open(file).read())): return m[1]
    return ''


def bound(at, key='mwchange'):
    """What the place at keeps under key, or '': mwchange, its change's id, or mwtip, the HEAD it was bound to that change at."""
    root, name = at
    if name: return git(root, 'config', '--local', '--get', f'branch.{name}.{key}')
    file = os.path.join(root, key)
    return open(file).read() if os.path.exists(file) else ''


def old_id(at):
    """The id of the records a branch kept under its own name before changes had ids, or ''. TODO: remove on 2027-01-22, with its files in proofs and ids."""
    h = hashlib.sha256('\n'.join((at[0], at[1] or '')).encode()).hexdigest()[:40]
    return h if at[1] and any(os.path.exists(os.path.join(STORE, f'{k}.{h}')) for k in ('preflight', 'approach')) else ''


def bound_change(d, branch=None):
    """The id of the change that branch, by default the one checked out at d, works on, or ''."""
    at = place(d, branch)
    return at and (bound(at) or old_id(at)) or ''


def proofs(id):
    """The lines of change id, oldest first, each as its fields (records.rows)."""
    return [r for kind in ('preflight', 'approach', 'change') for r in rows(os.path.join(STORE, f'{kind}.{id}'))]


def proof_kinds(id):
    """The kinds of the lines of change id; none for ''."""
    return {r[0] for r in proofs(id)} if id else set()


def missing(d, kinds, branch=None):
    """Those of kinds (preflight, approach) that the change of branch, by default the one checked out at d, has no proof of; all of them with no change."""
    have = proof_kinds(bound_change(d, branch))
    return [k for k in kinds if k not in have]


def newest(id, kind):
    """The newest line of kind of change id, or None."""
    return next((r for r in reversed(proofs(id)) if r[0] == kind and len(r) >= 3), None)


def ids():
    """The id of every change."""
    return {m[1] for f in (os.listdir(STORE) if os.path.isdir(STORE) else ()) if (m := re.fullmatch(r'(?:change|approach)\.([0-9a-f]+)', f))}


def change_of(approach, among=None):
    """The id of the change, of those among when given, whose newest approach is the file at path approach, the last recorded of several; '' when none has it."""
    path, found = os.path.realpath(os.path.expanduser(approach)), []
    for id in among or ids():
        if (row := newest(id, 'approach')) and os.path.realpath(row[1]) == path: found.append((row[2], id))
    return max(found)[1] if found else ''


def bindings(id):
    """(git directory of the clone, HEAD) of each place change id was bound at."""
    return {(' '.join(r[1:-2]), r[-1]) for r in proofs(id) if r[0] == 'bound'}


def is_open(id):
    """Whether a branch or a detached checkout still names change id."""
    for root in {root for root, _ in bindings(id)}:
        names = git(root, 'config', '--local', '--get-regexp', r'^branch\..*\.mwchange$').split()
        slots = glob.glob(glob.escape(root) + '/mwchange') + glob.glob(glob.escape(root) + '/worktrees/*/mwchange')
        if id in names or any(open(s).read() == id for s in slots): return True
    return False


def landed(d, id):
    """Whether the work change id had at d is all in base_ref: its branch's tip is in it, and is neither the commit the branch was bound at nor
    one the change's preflight or approach was recorded at."""
    at, base = place(d), base_ref(d)
    head = git(d, 'rev-parse', f'refs/heads/{at[1]}' if at[1] else 'HEAD')
    return bool(base) and head != bound(at, 'mwtip') and not any(head in r for r in proofs(id) if r[0] in ('preflight', 'approach')) and \
        subprocess.run(['git', '-C', d, 'merge-base', '--is-ancestor', head, base], capture_output=True).returncode == 0


def owed(id, checkouts):
    """Whether change id can become a PR (records.owes) from where it was bound; for old records (old_id), bound nowhere, from one of checkouts."""
    return any(owes(d, head) for d, head in bindings(id) or [(d, 'HEAD') for d in checkouts])


def built(id, approach_time):
    """Notes on change id that a build was briefed on its approach recorded at approach_time."""
    with open(os.path.join(STORE, f'change.{id}'), 'a') as f: f.write(f'built {approach_time} {now()}\n')


def now():
    return time.strftime('%FT%TZ', time.gmtime())


def bind(d, id):
    """Makes the place at d name change id."""
    root, name = place(d)
    head = git(d, 'rev-parse', '-q', '--verify', 'HEAD') or '-'
    for key, value in (('mwchange', id), ('mwtip', head)):
        if name: subprocess.run(['git', '-C', root, 'config', '--local', f'branch.{name}.{key}', value], check=True)
        else: open(os.path.join(root, key), 'w').write(value)
    with open(os.path.join(STORE, f'change.{id}'), 'a') as f:
        f.write(f"bound {clone_root(d)} {now()} {head}\n")


def start(d, approach=None):
    """The id a proof pr-steps records at d goes under, bound there: its change's, or a new one's, as for a preflight (no approach) once that
    change landed: only then, as a gate asking it would refuse a branch moved onto its base before its first commit; old records (old_id) hold no
    HEAD to tell that by, so their first proof stays with them. Exits when approach is the newest of another open change."""
    id, own = bound_change(d), bound(place(d))
    if approach and (other := change_of(approach)) not in ('', id) and is_open(other):
        sys.exit(f"{approach} is the approach of change {other}, which is still open: to work on that change, `pr-steps join {approach}` on a branch of its own; "
                 "a change of its own names an approach file of its own")
    if not id or own and not approach and landed(d, id): id = secrets.token_hex(8)
    if own != id: bind(d, id)
    return id


def join(d, approach):
    """The id of the change whose newest approach is the file approach, bound at d. Exits when there is none, or d works on another."""
    if not (id := change_of(approach)):
        sys.exit(f"no change's newest approach is {approach}: `pr-steps approach {approach}` in the change's own checkout records it")
    if (own := bound(place(d))) not in ('', id):
        sys.exit(f"{title(d)} already works on change {own}: join {id} from a new branch (`git switch -c <name>`)")
    if own != id: bind(d, id)
    return id


def title(d):
    """The branch checked out or being rebased at d, for a message."""
    name = place(d)[1]
    return f'branch {name}' if name else 'this detached checkout'


HOW = {'preflight': "before any code, start the app, then run `pr-steps preflight <its URL> [Chrome flags]` (or `<PNG the session's browser MCP just took>`), "
                    "or `pr-steps preflight 'none, because <why there is no UI or browser-run code>'`",
       'approach': "before any code, rate the approaches (mergeworthy:pull-request step 5), then `pr-steps approach <work folder>/approach.md`"}


def waits(path, kinds=('preflight', 'approach')):
    """Why code in the checkout holding path waits for the first of kinds its change lacks (pull-request steps 2 and 5), or ''; nothing waits
    outside git or where nothing is owed (records.owes)."""
    d = folder(path)
    if not place(d) or not (lacks := missing(d, kinds)) or not owes(d): return ''
    to_join = '' if bound_change(d) else "Work on an existing change joins it: `pr-steps join <its approach.md, the brief's Approach: path>`. For a new one, "
    return f"no `pr-steps {lacks[0]}` record for the change of {title(d)}. {to_join}{HOW[lacks[0]]}{unknown_base(path)}"


if __name__ == '__main__':  # bin/pr-steps
    verb, *args = sys.argv[1:]
    here = os.getcwd()
    if not place(here): sys.exit(f'{here} is not in a git work tree')
    if verb == 'approach':  # the newest approach line of the change here, or nothing
        print(*newest(bound_change(here), 'approach') or ())
    else:  # start [approach.md] | join <approach.md>: the change's id and the branch now bound to it
        os.makedirs(STORE, exist_ok=True)
        with open(os.path.join(STORE, 'change.lock'), 'a') as lock:  # helpers join at once: git refuses a config write while another holds its lock
            fcntl.flock(lock, fcntl.LOCK_EX)
            print({'start': start, 'join': join}[verb](here, *args))
        print(title(here))
