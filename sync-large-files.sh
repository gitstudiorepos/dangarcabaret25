#!/usr/bin/env bash
# =============================================================================
# sync-large-files.sh — Safe, Resumable Git LFS Sync for Large Media Files
# Generated for: DangarCabaret25 (https://github.com/gitstudiorepos/dangarcabaret25)
# Works drop-in on ANY Git LFS repository and branch!
#
# Why this exists:
#   'git add' copies every LFS-tracked media file into '.git/lfs/objects/'
#   before upload. Adding hundreds of GB at once can exceed free SSD space.
#   This script:
#     1. Recovers automatically from any interrupted previous run (pushes any
#        unpushed commit, resets half-staged index, and prunes stale LFS cache).
#     2. Batches small files (< threshold, default 100 MB) in one commit/push.
#     3. Adds, commits, pushes, and force-prunes large files (>= threshold)
#        ONE BY ONE in ascending size order (smallest -> largest), verifying
#        each copy on the remote before freeing local cache.
#
# Safe to cancel (Ctrl+C) anytime: simply run './sync-large-files.sh' again
# to resume right where it left off.
#
# Companion monitor (run in a second Terminal window):
#   ./check-sync-progress.sh
# =============================================================================
set -euo pipefail

# Avoid Go net/http HTTP/2 per-stream flow-control bottleneck (~4.3 MB/s cap on GCS PUTs)
if [[ ",${GODEBUG:-}," != *",http2client=0,"* ]]; then
  export GODEBUG="${GODEBUG:+${GODEBUG},}http2client=0"
fi

# Defaults
DRY_RUN=0
ASSUME_YES=0
PARALLEL_MODE=0
THRESHOLD_MB=100
BUFFER_GB=5
MAX_BATCH_MB=500
MAX_BATCH_FILES=0
CONCURRENT_TRANSFERS=6
SET_THRESHOLD=0
SET_MAX_BATCH_MB=0
SET_MAX_BATCH_FILES=0
SET_CONCURRENT=0
CLI_BRANCH=""
INCLUDE_PATS=()
PATHS_FILES=()

