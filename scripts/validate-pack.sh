#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
AGENTS="${ROOT}/agents"
SKILLS="${ROOT}/skills"
SNAPSHOT="${ROOT}/source-snapshot"
MANIFEST="${ROOT}/SOURCE_MANIFEST.md"
SNIPPET="${ROOT}/opencode.jsonc.snippet"

fail() { echo "FAIL: $*" >&2; exit 1; }
pass() { echo "PASS: $*"; }

[[ -d "$AGENTS" ]] || fail "agents directory missing"
[[ -d "$SKILLS" ]] || fail "skills directory missing"
[[ -d "$SNAPSHOT" ]] || fail "source-snapshot directory missing"
[[ -f "$MANIFEST" ]] || fail "SOURCE_MANIFEST.md missing"
[[ -f "$SNIPPET" ]] || fail "opencode.jsonc.snippet missing"
for script in "$ROOT/install.sh" "$ROOT/uninstall.sh"; do
  bash -n "$script" || fail "shell syntax error: $script"
done
pass "installer and uninstaller shell syntax"

agent_count="$(find "$AGENTS" -maxdepth 1 -type f | wc -l | tr -d ' ')"
skill_dir_count="$(find "$SKILLS" -mindepth 1 -maxdepth 1 -type d | wc -l | tr -d ' ')"
skill_count="$(find "$SKILLS" -mindepth 2 -maxdepth 2 -type f -name 'SKILL.md' | wc -l | tr -d ' ')"
snapshot_agent_count="$(find "$SNAPSHOT/agents" -maxdepth 1 -type f | wc -l | tr -d ' ')"
snapshot_skill_count="$(find "$SNAPSHOT/skills" -mindepth 1 -maxdepth 1 -type d | wc -l | tr -d ' ')"

[[ "$agent_count" == "10" ]] || fail "expected 10 agents, found $agent_count"
[[ "$skill_dir_count" == "22" ]] || fail "expected 22 skill directories, found $skill_dir_count"
[[ "$skill_count" == "22" ]] || fail "expected 22 skills with SKILL.md, found $skill_count"
[[ "$snapshot_agent_count" == "10" ]] || fail "expected 10 snapshot agents, found $snapshot_agent_count"
[[ "$snapshot_skill_count" == "13" ]] || fail "expected 13 snapshot skill directories, found $snapshot_skill_count"
pass "counts: 10 agents, 22 skills, 10 snapshot agents, 13 snapshot skills"

# Requires python3 with PyYAML; the snapshot check additionally requires git.
python3 - "$ROOT" <<'PY'
import json, pathlib, re, subprocess, sys

import yaml

root = pathlib.Path(sys.argv[1])
agents_dir = root / "agents"
skills_dir = root / "skills"
snapshot = root / "source-snapshot"

def frontmatter(path):
    text = path.read_text(encoding="utf-8")
    m = re.match(r"^---\n(.*?)\n---\n", text, re.S)
    assert m, f"{path}: missing YAML frontmatter"
    return yaml.safe_load(m.group(1))

def blob_hash(path):
    result = subprocess.run(["git", "hash-object", "--", str(path)],
                            capture_output=True, text=True, check=True, cwd=root)
    return result.stdout.strip()

# Skill frontmatter: parses as YAML, name equals directory, description non-empty.
for path in sorted(skills_dir.glob("*/SKILL.md")):
    fm = frontmatter(path)
    name = fm.get("name")
    assert isinstance(name, str) and name == path.parent.name, \
        f"{path}: name {name!r} does not match directory {path.parent.name!r}"
    description = fm.get("description")
    assert isinstance(description, str) and description.strip(), f"{path}: missing description"
print("PASS: skill frontmatter: YAML parses, name matches directory, description non-empty")

# Agent frontmatter: parses as YAML, carries description/mode/variant/permission
# with skill and bash allowed.
agent_names = set()
for path in sorted(agents_dir.glob("*.md")):
    fm = frontmatter(path)
    for key in ("description", "mode", "variant", "permission"):
        assert key in fm, f"{path}: missing {key} frontmatter"
    assert isinstance(fm["description"], str) and fm["description"].strip(), \
        f"{path}: empty description"
    permission = fm["permission"]
    assert isinstance(permission, dict), f"{path}: permission must be a mapping"
    assert permission.get("skill") == "allow", f"{path}: permission.skill must be allow"
    assert permission.get("bash") == "allow", f"{path}: permission.bash must be allow"
    agent_names.add(path.stem)
print("PASS: agent frontmatter: YAML parses, description/mode/variant present, skill+bash allow")

# Exact per-agent contract: mode, variant, task allowlist (wildcard deny, entries
# must name existing agents), and edit rule.
expected = {
    "architect": ("subagent", "high", set(),
                  {"*": "deny", ".opencode/evidence/**": "allow"}),
    "code-reviewer": ("subagent", "low", set(), "deny"),
    "discuss": ("all", "high", {"explore", "code-reviewer"},
                {"*": "deny", ".opencode/evidence/discuss/**": "allow"}),
    "explore": ("subagent", "low", set(),
                {"*": "deny", ".opencode/evidence/**": "allow"}),
    "plan-reviewer": ("subagent", "high", set(), "deny"),
    "planner": ("primary", "high", {"explore", "architect", "plan-reviewer"},
                {"*": "deny", ".opencode/plans/**": "allow"}),
    "qa-inspector": ("subagent", "low", set(),
                     {"*": "deny", ".opencode/evidence/**": "allow", ".opencode/tmp/**": "allow"}),
    "security-reviewer": ("all", "low", set(),
                          {"*": "deny", ".opencode/evidence/**": "allow", ".opencode/tmp/**": "allow"}),
    "team-lead": ("primary", "high",
                  {"explore", "worker", "code-reviewer", "qa-inspector", "security-reviewer"},
                  {"*": "deny", ".opencode/**": "allow"}),
    "worker": ("subagent", "low", set(), "allow"),
}
assert set(expected) == agent_names, \
    f"agent set mismatch: missing={set(expected)-agent_names}, extra={agent_names-set(expected)}"
