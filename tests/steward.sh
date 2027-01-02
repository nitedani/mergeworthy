#!/usr/bin/env bash
# Tests for bin/steward (the steward skill's numbers and lists). Usage: tests/steward.sh [repo root]
# Temp HOME with work folders and session logs, a stub gh answering the user, the PR search and one GraphQL query per PR.
set -u
R=$(readlink -f "${1:-$(dirname "$0")/..}")
export MERGEWORTHY_PYDEPS=${MERGEWORTHY_PYDEPS:-$HOME/.mergeworthy/pydeps}  # the shell parser the hooks run, installed once outside the temp HOME
T=$(mktemp -d); export HOME="$T/home"; mkdir -p "$HOME/.claude/projects/p" "$HOME/.codex/sessions/2026" "$HOME/.mergeworthy/work" "$T/bin"
unset T3CODE_HOME  # T3 Code's data directory, which a run under T3 inherits; the cases use $HOME/.t3
fails=0
check() { echo "$1: $3 (want $2)"; [ "$2" = "$3" ] || fails=$((fails+1)); }
iso() { date -u -d "$1" +%Y-%m-%dT%H:%M:%SZ; }

# ---------- owed: each folder's open reply, unsorted follow-up and promise; done lines and sorted events don't count ----------
W="$HOME/.mergeworthy/work/a"; mkdir -p "$W"
printf '# replies owed\no/r#1 comment 11 by bob https://github.com/o/r/issues/1#issuecomment-11 - why\ndone: https://x 12\n' > "$W/replies-owed.md"
printf '### FOLLOW-UP o/r#5: abcdef1234 by carol renames  at 2026-10-01T00:00:00Z\n### FOLLOW-UP o/r#5: 9999999aaa by carol touches  at 2026-10-01T00:00:00Z\n' > "$W/events.log"
echo 'abcdef1 TASTE https://x' > "$W/followups-sorted.txt"
printf 'PROMISED o/r#1: the table by 18:00 UTC (r.md)\nDONE https://x PROMISED o/r#1: old\n' > "$W/proposals-open.md"
out=$(python3 "$R/bin/steward" owed)
check "owed: one open reply, the unsorted follow-up, one promise, each line naming the folder with ~ and its watcher state" \
  "1 1 1 3" "$(echo "$out" | grep -c $'\treply\to/r#1 comment 11') $(echo "$out" | grep -c $'\tsort\to/r#5 9999999aaa') $(echo "$out" | grep -c $'\tpromise\tPROMISED o/r#1: the table') $(echo "$out" | grep -c '^~/.mergeworthy/work/a (no watcher, session unknown)')"
printf 'holding: https://x/1 2099-01-01T00:00:00Z\nholding: https://x/2 2020-01-01T00:00:00Z\n' >> "$W/replies-owed.md"
check "owed: a holding line whose ETA is ahead is its session's; one past its ETA is listed" "0 1" "$(python3 "$R/bin/steward" owed | grep -c 'x/1') $(python3 "$R/bin/steward" owed | grep -c 'x/2')"
check "owed: a sorted follow-up and a done line are not listed" "0 0" "$(echo "$out" | grep -c abcdef1234) $(echo "$out" | grep -c 'https://x 12')"
echo '### FOLLOW-UP o/r#5: https://github.com/o/r/pull/10 by dan references your PR  at 2026-10-01T00:00:00Z' >> "$W/events.log"; echo 'https://github.com/o/r/pull/1 MISS https://x' >> "$W/followups-sorted.txt"
check "owed: a referencing PR stays unsorted though a PR whose URL is a prefix of its URL is sorted" 1 "$(python3 "$R/bin/steward" owed | grep -c $'\tsort\to/r#5 https://github.com/o/r/pull/10$')"
cp "$W/followups-sorted.txt" "$T/sorted"
printf 'https://github.com/o/r/commit/9999999aaa MISS https://x\nhttps://github.com/o/r/pull/10 MISS https://x\n' >> "$W/followups-sorted.txt"; out=$(python3 "$R/bin/steward" owed)
echo 'https://github.com/o/r/commit/1234567890 MISS https://x' > "$W/followups-sorted.txt"
check "owed: a commit's URL and a PR's URL sort their follow-ups; another commit's URL doesn't" "0 0 1" "$(echo "$out" | grep -c 9999999aaa) $(echo "$out" | grep -c pull/10) $(python3 "$R/bin/steward" owed | grep -c 9999999aaa)"
mv "$T/sorted" "$W/followups-sorted.txt"
B="$HOME/.mergeworthy/work/b"; mkdir -p "$B" "$HOME/.claude/projects/q"; echo sess-b > "$B/session"; echo 'o/r#2 comment 21 by bob' > "$B/replies-owed.md"; : > "$HOME/.claude/projects/q/sess-b.jsonl"
check "owed: a folder whose session wrote its log in the last 2 hours is left to it" 0 "$(python3 "$R/bin/steward" owed | grep -c 'comment 21')"
touch -d '-3 hours' "$HOME/.claude/projects/q/sess-b.jsonl"
check "owed: once that session is idle, its owed reply is listed with the idle hours" 1 "$(python3 "$R/bin/steward" owed | grep -c '^~/.mergeworthy/work/b (no watcher, session idle 3h)'$'\t''reply'$'\t''o/r#2 comment 21')"
rm -r "$B" "$HOME/.claude/projects/q"
mkdir -p "$B"; printf 'thr\n/bin/t3\n' > "$B/t3-thread"; printf '### sent\n### o/r#2 comment 21 by bob\n    the body\nnote: x\n### CI o/r#2\n' > "$B/events.log"; echo 9 > "$B/t3-wake.cursor"
echo '- 72 5 1800000000 thr 2026-12-26T07:25:04Z The agent did not accept the model "x".' > "$B/t3-wake.held"
check "owed: a folder whose thread's wakes end without starting is one wake row: the thread, the count, since when, T3's reason and the event lines that wait" \
  "~/.mergeworthy/work/b (no watcher, session unknown)"$'\twake\t''thr failed 5 times since 2026-12-26T07:25:04Z: The agent did not accept the model "x".; 2 event lines wait' "$(python3 "$R/bin/steward" owed | grep '/work/b ')"
echo 'r1 72 0 0 thr' > "$B/t3-wake.held"
check "owed: a wake still waiting for its run to start is no row" 0 "$(python3 "$R/bin/steward" owed | grep -c '/work/b ')"
rm -r "$B"

# ---------- sessions: tokens, turns, PRs and the user's corrections, Claude Code and Codex alike ----------
python3 - "$HOME" "$(iso '-2 hours')" "$(iso '-1 hours')" <<'EOF'
import json, sys, os
home, t0, t1 = sys.argv[1:]
with open(os.path.join(home, '.claude/projects/p/s1.jsonl'), 'w') as f:
    for e in [{'type': 'user', 'timestamp': t0, 'message': {'role': 'user', 'content': 'fix https://github.com/o/r/pull/5 please'}},
              {'type': 'assistant', 'timestamp': t0, 'message': {'id': 'm1', 'content': [{'type': 'thinking'}], 'usage': {'input_tokens': 100, 'output_tokens': 50, 'cache_read_input_tokens': 1000}}},
              {'type': 'assistant', 'timestamp': t0, 'message': {'id': 'm1', 'content': [{'type': 'tool_use'}], 'usage': {'input_tokens': 100, 'output_tokens': 50, 'cache_read_input_tokens': 1000}}},
              {'type': 'user', 'timestamp': t1, 'message': {'role': 'user', 'content': [{'type': 'tool_result', 'content': 'why did it fail'}]}},
              {'type': 'user', 'timestamp': t1, 'message': {'role': 'user', 'content': "why did you skip the tests? that's wrong"}},
              {'type': 'user', 'isMeta': True, 'timestamp': t1, 'message': {'role': 'user', 'content': [{'type': 'text', 'text': 'Base directory for this skill: stop if it is wrong'}]}}]:
        f.write(json.dumps(e) + '\n')
with open(os.path.join(home, '.codex/sessions/2026/c1.jsonl'), 'w') as f:
    for e in [{'timestamp': t0, 'type': 'event_msg', 'payload': {'type': 'user_message', 'message': 'nem jó, revert it'}},
              {'timestamp': t1, 'type': 'event_msg', 'payload': {'type': 'token_count', 'info': {'total_token_usage': {'input_tokens': 5000, 'cached_input_tokens': 2000, 'output_tokens': 1000, 'reasoning_output_tokens': 300, 'total_tokens': 6000}}}}]:
        f.write(json.dumps(e) + '\n')
