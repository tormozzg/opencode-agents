#!/usr/bin/env bash
# scripts/test-install.sh - lifecycle and safety tests for install.sh/uninstall.sh.
#
# Every scenario runs the installer/uninstaller with --config-dir pointing at a
# throwaway directory (mktemp -d). HOME is redirected to a sandbox so even a
# buggy default path can never touch the real ~/.config/opencode.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
INSTALL="$ROOT/install.sh"
UNINSTALL="$ROOT/uninstall.sh"
SNIPPET="$ROOT/opencode.jsonc.snippet"
TMP="$(mktemp -d)"
FAKEHOME="$TMP/fakehome"
mkdir -p "$FAKEHOME"
export HOME="$FAKEHOME"
trap 'rm -rf "$TMP"' EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }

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

# 1. Fresh install: the whole pack lands, the config is never touched, the
#    snippet is recorded for manual merging; uninstalling again removes every
#    managed path and keeps the snippet reference.
FRESH="$TMP/fresh"
bash "$INSTALL" --yes --config-dir "$FRESH" > "$TMP/fresh.log" || fail "fresh install failed"
[[ "$(find "$FRESH/agents" -maxdepth 1 -name '*.md' -type f | wc -l | tr -d ' ')" == "10" ]] \
  || fail "expected 10 agent files after fresh install"
[[ "$(find "$FRESH/skills" -mindepth 1 -maxdepth 1 -type d | wc -l | tr -d ' ')" == "25" ]] \
  || fail "expected 25 skill directories after fresh install"
[[ ! -e "$FRESH/opencode.jsonc" && ! -e "$FRESH/opencode.json" ]] \
  || fail "fresh install created a config file"
cmp -s "$FRESH/.opencode-subagents-state/snippet.json" "$SNIPPET" \
  || fail "installer state does not hold an exact snippet copy"
[[ -z "$(find "$FRESH" -name '*foundation-ai*')" ]] || fail "a .foundation-ai* path was created"
[[ -z "$(find "$FRESH" -name '.opencode-subagents-stage-*')" ]] || fail "stage directory left behind"
echo "PASS: fresh install: 10 agents, 25 skills, no config touched, snippet recorded, no foundation-ai leftovers"

bash "$UNINSTALL" --yes --config-dir "$FRESH" > "$TMP/fresh-uninstall.log" || fail "fresh uninstall failed"
[[ -z "$(find "$FRESH/agents" -name '*.md' -type f 2>/dev/null)" ]] || fail "managed agent remained after uninstall"
[[ ! -d "$FRESH/skills/plan-work" ]] || fail "managed skill remained after uninstall"
grep -q "was never modified" "$TMP/fresh-uninstall.log" || fail "uninstall did not report a hands-off config"
[[ -f "$FRESH/.opencode-subagents-state/snippet.json" ]] || fail "snippet reference did not survive uninstall"
[[ -f "$FRESH/.opencode-subagents-state/owner" ]] || fail "backup state lost its ownership marker"
[[ ! -f "$FRESH/.opencode-subagents-state/manifest.txt" ]] || fail "install manifest remained after uninstall"
echo "PASS: fresh uninstall: pack files fully removed, snippet reference and ownership marker kept"

# 2. The installer never touches an existing config: foreign agent keys,
#    unrelated top-level keys, and foreign skills.paths entries stay
#    byte-identical, and a second install is idempotent.
MERGE="$TMP/merge"
mkdir -p "$MERGE"
cat > "$MERGE/opencode.jsonc" <<'JSON'
{
  "theme": "dark",
  "agent": {
    "team-lead": { "model": "user/team-lead-model" },
    "custom-agent": { "description": "user's own agent", "mode": "subagent" }
  },
  "skills": {
    "paths": ["~/.config/opencode/skills/foreign-skill/SKILL.md"]
  }
}
JSON
cp "$MERGE/opencode.jsonc" "$TMP/merge.seed"
bash "$INSTALL" --yes --config-dir "$MERGE" > /dev/null || fail "merge install #1 failed"
bash "$INSTALL" --yes --config-dir "$MERGE" > /dev/null || fail "merge install #2 failed"
cmp -s "$MERGE/opencode.jsonc" "$TMP/merge.seed" \
  || fail "installer modified an existing config file"
[[ -z "$(find "$MERGE" -maxdepth 1 -name 'opencode.jsonc.backup-*')" ]] \
  || fail "installer created a config backup"
cmp -s "$MERGE/.opencode-subagents-state/snippet.json" "$SNIPPET" \
  || fail "reinstall did not refresh the snippet reference"
