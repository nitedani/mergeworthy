#!/usr/bin/env python3
"""What a final message says, for stop-lint's message checks: an offer or hand-back, its GENUINE-FORK lines, its Running list,
the PRs its opening calls done, and the PR states its sentences claim. Text in, findings out: nothing here reads GitHub or T3."""
import re
from post_words import uncoded


def authored(message):
    """The message without code, quotes and quoted lines: the agent's own words."""
    # quoted words are someone else's (a user's "should I ...?", a banned phrase being discussed): not an offer
    return re.sub(r'`[^`\n]*`|"[^"\n]*"|[“„][^”\n]*”|^>[^\n]*$', ' ', uncoded(message, lambda block: ' '), flags=re.M)


# An offer, or a hand-back of work the agent can do or wait for itself ("tell me when to re-check CI", "nothing will notify me")
OFFER = (r"(when you say (go|so)|say the word|(do|would) you (want|like) me to|want me to|shall I\b|should I\b|if you want|if you'd (rather|like)|your call|"
         r"is yours to|up to you|or would you rather|which do you (want|prefer)|let me know (if|when|whether)|"
         r"(?:^[\s>*\-•]*|[.!?:;,]\s*|\b(?:or|and|just|please)\s+)(?:tell me (when|to|if|whether)|ask me (to|when|if)|ping me)|nothing (will|would|is going to) (notify|wake|tell) me|(won't|will not|doesn't|does not|can't) (notify|wake) me)\b")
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


def offer(message): return re.search(OFFER, authored(message), re.I | re.M)
def forks(text): return {re.sub(r'\W+', ' ', f).strip().lower() for f in re.findall(r'^GENUINE-FORK:(.*)$', text, re.M)}
# The reasons a fork is the user's to decide (always-on: Do, don't offer); each GENUINE-FORK line opens with one and a colon
FORK_REASONS = ('irreversible', 'money', 'credentials', 'global setting', 'maintainer', 'unranked')
def fork_lines(text): return re.findall(r'^GENUINE-FORK:(.*)$', uncoded(text, lambda block: ' '), re.M)  # a quoted one in code asks nothing
def unreasoned_forks(text): return [f.strip() for f in fork_lines(text) if not re.match(rf"\s*(?:{'|'.join(FORK_REASONS)}):", f, re.I)]
# A GENUINE-FORK (or authored prose in mergeworthy work) pitching a regression or perf "trade-off" is a bug to trace in code
# and fix, redesign or revert (code §No regressions; always-on: Do, don't offer).
_DASHES = str.maketrans({'\u2010': '-', '\u2011': '-', '\u2012': '-', '\u2013': '-', '\u2014': '-', '\u2015': '-', '\u2212': '-'})
def _norm(text):
    text = text.translate(_DASHES)
    return re.sub(r'[*_`]+', '', text)

def _unquote(text):
    return re.sub(r'"[^"\n]*"|[“„][^”\n]*”', ' ', text)

