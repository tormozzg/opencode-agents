#!/usr/bin/env bash
# install.sh - transactional installer for the OpenCode subagents pack.
#
# Installs (into <config-dir>, the OpenCode config directory; by default
# ~/.config/opencode, override with --config-dir <path>):
#   - 10 agent files from ./agents/*.md    -> <config-dir>/agents/
#   - 22 skill directories from ./skills/* -> <config-dir>/skills/
#   - Merges ./opencode.jsonc.snippet (pure JSON) into <config-dir>/opencode.jsonc,
#     or into an existing opencode.json (.jsonc preferred; .jsonc is created when
#     neither exists). The target is backed up to <file>.backup-<timestamp> first,
#     and the backup is recorded in the pack's state for exact rollback.
#
# Transactional safety: every path is staged and collision-checked before
# anything moves; a failure at any point (including the config merge) rolls the
# config dir back to exactly its pre-install state. The merge uses Python 3's
# stdlib `json` module: an existing config that is not valid JSON aborts the
# install instead of corrupting it.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$SCRIPT_DIR"
ASSUME_YES=0
CONFIG_DIR_ARG=""
CONFIG_DIR_SET=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --yes) ASSUME_YES=1 ;;
    --config-dir)
      [[ $# -ge 2 && -n "$2" ]] || { echo "ERROR: --config-dir requires a path" >&2; exit 2; }
      CONFIG_DIR_ARG="$2"; CONFIG_DIR_SET=1; shift ;;
    --config-dir=*) CONFIG_DIR_ARG="${1#*=}"; CONFIG_DIR_SET=1 ;;
    *) echo "Usage: bash install.sh [--yes] [--config-dir PATH]" >&2; exit 2 ;;
  esac
  shift
done

if [[ "$CONFIG_DIR_SET" -eq 1 ]]; then
  CONFIG_DIR="$CONFIG_DIR_ARG"
else
  [[ -n "${HOME:-}" ]] || { echo "ERROR: HOME is unset or empty; cannot determine the default config directory (use --config-dir)." >&2; exit 1; }
  CONFIG_DIR="$HOME/.config/opencode"
fi
[[ -n "$CONFIG_DIR" ]] || { echo "ERROR: empty config directory" >&2; exit 2; }
if [[ "$CONFIG_DIR" == "~" || "$CONFIG_DIR" == "~/"* ]]; then
  [[ -n "${HOME:-}" ]] || { echo "ERROR: HOME required to expand ~" >&2; exit 1; }
  if [[ "$CONFIG_DIR" == "~" ]]; then CONFIG_DIR="$HOME"; else CONFIG_DIR="$HOME/${CONFIG_DIR:2}"; fi
fi

AGENT_SRC="$ROOT/agents"
SKILL_SRC="$ROOT/skills"
SNIPPET_SRC="$ROOT/opencode.jsonc.snippet"
mkdir -p "$CONFIG_DIR"
CONFIG_DIR="$(cd "$CONFIG_DIR" && pwd -P)"
STATE_DIR="$CONFIG_DIR/.opencode-subagents-state"
OWNER_MARKER="$STATE_DIR/owner"
MANIFEST="$STATE_DIR/manifest.txt"
POINTER="$STATE_DIR/last-backup"
ORIGIN="$STATE_DIR/original-backup"
# Config merge bookkeeping: the snippet copy is the uninstaller's source of
# truth for what the pack wrote; config-target names the merged file;
# config-backups.txt lists the <file>.backup-<timestamp> copies.
SNIPPET_COPY="$STATE_DIR/snippet.json"
CONFIG_TARGET_RECORD="$STATE_DIR/config-target"
CONFIG_BACKUPS_RECORD="$STATE_DIR/config-backups.txt"

# Target config: prefer an existing opencode.jsonc, then an existing
# opencode.json; default to creating opencode.jsonc when neither exists.
if [[ -f "$CONFIG_DIR/opencode.jsonc" ]]; then
  CONFIG_FILE="$CONFIG_DIR/opencode.jsonc"
elif [[ -f "$CONFIG_DIR/opencode.json" ]]; then
  CONFIG_FILE="$CONFIG_DIR/opencode.json"
