#!/usr/bin/env bash
set -euo pipefail

PI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
REPO="$(cd "$PI/.." && pwd)"
AGENTS="${PI}/agents"
SKILLS="${PI}/skills"
PROMPTS="${PI}/prompts"
EXTENSION="${PI}/extensions/pi-dev-guard"
GUARD_TEST="${PI}/scripts/test-guard.mjs"

fail() { echo "FAIL: $*" >&2; exit 1; }
pass() { echo "PASS: $*"; }

[[ -d "$AGENTS" ]] || fail "pi agents directory missing"
[[ -d "$SKILLS" ]] || fail "pi skills directory missing"
[[ -d "$PROMPTS" ]] || fail "pi prompts directory missing"
[[ -f "$EXTENSION/index.ts" ]] || fail "pi-dev-guard extension missing: $EXTENSION/index.ts"
[[ -f "$GUARD_TEST" ]] || fail "guard test missing: $GUARD_TEST"
[[ -f "${PI}/settings.json" ]] || fail "pi settings.json missing"

for script in "$PI/install.sh" "$PI/uninstall.sh"; do
  bash -n "$script" || fail "shell syntax error: $script"
done
pass "installer and uninstaller shell syntax"

agent_count="$(find "$AGENTS" -maxdepth 1 -type f | wc -l | tr -d ' ')"
skill_dir_count="$(find "$SKILLS" -mindepth 1 -maxdepth 1 -type d | wc -l | tr -d ' ')"
skill_count="$(find "$SKILLS" -mindepth 2 -maxdepth 2 -type f -name 'SKILL.md' | wc -l | tr -d ' ')"
prompt_count="$(find "$PROMPTS" -maxdepth 1 -type f | wc -l | tr -d ' ')"

[[ "$agent_count" == "10" ]] || fail "expected 10 pi agents, found $agent_count"
[[ "$skill_dir_count" == "22" ]] || fail "expected 22 pi skill directories, found $skill_dir_count"
[[ "$skill_count" == "22" ]] || fail "expected 22 pi skills with SKILL.md, found $skill_count"
[[ "$prompt_count" == "4" ]] || fail "expected 4 pi prompts, found $prompt_count"
pass "counts: 10 agents, 22 skills, 4 prompts, guard extension + test present"

# Requires python3 with PyYAML.
python3 - "$PI" "$REPO" <<'PY'
import json, pathlib, re, sys

import yaml

pi = pathlib.Path(sys.argv[1])
repo = pathlib.Path(sys.argv[2])
agents_dir = pi / "agents"
skills_dir = pi / "skills"
prompts_dir = pi / "prompts"

PI_TOOLS = {"read", "bash", "edit", "write", "grep", "find", "ls", "subagent"}
THINKING_LEVELS = {"off", "minimal", "low", "medium", "high", "xhigh", "max"}
ACCEPTANCE_ROLES = {"read-only", "writer"}

def frontmatter(path):
    text = path.read_text(encoding="utf-8")
    m = re.match(r"^---\n(.*?)\n---\n", text, re.S)
    assert m, f"{path}: missing YAML frontmatter"
    return yaml.safe_load(m.group(1))

def as_list(value):
    # Frontmatter scalars are comma-separated strings ("read, bash, ..."); a
    # YAML list is also legal. None means the key is absent.
    if value is None:
        return []
    if isinstance(value, str):
        return [item.strip() for item in value.split(",") if item.strip()]
    if isinstance(value, list):
        for item in value:
            assert isinstance(item, str), f"non-string list entry: {item!r}"
        return [item.strip() for item in value if item.strip()]
    raise AssertionError(f"expected a string or list, got {value!r}")

# Skill frontmatter: parses as YAML, name equals directory, description non-empty.
for path in sorted(skills_dir.glob("*/SKILL.md")):
    fm = frontmatter(path)
    name = fm.get("name")
    assert isinstance(name, str) and name == path.parent.name, \
        f"{path}: name {name!r} does not match directory {path.parent.name!r}"
    description = fm.get("description")
    assert isinstance(description, str) and description.strip(), f"{path}: missing description"
print("PASS: skill frontmatter: YAML parses, name matches directory, description non-empty")

