#!/usr/bin/env python3
"""Whether a message the user typed asks for a merge, a push to a default branch, a release or an ask-first command (pre-bash-guard).
Its cases are tests/owner-ask.tsv."""
import re
from collections import namedtuple

RELEASE = r'(?:(?:a|the)\s+)?(?:new\s+)?(?:(?:major|minor|patch)(?:\s+(?:version|release))?|version|release|package)\b'
# a Hungarian imperative ending on an action's word: mergeld, pusholj, mergeljük
HU = r'(?:[oeö]?l(?:d+|j|jed|jad|j[áé]tok|j[eé]tek|j[üu]k))?'
# What runs only on the owner's ask: the words of a sentence about it, their forms that ask for it (the imperative: `merges`, `pushing`,
# `Updates` or `updater` only talk about the action, so a hold in their sentence still counts), what may follow them as their object, the
# project file's `## Merging` order that stands in for one, and the reply that asks for it
Action = namedtuple('Action', 'words imperative objects order reply')
ACTIONS = {'merge': Action(r'merge(?!ab)\w*|merging', rf'merge{HU}',  # "mergeable" is a state
                           r'(?:(?:the|this|that|my|your|our|both|a|az)\s+)?(?:(?!(?:other|another|next|previous|last|old)\b)[\w-]+\s+)?(?:(?:pr|mr)(?:s|t|ek|eket|-\w+)?|pull requests?|merge requests?|fix(?:es)?|changes?)\b',
                           r'Merge each PR (?:into (`?){branch}\1 )?as soon as it is ready\b', 'merge'),  # into <base>: only a merge into it
           'push': Action(r'push(?!\w*\s+(?:for|back)\b)\w*|releas\w*|publish\w*', rf'push{HU}|release{HU}|publish{HU}',  # a release asked for pushes its version commit
                          rf"(?:the\s+)?(?:changes|commits?|fix(?:es)?|tags?)\b|v?\d+(?:\.\d+)+|{RELEASE}", r'Push to (`?){branch}\1(?!\S)', 'push'),
           'release': Action(r'releas\w*|publish\w*', rf'release{HU}|publish{HU}', RELEASE, None, 'release'),
           'ask-first': Action(r'update\w*|restart\w*|frissít\w*', rf'update{HU}|restart{HU}|frissíts(?:d|ed|[eé]tek|[üu]k)?', r'(?!)', None, 'update')}
VERBS = {'restart': 'restart', 'update': 'update|frissít'}  # an ask-first command's verb, by the words that ask for it
# what a command acts on: a merge's PR num of repo (branch: its base), a push's branch, a release's tag or an ask-first command's line
# (subject), and its other names (its repo, its package)
Target = namedtuple('Target', 'repo num branch subject names', defaults=(None, None, None, None, ()))

def reply(kind, target):
    """The reply that asks for kind on target, by the shortest name asks() reads as naming it: `merge #<num>`, `push to <branch>`; the
    bare word where asks() reads no name (a release, an ask-first command, an MR named by its branch)."""
    word = ACTIONS[kind].reply
    return f'{word} #{target.num}' if kind == 'merge' and target.num else f'{word} to {target.branch}' if kind == 'push' and target.branch else word

def command_names(line, *hosts):
    """An ask-first command's names besides its line: its words (t3-update, t3code, as a unit t3code.service) and the hosts it runs on."""
    words = [w for w in line.split() if not w.startswith('-')]
    return (*words, *(w + '.service' for w in words), *hosts)