_HI_WORSE = r"(?:p\d{2}|latency|memory|rss|allocations?|allocation\s+counts?|reconnects?|request\s+counts?|gaps?|pauses?|delays?|overhead)"
_LO_WORSE = r"(?:throughput|mib/s|mb/s|calls/s|msg/s|rps|qps|ops/s)"
_WORSEN_PRE_HI = re.compile(rf"\b(?:worse|slower|higher|more|increased|elevated|degraded|regressed)\s+(?:[a-z0-9_-]+\s+){{0,2}}{_HI_WORSE}\b", re.I)
_WORSEN_POST_HI = re.compile(rf"\b{_HI_WORSE}\s+(?:is\s+)?(?:up\s+\d|\+\d+(?:\.\d+)?%|rose\b|jumped\b|grew\b|increased\b|worse\b|slower\b|higher\b|regressed\b|degraded\b)", re.I)
_WORSEN_PRE_LO = re.compile(rf"\b(?:worse|slower|lower|fewer|reduced|decreased|degraded|regressed)\s+(?:[a-z0-9_-]+\s+){{0,2}}{_LO_WORSE}\b", re.I)
_WORSEN_POST_LO = re.compile(rf"\b{_LO_WORSE}\s+(?:is\s+)?(?:down\s+\d|-\d+(?:\.\d+)?%|fell\b|dropped\b|decreased\b|worse\b|slower\b|lower\b|regressed\b|degraded\b)", re.I)
_BREAKS = re.compile(r"\bbreaks?\s+[a-z][a-z0-9_/-]{2,}\b", re.I)
_PERF_TRADEOFF = re.compile(rf"\b(?:{_HI_WORSE}|{_LO_WORSE}|perf(?:ormance)?|mid-upgrade)\b[^,.;\n]{{0,35}}\btrade-?offs?\b", re.I)
_REG_WORD = re.compile(r"\bregressions?\b", re.I)
_FIXED_WORD = re.compile(r"\b(?:fixed|fixing|resolved|eliminated|reverted|gone|zero|no|without)\b", re.I)
_MITIGATE = re.compile(r"\b(?:to\s+)?(?:prevent|avoid|fix|eliminat|remov|resolv|remediat|mitigat)\w*\s+(?:the\s+|this\s+|that\s+)?[^,.;\n]{0,40}", re.I)
_WITHIN_SPREAD = re.compile(r"\bwithin\s+(?:run-to-run\s+)?(?:spread|noise)\b", re.I)
_UNIT = r"(ns|us|µs|μs|ms|s|b/s|kb/s|kib/s|mb/s|mib/s|gb/s|gib/s|b|kb|kib|mb|mib|gb|gib|calls/s|msg/s|rps|qps|ops/s|%|x)?"
_UNIT_SCALE = {
    'ns': ('t', 1e-9), 'us': ('t', 1e-6), 'µs': ('t', 1e-6), 'μs': ('t', 1e-6), 'ms': ('t', 1e-3), 's': ('t', 1.0),
    'b': ('sz', 1.0), 'kb': ('sz', 1024.0), 'kib': ('sz', 1024.0), 'mb': ('sz', 1024.0**2), 'mib': ('sz', 1024.0**2),
    'gb': ('sz', 1024.0**3), 'gib': ('sz', 1024.0**3),
    'b/s': ('r', 1.0), 'kb/s': ('r', 1024.0), 'kib/s': ('r', 1024.0), 'mb/s': ('r', 1024.0**2), 'mib/s': ('r', 1024.0**2),
    'gb/s': ('r', 1024.0**3), 'gib/s': ('r', 1024.0**3),
}
_NUM_ARROW_HI = re.compile(rf"\b{_HI_WORSE}\b[^.\n]{{0,35}}?(?:from\s+)?(\d+(?:\.\d+)?)\s*{_UNIT}\s*(?:->|→|\bto\b)\s*(\d+(?:\.\d+)?)\s*{_UNIT}", re.I)
_NUM_VS_HI = re.compile(rf"(\d+(?:\.\d+)?)\s*{_UNIT}\s+{_HI_WORSE}\s+(?:vs\.?|versus|against|over)\s+(\d+(?:\.\d+)?)\s*{_UNIT}", re.I)
_NUM_MVS_HI = re.compile(rf"\b{_HI_WORSE}\s+(?:at|is|=|of)?\s*(\d+(?:\.\d+)?)\s*{_UNIT}\s+(?:vs\.?|versus|against|over)\s+(\d+(?:\.\d+)?)\s*{_UNIT}", re.I)
_NUM_ARROW_LO = re.compile(rf"\b{_LO_WORSE}\b[^.\n]{{0,35}}?(?:from\s+)?(\d+(?:\.\d+)?)\s*{_UNIT}\s*(?:->|→|\bto\b)\s*(\d+(?:\.\d+)?)\s*{_UNIT}", re.I)
_NUM_VS_LO = re.compile(rf"(\d+(?:\.\d+)?)\s*{_UNIT}\s+{_LO_WORSE}\s+(?:vs\.?|versus|against|over)\s+(\d+(?:\.\d+)?)\s*{_UNIT}", re.I)
_NUM_MVS_LO = re.compile(rf"\b{_LO_WORSE}\s+(?:at|is|=|of)?\s*(\d+(?:\.\d+)?)\s*{_UNIT}\s+(?:vs\.?|versus|against|over)\s+(\d+(?:\.\d+)?)\s*{_UNIT}", re.I)
_REG_ACCEPT = re.compile(
    r"\b(?:accept\w*|keep\w*|ship\w*|retain\w*|preserv\w*|tolerate\w*|allow\w*|live\s+with|leave|leaving|moving\s+forward|proceed\w*|mark\w*\s+[^;\n]{0,40}\bready)\b",
    re.I,
)
_AVOID_VERBS = re.compile(r"\b(?:fix\w*|revert\w*|avoid\w*|cap\w*|throttl\w*|redesign\w*|requir\w*|drop\w*|remov\w*|disabl\w*|prevent\w*)\b", re.I)
_PROSE_REC_ACCEPT = re.compile(
    r"\bI\s+recommend\s+(?:accepting|keeping|shipping|retaining|preserving|leaving|living\s+with|tolerating|allowing|moving\s+forward|proceeding|marking\b[^.\n]{0,40}\bready)\b",
    re.I,
)
_REMEDIAL_REC = re.compile(r"\b(?:the\s+fix|this\s+fix|a\s+fix|restor\w*\s+main|revert\w*|avoid\w*|prevent\w*|remediat\w*)\b", re.I)
_ANAPHORA = re.compile(r"\b(?:it|this|that|the\s+current\s+head|the\s+head|this\s+branch|the\s+regression)\b", re.I)
_NON_SRC_EXT = {'md', 'markdown', 'txt', 'log', 'json', 'yaml', 'yml', 'toml', 'csv', 'svg', 'png', 'jpg', 'jpeg', 'webp',
                'html', 'css', 'com', 'org', 'net', 'io', 'dev', 'app', 'gov', 'edu'}