echo "PASS: installer never touches the config (foreign keys intact, idempotent, no backups)"

# 3. An unparseable config does not block the install: the installer never
#    reads it, so the install succeeds and the file stays byte-identical.
BAD="$TMP/badconfig"
mkdir -p "$BAD"
printf '{ this is not json\n' > "$BAD/opencode.jsonc"
cp "$BAD/opencode.jsonc" "$TMP/badconfig.seed"
bash "$INSTALL" --yes --config-dir "$BAD" > "$TMP/badconfig.log" 2>&1 \
  || fail "installer let an unparseable config block the install"
[[ "$(find "$BAD/agents" -maxdepth 1 -name '*.md' -type f | wc -l | tr -d ' ')" == "10" ]] \
  || fail "unparseable config prevented the agent install"
cmp -s "$BAD/opencode.jsonc" "$TMP/badconfig.seed" || fail "config was modified by the install"
bash "$UNINSTALL" --yes --config-dir "$BAD" > /dev/null || fail "uninstall with an unparseable config failed"
cmp -s "$BAD/opencode.jsonc" "$TMP/badconfig.seed" || fail "config was modified by the uninstall"
[[ -z "$(find "$BAD/agents" -name '*.md' -type f 2>/dev/null)" ]] || fail "managed agent remained after uninstall"
echo "PASS: unparseable config: install and uninstall succeed, config byte-identical"

# 4. Uninstall leaves config keys alone: pack entries the user merged by hand
#    and foreign entries all stay byte-identical.
SURG="$TMP/surgical"
mkdir -p "$SURG"
printf '{"agent":{"worker":{"description":"pack entry","skill":"execute-work"},"user-extra":{"description":"user own"}},"skills":{"paths":["~/.config/opencode/skills/foreign-skill/SKILL.md"]}}\n' \
  > "$SURG/opencode.jsonc"
cp "$SURG/opencode.jsonc" "$TMP/surgical.seed"
bash "$INSTALL" --yes --config-dir "$SURG" > /dev/null || fail "surgical install failed"
bash "$UNINSTALL" --yes --config-dir "$SURG" > "$TMP/surgical-uninstall.log" || fail "surgical uninstall failed"
cmp -s "$SURG/opencode.jsonc" "$TMP/surgical.seed" \
  || fail "uninstall modified the config file"
grep -q "was never modified" "$TMP/surgical-uninstall.log" || fail "uninstall did not report a hands-off config"
[[ -f "$SURG/.opencode-subagents-state/snippet.json" ]] || fail "snippet reference lost after uninstall"
echo "PASS: uninstall leaves config keys alone (pack and foreign entries byte-identical)"

# 5. A collision must abort without overwriting foreign data or creating state.
COLLISION="$TMP/collision"
mkdir -p "$COLLISION/agents"
printf 'foreign-agent\n' > "$COLLISION/agents/planner.md"
if bash "$INSTALL" --yes --config-dir "$COLLISION" > /dev/null 2>&1; then
  fail "installer accepted an unowned name collision"
fi
[[ "$(cat "$COLLISION/agents/planner.md")" == "foreign-agent" ]] || fail "collision file changed"
[[ ! -e "$COLLISION/.opencode-subagents-state" ]] || fail "collision created installer state"
[[ ! -e "$COLLISION/opencode.jsonc" ]] || fail "collision created a config file"
echo "PASS: collision safety: unowned planner.md refused, nothing created"

# 6. A blocking parent file must be refused in preflight, leaving nothing behind.
PREFLIGHT="$TMP/preflight"
mkdir -p "$PREFLIGHT/skills"
printf 'protected-parent-file\n' > "$PREFLIGHT/skills/plan-work"
if bash "$INSTALL" --yes --config-dir "$PREFLIGHT" > "$TMP/preflight.log" 2>&1; then
  fail "installer unexpectedly succeeded with a blocking parent file"
fi
[[ ! -e "$PREFLIGHT/agents/planner.md" ]] || fail "preflight rejection left an agent behind"
[[ ! -d "$PREFLIGHT/skills/execute-work" ]] || fail "preflight rejection left a skill behind"
[[ "$(cat "$PREFLIGHT/skills/plan-work")" == "protected-parent-file" ]] || fail "blocking file changed"
[[ ! -e "$PREFLIGHT/.opencode-subagents-state" ]] || fail "preflight rejection left installer state behind"
[[ ! -e "$PREFLIGHT/opencode.jsonc" ]] || fail "preflight rejection created a config file"
echo "PASS: preflight rejection: blocking parent file refused, nothing installed"