else
  CONFIG_FILE="$CONFIG_DIR/opencode.jsonc"
fi

[[ -d "$AGENT_SRC" && -d "$SKILL_SRC" && -f "$SNIPPET_SRC" ]] || {
  echo "ERROR: pack source files are incomplete (agents/, skills/, opencode.jsonc.snippet)." >&2; exit 1;
}
command -v python3 >/dev/null 2>&1 || { echo "ERROR: python3 is required to merge the config snippet." >&2; exit 1; }
if ! python3 -c 'import json,sys; json.load(open(sys.argv[1], encoding="utf-8"))' "$SNIPPET_SRC" 2>/dev/null; then
  echo "ERROR: opencode.jsonc.snippet must be valid JSON: $SNIPPET_SRC" >&2; exit 1
fi

[[ ! -L "$STATE_DIR" ]] || { echo "ERROR: refusing symlink state directory: $STATE_DIR" >&2; exit 1; }
[[ ! -L "$OWNER_MARKER" && ! -L "$MANIFEST" && ! -L "$POINTER" && ! -L "$ORIGIN" \
  && ! -L "$SNIPPET_COPY" && ! -L "$CONFIG_TARGET_RECORD" && ! -L "$CONFIG_BACKUPS_RECORD" ]] || {
  echo "ERROR: refusing symlink installer state files" >&2; exit 1; }
if [[ -e "$STATE_DIR" && ! -f "$OWNER_MARKER" ]]; then
  echo "ERROR: refusing to use existing unowned state directory: $STATE_DIR" >&2; exit 1
fi
TIMESTAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP_DIR=""
STATE_DIR_EXISTED=0
[[ ! -e "$STATE_DIR" ]] || STATE_DIR_EXISTED=1
STAGE_DIR="$(mktemp -d "$CONFIG_DIR/.opencode-subagents-stage-$TIMESTAMP.XXXXXX")"

