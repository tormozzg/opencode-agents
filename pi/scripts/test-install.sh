#!/usr/bin/env bash
# scripts/test-install.sh - lifecycle and safety tests for the pi edition's
# install.sh/uninstall.sh.
#
# Every scenario runs the installer/uninstaller against a throwaway agent
# directory (mktemp -d). HOME is redirected to a sandbox and PI_CODING_AGENT_DIR
# is unset or command-scoped, so even a buggy default path can never touch the
# real ~/.pi.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
INSTALL="$ROOT/install.sh"
UNINSTALL="$ROOT/uninstall.sh"
SNIPPET="$ROOT/settings.json"
TMP="$(mktemp -d)"
FAKEHOME="$TMP/fakehome"
mkdir -p "$FAKEHOME"
export HOME="$FAKEHOME"
unset PI_CODING_AGENT_DIR
trap 'rm -rf "$TMP"' EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }

# Byte-level snapshot of a tree: every path with type, symlink target, or file
# content hash, so "byte-identical state" is mechanically comparable.
snapshot() {
  (cd "$1" && find . -mindepth 1 | sort | while IFS= read -r p; do
    if [[ -L "$p" ]]; then printf 'L %s -> %s\n' "$p" "$(readlink "$p")"
    elif [[ -d "$p" ]]; then printf 'D %s\n' "$p"
    else printf 'F %s %s\n' "$p" "$(sha256sum "$p" | cut -d' ' -f1)"
    fi
  done)
}

make_mv_wrapper() {
  mkdir -p "$1"
  cat > "$1/mv" <<'MV'
#!/usr/bin/env bash
count=0
[[ ! -f "$MV_COUNT_FILE" ]] || count="$(cat "$MV_COUNT_FILE")"
count=$((count + 1))
printf '%s\n' "$count" > "$MV_COUNT_FILE"
if [[ "$count" -eq 4 && ! -e "$MV_FAILED_FILE" ]]; then
  : > "$MV_FAILED_FILE"
  exit 77
fi
exec /bin/mv "$@"
MV
  chmod +x "$1/mv"
}

# 1. Fresh install: the whole pack lands, settings are merged from the snippet,
#    the state records every created parent dir, and nothing was left staged.
FRESH="$TMP/fresh"
bash "$INSTALL" --yes --agent-dir "$FRESH" > "$TMP/fresh.log" || fail "fresh install failed"
[[ "$(find "$FRESH/agents" -maxdepth 1 -name '*.md' -type f | wc -l | tr -d ' ')" == "10" ]] \
  || fail "expected 10 agent files after fresh install"
[[ "$(find "$FRESH/prompts" -maxdepth 1 -name '*.md' -type f | wc -l | tr -d ' ')" == "4" ]] \
  || fail "expected 4 prompt files after fresh install"
[[ "$(find "$FRESH/skills" -mindepth 1 -maxdepth 1 -type d | wc -l | tr -d ' ')" == "22" ]] \
  || fail "expected 22 skill directories after fresh install"
[[ -f "$FRESH/extensions/pi-dev-guard/index.ts" ]] || fail "pi-dev-guard extension not installed"
[[ -z "$(find "$FRESH" -maxdepth 1 -name 'settings.json.backup-*')" ]] \
  || fail "fresh install created a settings backup although no settings existed"
python3 - "$FRESH" "$SNIPPET" <<'PY' || fail "fresh settings merge check failed"
import json, pathlib, sys
cfg = json.loads((pathlib.Path(sys.argv[1]) / "settings.json").read_text(encoding="utf-8"))
snippet = json.loads(pathlib.Path(sys.argv[2]).read_text(encoding="utf-8"))
packages = cfg.get("packages") or []
assert len(packages) == 1, f"expected exactly 1 package entry, got {len(packages)}"
assert packages[0] == snippet["packages"][0], "package entry differs from the snippet"
assert cfg["subagents"]["disableBuiltins"] == snippet["subagents"]["disableBuiltins"], \
    "disableBuiltins does not follow pi/settings.json"
