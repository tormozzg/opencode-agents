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

# 1. Fresh install: the whole pack lands, the config is merged, no old-pack
#    leftovers; uninstalling again removes every managed path and config key.
FRESH="$TMP/fresh"
bash "$INSTALL" --yes --config-dir "$FRESH" > "$TMP/fresh.log" || fail "fresh install failed"
[[ "$(find "$FRESH/agents" -maxdepth 1 -name '*.md' -type f | wc -l | tr -d ' ')" == "10" ]] \
  || fail "expected 10 agent files after fresh install"
[[ "$(find "$FRESH/skills" -mindepth 1 -maxdepth 1 -type d | wc -l | tr -d ' ')" == "22" ]] \
  || fail "expected 22 skill directories after fresh install"
python3 - "$FRESH" <<'PY' || fail "fresh config merge check failed"
import json, pathlib, sys
cfg = json.loads((pathlib.Path(sys.argv[1]) / "opencode.jsonc").read_text(encoding="utf-8"))
agents = cfg.get("agent") or {}
paths = (cfg.get("skills") or {}).get("paths") or []
assert len(agents) == 10, f"expected 10 agent keys, got {len(agents)}"
assert len(paths) == 22, f"expected 22 skills.paths entries, got {len(paths)}"
assert len(set(paths)) == len(paths), "duplicate skills.paths entries"
PY
[[ -z "$(find "$FRESH" -name '*foundation-ai*')" ]] || fail "a .foundation-ai* path was created"
[[ -z "$(find "$FRESH" -name '.opencode-subagents-stage-*')" ]] || fail "stage directory left behind"
echo "PASS: fresh install: 10 agents, 22 skills, merged config, no foundation-ai leftovers"

bash "$UNINSTALL" --yes --config-dir "$FRESH" > "$TMP/fresh-uninstall.log" || fail "fresh uninstall failed"
[[ -z "$(find "$FRESH/agents" -name '*.md' -type f 2>/dev/null)" ]] || fail "managed agent remained after uninstall"
[[ ! -d "$FRESH/skills/plan-work" ]] || fail "managed skill remained after uninstall"
python3 - "$FRESH" <<'PY' || fail "fresh uninstall config check failed"
import json, pathlib, sys
cfg = json.loads((pathlib.Path(sys.argv[1]) / "opencode.jsonc").read_text(encoding="utf-8"))
assert "agent" not in cfg, "agent block remained after uninstall"
assert "skills" not in cfg, "skills block remained after uninstall"
PY
[[ -f "$FRESH/.opencode-subagents-state/owner" ]] || fail "backup state lost its ownership marker"
[[ ! -f "$FRESH/.opencode-subagents-state/manifest.txt" ]] || fail "install manifest remained after uninstall"
echo "PASS: fresh uninstall: pack files and config keys fully removed, ownership marker kept"

# 2. Merge preserves the user's data: a foreign agent key, an unrelated
#    top-level key, a model key inside agent.team-lead, and a foreign
#    skills.paths entry all survive; a second install is idempotent.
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
bash "$INSTALL" --yes --config-dir "$MERGE" > /dev/null || fail "merge install #1 failed"
bash "$INSTALL" --yes --config-dir "$MERGE" > /dev/null || fail "merge install #2 failed"
python3 - "$MERGE" "$SNIPPET" <<'PY' || fail "merge preservation check failed"
import json, pathlib, sys
cfg = json.loads((pathlib.Path(sys.argv[1]) / "opencode.jsonc").read_text(encoding="utf-8"))
snippet = json.loads(pathlib.Path(sys.argv[2]).read_text(encoding="utf-8"))
agents = cfg["agent"]
s_agents = snippet["agent"]
assert cfg.get("theme") == "dark", "unrelated top-level key lost"
assert agents["custom-agent"] == {"description": "user's own agent", "mode": "subagent"}, "foreign agent key changed"
tl = agents["team-lead"]
assert tl.get("model") == "user/team-lead-model", "user model inside agent.team-lead lost"
assert tl.get("description") == s_agents["team-lead"]["description"], "snippet keys must win on conflicts"
assert tl.get("skill") == "lead-work", "snippet skill key missing"
assert set(tl) == {"model", "description", "skill"}, f"unexpected team-lead keys: {sorted(tl)}"
paths = cfg["skills"]["paths"]
foreign = "~/.config/opencode/skills/foreign-skill/SKILL.md"
assert paths[0] == foreign, "foreign skills.paths entry lost or reordered"
assert sum(1 for p in paths if p in set(snippet["skills"]["paths"])) == 22, "pack paths missing"
assert len(paths) == 23, f"expected 23 paths after merge, got {len(paths)}"
assert len(set(paths)) == len(paths), "duplicate paths after double install"
assert len(agents) == 11, f"expected 11 agent keys, got {len(agents)}"
PY
[[ -n "$(find "$MERGE" -maxdepth 1 -name 'opencode.jsonc.backup-*')" ]] || fail "no config backup was kept after merge"
echo "PASS: merge preserves user data and is idempotent (foreign agent, top-level key, team-lead model, foreign path)"

