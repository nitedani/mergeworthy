#!/usr/bin/env bash
# Tests for bin/mergeworthy-update. Usage: tests/update.sh [repo root]
# Temp HOME, stub claude/codex/systemctl first on PATH. Prints "case: <got> (want <want>)"; exits 0 only when every case matches.
set -u
R=$(readlink -f "${1:-$(dirname "$0")/..}")
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT; export HOME="$T/home"; mkdir -p "$HOME/.claude" "$HOME/.mergeworthy" "$T/bin"
unset T3CODE_HOME  # T3 Code's data directory, which a run under T3 inherits; the cases use $HOME/.t3
fails=0
check() { echo "$1: $3 (want $2)"; [ "$2" = "$3" ] || fails=$((fails+1)); }

OLD="$T/cache/old"; NEW="$T/cache/new"; mkdir -p "$OLD" "$NEW"; touch "$OLD/always-on.md" "$NEW/always-on.md"
ln -s "$OLD" "$HOME/.mergeworthy/current"
# stub claude: mergeworthy installed unless $T/claude-none exists; its update fails while $T/claude-fails exists
cat > "$T/bin/claude" <<EOF
#!/bin/sh
echo "claude \$*" >> "$T/calls"
case "\$*" in
  "plugin list --json") if [ -e "$T/claude-none" ]; then echo '[]'; else echo '[{"id": "mergeworthy@mergeworthy", "installPath": "$NEW"}]'; fi ;;
  *update*) [ -e "$T/claude-fails" ] && exit 1 ;;
esac
exit 0
EOF
# stub codex: lists mergeworthy installed while $T/codex-has exists; pnpm records the installer run
cat > "$T/bin/codex" <<EOF
#!/bin/sh
echo "codex \$*" >> "$T/calls"
[ "\$*" = "plugin list" ] && [ -e "$T/codex-has" ] && echo "mergeworthy@mergeworthy (installed)"
exit 0
EOF
printf '#!/bin/sh\necho "pnpm $*" >> "%s/calls"\n' "$T" > "$T/bin/pnpm"
# stub systemctl: the units in $T/active are active (is-active's last argument); a restart of one in $T/breaks leaves it
# failed, of one in $T/stops inactive, and one in $T/retires also writes its folder's `retired`, as its watcher does when it retires
cat > "$T/bin/systemctl" <<EOF
#!/bin/bash
echo "systemctl \$*" >> "$T/calls"
case "\$2" in
  show-environment) echo "HOME=\$HOME" ;;
  restart) grep -qxF "\$3" "$T/breaks" "$T/stops" && { grep -vxF "\$3" "$T/active" > "$T/active.new"; mv "$T/active.new" "$T/active"; }
    i=\${3#gh-watch@}; grep -qxF "\$3" "$T/retires" && touch "\$(systemd-escape --unescape --path "\${i%.service}")/retired" ;;
  is-active) if grep -qxF "\${!#}" "$T/active"; then echo active; elif grep -qxF "\${!#}" "$T/stops"; then echo inactive; exit 3; else echo failed; exit 3; fi ;;
esac
EOF
chmod +x "$T/bin/"*; export PATH="$T/bin:$PATH"

W="$HOME/.mergeworthy/work"; DASH="$W/claude-swap-resume"; BAD="$W/flaky"; IDLE="$W/retired-one"; GONE="$W/deleted"
mkdir -p "$DASH" "$BAD" "$IDLE"
printf '%s\n' "$DASH" "$BAD" "$IDLE" "$GONE" > "$HOME/.claude/gh-watch-dirs.txt"
unit() { echo "gh-watch@$(systemd-escape --path "$1").service"; }
printf '%s\n' "$(unit "$DASH")" "$(unit "$BAD")" "$(unit "$GONE")" > "$T/active"; unit "$BAD" > "$T/breaks"
: > "$T/stops"; : > "$T/retires"; : > "$T/calls"

