#!/usr/bin/env python3
"""Claude Code Stop hook. Blocks ending a turn while the task's scope.md has an open item and nothing this session armed will
wake it, with an offer or hand-back the agent should just act on, with a claim about a PR that GitHub contradicts, after posting
on GitHub with no live Monitor on a watcher's events.log in this session (the session is what answers the events; nothing else
wakes it) unless its watch folder retired after the post, or with a line still owed in a watcher's replies-owed.md (mergeworthy:reply).
The final message is the hook input's last_assistant_message (the transcript may not hold it yet). stop_hook_active skips only
the check-in: every other check holds until it is met, except a late `drafting:` owed line, which blocks once (Claude Code itself ends the turn after 8 blocks in a row).
While the last message the user typed asks to stop or pause (steward.asks_stop), the turn ends with no check."""
import glob, hashlib, itertools, json, os, re, subprocess, sys, time
sys.path.insert(0, os.path.dirname(os.path.realpath(__file__)))
import failclosed, transcript_facts
d = json.load(sys.stdin)
active = bool(d.get('stop_hook_active'))
try:
    facts = transcript_facts.read(d['transcript_path'])
except (KeyError, TypeError, OSError):
    # Without the transcript, what the session did can't be checked: block once; on the stop after, the final message's
    # own checks still run (this session can't make its transcript readable)
    claude = subprocess.run(['ps', '-p', os.environ.get('CLAUDE_PID', ''), '-o', 'command='], capture_output=True, text=True).stdout
    if '--no-session-persistence' in claude.split(): sys.exit(0)  # a run that keeps no transcript (claude -p for a program's output)
    if not active:
        print(f"stop-lint can't read this session's transcript ({d.get('transcript_path')}), so whether its work is finished can't be checked. "
              "Re-check it yourself: anything owed, unfinished or unwatched, do now; then end the turn.", file=sys.stderr)
        sys.exit(2)
    facts = transcript_facts.Facts()
import forge, post_words, report, steward, t3_tasks
from shellcmd import segments, prog, git_argv, Where
# A T3 Code delegated child (its thread has a parent in T3's state, or its prompt says so): its result is its last message, and the main session owns replies and next steps
t3_chain = steward.threads(d.get('session_id'))  # its T3 thread, then the threads that delegated it; [] outside T3 Code
child = len(t3_chain) > 1 or facts.child_opening
reg = os.path.expanduser('~/.claude/gh-watch-dirs.txt')
def watching(wd):  # wd's watcher daemon runs
    try: os.kill(int(steward.first(os.path.join(wd, 'gh-watch.pid'))), 0)
    except (ValueError, OSError): return False
    return True
live_dirs = [wd for wd in ((l.strip() for l in open(reg)) if os.path.exists(reg) else ()) if wd and watching(wd)]
# a live watcher that sends wd's events to this session's T3 thread (gh-watch.py's wake_thread): its Monitor
t3_dirs = {wd for wd in live_dirs if steward.first(os.path.join(wd, 't3-thread')) in t3_chain}
posted, posted_at, monitors, dead, wakers = facts.posted, facts.posted_at, set(facts.monitors), set(facts.dead), facts.wakers
commands, monitor_cmds, opened_task, delegated, last_user = facts.commands, facts.monitor_cmds, facts.opened_task, facts.delegated, facts.last_user
# The final message as the harness hands it over: the transcript may not hold it yet when this hook runs
asked, last = facts.said(d.get('last_assistant_message'))
# The GENUINE-FORK lines of the final messages this hook let end a turn in this session: under T3 Code only those reached the user
# whole, since T3 folds a text the turn went on past (after this hook's feedback too) into a one-line summary
SENT = os.path.expanduser(f"~/.claude/mergeworthy-forks/{re.sub(r'[^\w-]', '', d.get('session_id') or '') or 'none'}.json")
def sent():
    try: return set(json.load(open(SENT)))
    except (OSError, ValueError): return set()
def finish():  # the turn ends with `last`: its forks are asked; a host that goes on past it (agy.py's owed checks) says so in the input
    if report.forks(last) and t3_tasks.under_t3() and not d.get('mergeworthy_continues'):
        try:
            os.makedirs(os.path.dirname(SENT), exist_ok=True)
            json.dump(sorted(sent() | report.forks(last)), open(SENT, 'w'))
        except OSError: pass  # unwritten, the fork may be asked once more
    sys.exit(0)
# The user asked to stop or pause: the turn ends as they asked, until they write again
if steward.asks_stop(last_user): finish()
cwd_d = d.get('cwd') or ''
import work_folder
# Each stop reads the whole session's commands: their parses are kept per session (by the parser's pin and the command), so a
# stop parses only the commands since the last one
_parse_dir = os.path.expanduser('~/.claude/mergeworthy-parses')
_parse_file = os.path.join(_parse_dir, re.sub(r'[^\w-]', '', d.get('session_id') or '') or 'none') + '.json'
try: parsed = json.load(open(_parse_file))
except (OSError, ValueError): parsed = {}
import shellcmd
_pin = hashlib.sha256(open(shellcmd.REQUIREMENTS, 'rb').read()).hexdigest()[:16]
_key = lambda c: hashlib.sha256((_pin + c).encode()).hexdigest()[:32]
def runs(rx):  # the simple commands of this session's commands that rx finds a word of: a push names git, a work folder's path names it
    from concurrent.futures import ThreadPoolExecutor
    todo = [c for c in dict.fromkeys(commands) if _key(c) not in parsed and re.search(rx, c)]
    if todo:
        with ThreadPoolExecutor(8) as ex:  # each parse is its own shfmt process
            done = list(zip(todo, ex.map(shellcmd.parse, todo)))
        parsed.update({_key(c): segs for c, (segs, err) in done})
        keep = {_key(c): segs for c, (segs, err) in done if 'shell parser' not in err}  # not what a missing parser made of it
        try:
            os.makedirs(_parse_dir, exist_ok=True)
            [os.remove(os.path.join(_parse_dir, f)) for f in os.listdir(_parse_dir) if os.path.getmtime(os.path.join(_parse_dir, f)) < time.time() - 30 * 86400]
            old = json.load(open(_parse_file)) if os.path.exists(_parse_file) else {}
            open(_parse_file + '.tmp', 'w').write(json.dumps({**old, **keep})); os.replace(_parse_file + '.tmp', _parse_file)
        except (OSError, ValueError): pass  # the parses still hold for this stop
    return [prog(t) for c in commands if re.search(rx, c) for t in parsed[_key(c)]]