assert set(cfg) == {"packages", "subagents"}, f"unexpected top-level keys: {sorted(cfg)}"
assert set(cfg["subagents"]) == {"disableBuiltins"}, "unexpected subagents keys"
PY
[[ -z "$(find "$FRESH" -maxdepth 1 -name '.pi-dev-pack-stage-*')" ]] || fail "stage directory left behind"
for parent in agents prompts skills extensions; do
  grep -Fxq "$parent" "$FRESH/.pi-dev-pack-state/created-dirs.txt" \
    || fail "created-dirs record missing $parent"
done
[[ -f "$FRESH/.pi-dev-pack-state/settings-written.json" ]] || fail "written-values record missing"
[[ -f "$FRESH/.pi-dev-pack-state/settings-snippet.json" ]] || fail "recorded settings snippet missing"
echo "PASS: fresh install: 10 agents, 4 prompts, 22 skills, guard extension, merged settings, created dirs recorded"

# 2. Merge preserves the user's data: a foreign package entry, a foreign
#    subagents.defaultModel, and an unrelated top-level key all survive; the
#    pack's old-version entry is replaced in place on the same source prefix;
#    a second install is idempotent (no duplicate package entries).
MERGE="$TMP/merge"
mkdir -p "$MERGE"
cat > "$MERGE/settings.json" <<'JSON'
{
  "theme": "solarized",
  "myCustomKey": { "keep": true },
  "packages": [
    { "source": "npm:other-pkg@1.2.3", "prompts": ["foreign"] },
    { "source": "npm:pi-subagents@0.89.0", "prompts": ["old-pack"] }
  ],
  "subagents": {
    "defaultModel": "user/model",
    "disableBuiltins": false
  }
}
JSON
bash "$INSTALL" --yes --agent-dir "$MERGE" > /dev/null || fail "merge install #1 failed"
bash "$INSTALL" --yes --agent-dir "$MERGE" > /dev/null || fail "merge install #2 failed"
python3 - "$MERGE" "$SNIPPET" <<'PY' || fail "merge preservation check failed"
import json, pathlib, sys
cfg = json.loads((pathlib.Path(sys.argv[1]) / "settings.json").read_text(encoding="utf-8"))
snippet = json.loads(pathlib.Path(sys.argv[2]).read_text(encoding="utf-8"))
assert cfg.get("theme") == "solarized", "unrelated top-level key lost"
assert cfg.get("myCustomKey") == {"keep": True}, "foreign top-level key changed"
packages = cfg["packages"]
assert len(packages) == 2, f"expected 2 package entries after merge, got {len(packages)}"
assert packages[0]["source"] == "npm:other-pkg@1.2.3", "foreign package entry lost or reordered"
assert packages[0].get("prompts") == ["foreign"], "foreign package entry changed"
assert packages[1] == snippet["packages"][0], "old-version pack entry not replaced by the snippet entry"
sub = cfg["subagents"]
assert sub.get("defaultModel") == "user/model", "foreign subagents.defaultModel lost"
assert sub.get("disableBuiltins") == snippet["subagents"]["disableBuiltins"], \
    "disableBuiltins does not follow pi/settings.json"
assert set(sub) == {"defaultModel", "disableBuiltins"}, f"unexpected subagents keys: {sorted(sub)}"
PY
[[ -n "$(find "$MERGE" -maxdepth 1 -name 'settings.json.backup-*')" ]] \
  || fail "no settings backup was kept after merge"
echo "PASS: merge preserves user data and is idempotent (foreign package, defaultModel, top-level keys; prefix replace on version bump)"

# 3. An unparseable settings file aborts the install and rolls the agent dir
#    back to a byte-identical state.
BAD="$TMP/badconfig"
mkdir -p "$BAD/skills/my-own-skill"
printf 'foreign skill\n' > "$BAD/skills/my-own-skill/SKILL.md"
printf '{ this is not json\n' > "$BAD/settings.json"
snapshot "$BAD" > "$TMP/badconfig.snapshot"
if bash "$INSTALL" --yes --agent-dir "$BAD" > "$TMP/badconfig.log" 2>&1; then
  fail "installer accepted an unparseable settings file"
fi
grep -q "valid JSON" "$TMP/badconfig.log" \
  || fail "unparseable-settings error does not mention valid JSON"