# 7. A one-shot mv failure during installation must roll back every installed
#    path and the state directory (no config involvement at all).
make_mv_wrapper "$TMP/install-mv-wrapper"
INSTALL_RB="$TMP/install-rollback"
mkdir -p "$INSTALL_RB"
if PATH="$TMP/install-mv-wrapper:$PATH" MV_COUNT_FILE="$TMP/install-mv-count" MV_FAILED_FILE="$TMP/install-mv-failed" \
   bash "$INSTALL" --yes --config-dir "$INSTALL_RB" > "$TMP/install-mv-rollback.log" 2>&1; then
  fail "installer ignored injected move failure"
fi
[[ -z "$(find "$INSTALL_RB/agents" -name '*.md' -type f 2>/dev/null)" ]] || fail "installer rollback left an agent behind"
[[ ! -d "$INSTALL_RB/skills/plan-work" ]] || fail "installer rollback left a skill behind"
[[ ! -e "$INSTALL_RB/.opencode-subagents-state" ]] || fail "installer rollback left state behind"
[[ ! -e "$INSTALL_RB/opencode.jsonc" ]] || fail "installer rollback left a config file behind"
[[ -z "$(find "$INSTALL_RB" -name '.opencode-subagents-stage-*')" ]] || fail "installer rollback left a stage dir behind"
echo "PASS: injected install move failure: full rollback with no files, state, or config left"

# 8. Reject symlinked managed parent directories before writing outside the
#    config dir. $OUTSIDE is reused by the uninstall scenarios below.
SYMLINK_CONFIG="$TMP/symlink-config"
OUTSIDE="$TMP/outside"
mkdir -p "$SYMLINK_CONFIG" "$OUTSIDE"
printf 'protected\n' > "$OUTSIDE/planner.md"
ln -s "$OUTSIDE" "$SYMLINK_CONFIG/agents"
if bash "$INSTALL" --yes --config-dir "$SYMLINK_CONFIG" > "$TMP/symlink-install.log" 2>&1; then
  fail "installer accepted a symlinked agents directory"
fi
[[ "$(cat "$OUTSIDE/planner.md")" == "protected" ]] || fail "installer changed data outside the config dir"
[[ ! -e "$SYMLINK_CONFIG/.opencode-subagents-state" ]] || fail "symlink rejection left installer state"
[[ ! -e "$SYMLINK_CONFIG/opencode.jsonc" ]] || fail "symlink rejection created a config file"
echo "PASS: install rejects a symlinked agents directory without touching data outside the config dir"

# 9. Full lifecycle in a disposable config holding unrelated user data:
#    install, reinstall, symlink refusals, injected uninstall failure with
#    config rollback, surgical uninstall, clean reinstall, uninstall again.
CONFIG="$TMP/lifecycle"
mkdir -p "$CONFIG/agents"
printf 'my-agent\n' > "$CONFIG/agents/my-agent.md"
printf '{\n  "model": "example/model"\n}\n' > "$CONFIG/opencode.jsonc"
cp "$CONFIG/opencode.jsonc" "$TMP/lifecycle.config-seed"
bash "$INSTALL" --yes --config-dir "$CONFIG" > /dev/null || fail "lifecycle install #1 failed"
cmp -s "$CONFIG/opencode.jsonc" "$TMP/lifecycle.config-seed" \
  || fail "install modified the config file"
[[ -f "$CONFIG/agents/planner.md" ]] || fail "agent not installed"
[[ -f "$CONFIG/agents/security-reviewer.md" ]] || fail "security-reviewer agent not installed"
[[ -f "$CONFIG/skills/backend-engineering/SKILL.md" ]] || fail "backend-engineering skill not installed"
[[ -f "$CONFIG/skills/security-review/SKILL.md" ]] || fail "security-review skill not installed"
[[ -f "$CONFIG/skills/technical-writing/SKILL.md" ]] || fail "technical-writing skill not installed"
[[ -f "$CONFIG/skills/grill-me/SKILL.md" ]] || fail "grill-me skill not installed"
[[ -f "$CONFIG/skills/write-issue/SKILL.md" ]] || fail "write-issue skill not installed"
[[ -f "$CONFIG/skills/write-note/SKILL.md" ]] || fail "write-note skill not installed"
[[ "$(cat "$CONFIG/agents/my-agent.md")" == "my-agent" ]] || fail "unrelated agent was changed"

bash "$INSTALL" --yes --config-dir "$CONFIG" > /dev/null || fail "lifecycle reinstall failed"
cmp -s "$CONFIG/opencode.jsonc" "$TMP/lifecycle.config-seed" \
  || fail "reinstall modified the config file"

