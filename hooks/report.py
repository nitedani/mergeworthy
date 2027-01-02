#!/usr/bin/env python3
"""What a final message says, for stop-lint's message checks: an offer or hand-back, its GENUINE-FORK lines, its Running list,
the PRs its opening calls done, and the PR states its sentences claim. Text in, findings out: nothing here reads GitHub or T3."""
import re
from post_words import uncoded


QUOTED = r'"[^"\n]*"|[“„][^”\n]*”'


def authored(message):
    """The message without code, quotes and quoted lines: the agent's own words."""
    # quoted words are someone else's (a user's "should I ...?", a banned phrase being discussed): not an offer
    return re.sub(rf'`[^`\n]*`|{QUOTED}|^>[^\n]*$', ' ', uncoded(message, lambda block: ' '), flags=re.M)


# An offer, or a hand-back of work the agent can do or wait for itself ("tell me when to re-check CI", "nothing will notify me", "waiting on your OK before pushing")
OFFER = (r"(when you say (go|so)|say the word|(do|would) you (want|like) me to|want me to|shall I\b|should I\b|if you want|\bif wanted|if you'd (rather|like)|your call|"
         r"is yours to|up to you|or would you rather|which do you (want|prefer)|let me know (if|when|whether)|"
         r"(?:^[\s>*\-•]*|[.!?:;,]\s*|\b(?:or|and|just|please)\s+)(?:tell me (when|to|if|whether)|ask me (to|when|if)|ping me)|nothing (will|would|is going to) (notify|wake|tell) me|(won't|will not|doesn't|does not|can't) (notify|wake) me|send(?: me)? a new message|cannot start in this thread|needs a new message to start|"
         r"(?<!without )(?<!not )(?<!n't )(?<!no longer )wait(?:ing)? (?:on|for) your (?:OK|okay|go-ahead|go|approval|confirmation|review)|\b(?:ready|up|left|open) for your review|(?<!no longer )pending your (?:review|OK|okay|go-ahead|approval|confirmation)|"
         r"\b(?:need|want|like|awaiting|give me) your (?:OK|okay|go-ahead|approval|confirmation)\b[^.!?\n]{0,80}\bbefore (?:pushing|I push|merging))\b")
# A checkable fact left unchecked ("I don't know whether", "I haven't read its source"); its paragraph showing the attempt that
# failed lets it stand: an error a tool printed (404, E404, "error:", timed out, in quotes or code too), or what the agent ran
# and how it failed ("I fetched the tarball; the registry refused it")
UNCHECKED = (r"\bI(?:\s+(?:do|did|have|could)\s*n[o']t|\s+don['’]t|['’]ve\s+not|\s+haven['’]t|\s+didn['’]t|\s+couldn['’]t|\s+could\s+not)\s+(?:yet\s+)?"
             r"(?:checked?|read|looked|inspect\w*|verif\w+|confirm\w*)\b|\bI\s+(?:do\s+not|don['’]t)\s+know\b|\bI(?:['’]m|\s+am)\s+(?:not\s+sure|unsure)\b"
             r"|\bI\s+can(?:not|['’]t)\s+tell\b(?!\s+you)|\b(?:it['’]s|it\s+is|still)\s+(?:unclear|unknown)\s+(?:whether|if)\b"
             r"|\bnem\s+(?:tudom|néztem|ellenőriztem|olvastam)\b")
PRINTED = r"\b(?:E[45]0\d|HTTP\s*[45]0\d|[45]0\d(?:\s+(?:Not\s+Found|Forbidden|Unauthorized))?(?=\W*$|[\s.,;:)])|returned\s+(?:an?\s+)?error|timed\s+out)\b|\berror:"
RAN = r"\b(?:I|we)\s+(?:tried|ran|fetched|downloaded|searched|cloned|installed|requested|called|opened|queried)\b"
FAILED = r"\b(?:fail(?:s|ed)?|refused|denied|unreachable|no\s+access|not\s+(?:public|published)|not\s+found|empty)\b"
def tried(para):
    return re.search(PRINTED, para, re.I) or re.search(RAN, para, re.I) and re.search(FAILED, para, re.I)