# Agent frontmatter: parses as YAML and carries the full pi-subagents contract.
agent_names = set()
fms = {}
for path in sorted(agents_dir.glob("*.md")):
    fm = frontmatter(path)
    name = fm.get("name")
    assert isinstance(name, str) and name == path.stem, \
        f"{path}: name {name!r} does not match filename {path.stem!r}"
    description = fm.get("description")
    assert isinstance(description, str) and description.strip(), f"{path}: empty description"
    tools = as_list(fm.get("tools"))
    assert tools, f"{path}: tools frontmatter missing"
    unknown_tools = sorted(set(tools) - PI_TOOLS)
    assert not unknown_tools, f"{path}: tools name non-pi tools: {unknown_tools}"
    thinking = fm.get("thinking")
    if thinking is False:
        thinking = "off"  # YAML 1.1 parses a bare `off` as a boolean
    assert thinking in THINKING_LEVELS, \
        f"{path}: thinking {fm.get('thinking')!r} not one of {sorted(THINKING_LEVELS)}"
    assert fm.get("async") is False, f"{path}: async must be false"
    assert fm.get("systemPromptMode") == "replace", \
        f"{path}: systemPromptMode must be replace, got {fm.get('systemPromptMode')!r}"
    assert fm.get("acceptanceRole") in ACCEPTANCE_ROLES, \
        f"{path}: acceptanceRole {fm.get('acceptanceRole')!r} not one of {sorted(ACCEPTANCE_ROLES)}"
    assert fm.get("inheritGlobalContext") is False, f"{path}: inheritGlobalContext must be false"
    assert isinstance(fm.get("inheritProjectContext"), bool), \
        f"{path}: inheritProjectContext must be present and boolean"
    expected_inherit_skills = path.stem == "worker"
    assert fm.get("inheritSkills") is expected_inherit_skills, \
        f"{path}: inheritSkills must be {expected_inherit_skills} (true only for worker)"
    agent_names.add(path.stem)
    fms[path.stem] = fm
print("PASS: agent frontmatter: YAML parses, name matches filename, tools/thinking/async/"
      "systemPromptMode/acceptanceRole/inherit* contract holds")

# Cross-references: allowedAgents name existing agents; skills entries name
# existing skill directories.
for name in sorted(agent_names):
    fm = fms[name]
    allowed = as_list(fm.get("allowedAgents"))
    unknown_agents = sorted(set(allowed) - agent_names)
    assert not unknown_agents, f"{name}: allowedAgents names non-existent agents: {unknown_agents}"
    skill_dirs = {p.parent.name for p in skills_dir.glob("*/SKILL.md")}
    for skill in as_list(fm.get("skills")):
        assert skill in skill_dirs, \
            f"{name}: skills entry {skill!r} is not an existing pi/skills/ directory"
print("PASS: allowedAgents and skills reference existing pi agents and skills")

# Description parity: each pi agent description equals the root OpenCode
# edition's description after the single `.opencode/` -> `.pi-dev/` substitution.
for name in sorted(agent_names):
    root_fm = frontmatter(repo / "agents" / f"{name}.md")
    root_description = root_fm.get("description")
    assert isinstance(root_description, str) and root_description.strip(), \
        f"agents/{name}.md (root edition): missing description"
    expected = root_description.replace(".opencode/", ".pi-dev/")
    assert fms[name]["description"] == expected, \
        f"{name}: description differs from root agents/{name}.md after the .opencode/ -> .pi-dev/ substitution"
print("PASS: descriptions match the root edition after .opencode/ -> .pi-dev/ substitution")

# Settings snippet: valid JSON, exactly one pi-subagents package, builtins switch.
settings = json.loads((pi / "settings.json").read_text(encoding="utf-8"))
packages = settings.get("packages")
assert isinstance(packages, list) and len(packages) == 1, \
    f"settings.json: expected exactly one packages entry, found {packages!r}"
source = packages[0].get("source") if isinstance(packages[0], dict) else None
assert isinstance(source, str) and source.startswith("npm:pi-subagents"), \
    f"settings.json: packages[0].source must start with npm:pi-subagents, got {source!r}"
subagents = settings.get("subagents")
assert isinstance(subagents, dict) and "disableBuiltins" in subagents, \
    "settings.json: subagents.disableBuiltins is missing"
print("PASS: settings.json: valid JSON, one npm:pi-subagents package, subagents.disableBuiltins present")

# Prompt templates: YAML frontmatter with description and argument-hint.
for path in sorted(prompts_dir.glob("*.md")):
    fm = frontmatter(path)
    for key in ("description", "argument-hint"):
        value = fm.get(key)
        assert isinstance(value, str) and value.strip(), f"{path}: missing {key}"
print("PASS: prompt templates carry description and argument-hint frontmatter")

# Stale references from the OpenCode edition must be absent from the pi trees.
stale = [
    ".opencode/", "task(", "subagent_type", "background_output", "todowrite",
    "lsp_diagnostics", "run_in_background", "skill(name=", "worktree add",
    "subagent_depth", "hari-seldon", "git-master",
]
hits = []
for base in (skills_dir, agents_dir, prompts_dir):
    for path in sorted(base.rglob("*")):
        if not path.is_file():
            continue
        for lineno, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
            for token in stale:
                if token in line:
                    hits.append(f"{path.relative_to(pi)}:{lineno}: {line.strip()[:120]}")
assert not hits, "stale references found:\n" + "\n".join(hits)
print("PASS: no stale OpenCode-edition references in pi/skills, pi/agents, pi/prompts")
PY

command -v node >/dev/null 2>&1 || fail "node is required to run the pi-dev-guard test"
guard_output="$(node "$GUARD_TEST" 2>&1)" || {
  printf '%s\n' "$guard_output" >&2
  fail "pi-dev-guard test exited non-zero"
}
grep -q "ALL PASS" <<<"$guard_output" || {
  printf '%s\n' "$guard_output" >&2
  fail "pi-dev-guard test did not report ALL PASS"
}
pass "pi-dev-guard tests: $(printf '%s\n' "$guard_output" | tail -n 1)"

pass "pi edition structural validation complete"