EOF
out=$(python3 "$R/bin/steward" sessions --since "$(iso '-1 day')")
check "sessions: the Claude log's hours, turns, tokens (one message's two content-block lines counted once) and PR; a tool result is no turn" "1" "$(echo "$out" | grep -c $'^~/.claude/projects/p/s1.jsonl\t.*\t1.0h\t2 turns\t150 tokens\to/r#5$')"
check "sessions: the correction, with its line; the Codex log's tokens (cache reads left out) and correction" "1 1 1" "$(echo "$out" | grep -c 's1.jsonl:5'$'\t''correction'$'\t''why did you skip') $(echo "$out" | grep -c $'\t1 turns\t4000 tokens') $(echo "$out" | grep -c 'c1.jsonl:1')"
check "sessions: text the harness injects (a skill's, isMeta) is no turn and no correction" 0 "$(echo "$out" | grep -c 's1.jsonl:6')"
check "sessions: every message the owner typed is listed, one that corrects nothing as a turn" 1 "$(echo "$out" | grep -c 's1.jsonl:1'$'\t''turn'$'\t''fix https')"
mkdir -p "$HOME/.mergeworthy/agy" "$HOME/.claude/projects/p/memory"
python3 - "$HOME/.mergeworthy/agy/a1.jsonl" "$(iso '-1 hours')" <<'EOF'
import json, sys
path, t = sys.argv[1:]
with open(path, 'w') as f:
    for e in [{'type': 'user', 'timestamp': t, 'promptSource': 'typed', 'message': {'role': 'user', 'content': 'why are you asking me? just do it'}},
              {'type': 'user', 'timestamp': t, 'message': {'role': 'user', 'content': 'Stop hook feedback: why is it wrong'}},
              {'type': 'user', 'timestamp': t, 'message': {'role': 'user', 'content': 'fix it the other way'}},
              {'type': 'user', 'timestamp': t, 'promptSource': 'typed', 'message': {'role': 'user', 'content': '[T3 Code: the agent in T3 thread "x" sent this message, not the user.]\n\nwhy did it stop'}},
              {'type': 'assistant', 'timestamp': t, 'message': {'role': 'assistant', 'content': [{'type': 'text', 'text': 'ok'}]}}]:
        f.write(json.dumps(e) + '\n')
EOF
printf -- '---\nname: feedback-x\ndescription: never ask before a push\n---\nbody\n' > "$HOME/.claude/projects/p/memory/feedback_push.md"
printf -- '---\ndescription: an old one\n---\n' > "$HOME/.claude/projects/p/memory/feedback_old.md"; touch -d '-2 days' "$HOME/.claude/projects/p/memory/feedback_old.md"
out=$(python3 "$R/bin/steward" sessions --since "$(iso '-1 day')")
check "sessions: an Antigravity log's typed turn is listed; a turn not typed, or one a program relayed, isn't" "1 0 0 0" \
  "$(echo "$out" | grep -c '/agy/a1.jsonl:1'$'\t''correction'$'\t''why are you asking me? just do it$') $(echo "$out" | grep -c 'a1.jsonl:2') $(echo "$out" | grep -c 'a1.jsonl:3') $(echo "$out" | grep -c 'a1.jsonl:4')"
check "sessions: a feedback memory file written since --since is listed with its description, an older one isn't" "1 0" \
  "$(echo "$out" | grep -c '^~/.claude/projects/p/memory/feedback_push.md'$'\t''.*'$'\t''never ask before a push$') $(echo "$out" | grep -c feedback_old)"
rm -r "$HOME/.mergeworthy/agy" "$HOME/.claude/projects/p/memory"
# a log written in the window lists the turns typed in it; a T3-wrapped Antigravity request is its text; an archived Codex log is read
mkdir -p "$HOME/.mergeworthy/agy" "$HOME/.codex/archived_sessions/2026"
python3 - "$HOME" "$(iso '-5 days')" "$(iso '-1 hours')" <<'EOF'
import json, sys, os
home, old, new = sys.argv[1:]
with open(os.path.join(home, '.claude/projects/p/w1.jsonl'), 'w') as f:
    for e in [{'type': 'user', 'timestamp': old, 'message': {'role': 'user', 'content': 'an old turn'}},
              {'type': 'user', 'message': {'role': 'user', 'content': 'a turn with no time'}},
              {'type': 'user', 'timestamp': new, 'message': {'role': 'user', 'content': 'a new turn'}}]:
        f.write(json.dumps(e) + '\n')
wrapped = '<t3_code_instructions>\nStop the dev servers you started.\n</t3_code_instructions><user_request>\nfix the build\n</user_request><runtime_info>x</runtime_info>'
with open(os.path.join(home, '.mergeworthy/agy/w2.jsonl'), 'w') as f:
    f.write(json.dumps({'type': 'user', 'timestamp': new, 'promptSource': 'typed', 'message': {'role': 'user', 'content': wrapped}}) + '\n')
with open(os.path.join(home, '.claude/projects/p/w4.jsonl'), 'w') as f:
    for c in ['Watcher events in /w/events.log (mergeworthy:reply):\n### The build went wrong', '<https://github.com/o/r/pull/5> please review this',
              'Context handoff (manual_context):\nThread: a\n\nUser message:\nplease check the build']:
        f.write(json.dumps({'type': 'user', 'timestamp': new, 'message': {'role': 'user', 'content': c}}) + '\n')
quoting = 'Please explain this captured request:\n<t3_code_instructions>\nx\n</t3_code_instructions><user_request>\nrename the probe\n</user_request>'
with open(os.path.join(home, '.mergeworthy/agy/w5.jsonl'), 'w') as f:
    f.write(json.dumps({'type': 'user', 'timestamp': new, 'promptSource': 'typed', 'message': {'role': 'user', 'content': quoting}}) + '\n')
with open(os.path.join(home, '.codex/archived_sessions/2026/w3.jsonl'), 'w') as f:
    f.write(json.dumps({'timestamp': new, 'type': 'event_msg', 'payload': {'type': 'user_message', 'message': 'archived turn'}}) + '\n')
EOF
out=$(python3 "$R/bin/steward" sessions --since "$(iso '-1 day')")
check "sessions: a turn typed before the window is left out of a log written in it, still counted; one typed in it, or with no time, is listed" "0 1 1 1" \
  "$(echo "$out" | grep -c 'w1.jsonl:1') $(echo "$out" | grep -c 'w1.jsonl:3'$'\t''turn'$'\t''a new turn') $(echo "$out" | grep -c 'w1.jsonl:2'$'\t''turn'$'\t''a turn with no time') $(echo "$out" | grep -c $'\t3 turns\t')"
check "sessions: a T3-wrapped Antigravity request is a turn with the request's text, its instructions' Stop no correction" "1 0" \
  "$(echo "$out" | grep -c 'w2.jsonl:1'$'\t''turn'$'\t''fix the build$') $(echo "$out" | grep -c 'w2.jsonl:1'$'\t''correction')"
check "sessions: a Codex log in archived_sessions is listed with its turn" 1 "$(echo "$out" | grep -c 'archived_sessions/2026/w3.jsonl:1'$'\t''turn'$'\t''archived turn')"
check "sessions: a watcher wake is no owner row; a message starting with an autolink is listed; a handoff lists the text after its User message:" "0 1 1" \
  "$(echo "$out" | grep -c 'w4.jsonl:1') $(echo "$out" | grep -c 'w4.jsonl:2'$'\t''turn'$'\t''<https://github.com/o/r/pull/5> please review this') $(echo "$out" | grep -c 'w4.jsonl:3'$'\t''turn'$'\t''please check the build$')"
check "sessions: an Antigravity request quoting a T3 wrapper lists the owner's own words, not the quoted request" "1 0" \
  "$(echo "$out" | grep -c 'w5.jsonl:1'$'\t''turn'$'\t''Please explain this captured request') $(echo "$out" | grep -c 'w5.jsonl:1'$'\t''[a-z]*'$'\t''rename')"