PREFERENCE = r"\b(?:whether|if|which|what|how)\s+(?:\w+\s+)?you(?:['’]d)?\s+(?:prefer|want|like|would\s+like|choose|pick)\b"  # theirs to say
def unchecked(message):
    message = uncoded(message, lambda block: block.replace('\n', ' '))  # a code block stays in its paragraph
    for para in re.split(r'\n\s*\n', message):
        if tried(para): continue  # the attempt may sit in quotes or code, which authored() drops
        for sentence in re.split(r'(?<=[.!?])\s+|\n+', authored(para)):
            m = re.search(UNCHECKED, sentence, re.I)
            if m and not re.search(PREFERENCE, sentence, re.I): return m


def offer(message): return re.search(OFFER, re.sub(r'[*_]+', '', authored(message)), re.I | re.M)  # **OK** is still OK
FORK_LINE = re.compile(r'^GENUINE-FORK:(.*)$', re.M)
def forks(text): return {re.sub(r'\W+', ' ', f).strip().lower() for f in FORK_LINE.findall(text)}
# The reasons a fork is the user's to decide (always-on: Do, don't offer); each GENUINE-FORK line opens with one and a colon
FORK_REASONS = ('irreversible', 'money', 'credentials', 'global setting', 'maintainer', 'unranked', 'protocol')
def fork_lines(text): return FORK_LINE.findall(uncoded(text, lambda block: ' '))  # a quoted one in code asks nothing
def unreasoned_forks(text): return [f.strip() for f in fork_lines(text) if not re.match(rf"\s*(?:{'|'.join(FORK_REASONS)}):", f, re.I)]
_DASHES = str.maketrans({'\u2010': '-', '\u2011': '-', '\u2012': '-', '\u2013': '-', '\u2014': '-', '\u2015': '-', '\u2212': '-'})
def _norm(text):
    text = text.translate(_DASHES)
    return re.sub(r'[*_`]+', '', text)

_WITHIN_SPREAD = re.compile(r"\bwithin\s+(?:run-to-run\s+)?(?:spread|noise)\b", re.I)
_NON_SRC_EXT = {'md', 'markdown', 'txt', 'log', 'json', 'yaml', 'yml', 'toml', 'csv', 'svg', 'png', 'jpg', 'jpeg', 'webp',
                'html', 'com', 'org', 'net', 'io', 'dev', 'app', 'gov', 'edu'}
# a file:line by its extension, or an extensionless file in a directory (`bin/launcher:42`)
_PATH_LINE = re.compile(r"(?<![A-Za-z0-9_])(?:(?:[\w.~/-]+/)?[\w.-]+\.([A-Za-z][A-Za-z0-9]{0,5})|(?:[\w.~-]+/)+[\w-]+)(?::\d+|#L\d+)\b")
_BLOB_LINK = re.compile(r"https?://[^\s)]+/(?:blob|tree)/[^/\s)]+/([^\s)#]+)#L(\d+)\b")


def _has_src_line(text):
    # Extract GitHub/GitLab blob permalinks (`.../blob/<ref>/<path>#L<num>`) before discarding generic URLs
    for m in _BLOB_LINK.finditer(text):
        path = m.group(1)
        name = path.rsplit('/', 1)[-1]
        ext = name.rsplit('.', 1)[-1].lower() if '.' in name else ''
        if ext and ext not in _NON_SRC_EXT or not ext and '/' in path:  # an extensionless file counts in a directory, as a local path does
            return True
    scrub = re.sub(r'https?://\S+', ' ', text)
    return any((m.group(1) or '').lower() not in _NON_SRC_EXT for m in _PATH_LINE.finditer(scrub))


