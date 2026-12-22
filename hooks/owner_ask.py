#!/usr/bin/env python3
"""owner_ask: whether a message the user typed asks for a merge, a push, a release or an ask-first command on its target (asks), and the
reply that asks for one (reply). pre-bash-guard reads the user's last typed message with it; tests/owner-ask.tsv lists its verdicts."""
import re

# What runs only on the owner's ask: the words of a sentence that asks for it, the project file's `## Merging` order that stands in for one,
# and the reply that asks for it
ASKED_FOR = {'merge': (r'merge\w*', r'Merge each PR (?:into (`?){branch}\1 )?as soon as it is ready\b', 'merge'),  # into <base>: only a merge into it
             'push': (r'push(?!\w*\s+(?:for|back)\b)\w*|releas\w*|publish\w*', r'Push to (`?){branch}\1(?!\S)', 'push'),  # a release asked for pushes its version commit
             'release': (r'releas\w*|publish\w*', None, 'release'),
             'ask-first': (r'update\w*|restart\w*|frissít\w*', None, 'update')}

def reply(kind, num=None, branch=None):
    """The reply that asks for kind on its target, by the shortest name asks() reads as naming that target: `merge #<num>`, `push to <branch>`;
    the bare word where asks() reads no name (a release, an ask-first command, an MR named by its branch)."""
    word = ASKED_FOR[kind][2]
    return f'{word} #{num}' if kind == 'merge' and num else f'{word} to {branch}' if kind == 'push' and branch else word

# the forms of those words that open an ask: the imperative, English or Hungarian (`mergeld`, `pusholj`, `frissítsd`); `merges`, `pushing`,
# `Updates` or `updater` only talk about the action, so a hold in their sentence still counts
HU = r'(?:[oeö]?l(?:d+|j|jed|jad|j[áé]tok|j[eé]tek|j[üu]k))?'
IMPERATIVE = {'merge': rf'merge{HU}', 'push': rf'push{HU}|release{HU}|publish{HU}', 'release': rf'release{HU}|publish{HU}',
              'ask-first': rf'update{HU}|restart{HU}|frissíts(?:d|ed|[eé]tek|[üu]k)?'}
NEGATED = re.compile(r"\b(?:don'?t|\w+n['’]t|(?:does|did|should|would|could|is|are|was|were|has|have|had|must|need)nt|cant|wont|aint|do not|never|not|no|ne|nem|majd|várj|varj|wait|later|after|once|when|until|if|ha|miután)\b", re.I)
# a clause opening with a question word ("why isn't it merged") asks about the action, a suggestion ("how about", "what if", "why don't we",
# "why not", "miért ne") excepted; "why not merge it" asks for it, so its "not" holds nothing back, while its other words' holds still hold;
# a question about who let the agent act ("who asked you to merge it?") holds; "don't wait for me" holds nothing back unless more of the
# sentence hangs on its "don't" ("don't wait for me or merge #41")
QUESTION = r"\W*(?:(?:but|so|and|like|actually|de)\W+)*(?:why|who|how|what|which|where|miért|miert|hogyan|ki|mi|mit)\b(?!\W+(?:about|if|not|ne)\b|\W+don['’]?t\W+we\b)"
CHALLENGE = r"\b(?:who|why)\b.*\b(?:aske?d|told|let|allowed|did)\s+you\b"
WHY_NOT = r"^\W*(?:(?:but|so|and|like|actually|de)\W+)*(?:why\s+not|mi[eé]rt\s+ne)\b"
NO_WAIT = r"\b(?:(?:don['’]?t|do not) wait(?: for me)?|ne v[áa]rj(?: r[áa]m)?(?: ezekkel)?)\b(?!.*\b(?:or|vagy)\b)"
# an ask opens a clause, after a list bullet, a please, a "let's" or a "can you" at most; "merge conflicts", "release notes" and "update plan"
# name a thing, not the action
LEAD = r"(?:[-*•]\s*)?(?:(?:please|pls|ok(?:ay)?|now|just|then|aztán|let['’]?s|let us|i want you to|i'd like you to|(?:can|could|would) you|go ahead and|you can|kérlek|kerlek|most|why not|mi[eé]rt ne)\W+)*"
MENTION = r'(?!\s+(?:conflicts?|requests?|notes?|plans?|queue)\b)'
# the alternative a clause turns down ("merge #41 instead of #42", "#42 helyett") is held back
INSTEAD = r"\b(?:instead\s+of|rather\s+than)\b.*|[^\s,;]*[#!]\d+[^\s,;]*\s+helyett\b"

