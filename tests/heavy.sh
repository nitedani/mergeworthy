#!/bin/bash
# bin/heavy: admission on faked readings of a 40 GB machine, in real systemd scopes. The largest run allocates 600 MB.
# Its files are on disk: in a /tmp in memory they would be booked, not file cache.
# Each case has its own state and slice, so the cases run at once and neither see nor hold up the machine's own heavy runs.
R=$(readlink -f "${1:-$(dirname "$0")/..}"); H=$R/bin/heavy
if ! systemctl --user show-environment >/dev/null 2>&1; then echo "heavy: no systemd user manager, skipped"; exit 0; fi
T=$(mktemp -d -p /var/tmp); trap 'systemctl --user stop "app-t3code-agents-heavy-test$$x*.slice"; rm -rf "$T"' EXIT
mkdir "$T/bin"; ln -s "$(PATH=$(getconf PATH) type -P systemd-run)" "$T/bin/systemd-run"; export PATH="$T/bin:$PATH"  # run under heavy, this suite would find the refusing one
G=$((1<<30))
cat > "$T/bin/job" <<'EOS'
#!/bin/sh
# job <name>: logs its start, ends once <name>.go exists (or the suite removed the folder), logs its end
echo "start $1" >> "$C/log"; until [ -e "$C/$1.go" ] || [ ! -d "$C" ]; do sleep 0.05; done; echo "end $1" >> "$C/log"
EOS
chmod +x "$T/bin/job"

check() { echo "$1: $3 (want $2)"; [ "$2" = "$3" ] || echo "$1" >> "$T/failed"; }
until_true() { for _ in $(seq 100); do "$@" && return; sleep 0.1; done; echo "timed out: $*" >> "$T/failed"; return 1; }
ended() { until_true eval '[ -z "$(jobs -r)" ]' || kill -9 $(jobs -p); }  # every run of the case; one that never starts is a failure, not a hang
logged() { grep -qx "$1" "$C/log"; }
waiting() { grep -q 'waiting for memory' "$C/$1.err"; }
readings() { # readings <available GB> <agents slice: used GB> <its cache GB>
  printf 'MemTotal: %d kB\nMemAvailable: %d kB\n' $((40<<20)) $(($1<<20)) > "$C/meminfo"
  echo $((36*G)) > "$C/agents/memory.max"; echo $(($2*G)) > "$C/agents/memory.current"
  printf 'active_file %d\ninactive_file %d\n' $(($3*G)) 0 > "$C/agents/memory.stat"; }