bash "$R/bin/mergeworthy-update" > "$T/out" 2>&1; check "a unit that doesn't come back fails the update" 1 $?
check "the dashed folder's escaped unit restarted" 1 "$(grep -cxF "systemctl --user restart $(unit "$DASH")" "$T/calls")"
check "no unit restarted under the name list-units --plain prints (\\x2d lost)" 0 "$(grep -c 'restart gh-watch@.*claudex2dswap' "$T/calls")"
check "an inactive folder's unit not started" 0 "$(grep -cF "restart $(unit "$IDLE")" "$T/calls")"
check "a deleted folder's unit not restarted" 0 "$(grep -cF "restart $(unit "$GONE")" "$T/calls")"
check "each restarted unit's state printed" "$(unit "$DASH") active|$(unit "$BAD") failed" "$(grep '^gh-watch@' "$T/out" | paste -sd'|')"
check "the plugin updated" "claude plugin marketplace update mergeworthy|claude plugin update mergeworthy@mergeworthy" "$(grep '^claude plugin \(marketplace \)\?update' "$T/calls" | paste -sd'|')"
check "~/.mergeworthy/current points at the new version" "$NEW" "$(readlink "$HOME/.mergeworthy/current")"

: > "$T/breaks"; unit "$BAD" >> "$T/active"
bash "$R/bin/mergeworthy-update" > "$T/out" 2>&1; check "every unit back active: exit" 0 $?
# T3 Code's Antigravity instance `antigravity` gets the installed version's agy plugin as a link; antigravity_2 and ~/.gemini get nothing
mkdir -p "$NEW/hooks" "$NEW/agy" "$HOME/.t3/userdata"; cp "$R/hooks/agy-link" "$R/hooks/t3_tasks.py" "$R/hooks/session_catalog.py" "$NEW/hooks/"; echo '{}' > "$NEW/agy/hooks.json"; printf '#!/bin/sh\n' > "$T/bin/agy"; chmod +x "$T/bin/agy"
prof() { echo "$HOME/.t3/userdata/providers/antigravity/$(printf '%s' "$1" | sha256sum | cut -d' ' -f1)/config/plugins"; }
bash "$R/bin/mergeworthy-update" > "$T/out" 2>&1
check "the antigravity instance's profile links the installed agy plugin; antigravity_2's and ~/.gemini have none" "$HOME/.mergeworthy/current/agy no no" \
  "$(readlink "$(prof antigravity)/mergeworthy") $([ -e "$(prof antigravity_2)" ] && echo yes || echo no) $([ -e "$HOME/.gemini" ] && echo yes || echo no)"
# a copied plugin where the link goes is the person's own folder: the update warns, keeps it and exits 0; a link it can't make fails it
copied() { [ -d "$(prof antigravity)/mergeworthy" ] && [ ! -L "$(prof antigravity)/mergeworthy" ] && echo yes || echo no; }
rm "$(prof antigravity)/mergeworthy"; mkdir "$(prof antigravity)/mergeworthy"
bash "$R/bin/mergeworthy-update" > "$T/out" 2>&1; rc=$?
check "an update over a copied plugin: exit, warned, no failure named, the copy kept" "0 1 0 yes" "$rc $(grep -c 'loads a copy of mergeworthy' "$T/out") $(grep -c '^failed:' "$T/out") $(copied)"
rmdir "$(prof antigravity)/mergeworthy"; chmod a-w "$(prof antigravity)/.."
bash "$R/bin/mergeworthy-update" > "$T/out" 2>&1; rc=$?; chmod u+w "$(prof antigravity)/.."
check "an update whose Antigravity link can't be made: exit, the failure named" "1 1" "$rc $(grep -cx 'failed: linking the Antigravity plugin' "$T/out")"
printf 'saved file\n' > "$(prof antigravity)/mergeworthy"; bash "$R/bin/mergeworthy-update" > "$T/out" 2>&1; rc=$?
check "an update over a file at the link's path: exit, the failure named, no copy warning, the file kept" "1 1 0 saved file" \
  "$rc $(grep -cx 'failed: linking the Antigravity plugin' "$T/out") $(grep -c 'loads a copy of mergeworthy' "$T/out") $(cat "$(prof antigravity)/mergeworthy")"