rm -r "$HOME/.mergeworthy/agy" "$HOME/.codex/archived_sessions" "$HOME/.claude/projects/p/w1.jsonl" "$HOME/.claude/projects/p/w4.jsonl"
check "sessions: a log older than --since is left out" 0 "$(python3 "$R/bin/steward" sessions --since "$(iso '+1 hour')" | grep -c jsonl)"
check "a bare date steward reads (--since) is local midnight, as before its helpers moved to gh_common: 23:00 UTC the day before at UTC+1" 2026-10-29T23:00:00Z \
  "$(TZ=Etc/GMT-1 python3 -c 'import sys; sys.path.insert(0, sys.argv[1]); from gh_common import epoch, iso; print(iso(epoch("2026-10-30")))' "$R/hooks")"

# ---------- metrics: two PRs of the window (one merged first pass, one reworked), one of the window before, one without a badge ----------
C1=$(iso '-3 days'); M1=$(iso '-2 days'); C10=$(iso '-8 days'); R10=$(iso '-3 days'); B10=$(iso '-2 days'); M10=$(iso '-1 days'); C9=$(iso '-1 days'); C2=$(iso '-4 days'); R2=$(iso '-3 days'); M2=$(iso '-1 days'); C3=$(iso '-7 days'); M3=$(iso '-6 days'); M11=$(iso '-1 hours')
cat > "$T/bin/gh" <<EOF
#!/usr/bin/env bash
case "\$*" in
  "api user") echo '{"login":"me"}' ;;
  *updated:*) echo '{"total_count":4,"incomplete_results":false,"items":[{"number":4,"url":"https://api.github.com/repos/o/r/issues/4","repository_url":"https://api.github.com/repos/o/r","user":{"login":"me"},"body":"<img src=\"https://github.com/claude.png\" alt=\"Claude\"> *x*"},{"number":7,"url":"https://api.github.com/repos/o/r/issues/7","repository_url":"https://api.github.com/repos/o/r","user":{"login":"me"},"body":"<img src=\"https://github.com/claude.png\" alt=\"Claude\"> *x*"},{"number":9,"url":"https://api.github.com/repos/o/r/issues/9","repository_url":"https://api.github.com/repos/o/r","user":{"login":"me"},"body":"<img src=\"https://github.com/claude.png\" alt=\"Claude\"> *x*"},{"number":8,"url":"https://api.github.com/repos/o/r/issues/8","repository_url":"https://api.github.com/repos/o/r","user":{"login":"me"},"body":"a PR the user wrote"}]}' ;;
  *is:open*) echo '{"total_count":1,"incomplete_results":false,"items":[{"number":9,"url":"https://api.github.com/repos/o/r/issues/9","repository_url":"https://api.github.com/repos/o/r","user":{"login":"me"},"body":"<img src=\"https://github.com/claude.png\" alt=\"Claude\"> *x*"}]}' ;;
  *search/issues*) cat <<'J'
{"total_count":8,"incomplete_results":false,"items":[{"number":5,"url":"https://api.github.com/repos/o/r/issues/5","repository_url":"https://api.github.com/repos/o/r","user":{"login":"me"},"body":"<img src=\"https://github.com/claude.png\" alt=\"Claude\"> *x*\\nbody"},
{"number":6,"url":"https://api.github.com/repos/o/r/issues/6","repository_url":"https://api.github.com/repos/o/r","user":{"login":"me"},"body":"<img src=\"https://github.com/claude.png\" alt=\"Claude\"> *x*"},
{"number":7,"url":"https://api.github.com/repos/o/r/issues/7","repository_url":"https://api.github.com/repos/o/r","user":{"login":"me"},"body":"<img src=\"https://github.com/claude.png\" alt=\"Claude\"> *x*"},
{"number":8,"url":"https://api.github.com/repos/o/r/issues/8","repository_url":"https://api.github.com/repos/o/r","user":{"login":"me"},"body":"a PR the user wrote"},
{"number":10,"url":"https://api.github.com/repos/o/r/issues/10","repository_url":"https://api.github.com/repos/o/r","user":{"login":"me"},"body":"<img src=\"https://github.com/claude.png\" alt=\"Claude\"> *x*"},
{"number":11,"url":"https://api.github.com/repos/o/r/issues/11","repository_url":"https://api.github.com/repos/o/r","user":{"login":"me"},"body":"<img src=\"https://github.com/claude.png\" alt=\"Claude\"> *x*"},
{"number":12,"url":"https://api.github.com/repos/o/r/issues/12","repository_url":"https://api.github.com/repos/o/r","user":{"login":"me"},"body":"<img src=\"https://github.com/claude.png\" alt=\"Claude\"> *x*"},
{"number":13,"url":"https://api.github.com/repos/o/r/issues/13","repository_url":"https://api.github.com/repos/o/r","user":{"login":"me"},"body":"<img src=\"https://github.com/claude.png\" alt=\"Claude\"> *x*"}]}
J
  ;;
  *mergedBy*n=11*) echo '{"data":{"repository":{"pullRequest":{"state":"MERGED","merged":true,"createdAt":"$C1","mergedAt":"$M11","closedAt":"$M11","author":{"login":"me"},"mergedBy":{"login":"me"},"timelineItems":{"nodes":[]},"reviews":{"nodes":[{"author":{"login":"me"},"authorAssociation":"MEMBER","state":"COMMENTED","submittedAt":"$C1","comments":{"totalCount":0}}]},"commits":{"nodes":[]}}}}}' ;;
  *n=12*) echo '{"data":{"repository":{"pullRequest":{"state":"MERGED","merged":true,"createdAt":"$C1","mergedAt":"$M1","closedAt":"$M1","author":{"login":"me"},"mergedBy":{"login":"boss"},"timelineItems":{"nodes":[]},"reviews":{"nodes":[]},"commits":{"nodes":[]}}}}}' ;;
  *n=13*) echo '{"data":{"repository":{"pullRequest":{"state":"MERGED","merged":true,"createdAt":"$C1","mergedAt":"$M1","closedAt":"$M1","author":{"login":"me"},"mergedBy":{"login":"Agent"},"timelineItems":{"nodes":[]},"reviews":{"nodes":[]},"commits":{"nodes":[]}}}}}' ;;
  *n=10*) echo '{"data":{"repository":{"pullRequest":{"state":"MERGED","merged":true,"createdAt":"$C10","mergedAt":"$M10","closedAt":"$M10","author":{"login":"me"},"timelineItems":{"nodes":[]},"reviews":{"nodes":[{"author":{"login":"boss"},"authorAssociation":"OWNER","state":"APPROVED","submittedAt":"$R10","body":"","url":"u","comments":{"totalCount":0}}]},"comments":{"nodes":[]},"commits":{"nodes":[{"commit":{"committedDate":"$C10","parents":{"totalCount":1}}},{"commit":{"committedDate":"$B10","parents":{"totalCount":2}}}]}}}}}' ;;
  *issues/9/comments*) cat "$T/c9.json" ;;
  *issues/4/comments*) echo '[[{"user":{"login":"boss"},"author_association":"OWNER","created_at":"$C9","body":"Apply https://x/refactor/SKILL.md","html_url":"https://github.com/o/r/pull/4#issuecomment-41"}]]' ;;
  *pulls/7/reviews*) echo '[[{"user":{"login":"boss"},"author_association":"OWNER","submitted_at":"$C3","body":"Do another round of https://x/README.md","html_url":"https://github.com/o/r/pull/7#pullrequestreview-71"}]]' ;;
  *--paginate*) echo '[[]]' ;;
  *n=9*) cat "$T/g9.json" ;;
  *n=5*) echo '{"data":{"repository":{"pullRequest":{"state":"MERGED","merged":true,"createdAt":"$C1","mergedAt":"$M1","author":{"login":"me"},"mergedBy":{"login":"me"},"timelineItems":{"nodes":[]},"reviews":{"nodes":[{"author":{"login":"boss"},"authorAssociation":"OWNER","state":"APPROVED","submittedAt":"$M1","body":"","url":"u","comments":{"totalCount":0}}]},"comments":{"nodes":[]},"commits":{"nodes":[{"commit":{"committedDate":"$C1","parents":{"totalCount":1}}}]}}}}}' ;;
  *n=6*) echo '{"data":{"repository":{"pullRequest":{"state":"MERGED","merged":true,"createdAt":"$C2","mergedAt":"$M2","author":{"login":"me"},"timelineItems":{"nodes":[{"createdAt":"$C2"}]},"reviews":{"nodes":[{"author":{"login":"boss"},"authorAssociation":"MEMBER","state":"CHANGES_REQUESTED","submittedAt":"$R2","body":"","url":"u","comments":{"totalCount":3}},{"author":{"login":"me"},"authorAssociation":"OWNER","state":"COMMENTED","submittedAt":"$R2","body":"","url":"u","comments":{"totalCount":1}}]},"comments":{"nodes":[]},"commits":{"nodes":[{"commit":{"committedDate":"$C2","parents":{"totalCount":1}}},{"commit":{"committedDate":"$M2","parents":{"totalCount":1}}}]}}}}}' ;;
  *n=7*) echo '{"data":{"repository":{"pullRequest":{"state":"MERGED","merged":true,"createdAt":"$C3","mergedAt":"$M3","author":{"login":"me"},"timelineItems":{"nodes":[]},"reviews":{"nodes":[{"author":{"login":"boss"},"authorAssociation":"OWNER","state":"COMMENTED","submittedAt":"$C3","body":"Do another round of https://x/README.md","url":"https://github.com/o/r/pull/7#pullrequestreview-71","comments":{"totalCount":0}}]},"comments":{"nodes":[]},"commits":{"nodes":[]}}}}}' ;;
  *) echo "unexpected gh \$*" >&2; exit 1 ;;