printf 'local-edit\n' > "$CONFIG/skills/review-code/USER.md"
# Reject symlinked parents before moving any managed files.
mv "$CONFIG/agents" "$CONFIG/agents.saved"
ln -s "$OUTSIDE" "$CONFIG/agents"
if bash "$UNINSTALL" --yes --config-dir "$CONFIG" > "$TMP/symlink-uninstall.log" 2>&1; then
  fail "uninstaller accepted a symlinked agents directory"
fi
[[ -f "$CONFIG/.opencode-subagents-state/manifest.txt" ]] || fail "symlink rejection damaged install state"
rm "$CONFIG/agents"
mv "$CONFIG/agents.saved" "$CONFIG/agents"

# Reject a symlinked uninstall archive directory.
STATE_DIR="$CONFIG/.opencode-subagents-state"
ln -s "$OUTSIDE" "$STATE_DIR/uninstalled-current"
if bash "$UNINSTALL" --yes --config-dir "$CONFIG" > "$TMP/symlink-archive.log" 2>&1; then
  fail "uninstaller accepted a symlinked archive directory"
fi
grep -q "symlink uninstall archive directory" "$TMP/symlink-archive.log" || fail "archive symlink refusal not reported"
[[ -f "$STATE_DIR/manifest.txt" ]] || fail "archive symlink rejection damaged install state"
rm "$STATE_DIR/uninstalled-current"

# Inject a one-shot mv failure after uninstall has moved several managed paths;
# the config is never touched, and every managed path must come back.
make_mv_wrapper "$TMP/uninstall-mv-wrapper"
cp "$CONFIG/opencode.jsonc" "$TMP/lifecycle.pre-uninstall"
if PATH="$TMP/uninstall-mv-wrapper:$PATH" MV_COUNT_FILE="$TMP/uninstall-mv-count" MV_FAILED_FILE="$TMP/uninstall-mv-failed" \
   bash "$UNINSTALL" --yes --config-dir "$CONFIG" > "$TMP/uninstall-mv-rollback.log" 2>&1; then
  fail "uninstaller ignored injected filesystem failure"
fi
grep -q "uninstall failed at command" "$TMP/uninstall-mv-rollback.log" || fail "failing uninstall command was not reported"
cmp -s "$CONFIG/opencode.jsonc" "$TMP/lifecycle.pre-uninstall" || fail "uninstall touched the config bytes"
[[ -f "$CONFIG/agents/planner.md" ]] || fail "uninstall rollback lost a managed agent"
[[ -f "$CONFIG/skills/review-code/SKILL.md" ]] || fail "uninstall rollback lost a managed skill"
[[ -f "$CONFIG/skills/review-code/USER.md" ]] || fail "uninstall rollback lost local edit"
[[ -f "$STATE_DIR/manifest.txt" ]] || fail "uninstall rollback lost manifest"

bash "$UNINSTALL" --yes --config-dir "$CONFIG" > /dev/null || fail "lifecycle uninstall failed"
[[ ! -e "$CONFIG/agents/planner.md" ]] || fail "managed agent remained after uninstall"
[[ ! -d "$CONFIG/skills/review-code" ]] || fail "managed skill remained after uninstall"
[[ "$(cat "$CONFIG/agents/my-agent.md")" == "my-agent" ]] || fail "user agent was not preserved"
python3 - "$CONFIG" <<'PY' || fail "lifecycle uninstall config check failed"
import json, pathlib, sys
cfg = json.loads((pathlib.Path(sys.argv[1]) / "opencode.jsonc").read_text(encoding="utf-8"))
assert cfg.get("model") == "example/model", "user top-level model lost"
assert "agent" not in cfg, "pack agent keys appeared in the config"
assert "skills" not in cfg, "pack skills.paths entries appeared in the config"
PY
[[ ! -f "$STATE_DIR/manifest.txt" ]] || fail "install manifest remained after uninstall"
[[ -f "$STATE_DIR/owner" ]] || fail "backup state lost its ownership marker"

# 10. A clean reinstall after uninstall must work and remain uninstallable.
bash "$INSTALL" --yes --config-dir "$CONFIG" > /dev/null || fail "lifecycle reinstall #2 failed"
[[ -f "$CONFIG/agents/planner.md" ]] || fail "reinstall after uninstall did not restore managed files"
[[ -f "$CONFIG/skills/backend-engineering/SKILL.md" ]] || fail "reinstall omitted backend-engineering skill"
cmp -s "$CONFIG/opencode.jsonc" "$TMP/lifecycle.config-seed" \
  || fail "reinstall modified the config file"