# 3. An unparseable config aborts the install and rolls it back completely.
BAD="$TMP/badconfig"
mkdir -p "$BAD"
printf '{ this is not json\n' > "$BAD/opencode.jsonc"
cp "$BAD/opencode.jsonc" "$TMP/badconfig.seed"
if bash "$INSTALL" --yes --config-dir "$BAD" > "$TMP/badconfig.log" 2>&1; then
  fail "installer accepted an unparseable config"
fi
grep -q "valid JSON" "$TMP/badconfig.log" || fail "unparseable-config error does not mention valid JSON"
[[ -z "$(find "$BAD/agents" -name '*.md' -type f 2>/dev/null)" ]] || fail "rollback left an agent behind"
[[ ! -d "$BAD/skills/plan-work" ]] || fail "rollback left a skill behind"
cmp -s "$BAD/opencode.jsonc" "$TMP/badconfig.seed" || fail "config was modified by a failed install"
[[ -z "$(find "$BAD" -maxdepth 1 -name 'opencode.jsonc.backup-*')" ]] || fail "failed install left a config backup behind"
[[ ! -e "$BAD/.opencode-subagents-state" ]] || fail "failed install left installer state behind"
echo "PASS: unparseable config: install fails cleanly, nothing left behind"

# 4. Uninstall removes only the pack's config keys: 9 untouched pack entries go,
#    a later user-added agent key and a user-modified agent.worker stay.
SURG="$TMP/surgical"
mkdir -p "$SURG"
printf '{"agent":{"worker":{"description":"placeholder","skill":"execute-work"}},"skills":{"paths":["~/.config/opencode/skills/foreign-skill/SKILL.md"]}}\n' \
  > "$SURG/opencode.jsonc"
bash "$INSTALL" --yes --config-dir "$SURG" > /dev/null || fail "surgical install failed"
python3 - "$SURG" <<'PY' || fail "could not seed user edits"
import json, pathlib, sys
p = pathlib.Path(sys.argv[1]) / "opencode.jsonc"
cfg = json.loads(p.read_text(encoding="utf-8"))
cfg["agent"]["user-extra"] = {"description": "user's own agent"}
cfg["agent"]["worker"]["model"] = "user/custom-model"
p.write_text(json.dumps(cfg, indent=2) + "\n", encoding="utf-8")
PY
bash "$UNINSTALL" --yes --config-dir "$SURG" > "$TMP/surgical-uninstall.log" || fail "surgical uninstall failed"
grep -q "user-modified" "$TMP/surgical-uninstall.log" || fail "user-modified agent entry was not reported"
python3 - "$SURG" <<'PY' || fail "surgical uninstall config check failed"
import json, pathlib, sys
cfg = json.loads((pathlib.Path(sys.argv[1]) / "opencode.jsonc").read_text(encoding="utf-8"))
agents = cfg.get("agent") or {}
assert set(agents) == {"worker", "user-extra"}, f"expected only user keys kept, got {sorted(agents)}"
assert agents["worker"].get("model") == "user/custom-model", "user-modified worker entry was not kept"
assert agents["user-extra"].get("description") == "user's own agent", "user-added agent key lost"
paths = (cfg.get("skills") or {}).get("paths") or []
assert paths == ["~/.config/opencode/skills/foreign-skill/SKILL.md"], f"foreign path not preserved: {paths}"
PY
echo "PASS: surgical uninstall: only the pack's config keys removed, user-modified entries reported and kept"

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
#    path, the state directory, and the config.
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
[[ ! -e "$INSTALL_RB/opencode.jsonc" ]] || fail "installer rollback left a merged config behind"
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
bash "$INSTALL" --yes --config-dir "$CONFIG" > /dev/null || fail "lifecycle install #1 failed"
[[ -f "$CONFIG/agents/planner.md" ]] || fail "agent not installed"
[[ -f "$CONFIG/agents/security-reviewer.md" ]] || fail "security-reviewer agent not installed"
[[ -f "$CONFIG/skills/backend-engineering/SKILL.md" ]] || fail "backend-engineering skill not installed"
[[ -f "$CONFIG/skills/security-review/SKILL.md" ]] || fail "security-review skill not installed"
[[ -f "$CONFIG/skills/technical-writing/SKILL.md" ]] || fail "technical-writing skill not installed"
[[ "$(cat "$CONFIG/agents/my-agent.md")" == "my-agent" ]] || fail "unrelated agent was changed"

