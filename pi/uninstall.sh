#!/usr/bin/env bash
# uninstall.sh - surgical rollback for the pi edition of the pack.
#
# Usage (from <agent-dir>, the pi agent directory; by default ~/.pi/agent,
# overridden by PI_CODING_AGENT_DIR or --agent-dir <path>):
#   bash uninstall.sh [--yes] [--agent-dir PATH]
# Undoes what install.sh did:
#   - Removes exactly the files/directories listed in the pack's manifest
#     (10 agent files, 4 prompt files, 22 skill directories, the
#     extensions/pi-dev-guard dir) and restores previously existing originals
#     from the recorded backup directory.
#   - Surgically removes only the pack's own entries from
#     <agent-dir>/settings.json: the packages entry is removed by source
#     match against what the pack wrote (foreign package entries are kept),
#     and subagents.disableBuiltins is deleted only if it still equals the
#     recorded written value (a user-modified value is kept and reported).
#     Every other settings key - and every other subagents.* key - is left
#     untouched. The write is atomic; a mid-uninstall failure rolls
#     everything back to the exact pre-uninstall state.
set -euo pipefail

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
    *)
      echo "Usage: bash uninstall.sh [--yes] [--agent-dir PATH]" >&2
      echo "       PI_CODING_AGENT_DIR overrides the default \$HOME/.pi/agent." >&2
      exit 2 ;;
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

[[ -d "$AGENT_DIR" ]] || { echo "ERROR: agent directory does not exist: $AGENT_DIR" >&2; exit 1; }
AGENT_DIR="$(cd "$AGENT_DIR" && pwd -P)"
STATE_DIR="$AGENT_DIR/.pi-dev-pack-state"
OWNER_MARKER="$STATE_DIR/owner"
MANIFEST="$STATE_DIR/manifest.txt"
POINTER="$STATE_DIR/last-backup"
ORIGIN="$STATE_DIR/original-backup"
CREATED_RECORD="$STATE_DIR/created-dirs.txt"
SETTINGS_SNIPPET_COPY="$STATE_DIR/settings-snippet.json"
SETTINGS_WRITTEN_RECORD="$STATE_DIR/settings-written.json"
SETTINGS_BACKUPS_RECORD="$STATE_DIR/settings-backups.txt"
SETTINGS_FILE="$AGENT_DIR/settings.json"