PR_REF = re.compile(r'(?:github\.com/([\w.-]+/[\w.-]+)/pull/|gitlab\.com/([\w./-]+?)/-/merge_requests/|\b([\w.-]+/[\w./-]*[\w-])[#!]|[#!])(\d+)\b')  # a PR, an MR (!N)

def asks(text, kind, repo=None, num=None, branch=None):
    """Whether text (a message the user typed) asks for kind on its target, read by the clauses (split at commas, semicolons and an "and"
    before a word) of each sentence holding kind's words, once URLs, `(Re-invocation of` lines and the word mergeworthy are taken out: False
    when a clause negates them or puts them off, naming the target or none, unless it opens with a question word ("why isn't it merged") and asks no one who let the agent act;
    True when a clause opens with them in an imperative form, the
    sentence is no question, and the clause names the target: PR num of repo when it (else the text) names PRs, the branch pushed when it
    names a branch (`to <branch>`, `<branch> branch`); else None."""
    refs = lambda t: [((m[1] or m[2] or m[3] or '').lower(), m[4]) for m in PR_REF.finditer(t)]
    bare = lambda t: re.sub(r'https?://\S+|\bmergeworthy\w*|^\s*\(Re-invocation of .*', ' ', t, flags=re.I)
    words = rf'\b(?:{ASKED_FOR[kind][0]})\b{MENTION}'
    def named(c):  # the targets clause c names: a merge's PRs as (repo, number), a push's branches, as words or `inline code`
        if kind == 'merge': return refs(c)
        return {x for x in re.findall(r'\bto\s+(?:the\s+)?(?:branch\s+)?([\w./-]*[\w-])|([\w./-]*[\w-])\s+branch\b|([\w./-]*?\w)-(?:re|ra)\b', c.replace('`', ''), re.I) for x in x if x and x.lower() not in ('the', 'a', 'this', 'that')} if kind == 'push' else set()
    def hits(t): return any(r in ('', (repo or '').lower()) and n == str(num) for r, n in t) if kind == 'merge' else (branch or '') in t  # git's branch names are case-sensitive
    found = None
    for s in re.split(r'(?<=[.!?])\s+|\n', text):
        if not re.search(words, bare(s), re.I): continue
        clauses = re.split(r'[,;]|\b(?:and|és)\b(?!\s*(?:[#!]\d|https?:|[\w.-]+/[\w./-]*[#!]\d))', s)
        held = [c for c in clauses if re.search(CHALLENGE, bare(c), re.I) or NEGATED.search(re.sub(NO_WAIT, ' ', re.sub(WHY_NOT, ' ', bare(c), flags=re.I), flags=re.I)) and not re.match(QUESTION, bare(c), re.I)]
        if any(not named(c) or hits(named(c)) for c in held) or any(hits(named(' '.join(re.findall(INSTEAD, c, re.I)))) for c in clauses): return False
        found = found or not s.rstrip().endswith('?') and any(
            c not in held and re.match(LEAD + rf'(?=(?:{IMPERATIVE[kind]})\b)' + words, bare(c).strip(), re.I) and (not (t := named(c) or (refs(text) if kind == 'merge' else [])) or hits(t)) for c in clauses) or None
    return found
