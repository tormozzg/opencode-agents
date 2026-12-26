#!/usr/bin/env bash
# install.sh - transactional installer for the OpenCode subagents pack.
#
# Installs (into <config-dir>, the OpenCode config directory; by default
# ~/.config/opencode, override with --config-dir <path>):
#   - 10 agent files from ./agents/*.md    -> <config-dir>/agents/
#   - 25 skill directories from ./skills/* -> <config-dir>/skills/
#   - Copies ./opencode.jsonc.snippet (pure JSON) to
#     <config-dir>/.opencode-subagents-state/snippet.json for reference.
#
# Your OpenCode config file is NEVER touched: merge the snippet's agent
# entries and skills.paths into your opencode.jsonc manually, then restart
# OpenCode. The installer needs nothing beyond bash and coreutils.
#
# Transactional safety: every path is staged and collision-checked before
# anything moves; a failure at any point rolls the config dir back to
# exactly its pre-install state.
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
# The snippet copy is the reference the user merges into opencode.jsonc by
# hand; it is kept after an uninstall so the manual cleanup has a source.
SNIPPET_COPY="$STATE_DIR/snippet.json"

[[ -d "$AGENT_SRC" && -d "$SKILL_SRC" && -f "$SNIPPET_SRC" ]] || {
  echo "ERROR: pack source files are incomplete (agents/, skills/, opencode.jsonc.snippet)." >&2; exit 1;
}

[[ ! -L "$STATE_DIR" ]] || { echo "ERROR: refusing symlink state directory: $STATE_DIR" >&2; exit 1; }
[[ ! -L "$OWNER_MARKER" && ! -L "$MANIFEST" && ! -L "$POINTER" && ! -L "$ORIGIN" \
  && ! -L "$SNIPPET_COPY" ]] || {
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
  echo "Install $agent_count agents and $skill_count skills into:"
  echo "  $CONFIG_DIR"
  echo "Your opencode.jsonc is not touched; the config snippet is copied to:"
  echo "  $SNIPPET_COPY (merge it into your opencode.jsonc manually)"
  echo "Existing pack-managed paths will be backed up to:"
  echo "  $STATE_DIR/backups/"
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

declare -a DONE=()
rollback() {
  trap - ERR INT TERM
  set +e
  local rel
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

# ---------------- Commit: write the manifest and backup pointers -----------
printf '%s\n' "${RELS[@]}" > "$STAGE_DIR/manifest.txt"
printf '%s\n' "$BACKUP_DIR" > "$STAGE_DIR/last-backup"
mv "$STAGE_DIR/manifest.txt" "$MANIFEST"
mv "$STAGE_DIR/last-backup" "$POINTER"
if [[ ! -f "$ORIGIN" ]]; then printf '%s\n' "$BACKUP_DIR" > "$STAGE_DIR/original-backup"; mv "$STAGE_DIR/original-backup" "$ORIGIN"; fi
cp "$SNIPPET_SRC" "$STAGE_DIR/snippet.json"
mv "$STAGE_DIR/snippet.json" "$SNIPPET_COPY"
rm -rf "$STAGE_DIR"
trap - ERR INT TERM

echo ""
echo "The pack is installed."
echo "  Agents : $CONFIG_DIR/agents  (from $AGENT_SRC)"
echo "  Skills : $CONFIG_DIR/skills  (from $SKILL_SRC)"
echo "  Config : your opencode.jsonc was not modified."
echo "  Snippet: $SNIPPET_COPY"
echo "Merge the snippet's agent entries and skills.paths into your opencode.jsonc manually."
echo "Restart OpenCode after merging the config snippet."