snapshot "$BAD" > "$TMP/badconfig.after"
cmp -s "$TMP/badconfig.snapshot" "$TMP/badconfig.after" \
  || fail "failed install did not restore the agent dir byte-identically"
[[ ! -e "$BAD/.pi-dev-pack-state" ]] || fail "failed install left installer state behind"
[[ -z "$(find "$BAD" -maxdepth 1 -name 'settings.json.backup-*')" ]] \
  || fail "failed install left a settings backup behind"
[[ -z "$(find "$BAD" -maxdepth 1 -name '.pi-dev-pack-stage-*')" ]] \
  || fail "failed install left a stage dir behind"
echo "PASS: unparseable settings: install fails cleanly, agent dir byte-identical, nothing left behind"

# 4. Fresh uninstall: pack paths gone, pack-created parent dirs removed, the
#    pack-created settings file reduces to {} (no packages, no disableBuiltins),
#    the ownership marker is kept and the manifest is gone.
bash "$UNINSTALL" --yes --agent-dir "$FRESH" > "$TMP/fresh-uninstall.log" || fail "fresh uninstall failed"
[[ -z "$(find "$FRESH/agents" -name '*.md' -type f 2>/dev/null)" ]] || fail "managed agent remained after uninstall"
[[ ! -d "$FRESH/skills/lead-work" ]] || fail "managed skill remained after uninstall"
[[ ! -e "$FRESH/prompts/plan.md" ]] || fail "managed prompt remained after uninstall"
[[ ! -e "$FRESH/extensions/pi-dev-guard" ]] || fail "managed extension remained after uninstall"
[[ ! -d "$FRESH/agents" && ! -d "$FRESH/prompts" && ! -d "$FRESH/skills" && ! -d "$FRESH/extensions" ]] \
  || fail "pack-created parent directories remained after uninstall"
python3 - "$FRESH" <<'PY' || fail "fresh uninstall settings check failed"
import json, pathlib, sys
cfg = json.loads((pathlib.Path(sys.argv[1]) / "settings.json").read_text(encoding="utf-8"))
assert cfg == {}, f"expected empty settings after uninstall, got {cfg}"
PY
[[ -f "$FRESH/.pi-dev-pack-state/owner" ]] || fail "backup state lost its ownership marker"
[[ ! -f "$FRESH/.pi-dev-pack-state/manifest.txt" ]] || fail "install manifest remained after uninstall"
echo "PASS: fresh uninstall: pack files and settings keys fully removed, created dirs removed, ownership marker kept"

# 4b. Uninstall on seeded foreign data: foreign package entry, defaultModel and
#     top-level keys stay; disableBuiltins is removed because we wrote it.
UNSEED="$TMP/uninstall-seeded"
mkdir -p "$UNSEED"
cat > "$UNSEED/settings.json" <<'JSON'
{
  "theme": "solarized",
  "myCustomKey": { "keep": true },
  "packages": [
    { "source": "npm:other-pkg@1.2.3", "prompts": ["foreign"] }
  ],
  "subagents": {
    "defaultModel": "user/model",
    "disableBuiltins": false
  }
}
JSON
bash "$INSTALL" --yes --agent-dir "$UNSEED" > /dev/null || fail "seeded uninstall install failed"
bash "$UNINSTALL" --yes --agent-dir "$UNSEED" > "$TMP/seeded-uninstall.log" || fail "seeded uninstall failed"
grep -q "removed subagents.disableBuiltins" "$TMP/seeded-uninstall.log" \
  || fail "disableBuiltins removal was not reported"
python3 - "$UNSEED" <<'PY' || fail "seeded uninstall settings check failed"
import json, pathlib, sys
cfg = json.loads((pathlib.Path(sys.argv[1]) / "settings.json").read_text(encoding="utf-8"))
assert cfg.get("theme") == "solarized", "unrelated top-level key lost"
assert cfg.get("myCustomKey") == {"keep": True}, "foreign top-level key changed"
packages = cfg.get("packages") or []
assert packages == [{"source": "npm:other-pkg@1.2.3", "prompts": ["foreign"]}], \
    f"foreign package entry not preserved: {packages}"