# a package's name after a release's word or its object; a word that says something of the action ("release is out", "or will I", "prep") is none
NAME = r"(?:\s+(?:of|for)\b)?\s*(?!(?:is|isn|was|are|were|went|has|had|have|looks?|seems?|should|will|would|can|could|must|may|might|did|does|do|done|or|and|prep|notes?|first|then|if|when|after|before|until|once)\b)[@\w][\w@/.-]*"
PRONOUN = r'(?:it|this|that|them|these|both|everything|all)(?:\s+(?:one|all|both))?\b'
OPENERS = {'courtesy': r'please|pls|plz|kérlek|kerlek|légyszi|legyszi',
           'go-ahead': r'ok(?:ay)?|oké|oke|yes|yeah|yep|sure|alright|go ahead|igen|rendben',
           'sequence': r'now|just|then|so|also|for now|aztán|aztan|most|akkor|szóval',
           'request': r"let['’]?s|let us|i want you to|i'd like you to|i need you to|(?:can|could|would|will) you|go ahead and|you can|feel free to"}
# the words that hold the action back, in a clause directed at it or beside an ask (asks)
HOLDS = {'negation': r"don'?t|\w+n['’]t|(?:does|did|should|would|could|is|are|was|were|has|have|had|must|need)nt|cant|wont|aint|do not|never|not|no|ne|nem|nothing|semmit",
         'wait': r'wait|várj|varj|hold off|hold on|not yet',  # a clause opening with one holds without the action's words
         'deferral': r'majd|later|before|after|until|miután|tomorrow|tonight|eventually|next week|(?:mon|tues|wednes|thurs|fri|satur|sun)day|holnap|később',
         'condition': r'(?<!the )only|once|when|if|ha',
         'reversal': r'cancel\w*|abort\w*|revert\w*|undo|stop'}
HOLD = re.compile(rf"\b(?:{'|'.join(HOLDS.values())})\b", re.I)
# a sentence without the action's words that holds it back: "Stop.", "Don't."; a clause of one: "Wait for CI.", "Not until CI is green.", "Can you hold off?",
# "Please do not proceed."
HALT = re.compile(rf"(?:[-*•]\s*)?(?:(?:but|so|ok|{OPENERS['courtesy']})\W+)*(?:{HOLDS['negation']}|{HOLDS['reversal']})[\s.!]*$", re.I)
PAUSE = re.compile(rf"(?:[-*•]\s*)?(?:(?:but|so|and|no|actually|ok|okay|{OPENERS['courtesy']}|{OPENERS['request']})\W+)*"
                   rf"(?:(?:{HOLDS['wait']})\b|not\s+(?:yet|now|until|till|before)\b|(?:{HOLDS['negation']})\s+(?:proceed|continue|go ahead|do (?:it|that|this|so))\b)", re.I)
# a clause asking to be told after the action ("then tell me if CI fails") says nothing about it, one asking first ("tell me before you proceed") holds it
FOLLOW_UP = re.compile(rf"(?:(?:then|and|aztán|aztan|és|majd|just|{OPENERS['courtesy']}|{OPENERS['request']})\W+)*(?:(?:tell|ask|ping|notify|message|show)\s+me|check\s+with\s+me|let\s+me\s+know|report\s+back|szólj|szolj|jelezz|írd\s+meg|ird\s+meg)\b", re.I)
CUT = re.compile(r'\b(?:before|after|until|till|once|when|if|unless|while|miután|amíg|ha)\b', re.I)  # a condition's opening word
FIRST = re.compile(r'\b(?:before|first|discuss\w*|proceed\w*|előtte|először)\b', re.I)
NO_WAIT = re.compile(r"\b(?:don['’]?t|do not|no need to|ne|nem kell)\s+(?:wait|várj|varj|várni|varni)\b(?:\s+(?:for|until|till|on)\b.*|\s+r[aá]m\b)?", re.I)
WH = re.compile(r"(?:(?:but|so|and|ok|okay|és|de)\W+)*(?:why|who|how|what|which|when\s+(?:did|do|does|will|would|is|was|are|were|has|have|had)|miért|miert|hogyan|ki)\b", re.I)  # a clause that opens a question for information
LEAD = rf"(?:[-*•]\s*)?(?:(?:{'|'.join(OPENERS.values())})\W+)*"
REQUEST = rf"(?:[-*•]\s*)?(?:(?:{OPENERS['courtesy']}|{OPENERS['go-ahead']}|{OPENERS['sequence']})\W+)*(?:can|could|would|will) you\b"  # a question that asks
TAIL = rf"(?:{OPENERS['courtesy']}|thanks|thx|ty|now|too|also|as well|today|right away|asap|as soon as (?:you can|possible)|for me|most|amint (?:tudod|lehet))\b"  # courtesy, time
PAST = r'(?!(?!frissít)\w*ed\b)'  # an English past form (merged, released); Hungarian "frissítsed" is an imperative
MENTION = r'(?!\s+(?:conflicts?|requests?|notes?|plans?|queue)\b)'