rm "$(prof antigravity)/mergeworthy"
bash "$R/bin/mergeworthy-update" > /dev/null 2>&1
# a fresh install links it too, before any Claude Code session or update ran (installClaude, cli/index.mjs)
if [ -d "$R/cli/node_modules" ]; then
  mkdir -p "$NEW/bin"; cp "$R/hooks/bin-links" "$NEW/hooks/"; : > "$NEW/bin/gate-pass"
  rm -r "$HOME/.t3/userdata/providers"; node "$R/cli/index.mjs" --yes --agents claude > "$T/out" 2>&1
  check "npx mergeworthy --agents claude: exit, the antigravity instance's link, the bin/ commands on PATH" "0 $HOME/.mergeworthy/current/agy $HOME/.mergeworthy/current/bin/gate-pass" \
    "$? $(readlink "$(prof antigravity)/mergeworthy") $(readlink "$HOME/.local/bin/gate-pass")"
  node "$R/cli/index.mjs" uninstall --yes --agents claude > "$T/out" 2>&1; rc=$?
  mkdir "$(prof antigravity)/mergeworthy"; node "$R/cli/index.mjs" uninstall --yes --agents claude > "$T/out" 2>&1
  check "npx mergeworthy uninstall --agents claude: exit, its link gone; a copied plugin folder there stays" "0 no yes" \
    "$rc $([ -L "$(prof antigravity)/mergeworthy" ] && echo yes || echo no) $([ -d "$(prof antigravity)/mergeworthy" ] && [ ! -L "$(prof antigravity)/mergeworthy" ] && echo yes || echo no)"
  : > "$T/calls"; node "$R/cli/index.mjs" --yes --agents claude,codex > "$T/out" 2>&1; rc=$?
  check "a copied plugin folder at the link's path: the install exits 0, warns naming it, keeps it and installs Codex too" "0 1 yes 1" \
    "$rc $(grep -c 'loads a copy of mergeworthy' "$T/out") $([ -d "$(prof antigravity)/mergeworthy" ] && [ ! -L "$(prof antigravity)/mergeworthy" ] && echo yes || echo no) $(grep -c '^codex plugin add' "$T/calls")"
  rm -rf "$HOME/.codex"
  rmdir "$(prof antigravity)/mergeworthy"
  # a link it can't make fails the install, after Codex is installed too
  rm -f "$(prof antigravity)/mergeworthy"; chmod a-w "$(prof antigravity)/.."; : > "$T/calls"
  node "$R/cli/index.mjs" --yes --agents claude,codex > "$T/out" 2>&1; rc=$?; chmod u+w "$(prof antigravity)/.."
  check "an Antigravity link the install can't make: exit 1, the failure named, Codex installed" "1 1 1" \
    "$rc $(grep -c 'Linking the Antigravity plugin failed' "$T/out") $(grep -c '^codex plugin add' "$T/calls")"
  rm -rf "$HOME/.codex"
  printf 'saved file\n' > "$(prof antigravity)/mergeworthy"; : > "$T/calls"
  node "$R/cli/index.mjs" --yes --agents claude,codex > "$T/out" 2>&1; rc=$?
  check "a file at the link's path: the install exits 1 naming it, no copy warning, the file kept, Codex installed" "1 1 0 saved file 1" \
    "$rc $(grep -c 'Linking the Antigravity plugin failed' "$T/out") $(grep -c 'loads a copy of mergeworthy' "$T/out") $(cat "$(prof antigravity)/mergeworthy") $(grep -c '^codex plugin add' "$T/calls")"
  rm -rf "$HOME/.codex" "$(prof antigravity)/mergeworthy"
  # an ~/.local/bin it can't write is a warning too
  rm "$HOME/.local/bin/gate-pass"; : > "$NEW/bin/zz-linked"; ln -s x "$HOME/.local/bin/zz-linked"; chmod a-w "$HOME/.local/bin"; : > "$T/calls"; node "$R/cli/index.mjs" --yes --agents claude,codex > "$T/out" 2>&1; rc=$?; chmod u+w "$HOME/.local/bin"
  check "an unwritable ~/.local/bin: the install exits 0, warns naming it, links the antigravity instance and installs Codex too" "0 1 $HOME/.mergeworthy/current/agy 1" \
    "$rc $(grep -c 'local/bin/gate-pass.*Permission denied' "$T/out") $(readlink "$(prof antigravity)/mergeworthy") $(grep -c '^codex plugin add' "$T/calls")"
  rm -rf "$HOME/.codex"; rm "$NEW/bin/zz-linked" "$HOME/.local/bin/zz-linked"; ln -sfn "$NEW" "$HOME/.mergeworthy/current"