# A fork line closes with `; regression: none`, or `; regression: <label>, forced by <path:line>` (always-on: Do, don't offer)
_FIELD = re.compile(r";\s*regression:\s*(?:(none)|(?:option\s+)?\(?([A-Za-z0-9])\)?,?\s+forced\s+by\s+(.+?))\s*\.?\s*$", re.I)
_PICK = re.compile(r"\s*I\s+recommend\s+(?:option\s+)?\(?([A-Za-z0-9])\)?\s*", re.I)  # the whole last clause: `I recommend B`
_LABEL = re.compile(r"(?<!\w)\(?([A-Z])\)\s|[()]")  # `A) ...` or `(A) ...`, or a parenthesis
def _labels(listed):
    """The option labels at parenthesis depth 0: `(protocol A)` closes a parenthesis, so its `A)` is none."""
    depth, labels = 0, []
    for m in _LABEL.finditer(listed):
        if m[0] == '(': depth += 1
        elif m[0] == ')' or depth and not m[0].startswith('('): depth = max(depth - 1, 0)
        elif not depth: labels.append(m)
    return labels
# A cost word: worse whatever the metric; the fork line reads only where it stands, the prose lane (_stands) whether its sentence takes it back
_METRIC = re.compile(r"\b(?:p\d{2}|latency|throughput|memory|perf(?:ormance)?|benchmark)\b", re.I)
_COST = re.compile(r"\bregress\w*\b(?!\s+(?:test\w*|checks?|coverage|field|suite|run|fixtures?|guards?)\b)|\bbreaks?(?=\s+[a-z])|\bbroken\b"
                   rf"|(?P<metric_loss>\b(?:slower|slowdown|worse|degrad\w+)\b|{_METRIC.pattern}[^,.;\n]{{0,35}}\btrade-?offs?\b)", re.I)
_UNDONE = r"(?:fix\w*|resolv\w*|revert\w*|restor\w+|avoid\w*|prevent\w*|eliminat\w+|remov\w+)\b"
_NOT_UNDONE = re.compile(rf"\b(?:not|never)\s+(?:yet\s+)?{_UNDONE}", re.I)  # "not yet fixed" says the cost stands
# In prose, "regression" right before a word that isn't a function word is a compound noun (a regression case, spec), not a cost;
# a verb outside the list ("the regression affects users") is the lane's accepted miss
_COMPOUND = re.compile(r"regressions?\s+(?!(?:of|in|on|at|against|from|for|vs|versus|since|when|where|that|which|is|was|are|were|has|had"
                       r"|and|or|but|with|to|here|there|now|again|after|before|this|it|we|remains|stays|persists|still|will|would|should|can|could"
                       r"|may|might|must|only|also|just|seems?|appears?)\b)[a-z]", re.I)
# A take-back word anywhere in the cost's sentence: a negation, a condition, a remedy, or replacing the cost itself
_TAKEN = re.compile(rf"\b(?:no|none|nothing|neither|nor|zero|not|never|without|gone|if|unless|whether|repair\w*)\b|n['’]t\b|\b{_UNDONE}"
                    r"|\breplac\w*\s+(?:\S+\s+){0,3}?(?:regress\w*|broken|slow\w*)\b", re.I)
# another place opening the sentence takes back the costs in its first clause
_ELSEWHERE = re.compile(r"^\W*(?:(?:on|in)\s+)?(?:(?:the\s+)?(?:base|(?:origin/)?main\s+branch)|(?:origin/)?main|upstream|issue\s+#\d+|before\s+this\s+(?:PR|change))\b"
                        r"(?:,\s*(?:as\s+of|since|at|after|before|from|in|on)\b[^,:;]*(?=,))?,?[^,:;]*", re.I)  # an aside: `Main, as of 7f3, is broken`
def _stands(sentence):
    """Whether a sentence states a cost: a cost word and no take-back word ("not yet fixed" keeps it), unless every cost word is a
    metric loss and it says `within spread`."""
    s = _NOT_UNDONE.sub(' ', sentence)
    place = _ELSEWHERE.match(s)
    costs = [m for m in _COST.finditer(s) if not (place and m.start() < place.end() or _COMPOUND.match(s, m.start()))]
    return bool(costs) and not _TAKEN.search(s) and not (all(m['metric_loss'] for m in costs) and _WITHIN_SPREAD.search(s))