acted = posted or any(t[:3] in (['gh', 'pr', 'create'], ['gh', 'issue', 'create']) or t[:1] == ['git'] and git_argv(t, Where(cwd_d or '.'))[2] == 'push'
                      for t in runs(r'\b(?:git|gh)\b'))
# the folders it works in: its cwd, those of the files it wrote or edited, and where its commands cd, write, run git or the step
# tools; one it only read isn't
worked = [cwd_d] + [os.path.dirname(p) for p in facts.edited]
for t in runs(r'\.mergeworthy/work|-work\b'):
    name = os.path.basename(t[0]) if t else ''
    worked += [x for x in t[1:] if not x.startswith('-')] if name in (
        'cd', 'pushd', 'mkdir', 'gh-watch-start', 'gate-pass', 'pr-steps', 'memory-prep', 'post-lint', 'thread-context') else []
    worked += [t[i + 1] for i in range(len(t) - 1) if t[i] == '-C' and name == 'git' or re.fullmatch(r'\d*>>?|&>>?', t[i])]
task_dirs = {t for p in dict.fromkeys(worked) if p.startswith(('/', '~', '$HOME/', '${HOME}/')) and (t := work_folder.task_of(p))}
# mergeworthy work (a task, a work folder, a push or post, a watcher, an agent it started) gets the hand-back check;
# a plain question answered doesn't
working = opened_task or acted or delegated or bool(task_dirs or monitor_cmds or t3_dirs)
# the check-in asks only where work can still be waiting after the answer: a work folder it worked in, an agent it started, a Monitor
may_wait = delegated or bool(task_dirs or monitor_cmds or t3_dirs)
def handback_check():
    offer = report.offer(last)
    if working and offer and not report.fork_lines(last):
        print(f"Your last message hands the next step back (\"{offer.group(0)}\"). If it is your own recommendation or in scope, "
              "do it now; if it waits on something (CI, an agent, a reply), arm a Monitor or a background command that wakes you when it lands, "
              "and continue then. Ask only for one of the reasons in always-on.md's \"Do, don't offer\" "
              f"({', '.join(report.FORK_REASONS)}); then include a line `GENUINE-FORK: <reason>: <options>; I recommend <pick>; regression: none` with that reason word.", file=sys.stderr)
        sys.exit(2)
# A fork line declares its regression; an option worse than main is a bug to fix, redesign or revert, unless an outside constraint forces it
REGRESSION = ("If an option breaks what works on main, or is worse than main in a benchmark beyond run-to-run spread, that is a bug: trace its source "
              "lines and fix, redesign or revert it (code §No regressions). Only an outside constraint you can cite allows such an option in a fork: "
              "label the options `A)`, `B)`, close with `; regression: A, forced by <source path:line> (<the constraint>)` and recommend another label "
              "(`I recommend B`; always-on: Do, don't offer).")
FORK_REGRESSION = {
    'undeclared': "Close the fork line with `; regression: none` when no option is worse than main, else with the labelled form below",
    'stray_cost': ("Your fork line names a cost (\"{word}\") outside the option its `regression:` field declares: move the cost into the declared "
                   "option, or declare the option that carries it in the labelled form below; a remark that is no option's cost goes above the fork line"),
    'unlisted': "Your fork line's `regression:` label names no listed option: label the options `A)`, `B)` and declare the one that regresses",
    'missing_evidence': "Your fork line's regression is forced by no source path:line",
    'unresolved': "Your fork line's `I recommend` is no bare option label: write it as `I recommend <the label of an option that avoids it>;`, e.g. `I recommend B;` when A regresses",
    'recommends_regression': "Your fork line recommends the option it declares worse than main",
}
def regression_fork_check():
    bad = report.regression_forks(last)
    if bad:
        line, why, word = bad[0]
        print(f"{FORK_REGRESSION[why].format(word=word)} (\"{line[:120]}\"). {REGRESSION}", file=sys.stderr)
        sys.exit(2)
    prose = report.regression_prose(last) if working else []
    if prose:
        print(f"Your message accepts, or asks whether to ship, a regression in prose (\"{prose[0][:240]}\"). {REGRESSION}", file=sys.stderr)
        sys.exit(2)
# A fork names the always-on reason the user must decide it: one about the agent's own reversible work is no fork
def fork_reason_check():
    bare = report.unreasoned_forks(last)
    if bare:
        print(f"Your GENUINE-FORK line names no reason the user must decide it (\"{bare[0][:100]}\"). A fork about your own reversible "
              "work is none: do your pick now. Otherwise open the line with the reason and a colon, one of "
              f"{', '.join(report.FORK_REASONS)} (`GENUINE-FORK: irreversible: <options>; I recommend <pick>; regression: none`; always-on: Do, don't offer).", file=sys.stderr)
        sys.exit(2)
# A "best solution?" asked about work whose ratings this session's work folder holds is answered from them
BEST = re.compile(r"\b(best|better|ideal|optimal|right|cleanest|pinnacle)\b[^.?!\n]{0,40}\b(solution|approach|design|way|fix|option|code)s?\b[^.!\n]*\?"
                  r"|\b(solution|approach|design|fix|code)\b[^.?!\n]{0,30}\b(best|better|ideal|optimal|right)\b[^.!\n]*\?", re.I)
def ratings(wf):  # the rating records at any depth of wf, outside the checkouts in it (a repo's own docs/decisions/ are no rating)
    for root, dirs, files in os.walk(wf):
        dirs[:] = sorted(x for x in dirs if not os.path.exists(os.path.join(root, x, '.git')))
        yield from (os.path.relpath(os.path.join(root, f), wf) for f in sorted(files)
                    if f in ('approach.md', 'converge.md', 'rating.md') or f.endswith('.md') and os.path.basename(root) == 'decisions')
