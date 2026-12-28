"""What bin/steward and bin/project-learn both read GitHub with: the agent's badge, a maintainer's association, times, and gh calls
that ride out a transient failure and otherwise exit naming the failed call; the watcher reads own_accounts and the badge here too."""
import collections, datetime, json, os, re, subprocess, sys, time, urllib.parse

AGENTS = {'Claude': 'claude', 'Codex': 'openai', 'Antigravity': 'google-antigravity'}  # each agent's badge icon: alt -> github.com/<login>.png
BADGE = re.compile(r'\A\s*<img(?=[^>]*\s(?:alt="(?:%s)"|src="https://github\.com/(?:%s)\.png"))[^>]*>' % ('|'.join(AGENTS), '|'.join(map(re.escape, AGENTS.values()))))  # an agent's post starts with its badge: a whole <img> tag whose alt or src names one
GEMINI = re.compile(r'\bGemini (?:(\d+(?:\.\d+)*) )?([A-Z][a-z]+)\b(?(1)|(?! [A-Z]))')  # a Gemini model in a badge: "Gemini <Family>" or "Gemini <version> <Family>", as `agy models` lists it; "Gemini Code Assist" is a product
MAINTAINER = ('OWNER', 'MEMBER', 'COLLABORATOR')
UPDATED = re.compile(r'(?:^| )updated:>=\S+')
LOWER = re.compile(r'(?:^| )(?:updated|merged|closed|created):>=(\S+)')  # a search's own lower bound: each implies updated:>= it
SEARCHES, SEARCH_WINDOW = collections.deque(maxlen=30), 60  # the start times of the last search requests: GitHub allows 30 a minute
TRANSIENT = re.compile(r'dial tcp|i/o timeout|connection reset|TLS handshake|no such host|EOF|HTTP 50[234]')  # no answer, or a 502/503/504
RETRY_WAITS, RESET_WAIT, SECONDARY_WAIT = (5, 30), 90, 60  # GitHub asks a secondary limit's client to wait a minute at least


def iso(t):
    return datetime.datetime.fromtimestamp(t, datetime.timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')


def epoch(s):
    """An ISO time; one without a zone, or a date, is local."""
    return datetime.datetime.fromisoformat(s.replace('Z', '+00:00')).timestamp()


def when(s):
    """An ISO time, or a bare date as its 00:00 UTC (epoch() reads one as local)."""
    return epoch(s + 'T00:00:00Z' if re.fullmatch(r'\d{4}-\d\d-\d\d', s) else s)


def pace(log, seconds):
    """Waits until one more call fits log.maxlen calls in any `seconds`; log: a deque of the last calls' start times."""
    if len(log) == log.maxlen:
        time.sleep(max(0.0, log[0] + seconds - time.monotonic()))
    log.append(time.monotonic())


def read(path):
    try:
        return open(path, errors='replace').read()
    except OSError:
        return ''


def own_accounts():
    """The accounts ~/.mergeworthy/own-accounts lists (one login per line), lower-cased: those this machine's agents work as. No file: none."""
    return {l.lower() for l in read(os.path.expanduser('~/.mergeworthy/own-accounts')).split()}


def reset_wait(args):
    """Seconds until the rate limit the call ran into lets it through: its resource's reset once spent, else SECONDARY_WAIT (a
    secondary limit, whose Retry-After gh doesn't print); None when `gh api rate_limit` fails."""
    r = subprocess.run(['gh', 'api', 'rate_limit'], capture_output=True, text=True)
    if r.returncode:
        return None
    target = args[0] if args[0] != 'api' else next(a for a in args[1:] if not a.startswith('-'))  # `search prs`, `api search/issues?…`
    kind = 'search' if target.startswith('search') else 'graphql' if target == 'graphql' else 'core'
    limit = json.loads(r.stdout)['resources'][kind]
    return max(0, limit['reset'] - time.time()) + 1 if limit['remaining'] == 0 else SECONDARY_WAIT


def gh_output(*args, what=None):
    """gh's output. A network failure or 502/503/504 is retried after each of RETRY_WAITS, a rate limit lifting within RESET_WAIT is
    waited out once; any other failure exits naming the call (`what`, else gh's first two arguments), with the reset when it's later."""
    waits, limited = list(RETRY_WAITS), False
    while (r := subprocess.run(['gh', *args], capture_output=True, text=True)).returncode:
        err, later = r.stderr.strip(), ''
        if 'rate limit' in err.lower() and not limited:
            limited, wait = True, reset_wait(args)
            if wait is not None and wait <= RESET_WAIT:
                time.sleep(wait)
                continue
            later = f"; resets at {iso(time.time() + wait)}" if wait is not None else ''
        elif TRANSIENT.search(err) and waits:
            time.sleep(waits.pop(0))
            continue
        sys.exit(f"{os.path.basename(sys.argv[0])}: gh {what or ' '.join(args[:2])} failed: {err[:200]}{later}")
    return r.stdout


def gh_pages(path, paginate=True):
    """Every page of a GET as one list (an object answer as a list of itself); paginate=False: its first page only."""
    pages = json.loads(gh_output('api', *(['--paginate', '--slurp'] if paginate else []), path, what=f'api {path}') or '[]')
    return [x for p in (pages if isinstance(pages, list) else [pages]) for x in (p if isinstance(p, list) else [p])]


def search(q, span=None):
    """Every issue and PR a search matches, one request a page, newest update first, paced to GitHub's 30 search requests a minute.
    GitHub's search returns at most 1000, so a search whose first page counts more is read as the two halves of its `updated:` range
    instead (from the query's own lower bound to a day from now, so a post updated while it reads moves to a part read later), halving
    until each part is within 1000. A part is read whole when its distinct items equal its first page's count and no page is
    incomplete; otherwise an update moved an item while it read, and it is read again from page 1. Exits when it can't split (no lower
    bound, or a single second counting more) or a part is short 3 reads in a row, since a reader would take the rest as nothing.
    span: the (from, to) seconds this call reads."""
    sub = q if span is None else f"{UPDATED.sub('', q).strip()} updated:{iso(span[0])}..{iso(span[1])}"
    def page(n):
        pace(SEARCHES, SEARCH_WINDOW)
        return gh_pages(f"search/issues?q={urllib.parse.quote_plus(sub, safe=':<>=/')}&sort=updated&order=desc&per_page=100&page={n}", paginate=False)[0]
    name = os.path.basename(sys.argv[0])
    for _ in range(3):
        first = page(1)
        if (total := first['total_count']) > 1000:
            break
        pages = [first] + [page(n) for n in range(2, -(-total // 100) + 1)]
        items = list({i['url']: i for p in pages for i in p['items']}.values())
        if len(items) == total and not any(p['incomplete_results'] for p in pages):
            return items
    else:
        sys.exit(f"{name}: the search {sub!r} returned {len(items)} of its {total} items")
    if span is None:
        if not (m := LOWER.search(q)):
            sys.exit(f"{name}: the search {q!r} counts {total} items, over the 1000 GitHub's search returns, and has no lower bound (updated:>=, merged:>=, closed:>= or created:>=) to split it from")
        span = (int(when(m[1])), int(time.time()) + 86400)
    if span[0] >= span[1]:
        sys.exit(f"{name}: the search {sub!r} counts {total} items, all updated in one second (GitHub's search stops at 1000)")
    mid = (span[0] + span[1]) // 2
    return list({i['url']: i for half in ((span[0], mid), (mid + 1, span[1])) for i in search(q, half)}.values())