PR_REF = re.compile(r'(?:github\.com/([\w.-]+/[\w.-]+)/pull/|gitlab\.com/([\w./-]+?)/-/merge_requests/|\b([\w.-]+/[\w./-]*[\w-])[#!]|[#!]|(?i:\b(?:pr|mr|pull request)\s+))(\d+)\b')  # a PR, an MR (!N)
SUFFIX = r'-(?:[aeoö]?t|[aeoö]?n|r[ae]|b[ae]n?|[bhr][óő]l|h[oeö]z|n[ae]k|v[ae]l|ig)'  # a Hungarian case ending on a name: t3-at, main-re
SHAPED = re.compile(r"\d|[/#@_:=~\\]|\w\.\w|^!\w")  # a token that may name a target: a number, a path, a ref, a dotted name, a link
PEEL = re.compile(r"^([(\[{\"'“‘*]*)(.*?)([)\]}\"'”’*.,;:!?]*)$", re.S)  # a token's outer punctuation
WORDS = {k: rf'\b(?:{a.words})\b{MENTION}' for k, a in ACTIONS.items()}
# a clause that asks: openers, the word as an imperative, then this target, a pronoun, a thing the action takes or nothing, then courtesy or time
ASK = {k: re.compile(rf"{LEAD}(?:‹t›\s*)?(?=(?:{ACTIONS[k].imperative})\b){w}(?:\s+be\b)?"
                     rf"(?:\s*{PRONOUN}|(?:\s*(?:(?:all|every|each|both)(?:\s+of)?\s+)?(?:{ACTIONS[k].objects}))?(?P<name>{NAME if k in ('release', 'push') else '(?!)'})?)"
                     rf"(?:\s*(?:(?:the|a|az)\s+)?‹t›(?:\s*-\w+)?)?(?:\s+(?:(?:of|for|on|in|into)\s+)?‹t›(?:\s*-\w+)?)*(?:[\s,]*{TAIL})*", re.I)
       for k, w in WORDS.items()}
# a clause that asks nothing but sits beside an ask: openers, courtesy and time words alone
FILLER = re.compile(rf"(?:(?:{'|'.join(OPENERS.values())}|{TAIL}|but|and|or)\W*)*", re.I)

