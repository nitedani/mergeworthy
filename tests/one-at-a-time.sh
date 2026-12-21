# Sourced by tests/all.sh and tests/hooks.sh: one suite run at a time per user, so a push's pre-push run and agents' runs wait for each other
# instead of stacking on the host's memory. A helper holds the lock until this shell exits, so no process the tests leave behind keeps it.
if [ -z "${MERGEWORTHY_SUITE_LOCKED:-}" ]; then
  lock=${XDG_CACHE_HOME:-$HOME/.cache}/mergeworthy/suite.lock
  mkdir -p "${lock%/*}"
  flock -n -E 75 "$lock" true 2>/dev/null || [ $? != 75 ] || echo "$0: another mergeworthy test run holds $lock; waiting for it" >&2
  read -r _ < <(flock "$lock" sh -c 'echo locked; while kill -0 "$1" 2>/dev/null; do sleep 1; done' sh $$) || { echo "$0: could not lock $lock" >&2; exit 1; }
  export MERGEWORTHY_SUITE_LOCKED=1
fi