def fork_regression(fork):
    """(why, the cost word it names) when a fork line's regression field fails, or None: 'undeclared' (no field),
    'missing_evidence' (forced by no source path:line), 'unlisted' (a declared label no option has), 'unresolved' (no bare
    `I recommend <label>;` naming a listed option), 'recommends_regression' (it picks the declared label) or 'stray_cost' (a cost
    word outside the declared option; a `none` line declares none)."""
    f = re.sub(QUOTED, ' ', _norm(fork))
    field = _FIELD.search(f)
    if not field: return 'undeclared', None
    rest = f[:field.start()]
    if field[1]: return ('stray_cost', word[0]) if (word := _COST.search(rest)) else None
    if not _has_src_line(field[3]): return 'missing_evidence', None
    listed, _, clause = rest.rpartition(';')  # the options, then the one recommendation clause before the field
    options = _labels(listed)
    declared = next((option for option in options if option[1].lower() == field[2].lower()), None)
    if not declared: return 'unlisted', None
    pick = _PICK.fullmatch(clause)
    if not pick or pick[1].lower() not in {option[1].lower() for option in options}: return 'unresolved', None
    if pick[1].lower() == field[2].lower() and not re.match(r'\s*protocol:', listed, re.I): return 'recommends_regression', None
    end = min([option.start() for option in options if option.start() > declared.start()] + [len(listed)])
    if word := _COST.search(listed[:declared.start()] + ' ' + listed[end:]): return 'stray_cost', word[0]
def regression_forks(text): return [(f.strip(), *bad) for f in fork_lines(text) if (bad := fork_regression(f))]


_STANCE = re.compile(r"\b(?:I\s+(?:would\s+)?recommend|I\s+would|I'd|we\s+should|let's)\s+(?:\w+\s+){0,2}?(?:accept\w*|keep\w*|ship\w*|merg\w+|retain\w*|preserv\w*"
                     r"|leav\w+|liv\w+\s+with|tolerat\w+|allow\w*|mov\w+\s+forward|proceed\w*|mark\w*)\b"
                     r"|\b(?:acceptable|fair|reasonable|worth(?:while)?)\b[^.\n]{0,30}\b(?:trade-?off|cost|price)\b|\btrade-?off\b[^.\n]{0,20}\bworth\b", re.I)
_REMEDY = re.compile(r"\b(?:the|this|a)\s+fix\b|\b(?:in|as|to|it)\s+(?:a\s+)?draft\b|\btrac(?:e|es|ed|ing)\b|\bbisect\w*\b|\brestor\w+\s+main\b|\brevert\w*\b|\b(?:prevent|avoid)\w*\s+(?:it|this|that|them|the\s+(?:\w+\s+){0,2}?(?:regression|slowdown|breakage))\b", re.I)
def regression_prose(text):
    """Recommendations or offers outside fork lines, quotes and code whose own sentence, or the one right before it, states a cost;
    each quoted with the sentence that states it first."""
    if not _COST.search(text): return []
    bad, before = [], ''
    prose = FORK_LINE.sub(' ', text)
    prose = re.sub(r'`((?:origin/)?(?:main|base|upstream))`', r'\1', prose)  # a backticked place is still a place
    for sentence in filter(str.strip, re.split(SENTENCE, _norm(authored(prose)))):
        stance = _STANCE.search(sentence)
        pitch = stance and not _REMEDY.search(sentence, stance.start()) or re.search(OFFER, sentence, re.I)
        if pitch and (_stands(sentence) or _stands(before)):
            bad.append(sentence.strip() if _stands(sentence) else f'{before.strip()} {sentence.strip()}')
        before = sentence
    return bad


def running_list(message):
    """What a `Running:` label or heading lists, lowercased; None when the message has none."""
    running = re.search(r'^(?:#+ *Running\b|[-*\s]*\*{0,2}Running\*{0,2}:)(.*(?:\n[ \t]*[-*\d].*)*)', message, re.M)
    return running and running.group(1).lower()