def sentences(text, kind, target):
    """text's sentences, each (whether it ends in `?`, its clauses), each clause (the word that opened it, its tokens): words, and ‹t›
    for target or one of its names, ‹x› for another target in kind's notations, ‹o› for any other token shaped like a target."""
    repo, num, branch, subject = target.repo, target.num, target.branch, target.subject
    names = {n.lower() for n in target.names if n}
    tok = lambda ours: ' ‹t› ' if ours else ' ‹x› '
    branched = lambda n: tok(branch in (n, re.sub(rf'(?<=.){SUFFIX}$', '', n)))  # a push's branch, with a Hungarian ending or none
    def marked(c):  # c with each target it names in kind's notations as ‹t› (this command's) or ‹x› (another)
        if kind == 'merge':  # a PR's link names it with a page, query or comment after it too (/files, ?tab=files, #issuecomment-1)
            c = re.sub(r'((?:github\.com/[\w.-]+/[\w.-]+/pull|gitlab\.com/[\w./-]+?/-/merge_requests)/\d+)(?:[/#]|\?(?=\w))\S*?(?=[)\]}"\'”’.,;:!?]*(?:\s|$))', r'\1', c)
            c = re.sub(r'\binto\s+(?:the\s+)?(?!(?:the|a|this|that)\b)([\w./-]*[\w-])', lambda m: 'into' + tok(m[1] == branch), c, flags=re.I)  # the base
            slug = re.sub(r'^gitlab\.com/', '', (repo or '').lower())  # a link names its forge: a GitLab project's repo is gitlab.com/<path>
            return re.sub(r'(?:https?://)?' + PR_REF.pattern, lambda m: tok((m[1] and m[1].lower() == (repo or '').lower() or m[2] and f'gitlab.com/{m[2]}'.lower() == (repo or '').lower()
                                                                             or not (m[1] or m[2]) and (m[3] or '').lower() in ('', slug)) and m[4] == str(num)), c)
        if kind == 'push':  # `to <branch>`, `<branch> branch`, Hungarian `<branch>-re` or `push <branch>`
            c = re.sub(r'\bto\s+(?:the\s+)?(?:branch\s+)?(?!(?:the|a|this|that)\b)([\w./-]*[\w-])(?:\s+branch\b)?|\b(?!(?:the|a|this|that)\b)([\w./-]*[\w-])\s+branch\b|(?<![\w./-])([\w./-]*?\w)-r[ae]\b',
                       lambda m: branched(m[1] or m[2] or m[3]), c, flags=re.I)
            return re.sub(rf"(\bpush\w*\s+)(?!(?:{PRONOUN}|{TAIL}|{ACTIONS['push'].objects}|{'|'.join(HOLDS.values())}|the|an?|to|and|then|for|back|with|without|on|in|at|by|from)(?![\w/-]|\.\w))([\w./-]*[\w-])",
                          lambda m: m[1] + branched(m[2]), c, flags=re.I)
        if kind == 'release':
            tag = lambda w: subject is None or w.lower().lstrip('v') == subject.lower().lstrip('v')
            c = re.sub(rf'(?<![\w./@-]){re.escape(subject)}(?![\w/@-]|\.\w)', tok(True), c, flags=re.I) if subject else c
            return re.sub(r'(?<![\w./@-])v?\d(?:[\w+-]|\.(?=\w))*(?![\w/@-])', lambda m: tok(tag(m[0])), c)
        own = set(re.split(r'[^\w.]+', (subject or '').lower())) - {''}  # an ask-first command's words: "update t3" names t3-update
        return re.sub(rf'(?<![\w./@#-])([\w.]*\w)({SUFFIX})?(?![\w/@#-])', lambda m: tok(True) + (m[2] or '') if not re.fullmatch(WORDS[kind], m[1], re.I) and any(o.startswith(m[1].lower()) for o in own) else m[0], c)
    def whole(chunk):  # a token marked() left: this target, one of its names, a word, or ‹o› when shaped like a target
        lead, core, trail = PEEL.match(chunk).groups()
        core = core.strip('`')
        name, suffix = (m[1], m[2]) if (m := re.fullmatch(rf'(.+?)({SUFFIX})', core)) else (core, '')
        for n, end in ((core, ''), (name, suffix)):  # this target, or one of its names, with a Hungarian ending or none
            if kind == 'push' and n == branch or n.lower() in names and not re.fullmatch(WORDS[kind], n, re.I): return lead + tok(True) + end + trail
        if '‹' in core or not core: return chunk
        if kind == 'push' and re.fullmatch(r'v?\d+(?:\.\d+)+', core): return chunk  # a release's version, asked for with a release's word
        return lead + (' ‹o› ' if SHAPED.search(core) else core) + trail
    t = re.sub(r'[“"][^”"\n]*\s[^”"\n]*[”"]', ' ‹o› ', re.sub(r'^\s*\(Re-invocation of .*', ' ', text, flags=re.I))  # words quoted, not said
    t = re.sub(r'`([^`\s]+)`|(?<![\w*])([*_]{1,2})([^\s*_]+)\2(?![\w*])', r'\1\3', t)  # a target as inline code or emphasis
    t = re.sub(r'\S+', lambda m: whole(m[0]), marked(t.replace('—', ' — ').replace('–', ' – ')))
    for line in t.split('\n'):
        chunks, sentence, clause, opener = line.split(), [], [], ''
        for i, chunk in enumerate(chunks):
            lead, core, trail = PEEL.match(chunk).groups() if chunk[0] != '‹' else ('', chunk, '')
            core = re.sub(r'mergeworthy\w*', '', core, flags=re.I)  # this kit's name holds no action word
            if re.fullmatch(r'-+|[—–]', core) or core.lower() in ('then', 'and', 'és', 'or') and not (core.lower() != 'then' and chunks[i + 1:i + 2] and chunks[i + 1][0] == '‹'):
                if clause or core[0] != '-': sentence.append((opener, clause))  # a bullet's dash opens nothing
                clause, opener = [], core.lower()
            elif core: clause.append(core)
            if re.search(r'[.!?]', trail): yield '?' in trail, sentence + [(opener, clause)]; sentence, clause, opener = [], [], ''
            elif re.search(r'[,;]', trail): sentence.append((opener, clause)); clause, opener = [], ','
        if clause or sentence: yield False, sentence + [(opener, clause)]