start() { local n=$1; shift; "$H" "${@:-job}" "$n" 2> "$C/$n.err" & }  # start <name> [<command>]: the job in the background
names() { echo "$XDG_CACHE_HOME/mergeworthy/heavy/names"; }
peaks() { [ -n "$(ls "$(names)" 2>/dev/null)" ] && awk '/^[0-9]+$/{$0=int($0/1048576)} {print}' "$(names)"/* | paste -sd' '; }
between() { [ "${1:-0}" -ge "$2" ] && [ "$1" -le "$3" ] && echo yes || echo "no: $1"; }
measured() { # measured <name> <peak in GB, or alone>: a run of the job, its stored peak replaced
  local f; touch "$C/$1.go"; "$H" job "$1"; rm "$C/$1.go"; f=$(ls -t "$(names)" | head -1); [ "$2" = alone ] || set -- "$1" $(($2*G)); echo "$2" > "$(names)/$f"; sleep 0.02; : > "$C/log"; }
bookings() { systemctl --user show 'heavy-*.scope' -p Slice,Description | grep -A1 -B1 -F "Slice=$MERGEWORTHY_HEAVY_SLICE" | sed -n 's/^Description=heavy booking=//p' | sort -n | paste -sd' '; }

case_placement() {
  local out; out=$("$H" cat /proc/self/cgroup)
  check "a run sits in the heavy slice inside T3's agents slice" 1 "$(grep -c '/app-t3code.slice/app-t3code-agents.slice/app-t3code-agents-heavy.slice/.*/heavy-[0-9a-f]*-[0-9]*\.scope$' <<<"$out")"
  "$H" sh -c 'exit 7'; check "the command's exit status comes back" 7 $?
  "$H" sh -c 'kill -9 $$' 2>/dev/null; check "a killed command's status is the shell's" 137 $?
  "$H" no-such-command 2>/dev/null; check "a command that doesn't exist" 127 $?
  check "the caller's stdin and descriptors reach the command" "in three" "$(echo in | "$H" bash -c 'read -r a; read -r -u 3 b; echo "$a $b"' 3<<<three)"
  check "a run's own systemd-run is refused, from a script too" "2 2" "$("$H" systemd-run --user --scope true 2>/dev/null; echo $?) $("$H" bash -c 'sh -c "systemd-run --user --scope true"' 2>/dev/null; echo $?)"
  check "systemd-run around heavy lands in the heavy slice" 1 "$(systemd-run --user --scope --quiet "$H" cat /proc/self/cgroup | grep -c app-t3code-agents-heavy.slice)"
  check "what a run starts carries no mark for the test-runner shims" "unset" "$(MERGEWORTHY_HEAVY=1 "$H" sh -c 'echo ${MERGEWORTHY_HEAVY-unset}')"
}
case_no_agents_slice() {
  export MERGEWORTHY_AGENTS_CGROUP=$C/none
  check "without T3's agents slice the command runs directly, with its own status, and nothing is stored" "0 5 " \
    "$("$H" sh -c 'grep -c "/$MERGEWORTHY_HEAVY_SLICE/" /proc/self/cgroup; exit 5' | paste -sd' ') $("$H" sh -c 'exit 5'; echo $?) $(peaks)"
}
case_two_starters() {
  measured A 15; measured B 15; start A; start B
  until_true eval 'waiting A || waiting B'; check "two starters on one reading: one starts" 1 "$(grep -c start "$C/log")"
  touch "$C/A.go" "$C/B.go"; ended; check "... and the other once it ended" "start end start end" "$(cut -d' ' -f1 "$C/log" | paste -sd' ')"
}
case_dead_waiter() {
  measured A 15; measured B 15; measured C 15; start A; until_true logged "start A"
  start B; local b=$!; until_true waiting B; start C; until_true waiting C; kill -9 $b
  touch "$C/A.go" "$C/C.go"; ended; check "a waiter killed with -9 holds up nobody" "start A end A start C end C" "$(paste -sd' ' "$C/log")"
}
case_arrival_order() {
  measured A 15; measured B 15; measured S 1; start A; until_true logged "start A"
  start B; until_true waiting B; start S; until_true waiting S
  check "a small run that would fit waits behind a large one that came first" "start A" "$(paste -sd' ' "$C/log")"
  touch "$C/A.go" "$C/B.go" "$C/S.go"; ended
}
case_bigger_than_machine() {
  measured S 1; measured BIG 100; start S; until_true logged "start S"; start BIG; until_true waiting BIG
  touch "$C/S.go" "$C/BIG.go"; ended; check "a run bigger than the machine waits for the others, then runs alone" "start S end S start BIG end BIG" "$(paste -sd' ' "$C/log")"
}
case_bookings() {
  measured S 10; start NEW; until_true logged "start NEW"; start S; until_true logged "start S"
  check "bookings: a measured name's peak plus a fifth, a quarter of the machine for a new one" "$((10*G)) $((12*G))" "$(bookings)"
  start NEW2; until_true waiting NEW2; check "... and a third that no longer fits waits" "start NEW start S" "$(paste -sd' ' "$C/log")"
  touch "$C/NEW.go" "$C/S.go" "$C/NEW2.go"; ended
}
case_cache_is_room() {
  readings 30 34 30; measured S 5; measured B 15; start S; until_true logged "start S"; start B
  until_true logged "start B"; check "file cache in the agents slice is room" "start S start B" "$(paste -sd' ' "$C/log")"
  touch "$C/S.go" "$C/B.go"; ended
}
case_unreadable_booking() {
  measured S 1; systemd-run --user --scope --quiet --slice="$MERGEWORTHY_HEAVY_SLICE" --unit="heavy-unreadable-$$.scope" --description=$'two\nlines' "$T/bin/job" X &
  until_true logged "start X"; start S; until_true waiting S; check "a heavy scope whose booking can't be read counts as everything" "start X" "$(paste -sd' ' "$C/log")"
  touch "$C/X.go" "$C/S.go"; ended
}
case_killed_heavy() {
  start A; local h=$!; until_true logged "start A"; kill -9 $h; wait 2>/dev/null
  until_true eval '[ -z "$(bookings)" ]'; check "kill -9 of heavy ends its run" "" "$(bookings)"
  "$H" sh -c 'sleep 300 & echo $! > "$C/left"'; local left; left=$(cat "$C/left")
  # the killed process stays a zombie until systemd --user, its new parent, reaps it, which lags under load
  dead() { ! kill -0 "$left" 2>/dev/null || grep -q ') Z ' "/proc/$left/stat" 2>/dev/null; }
  until_true dead; check "what a command leaves running is killed when it ends" yes "$(dead && echo yes)"
}
case_nested() {
  touch "$C/IN.go"; check "a heavy inside a heavy run runs at once in the same scope" "start IN end IN 1" \
    "$(timeout 20 "$H" sh -c '"$0" job IN; "$0" cat /proc/self/cgroup > "$C/in"; cat /proc/self/cgroup > "$C/out"' "$H"; paste -sd' ' "$C/log") $(cat "$C/in" "$C/out" | uniq | wc -l)"
}
case_shims() {
  mkdir "$C/links" "$C/real"; local a n out=
  for n in pnpm vitest; do ln -s "$R/shims/test-runner" "$C/links/$n"; printf '#!/bin/sh\necho "$(grep -c /$MERGEWORTHY_HEAVY_SLICE/ /proc/self/cgroup) ${0##*/} $*"; exit 4\n' > "$C/real/$n"; chmod +x "$C/real/$n"; done
  export PATH="$C/links:$C/real:$PATH"
  for a in 'vitest run' 'pnpm test' 'pnpm exec vitest run --shard=1/2' 'pnpm --dir . exec playwright test' 'pnpm run test:e2e' 'pnpm run build' 'pnpm add -D vitest' 'pnpm list vitest'; do out="$out$(MERGEWORTHY_HEAVY=1 timeout 10 $a), "; done
  check "in a marked session test runs go through heavy, other pnpm commands don't" "1 vitest run, 1 pnpm test, 1 pnpm exec vitest run --shard=1/2, 1 pnpm --dir . exec playwright test, 1 pnpm run test:e2e, 0 pnpm run build, 0 pnpm add -D vitest, 0 pnpm list vitest, " "$out"
  echo 'pnpm exec vitest run "$1"' > "$C/half.sh"; check "... from a script too, with the tool's own status" "1 pnpm exec vitest run a b 4" "$(MERGEWORTHY_HEAVY=1 timeout 10 bash "$C/half.sh" 'a b') $?"
  check "an unmarked session runs the real tool" "0 pnpm test 4" "$(timeout 10 pnpm test) $?"
  rm "$C/real/vitest"; check "a tool only the link provides isn't found" 127 "$(timeout 10 vitest run 2>/dev/null; echo $?)"
}
case_unit() {
  mkdir "$C/bin"; ln -s "$H" "$C/bin/heavy"; printf '#!/bin/sh\necho "$(grep -c /$MERGEWORTHY_HEAVY_SLICE/ /proc/self/cgroup) $*"\n' > "$C/bin/vitest"
  printf '#!/bin/sh\nexec "%s" -E XDG_CACHE_HOME -E MERGEWORTHY_MEMINFO -E MERGEWORTHY_AGENTS_CGROUP -E MERGEWORTHY_HEAVY_SLICE "$@"\n' "$T/bin/systemd-run" > "$C/bin/systemd-run"
  chmod +x "$C/bin/vitest" "$C/bin/systemd-run"; export PATH="$C/bin:$PATH"
  check "a unit given the caller's PATH runs a tool only that has, counted" "1 run" "$(timeout 20 systemd-run --user -E PATH --quiet --wait --pipe heavy vitest run 2>&1)"
  mkdir "$C/links"; ln -s "$R/shims/test-runner" "$C/links/vitest"; echo 'vitest run "$1"' > "$C/half.sh"
  check "... and one given the mark too counts a test run in a script file" "1 run a b" \
    "$(PATH="$C/links:$PATH" MERGEWORTHY_HEAVY=1 timeout 20 systemd-run --user -E PATH -E MERGEWORTHY_HEAVY --quiet --wait --pipe bash "$C/half.sh" 'a b' 2>&1)"
}
grow() { echo "$1 $2" > "$C/grow"; "$H" sh -c 'read -r mb rc < "$C/grow"; python3 -c "b = bytearray(b\"x\") * ($mb << 20)"; exit $rc'; }  # one name whose size and status vary
case_failed_runs() {
  grow 1 1; check "a new name's failed run stores nothing" "" "$(peaks)"
  grow 200 0; for _ in 1 2 3 4 5 6; do grow 1 1; done; check "quick failures leave the stored peak" "yes" "$(between "$(peaks)" 200 230)"
  grow 400 1; check "a failed run that outgrew the booking raises it" "yes" "$(between "$(peaks | cut -d' ' -f2)" 400 430)"
  echo alone > "$(names)/$(ls "$(names)")"; grow 1 1; check "a failed run of a name that ran alone books from a quarter of the machine next" 10240 "$(peaks)"
  echo alone > "$(names)/$(ls "$(names)")"; grow 100 0; check "... and one that passed from its peak" "yes" "$(between "$(peaks)" 100 130)"
}
case_cache_not_booked() {
  "$H" sh -c 'head -c 400M /dev/zero > "$C/file"; cat "$C/file" > /dev/null'; check "file cache isn't booked" yes "$(between "$(peaks)" 0 60)"
}
case_freed_memory() {
  "$H" python3 -c 'import os
b = bytearray(b"x") * (600 << 20); del b
f = open(os.environ["C"] + "/file", "wb")
for _ in range(500): f.write(bytes(1 << 20))'; check "memory freed before a large file is written is booked" yes "$(between "$(peaks)" 600 700)"
}
case_memory_kill() { # the limit is set on this run's own scope, by a systemd-run in front of the real one
  mkdir "$C/bin"; printf '#!/bin/sh\nexec "%s" -p MemoryMax=100M -p MemorySwapMax=0 "$@"\n' "$T/bin/systemd-run" > "$C/bin/systemd-run"; chmod +x "$C/bin/systemd-run"
  PATH="$C/bin:$PATH" grow 300 0 2>/dev/null; check "a run killed for memory: status, and the name's next run waits to run alone" "137 alone" "$? $(peaks)"
}

run_case() {
  unset MERGEWORTHY_HEAVY  # each case sets the mark itself, whatever session runs the suite
  export C=$T/$1 XDG_CACHE_HOME=$T/$1/cache MERGEWORTHY_MEMINFO=$T/$1/meminfo MERGEWORTHY_AGENTS_CGROUP=$T/$1/agents MERGEWORTHY_HEAVY_SLICE=app-t3code-agents-heavy-test$$x${1//_/}.slice
  mkdir -p "$C/agents"; : > "$C/log"; readings 30 2 0; cd "$C" || exit 1; "case_$1"
}
CASES=$(declare -F | sed -n 's/^declare -f case_//p')
for c in ${2:-$CASES}; do (run_case "$c") > "$T/$c.out" 2>&1 & done; wait
for c in ${2:-$CASES}; do cat "$T/$c.out"; done
fails=0; [ ! -f "$T/failed" ] || { sed 's/^/FAILED: /' "$T/failed"; fails=$(wc -l < "$T/failed"); }
echo "failures: $fails"; [ "$fails" = 0 ]