bash "$UNINSTALL" --yes --config-dir "$CONFIG" > /dev/null || fail "lifecycle uninstall #2 failed"
[[ ! -e "$CONFIG/agents/planner.md" ]] || fail "second uninstall left managed files behind"
find "$STATE_DIR/uninstalled-current" -name USER.md -type f | grep -q . \
  || fail "local edits inside managed content were not preserved"
[[ -f "$STATE_DIR/snippet.json" ]] || fail "snippet reference did not survive the second uninstall"
echo "PASS: lifecycle: install, reinstall, symlink refusals, uninstall rollback, hands-off config, reinstall, uninstall, local edits preserved"

# 11. Every scenario ran with --config-dir under a sandboxed HOME; the default
#     target must never exist.
[[ ! -e "$FAKEHOME/.config/opencode" ]] || fail "the default config dir was touched (sandboxed HOME)"
echo "PASS: every scenario ran under --config-dir; the sandboxed HOME default target was never created"

# ---------------------------------------------------------------------------
# Foundation AI purge mode (--purge-foundation-ai): removes the previous
# 11-agent pack's leftovers by exact name without needing any lean-pack
# state. Scenarios 12-17; every run uses a throwaway --config-dir.

PURGE_AGENTS=(hari-seldon daniel-olivaw giskard-reventlov dors-venabili
  kelden-amadiro vasiliya-aliena elijah-baley hugo-amaryl han-fastolfe
  golan-trevize jothan-leebig)

make_foundation_config() {
  local dir="$1" name
  mkdir -p "$dir/agents" "$dir/.foundation-ai-state" "$dir/foundation-ai/protocols" \
    "$dir/skills/lead-work" "$dir/skills/my-skill" \
    "$dir/skills/plan-validation" "$dir/skills/project-management" \
    "$dir/skills/security-advisory"
  for name in "${PURGE_AGENTS[@]}"; do
    printf '%s agent\n' "$name" > "$dir/agents/$name.md"
  done
  printf 'my own agent\n' > "$dir/agents/my-own.md"
  for name in plan-validation project-management security-advisory; do
    printf 'foundation skill: %s\n' "$name" > "$dir/skills/$name/SKILL.md"
  done
  printf 'lean shared skill marker\n' > "$dir/skills/lead-work/marker.txt"
  printf 'foreign skill\n' > "$dir/skills/my-skill/SKILL.md"
  printf 'protocol text\n' > "$dir/foundation-ai/protocols/security-policy.md"
  printf '{ "old": true }\n' > "$dir/foundation-ai/opencode.jsonc.fragment"
  printf 'old-pack-state\n' > "$dir/.foundation-ai-state/manifest"
  cat > "$dir/opencode.jsonc" <<'JSON'
{
  "theme": "dark",
  "default_agent": "hari-seldon",
  "subagent_depth": 2,
  "agent": {
    "hari-seldon": { "description": "old pack" },
    "hugo-amaryl": { "description": "old pack" },
    "my-own": { "description": "user's own agent", "mode": "subagent" }
  },
  "skills": {
    "paths": [
      "~/.config/opencode/skills/plan-validation/SKILL.md",
      "~/.config/opencode/skills/my-skill/SKILL.md"
    ]
  }
}
JSON
}

# 12. Full purge (T1): Foundation files and config keys go by exact name;
#     foreign data, .foundation-ai-state, subagent_depth, and the shared-name
#     skill dir survive; the backup holds everything removed.
PURGE="$TMP/purge"
make_foundation_config "$PURGE"
cp "$PURGE/opencode.jsonc" "$TMP/purge.seed-config"
bash "$UNINSTALL" --purge-foundation-ai --yes --config-dir "$PURGE" > "$TMP/purge.log" \
  || fail "purge run failed"
for name in "${PURGE_AGENTS[@]}"; do
  [[ ! -e "$PURGE/agents/$name.md" ]] || fail "purge left an old agent file: $name.md"
done
for name in plan-validation project-management security-advisory; do
  [[ ! -e "$PURGE/skills/$name" ]] || fail "purge left a Foundation skill dir: $name"
done
[[ ! -e "$PURGE/foundation-ai" ]] || fail "purge left foundation-ai/ behind"
[[ "$(cat "$PURGE/agents/my-own.md")" == "my own agent" ]] || fail "purge touched a foreign agent"
[[ "$(cat "$PURGE/skills/lead-work/marker.txt")" == "lean shared skill marker" ]] \
  || fail "purge touched shared-name skills/lead-work"