_PATH_LINE = re.compile(r"(?<![A-Za-z0-9_])(?:[\w.~/-]+/)?[\w.-]+\.([A-Za-z][A-Za-z0-9]{0,5})(?::\d+|#L\d+)\b")
_BLOB_LINK = re.compile(r"https?://[^\s)]+/(?:blob|tree)/[^/\s)]+/([^\s)#]+)#L(\d+)\b")
_EXT_SUBJ = re.compile(
    r"\b(?:external|protocol|HTTP/\d(?:\.\d)?|RFC\s*\d+(?:\s*§[\d.]+)?|spec(?:ification)?|hardware|kernel|OS|browser|runtime|wire|platform|vendor|upstream)\b",
    re.I,
)
_EXT_LIMIT = re.compile(
    r"\b(?:impossib\w*|limit\w*|constraint|floor|bound|mandat\w*|requir\w*|preclud\w*|forbid\w*|prevent\w*|cannot|can't)\b",
    re.I,
)
_STOPS = {'the', 'a', 'an', 'to', 'of', 'in', 'on', 'for', 'with', 'and', 'or', 'is', 'it', 'its', 'by', 'as', 'at', 'from', 'this', 'that', 'option', 'mode', 'path', 'i', 'recommend'}
_GENERIC_EVIDENCE_WORDS = _STOPS | {
    'regression', 'regress', 'latency', 'p50', 'p90', 'p95', 'p99', 'throughput', 'memory', 'rss', 'trade', 'off', 'tradeoff',
    'keep', 'ship', 'accept', 'allow', 'retain', 'preserv', 'requir', 'current', 'main', 'head', 'change', 'version',
    'before', 'after', 'header', 'arrive', 'extra', 'new', 'one', 'two', 'show', 'trac', 'mandat', 'preclud', 'limit', 'protocol', 'rtt',
}


def _to_base(val, unit, fallback_unit):
    u = (unit or fallback_unit or '').lower()
    if u in _UNIT_SCALE:
        dim, scale = _UNIT_SCALE[u]
        return dim, float(val) * scale
    return u, float(val)


def _worse_pair(v1, u1, v2, u2, higher_worse):
    d1, x1 = _to_base(v1, u1, u2)
    d2, x2 = _to_base(v2, u2, u1)
    if d1 != d2: return False
    return (x1 > x2) if higher_worse else (x1 < x2)