bash "$INSTALL" --yes --config-dir "$CONFIG" > /dev/null || fail "lifecycle reinstall failed"
python3 - "$CONFIG" <<'PY' || fail "lifecycle merge check failed"
import json, pathlib, sys
cfg = json.loads((pathlib.Path(sys.argv[1]) / "opencode.jsonc").read_text(encoding="utf-8"))
assert cfg.get("model") == "example/model", "existing top-level model lost on merge"
assert len(cfg.get("agent") or {}) == 10, "expected 10 agent keys after merge"
assert len((cfg.get("skills") or {}).get("paths") or []) == 22, "expected 22 skill paths after merge"
PY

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
# the surgical config edit made before the failure must be rolled back too.
make_mv_wrapper "$TMP/uninstall-mv-wrapper"
cp "$CONFIG/opencode.jsonc" "$TMP/lifecycle.pre-uninstall"
if PATH="$TMP/uninstall-mv-wrapper:$PATH" MV_COUNT_FILE="$TMP/uninstall-mv-count" MV_FAILED_FILE="$TMP/uninstall-mv-failed" \
   bash "$UNINSTALL" --yes --config-dir "$CONFIG" > "$TMP/uninstall-mv-rollback.log" 2>&1; then
  fail "uninstaller ignored injected filesystem failure"
fi
grep -q "uninstall failed at command" "$TMP/uninstall-mv-rollback.log" || fail "failing uninstall command was not reported"
cmp -s "$CONFIG/opencode.jsonc" "$TMP/lifecycle.pre-uninstall" || fail "uninstall rollback did not restore the config bytes"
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
assert cfg.get("model") == "example/model", "user top-level model lost on surgical uninstall"
assert "agent" not in cfg, "pack agent keys remained after uninstall"
assert "skills" not in cfg, "pack skills.paths entries remained after uninstall"
PY
[[ ! -f "$STATE_DIR/manifest.txt" ]] || fail "install manifest remained after uninstall"
[[ -f "$STATE_DIR/owner" ]] || fail "backup state lost its ownership marker"

# 10. A clean reinstall after uninstall must work and remain uninstallable.
bash "$INSTALL" --yes --config-dir "$CONFIG" > /dev/null || fail "lifecycle reinstall #2 failed"
[[ -f "$CONFIG/agents/planner.md" ]] || fail "reinstall after uninstall did not restore managed files"
[[ -f "$CONFIG/skills/backend-engineering/SKILL.md" ]] || fail "reinstall omitted backend-engineering skill"
python3 - "$CONFIG" <<'PY' || fail "reinstall merge check failed"
import json, pathlib, sys
cfg = json.loads((pathlib.Path(sys.argv[1]) / "opencode.jsonc").read_text(encoding="utf-8"))
assert cfg.get("model") == "example/model", "top-level model lost on reinstall"
assert len(cfg.get("agent") or {}) == 10, "expected 10 agent keys after reinstall"
assert len((cfg.get("skills") or {}).get("paths") or []) == 22, "expected 22 skill paths after reinstall"
PY
bash "$UNINSTALL" --yes --config-dir "$CONFIG" > /dev/null || fail "lifecycle uninstall #2 failed"
[[ ! -e "$CONFIG/agents/planner.md" ]] || fail "second uninstall left managed files behind"
find "$STATE_DIR/uninstalled-current" -name USER.md -type f | grep -q . \
  || fail "local edits inside managed content were not preserved"
echo "PASS: lifecycle: install, reinstall, symlink refusals, uninstall rollback, surgical uninstall, reinstall, uninstall, local edits preserved"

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
bash "$INSTALL" --yes --config-dir "$PURGE_LEAN" > /dev/null \
  || fail "lean install for the purge test failed"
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
python3 - "$PURGE_LEAN" <<'PY' || fail "could not seed old-pack config keys"
import json, pathlib, sys
p = pathlib.Path(sys.argv[1]) / "opencode.jsonc"
cfg = json.loads(p.read_text(encoding="utf-8"))
cfg["agent"]["hari-seldon"] = {"description": "old pack"}
cfg["agent"]["hugo-amaryl"] = {"description": "old pack"}
cfg["default_agent"] = "hari-seldon"
cfg["subagent_depth"] = 2
cfg["skills"]["paths"].append("~/.config/opencode/skills/plan-validation/SKILL.md")
p.write_text(json.dumps(cfg, indent=2) + "\n", encoding="utf-8")
PY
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
assert len(paths) == 22, f"expected 22 skills.paths entries after purge, got {len(paths)}"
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

echo "PASS: installer collision safety, preflight rollback, injected-failure rollback, symlink rejection, install, merge preservation, surgical uninstall, repeat install, uninstall, user-data preservation, and foundation-ai purge mode"