esac
EOF
chmod +x "$T/bin/gh"
# #9 has 101 comments, the maintainer's ask first: GraphQL's comments(last:100) leaves it out, the REST pages hold it; the rest aren't asks
python3 - "$T" "$C9" <<'PY'
import json, sys
T, at = sys.argv[1:]
c = lambda who, assoc, body, url: {"user": {"login": who}, "author_association": assoc, "created_at": at, "body": body, "html_url": url}
cs = [c("boss", "OWNER", "Apply https://x/refactor/SKILL.md", "https://github.com/o/r/pull/9#issuecomment-91"),
      c("boss", "OWNER", "> Apply https://x/refactor/SKILL.md\n\nDone?", "q"), c("eve", "CONTRIBUTOR", "Apply https://x/refactor/SKILL.md", "e"),
      c("boss", "OWNER", '<img src="https://github.com/claude.png" alt="Claude"> apply(app, https://x)', "b"),
      c("boss", "OWNER", "Could this be simpler?\n\n```js\napply(app, mw)\n```", "c"),
      # brillout's words on vikejs/vike: asks without a link (5951977441, 6155983309), and questions about the design that aren't (6120497562, 6419073377)
      c("boss", "OWNER", "Look for opportunities to simplify this PR. List what you considered.", "https://github.com/o/r/pull/9#issuecomment-92"),
      c("boss", "OWNER", "Do one last round of review.", "https://github.com/o/r/pull/9#issuecomment-93"),
      c("boss", "OWNER", "I think it can be simplified? E.g. simply exposing a wrapper as the user's `renderPage()`?", "s"),
      c("boss", "OWNER", "I wonder whether we should have a single manifest, would that simplify this PR?", "w"),
      c("boss", "OWNER", "```\nApply https://x/refactor/SKILL.md\n```", "k"),
      # an ask is put to us (an instruction, a request, under a condition); the writer's own plan isn't: real comments, paired
      c("boss", "OWNER", "Is this PR ready for review/merge? If it is from your perspective, then do one last round of https://x/README.md with an extra focus on simplification.", "https://github.com/o/r/pull/9#issuecomment-94"),  # vike#3594 6125533767
      c("boss", "OWNER", "@Stebalien @magik6k can you do another round of review, and  @vyzo can you rebase?", "https://github.com/o/r/pull/9#issuecomment-95"),  # kubo#4462 363902734
      c("boss", "OWNER", "Could you do one more pass please?", "https://github.com/o/r/pull/9#issuecomment-96"),  # datafusion#24646 5538839111
      c("boss", "OWNER", "I'll address the comments, then do another round of review.", "p1"),  # the plan round 2 found counted
      c("boss", "OWNER", "I will do another round of review.", "p2"),  # iceberg#18062 r4058831255
      c("boss", "OWNER", "Thanks! I added two more inline comments, and then I'll do one more round, then we can move to core review!", "p3"),  # transformers#31059 2141226366
      c("boss", "OWNER", "I'll then do a final review with a view to merge.", "p4"),
      # a colon starts a sentence too, and an ask after it keeps its URL
      c("boss", "OWNER", "One more thing: Do one last round of review.", "https://github.com/o/r/pull/9#issuecomment-97"),
      c("boss", "OWNER", "Apply this: https://gist.github.com/brillout/8bc8e37cdf820f72663c550022a3d156", "https://github.com/o/r/pull/9#issuecomment-98")] + \
     [c("boss", "OWNER", "ok", f"f{n}") for n in range(82)]
json.dump([cs], open(f"{T}/c9.json", "w"))
node = lambda x: {"author": {"login": x["user"]["login"]}, "authorAssociation": x["author_association"], "createdAt": x["created_at"], "body": x["body"], "url": x["html_url"]}
json.dump({"data": {"repository": {"pullRequest": {"state": "OPEN", "merged": False, "createdAt": at, "mergedAt": None, "closedAt": None, "author": {"login": "me"},
           "timelineItems": {"nodes": []}, "reviews": {"nodes": []}, "comments": {"nodes": [node(x) for x in cs[-100:]]}, "commits": {"nodes": []}}}}}, open(f"{T}/g9.json", "w"))
PY
S="$HOME/.mergeworthy/work/steward"; mkdir -p "$S"; echo "$(iso '-5 days') first pass" > "$S/passes.txt"
echo '### FOLLOW-UP o/r#5, #6: 1234567abc by carol changes lines from your PR  at 2026-10-01T00:00:00Z' >> "$W/events.log"
check "owed: a follow-up naming two PRs is listed once, with both" 1 "$(python3 "$R/bin/steward" owed | grep -c $'\tsort\to/r#5, #6 1234567abc')"
echo '1234567 MISS https://x' >> "$W/followups-sorted.txt"
printf '%s\n' '{"type":"user","message":{"role":"user","content":"review https://github.com/o/r/pull/5 and https://github.com/o/r/pull/6"}}' '{"type":"assistant","message":{"usage":{"input_tokens":1000,"output_tokens":0}}}' > "$HOME/.claude/projects/p/tie.jsonl"
out=$(PATH="$T/bin:$PATH" python3 "$R/bin/steward" metrics "$S"); rc=$?
rm "$HOME/.claude/projects/p/tie.jsonl"  # naming #5 and #6 once each, it is neither one's cost
rec() { python3 -c 'import json,sys; r=[json.loads(l) for l in open(sys.argv[1])]; p=[x for x in r if x["pr"]==sys.argv[2]][-1]; print(*(p[k] for k in sys.argv[3:]))' "$S/metrics.jsonl" "$@"; }
check "metrics: exits 0 and records the eight badge PRs (one still open), not the user's own" "0 8" "$rc $(wc -l < "$S/metrics.jsonl")"
check "metrics: a merge with only an approval is first-pass; its tokens (no cache reads) come from the session naming it; its TASTE and the MISS of a follow-up naming it and #6 counted" "merged True 0 0 24.0 150 this 2" "$(rec o/r#5 outcome first_pass change_requests commits_after_review hours_to_merge tokens window followup_miss_taste)"
check "metrics: a change request and a commit after it: not first-pass; the author's own review isn't a maintainer's; its MISS counted" "False 1 1 1 3 None 1" "$(rec o/r#6 first_pass review_rounds change_requests commits_after_review review_comments tokens followup_miss_taste)"
check "metrics: its author merging after a maintainer's approval, or another maintainer merging unreviewed, is accepted; its author merging with only their own review is unknown" "True True None" "$(rec o/r#5 first_pass) $(rec o/r#12 first_pass) $(rec o/r#11 first_pass)"
check "metrics: a PR merged before --since falls in the previous window" "previous" "$(rec o/r#7 window)"
check "metrics: a PR created before --since and merged after it counts in this window; a merge of the base after approval isn't rework" "this True 0" "$(rec o/r#10 window first_pass commits_after_review)"
check "metrics: an open PR is listed apart" "open|Open now: 1" "$(rec o/r#9 window)|$(echo "$out" | grep '^Open now')"
check "metrics: a maintainer's ask for a pass since the last pass is listed, one before it counted, the first of 101 comments too; a direct ask without a link counts; quoted, a non-maintainer's, an agent's, code and a question about the design aren't asks; one on a PR closed before the window counts by its own time; a request or a conditional put to us counts, the writer's own plan doesn't; a colon starts a sentence" \
  "Maintainer asks for a pass we owe since $(iso '-5 days' | cut -c1-10): 9 (1 in the window before)|- $C9 o/r#4 https://github.com/o/r/pull/4#issuecomment-41|- $C9 o/r#9 https://github.com/o/r/pull/9#issuecomment-91|- $C9 o/r#9 https://github.com/o/r/pull/9#issuecomment-92|- $C9 o/r#9 https://github.com/o/r/pull/9#issuecomment-93|- $C9 o/r#9 https://github.com/o/r/pull/9#issuecomment-94|- $C9 o/r#9 https://github.com/o/r/pull/9#issuecomment-95|- $C9 o/r#9 https://github.com/o/r/pull/9#issuecomment-96|- $C9 o/r#9 https://github.com/o/r/pull/9#issuecomment-97|- $C9 o/r#9 https://github.com/o/r/pull/9#issuecomment-98|" "$(echo "$out" | sed -n '/^Maintainer asks/,$p' | tr '\n' '|')"