def _has_numeric_worsening(text):
    if _WITHIN_SPREAD.search(text): return False
    for m in _NUM_ARROW_HI.finditer(text):
        if asserted(text, m.start()) and _worse_pair(m.group(3), m.group(4), m.group(1), m.group(2), True): return True
    for rx in (_NUM_VS_HI, _NUM_MVS_HI):
        for m in rx.finditer(text):
            if asserted(text, m.start()) and _worse_pair(m.group(1), m.group(2), m.group(3), m.group(4), True): return True
    for m in _NUM_ARROW_LO.finditer(text):
        if asserted(text, m.start()) and _worse_pair(m.group(3), m.group(4), m.group(1), m.group(2), False): return True
    for rx in (_NUM_VS_LO, _NUM_MVS_LO):
        for m in rx.finditer(text):
            if asserted(text, m.start()) and _worse_pair(m.group(1), m.group(2), m.group(3), m.group(4), False): return True
    return False


def _asserted_regression(text):
    """True when normalized authored text asserts a worsening metric, breakage, perf trade-off, or unfixed regression."""
    t = _MITIGATE.sub(' ', _norm(_unquote(text)))
    if _has_numeric_worsening(t): return True
    if _WITHIN_SPREAD.search(t):
        t = re.sub(r'[^.!?\n]*within\s+(?:run-to-run\s+)?(?:spread|noise)[^.!?\n]*', ' ', t, flags=re.I)
    for rx in (_WORSEN_PRE_HI, _WORSEN_POST_HI, _WORSEN_PRE_LO, _WORSEN_POST_LO, _BREAKS, _PERF_TRADEOFF):
        for m in rx.finditer(t):
            if asserted(t, m.start()): return True
    for m in _REG_WORD.finditer(t):
        clause = re.split(r'(?<=[.!?])\s+|\n+', t[:m.end()])[-1]
        if asserted(t, m.start()) and not _FIXED_WORD.search(clause):
            return True
    return False


def _stem(w):
    for suf in ('ing', 'ed', 'es', 's'):
        if len(w) > 4 and w.endswith(suf):
            s = w[:-len(suf)]
            return s[:-1] if len(s) > 3 and s[-1] == s[-2] else s
    return w


def _tokens(text):
    return {_stem(w) for w in re.findall(r'[a-z0-9]+(?:[/.][a-z0-9]+)*', _norm(text).lower()) if len(w) >= 2 and w not in _STOPS}


def _split_fork(fork_body):
    body = _norm(fork_body)
    body = re.sub(r'^\s*(?:[a-z][a-z -]{0,24}):\s*', '', body, count=1, flags=re.I)
    parts = re.split(r'(?:[.;]\s*|\s+)(?=I\s+recommend\b)', body, maxsplit=1, flags=re.I)
    opts_raw = parts[0].strip().rstrip('.;')
    rec = parts[1].strip() if len(parts) > 1 else ''
    if re.search(r'(?:^|\s)(?:\(?[A-Za-z0-9]\)|\boption\s+[A-Za-z0-9]\b|[1-9]\.)\s', opts_raw, re.I):
        opts = [o.strip(' ,;.') for o in re.split(r',?\s+\bor\b\s+(?=(?:\(?[A-Za-z0-9]\)|\boption\s+[A-Za-z0-9]\b|[1-9]\.)\s)|\s*;\s*', opts_raw, flags=re.I) if o.strip()]
    elif re.search(r',?\s+\bor\b\s+', opts_raw, re.I):
        opts = [o.strip(' ,;.') for o in re.split(r',?\s+\bor\b\s+', opts_raw, flags=re.I) if o.strip()]
    else:
        opts = [o.strip(' ,;.') for o in re.split(r'(?<!\d)(?<!ms)(?<!us)(?<!µs)(?<!ns)\s+\bvs\.?\b\s+(?!\d)', opts_raw, flags=re.I) if o.strip()]
    return opts, rec


def _opt_label(opt):
    m = re.match(r'^(?:\(?([A-Za-z0-9])\)|option\s+([A-Za-z0-9])\b|([1-9])\.)\s+', opt, re.I)
    return (m.group(1) or m.group(2) or m.group(3)).lower() if m else None