# The words that take back a claim, by where they stand (English, Hungarian); a word added here holds for the done opening and the
# PR states alike. Anything later leaves the claim standing: "ready with no issues", "done after I fixed the tests", "done as
# expected", "done, if you have questions", "Kész van?".
def words(en, hu): return re.compile(rf"\b(?:{en}|{hu})\b", re.I)
TAKE_BACK = {
    # before it in its clause: a negation or an expectation ("none is ready", "I expect it is done")
    'lead': words(r"not|no|none|nothing|neither|nor|never|nobody|\w+n['’]t|expect\w*|wait\w*", r"vár\w*"),
    # in its clause: a plan, or a Hungarian negation ("it will be ready", "kész lesz", "kész még nem vagyok")
    'clause': words(r"will|would|\w+['’]ll|going to|tomorrow|later|soon|next(?! steps?\b| to\b)",
                r"lesz\w*|lenne\w*|majd|holnap\w*|később|hamarosan|nem|nincs\w*|sincs\w*|sem|semmi\w*|senki|soha"),
    # before it in its part: a time word ("once it is ready")
    'before': words(r"once|when|until|after|before", r"amint|amikor|mihelyt|amíg|\w+-ig"),
    # in its part: a condition ("ready if CI passes")
    'part': words(r"if|unless|whether", r"ha"),
}
PART = re.compile(r"[,;:](?=\s|$)")  # not the colon of https:
CLAUSE = re.compile(r"(?=\b(?:and|but|so|és|de|ezért|viszont)\b)", re.I)


def asserted(sentence, i):
    """Whether the words at sentence[i] state something as true now: no TAKE_BACK word where it stands. A part ends at a comma,
    semicolon or colon; a clause also before a conjunction. A URL's words are no one's: each is blanked first, keeping its length."""
    sentence = re.sub(r'https?://\S*[^\s,;:.!?)\]]', lambda m: '_' * len(m[0]), sentence)  # not the punctuation after it
    before, part = PART.split(sentence[:i])[-1], PART.split(sentence[i:], 1)[0]
    lead = CLAUSE.split(before)[-1]
    where = {'lead': lead, 'clause': lead + CLAUSE.split(part)[0], 'before': before, 'part': before + part}
    return not any(rx.search(where[k]) for k, rx in TAKE_BACK.items())


DONE = (r"\b(?:(?:is|are|all|work's|it's) (?:done|finished|complete)\b(?!\s+(?:locally|on this machine)\b)|ready (?:for review|to merge)|"
        r"kész\b|elkészült|befejeztem)")
LINK = r'https://(github\.com|gitlab\.[\w.]+)/([\w.-]+/[\w./-]+?)(?:/-)?/(?:pull|merge_requests)/(\d+)'
SENTENCE = r'(?<=[.!?])\s+|\n+'


# What stands before a done phrase about the work or a PR: nothing ("All done"), a subject opening with "everything", or one whose
# noun is one of these words or a PR's number
WORK = (r"(?:work|tasks?|everything|it|this|that|these|those|they|them|I|we|you|both|all(?:\s+(?:two|three|four|five|\d+))?|"
        r"(?:PR|MR|pull request|merge request)s?(?:-\w+)?|[\w./-]*[#!]\d+(?:-\w+)?|minden\w*|mindkettő|ez\w*|munk\w*)")
ADVERBS = r"(?:[\W_]*\b(?:is|are|am|s|re|m|now|already|finally|már|most|végre|teljesen)\b)*"
OPEN = r"[\W_]*(?:(?:and|but|so|és|de|ezért|viszont)\b[\W_]*)?"
WORK_LEAD = re.compile(rf"{OPEN}(?:{ADVERBS}[\W_]*|(?:everything(?!\s+except\b)|minden\w*)\b.*)|(?:.*[^\w#!])?{WORK}{ADVERBS}[\W_]*", re.I)
# What follows the noun isn't the subject ("the records for #641", "the work you asked for"), except the PR it ends with in
# parentheses ("the rework of the panel (#8)")
AFTER_NOUN = re.compile(r"(?<=\S)(?<!\ball)(?<!\bboth)\s+(?:(?:for|of|on|in|to|from|with|about|at|by)\s|(?:(?:that|which)\s+)?(?:I|you|we)\s+(?!are\b|am\b)\w)"
                        r".*?(?=\([^()]*[#!]\d+\D*$|$)", re.I)
ASIDE = re.compile(r"\([^()#!]*\)")  # "#8 (version update)"


