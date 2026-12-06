#!/usr/bin/env bash
# uninstall.sh - surgical rollback for the OpenCode subagents pack.
#
# Modes (from <config-dir>, the OpenCode config directory; by default
# ~/.config/opencode, override with --config-dir <path>):
#   bash uninstall.sh [--yes] [--config-dir PATH]
#     Undoes what install.sh did:
#     - Removes exactly the files/directories listed in the pack's manifest
#       (10 agent files, 22 skill directories) and restores previously
#       existing originals from the recorded backup directory.
#     - Surgically removes only the pack's own keys from the merged config
#       file: an agent.<name> entry is deleted only if it still equals what
#       the pack's snippet wrote (user-modified entries are kept and
#       reported); the pack's skills.paths entries are removed while foreign
#       paths are kept.
#   bash uninstall.sh --purge-foundation-ai [--yes] [--config-dir PATH]
#     Fallback cleanup for a previous 11-agent "Foundation AI" install that
#     has no recorded state. Removes, by exact name only: the 11 Foundation
#     agent files; the three Foundation-only skill dirs (plan-validation,
#     project-management, security-advisory); foundation-ai/protocols/*.md
#     and foundation-ai/opencode.jsonc.fragment (then rmdir those two dirs
#     only if empty); and, when the config parses as JSON, the 11
#     agent.<name> keys, default_agent when it names one of the 11, and
#     skills.paths entries whose directory part names one of the three dirs.
#     Never touches .foundation-ai-state/ (the old pack's own backups), *.bak
#     files, shared-name skill dirs, subagent_depth, or anything else. Needs
#     no lean-pack state; removed items and a pre-edit config copy are moved
#     into .opencode-subagents-state/purge-<timestamp>/ before anything is
#     removed, and a mid-purge failure rolls everything back.
set -euo pipefail

ASSUME_YES=0
PURGE=0
CONFIG_DIR_ARG=""
CONFIG_DIR_SET=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --yes) ASSUME_YES=1 ;;
    --purge-foundation-ai)
      [[ "$PURGE" -eq 0 ]] || { echo "ERROR: --purge-foundation-ai given more than once" >&2; exit 2; }
      PURGE=1 ;;
    --config-dir)
      [[ $# -ge 2 && -n "$2" ]] || { echo "ERROR: --config-dir requires a path" >&2; exit 2; }
      CONFIG_DIR_ARG="$2"; CONFIG_DIR_SET=1; shift ;;
    --config-dir=*) CONFIG_DIR_ARG="${1#*=}"; CONFIG_DIR_SET=1 ;;
    *)
      echo "Usage: bash uninstall.sh [--yes] [--config-dir PATH]" >&2
      echo "       bash uninstall.sh --purge-foundation-ai [--yes] [--config-dir PATH]" >&2
      exit 2 ;;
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

[[ -d "$CONFIG_DIR" ]] || { echo "ERROR: config directory does not exist: $CONFIG_DIR" >&2; exit 1; }
CONFIG_DIR="$(cd "$CONFIG_DIR" && pwd -P)"
STATE_DIR="$CONFIG_DIR/.opencode-subagents-state"
OWNER_MARKER="$STATE_DIR/owner"
MANIFEST="$STATE_DIR/manifest.txt"
POINTER="$STATE_DIR/last-backup"
ORIGIN="$STATE_DIR/original-backup"
SNIPPET_COPY="$STATE_DIR/snippet.json"
CONFIG_TARGET_RECORD="$STATE_DIR/config-target"
CONFIG_BACKUPS_RECORD="$STATE_DIR/config-backups.txt"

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

# --- Purge mode: remove a previous "Foundation AI" install's leftovers ------
# Runs without any lean-pack state or ownership marker and is safe on a config
# dir that never had this pack. Only the exact names below are ever touched;
# discovered items and the pre-edit config are moved into
# <config-dir>/.opencode-subagents-state/purge-<timestamp>/ before anything is
# removed, and a mid-purge failure rolls everything back.
PURGE_AGENT_NAMES=(hari-seldon daniel-olivaw giskard-reventlov dors-venabili
  kelden-amadiro vasiliya-aliena elijah-baley hugo-amaryl han-fastolfe
  golan-trevize jothan-leebig)