[[ "$(cat "$PURGE/skills/my-skill/SKILL.md")" == "foreign skill" ]] || fail "purge touched a foreign skill"
[[ "$(cat "$PURGE/.foundation-ai-state/manifest")" == "old-pack-state" ]] \
  || fail "purge touched .foundation-ai-state"
grep -q "foundation-ai-state" "$TMP/purge.log" || fail "purge did not report leaving .foundation-ai-state"
grep -q "subagent_depth" "$TMP/purge.log" || fail "purge did not report leaving subagent_depth"
grep -q "removed agents/hari-seldon.md" "$TMP/purge.log" || fail "purge did not report per-item removals"
python3 - "$PURGE" <<'PY' || fail "purge config check failed"
import json, pathlib, sys
cfg = json.loads((pathlib.Path(sys.argv[1]) / "opencode.jsonc").read_text(encoding="utf-8"))
assert cfg.get("theme") == "dark", "unrelated top-level key lost"
assert cfg.get("subagent_depth") == 2, "subagent_depth was removed"
assert "default_agent" not in cfg, "default_agent naming a Foundation agent remained"
agents = cfg.get("agent") or {}
assert set(agents) == {"my-own"}, f"unexpected agent keys after purge: {sorted(agents)}"
assert (cfg.get("skills") or {}).get("paths") == \
    ["~/.config/opencode/skills/my-skill/SKILL.md"], "foreign skills.paths entry not preserved"
PY
[[ "$(find "$PURGE/.opencode-subagents-state" -maxdepth 1 -type d -name 'purge-*' | wc -l | tr -d ' ')" == "1" ]] \
  || fail "expected exactly one purge backup directory"
PURGE_BACKUP="$(find "$PURGE/.opencode-subagents-state" -maxdepth 1 -type d -name 'purge-*')"
[[ "$(find "$PURGE_BACKUP/agents" -maxdepth 1 -name '*.md' -type f | wc -l | tr -d ' ')" == "11" ]] \
  || fail "purge backup does not hold the 11 agent files"
for name in plan-validation project-management security-advisory; do
  [[ -f "$PURGE_BACKUP/skills/$name/SKILL.md" ]] || fail "purge backup lost skills/$name"
done
[[ -f "$PURGE_BACKUP/foundation-ai/protocols/security-policy.md" ]] \
  || fail "purge backup lost the protocol file"
[[ -f "$PURGE_BACKUP/foundation-ai/opencode.jsonc.fragment" ]] \
  || fail "purge backup lost the fragment"
cmp -s "$PURGE_BACKUP/config-before" "$TMP/purge.seed-config" \
  || fail "purge backup lost the pre-edit config"
echo "PASS: purge: Foundation files and config keys removed by exact name; foreign data, notes, and backup intact"

# 13. Empty config dir (T2): exit 0, absolutely nothing created.
PURGE_EMPTY="$TMP/purge-empty"
mkdir -p "$PURGE_EMPTY"
bash "$UNINSTALL" --purge-foundation-ai --yes --config-dir "$PURGE_EMPTY" \
  > "$TMP/purge-empty.log" || fail "purge on an empty config dir failed"
[[ -z "$(find "$PURGE_EMPTY" -mindepth 1)" ]] || fail "purge created something in an empty config dir"
grep -q "Nothing to purge" "$TMP/purge-empty.log" || fail "purge did not report nothing to purge"
echo "PASS: purge on an empty config dir: exit 0, nothing created"

# 14. Unparseable config (T3): files still removed, config byte-identical,
#     a clear note printed, exit 0.
PURGE_BAD="$TMP/purge-badconfig"
make_foundation_config "$PURGE_BAD"
printf '{ this is not json\n' > "$PURGE_BAD/opencode.jsonc"
cp "$PURGE_BAD/opencode.jsonc" "$TMP/purge-bad.seed"
bash "$UNINSTALL" --purge-foundation-ai --yes --config-dir "$PURGE_BAD" > "$TMP/purge-bad.log" 2>&1 \
  || fail "purge with an unparseable config must still exit 0"
grep -q "not valid JSON" "$TMP/purge-bad.log" || fail "unparseable-config purge did not print a note"
[[ ! -e "$PURGE_BAD/agents/hari-seldon.md" ]] \
  || fail "purge skipped files because the config was unparseable"
[[ ! -e "$PURGE_BAD/foundation-ai" ]] \
  || fail "purge skipped foundation-ai because the config was unparseable"
cmp -s "$PURGE_BAD/opencode.jsonc" "$TMP/purge-bad.seed" \
  || fail "unparseable config was modified by purge"