fi
# T3's session list: the instance `antigravity` runs Codex
rm -r "$HOME/.t3/userdata/providers"; python3 -c 'import json, sqlite3, sys; c = sqlite3.connect(sys.argv[1]); c.execute("create table orchestration_v2_projection_provider_threads (thread_id text, driver text, provider_instance_id text, payload_json text)")
c.execute("insert into orchestration_v2_projection_provider_threads values (?, ?, ?, ?)", ("t", "codex", "antigravity", json.dumps({"nativeThreadRef": {"nativeId": "n"}, "createdAt": "2026-11-01T00:00:00Z"}))); c.commit()' "$HOME/.t3/userdata/statev2.sqlite"
bash "$R/bin/mergeworthy-update" > "$T/out" 2>&1; check "an instance \`antigravity\` whose sessions run another driver still gets the link: only T3's Antigravity driver reads that profile" "$HOME/.mergeworthy/current/agy" "$(readlink "$(prof antigravity)/mergeworthy")"
rm -r "$HOME/.t3" "$NEW/hooks" "$NEW/agy" "$T/bin/agy"

# a watcher whose every thread closed retires right after its restart: it writes its folder's `retired` and stops its unit
DONE="$W/all-merged"; QUIT="$W/stopped"; mkdir -p "$DONE" "$QUIT"; printf '%s\n' "$DONE" "$QUIT" >> "$HOME/.claude/gh-watch-dirs.txt"
unit "$DONE" | tee -a "$T/active" "$T/stops" > "$T/retires"
bash "$R/bin/mergeworthy-update" > "$T/out" 2>&1; rc=$?; check "a watcher that retired: exit, its state" "0 $(unit "$DONE") retired" "$rc $(grep -F "$(unit "$DONE")" "$T/out")"
unit "$QUIT" | tee -a "$T/active" > "$T/stops"
bash "$R/bin/mergeworthy-update" > "$T/out" 2>&1; rc=$?; check "a watcher stopped without retiring: exit, failure named" "1 failed: $(unit "$QUIT")" "$rc $(grep '^failed:' "$T/out")"

# Codex only: Claude Code is on PATH but has no mergeworthy, and updating it there would fail
touch "$T/claude-none" "$T/claude-fails" "$T/codex-has"; : > "$T/calls"
bash "$R/bin/mergeworthy-update" > "$T/out" 2>&1; check "mergeworthy only in Codex: exit" 0 $?
check "mergeworthy only in Codex: Claude Code not updated, Codex updated" "|pnpm dlx mergeworthy --yes --agents codex" \
  "$(grep '^claude plugin \(marketplace \)\?update' "$T/calls" | paste -sd'|')|$(grep '^pnpm' "$T/calls")"

# in both, Claude Code's update fails: Codex is still updated, the watchers restarted, and the failure named at the end
rm "$T/claude-none"; : > "$T/calls"
bash "$R/bin/mergeworthy-update" > "$T/out" 2>&1; check "a failed Claude Code update: exit" 1 $?
check "a failed Claude Code update: Codex updated, units restarted, failure named" "1 2 failed: the Claude Code update" \
  "$(grep -c '^pnpm' "$T/calls") $(grep -c 'restart gh-watch@' "$T/calls") $(grep '^failed:' "$T/out")"