sub = cfg.get("subagents") or {}
assert sub == {"defaultModel": "user/model"}, f"unexpected subagents after uninstall: {sub}"
PY
echo "PASS: uninstall keeps foreign settings data, removes the pack's package entry and written disableBuiltins"

# 5. Local edits to installed files are preserved across uninstall: the edited
#    file moves into the uninstalled-current archive and is reported.
EDIT="$TMP/edit"
bash "$INSTALL" --yes --agent-dir "$EDIT" > /dev/null || fail "edit-scenario install failed"
printf 'local-edit\n' >> "$EDIT/agents/worker.md"
bash "$UNINSTALL" --yes --agent-dir "$EDIT" > "$TMP/edit-uninstall.log" || fail "edit-scenario uninstall failed"
[[ ! -e "$EDIT/agents/worker.md" ]] || fail "managed agent remained in place after uninstall"
grep -q "uninstalled-current" "$TMP/edit-uninstall.log" \
  || fail "uninstall did not report the archive location"
find "$EDIT/.pi-dev-pack-state/uninstalled-current" -name 'worker.md' -type f | grep -q . \
  || fail "edited agent file was not preserved in the archive"
find "$EDIT/.pi-dev-pack-state/uninstalled-current" -name 'worker.md' -type f \
  -exec grep -q 'local-edit' {} \; || fail "preserved copy lost the local edit"
echo "PASS: local edits preserved: edited agent file moved to uninstalled-current and reported"

# 6. Collision safety: an unowned agents/planner.md or skills/lead-work/ aborts
#    the install with nothing created; a blocking parent file is refused in
#    preflight; a pack-owned path is replaced with a backup.
COLLISION="$TMP/collision"
mkdir -p "$COLLISION/agents"
printf 'foreign-agent\n' > "$COLLISION/agents/planner.md"
if bash "$INSTALL" --yes --agent-dir "$COLLISION" > /dev/null 2>&1; then
  fail "installer accepted an unowned name collision"
fi
[[ "$(cat "$COLLISION/agents/planner.md")" == "foreign-agent" ]] || fail "collision file changed"
[[ ! -e "$COLLISION/.pi-dev-pack-state" ]] || fail "collision created installer state"
[[ ! -e "$COLLISION/settings.json" ]] || fail "collision created a settings file"
[[ ! -d "$COLLISION/skills" ]] || fail "collision created directories"

COLLISION2="$TMP/collision-skill"
mkdir -p "$COLLISION2/skills/lead-work"
printf 'foreign skill\n' > "$COLLISION2/skills/lead-work/SKILL.md"
if bash "$INSTALL" --yes --agent-dir "$COLLISION2" > /dev/null 2>&1; then
  fail "installer accepted an unowned skill collision"
fi
[[ "$(cat "$COLLISION2/skills/lead-work/SKILL.md")" == "foreign skill" ]] \
  || fail "collision skill dir changed"
[[ ! -e "$COLLISION2/.pi-dev-pack-state" ]] || fail "collision created installer state"
echo "PASS: collision safety: unowned planner.md and lead-work/ refused, nothing created"

PREFLIGHT="$TMP/preflight"
mkdir -p "$PREFLIGHT/skills"
printf 'protected-parent-file\n' > "$PREFLIGHT/skills/lead-work"
if bash "$INSTALL" --yes --agent-dir "$PREFLIGHT" > "$TMP/preflight.log" 2>&1; then
  fail "installer unexpectedly succeeded with a blocking parent file"
fi
[[ ! -e "$PREFLIGHT/agents/planner.md" ]] || fail "preflight rejection left an agent behind"
[[ ! -d "$PREFLIGHT/skills/execute-work" ]] || fail "preflight rejection left a skill behind"
[[ "$(cat "$PREFLIGHT/skills/lead-work")" == "protected-parent-file" ]] || fail "blocking file changed"
[[ ! -e "$PREFLIGHT/.pi-dev-pack-state" ]] || fail "preflight rejection left installer state behind"
[[ ! -e "$PREFLIGHT/settings.json" ]] || fail "preflight rejection created a settings file"
echo "PASS: preflight rejection: blocking parent file refused, nothing installed"