def best_check():
    if not BEST.search(last_user): return
    for wf in sorted(task_dirs):
        kinds = {}  # approach.md, converge.md, rating.md or decisions/: each kind present is named by one of its files
        for r in ratings(wf): kinds.setdefault('decisions/' if os.path.basename(os.path.dirname(r)) == 'decisions' else os.path.basename(r), []).append(r)
        unnamed = [r for rs in kinds.values() if not any(r in last for r in rs) for r in rs]
        if unnamed:
            print(f"This asks whether a design is the best one, and {wf} holds ratings of a kind your message names no file of ({', '.join(unnamed)}): "
                  "read them, and answer from them, naming one file of each kind (approach.md, decisions/, converge.md, rating.md) and any rating you overturn, with what evidence.", file=sys.stderr)
            sys.exit(2)
# A checkable fact left unchecked in the reply (mergeworthy:writing §Evidence for claims)
def unchecked_check():
    m = report.unchecked(last)
    if m:
        print(f"Your last message leaves a fact unchecked (\"{m.group(0)}\"). If it can be checked (the code, a package's source, a doc, "
              "a command), check it now and answer from what you found, also when asked to answer now. An unknown stands only with "
              "the attempt that failed, quoted in the same paragraph (mergeworthy:writing §Evidence for claims).", file=sys.stderr)
        sys.exit(2)
# A fork is asked once per session: a GENUINE-FORK line already sent blocks, answered or not (it waits in questions-owed.md);
# under T3 Code, sent is a final message's (above), elsewhere any earlier text's, which Claude Code shows as it streams
def fork_check():
    if report.forks(last) & (sent() if t3_tasks.under_t3() else asked):
        print("This GENUINE-FORK line was already sent to the user in this session. Ask a fork once: until they answer, "
              "it waits in questions-owed.md, and a later report doesn't repeat it. Send it again only with changed "
              "options; to refer to it, quote it (always-on: Do, don't offer).", file=sys.stderr)
        sys.exit(2)
# A Running list in the reply is checked against T3 task status: each task it names was launched or read (task_status) after the
# user's last message, and none has a terminal status.
def running_check():
    text = report.running_list(last)
    if text is None: return
    status, thread, seen, launched = facts.tasks.result()
    # a link names a thread, and a list with no link names a thread by a title its tasks hold ("memory refresh" is the refresh just
    # launched). It is finished only when every task of it is; it is current when one of them was heard of since the user's last message.
    threads = {}
    for i in status: threads.setdefault(thread[i], []).append(i)
    named = [g for n, g in threads.items() if re.search(r'(?:%3a|[^\w-])' + re.escape(n) + r'(?![\w-])', text)]
    if not named:
        for t in {t.lower() for _, t in status.values() if t and t.lower() in text}:
            named.append(threads[thread[[i for i, (_, u) in status.items() if t in u.lower()][-1]]])
    label = lambda g: next((status[i][1] for i in g if status[i][1]), g[0])
    done = [label(g) for g in named if all(re.match(r'(completed|failed|cancel+ed|interrupted|error)', status[i][0]) for i in g)]
    stale = [label(g) for g in named if not set(g) & seen]
    if launched and (done or stale):
        print(f"Your Running list names {', '.join(done)}, whose task status is terminal." if done else
              f"Your Running list names {', '.join(stale)}, not read from T3 since the user's last message.", "Read task_status for each agent you list "
              "and list only the ones still working (mergeworthy:writing §Reports to the user).", file=sys.stderr)
        sys.exit(2)
# A message opening with "it's done" names no linked PR or MR that is still a draft or not green (mergeworthy:merging, Ready).
def done_check():
    unfinished = []
    for host, path, n in report.done_links(last):
        url = f'https://{host}/{path}/{"pull" if host == "github.com" else "-/merge_requests"}/{n}'
        if host == 'github.com':
            pr = forge.pull(path, n)[0]
            if not isinstance(pr, dict):
                unfinished.append(f"{url} (gh couldn't read it)"); continue
            if pr.get('state') != 'open': continue
            check_runs = forge.check_runs(path, pr['head']['sha'])[0]
            if not isinstance(check_runs, dict):
                unfinished.append(f"{url} (gh couldn't read its checks)"); continue
            red = [r.get('name') for r in check_runs.get('check_runs', []) if r.get('conclusion') not in ('success', 'skipped', 'neutral')]
            why = (['draft'] if pr.get('draft') else []) + ([f"checks not green: {', '.join(red[:3])}"] if red else [])
        else:
            mr = forge.merge_request(host, path, n)[0]
            if not isinstance(mr, dict):
                unfinished.append(f"{url} (glab couldn't read it)"); continue
            if mr.get('state') != 'opened': continue
            ci = (mr.get('head_pipeline') or {}).get('status') or 'no pipeline'
            why = (['draft'] if mr.get('draft') else []) + ([f'pipeline {ci}'] if ci != 'success' else [])
        if why: unfinished.append(f"{url} ({', '.join(why)})")
    if unfinished:
        print("Your message opens by calling the work done, but these PRs/MRs it links aren't: " + '; '.join(unfinished) +
              ". Say what is left on each instead (the converge gates, green CI, ready), and do it (mergeworthy:merging, Ready).", file=sys.stderr)
        sys.exit(2)
# A sentence whose subject is a PR (`#N`, `owner/repo#N`, its URL, `PR #N`, `CI on #N`) and that states its live state (a draft,
# ready, merged, CI green or red) is checked against GitHub now: the PR may have moved since the agent last looked (a maintainer
# marks it ready, CI finishes), and the user acts on what the report says. "My reply to #12 is a draft" has another subject.
def session_links():
    """{number: the repos whose PR or issue of that number the text the user typed (t3_tasks.typed: no notice or tool result) or the agent wrote linked, newest first}, from the
    transcript's last 4,000 lines: a bare #N means the one the session named."""
    links = {}
    try:
        for l in itertools.islice(shellcmd.rlines(d['transcript_path']), 4001):  # rlines yields b'' first after a final newline
            if not re.search(rb'[\w.-]/[\w.-]+(?:#|/pull/|/issues/)\d', l): continue
            try: e = json.loads(l)
            except ValueError: continue
            m = e.get('message') if isinstance(e, dict) and e.get('type') in ('user', 'assistant') else None
            c = m.get('content') if isinstance(m, dict) else None
            texts = [t3_tasks.typed(c)] if e['type'] == 'user' else [x.get('text') or '' for x in c if isinstance(x, dict) and x.get('type') == 'text'] if isinstance(c, list) else []
            for repo, n in reversed([link for t in texts for link in report.numbered_links(t)]): links.setdefault(n, []).append(repo)
    except (KeyError, TypeError, OSError): pass  # no transcript: the message's links and the checkout's remotes still hold
    return links
