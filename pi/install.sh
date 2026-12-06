#!/usr/bin/env bash
# install.sh - transactional installer for the pi edition of the pack.
#
# Installs (into <agent-dir>, the pi agent directory; by default ~/.pi/agent,
# overridden by PI_CODING_AGENT_DIR or --agent-dir <path>):
#   - 10 agent files from ./agents/*.md          -> <agent-dir>/agents/
#   - 4 prompt files from ./prompts/*.md         -> <agent-dir>/prompts/
#   - 22 skill directories from ./skills/*       -> <agent-dir>/skills/
#   - the extension dir ./extensions/pi-dev-guard -> <agent-dir>/extensions/pi-dev-guard/
#   - Merges ./settings.json (pure JSON) into <agent-dir>/settings.json (created
#     when absent): the pack's `packages` entry is added or refreshed, matched
#     by source prefix `npm:pi-subagents` (an existing entry with the same
#     prefix is replaced in place, e.g. on a version bump; foreign package
#     entries are kept), and `subagents.disableBuiltins` is set to the
#     snippet's value. Every other settings key - and every other
#     `subagents.*` key - is left untouched. The existing settings file is
#     backed up to <file>.backup-<timestamp> first, and the backup is recorded
#     in the pack's state for exact rollback.
#
# Transactional safety: every path is staged and collision-checked before
# anything moves; a failure at any point (including the settings merge) rolls
# the agent dir back to exactly its pre-install state. The merge uses Python 3's
# stdlib `json` module: an existing settings file that is not valid JSON aborts
# the install instead of corrupting it.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$SCRIPT_DIR"
ASSUME_YES=0
AGENT_DIR_ARG=""
AGENT_DIR_SET=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --yes) ASSUME_YES=1 ;;
    --agent-dir)
      [[ $# -ge 2 && -n "$2" ]] || { echo "ERROR: --agent-dir requires a path" >&2; exit 2; }
      AGENT_DIR_ARG="$2"; AGENT_DIR_SET=1; shift ;;
    --agent-dir=*) AGENT_DIR_ARG="${1#*=}"; AGENT_DIR_SET=1 ;;
    *) echo "Usage: bash install.sh [--yes] [--agent-dir PATH]" >&2
       echo "       PI_CODING_AGENT_DIR overrides the default \$HOME/.pi/agent." >&2; exit 2 ;;
  esac
  shift
done

if [[ "$AGENT_DIR_SET" -eq 1 ]]; then
  AGENT_DIR="$AGENT_DIR_ARG"
elif [[ -n "${PI_CODING_AGENT_DIR:-}" ]]; then
  AGENT_DIR="$PI_CODING_AGENT_DIR"
else
  [[ -n "${HOME:-}" ]] || { echo "ERROR: HOME is unset or empty and no PI_CODING_AGENT_DIR is set; cannot determine the default agent directory (use --agent-dir)." >&2; exit 1; }
  AGENT_DIR="$HOME/.pi/agent"
fi
[[ -n "$AGENT_DIR" ]] || { echo "ERROR: empty agent directory" >&2; exit 2; }
if [[ "$AGENT_DIR" == "~" || "$AGENT_DIR" == "~/"* ]]; then
  [[ -n "${HOME:-}" ]] || { echo "ERROR: HOME required to expand ~" >&2; exit 1; }
  if [[ "$AGENT_DIR" == "~" ]]; then AGENT_DIR="$HOME"; else AGENT_DIR="$HOME/${AGENT_DIR:2}"; fi
fi