usage() {
  cat <<'EOF'
Usage: ./sync-large-files.sh [options]

Options:
  -n, --dry-run            Preview recovery state, small-file batch, and sorted
                           large-file queue without modifying anything.
  -y, --yes                Non-interactive mode (no confirmation prompt; ideal
                           for AI agents or unattended overnight runs).
  -t, --threshold-mb <MB>  Size cutoff in MB (1 MB = 1,000,000 bytes). Files
                           below this batch together; files >= this sync one by
                           one smallest-first. Pass 0 to sync ALL files 1-by-1.
                           (Default: 100)
      --max-batch-mb <MB>  Max cumulative MB per Phase 1 small-file batch
                           commit/push (0 = single batch). (Default: 500)
      --max-batch-files <N> Max files per Phase 1 batch (0 = unlimited).
                           (Default: 0)
      --concurrent <N>     Concurrent Git LFS transfer streams (lfs.concurrenttransfers).
                           (Default: 6)
      --parallel           High-throughput bounded preset: sets --threshold-mb 30000
                           --max-batch-mb 120000 --max-batch-files 24 --concurrent 6
                           (unless overridden by explicit flags).
  -b, --buffer-gb <GB>     Free-space safety buffer in GB (1 GB = 1,000,000,000
                           bytes). (Default: 5)
      --branch <name>      Target Git branch (defaults to current branch, or
                           'main' on an unborn/detached HEAD).
      --include <path>     Only sync files matching this exact path or folder
                           prefix (repeatable).
      --paths-file <file>  Only sync paths/prefixes listed in <file>, one per
                           line (repeatable; ignores blank lines and # comments).
  -h, --help               Show this help message.
EOF
}

ORIG_PWD="$(pwd)"
ORIG_ARGS=("$@")
while [[ $# -gt 0 ]]; do
  case "$1" in
    -n|--dry-run)
      DRY_RUN=1
      shift
      ;;
    -y|--yes)
      ASSUME_YES=1
      shift
      ;;
    --parallel)
      PARALLEL_MODE=1
      shift
      ;;
    -t|--threshold-mb)
      if [[ $# -lt 2 || ! "$2" =~ ^[0-9]+$ ]]; then
        echo "❌ Error: --threshold-mb requires a non-negative integer (0 or greater)." >&2
        exit 1
      fi
      THRESHOLD_MB="$2"
      SET_THRESHOLD=1
      shift 2
      ;;
    --threshold-mb=*)
      VAL="${1#*=}"
      if [[ ! "$VAL" =~ ^[0-9]+$ ]]; then
        echo "❌ Error: --threshold-mb requires a non-negative integer (0 or greater)." >&2
        exit 1
      fi
      THRESHOLD_MB="$VAL"
      SET_THRESHOLD=1
      shift
      ;;
    --max-batch-mb)
      if [[ $# -lt 2 || ! "$2" =~ ^[0-9]+$ ]]; then
        echo "❌ Error: --max-batch-mb requires a non-negative integer (0 or greater)." >&2
        exit 1
      fi
      MAX_BATCH_MB="$2"
      SET_MAX_BATCH_MB=1
      shift 2
      ;;
    --max-batch-mb=*)
      VAL="${1#*=}"
      if [[ ! "$VAL" =~ ^[0-9]+$ ]]; then
        echo "❌ Error: --max-batch-mb requires a non-negative integer (0 or greater)." >&2
        exit 1
      fi
      MAX_BATCH_MB="$VAL"
      SET_MAX_BATCH_MB=1
      shift
      ;;
    --max-batch-files)
      if [[ $# -lt 2 || ! "$2" =~ ^[0-9]+$ ]]; then
        echo "❌ Error: --max-batch-files requires a non-negative integer (0 or greater)." >&2
        exit 1
      fi
      MAX_BATCH_FILES="$2"
      SET_MAX_BATCH_FILES=1
      shift 2
      ;;
    --max-batch-files=*)
      VAL="${1#*=}"
      if [[ ! "$VAL" =~ ^[0-9]+$ ]]; then
        echo "❌ Error: --max-batch-files requires a non-negative integer (0 or greater)." >&2
        exit 1
      fi
      MAX_BATCH_FILES="$VAL"
      SET_MAX_BATCH_FILES=1
      shift
      ;;
    --concurrent)
      if [[ $# -lt 2 || ! "$2" =~ ^[1-9][0-9]*$ ]]; then
        echo "❌ Error: --concurrent requires a positive integer (1 or greater)." >&2
        exit 1
      fi
      CONCURRENT_TRANSFERS="$2"
      SET_CONCURRENT=1
      shift 2
      ;;
    --concurrent=*)
      VAL="${1#*=}"
      if [[ ! "$VAL" =~ ^[1-9][0-9]*$ ]]; then
        echo "❌ Error: --concurrent requires a positive integer (1 or greater)." >&2
        exit 1
      fi
      CONCURRENT_TRANSFERS="$VAL"
      SET_CONCURRENT=1
      shift
      ;;
    -b|--buffer-gb)
      if [[ $# -lt 2 ]] || ! awk -v g="$2" 'BEGIN { exit !(g ~ /^[0-9]+(\.[0-9]+)?$/) }'; then
        echo "❌ Error: --buffer-gb requires a non-negative number (e.g. 5 or 1)." >&2
        exit 1
      fi
      BUFFER_GB="$2"
      shift 2
      ;;
    --buffer-gb=*)
      VAL="${1#*=}"
      if ! awk -v g="$VAL" 'BEGIN { exit !(g ~ /^[0-9]+(\.[0-9]+)?$/) }'; then
        echo "❌ Error: --buffer-gb requires a non-negative number (e.g. 5 or 1)." >&2
        exit 1
      fi
      BUFFER_GB="$VAL"
      shift
      ;;
    --branch)
      if [[ $# -lt 2 || -z "${2:-}" ]]; then
        echo "❌ Error: --branch requires a branch name." >&2
        exit 1
      fi
      CLI_BRANCH="$2"
      shift 2
      ;;
    --branch=*)
      CLI_BRANCH="${1#*=}"
      if [[ -z "$CLI_BRANCH" ]]; then
        echo "❌ Error: --branch requires a branch name." >&2
        exit 1
      fi
      shift
      ;;
    --include)
      if [[ $# -lt 2 || -z "${2:-}" ]]; then
        echo "❌ Error: --include requires a path or folder prefix." >&2
        exit 1
      fi
      INCLUDE_PATS+=("$2")
      shift 2
      ;;
    --include=*)
      VAL="${1#*=}"
      if [[ -z "$VAL" ]]; then
        echo "❌ Error: --include requires a path or folder prefix." >&2
        exit 1
      fi
      INCLUDE_PATS+=("$VAL")
      shift
      ;;
    --paths-file)
      if [[ $# -lt 2 || -z "${2:-}" ]]; then
        echo "❌ Error: --paths-file requires a file path." >&2
        exit 1
      fi
      PATHS_FILES+=("$2")
      shift 2
      ;;
    --paths-file=*)
      VAL="${1#*=}"
      if [[ -z "$VAL" ]]; then
        echo "❌ Error: --paths-file requires a file path." >&2
        exit 1
      fi
      PATHS_FILES+=("$VAL")
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "❌ Unknown option: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

if [[ "$PARALLEL_MODE" -eq 1 ]]; then
  if [[ "$SET_THRESHOLD" -eq 0 ]]; then THRESHOLD_MB=30000; fi
  if [[ "$SET_MAX_BATCH_MB" -eq 0 ]]; then MAX_BATCH_MB=120000; fi
  if [[ "$SET_MAX_BATCH_FILES" -eq 0 ]]; then MAX_BATCH_FILES=24; fi
  if [[ "$SET_CONCURRENT" -eq 0 ]]; then CONCURRENT_TRANSFERS=6; fi
fi

# Keep macOS awake (display, disk, and USB SSD) during multi-hour uploads (skip for --dry-run)
if [[ "$DRY_RUN" -eq 0 && -z "${__SYNC_CAFFEINATED:-}" ]] && command -v caffeinate >/dev/null 2>&1; then
  if [[ ${#ORIG_ARGS[@]} -gt 0 ]]; then
    exec env __SYNC_CAFFEINATED=1 caffeinate -dimsu "$0" "${ORIG_ARGS[@]}"
  else
    exec env __SYNC_CAFFEINATED=1 caffeinate -dimsu "$0"
  fi
fi

if ! command -v git >/dev/null 2>&1; then
  echo "❌ Error: git is not installed." >&2
  exit 1
fi

# Resolve repository root dynamically so running from any subfolder or symlink works
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(git rev-parse --show-toplevel 2>/dev/null || git -C "$SCRIPT_DIR" rev-parse --show-toplevel 2>/dev/null || true)"
if [[ -z "$REPO_ROOT" ]]; then
  echo "❌ Error: Not inside a Git repository." >&2
  exit 1
fi
cd "$REPO_ROOT"
REPO_LABEL="$(basename "$REPO_ROOT")"

GIT_DIR="$(git rev-parse --git-dir 2>/dev/null || true)"
if [[ -z "$GIT_DIR" ]]; then
  echo "❌ Error: Unable to locate .git directory." >&2
  exit 1
fi
# Convert GIT_DIR to an absolute path (required by GIT_LFS_PROGRESS)
GIT_DIR="$(cd "$GIT_DIR" && pwd)"
LFS_DIR="$GIT_DIR/lfs"
mkdir -p "$LFS_DIR"

STATE_FILE="$LFS_DIR/sync_state.env"
PROGRESS_FILE="$LFS_DIR/sync_progress.log"
PID_FILE="$LFS_DIR/sync.pid"
ACTIVE_PATTERNS_FILE="$LFS_DIR/sync_active_patterns.txt"

THRESHOLD_BYTES=$(( THRESHOLD_MB * 1000000 ))
MAX_BATCH_BYTES=$(( MAX_BATCH_MB * 1000000 ))
SAFETY_BUFFER_BYTES="$(awk -v g="$BUFFER_GB" 'BEGIN { printf "%.0f", g * 1000000000 }')"
LFS_AUTO_TRACK_MIN_BYTES="$THRESHOLD_BYTES"
if (( THRESHOLD_MB < 50 )); then
  LFS_AUTO_TRACK_MIN_BYTES=50000000
fi

# Resolve active branch dynamically (supports main, master, dev, feature branches, and unborn HEAD)
CURRENT_BRANCH="$(git symbolic-ref --short HEAD 2>/dev/null || echo main)"
if [[ -n "$CLI_BRANCH" ]]; then
  CURRENT_BRANCH="$CLI_BRANCH"
fi
TARGET_BRANCH="$CURRENT_BRANCH"

# Temp workspace cleaned on exit
TMP_WORK="$(mktemp -d "${TMPDIR:-/tmp}/gitstudio-sync.XXXXXX")"

# Build unified filter pattern file if --include or --paths-file was specified
HAS_FILTER=0
FILTER_PATTERNS_FILE="$TMP_WORK/filter_patterns.txt"
: > "$FILTER_PATTERNS_FILE"
if [[ ${#INCLUDE_PATS[@]} -gt 0 ]]; then
  HAS_FILTER=1
  for pat in "${INCLUDE_PATS[@]}"; do
    printf '%s\n' "$pat" >> "$FILTER_PATTERNS_FILE"
  done
fi
if [[ ${#PATHS_FILES[@]} -gt 0 ]]; then
  HAS_FILTER=1
  for pf in "${PATHS_FILES[@]}"; do
    resolved_pf=""
    if [[ -f "$pf" ]]; then
      resolved_pf="$pf"
    elif [[ -f "$ORIG_PWD/$pf" ]]; then
      resolved_pf="$ORIG_PWD/$pf"
    elif [[ -f "$REPO_ROOT/$pf" ]]; then
      resolved_pf="$REPO_ROOT/$pf"
    else
      echo "❌ Error: --paths-file not found: $pf" >&2
      rm -rf "$TMP_WORK"
      exit 1
    fi
    cat "$resolved_pf" >> "$FILTER_PATTERNS_FILE"
    printf '\n' >> "$FILTER_PATTERNS_FILE"
  done
fi

# Helpers
get_file_size() {
  local f="$1"
  stat -f%z "$f" 2>/dev/null || stat -c%s "$f"
}

get_free_bytes() {
  df -Pk . | awk 'NR==2 {printf "%.0f\n", $4 * 1024}'
}

human_size() {
  awk -v b="$1" 'BEGIN {
    if (b >= 1000000000)      printf "%.2f GB", b / 1000000000;
    else if (b >= 1000000)    printf "%.2f MB", b / 1000000;
    else if (b >= 1000)       printf "%.1f KB", b / 1000;
    else                      printf "%.0f B", b;
  }'
}

format_duration() {
  local s="$1"
  local h=$(( s / 3600 ))
  local m=$(( (s % 3600) / 60 ))
  local sec=$(( s % 60 ))
  if (( h > 0 )); then
    printf "%dh %02dm %02ds" "$h" "$m" "$sec"
  elif (( m > 0 )); then
    printf "%dm %02ds" "$m" "$sec"
  else
    printf "%ds" "$sec"
  fi
}

has_head_commit() {
  git --no-optional-locks rev-parse --verify HEAD >/dev/null 2>&1
}

has_remote_branch() {
  git --no-optional-locks show-ref --verify --quiet "refs/remotes/origin/$TARGET_BRANCH"
}

push_target_branch() {
  local push_spec="$TARGET_BRANCH"
  if ! git --no-optional-locks show-ref --verify --quiet "refs/heads/$TARGET_BRANCH"; then
    push_spec="HEAD:$TARGET_BRANCH"
  fi
  if has_remote_branch; then
    GIT_LFS_PROGRESS="$PROGRESS_FILE" git push origin "$push_spec"
  else
    GIT_LFS_PROGRESS="$PROGRESS_FILE" git push -u origin "$push_spec"
  fi
}

prune_lfs_cache() {
  if ! git lfs prune --force --verify-remote; then
    git lfs prune --recent --verify-remote || true
  fi
}

write_state() {
  local phase="$1"
  local cur_file="${2:-}"
  local cur_size="${3:-0}"
  local cur_idx="${4:-0}"
  local tot_large="${5:-0}"
  local started="${6:-$(date +%s)}"
  local tmp_state="$STATE_FILE.tmp.$$"
  {
    printf "STATE=%s\n" "$phase"
    printf "SYNC_PID=%s\n" "$$"
    printf "TARGET_BRANCH=%s\n" "$TARGET_BRANCH"
    printf "CURRENT_FILE=%s\n" "$cur_file"
    printf "CURRENT_SIZE_BYTES=%s\n" "$cur_size"
    printf "CURRENT_INDEX=%s\n" "$cur_idx"
    printf "TOTAL_LARGE=%s\n" "$tot_large"
    printf "PHASE_START_EPOCH=%s\n" "$started"
    printf "THRESHOLD_BYTES=%s\n" "$THRESHOLD_BYTES"
    printf "UPDATED_EPOCH=%s\n" "$(date +%s)"
  } > "$tmp_state"
  mv -f "$tmp_state" "$STATE_FILE"
}

COMPLETED_NORMALLY=0
CLEANED_UP=0

on_interrupt() {
  echo ""
  echo "⚠️  Sync interrupted by user/signal."
  echo "   Everything already pushed is safely stored on your remote & LFS server."
  echo "   Run ./sync-large-files.sh again anytime to resume cleanly."
  exit 130
}

on_exit() {
  if [[ "$CLEANED_UP" -eq 1 ]]; then
    return
  fi
  CLEANED_UP=1
  rm -rf "$TMP_WORK"
  if [[ "$DRY_RUN" -eq 0 ]]; then
    if [[ -f "$PID_FILE" ]] && [[ "$(cat "$PID_FILE" 2>/dev/null || true)" == "$$" ]]; then
      rm -f "$PID_FILE"
      rm -f "$ACTIVE_PATTERNS_FILE"
    fi
    if [[ "$COMPLETED_NORMALLY" -eq 0 ]]; then
      write_state "interrupted" "" 0 0 0
    fi
  fi
}

trap on_interrupt INT TERM
trap on_exit EXIT

echo "========================================================================"
echo "🎬 Large Media Git LFS Sync — ${REPO_LABEL} (branch: ${TARGET_BRANCH})"
echo "========================================================================"

# Guard against concurrent runs
if [[ -f "$PID_FILE" ]]; then
  EXISTING_PID="$(cat "$PID_FILE" 2>/dev/null || true)"
  if [[ -n "$EXISTING_PID" && "$EXISTING_PID" != "$$" ]] && kill -0 "$EXISTING_PID" 2>/dev/null; then
    echo "❌ Another sync-large-files.sh process is currently running (PID $EXISTING_PID)." >&2
    echo "   Wait for it to finish or stop it before starting a new run." >&2
    COMPLETED_NORMALLY=1
    exit 1
  fi
fi

if [[ "$DRY_RUN" -eq 0 ]]; then
  echo "$$" > "$PID_FILE"
  if [[ "$HAS_FILTER" -eq 1 ]]; then
    cp -f "$FILTER_PATTERNS_FILE" "$ACTIVE_PATTERNS_FILE"
  else
    rm -f "$ACTIVE_PATTERNS_FILE"
  fi
fi

# Verify Git LFS is available
if ! git lfs version >/dev/null 2>&1; then
  echo "❌ Error: git-lfs is not installed. Install with: brew install git-lfs" >&2
  COMPLETED_NORMALLY=1
  exit 1
fi

if [[ "$DRY_RUN" -eq 0 ]]; then
  git lfs install --local >/dev/null 2>&1 || true
  git config --local lfs.activitytimeout 120
  git config --local lfs.transfer.maxretries 5
  git config --local lfs.locksverify false
  git config --local http.version HTTP/1.1
  git config --local lfs.concurrenttransfers "$CONCURRENT_TRANSFERS"
fi

# Prevent accidental secret leaks in tracked .lfsconfig
if [[ -f ".lfsconfig" ]] && grep -Eq 'key=gs_' ".lfsconfig"; then
  echo "❌ SECURITY STOP: .lfsconfig contains a secret GitStudio key (key=gs_...)!" >&2
  echo "   Remove '?key=...' from .lfsconfig and save your key ONLY in local .git/config:" >&2
  echo '   git config --local lfs.url "https://gitstudio.web.app/api/lfs/batch?key=<YOUR_GS_KEY>"' >&2
  COMPLETED_NORMALLY=1
  exit 1
fi

# Smart GitStudio vs Standard Git LFS Auth Detection
LFSCONFIG_URL=""
if [[ -f ".lfsconfig" ]]; then
  LFSCONFIG_URL="$(git config -f .lfsconfig --get lfs.url 2>/dev/null || true)"
fi
CURRENT_LFS_URL="$(git config --local --get lfs.url 2>/dev/null || true)"
EFFECTIVE_LFS_URL="$(git config --get lfs.url 2>/dev/null || true)"

IS_GITSTUDIO_REPO=0
if [[ "$LFSCONFIG_URL" == *"gitstudio.web.app"* || "$CURRENT_LFS_URL" == *"gitstudio.web.app"* || "$EFFECTIVE_LFS_URL" == *"gitstudio.web.app"* ]]; then
  IS_GITSTUDIO_REPO=1
elif [[ -f ".lfsconfig" ]] && grep -Fq "gitstudio.web.app" ".lfsconfig"; then
  IS_GITSTUDIO_REPO=1
fi

if [[ "$IS_GITSTUDIO_REPO" -eq 1 ]]; then
  if [[ -z "$CURRENT_LFS_URL" || "$CURRENT_LFS_URL" != *"key="* ]]; then
    if [[ "$DRY_RUN" -eq 1 ]]; then
      echo "⚠️  Note: Local GitStudio LFS key (lfs.url) is not configured in .git/config yet."
    elif [[ "$ASSUME_YES" -eq 1 ]]; then
      echo "❌ Error: Local GitStudio LFS key is not configured in .git/config." >&2
      echo '   Run: git config --local lfs.url "https://gitstudio.web.app/api/lfs/batch?key=<YOUR_GS_KEY>"' >&2
      COMPLETED_NORMALLY=1
      exit 1
    else
      echo ""
      echo "🔑 Your local GitStudio LFS key is not configured yet."
      read -r -p "Paste your GitStudio Key (gs_... or gs_collab_...): " USER_KEY
      if [[ -z "$USER_KEY" ]]; then
        echo "❌ Cannot sync LFS media to GitStudio without a key." >&2
        COMPLETED_NORMALLY=1
        exit 1
      fi
      CURRENT_LFS_URL="https://gitstudio.web.app/api/lfs/batch?key=$USER_KEY"
      git config --local lfs.url "$CURRENT_LFS_URL"
      echo "✅ Saved key locally in .git/config."
    fi
  fi
  if [[ "$DRY_RUN" -eq 0 ]]; then
    git config --local lfs.locksverify false
  fi
fi

# Recover stale .git/index.lock if no git process is active
if [[ -f "$GIT_DIR/index.lock" ]]; then
  if pgrep -x "git" >/dev/null 2>&1 || pgrep -x "git-lfs" >/dev/null 2>&1; then
    echo "⚠️  Warning: $GIT_DIR/index.lock exists and another git process may be running."
    if [[ "$DRY_RUN" -eq 0 ]]; then
      echo "   Wait a moment and re-run once any other git command finishes." >&2
      COMPLETED_NORMALLY=1
      exit 1
    fi
  elif [[ "$DRY_RUN" -eq 1 ]]; then
    echo "🔧 [Dry Run] Stale .git/index.lock detected — would remove automatically."
  else
    echo "🔧 Removing stale .git/index.lock from an interrupted prior git command..."
    rm -f "$GIT_DIR/index.lock"
  fi
fi

# Check remote 'origin' and fetch target branch if it exists on remote
HAS_ORIGIN=0
if git --no-optional-locks remote get-url origin >/dev/null 2>&1; then
  HAS_ORIGIN=1
fi

if [[ "$DRY_RUN" -eq 0 ]]; then
  if [[ "$HAS_ORIGIN" -eq 0 ]]; then
    echo "❌ Error: No 'origin' remote configured. Add one with: git remote add origin <URL>" >&2
    COMPLETED_NORMALLY=1
    exit 1
  fi
  echo "🔄 Checking remote status on origin/$TARGET_BRANCH..."
  if git ls-remote --exit-code --heads origin "$TARGET_BRANCH" >/dev/null 2>&1; then
    git fetch origin "+refs/heads/$TARGET_BRANCH:refs/remotes/origin/$TARGET_BRANCH" 2>/dev/null || git fetch origin "$TARGET_BRANCH" 2>/dev/null || true
  else
    git fetch origin "$TARGET_BRANCH" 2>/dev/null || true
  fi
fi

BEHIND_COUNT=0
AHEAD_COUNT=0
if has_head_commit && has_remote_branch; then
  BEHIND_COUNT="$(git --no-optional-locks rev-list --count "HEAD..origin/$TARGET_BRANCH" 2>/dev/null || echo 0)"
  AHEAD_COUNT="$(git --no-optional-locks rev-list --count "origin/$TARGET_BRANCH..HEAD" 2>/dev/null || echo 0)"
elif ! has_head_commit && has_remote_branch; then
  BEHIND_COUNT="$(git --no-optional-locks rev-list --count "origin/$TARGET_BRANCH" 2>/dev/null || echo 0)"
  AHEAD_COUNT=0
fi

if (( BEHIND_COUNT > 0 )); then
  if [[ "$DRY_RUN" -eq 1 ]]; then
    echo "⬇️  [Dry Run] Local branch is $BEHIND_COUNT commit(s) behind origin/$TARGET_BRANCH — would pull first."
  elif (( AHEAD_COUNT == 0 )); then
    echo "⬇️  Pulling $BEHIND_COUNT new commit(s) from origin/$TARGET_BRANCH (pointer fast-forward)..."
    if has_head_commit; then
      GIT_LFS_SKIP_SMUDGE=1 git merge --ff-only "origin/$TARGET_BRANCH"
    else
      GIT_LFS_SKIP_SMUDGE=1 git pull --ff-only origin "$TARGET_BRANCH"
    fi
    echo "   (Pulling any new remote LFS files...)"
    git lfs pull
  else
    echo "❌ Local '$TARGET_BRANCH' ($AHEAD_COUNT ahead) and 'origin/$TARGET_BRANCH' ($BEHIND_COUNT behind) have diverged." >&2
    echo "   Please reconcile with 'git pull --rebase origin $TARGET_BRANCH' before syncing large files." >&2
    COMPLETED_NORMALLY=1
    exit 1
  fi
fi

# =============================================================================
# RECOVERY STEP: Resume any unpushed commits, half-staged files, or unpruned LFS
# =============================================================================
AHEAD_COUNT=0
if has_head_commit && has_remote_branch; then
  AHEAD_COUNT="$(git --no-optional-locks rev-list --count "origin/$TARGET_BRANCH..HEAD" 2>/dev/null || echo 0)"
elif [[ "$DRY_RUN" -eq 0 && "$HAS_ORIGIN" -eq 1 ]] && has_head_commit && ! has_remote_branch; then
  AHEAD_COUNT="$(git --no-optional-locks rev-list --count HEAD 2>/dev/null || echo 0)"
fi

if (( AHEAD_COUNT > 0 )); then
  UNPUSHED_DESC="$(git --no-optional-locks log -1 --format='%s' HEAD)"
  UNPUSHED_FILE=""
  if has_remote_branch; then
    UNPUSHED_FILE="$(git --no-optional-locks -c core.quotePath=false diff-tree --no-commit-id --name-only -r "origin/$TARGET_BRANCH" HEAD | tail -n 1 || true)"
  else
    UNPUSHED_FILE="$(git --no-optional-locks -c core.quotePath=false diff-tree --no-commit-id --name-only -r --root HEAD | tail -n 1 || true)"
  fi
  UNPUSHED_BYTES=0
  if [[ -n "$UNPUSHED_FILE" && -f "$UNPUSHED_FILE" ]]; then
    UNPUSHED_BYTES="$(get_file_size "$UNPUSHED_FILE")"
  fi

  if [[ "$DRY_RUN" -eq 1 ]]; then
    echo "🔁 [Dry Run] Recovery needed: $AHEAD_COUNT unpushed local commit(s) detected:"
    git --no-optional-locks log --oneline "origin/$TARGET_BRANCH..HEAD" | sed 's/^/     /'
    echo "   Would finish pushing to origin/$TARGET_BRANCH and force-prune LFS cache first."
  else
    echo ""
    echo "🔁 Resuming unpushed commit(s) ($AHEAD_COUNT commit(s): "$UNPUSHED_DESC")..."
    echo "   💡 Tip: Run ./check-sync-progress.sh in another window for live % & ETAs."
    : > "$PROGRESS_FILE"
    write_state "uploading" "${UNPUSHED_FILE:-$UNPUSHED_DESC}" "$UNPUSHED_BYTES" 0 0 "$(date +%s)"
    push_target_branch
    write_state "pruning" "${UNPUSHED_FILE:-$UNPUSHED_DESC}" "$UNPUSHED_BYTES" 0 0 "$(date +%s)"
    echo "🧹 Verifying remote copy & reclaiming local LFS cache..."
    prune_lfs_cache
    : > "$PROGRESS_FILE"
    echo "✅ Resumed push completed and local LFS cache cleared!"
  fi
fi

# Reset any half-staged uncommitted index entries so files queue cleanly
if ! git --no-optional-locks diff --cached --quiet; then
  if [[ "$DRY_RUN" -eq 1 ]]; then
    echo "🔧 [Dry Run] Staged uncommitted changes detected — would unstage so files queue cleanly."
  else
    echo "🔧 Unstaging partially staged files from an earlier interrupted run..."
    if has_head_commit; then
      git reset --quiet HEAD
    else
      git rm -r --cached --quiet --ignore-unmatch .
    fi
  fi
fi

# Ensure local .git/lfs/objects starts clean if no unpushed commits remain
AHEAD_NOW=0
if has_head_commit && has_remote_branch; then
  AHEAD_NOW="$(git --no-optional-locks rev-list --count "origin/$TARGET_BRANCH..HEAD" 2>/dev/null || echo 0)"
fi
if [[ "$DRY_RUN" -eq 0 && "$AHEAD_NOW" -eq 0 && -d "$LFS_DIR/objects" ]]; then
  if [[ -n "$(find "$LFS_DIR/objects" -type f -maxdepth 4 2>/dev/null | head -n 1)" ]]; then
    echo "🧹 Cleaning leftover local LFS cache objects before starting queue..."
    prune_lfs_cache
  fi
fi

# Clean any leftover temp partials in .git/lfs/tmp
if [[ "$DRY_RUN" -eq 0 && -d "$LFS_DIR/tmp" ]]; then
  rm -rf "$LFS_DIR/tmp/"* 2>/dev/null || true
fi

# =============================================================================
# SCAN & PARTITION WORKING TREE
# =============================================================================
SMALL_LIST="$TMP_WORK/small_files.zlist"
SMALL_TSV="$TMP_WORK/small_files.tsv"
SMALL_BATCH_DIR="$TMP_WORK/small_batches"
LARGE_RAW="$TMP_WORK/large_raw.tsv"
LARGE_SORTED="$TMP_WORK/large_sorted.tsv"
ALL_CANDIDATES="$TMP_WORK/candidates.zlist"
RAW_CANDIDATES="$TMP_WORK/raw_candidates.zlist"

: > "$SMALL_LIST"
: > "$SMALL_TSV"
mkdir -p "$SMALL_BATCH_DIR"
: > "$LARGE_RAW"
: > "$LARGE_SORTED"

{
  git --no-optional-locks ls-files -z --others --exclude-standard
  if has_head_commit; then
    git --no-optional-locks diff -z --name-only HEAD
  else
    git --no-optional-locks diff --cached -z --name-only
  fi
} | sort -zu > "$RAW_CANDIDATES"

if [[ "$HAS_FILTER" -eq 1 ]]; then
  tr '\0' '\n' < "$RAW_CANDIDATES" | awk '
    NR == FNR {
      gsub(/\r$/, "", $0)
      sub(/^[[:space:]]+/, "", $0)
      sub(/[[:space:]]+$/, "", $0)
      if ($0 == "" || substr($0, 1, 1) == "#") next
      sub(/^\.\//, "", $0)
      sub(/\/+$/, "", $0)
      if ($0 == "") next
      exact[$0] = 1
      np++
      pref[np] = $0 "/"
      plen[np] = length($0) + 1
      next
    }
    $0 != "" {
      if ($0 in exact) { print $0; next }
      for (i = 1; i <= np; i++) {
        if (substr($0, 1, plen[i]) == pref[i]) { print $0; break }
      }
    }
  ' "$FILTER_PATTERNS_FILE" - | tr '\n' '\0' > "$ALL_CANDIDATES"
else
  cp -f "$RAW_CANDIDATES" "$ALL_CANDIDATES"
fi

SMALL_COUNT=0
SMALL_TOTAL_BYTES=0
LARGE_COUNT=0
LARGE_TOTAL_BYTES=0

while IFS= read -r -d '' filepath; do
  [[ -z "$filepath" ]] && continue
  base_name="$(basename "$filepath")"
  if [[ "$base_name" == ".DS_Store" || "$filepath" == *.fcplock || "$filepath" == *.fcplock/* ]]; then
    continue
  fi
  if [[ ! -e "$filepath" ]]; then
    # Deleted tracked file -> include in small batch
    printf "%s\0" "$filepath" >> "$SMALL_LIST"
    printf "0\t%s\n" "$filepath" >> "$SMALL_TSV"
    SMALL_COUNT=$(( SMALL_COUNT + 1 ))
    continue
  fi
  if [[ -f "$filepath" || -L "$filepath" ]]; then
    fsize="$(get_file_size "$filepath")"
    if (( fsize < THRESHOLD_BYTES )); then
      printf "%s\0" "$filepath" >> "$SMALL_LIST"
      printf "%s\t%s\n" "$fsize" "$filepath" >> "$SMALL_TSV"
      SMALL_COUNT=$(( SMALL_COUNT + 1 ))
      SMALL_TOTAL_BYTES=$(( SMALL_TOTAL_BYTES + fsize ))
    else
      printf "%s\t%s\n" "$fsize" "$filepath" >> "$LARGE_RAW"
      LARGE_COUNT=$(( LARGE_COUNT + 1 ))
      LARGE_TOTAL_BYTES=$(( LARGE_TOTAL_BYTES + fsize ))
    fi
  fi
done < "$ALL_CANDIDATES"

# Partition small files into <= MAX_BATCH_BYTES / <= MAX_BATCH_FILES sub-batches (smallest first)
SMALL_BATCH_COUNT=0
if (( SMALL_COUNT > 0 )); then
  LC_ALL=C sort -t $'\t' -k1,1n -k2,2 "$SMALL_TSV" > "$SMALL_TSV.sorted"
  mv -f "$SMALL_TSV.sorted" "$SMALL_TSV"
  CUR_BATCH_NUM=1
  CUR_BATCH_BYTES=0
  CUR_BATCH_COUNT=0
  CUR_BATCH_FILE="$SMALL_BATCH_DIR/batch_$(printf '%04d' "$CUR_BATCH_NUM").zlist"
  CUR_BATCH_META="$SMALL_BATCH_DIR/batches.tsv"
  : > "$CUR_BATCH_FILE"
  : > "$CUR_BATCH_META"
  while IFS=$'\t' read -r s_sz s_path; do
    if (( CUR_BATCH_COUNT > 0 )) && { (( MAX_BATCH_BYTES > 0 && CUR_BATCH_BYTES + s_sz > MAX_BATCH_BYTES )) || (( MAX_BATCH_FILES > 0 && CUR_BATCH_COUNT >= MAX_BATCH_FILES )); }; then
      printf "%d\t%d\t%d\t%s\n" "$CUR_BATCH_NUM" "$CUR_BATCH_COUNT" "$CUR_BATCH_BYTES" "$CUR_BATCH_FILE" >> "$CUR_BATCH_META"
      CUR_BATCH_NUM=$(( CUR_BATCH_NUM + 1 ))
      CUR_BATCH_BYTES=0
      CUR_BATCH_COUNT=0
      CUR_BATCH_FILE="$SMALL_BATCH_DIR/batch_$(printf '%04d' "$CUR_BATCH_NUM").zlist"
      : > "$CUR_BATCH_FILE"
    fi
    printf "%s\0" "$s_path" >> "$CUR_BATCH_FILE"
    CUR_BATCH_COUNT=$(( CUR_BATCH_COUNT + 1 ))
    CUR_BATCH_BYTES=$(( CUR_BATCH_BYTES + s_sz ))
  done < "$SMALL_TSV"
  if (( CUR_BATCH_COUNT > 0 )); then
    printf "%d\t%d\t%d\t%s\n" "$CUR_BATCH_NUM" "$CUR_BATCH_COUNT" "$CUR_BATCH_BYTES" "$CUR_BATCH_FILE" >> "$CUR_BATCH_META"
  fi
  SMALL_BATCH_COUNT="$CUR_BATCH_NUM"
fi

if (( LARGE_COUNT > 0 )); then
  LC_ALL=C sort -t $'\t' -k1,1n -k2,2 "$LARGE_RAW" > "$LARGE_SORTED"
fi

FREE_BYTES_NOW="$(get_free_bytes)"
BATCH_FILES_CAP_LABEL="unlimited files"
if (( MAX_BATCH_FILES > 0 )); then
  BATCH_FILES_CAP_LABEL="${MAX_BATCH_FILES} files"
fi
PARALLEL_LABEL=""
if [[ "$PARALLEL_MODE" -eq 1 ]]; then
  PARALLEL_LABEL=", --parallel mode"
fi

echo ""
echo "💾 Drive Free Space:    $(human_size "$FREE_BYTES_NOW")"
echo "📏 Large-File Cutoff:   ${THRESHOLD_MB} MB ($(human_size "$THRESHOLD_BYTES"))"
echo "🧱 Max Batch Caps:      ${MAX_BATCH_MB} MB / ${BATCH_FILES_CAP_LABEL}"
echo "⚡ Parallel Streams:    ${CONCURRENT_TRANSFERS} (HTTP/1.1${PARALLEL_LABEL})"
echo "🛡️  Safety Free Buffer:  ${BUFFER_GB} GB ($(human_size "$SAFETY_BUFFER_BYTES"))"
if [[ "$HAS_FILTER" -eq 1 ]]; then
  echo "🎯 Path Filter:         ACTIVE ($(wc -l < "$FILTER_PATTERNS_FILE" | tr -d '[:space:]') raw pattern line(s))"
fi
echo "📦 Phase 1 (Batch):     ${SMALL_COUNT} small/deleted file(s) ($(human_size "$SMALL_TOTAL_BYTES") in ${SMALL_BATCH_COUNT} batch(es))"
echo "🎞️  Phase 2 (1-by-1):    ${LARGE_COUNT} large file(s) ($(human_size "$LARGE_TOTAL_BYTES") total)"

refresh_gitstudio_tree() {
  local final_lfs_url
  final_lfs_url="$(git config --local --get lfs.url 2>/dev/null || true)"
  if [[ "$final_lfs_url" == *"gitstudio.web.app"* && "$final_lfs_url" == *"key="* ]] && command -v curl >/dev/null 2>&1; then
    local gs_key="${final_lfs_url#*key=}"
    gs_key="${gs_key%%[&/]*}"
    if [[ -n "$gs_key" ]]; then
      curl -fsS "https://gitstudio.web.app/api/repo/sync?key=${gs_key}&force=true" >/dev/null 2>&1 || true
    fi
  fi
}

if (( SMALL_COUNT == 0 && LARGE_COUNT == 0 )); then
  echo ""
  echo "✅ Everything is already synced with origin/${TARGET_BRANCH}! Nothing to upload."
  if [[ "$DRY_RUN" -eq 0 ]]; then
    refresh_gitstudio_tree
    write_state "completed" "" 0 0 0 "$(date +%s)"
  fi
  COMPLETED_NORMALLY=1
  exit 0
fi

if (( SMALL_COUNT > 0 )); then
  echo ""
  echo "--- Phase 1: Small Files Batch (${SMALL_BATCH_COUNT} batch(es), <= ${MAX_BATCH_MB} MB / ${BATCH_FILES_CAP_LABEL}) ---"
  SHOW_LIMIT=12
  SHOWN=0
  while IFS= read -r -d '' sfile; do
    SHOWN=$(( SHOWN + 1 ))
    if (( SHOWN <= SHOW_LIMIT )); then
      if [[ -e "$sfile" ]]; then
        printf "   • %s (%s)\n" "$sfile" "$(human_size "$(get_file_size "$sfile")")"
      else
        printf "   • %s (deleted)\n" "$sfile"
      fi
    fi
  done < "$SMALL_LIST"
  if (( SMALL_COUNT > SHOW_LIMIT )); then
    echo "   ... and $(( SMALL_COUNT - SHOW_LIMIT )) more small file(s)"
  fi
  if (( SMALL_BATCH_COUNT > 1 )); then
    while IFS=$'\t' read -r pb_num pb_count pb_bytes pb_file; do
      printf "   [Batch %d/%d] %d file(s), %s\n" "$pb_num" "$SMALL_BATCH_COUNT" "$pb_count" "$(human_size "$pb_bytes")"
    done < "$SMALL_BATCH_DIR/batches.tsv"
  fi
fi

MAX_SINGLE_LARGE=0
if (( LARGE_COUNT > 0 )); then
  echo ""
  echo "--- Phase 2: Large Files Queue (smallest -> largest, 1-by-1 + LFS prune) ---"
  IDX=0
  while IFS=$'\t' read -r lsize lfile; do
    IDX=$(( IDX + 1 ))
    if (( lsize > MAX_SINGLE_LARGE )); then
      MAX_SINGLE_LARGE="$lsize"
    fi
    printf "   [%d/%d] %10s  %s\n" "$IDX" "$LARGE_COUNT" "$(human_size "$lsize")" "$lfile"
  done < "$LARGE_SORTED"

  REQUIRED_PEAK=$(( MAX_SINGLE_LARGE + SAFETY_BUFFER_BYTES ))
  echo ""
  if (( FREE_BYTES_NOW >= REQUIRED_PEAK )); then
    echo "✅ Cache Space Check:   Peak single-file cache need is $(human_size "$MAX_SINGLE_LARGE") (+ ${BUFFER_GB} GB buffer) — fits within $(human_size "$FREE_BYTES_NOW") free."
  else
    echo "⚠️  Cache Space Warning: Largest file needs $(human_size "$MAX_SINGLE_LARGE") (+ ${BUFFER_GB} GB buffer), free space is $(human_size "$FREE_BYTES_NOW")."
  fi
fi

echo ""
echo "📊 Companion Progress Monitor (run anytime in a second Terminal window):"
echo "   ./check-sync-progress.sh"

if [[ "$DRY_RUN" -eq 1 ]]; then
  echo ""
  echo "✅ Dry run complete. No files were staged, committed, or pushed."
  COMPLETED_NORMALLY=1
  exit 0
fi

if [[ "$ASSUME_YES" -eq 0 ]]; then
  echo ""
  read -r -p "Start syncing now? [Y/n]: " CONFIRM
  case "${CONFIRM:-Y}" in
    [Yy]*|"") ;;
    *)
      echo "Cancelled before starting."
      COMPLETED_NORMALLY=1
      exit 0
      ;;
  esac
fi

ensure_lfs_tracked() {
  local target="$1"
  local attr_out
  attr_out="$(git check-attr filter -- "$target" 2>/dev/null || true)"
  if [[ "$attr_out" == *": filter: lfs" ]]; then
    return 0
  fi

  local base ext
  base="$(basename "$target")"
  if [[ "$base" == *.* && "$base" != .* ]]; then
    ext="${base##*.}"
    echo "   📌 Extension '.$ext' was not in .gitattributes — registering '*.$ext' with Git LFS..."
    git lfs track "*.$ext" >/dev/null
  else
    echo "   📌 File '$target' has no standard extension — registering exact path with Git LFS..."
    git lfs track "$target" >/dev/null
  fi
  git add .gitattributes

  attr_out="$(git check-attr filter -- "$target" 2>/dev/null || true)"
  if [[ "$attr_out" != *": filter: lfs" ]]; then
    echo "❌ Error: '$target' is still not matched by Git LFS filter ($attr_out)." >&2
    echo "   Refusing to commit large file into standard Git objects." >&2
    exit 1
  fi
}

# =============================================================================
# EXECUTE PHASE 1: SMALL FILES IN BOUNDED BATCHES (<= MAX_BATCH_MB)
# =============================================================================
if (( SMALL_COUNT > 0 )); then
  echo ""
  echo "========================================================================"
  echo "📦 Phase 1: Syncing ${SMALL_COUNT} small file(s) ($(human_size "$SMALL_TOTAL_BYTES")) across ${SMALL_BATCH_COUNT} batch(es)"
  echo "========================================================================"
  PHASE1_START="$(date +%s)"

  while IFS=$'\t' read -r -u 3 b_num b_count b_bytes b_file; do
    FREE_NOW="$(get_free_bytes)"
    NEEDED_NOW=$(( b_bytes + SAFETY_BUFFER_BYTES ))
    echo ""
    echo "--- [Batch ${b_num}/${SMALL_BATCH_COUNT}] ${b_count} file(s) ($(human_size "$b_bytes"), Drive free: $(human_size "$FREE_NOW")) ---"
    if (( FREE_NOW < NEEDED_NOW )); then
      echo "❌ Insufficient free disk space to safely cache batch ${b_num} ($(human_size "$b_bytes") + ${BUFFER_GB} GB buffer; free: $(human_size "$FREE_NOW"))." >&2
      exit 1
    fi
    : > "$PROGRESS_FILE"
    write_state "staging" "Small files batch ${b_num}/${SMALL_BATCH_COUNT} (${b_count} files)" "$b_bytes" 0 "$LARGE_COUNT" "$(date +%s)"

    # Ensure any >= 50 MB file inside Phase 1 (e.g. if --threshold-mb > 50) is LFS-tracked
    while IFS= read -r -d '' -u 4 s_check; do
      if [[ -f "$s_check" ]]; then
        s_sz="$(get_file_size "$s_check")"
        if (( s_sz >= 50000000 )); then
          ensure_lfs_tracked "$s_check"
        fi
      fi
    done 4< "$b_file"

    GIT_LFS_PROGRESS="$PROGRESS_FILE" xargs -0 git add -- < "$b_file"

    if ! git diff --cached --quiet; then
      if (( SMALL_BATCH_COUNT == 1 )); then
        BATCH_COMMIT_MSG="Sync ${b_count} small project/edit file(s) ($(human_size "$b_bytes"))"
      else
        BATCH_COMMIT_MSG="Sync small files batch ${b_num}/${SMALL_BATCH_COUNT} (${b_count} file(s), $(human_size "$b_bytes"))"
      fi
      git commit -m "$BATCH_COMMIT_MSG"
      : > "$PROGRESS_FILE"
      write_state "uploading" "Small files batch ${b_num}/${SMALL_BATCH_COUNT} (${b_count} files)" "$b_bytes" 0 "$LARGE_COUNT" "$(date +%s)"
      push_target_branch
      write_state "pruning" "Small files batch ${b_num}/${SMALL_BATCH_COUNT} (${b_count} files)" "$b_bytes" 0 "$LARGE_COUNT" "$(date +%s)"
      prune_lfs_cache
      : > "$PROGRESS_FILE"
      echo "   ✅ Batch ${b_num}/${SMALL_BATCH_COUNT} pushed & pruned."
    else
      echo "   ℹ️  No effective changes to commit in batch ${b_num}/${SMALL_BATCH_COUNT}."
    fi
  done 3< "$SMALL_BATCH_DIR/batches.tsv"

  PHASE1_ELAPSED=$(( $(date +%s) - PHASE1_START ))
  echo "✅ Phase 1 complete in $(format_duration "$PHASE1_ELAPSED")."
fi

# =============================================================================
# EXECUTE PHASE 2: LARGE FILES ONE-BY-ONE (SMALLEST FIRST)
# =============================================================================
if (( LARGE_COUNT > 0 )); then
  IDX=0
  while IFS=$'\t' read -r -u 3 lsize lfile; do
    IDX=$(( IDX + 1 ))
    FILE_START="$(date +%s)"
    FREE_NOW="$(get_free_bytes)"
    NEEDED_NOW=$(( lsize + SAFETY_BUFFER_BYTES ))

    echo ""
    echo "========================================================================"
    echo "🎬 [File ${IDX}/${LARGE_COUNT}] $lfile"
    echo "   Size: $(human_size "$lsize")  |  Drive Free: $(human_size "$FREE_NOW")  |  Started: $(date '+%H:%M:%S')"
    echo "========================================================================"

    if (( FREE_NOW < NEEDED_NOW )); then
      echo "❌ Insufficient free disk space on drive to safely cache '$lfile' in .git/lfs/objects." >&2
      echo "   Required (file + ${BUFFER_GB} GB buffer): $(human_size "$NEEDED_NOW")" >&2
      echo "   Available right now:               $(human_size "$FREE_NOW")" >&2
      exit 1
    fi

    # 1. Ensure Git LFS tracks any large file (>= threshold, or >= 50 MB when threshold < 50)
    if (( lsize >= LFS_AUTO_TRACK_MIN_BYTES )); then
      ensure_lfs_tracked "$lfile"
    fi

    # 2. Stage (copies/hashes into .git/lfs/objects when LFS-tracked)
    echo "   [1/4] Staging into Git / Git LFS cache (hashing $(human_size "$lsize"))..."
    : > "$PROGRESS_FILE"
    write_state "staging" "$lfile" "$lsize" "$IDX" "$LARGE_COUNT" "$(date +%s)"
    GIT_LFS_PROGRESS="$PROGRESS_FILE" git add -- "$lfile"

    # 3. Commit & Push
    echo "   [2/4] Committing..."
    write_state "committing" "$lfile" "$lsize" "$IDX" "$LARGE_COUNT" "$(date +%s)"
    if ! git diff --cached --quiet; then
      git commit -m "Add $(basename "$lfile") ($(human_size "$lsize"))"

      # 4. Push (live Git LFS progress line shown here + streamed to PROGRESS_FILE)
      echo "   [3/4] Uploading to remote & LFS storage (live progress below)..."
      : > "$PROGRESS_FILE"
      write_state "uploading" "$lfile" "$lsize" "$IDX" "$LARGE_COUNT" "$(date +%s)"
      push_target_branch

      # 5. Verify remote copy & force-prune local .git/lfs/objects duplicate
      echo "   [4/4] Verifying remote copy & pruning local LFS cache..."
      write_state "pruning" "$lfile" "$lsize" "$IDX" "$LARGE_COUNT" "$(date +%s)"
      prune_lfs_cache
      : > "$PROGRESS_FILE"
    else
      echo "   ℹ️  Already up to date in HEAD — skipping commit & upload."
    fi

    FILE_ELAPSED=$(( $(date +%s) - FILE_START ))
    FREE_AFTER="$(get_free_bytes)"
    echo "   ✅ Finished [$IDX/$LARGE_COUNT] $(basename "$lfile") in $(format_duration "$FILE_ELAPSED") (Drive free: $(human_size "$FREE_AFTER"))"
  done 3< "$LARGE_SORTED"
fi

refresh_gitstudio_tree
write_state "completed" "" 0 "$LARGE_COUNT" "$LARGE_COUNT" "$(date +%s)"
COMPLETED_NORMALLY=1

echo ""
echo "========================================================================"
echo "🎉 All files are synced to origin/${TARGET_BRANCH} & LFS storage, and local"
echo "   LFS cache has been verified and pruned! Free space: $(human_size "$(get_free_bytes)")"
echo "========================================================================"