def state_check():
    url_repos, claims = report.linked_repos(last), report.state_claims(last)
    linked = session_links() if any(not key[0] for _, key, _ in claims) else {}
    states, wrong = {}, []
    for claim, key, sentence in claims:
        if key not in states:
            pr, why = None, ''
            named = [r for r, n in report.numbered_links(last) if n == key[1]] + linked.get(key[1], [])  # the message's own, then the session's
            repos = [key[0]] if key[0] else list(dict.fromkeys(named + url_repos + forge.remotes(d.get('cwd') or '.')))
            for repo in repos:
                pr, why = forge.pull(repo, key[1])
                if pr is not None or 'HTTP 404' not in (why or ''): break
            if pr is None and 'HTTP 404' in (why or '') and any(isinstance(i := forge.issue(r, key[1])[0], dict) and 'pull_request' not in i for r in repos[:1]):
                states[key] = None  # an issue, not a PR: its state is no PR state
                continue
            if not isinstance(pr, dict):
                print(f"Your message states #{key[1]}'s state (\"{sentence.strip()[:120]}\"), and gh couldn't read that PR ({(why or 'no repo to look in').strip()[:120]}). "
                      "Name it by its URL, read its state live (`gh pr view <url> --json isDraft,state,statusCheckRollup`), and say what that shows.", file=sys.stderr)
                sys.exit(2)
            check_runs, why = forge.check_runs(pr['base']['repo']['full_name'], pr['head']['sha'], per_page=100)
            if not isinstance(check_runs, dict):
                print(f"Your message states {pr.get('html_url')}'s state, and gh couldn't read its checks ({(why or '').strip()[:120]}): read them live and say what they show.", file=sys.stderr)
                sys.exit(2)
            check_runs = check_runs.get('check_runs', [])
            states[key] = (pr, [r.get('name') for r in check_runs if r.get('conclusion') in ('failure', 'timed_out', 'cancelled', 'action_required', 'startup_failure')],
                           [r.get('name') for r in check_runs if r.get('status') != 'completed'], len(check_runs))
        if states[key] is None: continue
        pr, red, pending, total = states[key]
        ok = {'a draft': pr.get('draft') and pr.get('state') == 'open', 'ready for review': not pr.get('draft') and pr.get('state') == 'open',
              'merged': pr.get('merged'), 'green': total and not red and not pending, 'red': bool(red)}[claim]
        if not ok:
            actual = ('merged' if pr.get('merged') else pr.get('state', '?')) + (', a draft' if pr.get('draft') else ', ready for review' if pr.get('state') == 'open' else '') + \
                     f"; checks: {len(red)} failing, {len(pending)} pending, of {total}"
            wrong.append(f"{pr.get('html_url')} is {claim}, you say (\"{sentence.strip()[:100]}\"); GitHub says {actual}")
    if wrong:
        print("Your message states a PR's state that GitHub contradicts now: " + '; '.join(wrong) + ". Re-read it live and say what it shows "
              "(mergeworthy:writing §Evidence for claims); then act on it (a ready PR: the reply loop; red CI: fix it).", file=sys.stderr)
        sys.exit(2)
if not child:
    for check in (regression_fork_check, handback_check, fork_reason_check, best_check, unchecked_check, fork_check, running_check, done_check, state_check): check()
own_dirs = set(t3_dirs)
for wd in (l.strip() for l in open(reg)) if os.path.exists(reg) else ():
    # or a watch dir this session works through from elsewhere (its cwd is a repo, the watch dir an artifact root):
    # it watches its events.log, starts its watcher or gates a draft in it. Only reading another session's files
    # (its state, its log) doesn't make that session's owed replies this one's.
    home_wd = wd.replace(os.path.expanduser('~'), '~', 1)
    def mentions(c): return wd in c or home_wd in c
    if wd and (cwd_d == wd or cwd_d.startswith(wd.rstrip('/') + '/') or any(map(mentions, monitor_cmds))
               or any(re.search(r'\b(gh-watch-start|gate-pass)\s+(--main\s+)?(\S*/)?(' + re.escape(wd) + '|' + re.escape(home_wd) + r')(/\S*)?(\s|$)', c) for c in commands)): own_dirs.add(wd)  # started or posted from there, not merely mentioned
_env = os.path.expanduser('~/.mergeworthy/settings.env')
# MERGEWORTHY_WATCHER in the environment wins over the plugin option, as for every script
watcher_on = (os.environ.get('MERGEWORTHY_WATCHER') or ('off' if 'MERGEWORTHY_WATCHER=off' in (open(_env).read() if os.path.exists(_env) else '') else 'on')) != 'off'
# A headless run (`claude -p`, entrypoint sdk-cli) has no Monitor tool: its caller watches
headless = any(facts.tail_sdk)
# A steward pass's round (gh-watch-start --round, mergeworthy:steward) names its session in <dir>/passed: that dir's owed lines hold the
# session's turn as a live watcher's do. It has no daemon, so a post there still needs a live watcher, as any post does
pass_dirs = {wd for wd in ((l.strip() for l in open(reg)) if os.path.exists(reg) else ()) if d.get('session_id') and steward.passed_by(wd) == d['session_id']}
own_dirs |= pass_dirs
def retired_since(at):  # a watch dir of this session's retired after its last post (by its watcher, or by the user's ask): nothing left to wake it for
    import datetime
    t = datetime.datetime.fromisoformat(at.replace('Z', '+00:00')).timestamp() if at else 0
    return any(os.path.getmtime(p) >= t for p in (os.path.join(wd, 'retired') for wd in own_dirs) if os.path.exists(p))