PURGE_SKILL_DIRS=(plan-validation project-management security-advisory)

rollback_purge() {
  local status=$?
  echo "ERROR: purge failed at command: $BASH_COMMAND; attempting rollback" >&2
  trap - ERR INT TERM
  set +e
  local i rel
  # Undo the surgical config edit first: restore the exact pre-purge bytes.
  if [[ "$PURGE_CONFIG_EDITED" -eq 1 && -f "$PURGE_CONFIG_BEFORE" && -n "$PURGE_CONFIG_PATH" ]]; then
    cp "$PURGE_CONFIG_BEFORE" "$PURGE_CONFIG_PATH"
  fi
  for ((i=${#PURGE_MOVED[@]}-1; i>=0; i--)); do
    rel="${PURGE_MOVED[$i]}"
    if [[ -e "$PURGE_DIR/$rel" || -L "$PURGE_DIR/$rel" ]]; then
      mkdir -p "$(dirname "$CONFIG_DIR/$rel")"
      mv "$PURGE_DIR/$rel" "$CONFIG_DIR/$rel"
    fi
  done
  for ((i=${#PURGE_RMDIR[@]}-1; i>=0; i--)); do
    mkdir -p "$CONFIG_DIR/${PURGE_RMDIR[$i]}"
  done
  [[ -z "$PURGE_DIR" ]] || rm -rf "$PURGE_DIR"
  if [[ "$PURGE_STATE_DIR_CREATED" -eq 1 ]]; then
    rmdir "$STATE_DIR" 2>/dev/null
  fi
  exit "$status"
}

run_purge_foundation_ai() {
  local base name rel target resolved f reply py_rc purge_verdict=""
  local config_name="" config_path="" missing=0 config_pending=0 config_unreadable=0
  local -a found_rels=()

  # One python source for both config passes: "check" reports read-only
  # whether Foundation keys are pending, "apply" performs the surgical edit.
  local PURGE_PY
  PURGE_PY="$(cat <<'PURGE_PY_SOURCE'
import json
import os
import sys
import tempfile

# argv: <mode: check|apply> <config path>
#       <comma-separated Foundation agent names>
#       <comma-separated Foundation-only skill dir names>
mode, config_path = sys.argv[1], sys.argv[2]
agent_names = sys.argv[3].split(",")
skill_dir_names = set(sys.argv[4].split(","))

def names_foundation_skill_dir(entry):
    # A skills.paths entry belongs to the old pack when the directory part of
    # the path names one of the Foundation-only skill dirs, e.g.
    # .../skills/plan-validation/SKILL.md or a bare .../skills/plan-validation.
    if not isinstance(entry, str):
        return False
    return (os.path.basename(os.path.dirname(entry)) in skill_dir_names
            or os.path.basename(entry.rstrip("/")) in skill_dir_names)

try:
    with open(config_path, "r", encoding="utf-8") as f:
        existing = json.load(f)
except (json.JSONDecodeError, OSError) as exc:
    # An unparseable config is never fatal for the purge: the file stays
    # byte-identical and only apply mode prints the user-facing note.
    if mode == "apply":
        sys.stderr.write(
            "Purge note: %s is not valid JSON (%s); it is left byte-identical and "
            "its Foundation AI keys must be removed manually.\n" % (config_path, exc)
        )
    sys.exit(3)
if not isinstance(existing, dict):
    if mode == "apply":
        sys.stderr.write(
            "Purge note: %s is not a JSON object; it is left byte-identical and its "
            "Foundation AI keys must be removed manually.\n" % config_path
        )
    sys.exit(3)

agents = existing.get("agent")
skills = existing.get("skills")
default_agent = existing.get("default_agent")

pending = (
    (isinstance(agents, dict) and any(name in agents for name in agent_names))
    or (isinstance(default_agent, str) and default_agent in set(agent_names))
    or (isinstance(skills, dict) and isinstance(skills.get("paths"), list)
        and any(names_foundation_skill_dir(p) for p in skills["paths"]))
)

if mode == "check":
    print("PURGE_CONFIG_PENDING=%s" % ("yes" if pending else "no"))
    sys.exit(0)

if "subagent_depth" in existing:
    print('Purge note: "subagent_depth" was a manual old-pack merge key; left in place.')

changed = False

# agent.<name> is removed by exact name regardless of its value: the whole
# entry came with the old pack's manual merge.
if isinstance(agents, dict):
    removed = [name for name in agent_names if name in agents]
    for name in removed:
        del agents[name]
    if removed:
        changed = True
        print("Config: removed %d Foundation AI agent entr%s." % (
            len(removed), "y" if len(removed) == 1 else "ies"))
        if not agents:
            del existing["agent"]

if isinstance(default_agent, str) and default_agent in set(agent_names):
    del existing["default_agent"]
    changed = True
    print('Config: removed "default_agent" (it named the Foundation AI agent "%s").' % default_agent)

if isinstance(skills, dict) and isinstance(skills.get("paths"), list):
    kept = [p for p in skills["paths"] if not names_foundation_skill_dir(p)]
    removed_paths = len(skills["paths"]) - len(kept)
    if removed_paths:
        changed = True
        print("Config: removed %d Foundation AI skills.paths entr%s; kept %d foreign path%s." % (
            removed_paths, "y" if removed_paths == 1 else "ies",
            len(kept), "" if len(kept) == 1 else "s"))
        if kept:
            skills["paths"] = kept
        else:
            del skills["paths"]
            if not skills:
                del existing["skills"]

if not changed:
    print("Config: nothing to remove; %s left unchanged." % config_path)
    sys.exit(0)

payload = json.dumps(existing, indent=2, ensure_ascii=False) + "\n"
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

print("Config: purge written: %s" % config_path)
PURGE_PY_SOURCE
)"

  # --- Discovery (read-only, by exact name only) ----------------------------
  for base in "${PURGE_AGENT_NAMES[@]}"; do
    rel="agents/$base.md"
    if [[ -e "$CONFIG_DIR/$rel" || -L "$CONFIG_DIR/$rel" ]]; then
      found_rels+=("$rel")
    else
      missing=$((missing + 1))
    fi
  done
  for name in "${PURGE_SKILL_DIRS[@]}"; do
    rel="skills/$name"
    if [[ -e "$CONFIG_DIR/$rel" || -L "$CONFIG_DIR/$rel" ]]; then
      found_rels+=("$rel")
    else
      missing=$((missing + 1))
    fi
  done
  rel="foundation-ai/opencode.jsonc.fragment"
  if [[ -e "$CONFIG_DIR/$rel" || -L "$CONFIG_DIR/$rel" ]]; then
    found_rels+=("$rel")
  else
    missing=$((missing + 1))
  fi
  # protocols/*.md: exact .md files only, never a recursive delete; an
  # unmatched glob yields the literal pattern, which the -e test skips.
  local protocols_seen=0
  for f in "$CONFIG_DIR/foundation-ai/protocols/"*.md; do
    if [[ ! -e "$f" && ! -L "$f" ]]; then
      [[ "$protocols_seen" -gt 0 ]] || missing=$((missing + 1))
      continue
    fi
    protocols_seen=$((protocols_seen + 1))
    found_rels+=("foundation-ai/protocols/$(basename "$f")")
  done

  # --- Config target resolution (read-only inspection) ----------------------
  if [[ -e "$CONFIG_DIR/opencode.jsonc" || -L "$CONFIG_DIR/opencode.jsonc" ]]; then
    config_name="opencode.jsonc"
  elif [[ -e "$CONFIG_DIR/opencode.json" || -L "$CONFIG_DIR/opencode.json" ]]; then
    config_name="opencode.json"
  fi
  local agents_csv dirs_csv
  if [[ -n "$config_name" ]]; then
    config_path="$CONFIG_DIR/$config_name"
    [[ ! -L "$config_path" ]] || { echo "ERROR: refusing symlinked config file: $config_path" >&2; exit 1; }
    [[ -f "$config_path" ]] || { echo "ERROR: config target is not a regular file: $config_path" >&2; exit 1; }
    agents_csv="$(IFS=,; echo "${PURGE_AGENT_NAMES[*]}")"
    dirs_csv="$(IFS=,; echo "${PURGE_SKILL_DIRS[*]}")"
    # The check pass is read-only and runs before the rollback trap exists,
    # so a plain set +e capture is safe here.
    set +e
    purge_verdict="$(python3 -c "$PURGE_PY" check "$config_path" "$agents_csv" "$dirs_csv")"
    py_rc=$?
    set -e
    case "$py_rc" in
      0) if [[ "$purge_verdict" == "PURGE_CONFIG_PENDING=yes" ]]; then config_pending=1; fi ;;
      3) config_unreadable=1 ;;
      *) exit "$py_rc" ;;
    esac
  fi

  echo "Foundation AI purge removes, by exact name only, from:"
  echo "  $CONFIG_DIR"
  echo "Found ${#found_rels[@]} file/dir item(s) to remove; $missing exact-name item(s) not found (skipped)."
  if [[ -n "$config_name" && "$config_unreadable" -eq 0 ]]; then
    if [[ "$config_pending" -eq 1 ]]; then
      echo "Config: Foundation AI keys pending removal in $config_name."
    else
      echo "Config: no Foundation AI keys to remove in $config_name."
    fi
  fi
  echo "Left alone: .foundation-ai-state/, *.bak/backup files, shared-name skill dirs,"
  echo "subagent_depth, and everything else."

  if [[ "${#found_rels[@]}" -eq 0 && "$config_pending" -eq 0 ]]; then
    if [[ "$config_unreadable" -eq 1 ]]; then
      echo "Purge note: the config file could not be parsed as JSON; it was not modified." >&2
    fi
    echo "Nothing to purge in $CONFIG_DIR."
    return 0
  fi

  # --- Preflight: every found target must be local and unambiguous ----------
  for rel in "${found_rels[@]}"; do
    assert_safe_tree_parents "$CONFIG_DIR" "$rel"
    target="$CONFIG_DIR/$rel"
    [[ ! -L "$target" ]] || { echo "ERROR: refusing symlinked purge target: $target" >&2; exit 1; }
    case "$rel" in
      skills/*)
        [[ -d "$target" ]] || { echo "ERROR: expected a directory at $target" >&2; exit 1; } ;;
      *)
        [[ -f "$target" ]] || { echo "ERROR: expected a regular file at $target" >&2; exit 1; } ;;
    esac
    resolved="$(cd "$(dirname "$target")" && pwd -P)/$(basename "$target")"
    case "$resolved" in
      "$CONFIG_DIR"/*) ;;
      *) echo "ERROR: purge target resolves outside the config directory: $target" >&2; exit 1 ;;
    esac
  done

  if [[ "$ASSUME_YES" -ne 1 ]]; then
    read -r -p "Proceed? [yes/N] " reply
    [[ "$reply" == "yes" || "$reply" == "YES" ]] || { echo "Aborted."; exit 1; }
  fi

  # --- Backup location: reached only when at least one item will go ---------
  PURGE_DIR=""
  PURGE_STATE_DIR_CREATED=0
  PURGE_CONFIG_EDITED=0
  PURGE_CONFIG_PATH=""
  PURGE_CONFIG_BEFORE=""
  PURGE_MOVED=()
  PURGE_RMDIR=()
  [[ ! -L "$STATE_DIR" ]] || { echo "ERROR: refusing symlink installer state directory: $STATE_DIR" >&2; exit 1; }
  [[ ! -e "$STATE_DIR" || -d "$STATE_DIR" ]] || { echo "ERROR: installer state path is not a directory: $STATE_DIR" >&2; exit 1; }
  [[ -e "$STATE_DIR" ]] || PURGE_STATE_DIR_CREATED=1
  trap rollback_purge ERR INT TERM
  mkdir -p "$STATE_DIR"
  PURGE_DIR="$(mktemp -d "$STATE_DIR/purge-$(date +%Y%m%d-%H%M%S).XXXXXX")"

  # --- Surgical config cleanup (before any file moves; atomic write) --------
  # Same ordering as the normal uninstall: the config is edited first and the
  # pre-edit copy in the backup restores it if a later step fails. The apply
  # pass exits 3 for an unparseable config (note already printed); the purge
  # then continues with the files, leaving the config byte-identical.
  if [[ -n "$config_name" ]]; then
    PURGE_CONFIG_PATH="$config_path"
    PURGE_CONFIG_BEFORE="$PURGE_DIR/config-before"
    cp "$PURGE_CONFIG_PATH" "$PURGE_CONFIG_BEFORE"
    py_rc=0
    # The || keeps the python command exempt from the ERR trap; its status is
    # handled explicitly below.
    python3 -c "$PURGE_PY" apply "$PURGE_CONFIG_PATH" "$agents_csv" "$dirs_csv" || py_rc=$?
    case "$py_rc" in
      0) PURGE_CONFIG_EDITED=1 ;;
      3) : ;;  # unparseable config: note printed, config left byte-identical
      *)
        # Unexpected python failure (e.g. disk full): nothing has been moved
        # yet, so restoring the config bytes and removing the fresh backup
        # fully undoes the purge.
        echo "ERROR: config purge step failed (status $py_rc); attempting rollback" >&2
        cp "$PURGE_CONFIG_BEFORE" "$PURGE_CONFIG_PATH"
        rm -rf "$PURGE_DIR"
        if [[ "$PURGE_STATE_DIR_CREATED" -eq 1 ]]; then rmdir "$STATE_DIR" 2>/dev/null; fi
        exit "$py_rc"
        ;;
    esac
  fi

  # --- Move the discovered items into the backup (this is the removal) ------
  for rel in "${found_rels[@]}"; do
    assert_safe_tree_parents "$CONFIG_DIR" "$rel"
    target="$CONFIG_DIR/$rel"
    mkdir -p "$PURGE_DIR/$(dirname "$rel")"
    mv "$target" "$PURGE_DIR/$rel"
    PURGE_MOVED+=("$rel")
    echo "Purge: removed $rel"
  done

  # --- rmdir the foundation-ai dirs only if they are now empty --------------
  for rel in foundation-ai/protocols foundation-ai; do
    if [[ -d "$CONFIG_DIR/$rel" && ! -L "$CONFIG_DIR/$rel" ]]; then
      if rmdir "$CONFIG_DIR/$rel" 2>/dev/null; then
        PURGE_RMDIR+=("$rel")
        echo "Purge: removed empty dir $rel"
      else
        echo "Purge note: $rel still holds unknown content; left in place."
      fi
    fi
  done

  if [[ -e "$CONFIG_DIR/.foundation-ai-state" || -L "$CONFIG_DIR/.foundation-ai-state" ]]; then
    echo "Purge note: .foundation-ai-state/ left in place (it holds the old pack's own backups, possibly your original files)."
  fi

  trap - ERR INT TERM
  echo "Purge: ${#found_rels[@]} file/dir item(s) removed; $missing exact-name item(s) not found."
  echo "Purge: removed items and the pre-edit config are backed up at: $PURGE_DIR"
}

if [[ "$PURGE" -eq 1 ]]; then
  run_purge_foundation_ai
  exit 0
fi

[[ ! -L "$STATE_DIR" && ! -L "$OWNER_MARKER" && ! -L "$MANIFEST" && ! -L "$ORIGIN" \
  && ! -L "$SNIPPET_COPY" && ! -L "$CONFIG_TARGET_RECORD" ]] || {
  echo "ERROR: refusing symlink installer state" >&2; exit 1; }
[[ -f "$OWNER_MARKER" && "$(cat "$OWNER_MARKER")" == "opencode-subagents-managed-v1" && -f "$MANIFEST" && -f "$ORIGIN" ]] || {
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
    agents/*.md|skills/*) ;;
    *) echo "ERROR: unexpected managed path in manifest: $rel" >&2; exit 1 ;;
  esac
  assert_safe_tree_parents "$CONFIG_DIR" "$rel"
  assert_safe_tree_parents "$BACKUP_DIR" "$rel"
  [[ ! -L "$BACKUP_DIR/$rel" ]] || { echo "ERROR: backup contains symlink path: $rel" >&2; exit 1; }
done

if [[ "$ASSUME_YES" -ne 1 ]]; then
  echo "Uninstall only the paths listed in:"
  echo "  $MANIFEST"
  echo "Previously existing managed files will be restored from:"
  echo "  $BACKUP_DIR"
  echo "Only the pack's own entries will be removed from the merged config file;"
  echo "user-modified agent entries and foreign skills.paths entries are kept."
  read -r -p "Proceed? [yes/N] " reply
  [[ "$reply" == "yes" || "$reply" == "YES" ]] || { echo "Aborted."; exit 1; }
fi

[[ ! -L "$STATE_DIR/uninstalled-current" ]] || { echo "ERROR: refusing symlink uninstall archive directory" >&2; exit 1; }
mkdir -p "$STATE_DIR/uninstalled-current"
UNINSTALL_DIR="$(mktemp -d "$STATE_DIR/uninstalled-current/$(date +%Y%m%d-%H%M%S).XXXXXX")"
declare -a CURRENT_MOVED=() ORIGINAL_MOVED=()
CONFIG_EDITED=0
CONFIG_TARGET_PATH=""
CONFIG_BEFORE="$UNINSTALL_DIR/config-before"

rollback_uninstall() {
  local status=$?
  echo "ERROR: uninstall failed at command: $BASH_COMMAND; attempting rollback" >&2
  trap - ERR INT TERM
  set +e
  local rel
  # Undo the surgical config edit first: restore the exact pre-uninstall bytes.
  if [[ "$CONFIG_EDITED" -eq 1 && -f "$CONFIG_BEFORE" && -n "$CONFIG_TARGET_PATH" ]]; then
    cp "$CONFIG_BEFORE" "$CONFIG_TARGET_PATH"
  fi
  for ((i=${#ORIGINAL_MOVED[@]}-1; i>=0; i--)); do
    rel="${ORIGINAL_MOVED[$i]}"
    if [[ -e "$CONFIG_DIR/$rel" || -L "$CONFIG_DIR/$rel" ]]; then
      mkdir -p "$(dirname "$BACKUP_DIR/$rel")"
      mv "$CONFIG_DIR/$rel" "$BACKUP_DIR/$rel"
    fi
  done
  for ((i=${#CURRENT_MOVED[@]}-1; i>=0; i--)); do
    rel="${CURRENT_MOVED[$i]}"
    if [[ -e "$UNINSTALL_DIR/$rel" || -L "$UNINSTALL_DIR/$rel" ]]; then
      mkdir -p "$(dirname "$CONFIG_DIR/$rel")"
      mv "$UNINSTALL_DIR/$rel" "$CONFIG_DIR/$rel"
    fi
  done
  rm -rf "$UNINSTALL_DIR"
  exit "$status"
}
trap rollback_uninstall ERR INT TERM

# --- Surgical config cleanup (before any file moves; atomic write) ----------
# The python step writes only via os.replace at the very end, so a failure
# leaves the config untouched; a later failure triggers the rollback above,
# which restores the pre-uninstall bytes from the copy made here.
CONFIG_TARGET_NAME=""
[[ ! -f "$CONFIG_TARGET_RECORD" ]] || CONFIG_TARGET_NAME="$(cat "$CONFIG_TARGET_RECORD")"
if [[ -f "$SNIPPET_COPY" && -n "$CONFIG_TARGET_NAME" ]]; then
  case "$CONFIG_TARGET_NAME" in
    opencode.json|opencode.jsonc) ;;
    *) echo "ERROR: unexpected config target recorded in state: $CONFIG_TARGET_NAME" >&2; exit 1 ;;
  esac
  CONFIG_TARGET_PATH="$CONFIG_DIR/$CONFIG_TARGET_NAME"
  if [[ -e "$CONFIG_TARGET_PATH" || -L "$CONFIG_TARGET_PATH" ]]; then
    [[ ! -L "$CONFIG_TARGET_PATH" ]] || { echo "ERROR: refusing symlinked config file: $CONFIG_TARGET_PATH" >&2; exit 1; }
    cp "$CONFIG_TARGET_PATH" "$CONFIG_BEFORE"
    python3 - "$SNIPPET_COPY" "$CONFIG_TARGET_PATH" <<'PYEOF'
import json
import os
import sys
import tempfile

snippet_path, config_path = sys.argv[1], sys.argv[2]

with open(snippet_path, "r", encoding="utf-8") as f:
    snippet = json.load(f)
if not isinstance(snippet, dict):
    sys.stderr.write("ERROR: recorded snippet state is not a JSON object; aborting config cleanup.\n")
    sys.exit(1)

try:
    with open(config_path, "r", encoding="utf-8") as f:
        existing = json.load(f)
except (json.JSONDecodeError, OSError) as exc:
    sys.stderr.write(
        "ERROR: existing %s is not valid JSON (%s). The config file must be valid JSON "
        "before the pack's entries can be removed; fix it manually and rerun the uninstaller.\n"
        % (config_path, exc)
    )
    sys.exit(1)
if not isinstance(existing, dict):
    sys.stderr.write("ERROR: existing %s is not a JSON object; aborting config cleanup.\n" % config_path)
    sys.exit(1)

changed = False

# agent.<name> is deleted only when its value still equals what the pack's
# snippet wrote; a user-modified entry is kept and reported.
agents = existing.get("agent")
if isinstance(agents, dict):
    snippet_agents = snippet.get("agent") or {}
    removed, kept = [], []
    for name in list(agents):
        if name in snippet_agents:
            if agents[name] == snippet_agents[name]:
                del agents[name]
                removed.append(name)
            else:
                kept.append(name)
    if removed:
        changed = True
        print("Config: removed %d pack agent entr%s." % (len(removed), "y" if len(removed) == 1 else "ies"))
    if kept:
        print("Config: kept user-modified agent entries: %s" % ", ".join(sorted(kept)))
    if removed and not agents:
        del existing["agent"]

# Remove only the pack's skills.paths entries; foreign paths stay.
skills = existing.get("skills")
snippet_paths = set((snippet.get("skills") or {}).get("paths") or [])
if isinstance(skills, dict) and isinstance(skills.get("paths"), list):
    paths = skills["paths"]
    kept_paths = [p for p in paths if p not in snippet_paths]
    removed_count = len(paths) - len(kept_paths)
    if removed_count:
        changed = True
        print("Config: removed %d pack skills.paths entr%s; kept %d foreign path%s."
              % (removed_count, "y" if removed_count == 1 else "ies",
                 len(kept_paths), "" if len(kept_paths) == 1 else "s"))
        if kept_paths:
            skills["paths"] = kept_paths
        else:
            del skills["paths"]
            if not skills:
                del existing["skills"]
    elif paths:
        print("Config: no pack skills.paths entries to remove; kept %d foreign path%s."
              % (len(paths), "" if len(paths) == 1 else "s"))

if not changed:
    print("Config: nothing to remove; %s left unchanged." % config_path)
    sys.exit(0)

payload = json.dumps(existing, indent=2, ensure_ascii=False) + "\n"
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

print("Config: surgical cleanup written: %s" % config_path)
PYEOF
    CONFIG_EDITED=1
  else
    echo "Config: no config file at $CONFIG_TARGET_PATH; nothing to unmerge."
  fi
else
  echo "Config: no snippet/config record in installer state; config file left untouched."
fi

for ((i=${#RELS[@]}-1; i>=0; i--)); do
  rel="${RELS[$i]}"
  assert_safe_tree_parents "$CONFIG_DIR" "$rel"
  assert_safe_tree_parents "$BACKUP_DIR" "$rel"
  target="$CONFIG_DIR/$rel"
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

# File and config restoration is complete; commit before cleaning state pointers.
trap - ERR INT TERM
rm -f "$MANIFEST" "$POINTER" "$ORIGIN" "$CONFIG_TARGET_RECORD" "$SNIPPET_COPY" "$CONFIG_BACKUPS_RECORD"

echo "The pack's managed files were removed/restored."
echo "Original files restored from: $BACKUP_DIR"
echo "Current installed files (including any local edits) preserved at: $UNINSTALL_DIR"