# the old daily learning run's timer and service: an update disables and removes them; with none installed it does nothing
rm "$T/claude-fails"; U="$HOME/.config/systemd/user"; mkdir -p "$U"; : > "$U/mergeworthy-learn.timer"; : > "$U/mergeworthy-learn.service"; : > "$T/calls"
bash "$R/bin/mergeworthy-update" > "$T/out" 2>&1; rc=$?
check "the old learning timer: exit, disabled and stopped, both units removed, systemd reloaded, said so" "0 1 0 1 1" \
  "$rc $(grep -c 'disable --now mergeworthy-learn.timer' "$T/calls") $(ls "$U" | grep -c mergeworthy-learn) $(grep -c 'daemon-reload' "$T/calls") $(grep -cx 'mergeworthy-learn.timer removed' "$T/out")"
: > "$T/calls"; bash "$R/bin/mergeworthy-update" > "$T/out" 2>&1
check "a second update: nothing of the learning timer" "0 0" "$(grep -c 'mergeworthy-learn\|daemon-reload' "$T/calls") $(grep -c 'mergeworthy-learn' "$T/out")"

# the first update after this change runs the old script, which repoints current, then calls the new tree's hooks/learn-units:
# its learning steps (aed81c9, before the daily run was removed), verbatim but the repoint, which is update_claude's
PRE="$T/cache/pre"; mkdir -p "$PRE/bin" "$NEW/bin" "$NEW/hooks" "$HOME/.local/bin"
cat > "$PRE/bin/mergeworthy-update" <<'OLD'
#!/bin/bash
set -u; failed=()
ln -sfn "$NEW" ~/.mergeworthy/current.tmp && mv -T ~/.mergeworthy/current.tmp ~/.mergeworthy/current
install_learn() {
  "$(dirname "$(readlink -f "$0")")/../hooks/learn-units" >/dev/null 2>&1 || return 1
  echo "mergeworthy-learn.timer $(systemctl --user is-active mergeworthy-learn.timer)"
}
[ -x ~/.mergeworthy/current/bin/project-learn ] && { install_learn || failed+=("mergeworthy-learn.timer"); }
[ ${#failed[@]} = 0 ] || { echo "failed: ${failed[*]}"; exit 1; }
OLD
cp "$R/hooks/learn-units" "$R/hooks/agy-link" "$R/hooks/t3_tasks.py" "$R/hooks/session_catalog.py" "$NEW/hooks/"; printf '#!/bin/sh\n' > "$NEW/bin/project-learn"; chmod +x "$PRE/bin/mergeworthy-update" "$NEW/bin/project-learn"
ln -sfn "$PRE" "$HOME/.mergeworthy/current"; ln -s "$HOME/.mergeworthy/current/bin/mergeworthy-update" "$HOME/.local/bin/mergeworthy-update"
: > "$U/mergeworthy-learn.timer"; : > "$U/mergeworthy-learn.service"; NEW="$NEW" bash "$HOME/.local/bin/mergeworthy-update" > "$T/out" 2>&1; rc=$?
check "the old script's update to this version: exit, both learning units removed, no failure named" "0 0 0" "$rc $(ls "$U" | grep -c mergeworthy-learn) $(grep -c '^failed:' "$T/out")"

# the first update from main before the agy plugin (fb5d9a0's installed mergeworthy-update, verbatim) links it in that same run:
# it repoints current, then runs the new tree's hooks/learn-units, which links it
cp "$R/tests/fixtures/mergeworthy-update-fb5d9a0" "$PRE/bin/mergeworthy-update"; mkdir -p "$NEW/agy" "$HOME/.t3/userdata"
cp "$R/hooks/learn-units" "$R/hooks/agy-link" "$R/hooks/t3_tasks.py" "$R/hooks/session_catalog.py" "$NEW/hooks/"; echo '{}' > "$NEW/agy/hooks.json"; printf '#!/bin/sh\n' > "$T/bin/agy"; chmod +x "$T/bin/agy"
ln -sfn "$PRE" "$HOME/.mergeworthy/current"; bash "$HOME/.local/bin/mergeworthy-update" > "$T/out" 2>&1; rc=$?
check "main's mergeworthy-update to this version: exit, current, the antigravity instance linked in that run, antigravity_2 not" "0 $NEW $HOME/.mergeworthy/current/agy no" \
  "$rc $(readlink "$HOME/.mergeworthy/current") $(readlink "$(prof antigravity)/mergeworthy") $([ -e "$(prof antigravity_2)" ] && echo yes || echo no)"
# as this version's update: over a copied plugin it warns and exits 0, a link it can't make fails it (learn-units exits with agy-link's status)
rm "$(prof antigravity)/mergeworthy"; mkdir "$(prof antigravity)/mergeworthy"; ln -sfn "$PRE" "$HOME/.mergeworthy/current"
bash "$HOME/.local/bin/mergeworthy-update" > "$T/out" 2>&1; rc=$?
check "main's mergeworthy-update over a copied plugin: exit, warned, no failure named, the copy kept" "0 1 0 yes" \
  "$rc $(grep -c 'loads a copy of mergeworthy' "$T/out") $(grep -c '^failed:' "$T/out") $(copied)"
rmdir "$(prof antigravity)/mergeworthy"; chmod a-w "$(prof antigravity)/.."; ln -sfn "$PRE" "$HOME/.mergeworthy/current"
bash "$HOME/.local/bin/mergeworthy-update" > "$T/out" 2>&1; rc=$?; chmod u+w "$(prof antigravity)/.."
check "main's mergeworthy-update when the Antigravity link can't be made: exit, the failure named" "1 1" "$rc $(grep -c 'removing mergeworthy-learn.timer' "$T/out")"
printf 'saved file\n' > "$(prof antigravity)/mergeworthy"; ln -sfn "$PRE" "$HOME/.mergeworthy/current"
bash "$HOME/.local/bin/mergeworthy-update" > "$T/out" 2>&1; rc=$?
check "main's mergeworthy-update over a file at the link's path: exit, the failure named, no copy warning, the file kept" "1 1 0 saved file" \
  "$rc $(grep -c 'removing mergeworthy-learn.timer' "$T/out") $(grep -c 'loads a copy of mergeworthy' "$T/out") $(cat "$(prof antigravity)/mergeworthy")"
rm -r "$HOME/.t3" "$NEW/agy" "$T/bin/agy"

# mergeworthy in Claude Code, but claude not on this PATH (a non-login `ssh host ~/.local/bin/mergeworthy-update`): the update fails, naming the login shell
mkdir -p "$T/noclaude"; cp "$T/bin/systemctl" "$T/bin/codex" "$T/bin/pnpm" "$T/noclaude/"
NOPATH="$T/noclaude:$(printf %s "$PATH" | tr : '\n' | while read -r d; do [ -x "$d/claude" ] || printf '%s:' "$d"; done)"
mkdir -p "$HOME/.claude/plugins"; printf '{"plugins": {"mergeworthy@mergeworthy": []}}\n' > "$HOME/.claude/plugins/installed_plugins.json"
PATH="$NOPATH" bash "$R/bin/mergeworthy-update" > "$T/out" 2>&1; rc=$?
check "mergeworthy installed in Claude Code, claude not on PATH: exit, the failure names bash -lc" "1 1" "$rc $(grep -c '^failed: the Claude Code update: claude is not on PATH, run `bash -lc mergeworthy-update`' "$T/out")"
rm "$HOME/.claude/plugins/installed_plugins.json"
PATH="$NOPATH" bash "$R/bin/mergeworthy-update" > "$T/out" 2>&1; check "no Claude Code install and no claude on PATH: no Claude Code failure" 0 "$(grep -c 'Claude Code update' "$T/out")"

[ "$fails" = 0 ] && echo "update: all cases pass" || { echo "update: $fails case(s) failed"; exit 1; }