if posted and watcher_on and not child and not headless and not t3_dirs and not (monitors - dead) and not retired_since(posted_at):  # a child's posts are its main session's to watch
    # under T3, a watcher of this session's that dropped its t3-thread (the thread or t3 gone) wakes nothing: its events.log says why
    dropped = [wd for wd in live_dirs if t3_chain and steward.first(os.path.join(wd, 'session')) == d.get('session_id')
               and not os.path.exists(os.path.join(wd, 't3-thread'))]
    if dropped:
        how = (f"The watcher in {dropped[0]} stopped waking this T3 thread (its events.log's WATCH ERROR says why): run "
               f"`gh-watch-start {dropped[0]}` again and arm the Monitor it prints, if any")
    elif t3_chain:
        how = "Run `gh-watch-start <your work folder> <owner/repo> <N>`: its watcher then wakes this T3 thread itself"
    else:
        how = "Run `gh-watch-start <your work folder> <owner/repo> <N>` and arm the Monitor it prints, with the longest timeout; re-arm it whenever it expires"
    print("You posted on GitHub in this session and nothing wakes it on a watcher's events, so replies go unseen: nothing else answers them. "
          + how + " (mergeworthy:reply step 1).", file=sys.stderr)
    sys.exit(2)
# The owed-reply list: the daemon records each human comment in the live watcher's replies-owed.md; a turn
# cannot end with a line still owed.
if watcher_on and not child:
    for wd in sorted(own_dirs):
        f = os.path.join(wd, 'replies-owed.md')
        owed = [l.strip() for l in open(f) if l.strip() and not l.startswith('#')] if os.path.exists(f) else []
        try:
            os.kill(int(open(os.path.join(wd, 'gh-watch.pid')).read().strip()), 0)
        except (OSError, ValueError):
            if wd not in pass_dirs:  # a dir this session's round passed has no daemon: its owed lines are checked below
                # a retired watcher has nothing left to answer; one that died still owes its lines, and sees no new comment
                if not os.path.exists(os.path.join(wd, 'retired')) and any(not l.lower().startswith('done:') for l in owed):
                    print(f"The watcher in {wd} isn't running and its replies-owed.md still has open lines ({owed[0][:120]}): restart it "
                          f"(`gh-watch-start {wd} <owner/repo>`), arm the Monitor it prints if any, then answer them (mergeworthy:reply).", file=sys.stderr)
                    sys.exit(2)
                continue
        import datetime
        try: events_text = open(os.path.join(wd, 'events.log'), errors='replace').read()
        except OSError: events_text = ''
        def late(l):  # a `drafting:` line whose ETA is still ahead but over 30 minutes after its comment: it doesn't hold (reply step 3)
            m = re.match(r'drafting:\s+(\S+)\s+(\S+)', l, re.I)
            cid = m and re.search(r'(?:note_|issuecomment-|discussion_r|#r)(\d+)', m.group(1))
            when = cid and re.search(rf'\b{cid.group(1)} by \S+ (\d{{4}}-\d\d-\d\dT[\d:]+Z)', events_text)
            try:
                eta = when and datetime.datetime.fromisoformat(m.group(2).replace('Z', '+00:00'))
                return bool(when) and datetime.datetime.now(datetime.timezone.utc) < eta and eta - datetime.datetime.fromisoformat(when.group(1).replace('Z', '+00:00')) > datetime.timedelta(minutes=30)
            except ValueError: return False
        def holding(l):  # `holding: <reply url> <ETA>`: a holding reply was posted; `drafting: <comment url> <ETA>`: an agent drafts the answer; ETA is an ISO time
            m = re.match(r'(holding|drafting):\s+(\S+)\s+(\S+)', l, re.I)
            try:
                eta = m and datetime.datetime.fromisoformat(m.group(3).replace('Z', '+00:00'))
                if not eta or eta <= datetime.datetime.now(datetime.timezone.utc): return False
            except ValueError:
                return False
            return not late(l)
        open_owed = [l for l in owed if not l.lower().startswith('done:') and not holding(l)]
        told_file = os.path.join(wd, 'replies-late-told')  # a late line blocks once: repeating it sent one session back 62 times
        told = open(told_file).read().splitlines() if os.path.exists(told_file) else []
        unseen = [l for l in open_owed if late(l) and l not in told]
        if unseen:
            with open(told_file, 'a') as t: t.write(unseen[0] + '\n')
            print(f"replies-owed.md in {wd}: {unseen[0][:120]}: that line's ETA is over 30 minutes after the comment, so it doesn't hold. "
                  "Post a holding reply now, through post's fast form, with what you found so far and when the answer comes, "
                  "and write `holding: <reply url> <ETA>` (mergeworthy:reply step 3).", file=sys.stderr)
            sys.exit(2)
        open_owed = [l for l in open_owed if not late(l)]
        if open_owed:
            print(f"replies-owed.md in {wd} still has an owed reply ({open_owed[0][:120]}). Answer it through the gate and clear the "
                  "line with 'done: <reply url> <what changed>' (mergeworthy:post step 5), or clear it with the reason no reply is owed. "
                  "An answer due more than 30 minutes after the comment gets a holding reply now, through post's fast form, "
                  "with what you found so far and when the answer comes (`holding: <reply url> <ETA>`, mergeworthy:reply step 3).",
                  file=sys.stderr)
            sys.exit(2)
# A known defect in an open PR's own diff (defects-open.md, task §Files) is named once at a turn's end: pre-bash-guard holds the PR's
# next push and its ready until the line is cleared or the PR's body shows it
if watcher_on and not child:
    for wd in sorted(own_dirs):
        told_file = os.path.join(wd, 'defects-told')
        told = open(told_file).read().splitlines() if os.path.exists(told_file) else []
        if unseen := [x for x in work_folder.open_defects([wd]) if x[3] not in told]:
            with open(told_file, 'a') as t: t.write(''.join(x[3] + '\n' for x in unseen))
            print(f"defects-open.md in {wd} has open lines ({'; '.join(x[3][:120] for x in unseen)}): fix each in its own commit and clear it as "
                  "`fixed in <sha>: …`; until then, pre-bash-guard holds its PR's next push and ready while the body's notes table lacks its bug row (mergeworthy:task §Dispositions)."
                  + ('' if all(x[1] for x in unseen) else " A line names its PR first: `<owner/repo#N>: <the defect>`, an MR `gitlab.com/<path>!N: …`."), file=sys.stderr)
            sys.exit(2)
