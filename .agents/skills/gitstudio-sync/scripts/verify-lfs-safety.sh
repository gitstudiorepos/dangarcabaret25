#!/usr/bin/env bash
# =============================================================================
# GitStudio Pre-Commit LFS & Secret Safety Validator
# Checks git-lfs availability, ensures .lfsconfig contains no leaked gs_ keys,
# and verifies no file > 50 MB is staged as a non-LFS raw Git blob.
# =============================================================================
set -euo pipefail

MAX_RAW_BYTES=52428800 # 50 MB

if ! command -v git >/dev/null 2>&1; then
  echo "❌ Error: git is not installed." >&2
  exit 1
fi

REPO_ROOT=$(git rev-parse --show-toplevel 2>/dev/null) || {
  echo "❌ Error: Not inside a Git working tree." >&2
  exit 1
}
cd "$REPO_ROOT"

if ! git lfs version >/dev/null 2>&1; then
  echo "❌ Error: git-lfs is not installed. Install via 'brew install git-lfs' or https://git-lfs.com" >&2
  exit 1
fi

get_file_bytes() {
  local target="$1"
  case "$(uname -s)" in
    Darwin*|FreeBSD*|NetBSD*|OpenBSD*)
      stat -f%z "$target"
      ;;
    *)
      stat -c%s "$target" 2>/dev/null || wc -c < "$target" | tr -d '[:space:]'
      ;;
  esac
}

# 1. Secret Leak Check on .lfsconfig (working tree + staged index)
if [[ -f ".lfsconfig" ]] && grep -Eq 'key=gs_' ".lfsconfig"; then
  echo "❌ SECURITY STOP: .lfsconfig contains a secret GitStudio key (key=gs_...)!" >&2
  echo "   Remove '?key=...' from .lfsconfig immediately and store your key ONLY in local .git/config:" >&2
  echo '     git config --local lfs.url "https://gitstudio.web.app/api/lfs/batch?key=<YOUR_GS_KEY>"' >&2
  exit 1
fi

STAGED_LFSCONFIG=$(git show :.lfsconfig 2>/dev/null || true)
if [[ -n "$STAGED_LFSCONFIG" ]] && printf '%s\n' "$STAGED_LFSCONFIG" | grep -Eq 'key=gs_'; then
  echo "❌ SECURITY STOP: Staged .lfsconfig contains a secret GitStudio key (key=gs_...)!" >&2
  echo "   Unstage .lfsconfig, strip '?key=...', and save the key in local .git/config instead." >&2
  exit 1
fi

# 2. Check staged files for > 50 MB raw non-LFS Git blobs
HAS_ERROR=0
while IFS= read -r -d '' f; do
  [[ -f "$f" ]] || continue
  FILE_BYTES=$(get_file_bytes "$f")
  if (( FILE_BYTES > MAX_RAW_BYTES )); then
    ATTR_OUT=$(git check-attr filter -- "$f" 2>/dev/null || true)
    INDEX_BYTES=$(git cat-file -s ":$f" 2>/dev/null || echo 0)
    if [[ "$ATTR_OUT" != *": filter: lfs" ]] || (( INDEX_BYTES > MAX_RAW_BYTES )); then
      FILE_MB=$(( FILE_BYTES / 1048576 ))
      FILE_BASE="${f##*/}"
      EXT="${FILE_BASE##*.}"
      echo "❌ LARGE RAW BLOB DETECTED: '$f' (${FILE_MB} MB) is staged WITHOUT Git LFS!" >&2
      if [[ "$EXT" != "$FILE_BASE" ]]; then
        echo "   Fix by tracking *.${EXT} in Git LFS and re-staging:" >&2
        echo "     git rm --cached -- \"$f\"" >&2
        echo "     git lfs track \"*.${EXT}\"" >&2
        echo "     git add .gitattributes \"$f\"" >&2
      else
        echo "   Fix by tracking this path in Git LFS and re-staging:" >&2
        echo "     git rm --cached -- \"$f\"" >&2
        echo "     git lfs track \"$f\"" >&2
        echo "     git add .gitattributes \"$f\"" >&2
      fi
      HAS_ERROR=1
    fi
  fi
done < <(git diff --cached --name-only -z)

if (( HAS_ERROR != 0 )); then
  exit 1
fi

echo "✅ GitStudio LFS safety check passed (git-lfs ready, .lfsconfig clean, staged blobs safe)."