def about_work(sentence, done):
    """Whether the DONE match is about the work or a PR, not a step of it ("the Redis review is complete")."""
    if re.match(r"ready|it's|work's", done[0], re.I): return True  # what is ready to merge is a PR
    lead = CLAUSE.split(PART.split(ASIDE.sub('', sentence[:done.start()]))[-1])[-1]
    return bool(WORK_LEAD.fullmatch(AFTER_NOUN.sub('', re.split(r"\s[—–-]\s", lead)[-1])))


def done_links(message):
    """(host, path, number) of each PR or MR the opening sentence calls done, at most 10: those it links ("#1 is ready for
    review", while #26 is a draft), else every one the message links; [] when it calls neither the work nor a PR done."""
    first = re.split(SENTENCE, authored(message).strip())[0]
    named = re.sub(rf'(?:\[[^\]\n]*\]\()?{LINK}(?![\w/#?])\)?', r'#\3', first)  # a PR's link reads as #N
    if not any(asserted(named, m.start()) and about_work(named, m) for m in re.finditer(DONE, named, re.I)): return []
    return list(dict.fromkeys(re.findall(LINK, first) or re.findall(LINK, message)))[:10]


# `#N`, `owner/repo#N`, its URL, `PR #N`, `CI on #N` as a sentence's subject; "My reply to #12 is a draft" has another subject
REF = r"(?:https://github\.com/(?P<r1>[\w.-]+/[\w.-]+)/pull/(?P<n1>\d+)|(?<![\w/])(?P<r2>[\w.-]+/[\w.-]+)?#(?P<n2>\d+)\b)"
SUBJECT = r"(?:^[\s>*\-•\d.)]*|(?<=[,;:(])\s*|\b(?:and|but|so|now)\s+)(?:(?:the\s+)?PR\s*)?\(?" + REF + \
          r"\)?(?:\s*\([^()\n]{0,80}\))?(?:'s\s+(?:CI|checks?|jobs?)|:\s*(?:CI|checks?|jobs?))?\s+"
STATE = {'a draft': r"(?:is|remains|stays)\s+(?:still\s+|now\s+)?(?:a\s+|in\s+)?draft\b", 'ready for review': r"is\s+(?:now\s+)?(?:ready for review|out of draft|marked ready)\b",
         'merged': r"(?:is|was|got|has been)\s+(?:now\s+)?merged\b", 'green': r"(?:is|are)\s+(?:now\s+|all\s+)?(?:green|passing)\b", 'red': r"(?:is|are)\s+(?:still\s+|now\s+)?(?:red|failing)\b"}
ON = r"\s+(?:on|for|of)\s+(?:PR\s*)?" + REF
CLAIMS = [(c, re.compile(rx, re.I)) for c, rx in [(c, SUBJECT + x) for c, x in STATE.items()] + [
    (c, r"\b(?:CI|checks?)" + ON + r"\s+" + STATE[c]) for c in ('green', 'red')] + [
    (c, r"\b(?:CI|checks?|jobs?)\s+" + STATE[c] + ON) for c in ('green', 'red')] + [('green', r"\ball\s+\d+\s+(?:CI\s+)?(?:checks|jobs)\s+pass(?:ed)?" + ON)]]


def state_claims(message):
    """(state, (repo or None, number), sentence) for each PR state a sentence claims, in the message's order."""
    return [(c, (m['r1'] or m['r2'], m['n1'] or m['n2']), sentence) for sentence in re.split(SENTENCE, authored(message))
            for c, rx in CLAIMS for m in rx.finditer(sentence)
            if not re.search(r"\blocal(ly)?\b", sentence, re.I) and asserted(sentence, m.end() - 1)]


def linked_repos(message): return re.findall(r'github\.com/([\w.-]+/[\w.-]+)/pull/\d+', message)


def numbered_links(text):
    """(repo, number) of each PR or issue the text names by its URL or as owner/repo#N, in the text's order."""
    return [(r1 or r2, n) for r1, r2, n in re.findall(r'(?:https://github\.com/([\w.-]+/[\w.-]+)/(?:pull|issues)/|(?<![\w/])([\w.-]+/[\w.-]+)#)(\d+)\b', text)]