# A promise posted with a time (`by 2026-10-12T17:30Z`, `by 18:00 UTC`, in its PROMISED line or its draft) is kept by then: past it,
# a line still opening with PROMISED, not cleared by the commit or link that delivers it (task §Files), blocks the turn
if watcher_on and not child:
    import datetime, time
    BY = re.compile(r'\b(?:by|before)\s+(\d{1,2}):(\d{2})\s*(?:Z|UTC)\b|' + '|'.join(w['status']['by'] for w in post_words.WORDS.values()), re.I)
    def due(text, written):
        """The first promised time in text, in any language post_words lists; a bare time of day is the first one after the draft was written."""
        m = BY.search(text)
        if not m: return None
        if not m[1]: return datetime.datetime.fromisoformat(next(g for g in m.groups()[2:] if g).replace('Z', '+00:00')).timestamp()
        w = datetime.datetime.fromtimestamp(written, datetime.timezone.utc)
        t = w.replace(hour=int(m[1]) % 24, minute=int(m[2]), second=0, microsecond=0)
        return (t + datetime.timedelta(days=1) if t < w else t).timestamp()
    for po in sorted(p for wd in own_dirs for p in glob.glob(os.path.join(wd, 'proposals-open.md')) + glob.glob(os.path.join(wd, '*', 'proposals-open.md'))):
        for l in open(po, errors='replace'):
            if not l.startswith('PROMISED'): continue
            name = re.search(r'\(([^()\s]+\.md)[,)]', l)
            # a draft in drafts/<folder>/ is this promise's unless the folder's thread-context.md (post step 1) names another thread
            ref = re.match(r'PROMISED\s+((?:[\w.-]+/)+[\w.-]+[#!]\d+|[#!]\d+)\b', l)
            def ours(x):
                tc = os.path.join(os.path.dirname(x), 'thread-context.md')
                root = re.match(r'# Thread context: (\S+)', open(tc, errors='replace').readline()) if ref and os.path.isfile(tc) else None
                return not root or root[1] == ref[1] or '/' not in ref[1] and root[1].endswith(ref[1])
            drafts = [x for n in ([name[1]] if name else []) for x in glob.glob(os.path.join(os.path.dirname(po), 'drafts', n)) + [y for y in glob.glob(os.path.join(os.path.dirname(po), 'drafts', '*', n)) if ours(y)]]
            at = due(l, os.path.getmtime(drafts[0] if drafts else po)) or next((t for t in (due(open(x, errors='replace').read(), os.path.getmtime(x)) for x in drafts) if t), None)
            if at and at < time.time():
                print(f"A promise in {po} fell due at {datetime.datetime.fromtimestamp(at, datetime.timezone.utc):%Y-%m-%dT%H:%MZ} and isn't delivered: {l.strip()[:200]}. "
                      "Deliver it now, or post (through the gate) why it's late and when it lands; then open the line with `DONE <commit or link>` (mergeworthy:task §Files).", file=sys.stderr)
                sys.exit(2)
# Each FOLLOW-UP the watcher reported is sorted by a verdict line in followups-sorted.txt within 30 minutes (mergeworthy:rules step 6),
# by the session whose dir's events.log got it (steward.recipient chose it): the session's own dirs, and a declared steward's; the
# steward's folder only in the pass whose round ran there (pass_dirs)
if watcher_on and not child:
    st = steward.read()
    for wd in sorted(own_dirs | ({st[0]} if st and steward.is_steward(d.get('session_id'), cwd_d) else set())):
        if steward.quiet(wd) and wd not in pass_dirs: continue
        f = os.path.join(wd, 'followups-sorted.txt')
        late = [k for _, k, _ in steward.unsorted(wd, 1800)]
        if late:
            print(f"These FOLLOW-UP and MAINTAINER REVIEW events in {wd}/events.log are unsorted after 30 minutes: {', '.join(dict.fromkeys(late))}. Brief the sort "
                  f"(mergeworthy:rules step 6) and record each as `<sha, commit, PR or review URL> MISS|TASTE|WORKED|DIRECTION <link or reason>` in {f}.", file=sys.stderr)
            sys.exit(2)
# The task isn't finished while its scope.md has an open box (task step 10 walks them). A turn ends with one only when something
# this session armed will wake it for the work (a live Monitor, a background command, an agent it launched) or with a
# GENUINE-FORK the user must answer. A session that opened `task` or pushed or posted has a scope.md (task steps 2-3).
if (opened_task or acted) and not child and not headless:
    import agent_jobs
    folders = set(own_dirs) | task_dirs
    scopes = {f: open(os.path.join(f, 'scope.md'), errors='replace').read() for f in folders if os.path.isfile(os.path.join(f, 'scope.md'))}
    scopes = {f: t for f, t in scopes.items() if re.match(r'\s*Tier:', t)}
    if not scopes:
        print("This session works on a task (it opened mergeworthy:task, or pushed or posted) and no work folder it used has a scope.md "
              "opening with `Tier: <0|S|M|L>, because <signals>`: write ~/.mergeworthy/work/<task>/scope.md, with each ask and its link as "
              "a checkbox (mergeworthy:task steps 2-3), then run the steps it leads to.", file=sys.stderr)
        sys.exit(2)
    open_items = [(f, m) for f, t in sorted(scopes.items()) for m in re.findall(r'^\s*[-*] \[ \] (.+)$', t, re.M)]
    jobs = [j for _, j in agent_jobs.jobs() if j.get('session') == d.get('session_id') and not agent_jobs.finished(j)] if d.get('session_id') else []
    live = [w for w in wakers if w not in dead] + jobs + sorted(t3_dirs)
    if open_items and not live:
        fks = report.fork_lines(last)
        if not fks:
            print(f"{open_items[0][0]}/scope.md still has open items ({'; '.join(m[:80] for _, m in open_items[:3])}) and nothing this session "
                  "started will wake it: no live Monitor, background command or agent. Do the next one now. If it waits on something (CI, a review, "
                  "an agent), arm a Monitor or a background command that ends when it lands, and continue then. Only what the user alone "
                  "can decide ends the turn, as a GENUINE-FORK line (always-on: Every session).", file=sys.stderr)
            sys.exit(2)
        decs = [dec for t in scopes.values() for dec in work_folder.markers(t)]
        stop_w = {'that', 'this', 'with', 'from', 'have', 'should', 'would', 'could', 'recommend', 'regression', 'none', 'option', 'whether', 'instead'}
        words_of = lambda s: {w for w in re.findall(r'[a-z0-9]{4,}', s.lower()) if w not in stop_w}
        for fk in fks:
            fw = words_of(fk)
            hit = next((dec for dec in decs if len(fw & words_of(dec)) >= 3), None)
            if hit:
                print(f"Your GENUINE-FORK re-asks a decision already recorded in scope.md (`# user decision: {hit[:100]}`): "
                      "follow the recorded user decision and continue the open item instead of stopping (mergeworthy:task §Scope).", file=sys.stderr)
                sys.exit(2)