find "$PURGE_BAD/.opencode-subagents-state" -name 'hari-seldon.md' | grep -q . \
  || fail "purge backup missing after an unparseable-config purge"
echo "PASS: purge with an unparseable config: files removed, config byte-identical, note printed"

# 15. A default_agent naming a non-Foundation agent (T4) must stay.
PURGE_DA="$TMP/purge-default-agent"
mkdir -p "$PURGE_DA/agents"
printf 'old agent\n' > "$PURGE_DA/agents/hari-seldon.md"
cat > "$PURGE_DA/opencode.jsonc" <<'JSON'
{
  "default_agent": "team-lead",
  "agent": {
    "hari-seldon": { "description": "old pack" },
    "keep-me": { "description": "user's own agent" }
  }
}
JSON
bash "$UNINSTALL" --purge-foundation-ai --yes --config-dir "$PURGE_DA" > "$TMP/purge-da.log" \
  || fail "purge with a foreign default_agent failed"
[[ ! -e "$PURGE_DA/agents/hari-seldon.md" ]] || fail "purge did not remove the old agent file"
python3 - "$PURGE_DA" <<'PY' || fail "purge default_agent check failed"
import json, pathlib, sys
cfg = json.loads((pathlib.Path(sys.argv[1]) / "opencode.jsonc").read_text(encoding="utf-8"))
assert cfg.get("default_agent") == "team-lead", "foreign default_agent was removed"
assert set(cfg.get("agent") or {}) == {"keep-me"}, "unexpected agent keys after purge"
PY
echo "PASS: purge keeps a default_agent that names a non-Foundation agent"

# 16. Purge mode never runs the normal lean-pack uninstall (T5). The CLI has
#     no separate normal-uninstall flag to conflict with (normal mode is the
#     no-flag default), so a repeated purge flag is the rejected usage error,
#     and a purge run over a lean-pack install proves the lean pack survives.
PURGE_DUP="$TMP/purge-duplicate"
make_foundation_config "$PURGE_DUP"
set +e
bash "$UNINSTALL" --purge-foundation-ai --purge-foundation-ai --yes --config-dir "$PURGE_DUP" \
  > "$TMP/purge-dup.log" 2>&1
PURGE_DUP_RC=$?
set -e
[[ "$PURGE_DUP_RC" == "2" ]] \
  || fail "expected usage error exit 2 for a repeated purge flag, got $PURGE_DUP_RC"
[[ "$(cat "$PURGE_DUP/agents/hari-seldon.md")" == "hari-seldon agent" ]] \
  || fail "the rejected purge invocation changed files"

PURGE_LEAN="$TMP/purge-vs-lean"
mkdir -p "$PURGE_LEAN"
# The installer no longer creates or merges a config, so the test seeds the
# lean-pack keys (straight from the snippet) plus old-pack keys itself.
bash "$INSTALL" --yes --config-dir "$PURGE_LEAN" > /dev/null \
  || fail "lean install for the purge test failed"
[[ ! -e "$PURGE_LEAN/opencode.jsonc" ]] || fail "lean install created a config file"
python3 - "$PURGE_LEAN" "$SNIPPET" <<'PY' || fail "could not seed lean-pack config keys"
import json, pathlib, sys
snippet = json.loads(pathlib.Path(sys.argv[2]).read_text(encoding="utf-8"))
cfg = {
    "theme": "dark",
    "subagent_depth": 2,
    "agent": dict(snippet["agent"]),
    "skills": {"paths": list(snippet["skills"]["paths"])},
}
cfg["agent"]["hari-seldon"] = {"description": "old pack"}
cfg["agent"]["hugo-amaryl"] = {"description": "old pack"}
cfg["default_agent"] = "hari-seldon"
cfg["skills"]["paths"].append("~/.config/opencode/skills/plan-validation/SKILL.md")
(pathlib.Path(sys.argv[1]) / "opencode.jsonc").write_text(
    json.dumps(cfg, indent=2) + "\n", encoding="utf-8")
PY
for name in "${PURGE_AGENTS[@]}"; do
  printf '%s agent\n' "$name" > "$PURGE_LEAN/agents/$name.md"
done
for name in plan-validation project-management security-advisory; do
  mkdir -p "$PURGE_LEAN/skills/$name"
  printf 'foundation skill: %s\n' "$name" > "$PURGE_LEAN/skills/$name/SKILL.md"