def asks(text, kind, target):
    """True when text (a message the user typed) asks for kind on target (a Target), False when it holds kind back, None when it says
    neither; beside it, the clause that held it back (this target in it by its number, branch or subject), else None. A clause asks when
    the grammar accounts for every token; in a sentence that asks, a clause it can't account for holds. A hold word holds on its own in a
    clause directed at the action (naming it or this target, asking to be told first, or opening with the hold word) that opens
    no question for information; anywhere else in a sentence about the action it only takes an ask away. A hold in a sentence without the
    action's words, or an alternative ("Or should I?") after an ask, holds too."""
    own = [w for v, w in VERBS.items() if v in (target.subject or '')]  # an ask-first command named with another verb is another command
    other = lambda m: kind == 'ask-first' and (v := re.search(WORDS[kind], m, re.I)) and not any(re.match(w, v[0], re.I) for w in own)
    ss = [(q, [(o, m.replace('‹t›', '‹x›') if other(m) else m) for o, m in ((o, ' '.join(c)) for o, c in s)]) for q, s in sentences(text, kind, target)]
    on = lambda m: '‹t›' in m or '‹x›' not in m  # names the target, or none
    # a hold names the target it holds beside the action's word, not in its condition: "don't merge until #42 is green" holds this one
    held = lambda m: on(next((p for p in CUT.split(m) if re.search(words, p, re.I)), m))
    whole_text = ' '.join(m for _, s in ss for _, m in s)
    words, ask = WORDS[kind], ASK[kind]
    known = kind == 'release' and (target.subject or any(target.names))  # a release names its tag or package: a name besides it is another
    # what a clause says of the action, in a question or not: the first row that matches
    STANCE = (('holds', lambda m, q: FOLLOW_UP.match(m) and FIRST.search(m)),  # "tell me before you proceed"
              ('reports', lambda m, q: FOLLOW_UP.match(m) and re.search(rf'\b(?:when|once|after|if|as soon as)\b.*{PAST}{words}', m, re.I)),  # "tell me when you merge it": a hold unless the message asks
              (None, lambda m, q: FOLLOW_UP.match(m)),  # "then tell me if CI fails"
              ('holds', lambda m, q: HOLD.search(NO_WAIT.sub(' ', m))),  # "don't wait for me" holds nothing
              ('holds', lambda m, q: re.search(rf"\b(?:i|i['’]ll|i will|én|en)\s+{PAST}{words}", m, re.I)),  # the owner acts: "I'll merge it"
              ('asks', lambda m, q: (a := ask.fullmatch(m)) and not (a['name'] and known) and (not q or re.match(REQUEST, m, re.I))),
              ('question', lambda m, q: ask.fullmatch(m)),  # a question that asks nothing: "Merge #41?"
              (None, lambda m, q: FILLER.fullmatch(NO_WAIT.sub(' ', m).strip())),  # "please", "don't wait for CI"
              (None, lambda m, q: '‹x›' in m and '‹t›' not in m),  # about another target: "#40 too"
              (None, lambda m, q: any(a.fullmatch(re.sub('‹[xo]›', '‹t›', m)) for k, a in ASK.items() if k != kind)),  # "… and release it", on its own target
              ('tail', lambda m, q: re.match(rf"{LEAD}(?:‹t›\s*)?{PAST}{words}", m, re.I) and not re.search('‹[xo]›', m)),  # a tail it doesn't take: "merge main into this branch"
              (None, lambda m, q: re.match(rf"{LEAD}(?:‹t›\s*)?{PAST}{words}", m, re.I)),  # a tail about something else: "update t3 to 1.2"
              ('unknown', lambda m, q: True))
    directed = lambda m: re.search(words, m, re.I) or '‹t›' in m or FOLLOW_UP.match(m) or HOLD.match(NO_WAIT.sub(' ', re.sub(rf'^{LEAD}(?:(?:but|so|and|de)\W+)*', '', m, flags=re.I)))
    name = {'merge': target.num and f'#{target.num}', 'push': target.branch}.get(kind, target.subject) or 'it'
    def said(m):  # clause m as the owner typed it, where text first has it; a target last in it runs to its token's end
        ws = m.split()
        mark = lambda i: r'\S+?(?=[)\]}"\'”’.,;:!?]*(?:\s|$))' if i == len(ws) - 1 else r'\S.*?'
        hit = ws and re.search(r'\W*'.join(mark(i) if w[0] == '‹' else re.escape(w) for i, w in enumerate(ws)), text, re.I)
        return hit[0] if hit else re.sub('‹[xo]›', '…', m.replace('‹t›', name))
    found = reported = loose = asked = None
    for question, s in ss:
        if not re.search(words, ' '.join(m for _, m in s), re.I):
            if HALT.match(m := ' '.join(m for _, m in s)) and on(m): return False, said(m)
            if (m := next((m for _, m in s if PAUSE.match(m) and on(m)), None)) is not None: return False, said(m)
            if asked and (m := next((m for o, m in s if o == 'or'), None)) is not None: return False, said(f'or {m}')  # "Can you merge it? Or should I?"
            if (m := next((m for _, m in s if FOLLOW_UP.match(m) and FIRST.search(m)), None)): return False, said(m)  # "tell me before you proceed"
            continue
        sts = [(o, next(st for st, test in STANCE if test(m, question)), m) for o, m in s]
        asking = any(st in ('asks', 'question') for _, st, _ in sts)
        asked = asked or asking
        for _, st, m in sts:
            if st == 'holds' and held(m):
                if asking or directed(m) and not WH.match(m): return False, said(m)
                loose = loose or m  # "why doesnt it check the threads, and PRs get merged slowly"
            elif st == 'tail': loose = loose or m  # no ask, and it takes away one beside it
        if asking and (m := next((m for o, _, m in sts if o == 'or'), None)) is not None: return False, said(f'or {m}')  # "or should I?"
        reported = reported or next((m for _, st, m in sts if st == 'reports' and on(m)), None)
        if (a := next((i for i, (_, st, m) in enumerate(sts) if st == 'asks' and ('‹t›' in m or on(whole_text))), None)) is not None:
            later = next((i for i, (o, _, _) in enumerate(sts) if i > a and o in ('and', 'then', 'és')), len(sts))  # "… and open the PR": work after it
            if (m := next((m for i, (_, st, m) in enumerate(sts) if st == 'unknown' and i < later), None)) is not None: return False, said(m)  # "merge it, unless CI fails"
            found = True
    if found: return (False, said(loose)) if loose else (True, None)
    return (False, said(reported)) if reported else (None, None)