# A person typed in the main session's log after what its memory.md covers, which is nothing from the last 2 hours: the session-start order is repeated, at most hourly
if not child:
    sys.path.insert(0, os.path.dirname(os.path.realpath(__file__)))
    import time, memory_file as mf
    try: root = mf.for_cwd(cwd_d, d.get('session_id'))
    except (OSError, ValueError): root = None
    stamp = root and os.path.join(root, '.memory-order-repeated')
    if root and time.time() - (os.path.getmtime(stamp) if os.path.exists(stamp) else 0) > 3600:
        cov = mf.covered(root)
        if (not cov or time.time() - mf.stamp(cov) > 7200) and mf.behind(root):
            open(stamp, 'w').close()
            print(mf.order(root, live=True), file=sys.stderr)
            sys.exit(2)
# An agent this session launched has finished (its transcript went quiet) and its job is still open: its result is unread; or T3
# hasn't started its run, and no completion wakes the session for one that never starts
if not child and d.get('session_id'):
    sys.path.insert(0, os.path.dirname(os.path.realpath(__file__)))
    import agent_jobs, shlex
    for f, j in agent_jobs.jobs():
        if j.get('session') != d['session_id']: continue
        release = f"`agent-job done {shlex.quote(j['key'][:200])}`"
        done = agent_jobs.finished(j)
        if done:
            print(f"The agent for {j['key'][:200]} has finished (its transcript {done[0]} went quiet) and its job is open: read its "
                  f"result (task_status / its report), act on it, then {release} (mergeworthy:delegate step 6).", file=sys.stderr)
            sys.exit(2)
        if j.get('run') and steward.unstarted(j['run']):
            if steward.started(j['run']) is False and time.time() - agent_jobs.launched(j) < steward.START_WITHIN:
                print(f"T3 hasn't started the agent for {j['key'][:200]} yet: wait until it starts (`sleep 30`, then end the turn again; mergeworthy:delegate step 5).", file=sys.stderr)
            else:
                seat = ' on the fallback seat (mergeworthy:delegate §Reviewers)' if j.get('role') == 'review' else ''
                print(f"T3 never started the agent for {j['key'][:200]}, so nothing will wake this session for it: cancel it (task_cancel), {release}, "
                      f"then relaunch it{seat} with a new clientRequestId: T3 answers a used one with the old task.", file=sys.stderr)
            sys.exit(2)
# Hook scripts run from ~/.mergeworthy/current (hooks/run), but the hook list is the one this session started with: when a newer
# version changed hooks.json, say so once per session
own_root, cur = os.environ.get('CLAUDE_PLUGIN_ROOT') or '', os.path.realpath(os.path.expanduser('~/.mergeworthy/current'))
def hook_list(r):
    try: return open(os.path.join(r, 'hooks', 'hooks.json')).read()
    except OSError: return None
told = os.path.expanduser(f"~/.claude/mergeworthy-restart-told/{d.get('session_id')}")
if (not child and may_wait and d.get('session_id') and '/plugins/cache/' in own_root and os.path.isdir(own_root) and os.path.isdir(cur) and os.path.realpath(own_root) != cur
        and os.path.getmtime(own_root) < os.path.getmtime(cur) and hook_list(own_root) != hook_list(cur) and not os.path.exists(told)):
    os.makedirs(os.path.dirname(told), exist_ok=True); open(told, 'w').close()
    print(f"mergeworthy's hook list changed after this session started ({own_root} -> {cur}): tell the user that a restart of this "
          "session (exit, then `claude --resume`) loads it.", file=sys.stderr)
    sys.exit(2)
# The Skill tool opens the skills this session started with: when a newer version changed them, say once per session where
# the installed text is
def skill_texts(r):
    out = {}
    for f in glob.glob(os.path.join(r, 'skills', '*', '*.md')):
        try: out[os.path.relpath(f, r)] = open(f).read()
        except OSError: pass
    return out
told = os.path.expanduser(f"~/.claude/mergeworthy-skills-told/{d.get('session_id')}")
if (not child and may_wait and d.get('session_id') and '/plugins/cache/' in own_root and os.path.isdir(own_root) and os.path.isdir(cur)
        and os.path.realpath(own_root) != cur and not os.path.exists(told) and skill_texts(own_root) != skill_texts(cur)):
    os.makedirs(os.path.dirname(told), exist_ok=True); open(told, 'w').close()
    names = ', '.join(sorted(os.path.basename(x) for x in glob.glob(os.path.join(cur, 'skills', '*')) if os.path.isdir(x)))
    print(f"The Skill tool opens this session's older copy of the mergeworthy skills ({own_root}); the installed version ({cur}) "
          f"changed them. Until a restart, after opening a skill, read and follow ~/.mergeworthy/current/skills/<name>/SKILL.md "
          f"and paste briefs from there. Installed skills: {names}. Renamed: core -> task; github-threads -> post and reply; "
          "design-loop -> design; delegating -> delegate and rules; past-failures -> rules; verify, guardian and refactor -> converge; mechanisms -> docs/mechanisms.md; memory-refresh -> delegate/memory-refresh.md.", file=sys.stderr)
    sys.exit(2)