AGENT_SRC="$ROOT/agents"
PROMPT_SRC="$ROOT/prompts"
SKILL_SRC="$ROOT/skills"
EXT_SRC="$ROOT/extensions/pi-dev-guard"
SNIPPET_SRC="$ROOT/settings.json"
mkdir -p "$AGENT_DIR"
AGENT_DIR="$(cd "$AGENT_DIR" && pwd -P)"
STATE_DIR="$AGENT_DIR/.pi-dev-pack-state"
OWNER_MARKER="$STATE_DIR/owner"
MANIFEST="$STATE_DIR/manifest.txt"
POINTER="$STATE_DIR/last-backup"
ORIGIN="$STATE_DIR/original-backup"
CREATED_RECORD="$STATE_DIR/created-dirs.txt"
# Settings merge bookkeeping: the snippet copy is the uninstaller's source of
# truth for what the pack writes; settings-written.json records the exact
# values the pack wrote; settings-backups.txt lists the
# settings.json.backup-<timestamp> copies.
SETTINGS_SNIPPET_COPY="$STATE_DIR/settings-snippet.json"
SETTINGS_WRITTEN_RECORD="$STATE_DIR/settings-written.json"
SETTINGS_BACKUPS_RECORD="$STATE_DIR/settings-backups.txt"
SETTINGS_FILE="$AGENT_DIR/settings.json"

[[ -d "$AGENT_SRC" && -d "$PROMPT_SRC" && -d "$SKILL_SRC" && -d "$EXT_SRC" && -f "$SNIPPET_SRC" ]] || {
  echo "ERROR: pack source files are incomplete (agents/, prompts/, skills/, extensions/pi-dev-guard/, settings.json)." >&2; exit 1;
}
command -v python3 >/dev/null 2>&1 || { echo "ERROR: python3 is required to merge the settings snippet." >&2; exit 1; }
if ! python3 - "$SNIPPET_SRC" <<'PYEOF'
import json, sys
with open(sys.argv[1], encoding="utf-8") as f:
    snippet = json.load(f)
if not isinstance(snippet, dict):
    sys.stderr.write("ERROR: snippet %s is not a JSON object.\n" % sys.argv[1])
    sys.exit(1)
packages = snippet.get("packages")
if packages is not None:
    if not isinstance(packages, list):
        sys.stderr.write("ERROR: snippet %s: \"packages\" must be a list.\n" % sys.argv[1])
        sys.exit(1)
    for entry in packages:
        if not isinstance(entry, dict) or not isinstance(entry.get("source"), str) or not entry["source"]:
            sys.stderr.write("ERROR: snippet %s: every packages entry needs a non-empty string \"source\".\n" % sys.argv[1])
            sys.exit(1)
sub = snippet.get("subagents")
if sub is not None and not isinstance(sub, dict):
    sys.stderr.write("ERROR: snippet %s: \"subagents\" must be an object.\n" % sys.argv[1])
    sys.exit(1)
PYEOF
then
  echo "ERROR: settings.json must be valid JSON: $SNIPPET_SRC" >&2; exit 1
fi

[[ ! -L "$STATE_DIR" ]] || { echo "ERROR: refusing symlink state directory: $STATE_DIR" >&2; exit 1; }
[[ ! -L "$OWNER_MARKER" && ! -L "$MANIFEST" && ! -L "$POINTER" && ! -L "$ORIGIN" \
  && ! -L "$CREATED_RECORD" && ! -L "$SETTINGS_SNIPPET_COPY" \
  && ! -L "$SETTINGS_WRITTEN_RECORD" && ! -L "$SETTINGS_BACKUPS_RECORD" ]] || {
  echo "ERROR: refusing symlink installer state files" >&2; exit 1; }
if [[ -e "$STATE_DIR" && ! -f "$OWNER_MARKER" ]]; then
  echo "ERROR: refusing to use existing unowned state directory: $STATE_DIR" >&2; exit 1
fi
TIMESTAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP_DIR=""
STATE_DIR_EXISTED=0
[[ ! -e "$STATE_DIR" ]] || STATE_DIR_EXISTED=1
STAGE_DIR="$(mktemp -d "$AGENT_DIR/.pi-dev-pack-stage-$TIMESTAMP.XXXXXX")"