done
mkdir -p "$PURGE_LEAN/foundation-ai/protocols"
printf 'protocol text\n' > "$PURGE_LEAN/foundation-ai/protocols/security-policy.md"
printf '{ "old": true }\n' > "$PURGE_LEAN/foundation-ai/opencode.jsonc.fragment"
bash "$UNINSTALL" --purge-foundation-ai --yes --config-dir "$PURGE_LEAN" > "$TMP/purge-lean.log" \
  || fail "purge on a lean-pack config dir failed"
for name in planner team-lead security-reviewer; do
  [[ -f "$PURGE_LEAN/agents/$name.md" ]] || fail "purge removed a lean-pack agent: $name.md"
done
[[ -f "$PURGE_LEAN/skills/execute-work/SKILL.md" ]] || fail "purge removed a lean-pack skill"
[[ -f "$PURGE_LEAN/.opencode-subagents-state/manifest.txt" ]] \
  || fail "purge damaged the lean install manifest"
[[ -f "$PURGE_LEAN/.opencode-subagents-state/owner" ]] \
  || fail "purge damaged the lean ownership marker"
[[ ! -e "$PURGE_LEAN/foundation-ai" ]] || fail "purge left foundation-ai/ behind"
python3 - "$PURGE_LEAN" <<'PY' || fail "purge-vs-lean config check failed"
import json, pathlib, sys
cfg = json.loads((pathlib.Path(sys.argv[1]) / "opencode.jsonc").read_text(encoding="utf-8"))
agents = cfg.get("agent") or {}
assert len(agents) == 10, f"expected 10 lean agent keys after purge, got {len(agents)}"
assert "hari-seldon" not in agents and "hugo-amaryl" not in agents, "old-pack agent keys remained"
assert "default_agent" not in cfg, "old-pack default_agent remained"
assert cfg.get("subagent_depth") == 2, "subagent_depth was removed"
paths = (cfg.get("skills") or {}).get("paths") or []
assert sum(1 for p in paths if p.endswith("plan-validation/SKILL.md")) == 0, "old-pack path remained"
assert len(paths) == 25, f"expected 25 skills.paths entries after purge, got {len(paths)}"
PY
echo "PASS: purge flag usage-checked; a purge run leaves the installed lean pack fully intact"

# 17. An injected mv failure mid-purge (T6) rolls back the config bytes,
#     every moved file, and the backup/state directory.
make_mv_wrapper "$TMP/purge-mv-wrapper"
PURGE_RB="$TMP/purge-rollback"
make_foundation_config "$PURGE_RB"
cp "$PURGE_RB/opencode.jsonc" "$TMP/purge-rollback.seed"
if PATH="$TMP/purge-mv-wrapper:$PATH" MV_COUNT_FILE="$TMP/purge-mv-count" MV_FAILED_FILE="$TMP/purge-mv-failed" \
   bash "$UNINSTALL" --purge-foundation-ai --yes --config-dir "$PURGE_RB" \
   > "$TMP/purge-rollback.log" 2>&1; then
  fail "purge ignored an injected move failure"
fi
grep -q "purge failed at command" "$TMP/purge-rollback.log" \
  || fail "the failing purge command was not reported"
cmp -s "$PURGE_RB/opencode.jsonc" "$TMP/purge-rollback.seed" \
  || fail "purge rollback did not restore the config bytes"
for name in "${PURGE_AGENTS[@]}"; do
  [[ "$(cat "$PURGE_RB/agents/$name.md")" == "$name agent" ]] \
    || fail "purge rollback lost agents/$name.md"
done
for name in plan-validation project-management security-advisory; do
  [[ -f "$PURGE_RB/skills/$name/SKILL.md" ]] || fail "purge rollback lost skills/$name"
done
[[ "$(cat "$PURGE_RB/skills/lead-work/marker.txt")" == "lean shared skill marker" ]] \
  || fail "purge rollback lost skills/lead-work"
[[ -f "$PURGE_RB/foundation-ai/protocols/security-policy.md" ]] \
  || fail "purge rollback lost the protocol file"
[[ -f "$PURGE_RB/foundation-ai/opencode.jsonc.fragment" ]] \
  || fail "purge rollback lost the fragment"
[[ "$(cat "$PURGE_RB/.foundation-ai-state/manifest")" == "old-pack-state" ]] \
  || fail "purge rollback lost .foundation-ai-state"
[[ ! -e "$PURGE_RB/.opencode-subagents-state" ]] \
  || fail "purge rollback left state/backup directories behind"
echo "PASS: injected purge move failure: config bytes, all files, and state fully restored"

echo "PASS: installer collision safety, preflight rollback, injected-failure rollback, symlink rejection, install, hands-off config, uninstall, repeat install, user-data preservation, and foundation-ai purge mode"