# A gap in an API the goal ships isn't excused by main having it too (#212): refuse a report sentence that cites a defect
# behaving the same on main and leaves it unchanged without naming a scope.md item, a tracked PR/issue, or saying it is outside this goal
if not child and last:
    sys.path.insert(0, os.path.dirname(os.path.realpath(__file__)))
    import main_too
    plain_last = re.sub(r'```.*?```', '', last, flags=re.S)
    plain_last = '\n'.join(l for l in plain_last.splitlines() if not l.lstrip().startswith('>'))
    DEFECT = re.compile(r"\b(bug|gap|broken|fails?|missing|leak|race|defect|issue|loss|drops?|regression)\b", re.I)
    LEAVE = re.compile(r"\b(not changing|leaving it|keeping it|won't change|stays? as (?:it )?is|left as (?:it )?is)\b", re.I)
    EXEMPT = re.compile(r"scope\.md|outside (?:this|the) goal|\b(?:tracked in|filed as|PR|issue)\s+(?:https?://|#\d+)", re.I)
    for clause in re.split(r'(?<=[.!?])\s+|\n+', plain_last):
        if main_too.MAIN.search(clause) and DEFECT.search(clause) and LEAVE.search(clause) and not EXEMPT.search(clause):
            print(f"Your reply excuses leaving a defect unchanged because main does it too ({clause.strip()[:160]!r}): "
                  "a gap in an API this goal ships is a critical-path item in scope.md with a finality pass (task §Dispositions, finality step 1), "
                  "never 'not a regression'. Fix/track it in scope.md or name the PR/issue, or state explicitly that it is outside this goal.", file=sys.stderr)
            sys.exit(2)
    # A self-admitted symptom patch or deferred root fix isn't a stopping point (code §Root cause, rules step 1)
    own_words = report.authored(plain_last)
    SYMPTOM_ADMIT = re.compile(
        r"\b(?:(?:I|we)\s+(?:did(?:n't| not)\s+fix(?:\s+\w+){0,3}\s+at\s+the\s+root|"
        r"(?:still\s+)?(?:patched|fixed)\s+the\s+symptom|"
        r"shipped\s+a\s+symptom\s+patch|"
        r"added\s+a\s+workaround\s+instead\s+of\s+(?:fixing\s+)?(?:the\s+)?root)|"
        r"(?:left|leaving)\s+the\s+symptom\s+patch)\b",
        re.I,
    )
    FIX_CITED = re.compile(r"\b(?:fixed|reverted|replaced|removed|landed)\s+in\s+[0-9a-f]{7,40}\b", re.I)
    if (m := SYMPTOM_ADMIT.search(own_words)) and not FIX_CITED.search(plain_last):
        print(f"Your reply admits leaving a symptom patch or unfixed root cause ({m.group(0)!r}) without citing a fixing commit: "
              "fix the producer at the root now (code §Root cause) and cancel stale runs on the broken head instead of deferring (mergeworthy:rules step 1).", file=sys.stderr)
        sys.exit(2)
    # After opening mergeworthy:rules, a non-steward session doesn't wave off a user-named failure as purely its own shortcut without filing an issue or fixing a rule file (rules step 2)
    SELF_EXCUSE = re.compile(
        r"\b(?:(?:purely|just|only)\s+my\s+own\s+(?:shortcut|miss|mistake|fault)|"
        r"my\s+own\s+(?:shortcut|miss),\s+not\s+a\s+(?:broken\s+plugin|missing\s+rule|hook\s+gap)|"
        r"not\s+a\s+(?:broken\s+plugin|missing\s+rule))\b",
        re.I,
    )
    RULE_ACTION = (
        re.search(r"nitedani/mergeworthy#\d+|github\.com/nitedani/mergeworthy/issues/\d+", plain_last, re.I)
        or any(re.search(r'(?:^|/)(?:AGENTS\.md|CLAUDE\.md|always-on\.md|skills/|hooks/)', p) for p in facts.edited)
    )
    if facts.opened_rules and not steward.is_steward(d.get('session_id'), cwd_d) and (m := SELF_EXCUSE.search(own_words)) and not RULE_ACTION:
        print(f"Your reply waves off a failure after opening mergeworthy:rules ({m.group(0)!r}) without filing an issue on nitedani/mergeworthy or fixing a rule file: "
              "trace why no gate caught it and open an issue on nitedani/mergeworthy for the steward (mergeworthy:rules step 2).", file=sys.stderr)
        sys.exit(2)
# Before a turn ends, one check-in (not twice in a row: on the stop after a block, stop_hook_active skips it)
# At most once per MERGEWORTHY_STOP_CHECKIN_SECONDS (default 30 min): every extra turn re-reads the whole context from cache
# Not while T3 holds a delegated task or background command for the session: nothing can be read yet, and its end wakes the session
# Not while a GENUINE-FORK a reply that ended a turn asked (under T3, one finish() recorded as sent) waits for the user's answer: only the user can move the work on
def checkin_due():
    import time
    key = re.sub(r'[^\w-]', '', d.get('session_id') or '') or hashlib.sha256(str(d.get('transcript_path')).encode()).hexdigest()[:16]
    f = os.path.expanduser(f'~/.claude/mergeworthy-stop-checkins/{key}')  # per session (the single file mergeworthy-stop-checkin was shared)
    try:
        last = float(open(f).read().strip())
    except (OSError, ValueError):
        last = 0
    if time.time() - last < float(os.environ.get('MERGEWORTHY_STOP_CHECKIN_SECONDS', '1800')):
        return False
    os.makedirs(os.path.dirname(f), exist_ok=True)
    open(f, 'w').write(str(time.time()))
    return True
if (os.environ.get('MERGEWORTHY_STOP_CHECKIN', 'on') != 'off' and may_wait and not child and not active
        and not report.FORK_LINE.match(last.rstrip().rpartition('\n')[2]) and not (facts.fork_waits.keys() & sent() if t3_tasks.under_t3() else facts.fork_waits) and not steward.pending(d.get('session_id')) and checkin_due()):
    print("Before you stop, check once: is there work the user asked for, or that the "
          "critical path needs, that you could start now? Is anything waiting on you (a reply owed, red CI, a finished agent's result "
          "to read, a dependency that landed)? If so, do it now, or brief a subagent for it. Otherwise reply with one short line "
          "saying nothing is left.",
          file=sys.stderr)
    sys.exit(2)
finish()