assert_safe_tree_parents() {
  local root="$1" rel="$2" current part i
  current="$root"
  local -a parts=()
  IFS='/' read -r -a parts <<< "$rel"
  for ((i=0; i<${#parts[@]}-1; i++)); do
    part="${parts[$i]}"
    current="$current/$part"
    [[ ! -L "$current" ]] || { echo "ERROR: refusing symlink parent directory: $current" >&2; return 1; }
    [[ ! -e "$current" || -d "$current" ]] || { echo "ERROR: expected directory but found non-directory: $current" >&2; return 1; }
  done
}

[[ ! -L "$STATE_DIR" && ! -L "$OWNER_MARKER" && ! -L "$MANIFEST" && ! -L "$ORIGIN" \
  && ! -L "$SETTINGS_SNIPPET_COPY" && ! -L "$SETTINGS_WRITTEN_RECORD" ]] || {
  echo "ERROR: refusing symlink installer state" >&2; exit 1; }
[[ -f "$OWNER_MARKER" && "$(cat "$OWNER_MARKER")" == "pi-dev-pack-managed-v1" && -f "$MANIFEST" && -f "$ORIGIN" ]] || {
  echo "ERROR: no pack install manifest found in $STATE_DIR" >&2; exit 1; }

BACKUP_DIR="$(cat "$ORIGIN")"
case "$BACKUP_DIR" in
  "$STATE_DIR"/backups/*) ;;
  *) echo "ERROR: invalid backup pointer; refusing to remove files" >&2; exit 1 ;;
esac
[[ -d "$BACKUP_DIR" && ! -L "$BACKUP_DIR" ]] || { echo "ERROR: recorded backup directory is missing or unsafe: $BACKUP_DIR" >&2; exit 1; }
[[ -d "$STATE_DIR/backups" && ! -L "$STATE_DIR/backups" ]] || { echo "ERROR: refusing missing or symlink backup root" >&2; exit 1; }
BACKUP_ROOT="$(cd "$STATE_DIR/backups" && pwd -P)"
BACKUP_DIR="$(cd "$BACKUP_DIR" && pwd -P)"
case "$BACKUP_DIR" in
  "$BACKUP_ROOT"/*) ;;
  *) echo "ERROR: backup directory resolves outside the managed backup root" >&2; exit 1 ;;
esac

declare -a RELS=()
while IFS= read -r rel; do RELS+=("$rel"); done < "$MANIFEST"

for rel in "${RELS[@]}"; do
  [[ -n "$rel" && "$rel" != /* && "$rel" != *".."* ]] || { echo "ERROR: unsafe manifest path: $rel" >&2; exit 1; }
  case "$rel" in
    agents/*.md|prompts/*.md|skills/*|extensions/pi-dev-guard) ;;
    *) echo "ERROR: unexpected managed path in manifest: $rel" >&2; exit 1 ;;
  esac
  assert_safe_tree_parents "$AGENT_DIR" "$rel"
  assert_safe_tree_parents "$BACKUP_DIR" "$rel"
  [[ ! -L "$BACKUP_DIR/$rel" ]] || { echo "ERROR: backup contains symlink path: $rel" >&2; exit 1; }
done

declare -a CREATED_DIRS=()
if [[ -f "$CREATED_RECORD" ]]; then
  [[ ! -L "$CREATED_RECORD" ]] || { echo "ERROR: refusing symlink created-dirs record" >&2; exit 1; }
  while IFS= read -r parent; do
    [[ -n "$parent" && "$parent" != /* && "$parent" != *".."* && "$parent" != "." ]] || {
      echo "ERROR: unsafe recorded created directory: $parent" >&2; exit 1; }
    CREATED_DIRS+=("$parent")
  done < "$CREATED_RECORD"
fi

if [[ "$ASSUME_YES" -ne 1 ]]; then
  echo "Uninstall only the paths listed in:"
  echo "  $MANIFEST"
  echo "Previously existing managed files will be restored from:"
  echo "  $BACKUP_DIR"
  echo "Only the pack's own entries will be removed from the settings file;"
  echo "foreign package entries and user-modified keys are kept."
  read -r -p "Proceed? [yes/N] " reply
  [[ "$reply" == "yes" || "$reply" == "YES" ]] || { echo "Aborted."; exit 1; }
fi

[[ ! -L "$STATE_DIR/uninstalled-current" ]] || { echo "ERROR: refusing symlink uninstall archive directory" >&2; exit 1; }
mkdir -p "$STATE_DIR/uninstalled-current"
UNINSTALL_DIR="$(mktemp -d "$STATE_DIR/uninstalled-current/$(date +%Y%m%d-%H%M%S).XXXXXX")"
declare -a CURRENT_MOVED=() ORIGINAL_MOVED=()
SETTINGS_EDITED=0
SETTINGS_BEFORE="$UNINSTALL_DIR/settings-before"

rollback_uninstall() {
  local status=$?
  echo "ERROR: uninstall failed at command: $BASH_COMMAND; attempting rollback" >&2
  trap - ERR INT TERM
  set +e
  local rel
  # Undo the surgical settings edit first: restore the exact pre-uninstall bytes.
  if [[ "$SETTINGS_EDITED" -eq 1 && -f "$SETTINGS_BEFORE" && -e "$SETTINGS_FILE" ]]; then
    cp "$SETTINGS_BEFORE" "$SETTINGS_FILE"
  fi
  for ((i=${#ORIGINAL_MOVED[@]}-1; i>=0; i--)); do
    rel="${ORIGINAL_MOVED[$i]}"
    if [[ -e "$AGENT_DIR/$rel" || -L "$AGENT_DIR/$rel" ]]; then
      mkdir -p "$(dirname "$BACKUP_DIR/$rel")"
      mv "$AGENT_DIR/$rel" "$BACKUP_DIR/$rel"
    fi
  done
  for ((i=${#CURRENT_MOVED[@]}-1; i>=0; i--)); do
    rel="${CURRENT_MOVED[$i]}"
    if [[ -e "$UNINSTALL_DIR/$rel" || -L "$UNINSTALL_DIR/$rel" ]]; then
      mkdir -p "$(dirname "$AGENT_DIR/$rel")"
      mv "$UNINSTALL_DIR/$rel" "$AGENT_DIR/$rel"
    fi
  done
  rm -rf "$UNINSTALL_DIR"
  exit "$status"
}
trap rollback_uninstall ERR INT TERM

# --- Surgical settings cleanup (before any file moves; atomic write) ---------
# The python step writes only via os.replace at the very end, so a failure
# leaves the settings file untouched; a later failure triggers the rollback
# above, which restores the pre-uninstall bytes from the copy made here.
if [[ -f "$SETTINGS_SNIPPET_COPY" ]]; then
  if [[ -e "$SETTINGS_FILE" || -L "$SETTINGS_FILE" ]]; then
    [[ ! -L "$SETTINGS_FILE" ]] || { echo "ERROR: refusing symlinked settings file: $SETTINGS_FILE" >&2; exit 1; }
    [[ -f "$SETTINGS_FILE" ]] || { echo "ERROR: settings target is not a regular file: $SETTINGS_FILE" >&2; exit 1; }
    cp "$SETTINGS_FILE" "$SETTINGS_BEFORE"
    python3 - "$SETTINGS_SNIPPET_COPY" "$SETTINGS_WRITTEN_RECORD" "$SETTINGS_FILE" <<'PYEOF'
import json
import os
import sys
import tempfile

snippet_path, written_path, settings_path = sys.argv[1], sys.argv[2], sys.argv[3]

def source_prefix(source):
    # `npm:pi-subagents@0.90.0` -> `npm:pi-subagents`: entries match on the
    # source prefix so a version-bumped entry is still recognized as the
    # pack's own.
    if not isinstance(source, str) or not source:
        return None
    return source.rsplit("@", 1)[0]

with open(snippet_path, "r", encoding="utf-8") as f:
    snippet = json.load(f)
if not isinstance(snippet, dict):
    sys.stderr.write("ERROR: recorded settings snippet state is not a JSON object; aborting settings cleanup.\n")
    sys.exit(1)

written = {}
if os.path.exists(written_path):
    with open(written_path, "r", encoding="utf-8") as f:
        written = json.load(f)
    if not isinstance(written, dict):
        sys.stderr.write("ERROR: recorded written-values state is not a JSON object; aborting settings cleanup.\n")
        sys.exit(1)

try:
    with open(settings_path, "r", encoding="utf-8") as f:
        existing = json.load(f)
except (json.JSONDecodeError, OSError) as exc:
    sys.stderr.write(
        "ERROR: existing %s is not valid JSON (%s). The settings file must be valid JSON "
        "before the pack's entries can be removed; fix it manually and rerun the uninstaller.\n"
        % (settings_path, exc)
    )
    sys.exit(1)
if not isinstance(existing, dict):
    sys.stderr.write("ERROR: existing %s is not a JSON object; aborting settings cleanup.\n" % settings_path)
    sys.exit(1)

changed = False

# packages: remove the pack's entries by source match (the prefix recorded as
# written by the install, falling back to the recorded snippet); foreign
# entries stay.
prefixes = set(written.get("packagesSourcePrefixes") or [])
if not prefixes and isinstance(snippet.get("packages"), list):
    prefixes = set(
        source_prefix(entry.get("source"))
        for entry in snippet["packages"] if isinstance(entry, dict)
    ) - {None}
packages = existing.get("packages")
if isinstance(packages, list) and prefixes:
    kept, removed_count = [], 0
    for entry in packages:
        entry_prefix = source_prefix(entry.get("source")) if isinstance(entry, dict) else None
        if entry_prefix is not None and entry_prefix in prefixes:
            removed_count += 1
        else:
            kept.append(entry)
    if removed_count:
        changed = True
        print("Settings: removed %d pack package entr%s; kept %d foreign entr%s."
              % (removed_count, "y" if removed_count == 1 else "ies",
                 len(kept), "y" if len(kept) == 1 else "ies"))
        if kept:
            existing["packages"] = kept
        else:
            del existing["packages"]
    elif packages:
        print("Settings: no pack package entries to remove; kept %d foreign entr%s."
              % (len(packages), "y" if len(packages) == 1 else "ies"))

# subagents.disableBuiltins: removed only when it still equals the recorded
# written value; a user-modified value is kept and reported.
subagents = existing.get("subagents")
if isinstance(subagents, dict) and "disableBuiltins" in subagents:
    if "disableBuiltins" in written and subagents["disableBuiltins"] == written["disableBuiltins"]:
        del subagents["disableBuiltins"]
        changed = True
        print("Settings: removed subagents.disableBuiltins (it matched the value the pack wrote).")
        if not subagents:
            del existing["subagents"]
    else:
        print("Settings: kept subagents.disableBuiltins (it differs from the value the pack wrote).")

if not changed:
    print("Settings: nothing to remove; %s left unchanged." % settings_path)
    sys.exit(0)

payload = json.dumps(existing, indent=2, ensure_ascii=False) + "\n"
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

print("Settings: surgical cleanup written: %s" % settings_path)
PYEOF
    SETTINGS_EDITED=1
  else
    echo "Settings: no settings file at $SETTINGS_FILE; nothing to unmerge."
  fi
else
  echo "Settings: no settings record in installer state; settings.json left untouched."
fi

for ((i=${#RELS[@]}-1; i>=0; i--)); do
  rel="${RELS[$i]}"
  assert_safe_tree_parents "$AGENT_DIR" "$rel"
  assert_safe_tree_parents "$BACKUP_DIR" "$rel"
  target="$AGENT_DIR/$rel"
  if [[ -e "$target" || -L "$target" ]]; then
    mkdir -p "$(dirname "$UNINSTALL_DIR/$rel")"
    mv "$target" "$UNINSTALL_DIR/$rel"
    CURRENT_MOVED+=("$rel")
  fi
  if [[ -e "$BACKUP_DIR/$rel" || -L "$BACKUP_DIR/$rel" ]]; then
    mkdir -p "$(dirname "$target")"
    mv "$BACKUP_DIR/$rel" "$target"
    ORIGINAL_MOVED+=("$rel")
  fi
done

# Remove the parent directories the install created; rmdir only succeeds when
# they are empty, so any foreign content keeps the directory in place.
for parent in "${CREATED_DIRS[@]}"; do
  rmdir "$AGENT_DIR/$parent" 2>/dev/null || true
done

# File and settings restoration is complete; commit before cleaning state pointers.
trap - ERR INT TERM
rm -f "$MANIFEST" "$POINTER" "$ORIGIN" "$CREATED_RECORD" \
  "$SETTINGS_SNIPPET_COPY" "$SETTINGS_WRITTEN_RECORD" "$SETTINGS_BACKUPS_RECORD"
# Remove the state dir only when nothing (owner marker, backups, archives) is left.
rmdir "$STATE_DIR" 2>/dev/null || true

echo "The pack's managed files were removed/restored."
echo "Original files restored from: $BACKUP_DIR"
echo "Current installed files (including any local edits) preserved at: $UNINSTALL_DIR"