def _resolve_rec(opts, rec):
    """Return index of the recommended option, or None if unresolved or contradictory."""
    if not opts or not rec: return None
    pick = re.sub(r'^I\s+recommend\s+', '', rec, flags=re.I).strip().rstrip('.!')
    # Complete ordinal reference only (never bare "first" inside "HTTP/1.1 first")
    m_ord = re.fullmatch(r'(?:the\s+)?(first|1st|second|2nd|third|3rd|last)(?:\s+option)?', pick, re.I)
    if m_ord:
        idx = {'first': 0, '1st': 0, 'second': 1, '2nd': 1, 'third': 2, '3rd': 2, 'last': len(opts) - 1}[m_ord.group(1).lower()]
        return idx if idx < len(opts) else None
    # Leading label (A / B / option A) only when the rest is empty or agrees with that option (no conflicting choice)
    m_lbl = re.match(r'^(?:option\s+)?\(?([A-Za-z0-9])\)?(?:\b|$)(.*)$', pick, re.I)
    if m_lbl:
        lbl, rest = m_lbl.group(1).lower(), m_lbl.group(2).strip(' ,;:-.')
        lbl_idx = next((i for i, o in enumerate(opts) if _opt_label(o) == lbl), None)
        if lbl_idx is not None:
            if not rest: return lbl_idx
            if re.search(r'\bor\b', rest, re.I): return None
            rt = _tokens(rest)
            scores = [len(rt & _tokens(o)) for o in opts]
            if any(scores[j] > scores[lbl_idx] for j in range(len(opts)) if j != lbl_idx):
                return None
            return lbl_idx
    rt = _tokens(pick)
    if not rt: return None
    scores = [len(rt & _tokens(o)) for o in opts]
    best = max(scores)
    if best == 0 or scores.count(best) > 1: return None
    return scores.index(best)


def _authored_paragraphs(message):
    """Authored paragraphs: fenced code blocks and quoted lines dropped; inline code and markdown links preserved."""
    no_code = uncoded(message, lambda block: ' ')
    no_quotes = '\n'.join(l for l in no_code.splitlines() if not l.lstrip().startswith('>'))
    return [p.strip() for p in re.split(r'\n\s*\n', no_quotes) if p.strip()]


def _has_src_line(text):
    # Extract GitHub/GitLab blob permalinks (`.../blob/<ref>/<path>#L<num>`) before discarding generic URLs
    for m in _BLOB_LINK.finditer(text):
        path = m.group(1)
        ext = path.rsplit('.', 1)[-1].lower() if '.' in path else ''
        if ext and ext not in _NON_SRC_EXT:
            return True
    scrub = re.sub(r'https?://\S+', ' ', text)
    return any(m.group(1).lower() not in _NON_SRC_EXT for m in _PATH_LINE.finditer(scrub))


def _has_bound_evidence(para, opts, reg_idxs):
    """True if para holds an authored statement citing a non-doc source file:line, an asserted external constraint,
    and a distinguishing identifier or label of the regressing option."""
    sents = [s.strip() for s in re.split(r'(?<=[.!?])\s+(?=[A-Z0-9`\[(])|\n+', para) if s.strip() and not s.lstrip().startswith('GENUINE-FORK:')]
    reg_toks = set().union(*(_tokens(opts[i]) for i in reg_idxs)) if reg_idxs else set()
    clean_toks = set().union(*(_tokens(opts[i]) for i in range(len(opts)) if i not in reg_idxs))
    distinguishing = reg_toks - clean_toks - _GENERIC_EVIDENCE_WORDS
    reg_labels = {_opt_label(opts[i]) for i in reg_idxs if _opt_label(opts[i])}
    for sent in sents:
        unquoted = _unquote(sent)
        if not _has_src_line(unquoted): continue
        clean = _norm(re.sub(r'\[([^\]]+)\]\([^)]+\)', r'\1', unquoted))
        if not _EXT_SUBJ.search(clean): continue
        if not any(asserted(clean, m.start()) for m in _EXT_LIMIT.finditer(clean)): continue
        stoks = _tokens(clean)
        if distinguishing and (stoks & distinguishing):
            return True
        if reg_labels and any(re.search(rf'\boption\s+{re.escape(l)}\b', clean, re.I) for l in reg_labels):
            return True
    return False