check "metrics: the side-by-side table, first-pass acceptance per window" "| first-pass acceptance (north star) | 1/1 (100%) | 4/5 (80%) (1 merged by their author) |" "$(echo "$out" | grep 'north star')"
WITHOUT=$(rec o/r#13 first_pass); printf 'AGENT\n\nother\n' > "$HOME/.mergeworthy/own-accounts"
PATH="$T/bin:$PATH" python3 "$R/bin/steward" metrics "$S" >/dev/null
check "metrics: a merge by an account own-accounts lists counts as its author's, in any case; without the file, and for a merger it doesn't list, it is accepted" "True None True" "$WITHOUT $(rec o/r#13 first_pass) $(rec o/r#12 first_pass)"
printf 'boss\n' > "$HOME/.mergeworthy/own-accounts"
PATH="$T/bin:$PATH" python3 "$R/bin/steward" metrics "$S" >/dev/null
check "metrics: a review from an account own-accounts lists accepts nothing" "None" "$(rec o/r#5 first_pass)"
rm "$HOME/.mergeworthy/own-accounts"
check "metrics: a window its authors merged alone has no acceptance to count" "| first-pass acceptance (north star) | 0/0 | 0/0 (1 merged by their author) |" "$(PATH="$T/bin:$PATH" python3 "$R/bin/steward" metrics "$S" --since "$(iso '-2 hours')" | grep 'north star')"

# ---------- metrics: corrections, the human comments and reviews while a PR was open; a badged post and a bot's are none ----------
mkdir -p "$T/cbin" "$T/cs"; CO=$(iso '-3 days'); CA=$(iso '-2 days'); CM=$(iso '-1 days')
BADGED='<img src=\"https://github.com/claude.png\" alt=\"Claude\">'
pr() { echo '{"data":{"repository":{"pullRequest":{"state":"MERGED","merged":true,"createdAt":"'"$CO"'","mergedAt":"'"$CM"'","closedAt":"'"$CM"'","author":{"login":"me"},"mergedBy":{"login":"boss"},"timelineItems":{"nodes":[]},"comments":{"nodes":['"$1"']},"reviews":{"nodes":['"$2"']},"commits":{"nodes":[{"commit":{"committedDate":"'"$CO"'","parents":{"totalCount":1}}}]}}}}}'; }
post() { echo '{"author":{"login":"'"$1"'","__typename":"'"$2"'"},"body":"'"$3"'","createdAt":"'"${4:-$CA}"'"}'; }
review() { echo '{"author":{"login":"'"$1"'","__typename":"User"},"authorAssociation":"OWNER","state":"COMMENTED","body":"","submittedAt":"'"$CA"'","comments":{"totalCount":1,"nodes":['"$2"']}}'; }
pr "$(post boss User 'remove the tests')" '' > "$T/cs/14"
pr "$(post me User "$BADGED *Claude* done"),$(post coderabbitai Bot Walkthrough),$(post 'renovate[bot]' '' Update)" "$(review me "$(post me User "$BADGED fixed")")" > "$T/cs/15"
pr '' "$(review boss "$(post boss User 'rename this')")" > "$T/cs/16"
item() { echo '{"number":'"$1"',"url":"https://api.github.com/repos/o/r/issues/'"$1"'","repository_url":"https://api.github.com/repos/o/r","user":{"login":"me"},"body":"'"$BADGED"' *x*"}'; }
echo '{"total_count":3,"incomplete_results":false,"items":['"$(item 14),$(item 15),$(item 16)"']}' > "$T/cs/search"
cat > "$T/cbin/gh" <<EOF
#!/usr/bin/env bash
case "\$*" in
  "api user") echo '{"login":"me"}' ;;
  *n=14|*n=15|*n=16|*n=18|*n=19) last="\${!#}"; cat "$T/cs/\${last#n=}" ;;
  "auth status --json hosts") [ -e "$T/cs/json" ] && cat "$T/cs/json" || { echo 'unknown flag: --json' >&2; exit 1; } ;;
  "auth status --hostname github.com") [ -e "$T/cs/text" ] && cat "$T/cs/text" >&2 || exit 1 ;;
  *n=17) cat "$T/cs/17" ;;
  *search/issues*author:other*closed*) cat "$T/cs/search17" ;;
  *search/issues*author:me*closed*) cat "$T/cs/search" ;;
  *search/issues*) echo '{"total_count":0,"incomplete_results":false,"items":[]}' ;;
  *) echo "unexpected gh \$*" >&2; exit 1 ;;
esac
EOF
chmod +x "$T/cbin/gh"; S2="$T/s2"; mkdir -p "$S2" "$HOME/.mergeworthy/agy"
printf '%s\n' '{"type":"user","timestamp":"'"$CA"'","promptSource":"typed","message":{"role":"user","content":"fix https://github.com/o/r/pull/14"}}' > "$HOME/.mergeworthy/agy/a14.jsonl"
out=$(PATH="$T/cbin:$PATH" python3 "$R/bin/steward" metrics "$S2" --since "$(iso '-2 days')"); rc=$?; rm -r "$HOME/.mergeworthy/agy"
rec2() { python3 -c 'import json,sys; r=[json.loads(l) for l in open(sys.argv[1])]; p=[x for x in r if x["pr"]==sys.argv[2]][-1]; print(*(p[k] for k in sys.argv[3:]))' "$S2/metrics.jsonl" "$@"; }
check "metrics: a PR whose only human comment asks for a change, or whose review holds only a human's inline comment, has 1 correction and isn't first-pass; badged posts and bots' are no correction" \
  "0|1 False|1 False|0 True" "$rc|$(rec2 o/r#14 corrections first_pass)|$(rec2 o/r#16 corrections first_pass)|$(rec2 o/r#15 corrections first_pass)"
pr '' '{"author":{"login":"boss","__typename":"User"},"authorAssociation":"OWNER","state":"COMMENTED","body":"split this","submittedAt":"'"$CA"'","comments":{"totalCount":0,"nodes":[]}},{"author":{"login":"boss","__typename":"User"},"authorAssociation":"OWNER","state":"APPROVED","body":"  ","submittedAt":"'"$CA"'","comments":{"totalCount":0,"nodes":[]}}' > "$T/cs/17"
echo '{"total_count":1,"incomplete_results":false,"items":[{"number":17,"url":"https://api.github.com/repos/o/r/issues/17","repository_url":"https://api.github.com/repos/o/r","user":{"login":"other"},"body":"no badge"}]}' > "$T/cs/search17"
echo '{"hosts":{"github.com":[{"state":"success","active":true,"login":"me"},{"state":"success","active":false,"login":"other"},{"state":"error","active":false,"login":"gone"}]}}' > "$T/cs/json"
S3="$T/s3"; mkdir -p "$S3"; PATH="$T/cbin:$PATH" python3 "$R/bin/steward" metrics "$S3" --since "$(iso '-2 days')" > /dev/null; rc=$?; rm "$T/cs/json"
printf 'github.com\n  ✓ Logged in to github.com account me (keyring)\n  ✓ Logged in to github.com account other (keyring)\n' > "$T/cs/text"
S4="$T/s4"; mkdir -p "$S4"; PATH="$T/cbin:$PATH" python3 "$R/bin/steward" metrics "$S4" --since "$(iso '-2 days')" > /dev/null; rc="$rc $?"
check "metrics without --author: the PRs of every account gh is logged in to, read from --json or, without it, the text; another account's PR needs no badge" \
  "0 0|4 1|4 1" "$rc|$(wc -l < "$S3/metrics.jsonl") $(grep -c '"o/r#17"' "$S3/metrics.jsonl")|$(wc -l < "$S4/metrics.jsonl") $(grep -c '"o/r#17"' "$S4/metrics.jsonl")"