declare -a RELS=()
shopt -s nullglob
for f in "$AGENT_SRC"/*.md; do [[ -f "$f" ]] && RELS+=("agents/$(basename "$f")"); done
for d in "$SKILL_SRC"/*; do [[ -d "$d" ]] && RELS+=("skills/$(basename "$d")"); done
shopt -u nullglob

is_previous() {
  [[ -f "$MANIFEST" ]] && grep -Fqx "$1" "$MANIFEST"
}

assert_safe_parents() {
  local rel="$1" current="$CONFIG_DIR" part i
  local -a parts=()
  IFS='/' read -r -a parts <<< "$rel"
  for ((i=0; i<${#parts[@]}-1; i++)); do
    part="${parts[$i]}"
    current="$current/$part"
    [[ ! -L "$current" ]] || { echo "ERROR: refusing symlink parent directory: $current" >&2; return 1; }
    [[ ! -e "$current" || -d "$current" ]] || { echo "ERROR: expected directory but found non-directory: $current" >&2; return 1; }
  done
}

preflight_cleanup() {
  local status=$?
  trap - ERR INT TERM
  [[ -z "$STAGE_DIR" ]] || rm -rf "$STAGE_DIR"
  if [[ -n "$BACKUP_DIR" ]]; then rm -rf "$BACKUP_DIR"; fi
  if [[ "$STATE_DIR_EXISTED" -eq 0 ]]; then rm -rf "$STATE_DIR"; fi
  exit "$status"
}
trap preflight_cleanup ERR INT TERM

# Preflight all collisions and stage every source before changing installed files.
for rel in "${RELS[@]}"; do
  assert_safe_parents "$rel"
  target="$CONFIG_DIR/$rel"
  if [[ ( -e "$target" || -L "$target" ) ]] && ! is_previous "$rel"; then
    echo "ERROR: refusing to overwrite unowned path: $target" >&2
    echo "Move it yourself or back it up and remove it before installing." >&2
  [[ -n "$STAGE_DIR" ]] && rm -rf "$STAGE_DIR"
    exit 1
  fi
  mkdir -p "$(dirname "$STAGE_DIR/$rel")"
  case "$rel" in
    agents/*) cp "$AGENT_SRC/${rel#agents/}" "$STAGE_DIR/$rel" ;;
    skills/*) cp -R "$SKILL_SRC/${rel#skills/}" "$STAGE_DIR/$rel" ;;
  esac
done

if [[ "$ASSUME_YES" -ne 1 ]]; then
  agent_count="$(find "$AGENT_SRC" -maxdepth 1 -type f -name '*.md' | wc -l | tr -d ' ')"
  skill_count="$(find "$SKILL_SRC" -mindepth 2 -maxdepth 2 -type f -name 'SKILL.md' | wc -l | tr -d ' ')"
  echo "Install $agent_count agents and $skill_count skills, and merge the pack's config snippet into:"
  echo "  $CONFIG_FILE"
  echo "Existing pack-managed paths will be backed up to:"
  echo "  $STATE_DIR/backups/"
  if [[ -e "$CONFIG_FILE" ]]; then
    echo "The existing config file will be backed up to: ${CONFIG_FILE}.backup-<timestamp>"
  fi
  echo "Unowned paths will NOT be overwritten."
  read -r -p "Proceed? [yes/N] " reply
  [[ "$reply" == "yes" || "$reply" == "YES" ]] || { rm -rf "$STAGE_DIR"; echo "Aborted."; exit 1; }
fi

[[ ! -L "$STATE_DIR/backups" ]] || { echo "ERROR: refusing symlink backup directory" >&2; exit 1; }
mkdir -p "$STATE_DIR/backups"
BACKUP_DIR="$(mktemp -d "$STATE_DIR/backups/$TIMESTAMP.XXXXXX")"
printf 'opencode-subagents-managed-v1\n' > "$OWNER_MARKER"
mkdir -p "$BACKUP_DIR/.state"
[[ ! -f "$MANIFEST" ]] || cp "$MANIFEST" "$BACKUP_DIR/.state/manifest.txt"
[[ ! -f "$POINTER" ]] || cp "$POINTER" "$BACKUP_DIR/.state/last-backup"
[[ ! -f "$ORIGIN" ]] || cp "$ORIGIN" "$BACKUP_DIR/.state/original-backup"
[[ ! -f "$OWNER_MARKER" ]] || cp "$OWNER_MARKER" "$BACKUP_DIR/.state/owner"
[[ ! -f "$SNIPPET_COPY" ]] || cp "$SNIPPET_COPY" "$BACKUP_DIR/.state/snippet.json"
[[ ! -f "$CONFIG_TARGET_RECORD" ]] || cp "$CONFIG_TARGET_RECORD" "$BACKUP_DIR/.state/config-target"
[[ ! -f "$CONFIG_BACKUPS_RECORD" ]] || cp "$CONFIG_BACKUPS_RECORD" "$BACKUP_DIR/.state/config-backups.txt"

declare -a DONE=()
declare -a CONFIG_BACKUPS=()
CONFIG_TARGET_EXISTED=0
[[ ! -e "$CONFIG_FILE" ]] || CONFIG_TARGET_EXISTED=1

rollback() {
  trap - ERR INT TERM
  set +e
  local rel backup
  # Undo the config merge first. With a pre-install backup, cp restores the
  # exact prior bytes (a no-op if the merge never wrote); without one, any
  # config file present can only have been created by this install.
  if [[ "$CONFIG_TARGET_EXISTED" -eq 1 && "${#CONFIG_BACKUPS[@]}" -gt 0 && -f "${CONFIG_BACKUPS[0]}" ]]; then
    cp "${CONFIG_BACKUPS[0]}" "$CONFIG_FILE"
  elif [[ "$CONFIG_TARGET_EXISTED" -eq 0 && -e "$CONFIG_FILE" ]]; then
    rm -f "$CONFIG_FILE"
  fi
  if [[ "${#CONFIG_BACKUPS[@]}" -gt 0 ]]; then
    for backup in "${CONFIG_BACKUPS[@]}"; do rm -f "$backup"; done
  fi
  for ((i=${#DONE[@]}-1; i>=0; i--)); do
    rel="${DONE[$i]}"
    if [[ -e "$CONFIG_DIR/$rel" || -L "$CONFIG_DIR/$rel" ]]; then rm -rf "$CONFIG_DIR/$rel"; fi
    if [[ -e "$BACKUP_DIR/$rel" || -L "$BACKUP_DIR/$rel" ]]; then
      mkdir -p "$(dirname "$CONFIG_DIR/$rel")"
      mv "$BACKUP_DIR/$rel" "$CONFIG_DIR/$rel"
    fi
  done
  if [[ -f "$BACKUP_DIR/.state/manifest.txt" ]]; then
    cp "$BACKUP_DIR/.state/manifest.txt" "$MANIFEST"
  else
    rm -f "$MANIFEST"
  fi
  if [[ -f "$BACKUP_DIR/.state/last-backup" ]]; then
    cp "$BACKUP_DIR/.state/last-backup" "$POINTER"
  else
    rm -f "$POINTER"
  fi
  if [[ -f "$BACKUP_DIR/.state/original-backup" ]]; then
    cp "$BACKUP_DIR/.state/original-backup" "$ORIGIN"
  else
    rm -f "$ORIGIN"
  fi
  if [[ -f "$BACKUP_DIR/.state/owner" ]]; then
    cp "$BACKUP_DIR/.state/owner" "$OWNER_MARKER"
  else
    rm -f "$OWNER_MARKER"
  fi
  if [[ -f "$BACKUP_DIR/.state/snippet.json" ]]; then
    cp "$BACKUP_DIR/.state/snippet.json" "$SNIPPET_COPY"
  else
    rm -f "$SNIPPET_COPY"
  fi
  if [[ -f "$BACKUP_DIR/.state/config-target" ]]; then
    cp "$BACKUP_DIR/.state/config-target" "$CONFIG_TARGET_RECORD"
  else
    rm -f "$CONFIG_TARGET_RECORD"
  fi
  if [[ -f "$BACKUP_DIR/.state/config-backups.txt" ]]; then
    cp "$BACKUP_DIR/.state/config-backups.txt" "$CONFIG_BACKUPS_RECORD"
  else
    rm -f "$CONFIG_BACKUPS_RECORD"
  fi
  rm -rf "$STAGE_DIR"
  if [[ "$STATE_DIR_EXISTED" -eq 1 ]]; then
    rm -rf "$BACKUP_DIR"
  else
    rm -rf "$STATE_DIR"
  fi
}
trap 'rollback; exit 1' ERR INT TERM

for rel in "${RELS[@]}"; do
  assert_safe_parents "$rel"
  target="$CONFIG_DIR/$rel"
  mkdir -p "$(dirname "$target")"
  if [[ -e "$target" || -L "$target" ]]; then
    mkdir -p "$(dirname "$BACKUP_DIR/$rel")"
    mv "$target" "$BACKUP_DIR/$rel"
  fi
  DONE+=("$rel")
  mv "$STAGE_DIR/$rel" "$target"
done

# --- Back up the target config, then merge the snippet (inside the transaction) ---
# A failure anywhere above or below leaves the config dir exactly as before:
# the ERR trap rolls back installed files, the config, and the state files.
if [[ "$CONFIG_TARGET_EXISTED" -eq 1 ]]; then
  CONFIG_BACKUP="$CONFIG_FILE.backup-$TIMESTAMP"
  cp "$CONFIG_FILE" "$CONFIG_BACKUP"
  CONFIG_BACKUPS+=("$CONFIG_BACKUP")
  echo "Backup: existing $(basename "$CONFIG_FILE") -> $CONFIG_BACKUP"
else
  echo "Backup: no existing $(basename "$CONFIG_FILE") found; nothing to back up."
fi
# Plain command on purpose: if python exits non-zero (unparseable config, disk
# error), set -e raises the ERR trap and rollback() restores everything.
python3 - "$SNIPPET_SRC" "$CONFIG_FILE" <<'PYEOF'
import json
import os
import sys
import tempfile

snippet_path, config_path = sys.argv[1], sys.argv[2]

with open(snippet_path, "r", encoding="utf-8") as f:
    snippet = json.load(f)
if not isinstance(snippet, dict):
    sys.stderr.write("ERROR: snippet %s is not a JSON object; install aborted.\n" % snippet_path)
    sys.exit(1)

existing = {}
if os.path.exists(config_path):
    try:
        with open(config_path, "r", encoding="utf-8") as f:
            existing = json.load(f)
    except (json.JSONDecodeError, OSError) as exc:
        sys.stderr.write(
            "ERROR: existing %s is not valid JSON (%s). The config file must be valid "
            "JSON before the pack can be installed; fix or remove it and try again.\n"
            % (config_path, exc)
        )
        sys.exit(1)
    if not isinstance(existing, dict):
        sys.stderr.write(
            "ERROR: existing %s is not a JSON object; install aborted.\n" % config_path
        )
        sys.exit(1)

merged = dict(existing)

# Per-agent merge: user-set properties such as "model" survive a re-install;
# snippet keys win on conflicts. Agent keys absent from the snippet are untouched.
if "agent" in snippet:
    agent_block = dict(existing.get("agent") or {})
    for agent_name, snippet_entry in snippet["agent"].items():
        merged_entry = dict(agent_block.get(agent_name) or {})
        merged_entry.update(snippet_entry)
        agent_block[agent_name] = merged_entry
    merged["agent"] = agent_block

# skills.paths is a union: keep the user's foreign entries, add the pack's
# entries, no duplicates.
if "skills" in snippet:
    skills_block = dict(existing.get("skills") or {})
    snippet_paths = list((snippet["skills"] or {}).get("paths") or [])
    existing_paths = list(skills_block.get("paths") or [])
    seen = set(existing_paths)
    merged_paths = existing_paths + [p for p in snippet_paths if not (p in seen or seen.add(p))]
    skills_block["paths"] = merged_paths
    merged["skills"] = skills_block

# Validate the merged result is valid JSON before writing.
payload = json.dumps(merged, indent=2, ensure_ascii=False) + "\n"
json.loads(payload)

fd, tmp_path = tempfile.mkstemp(
    dir=os.path.dirname(config_path) or ".", prefix=".opencode.jsonc.", suffix=".tmp"
)
try:
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        f.write(payload)
    os.replace(tmp_path, config_path)
except BaseException:
    if os.path.exists(tmp_path):
        os.unlink(tmp_path)
    raise

print("Merged config written: %s" % config_path)
PYEOF

# --- Commit: write the manifest, backup pointers, and config bookkeeping ----
printf '%s\n' "${RELS[@]}" > "$STAGE_DIR/manifest.txt"
printf '%s\n' "$BACKUP_DIR" > "$STAGE_DIR/last-backup"
mv "$STAGE_DIR/manifest.txt" "$MANIFEST"
mv "$STAGE_DIR/last-backup" "$POINTER"
if [[ ! -f "$ORIGIN" ]]; then printf '%s\n' "$BACKUP_DIR" > "$STAGE_DIR/original-backup"; mv "$STAGE_DIR/original-backup" "$ORIGIN"; fi
cp "$SNIPPET_SRC" "$STAGE_DIR/snippet.json"
mv "$STAGE_DIR/snippet.json" "$SNIPPET_COPY"
printf '%s\n' "${CONFIG_FILE#$CONFIG_DIR/}" > "$STAGE_DIR/config-target"
mv "$STAGE_DIR/config-target" "$CONFIG_TARGET_RECORD"
if [[ "${#CONFIG_BACKUPS[@]}" -gt 0 ]]; then
  printf '%s\n' "${CONFIG_BACKUPS[@]}" > "$STAGE_DIR/config-backups.txt"
  mv "$STAGE_DIR/config-backups.txt" "$CONFIG_BACKUPS_RECORD"
fi
rm -rf "$STAGE_DIR"
trap - ERR INT TERM

echo ""
echo "The pack is installed."
echo "  Agents : $CONFIG_DIR/agents  (from $AGENT_SRC)"
echo "  Skills : $CONFIG_DIR/skills  (from $SKILL_SRC)"
echo "  Config : $CONFIG_FILE (merged from opencode.jsonc.snippet)"
if [[ "${#CONFIG_BACKUPS[@]}" -gt 0 ]]; then
  for backup in "${CONFIG_BACKUPS[@]}"; do
    echo "  Backup : $backup"
  done
else
  echo "  Backup : (none - no existing config file)"
fi
echo "Restart OpenCode for the merged config to take effect."