# A fork line closes with `; regression: none`, or `; regression: <label>, forced by <path:line>` (always-on: Do, don't offer)
_FIELD = re.compile(r";\s*regression:\s*(?:(none)|(?:option\s+)?\(?([A-Za-z0-9])\)?,?\s+forced\s+by\s+(.+?))\s*\.?\s*$", re.I)
_PICK = re.compile(r"\bI\s+recommend\s+(?:option\s+)?\(?([A-Za-z0-9])\)?(?=\s*[;.,(])", re.I)
# A cost in the agent's own words: worse whatever the metric, and not taken back in its clause ("fixed the p50 regression")
_COST = re.compile(r"\bregress\w*\b(?!\s+(?:tests?|suite|fixtures?|guards?)\b)|\b(?:slower|slowdown|worse|degrad\w+)\b|\bbreaks?\s+[a-z]|\bbroken\b"
                   r"|\b(?:p\d{2}|latency|throughput|memory|perf(?:ormance)?|benchmark)\b[^,.;\n]{0,35}\btrade-?offs?\b", re.I)
_TAKEN_BACK = re.compile(r"\b(?:no|zero|not|never|without|fix\w*|resolv\w*|revert\w*|restor\w+|avoid\w*|prevent\w*|eliminat\w+|remov\w+)\b", re.I)
def cost(text):
    """The first cost the text names and doesn't take back, or None; none at all beside a `within spread`."""
    t = _norm(_unquote(text))
    if _WITHIN_SPREAD.search(t): return None
    return next((m for m in _COST.finditer(t) if not _TAKEN_BACK.search(re.split(r'[.!?;]\s+|\n', t[:m.start()])[-1])), None)


def fork_regression(fork):
    """Why a fork line's regression field fails, or None: 'undeclared', 'contradicts' (a `none` beside a cost the line names),
    'missing_evidence' (forced by no source path:line), 'unresolved' (a pick that is no label) or 'recommends_regression'."""
    f = _norm(fork)
    field = _FIELD.search(f)
    if not field: return 'undeclared'
    rest = f[:field.start()]
    if field[1]: return 'contradicts' if cost(rest) else None
    if not _has_src_line(field[3]): return 'missing_evidence'
    pick = _PICK.search(rest + ';')
    if not pick: return 'unresolved'
    if pick[1].lower() == field[2].lower() or cost(rest[pick.end():]): return 'recommends_regression'
def regression_forks(text): return [(f.strip(), why) for f in fork_lines(text) if (why := fork_regression(f))]


_STANCE = re.compile(r"\b(?:I\s+(?:would\s+)?recommend|I\s+would|I'd|we\s+should|let's)\s+(?:\w+\s+){0,2}?(?:accept\w*|keep\w*|ship\w*|merg\w+|retain\w*"
                     r"|leav\w+|liv\w+\s+with|tolerat\w+|allow\w*|mov\w+\s+forward|proceed\w*|mark\w*)\b"
                     r"|\b(?:acceptable|fair|reasonable|worth(?:while)?)\b[^.\n]{0,30}\b(?:trade-?off|cost|price)\b|\btrade-?off\b[^.\n]{0,20}\bworth\b", re.I)
_REMEDY = re.compile(r"\b(?:the|this|a)\s+fix\b|\brestor\w+\s+main\b|\brevert\w*\b", re.I)
def regression_prose(text):
    """Authored paragraphs outside fork lines that accept, or ask whether to ship, a cost named in them or the paragraph before."""
    bad, before = [], False
    for para in _authored_paragraphs(text):
        prose = '\n'.join(l for l in para.splitlines() if not l.startswith('GENUINE-FORK:'))
        t = _norm(_unquote(prose))
        named = bool(cost(prose))
        stance = _STANCE.search(t)
        if (named or before) and (stance and not _REMEDY.search(t[stance.start():]) or offer(prose)): bad.append(prose.strip())
        before = named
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


DONE = r"\b(?:(?:is|are|all|work's|it's) (?:done|finished|complete)\b|ready (?:for review|to merge)|kész\b|elkészült|befejeztem)"
LINK = r'https://(github\.com|gitlab\.[\w.]+)/([\w.-]+/[\w./-]+?)(?:/-)?/(?:pull|merge_requests)/(\d+)'
SENTENCE = r'(?<=[.!?])\s+|\n+'


def done_links(message):
    """(host, path, number) of each PR or MR the opening sentence calls done, at most 10: those it links ("#1 is ready for
    review", while #26 is a draft), else every one the message links; [] when it calls nothing done."""
    first = re.split(SENTENCE, authored(message).strip())[0]
    if not any(asserted(first, m.start()) for m in re.finditer(DONE, first, re.I)): return []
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