check "metrics: a review with a body and no inline comment is one correction; a review whose body is only spaces is none" "1 False" "$(python3 -c 'import json,sys; x=[json.loads(l) for l in open(sys.argv[1]) if "o/r#17" in l][-1]; print(x["corrections"], x["first_pass"])' "$S3/metrics.jsonl")"
echo '{"data":{"repository":{"pullRequest":{"state":"MERGED","merged":true,"createdAt":"'"$CO"'","mergedAt":"'"$CM"'","closedAt":"'"$CM"'","author":{"login":"me"},"mergedBy":{"login":"me"},"timelineItems":{"nodes":[{"createdAt":"'"$CA"'"}]},"comments":{"nodes":[]},"reviews":{"nodes":[]},"commits":{"nodes":[{"commit":{"committedDate":"'"$(iso '-60 hours')"'","parents":{"totalCount":1}}},{"commit":{"committedDate":"'"$(iso '-36 hours')"'","parents":{"totalCount":1}}},{"commit":{"committedDate":"'"$(iso '-30 hours')"'","parents":{"totalCount":2}}}]}}}}}' > "$T/cs/18"
echo '{"total_count":1,"incomplete_results":false,"items":['"$(item 18)"']}' > "$T/cs/search"
PATH="$T/cbin:$PATH" python3 "$R/bin/steward" metrics "$S2" --author me --since "$(iso '-2 days')" > /dev/null
check "metrics: a commit after the PR was marked ready is rework, with no review or comment and its author merging; one before it and a merge of the base after it aren't" "False 1 0" "$(rec2 o/r#18 first_pass commits_after_ready commits_after_review)"
pr "$(post boss User 'remove the tests'),$(post boss User 'closing, too broad' "$CM"),$(post boss User 'Released in 1.2.3' "$(iso '-23 hours')")" '' > "$T/cs/19"
echo '{"total_count":1,"incomplete_results":false,"items":['"$(item 19)"']}' > "$T/cs/search"
PATH="$T/cbin:$PATH" python3 "$R/bin/steward" metrics "$S2" --author me --since "$(iso '-2 days')" > /dev/null
check "metrics: a comment before a PR settled, or in the same second, is a correction; one after it isn't" 2 "$(rec2 o/r#19 corrections)"
check "metrics: a PR only an Antigravity session names, which records no usage, has unknown tokens but its turns" "None 1" "$(rec2 o/r#14 tokens turns)"
check "metrics: the per-PR table shows each PR's corrections" "| o/r#14 | merged | 0 | 0 | 1 |" "$(echo "$out" | grep -o '^| o/r#14 | [^|]* | [^|]* | [^|]* | [^|]* |')"
check "metrics: the summary counts corrections per merged PR" "| corrections per merged PR | - | 0.7 |" "$(echo "$out" | grep 'corrections per merged')"