for name, (mode, variant, allowed_tasks, edit_rule) in expected.items():
    fm = frontmatter(agents_dir / f"{name}.md")
    assert fm["mode"] == mode, f"{name}: expected mode {mode}, got {fm['mode']!r}"
    assert fm["variant"] == variant, f"{name}: expected variant {variant}, got {fm['variant']!r}"
    task = fm["permission"].get("task")
    expected_task = {"*": "deny", **{agent: "allow" for agent in allowed_tasks}}
    assert task == expected_task, \
        f"{name}: task permission mismatch: expected {expected_task}, got {task}"
    unknown = allowed_tasks - agent_names
    assert not unknown, f"{name}: task allowlist names non-existent agents: {sorted(unknown)}"
    assert fm["permission"].get("edit") == edit_rule, \
        f"{name}: edit rule mismatch: expected {edit_rule!r}, got {fm['permission'].get('edit')!r}"
print("PASS: exact modes, variants, task allowlists (wildcard deny, known agents only), and edit rules")

# Config snippet: pure JSON whose agent entries and skills.paths mirror the pack.
config = json.loads((root / "opencode.jsonc.snippet").read_text(encoding="utf-8"))
agent_config = config.get("agent")
assert isinstance(agent_config, dict), "opencode.jsonc.snippet: missing agent mapping"
assert set(agent_config) == agent_names, \
    f"snippet agent keys mismatch: missing={agent_names-set(agent_config)}, extra={set(agent_config)-agent_names}"
skill_dirs = {p.parent.name for p in skills_dir.glob("*/SKILL.md")}
for name, entry in agent_config.items():
    fm = frontmatter(agents_dir / f"{name}.md")
    assert entry.get("description") == fm["description"], \
        f"snippet agent {name}: description differs from agents/{name}.md"
    assert entry.get("skill") in skill_dirs, \
        f"snippet agent {name}: skill {entry.get('skill')!r} is not an existing skill directory"
paths = config.get("skills", {}).get("paths", [])
assert isinstance(paths, list) and paths, "opencode.jsonc.snippet: missing skills.paths list"
path_dirs = set()
for entry in paths:
    parts = pathlib.PurePosixPath(entry).parts
    assert len(parts) >= 2, f"skills.paths entry has no skill directory: {entry!r}"
    path_dirs.add(parts[-2])
assert path_dirs == skill_dirs, \
    f"skills.paths directories mismatch: missing={skill_dirs-path_dirs}, extra={path_dirs-skill_dirs}"
print("PASS: opencode.jsonc.snippet: agent keys, descriptions, skill references, and skills.paths match the pack")

# Stale references: removed agents and Foundation names must be absent from the
# active agents/ and skills/ trees (the byte-for-byte snapshot is exempt).
stale = re.compile(
    r"git-master|`plan`|plan agent"
    r"|\bHugo\b|\bDaniel Olivaw\b|\bHari\b|\bJothan\b|\bGolan\b|\bFastolfe\b"
    r"|\bElijah\b|\bKelden\b|\bDors\b|\bVasiliya\b|\bGiskard\b|Foundation AI"
)
hits = []
for base in (agents_dir, skills_dir):
    for path in sorted(base.rglob("*")):
        if not path.is_file():
            continue
        for lineno, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
            if stale.search(line):
                hits.append(f"{path.relative_to(root)}:{lineno}: {line.strip()[:120]}")
assert not hits, "stale references found:\n" + "\n".join(hits)
print("PASS: no stale agent references or Foundation names in agents/ and skills/")

# Snapshot integrity: every file under source-snapshot/ has an inventory row in
# SOURCE_MANIFEST.md and matches its Git blob SHA and byte size; every manifest
# row that describes a snapshot file points at an existing file.
manifest_text = (root / "SOURCE_MANIFEST.md").read_text(encoding="utf-8")
manifest_rows = {}
for m in re.finditer(r"(?m)^\| `([^`]+)` \| `([0-9a-f]{40})` \| (\d+) \|$",
                     manifest_text):
    manifest_rows[m.group(1)] = (m.group(2), int(m.group(3)))
assert manifest_rows, "SOURCE_MANIFEST.md: no `| path | blob sha | bytes |` inventory rows found"
for path in sorted(snapshot.rglob("*")):
    if not path.is_file():
        continue
    rel = str(path.relative_to(snapshot))
    row = manifest_rows.get(rel)
    assert row is not None, f"SOURCE_MANIFEST.md: no inventory row for source-snapshot/{rel}"
    actual = (blob_hash(path), path.stat().st_size)
    assert actual == row, \
        f"source-snapshot/{rel}: blob/bytes mismatch: file={actual} manifest={row}"
for rel in manifest_rows:
    covered = rel == "opencode.jsonc.snippet" or rel.startswith(("agents/", "skills/"))
    if covered:
        assert (snapshot / rel).is_file(), \
            f"SOURCE_MANIFEST.md lists source-snapshot/{rel} but the file is missing"
print(f"PASS: source-snapshot integrity: {len(manifest_rows)} inventory rows, "
      f"snapshot files match SOURCE_MANIFEST.md blob SHAs and byte sizes")
PY

pass "lean pack structural validation complete"
