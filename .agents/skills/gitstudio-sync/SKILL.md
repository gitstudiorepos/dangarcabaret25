---
name: gitstudio-sync
description: >-
  Use this skill whenever the user asks to set up, clone, check Git LFS, organize raw audio or video media, upload large files without filling local disk space, pull selective folders, sync, or troubleshoot this GitStudio production repository.
---

# GitStudio Production Sync Runbook — DangarCabaret25

Repository: `https://github.com/gitstudiorepos/dangarcabaret25` (`blank` | Audio: **Logic Pro** | Video: **Final Cut Pro**)

## 1. Local Setup & Auth Check

1. Verify Git and Git LFS are installed and initialized locally:
   ```bash
   git --version
   git lfs version
   git lfs install --local
   git config --local lfs.locksverify false
   ```
2. Verify a GitStudio key is stored in local `.git/config` **without** printing the raw secret key to terminal logs:
   ```bash
   if git config --local lfs.url | grep -q "key=gs_"; then
     echo "✅ GitStudio LFS key is configured in .git/config"
   else
     echo "❌ Missing GitStudio LFS key in .git/config"
   fi
   ```
   If missing, ask the user for their `gs_...` or `gs_collab_...` key and run:
   ```bash
   git config --local lfs.url "https://gitstudio.web.app/api/lfs/batch?key=<YOUR_GS_KEY>"
   ```
   Never write the key into `.lfsconfig` or any tracked file.
3. Verify GitHub push access before uploading commits:
   ```bash
   gh auth status || git ls-remote origin HEAD
   ```
4. Run the pre-commit safety validator [verify-lfs-safety.sh](./scripts/verify-lfs-safety.sh):
   ```bash
   bash .agents/skills/gitstudio-sync/scripts/verify-lfs-safety.sh
   ```

## 2. Organizing Raw Studio / Shoot Media

1. Confirm Logic Pro and Final Cut Pro are saved and closed before moving or staging sessions (check `find . -name "*.fcplock"` returns nothing).
2. Place media into the standardized folders so relative NLE/DAW paths remain valid for all collaborators:
- Organize audio stems, camera originals, proxies, and DAW/NLE project files into clear top-level folders.
- Preserve camera card folder structures and sidecar metadata files alongside clips.
3. When importing into Final Cut Pro or DaVinci Resolve, keep **"Leave files in place"** enabled so libraries link relatively to sibling folders rather than duplicating media inside `.fcpbundle`.

## 3. Safe Large-File Sync & Live ETA Monitor (Two-Window System)

Whenever unstaged files `>= 100 MB` exist, total unstaged media exceeds `5 GB`, or free disk space is below `2.5x` the queued payload, never run `git add .`. Use `./sync-large-files.sh` and `./check-sync-progress.sh` (documented in [LARGE_FILES_GUIDE.md](../../../LARGE_FILES_GUIDE.md)):

1. **Preview recovery status, bounded Phase 1 batches & smallest-first Phase 2 queue:**
   ```bash
   ./sync-large-files.sh --dry-run
   ```
2. **Execute unattended two-phase sync & verified LFS cache prune:**
   ```bash
   # Safe conservative defaults (-t 100 --max-batch-mb 500 --concurrent 6):
   ./sync-large-files.sh --yes

   # High-throughput bounded parallel batches (when disk space comfortably allows):
   ./sync-large-files.sh --parallel --yes

   # Path-filtered wave sync (repeatable --include or --paths-file):
   ./sync-large-files.sh --include "01_AUDIO_PRODUCTION" --yes
   ./sync-large-files.sh --paths-file wave1.txt --parallel --yes
   ```
   - **Automatic speed & sleep protections:** Exports `GODEBUG=http2client=0` and configures `http.version HTTP/1.1` (avoiding Go `git-lfs`'s ~4.3 MB/s HTTP/2 bottleneck on GCS), sets `lfs.activitytimeout 120`, `lfs.transfer.maxretries 5`, `lfs.locksverify false`, and `lfs.concurrenttransfers`, and keeps macOS + external USB SSDs awake via `caffeinate -dimsu`.
   - **Key flags:** `--threshold-mb <MB>` (default `100`; `-t 0` syncs every file 1-by-1), `--max-batch-mb <MB>` (default `500`; `0` = single batch), `--max-batch-files <N>` (default `0` = unlimited), `--concurrent <N>` (default `6`), `--parallel` (preset: `-t 30000 --max-batch-mb 120000 --max-batch-files 24 --concurrent 6`), `--buffer-gb <GB>` (default `5`), `--branch <name>`, `--include <path>`, `--paths-file <file>`.
   - Safe to cancel (`Ctrl+C`) anytime: re-running `./sync-large-files.sh` automatically resumes any unpushed commit without re-hashing, resets half-staged index entries, and continues cleanly.
3. **Check live byte-level progress bar, individual ETAs & cumulative ETAs anytime:**
   ```bash
   ./check-sync-progress.sh --speed 25 --once
   ./check-sync-progress.sh --paths-file wave1.txt --speed 25 --once
   ```
   *(Or run `./check-sync-progress.sh` interactively in a second Terminal window — it automatically reads `.git/lfs/sync_active_patterns.txt` to match any active `--include` / `--paths-file` run!)*

## 4. Selective Collaborator Pulls

Collaborators with smaller SSDs can clone only lightweight pointers first and hydrate specific folders on demand:

```bash
GIT_LFS_SKIP_SMUDGE=1 git clone https://github.com/gitstudiorepos/dangarcabaret25.git
cd dangarcabaret25
git lfs install --local
git config --local lfs.url "https://gitstudio.web.app/api/lfs/batch?key=<YOUR_GS_KEY>"
git config --local lfs.locksverify false

# Pull a single top-level folder on demand:
git lfs pull --include="01_AUDIO_PRODUCTION/**"

# Reclaim duplicate cache space in .git/lfs/objects/ anytime after pulling:
git lfs prune --force --verify-remote
```

## 5. Refreshing the GitStudio Web Browser Tree

After pushing commits manually (note: `./sync-large-files.sh` runs this automatically), notify GitStudio so `https://gitstudio.web.app/browse` reflects new files immediately without echoing the secret key:

```bash
RAW_LFS_URL=$(git config --local lfs.url || true)
if [[ "$RAW_LFS_URL" == *"key="* ]]; then
  GS_KEY="${RAW_LFS_URL#*key=}"
  GS_KEY="${GS_KEY%%[&/]*}"
  curl -fsS "https://gitstudio.web.app/api/repo/sync?key=${GS_KEY}&force=true" >/dev/null
  echo "✅ GitStudio web browser tree refreshed."
fi
```