check "sessions <folder>: the window starts at the folder's last pass" 2 "$(python3 "$R/bin/steward" sessions "$S" | grep -c "^~")"
touch -d '-1 minute' "$HOME/.claude/projects/p/s1.jsonl" "$HOME/.codex/sessions/2026/c1.jsonl"  # written before the pass's first read (metrics above)
PATH="$T/bin:$PATH" python3 "$R/bin/steward" done "$S" 2 replies, 1 PR
check "done: the pass's first read and summary end passes.txt, and the next window starts there" "2 replies, 1 PR|0" "$(tail -1 "$S/passes.txt" | cut -d' ' -f2-)|$(python3 "$R/bin/steward" sessions "$S" | grep -c "^~")"
printf '%s\n' '{"type":"user","timestamp":"'"$(iso now)"'","message":{"role":"user","content":"why did you remove the radar?"}}' > "$HOME/.claude/projects/p/s2.jsonl"
sleep 1; PATH="$T/bin:$PATH" python3 "$R/bin/steward" done "$S" 1 reply  # the sessions call above was this pass's first read
check "done: an owner turn typed after the pass's first read, before done, is in the next pass's window" 1 "$(python3 "$R/bin/steward" sessions "$S" | grep -c 's2.jsonl:1'$'\t''correction')"
ST=$(cat "$S/pass-read"); PATH="$T/bin:$PATH" python3 "$R/bin/steward" done "$S" $'merged two PRs\nreviewed one'  # the check above was this pass's first read
check "done: a two-line summary is written on one line, so the stamped time stays the next window's start" "1|$ST merged two PRs reviewed one" "$(python3 "$R/bin/steward" sessions "$S" | grep -c "^# feedback memory written since $ST:")|$(tail -1 "$S/passes.txt")"
# round: gh-watch-start --round on the folder with each open PR of yours (steward_line adds the mergeworthy repo for a declared folder)
SB="$T/sbin"; mkdir -p "$SB" "$T/hooks"; cp "$R/bin/steward" "$SB/"; cp "$R/hooks/gh_common.py" "$R/hooks/agy.py" "$R/hooks/steward.py" "$R/hooks/t3_tasks.py" "$R/hooks/t3_wake.py" "$R/hooks/session_catalog.py" "$R/hooks/ledger.py" "$R/hooks/testpaths.py" "$R/hooks/work_folder.py" "$R/hooks/main_too.py" "$T/hooks/"; printf '#!/bin/sh
echo "$@" > "%s/args"
' "$T" > "$SB/gh-watch-start"; chmod +x "$SB/gh-watch-start"
printf '#!/bin/sh
echo %s
' "'[{\"repository\":{\"nameWithOwner\":\"o/r\"},\"number\":5,\"body\":\"<img src=x alt=\\\"Claude\\\"> *y*\"},{\"repository\":{\"nameWithOwner\":\"x/y\"},\"number\":9,\"body\":\"<img src=x alt=\\\"Codex\\\"> *y*\"},{\"repository\":{\"nameWithOwner\":\"u/v\"},\"number\":3,\"body\":\"a PR the user wrote\"}]'" > "$T/bin/gh"
PATH="$T/bin:$PATH" python3 "$SB/steward" round "$S"
check "round: one watcher round on the folder with each open PR an agent wrote, not the user's own; mergeworthy covered for its rule PRs, not watched whole" "--round $(readlink -f "$S") nitedani/mergeworthy o/r 5 x/y 9" "$(cat "$T/args")"
# round, end to end in the declared steward's folder with no watcher state yet: the PRs' old comments, red CI and a wait ping due, and an issue opened in
# the mergeworthy repo half an hour before, are where it starts, not owed, also on the retry of a first round cut short by a failed call; a comment posted
# or a maintainer's review submitted after it is, in the retry and in later rounds alike, as is the red CI of a PR the rounds after it read first
F="$T/first"; mkdir -p "$T/stub" "$F"
cat > "$T/stub/gh" <<'EOF'
#!/usr/bin/env python3
import datetime, json, os, re, sys
a, d = sys.argv[1:], os.path.dirname(os.path.realpath(__file__))
open(os.path.join(d, 'calls'), 'a').write(' '.join(a) + '\n')
at = lambda days: datetime.datetime.fromtimestamp(int(open(os.path.join(d, 'now')).read()) - days * 86400, datetime.timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
def c(i, who, days, body):
    return {'id': i, 'databaseId': i, 'user': {'login': who}, 'author': {'login': who}, 'author_association': 'OWNER' if who == 'boss' else 'NONE',
            'updated_at': at(days), 'createdAt': at(days), 'html_url': f'https://github.com/o/r/pull/5#issuecomment-{i}', 'url': f'https://github.com/o/r/pull/5#issuecomment-{i}', 'body': body}
comments = {5: [c(501, 'boss', 3, 'Is this still needed?'), {**c(601, 'me', 2, '<img src="https://github.com/claude.png" alt="Claude"> *Claude* Yes: see the test.'), 'reactions': {'-1': 1}}],
            6: [c(701, 'boss', 4, 'And here?')]}
def review(i, at_, state, body):
    return {'id': i, 'user': {'login': 'boss'}, 'author_association': 'OWNER', 'submitted_at': at_, 'state': state, 'body': body, 'html_url': f'https://github.com/o/r/pull/5#pullrequestreview-{i}'}
reviews = [review(801, at(3 / 1440), 'CHANGES_REQUESTED', 'An already addressed finding')]
reviews += [review(802, at((int(open(os.path.join(d, 'now')).read()) - int(open(os.path.join(d, 'new6')).read())) / 86400), 'COMMENTED', 'A new finding')] if os.path.exists(os.path.join(d, 'new6')) else []
comments[6] += [c(702, 'boss', (int(open(os.path.join(d, 'now')).read()) - int(open(os.path.join(d, 'new6')).read())) / 86400, 'Still there?')] if os.path.exists(os.path.join(d, 'new6')) else []
comments[5] += [c(502, 'boss', 0, 'One more thing?')] if os.path.exists(os.path.join(d, 'later')) else []
def num(x):  # the PR a call is about: its REST path or its GraphQL variable
    m = re.fullmatch(r'repos/o/r/(?:issues|pulls)/(\d+)(?:/.*)?|n=(\d+)', x.split('?')[0])
    return m and int(m[1] or m[2])
pr = int(a[2]) if a[:2] == ['pr', 'checks'] else next(filter(None, map(num, a)), None)
if a[:2] == ['search', 'prs']:
    print(json.dumps([{'repository': {'nameWithOwner': 'o/r'}, 'number': n, 'body': '<img src=x alt="Claude"> *y*'} for n in (5, 6, 7)[:3 if os.path.exists(os.path.join(d, 'later')) else 2]]))
elif pr == 6 and os.path.exists(os.path.join(d, 'fail')):
    print('HTTP/2.0 500 Internal Server Error\n\n{}'); sys.exit(1)
elif a[:2] == ['pr', 'checks']:
    print('test\tfail\t1m\thttps://x'); sys.exit(1)
elif a[:1] == ['api']:
    path = a[-1].split('?')[0]  # every answer holds all of a list, as GitHub's rounded `since` does
    body = ({'data': {'repository': {'issueOrPullRequest': {'state': 'OPEN', 'comments': {'nodes': comments.get(pr, [])[-2:]}, 'participants': {'nodes': [{'login': 'boss'}, {'login': 'me'}]}, 'timelineItems': {'nodes': []}}}}} if path == 'graphql'
            else {'user': {'login': 'me'}, 'pull_request': {}, 'number': pr, 'updated_at': at(0), 'reactions': {}} if path == f'repos/o/r/issues/{pr}'
            else {'head': {'sha': f'abcdef1234{pr}'}, 'state': 'open', 'merged': False, 'mergeable_state': 'clean', 'updated_at': at(0)} if path == f'repos/o/r/pulls/{pr}'
            else [{'id': 40, 'number': 40, 'user': {'login': 'eve'}, 'title': 'An idea', 'body': '', 'html_url': 'https://github.com/nitedani/mergeworthy/issues/40',
                   'created_at': at(1 / 48), 'updated_at': at(1 / 48)}] if path == 'repos/nitedani/mergeworthy/issues'
            else comments.get(pr, []) if path == f'repos/o/r/issues/{pr}/comments' else reviews if path == 'repos/o/r/pulls/5/reviews' else {'items': []} if path == 'search/issues' else [{'id': 9, 'user': {'login': 'boss'}, 'content': '-1', 'created_at': at(1)}] if path == 'repos/o/r/issues/comments/601/reactions'
            else {'permission': 'admin'} if path.endswith('/permission') else {} if path.endswith('/reactions') else [])
    print('HTTP/2.0 200 OK\n\n' + json.dumps(body))
EOF
chmod +x "$T/stub/gh"; date -u +%s > "$T/stub/now"; : > "$T/stub/fail"; echo "$F tid" > "$HOME/.mergeworthy/steward"
python3 -c 'import hashlib, sys; print(hashlib.sha256(sys.argv[1].encode()).hexdigest())' '<img src="https://github.com/claude.png" alt="Claude"> *Claude* Yes: see the test.' > "$HOME/.claude/gated-posts.txt"
sround() { env -u CLAUDE_CODE_SESSION_ID PATH="$T/stub:$PATH" GH_HOST=github.com GH_WATCH_ME=me python3 "$R/bin/steward" round "${1:-$F}" 2>&1; }
sround > /dev/null; rc=$?; rm "$T/stub/fail"; echo $(( $(date -u +%s) + 1 )) > "$T/stub/new6"; sround > /dev/null; rc="$rc $?"
check "round in the steward's folder with no watcher state, cut short by a failed call, then retried: exits 1 then 0, each saying where it starts; only the comment and review posted after its start are reported, the review sent for sorting, not the old comments, review, red CI, wait ping or 👎; the open mergeworthy issue, though older, is (the steward's queue); nothing owed or reacted to" \
  "1 0 2|### NEW ISSUE nitedani/mergeworthy#40 by eve|### o/r#5 review 802 by boss|### MAINTAINER REVIEW o/r#5: https://github.com/o/r/pull/5#pullrequestreview-802 by|### o/r#6 comment 702 by boss|none 0" \
  "$rc $(grep -c '^note: rounds in .* start at .*, its first; until one completes, nothing older is recorded as owed or as an event$' "$F/events.log")|$(grep '^###' "$F/events.log" | cut -d' ' -f1-6 | tr '\n' '|')$([ -e "$F/replies-owed.md" ] && echo owed || echo none) $(grep -c ' -X POST .*reactions' "$T/stub/calls")"
n=$(wc -l < "$F/events.log"); sround > /dev/null; : > "$T/stub/later"; sround > /dev/null
check "round: the rounds after it report only what is new since: the later comment, not owed nor reacted to, and the red CI of a PR opened since" \
  "### o/r#5 comment 502 by boss|### CI o/r#7: red=['test']: fix it,|none 0" \
  "$(tail -n +$((n + 1)) "$F/events.log" | grep '^###' | cut -d' ' -f1-6 | tr '\n' '|')$([ -e "$F/replies-owed.md" ] && echo owed || echo none) $(grep -c ' -X POST .*reactions' "$T/stub/calls")"
rm "$HOME/.mergeworthy/steward"
G="$T/daemoned"; mkdir -p "$G"; echo '{"since": "2026-01-01T00:00:00Z", "seen": {}, "prs": {}, "ci": {}, "is_pr": {}}' > "$G/gh-watch-state.json"; sround "$G" > /dev/null
check "round in a folder whose daemon ran but no round did, not the steward's: it reports, owes and reacts as the daemon would" "0 1 1 1" "$(grep -c '^note: rounds' "$G/events.log") $(grep -c '^### o/r#5 comment 501 ' "$G/events.log") $(grep -c 'o/r#5 comment 501 by boss' "$G/replies-owed.md") $(grep -c ' -X POST .*comments/501/reactions' "$T/stub/calls")"
# ---------- shipped: each review ledger written in the window, here and on the peer hosts, with its fixed, declined and listed findings ----------
L="$HOME/.mergeworthy/work/a"; mkdir -p "$L/drafts/7" "$T/sshbin"
printf 'https://github.com/o/r/pull/7\nR1.1 blocker fixed in abc1234\nR1.2 should fixed in abc1234\nRound: 2\n' > "$L/drafts/7/loopb.ledger.md"
printf 'R1.1 should fixed in abc1234\nR1.2 should declined: contrived\nRound: 2\n' > "$L/fresh.ledger.md"
printf 'R1.1 should fixed in abc1234\nR1.2 nit listed: the PR body\n' > "$L/drafts/listed.ledger.md"
printf 'R1.1 blocker fixed in abc1234\nRound: 2\n' > "$L/drafts/one.ledger.md"
printf 'R1.1 blocker fixed in abc1234\nR1.2 should fixed in abc1234\n' > "$L/drafts/old.ledger.md"; touch -d '-2 days' "$L/drafts/old.ledger.md"
printf '#!/bin/sh\necho "$@" > %s/ssh-args\nprintf "~/.mergeworthy/work/z/x.ledger.md\\t3\\t0\\t0\\t\\taccepted-all\\n"\n' "$T" > "$T/sshbin/ssh"; chmod +x "$T/sshbin/ssh"
echo peer > "$HOME/.mergeworthy/steward-hosts"; day=$(iso '-1 day')
out=$(PATH="$T/sshbin:$PATH" python3 "$R/bin/steward" shipped --since "$day"); h=$(hostname)
check "shipped: each ledger written in the window with its fixed, declined and listed counts and the PRs it links, else its fix commits; 2+ findings all fixed in commits is accepted-all; an older one is left out" \
  "$h:~/.mergeworthy/work/a/drafts/7/loopb.ledger.md	2	0	0	o/r#7	accepted-all|$h:~/.mergeworthy/work/a/drafts/listed.ledger.md	1	0	1	abc1234|$h:~/.mergeworthy/work/a/drafts/one.ledger.md	1	0	0	abc1234|$h:~/.mergeworthy/work/a/fresh.ledger.md	1	1	0	abc1234" \
  "$(echo "$out" | grep "^$h:" | tr '\n' '|' | sed 's/|$//')"
check "shipped: each peer host's ledgers come over ssh, read there with --local-only in the same window, prefixed with the host; --local-only reads no peer and names no host" \
  "peer:~/.mergeworthy/work/z/x.ledger.md	3	0	0		accepted-all|peer ~/.mergeworthy/current/bin/steward shipped --local-only --since $day|0 4" \
  "$(echo "$out" | grep '^peer:')|$(sed 's/^.* peer /peer /' "$T/ssh-args")|$(PATH="$T/sshbin:$PATH" python3 "$R/bin/steward" shipped --local-only --since "$day" | grep -c -e peer -e "^$h:") $(python3 "$R/bin/steward" shipped --local-only --since "$day" | grep -c '^~/')"
rm "$HOME/.mergeworthy/steward-hosts"
C="$HOME/.mergeworthy/work/c"; mkdir -p "$C/drafts"
printf 'R1.1 should disputed: still checking\nR1.2 should disputed: waiting for review\n' > "$C/drafts/disputed.ledger.md"
printf 'R1.1 should fixed in abc1234\nR1.2 should disputed: waiting for review\n' > "$C/drafts/half.ledger.md"
out=$(python3 "$R/bin/steward" shipped --local-only --since "$day")
rows() { echo "$out" | grep -F "/work/$1/" | tr '\n' '|' | sed 's/|$//'; }
check "shipped: a ledger with a finding not fixed, disputed mid-round, isn't accepted-all" \
  "~/.mergeworthy/work/c/drafts/disputed.ledger.md	0	0	0	|~/.mergeworthy/work/c/drafts/half.ledger.md	1	0	0	abc1234" "$(rows c)"
printf 'R1.1 should fixed in abc1234: one\nR1.2 should fixed in def5678: two\n' > "$C/drafts/verify-x.ledger.md"
printf 'R1.1 should fixed in r2\nR1.2 should fixed in r2\n' > "$C/drafts/pr-body.ledger.md"
printf 'R1.1 should fixed in abc1234: code\nR1.2 should fixed in pr-body.md: body\n' > "$C/drafts/fresh-x.ledger.md"
out=$(python3 "$R/bin/steward" shipped --local-only --since "$day")
check "shipped: a ledger linking no PR names the commits its findings were fixed in, a body fix beside them too; a post's ledger, fixed in later rounds, names none and is no accepted-all" \
  "~/.mergeworthy/work/c/drafts/disputed.ledger.md	0	0	0	|~/.mergeworthy/work/c/drafts/fresh-x.ledger.md	2	0	0	abc1234	accepted-all|~/.mergeworthy/work/c/drafts/half.ledger.md	1	0	0	abc1234|~/.mergeworthy/work/c/drafts/pr-body.ledger.md	2	0	0	|~/.mergeworthy/work/c/drafts/verify-x.ledger.md	2	0	0	abc1234 def5678	accepted-all" "$(rows c)"
mkdir -p "$T/oldbin" "$T/downbin"
printf '#!/bin/sh\necho "steward round <folder> | owed | sessions" >&2\necho "  more usage" >&2\nexit 1\n' > "$T/oldbin/ssh"; printf '#!/bin/sh\necho "ssh: connect to host peer port 22: Connection refused" >&2\nexit 255\n' > "$T/downbin/ssh"; chmod +x "$T/oldbin/ssh" "$T/downbin/ssh"
check "shipped: a reachable peer whose steward fails says so with its exit code and first error line; one ssh can't reach is unreachable" \
  "# peer host peer: steward shipped failed (exit 1): steward round <folder> | owed | sessions|# peer host peer unreachable: ssh: connect to host peer port 22: Connection refused" \
  "$(PATH="$T/oldbin:$PATH" python3 "$R/bin/steward" shipped --host peer --since "$day" | grep '^# peer host peer[: ]' | grep -v '^# peer host peer (exit')|$(PATH="$T/downbin:$PATH" python3 "$R/bin/steward" shipped --host peer --since "$day" | grep '^# peer host peer[: ]' | grep -v '^# peer host peer (exit')"
# ---------- fired: failclosed logs each block once a day by the line that wrote it; `steward fired` reads that log against the hooks ----------
guard() { printf '{"tool_name":"Bash","tool_input":{"command":"%s"},"cwd":"%s"}' "$1" "$T" | bash "$R/hooks/run" pre-bash-guard.py; }
gate='block(f"no gate record for {p}: run post-lint'; changed='block(f"{p} changed after its gate'; LOG="$HOME/.mergeworthy/hooks-fired.log"
guard "gh api -X POST repos/o/r/releases -F body=@$T/a.md" 2>"$T/err"; rc=$?; guard "gh api -X POST repos/o/r/releases -F body=@$T/b.md" 2>/dev/null; guard ls
check "a block keeps its exit code and message and is logged once a day by the line that wrote it, whichever draft it names; a pass isn't logged" \
  "2|1|1|1" "$rc|$(grep -c "no gate record for $T/a.md" "$T/err")|$(wc -l < "$LOG")|$(grep -cF "$(date -u +%F) pre-bash-guard.py $gate" "$LOG")"
echo x > "$T/c.md"; echo 0 > "$T/c.md.gate"; guard "gh api -X POST repos/o/r/releases -F body=@$T/c.md" 2>/dev/null
check "another check of the same hook is its own line" "2|1" "$(wc -l < "$LOG")|$(grep -cF "pre-bash-guard.py $changed" "$LOG")"
HOME="$T/nohome" guard "gh api -X POST repos/o/r/releases -F body=@$T/a.md" 2>"$T/err2"; rc=$?
check "without ~/.mergeworthy: the block's message alone, its exit code kept, nothing created" "1|2|no" "$(wc -l < "$T/err2")|$rc|$([ -e "$T/nohome" ] && echo yes || echo no)"
check "fired: a log younger than 60 days names no candidate" 1 "$(python3 "$R/bin/steward" fired | grep -c '^# no removal candidate yet')"
grep -F "$gate" "$LOG" | sed 's/^[0-9-]*/2026-01-01/' >> "$LOG"
out=$(python3 "$R/bin/steward" fired)
check "fired: each check with its last day and the days it blocked, the log's start" "1 1 1" \
  "$(echo "$out" | grep -cF "$(date -u +%F)"$'\t2 days\tpre-bash-guard.py\t'"$gate") $(echo "$out" | grep -cF "$(date -u +%F)"$'\t1 days\tpre-bash-guard.py\t'"$changed") $(echo "$out" | grep -c '^# the log starts 2026-01-01')"
check "fired: once the log is 60 days old, a check with no block since is a candidate; one that blocked, and a hook that never blocks, aren't" "1 0 0" \
  "$(echo "$out" | grep -cE $'^pre-bash-guard.py:[0-9]+\tblock\\(f"relative draft path') $(echo "$out" | grep -E $'^pre-bash-guard.py:[0-9]+\t' | grep -cF -e "$gate" -e "$changed" -e '{msg}') $(echo "$out" | grep -cE '^session-memory')"
echo "failures: $fails"
rm -rf "$T"
[ "$fails" -eq 0 ]