OWNED="$TMP/owned-replace"
bash "$INSTALL" --yes --agent-dir "$OWNED" > /dev/null || fail "owned-replace install #1 failed"
printf 'drift\n' >> "$OWNED/skills/lead-work/SKILL.md"
printf 'drift\n' >> "$OWNED/agents/worker.md"
bash "$INSTALL" --yes --agent-dir "$OWNED" > /dev/null || fail "owned-replace install #2 failed"
if grep -q 'drift' "$OWNED/skills/lead-work/SKILL.md"; then
  fail "reinstall kept the drifted skill content"
fi
OWNED_BACKUP="$(cat "$OWNED/.pi-dev-pack-state/last-backup")"
grep -q 'drift' "$OWNED_BACKUP/skills/lead-work/SKILL.md" \
  || fail "replaced pack-owned copy was not backed up"
grep -q 'drift' "$OWNED_BACKUP/agents/worker.md" \
  || fail "replaced pack-owned agent was not backed up"
bash "$UNINSTALL" --yes --agent-dir "$OWNED" > /dev/null || fail "owned-replace uninstall failed"
[[ ! -d "$OWNED/skills/lead-work" ]] || fail "pack-owned skill remained after uninstall (nothing pre-pack to restore)"
echo "PASS: pack-owned paths replaced with backup on reinstall; uninstall removes them cleanly"

# 7. Symlink rejection: symlinked skills/ (install), symlinked settings.json
#    (install), symlinked skills/ (uninstall), symlinked archive dir
#    (uninstall) - none may touch data outside the agent dir.
OUTSIDE="$TMP/outside"
mkdir -p "$OUTSIDE"
printf 'protected\n' > "$OUTSIDE/marker.txt"
SYMLINK_SKILLS="$TMP/symlink-skills"
mkdir -p "$SYMLINK_SKILLS"
ln -s "$OUTSIDE" "$SYMLINK_SKILLS/skills"
if bash "$INSTALL" --yes --agent-dir "$SYMLINK_SKILLS" > "$TMP/symlink-skills.log" 2>&1; then
  fail "installer accepted a symlinked skills directory"
fi
[[ "$(cat "$OUTSIDE/marker.txt")" == "protected" ]] || fail "installer changed data outside the agent dir"
[[ ! -e "$SYMLINK_SKILLS/.pi-dev-pack-state" ]] || fail "symlink rejection left installer state"
[[ ! -e "$SYMLINK_SKILLS/settings.json" ]] || fail "symlink rejection created a settings file"
echo "PASS: install rejects a symlinked skills directory without touching data outside the agent dir"

SYMSETTINGS="$TMP/symlink-settings"
mkdir -p "$SYMSETTINGS"
ln -s "$OUTSIDE/marker.txt" "$SYMSETTINGS/settings.json"
if bash "$INSTALL" --yes --agent-dir "$SYMSETTINGS" > "$TMP/symlink-settings.log" 2>&1; then
  fail "installer accepted a symlinked settings file"
fi
grep -q "symlinked settings file" "$TMP/symlink-settings.log" \
  || fail "settings symlink refusal not reported"
[[ "$(cat "$OUTSIDE/marker.txt")" == "protected" ]] \
  || fail "installer followed the settings symlink and wrote outside the agent dir"
echo "PASS: install rejects a symlinked settings.json without writing through it"

SYMU="$TMP/symlink-uninstall"
bash "$INSTALL" --yes --agent-dir "$SYMU" > /dev/null || fail "symlink-uninstall install failed"
mv "$SYMU/skills" "$SYMU/skills.saved"
ln -s "$OUTSIDE" "$SYMU/skills"
if bash "$UNINSTALL" --yes --agent-dir "$SYMU" > "$TMP/symlink-uninstall.log" 2>&1; then
  fail "uninstaller accepted a symlinked skills directory"
fi
[[ -f "$SYMU/.pi-dev-pack-state/manifest.txt" ]] || fail "symlink rejection damaged install state"
rm "$SYMU/skills"
mv "$SYMU/skills.saved" "$SYMU/skills"

STATE_DIR="$SYMU/.pi-dev-pack-state"
ln -s "$OUTSIDE" "$STATE_DIR/uninstalled-current"
if bash "$UNINSTALL" --yes --agent-dir "$SYMU" > "$TMP/symlink-archive.log" 2>&1; then
  fail "uninstaller accepted a symlinked archive directory"
