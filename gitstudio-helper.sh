#!/usr/bin/env bash
# =============================================================================
# GitStudio Local Workspace Helper — DangarCabaret25
# Repository: https://github.com/gitstudiorepos/dangarcabaret25
# =============================================================================
set -e

echo "========================================================"
echo "🎬 GitStudio Workspace Helper: DangarCabaret25"
echo "========================================================"

# Ensure Git LFS is initialized
git lfs install >/dev/null 2>&1 || {
  echo "❌ Error: git-lfs is not installed. Install via: brew install git-lfs"
  exit 1
}

CURRENT_LFS_URL=$(git config --local lfs.url || true)
if [[ -z "$CURRENT_LFS_URL" || "$CURRENT_LFS_URL" != *"key="* ]]; then
  echo ""
  echo "🔑 Your local Git LFS key is not configured yet."
  read -r -p "Paste your GitStudio Key (gs_... or gs_collab_...): " USER_KEY
  if [[ -n "$USER_KEY" ]]; then
    git config --local lfs.url "https://gitstudio.web.app/api/lfs/batch?key=$USER_KEY"
    git config --local lfs.locksverify false
    echo "✅ Saved key locally in .git/config (never committed to GitHub)."
  fi
fi

ACTIVE_BRANCH=$(git symbolic-ref --short HEAD 2>/dev/null || echo main)

echo ""
echo "Choose an action:"
echo "  1) 📊 Check Status (see modified or new audio/video files)"
echo "  2) ⬇️  Pull Latest Changes & Media (git pull + git lfs pull)"
echo "  3) ⬆️  Add, Commit & Push Small Updates to GitStudio Vault"
echo "  4) 🐘 Safe Resumable Large-File Sync (./sync-large-files.sh)"
echo "  5) 📊 Check Live Upload Progress & ETAs (./check-sync-progress.sh)"
echo "  6) 📂 Open Project Folder in Finder"
echo "  7) Exit"
echo ""
read -r -p "Select [1-7]: " CHOICE

case "$CHOICE" in
  1)
    git status
    echo ""
    git lfs status
    ;;
  2)
    git pull origin "$ACTIVE_BRANCH"
    git lfs pull
    echo "✅ Workspace is up to date!"
    ;;
  3)
    git status --short
    echo ""
    read -r -p "Enter a short note describing this update (e.g. 'Update setlist notes'): " MSG
    MSG=${MSG:-"Update production workspace"}
    git add .
    git commit -m "$MSG"
    git push origin "$ACTIVE_BRANCH"
    echo "✅ Pushed to GitHub & GitStudio LFS Vault!"
    ;;
  4)
    bash ./sync-large-files.sh
    ;;
  5)
    bash ./check-sync-progress.sh
    ;;
  6)
    open . 2>/dev/null || xdg-open . 2>/dev/null || true
    ;;
  *)
    exit 0
    ;;
esac