declare -a RELS=()
shopt -s nullglob
for f in "$AGENT_SRC"/*.md; do [[ -f "$f" ]] && RELS+=("agents/$(basename "$f")"); done
for f in "$PROMPT_SRC"/*.md; do [[ -f "$f" ]] && RELS+=("prompts/$(basename "$f")"); done
for d in "$SKILL_SRC"/*; do [[ -d "$d" ]] && RELS+=("skills/$(basename "$d")"); done
shopt -u nullglob
RELS+=("extensions/pi-dev-guard")

is_previous() {
  [[ -f "$MANIFEST" ]] && grep -Fqx "$1" "$MANIFEST"
}

assert_safe_parents() {
  local rel="$1" current="$AGENT_DIR" part i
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
  target="$AGENT_DIR/$rel"
  if [[ ( -e "$target" || -L "$target" ) ]] && ! is_previous "$rel"; then
    echo "ERROR: refusing to overwrite unowned path: $target" >&2
    echo "Move it yourself or back it up and remove it before installing." >&2
    [[ -n "$STAGE_DIR" ]] && rm -rf "$STAGE_DIR"
    exit 1
  fi
  mkdir -p "$(dirname "$STAGE_DIR/$rel")"
  case "$rel" in
    agents/*) cp "$AGENT_SRC/${rel#agents/}" "$STAGE_DIR/$rel" ;;
    prompts/*) cp "$PROMPT_SRC/${rel#prompts/}" "$STAGE_DIR/$rel" ;;
    skills/*) cp -R "$SKILL_SRC/${rel#skills/}" "$STAGE_DIR/$rel" ;;
    extensions/*) cp -R "$EXT_SRC" "$STAGE_DIR/$rel" ;;
  esac
done

# Parent directories the pack must create (computed before anything moves so a
# rollback can rmdir exactly what install created; rmdir fails safely on a dir
# that gained other content). All current parents are depth-1, so no ordering
# is needed.
declare -a CREATED_DIRS=()
declare -A seen_created_dirs=()
for rel in "${RELS[@]}"; do
  parent="$(dirname "$rel")"
  while [[ "$parent" != "." ]]; do
    if [[ -z "${seen_created_dirs[$parent]:-}" ]]; then
      seen_created_dirs["$parent"]=1
      if [[ ! -e "$AGENT_DIR/$parent" ]]; then CREATED_DIRS+=("$parent"); fi
    fi
    parent="$(dirname "$parent")"
  done
done

if [[ "$ASSUME_YES" -ne 1 ]]; then
  agent_count="$(find "$AGENT_SRC" -maxdepth 1 -type f -name '*.md' | wc -l | tr -d ' ')"
  prompt_count="$(find "$PROMPT_SRC" -maxdepth 1 -type f -name '*.md' | wc -l | tr -d ' ')"
  skill_count="$(find "$SKILL_SRC" -mindepth 2 -maxdepth 2 -type f -name 'SKILL.md' | wc -l | tr -d ' ')"
  echo "Install $agent_count agents, $skill_count skills, $prompt_count prompts, and the pi-dev-guard extension, and merge the pack's settings snippet into:"
  echo "  $SETTINGS_FILE"
  echo "Existing pack-managed paths will be backed up to:"
  echo "  $STATE_DIR/backups/"
  if [[ -e "$SETTINGS_FILE" ]]; then
    echo "The existing settings file will be backed up to: ${SETTINGS_FILE}.backup-<timestamp>"
  fi
  echo "Unowned paths will NOT be overwritten."
  read -r -p "Proceed? [yes/N] " reply
  [[ "$reply" == "yes" || "$reply" == "YES" ]] || { rm -rf "$STAGE_DIR"; echo "Aborted."; exit 1; }
fi

[[ ! -L "$STATE_DIR/backups" ]] || { echo "ERROR: refusing symlink backup directory" >&2; exit 1; }
mkdir -p "$STATE_DIR/backups"
BACKUP_DIR="$(mktemp -d "$STATE_DIR/backups/$TIMESTAMP.XXXXXX")"
printf 'pi-dev-pack-managed-v1\n' > "$OWNER_MARKER"
mkdir -p "$BACKUP_DIR/.state"
[[ ! -f "$MANIFEST" ]] || cp "$MANIFEST" "$BACKUP_DIR/.state/manifest.txt"
[[ ! -f "$POINTER" ]] || cp "$POINTER" "$BACKUP_DIR/.state/last-backup"
[[ ! -f "$ORIGIN" ]] || cp "$ORIGIN" "$BACKUP_DIR/.state/original-backup"
[[ ! -f "$OWNER_MARKER" ]] || cp "$OWNER_MARKER" "$BACKUP_DIR/.state/owner"
[[ ! -f "$CREATED_RECORD" ]] || cp "$CREATED_RECORD" "$BACKUP_DIR/.state/created-dirs.txt"
[[ ! -f "$SETTINGS_SNIPPET_COPY" ]] || cp "$SETTINGS_SNIPPET_COPY" "$BACKUP_DIR/.state/settings-snippet.json"
[[ ! -f "$SETTINGS_WRITTEN_RECORD" ]] || cp "$SETTINGS_WRITTEN_RECORD" "$BACKUP_DIR/.state/settings-written.json"
[[ ! -f "$SETTINGS_BACKUPS_RECORD" ]] || cp "$SETTINGS_BACKUPS_RECORD" "$BACKUP_DIR/.state/settings-backups.txt"

declare -a DONE=()
declare -a SETTINGS_BACKUPS=()
SETTINGS_EXISTED=0
[[ ! -e "$SETTINGS_FILE" ]] || SETTINGS_EXISTED=1

rollback() {
  trap - ERR INT TERM
  set +e
  local rel parent i backup
  # Undo the settings merge first. With a pre-install backup, cp restores the
  # exact prior bytes (a no-op if the merge never wrote); without one, any
  # settings file present can only have been created by this install.
  if [[ "$SETTINGS_EXISTED" -eq 1 && "${#SETTINGS_BACKUPS[@]}" -gt 0 && -f "${SETTINGS_BACKUPS[0]}" ]]; then
    cp "${SETTINGS_BACKUPS[0]}" "$SETTINGS_FILE"
  elif [[ "$SETTINGS_EXISTED" -eq 0 && -e "$SETTINGS_FILE" ]]; then
    rm -f "$SETTINGS_FILE"
  fi
  if [[ "${#SETTINGS_BACKUPS[@]}" -gt 0 ]]; then
    for backup in "${SETTINGS_BACKUPS[@]}"; do rm -f "$backup"; done
  fi
  for ((i=${#DONE[@]}-1; i>=0; i--)); do
    rel="${DONE[$i]}"
    if [[ -e "$AGENT_DIR/$rel" || -L "$AGENT_DIR/$rel" ]]; then rm -rf "$AGENT_DIR/$rel"; fi
    if [[ -e "$BACKUP_DIR/$rel" || -L "$BACKUP_DIR/$rel" ]]; then
      mkdir -p "$(dirname "$AGENT_DIR/$rel")"
      mv "$BACKUP_DIR/$rel" "$AGENT_DIR/$rel"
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
  if [[ -f "$BACKUP_DIR/.state/created-dirs.txt" ]]; then
    cp "$BACKUP_DIR/.state/created-dirs.txt" "$CREATED_RECORD"
  else
    rm -f "$CREATED_RECORD"
  fi
  if [[ -f "$BACKUP_DIR/.state/settings-snippet.json" ]]; then
    cp "$BACKUP_DIR/.state/settings-snippet.json" "$SETTINGS_SNIPPET_COPY"
  else
    rm -f "$SETTINGS_SNIPPET_COPY"
  fi
  if [[ -f "$BACKUP_DIR/.state/settings-written.json" ]]; then
    cp "$BACKUP_DIR/.state/settings-written.json" "$SETTINGS_WRITTEN_RECORD"
  else
    rm -f "$SETTINGS_WRITTEN_RECORD"
  fi
  if [[ -f "$BACKUP_DIR/.state/settings-backups.txt" ]]; then
    cp "$BACKUP_DIR/.state/settings-backups.txt" "$SETTINGS_BACKUPS_RECORD"
  else
    rm -f "$SETTINGS_BACKUPS_RECORD"
  fi
  for parent in "${CREATED_DIRS[@]}"; do
    [[ -d "$AGENT_DIR/$parent" ]] && rmdir "$AGENT_DIR/$parent" 2>/dev/null
  done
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
  target="$AGENT_DIR/$rel"
  mkdir -p "$(dirname "$target")"
  if [[ -e "$target" || -L "$target" ]]; then
    mkdir -p "$(dirname "$BACKUP_DIR/$rel")"
    mv "$target" "$BACKUP_DIR/$rel"
  fi
  DONE+=("$rel")
  mv "$STAGE_DIR/$rel" "$target"
done

# --- Back up the target settings, then merge the snippet (inside the transaction) ---
# A failure anywhere above or below leaves the agent dir exactly as before:
# the ERR trap rolls back installed files, the settings file, and the state files.
if [[ "$SETTINGS_EXISTED" -eq 1 ]]; then
  [[ ! -L "$SETTINGS_FILE" ]] || { echo "ERROR: refusing symlinked settings file: $SETTINGS_FILE" >&2; exit 1; }
  [[ -f "$SETTINGS_FILE" ]] || { echo "ERROR: settings target is not a regular file: $SETTINGS_FILE" >&2; exit 1; }
  SETTINGS_BACKUP="$SETTINGS_FILE.backup-$TIMESTAMP"
  cp "$SETTINGS_FILE" "$SETTINGS_BACKUP"
  SETTINGS_BACKUPS+=("$SETTINGS_BACKUP")
  echo "Backup: existing settings.json -> $SETTINGS_BACKUP"
else
  echo "Backup: no existing settings.json found; nothing to back up."
fi
# Plain command on purpose: if python exits non-zero (unparseable settings,
# disk error), set -e raises the ERR trap and rollback() restores everything.
python3 - "$SNIPPET_SRC" "$SETTINGS_FILE" "$SETTINGS_WRITTEN_RECORD" <<'PYEOF'
import json
import os
import sys
import tempfile

snippet_path, settings_path, written_path = sys.argv[1], sys.argv[2], sys.argv[3]

def source_prefix(source):
    # `npm:pi-subagents@0.90.0` -> `npm:pi-subagents`: entries match on the
    # source prefix so a version bump replaces the pack's entry in place.
    if not isinstance(source, str) or not source:
        return None
    return source.rsplit("@", 1)[0]

with open(snippet_path, "r", encoding="utf-8") as f:
    snippet = json.load(f)
if not isinstance(snippet, dict):
    sys.stderr.write("ERROR: snippet %s is not a JSON object; install aborted.\n" % snippet_path)
    sys.exit(1)

existing = {}
if os.path.exists(settings_path):
    try:
        with open(settings_path, "r", encoding="utf-8") as f:
            existing = json.load(f)
    except (json.JSONDecodeError, OSError) as exc:
        sys.stderr.write(
            "ERROR: existing %s is not valid JSON (%s). The settings file must be valid "
            "JSON before the pack can be installed; fix or remove it and try again.\n"
            % (settings_path, exc)
        )
        sys.exit(1)
    if not isinstance(existing, dict):
        sys.stderr.write(
            "ERROR: existing %s is not a JSON object; install aborted.\n" % settings_path
        )
        sys.exit(1)

merged = dict(existing)
written = {}

# packages: replace the pack's own entry (matched by source prefix) in place,
# keep foreign entries and their order, append the pack's entry when absent.
snippet_packages = snippet.get("packages")
if isinstance(snippet_packages, list):
    user_packages = existing.get("packages")
    if user_packages is not None and not isinstance(user_packages, list):
        sys.stderr.write(
            "ERROR: existing %s has a non-list \"packages\"; install aborted.\n" % settings_path
        )
        sys.exit(1)
    if user_packages is None:
        user_packages = []
    pending = list(snippet_packages)
    result = []
    for entry in user_packages:
        entry_prefix = source_prefix(entry.get("source")) if isinstance(entry, dict) else None
        match = None
        if entry_prefix is not None:
            for i, candidate in enumerate(pending):
                if isinstance(candidate, dict) and source_prefix(candidate.get("source")) == entry_prefix:
                    match = i
                    break
        if match is not None:
            result.append(pending.pop(match))
        else:
            result.append(entry)
    result.extend(pending)
    if result:
        merged["packages"] = result
        written["packagesSourcePrefixes"] = sorted(set(
            source_prefix(entry.get("source")) for entry in snippet_packages
        ) - {None})

# subagents.disableBuiltins: set to the snippet's value; every other
# subagents.* key the user has is untouched.
snippet_subagents = snippet.get("subagents")
if isinstance(snippet_subagents, dict) and "disableBuiltins" in snippet_subagents:
    user_subagents = existing.get("subagents")
    if user_subagents is not None and not isinstance(user_subagents, dict):
        sys.stderr.write(
            "ERROR: existing %s has a non-object \"subagents\"; install aborted.\n" % settings_path
        )
        sys.exit(1)
    sub_block = dict(user_subagents or {})
    sub_block["disableBuiltins"] = snippet_subagents["disableBuiltins"]
    merged["subagents"] = sub_block
    written["disableBuiltins"] = snippet_subagents["disableBuiltins"]

# Validate the merged result is valid JSON before writing.
payload = json.dumps(merged, indent=2, ensure_ascii=False) + "\n"
json.loads(payload)

fd, tmp_path = tempfile.mkstemp(
    dir=os.path.dirname(settings_path) or ".", prefix=".settings.json.", suffix=".tmp"
)
try:
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        f.write(payload)
    os.replace(tmp_path, settings_path)
except BaseException:
    if os.path.exists(tmp_path):
        os.unlink(tmp_path)
    raise

with open(written_path, "w", encoding="utf-8") as f:
    json.dump(written, f, indent=2)
    f.write("\n")

print("Merged settings written: %s" % settings_path)
PYEOF

# --- Commit: write the manifest, backup pointers, and settings bookkeeping ----
printf '%s\n' "${RELS[@]}" > "$STAGE_DIR/manifest.txt"
printf '%s\n' "$BACKUP_DIR" > "$STAGE_DIR/last-backup"
mv "$STAGE_DIR/manifest.txt" "$MANIFEST"
mv "$STAGE_DIR/last-backup" "$POINTER"
if [[ ! -f "$ORIGIN" ]]; then printf '%s\n' "$BACKUP_DIR" > "$STAGE_DIR/original-backup"; mv "$STAGE_DIR/original-backup" "$ORIGIN"; fi
if [[ "${#CREATED_DIRS[@]}" -gt 0 ]]; then
  printf '%s\n' "${CREATED_DIRS[@]}" > "$STAGE_DIR/created-dirs.txt"
  mv "$STAGE_DIR/created-dirs.txt" "$CREATED_RECORD"
fi
cp "$SNIPPET_SRC" "$STAGE_DIR/settings-snippet.json"
mv "$STAGE_DIR/settings-snippet.json" "$SETTINGS_SNIPPET_COPY"
if [[ "${#SETTINGS_BACKUPS[@]}" -gt 0 ]]; then
  printf '%s\n' "${SETTINGS_BACKUPS[@]}" > "$STAGE_DIR/settings-backups.txt"
  mv "$STAGE_DIR/settings-backups.txt" "$SETTINGS_BACKUPS_RECORD"
fi
rm -rf "$STAGE_DIR"
trap - ERR INT TERM

echo ""
echo "The pack is installed."
echo "  Agents    : $AGENT_DIR/agents  (from $AGENT_SRC)"
echo "  Prompts   : $AGENT_DIR/prompts  (from $PROMPT_SRC)"
echo "  Skills    : $AGENT_DIR/skills  (from $SKILL_SRC)"
echo "  Extension : $AGENT_DIR/extensions/pi-dev-guard  (from $EXT_SRC)"
echo "  Settings  : $SETTINGS_FILE (merged from settings.json)"
if [[ "${#SETTINGS_BACKUPS[@]}" -gt 0 ]]; then
  for backup in "${SETTINGS_BACKUPS[@]}"; do
    echo "  Backup    : $backup"
  done
else
  echo "  Backup    : (none - no existing settings file)"
fi
echo "Restart pi for the new agents and settings to take effect."