fi
grep -q "symlink uninstall archive directory" "$TMP/symlink-archive.log" \
  || fail "archive symlink refusal not reported"
[[ -f "$STATE_DIR/manifest.txt" ]] || fail "archive symlink rejection damaged install state"
rm "$STATE_DIR/uninstalled-current"
echo "PASS: uninstall rejects symlinked skills dir and archive dir, state intact"

# 8. Injected one-shot mv failures: a mid-install failure rolls the agent dir
#    back byte-identically; a mid-uninstall failure restores the settings bytes
#    and every managed path.
make_mv_wrapper "$TMP/install-mv-wrapper"
INSTALL_RB="$TMP/install-rollback"
mkdir -p "$INSTALL_RB"
printf 'my file\n' > "$INSTALL_RB/notes.txt"
printf '{ "user": true }\n' > "$INSTALL_RB/settings.json"
snapshot "$INSTALL_RB" > "$TMP/install-rb.snapshot"
if PATH="$TMP/install-mv-wrapper:$PATH" MV_COUNT_FILE="$TMP/install-mv-count" MV_FAILED_FILE="$TMP/install-mv-failed" \
   bash "$INSTALL" --yes --agent-dir "$INSTALL_RB" > "$TMP/install-mv-rollback.log" 2>&1; then
  fail "installer ignored injected move failure"
fi
snapshot "$INSTALL_RB" > "$TMP/install-rb.after"
cmp -s "$TMP/install-rb.snapshot" "$TMP/install-rb.after" \
  || fail "install rollback did not restore the agent dir byte-identically"
[[ ! -e "$INSTALL_RB/.pi-dev-pack-state" ]] || fail "install rollback left state behind"
echo "PASS: injected install move failure: full byte-identical rollback with no state left"

make_mv_wrapper "$TMP/uninstall-mv-wrapper"
UNRB="$TMP/uninstall-rollback"
bash "$INSTALL" --yes --agent-dir "$UNRB" > /dev/null || fail "uninstall-rollback install failed"
cp "$UNRB/settings.json" "$TMP/unrb.pre-uninstall"
if PATH="$TMP/uninstall-mv-wrapper:$PATH" MV_COUNT_FILE="$TMP/uninstall-mv-count" MV_FAILED_FILE="$TMP/uninstall-mv-failed" \
   bash "$UNINSTALL" --yes --agent-dir "$UNRB" > "$TMP/uninstall-mv-rollback.log" 2>&1; then
  fail "uninstaller ignored injected filesystem failure"
fi
grep -q "uninstall failed at command" "$TMP/uninstall-mv-rollback.log" \
  || fail "failing uninstall command was not reported"
cmp -s "$UNRB/settings.json" "$TMP/unrb.pre-uninstall" \
  || fail "uninstall rollback did not restore the settings bytes"
[[ -f "$UNRB/agents/planner.md" ]] || fail "uninstall rollback lost a managed agent"
[[ -f "$UNRB/skills/lead-work/SKILL.md" ]] || fail "uninstall rollback lost a managed skill"
[[ -f "$UNRB/extensions/pi-dev-guard/index.ts" ]] || fail "uninstall rollback lost the extension"
[[ -f "$UNRB/.pi-dev-pack-state/manifest.txt" ]] || fail "uninstall rollback lost manifest"
echo "PASS: injected uninstall failure: settings bytes restored, all managed files intact"

# 9. Flags and sandboxing: --agent-dir (space and = forms), PI_CODING_AGENT_DIR,
#    tilde expansion, unknown/empty flags exit 2, missing HOME+env refuses,
#    uninstall without a manifest refuses, and the sandboxed HOME default
#    target (~/.pi) was never created.
FLAGDIR="$TMP/flag-eq"
bash "$INSTALL" --yes --agent-dir="$FLAGDIR" > /dev/null || fail "--agent-dir= form failed"
[[ "$(find "$FLAGDIR/skills" -mindepth 1 -maxdepth 1 -type d | wc -l | tr -d ' ')" == "22" ]] \
  || fail "--agent-dir= form did not install into the given dir"
bash "$UNINSTALL" --yes --agent-dir="$FLAGDIR" > /dev/null || fail "--agent-dir= uninstall failed"

ENVDIR="$TMP/env-dir"
PI_CODING_AGENT_DIR="$ENVDIR" bash "$INSTALL" --yes > /dev/null || fail "PI_CODING_AGENT_DIR was not honored"
[[ "$(find "$ENVDIR/agents" -maxdepth 1 -name '*.md' -type f | wc -l | tr -d ' ')" == "10" ]] \
  || fail "PI_CODING_AGENT_DIR install landed in the wrong dir"
PI_CODING_AGENT_DIR="$ENVDIR" bash "$UNINSTALL" --yes > /dev/null || fail "env uninstall failed"

TILDE="$TMP/tilde-check"
bash "$INSTALL" --yes --agent-dir '~/pi-tilde-test' > /dev/null || fail "tilde expansion failed"
[[ -f "$FAKEHOME/pi-tilde-test/agents/planner.md" ]] || fail "tilde path did not resolve under sandboxed HOME"
bash "$UNINSTALL" --yes --agent-dir '~/pi-tilde-test' > /dev/null || fail "tilde uninstall failed"

set +e
bash "$INSTALL" --config-dir "$TMP/never" --yes > "$TMP/unknown-flag.log" 2>&1
RC=$?
set -e
[[ "$RC" == "2" ]] || fail "expected exit 2 for an unknown flag, got $RC"
grep -q "Usage" "$TMP/unknown-flag.log" || fail "unknown flag did not print usage"
set +e
bash "$INSTALL" --agent-dir > "$TMP/empty-flag1.log" 2>&1
RC=$?
bash "$INSTALL" --agent-dir= --yes > "$TMP/empty-flag2.log" 2>&1
RC2=$?
bash "$INSTALL" --agent-dir "" --yes > "$TMP/empty-flag3.log" 2>&1
RC3=$?
bash "$UNINSTALL" --purge-foundation-ai --yes > "$TMP/unknown-flag2.log" 2>&1
RC4=$?
bash "$UNINSTALL" --config-dir "$TMP/never" --yes > "$TMP/unknown-flag3.log" 2>&1
RC5=$?
env -u HOME -u PI_CODING_AGENT_DIR bash "$INSTALL" --yes > "$TMP/nohome.log" 2>&1
RC6=$?
EMPTYDIR="$TMP/empty-dir"
mkdir -p "$EMPTYDIR"
bash "$UNINSTALL" --yes --agent-dir "$EMPTYDIR" > "$TMP/nomanifest.log" 2>&1
RC7=$?
set -e
[[ "$RC" == "2" && "$RC2" == "2" && "$RC3" == "2" ]] || fail "expected exit 2 for missing/empty --agent-dir values (got $RC/$RC2/$RC3)"
[[ "$RC4" == "2" && "$RC5" == "2" ]] || fail "expected exit 2 for unknown uninstall flags (got $RC4/$RC5)"
[[ "$RC6" == "1" ]] || fail "expected exit 1 when neither HOME nor PI_CODING_AGENT_DIR is available, got $RC6"
grep -q "PI_CODING_AGENT_DIR" "$TMP/nohome.log" || fail "no-HOME refusal did not mention PI_CODING_AGENT_DIR"
[[ "$RC7" == "1" ]] || fail "expected exit 1 when no pack manifest exists, got $RC7"
grep -q "no pack install manifest" "$TMP/nomanifest.log" || fail "missing-manifest refusal not reported"
echo "PASS: flags: --agent-dir (both forms), PI_CODING_AGENT_DIR, tilde expansion honored; unknown/empty flags exit 2; missing HOME/env refuses"

[[ ! -e "$FAKEHOME/.pi" ]] || fail "the default agent dir was touched (sandboxed HOME)"
echo "PASS: every scenario ran under --agent-dir or PI_CODING_AGENT_DIR; the sandboxed HOME default target was never created"

echo "PASS: pi installer collision safety, preflight rollback, injected-failure rollback (install and uninstall), symlink rejection, install, merge preservation, surgical uninstall, repeat install, uninstall, local-edit preservation, and flag handling"
