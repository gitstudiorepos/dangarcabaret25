# 🎬 Large Media Sync & Live ETA Guide (Humans & AI Agents)

**Project:** DangarCabaret25 (`https://github.com/gitstudiorepos/dangarcabaret25`)

This repository stores multi-gigabyte audio stems, DAW sessions, and multi-camera video in **Git LFS** backed by the **GitStudio Media Vault** (`https://gitstudio.web.app/api/lfs/batch`). The companion scripts below also work drop-in on **any** Git LFS repository!

> **⚠️ IMPORTANT RULE — DO NOT RUN `git add .` ON LARGE CAMERA OR AUDIO OFFLOADS**
>
> When you run `git add` on a Git LFS file, Git LFS copies the **entire file** into `.git/lfs/objects/` before committing or uploading. If you have 480 GB of new `.mov`, `.insv`, or `.wav` media on an SSD with 440 GB of free space, `git add .` will duplicate all 480 GB into `.git/lfs/objects/` at once and **exhaust your drive completely**.

Instead, always sync new media using the **Two-Window Workflow** below, which batches small files first and then stages, commits, pushes, and **force-prunes** large files **one at a time, smallest first**.

---

## 🚀 Quick Start (Two-Window Workflow)

### Window 1 — Run the Safe, Resumable Sync Script (`./sync-large-files.sh`)
Open **Terminal** in the repository root and run:

```bash
# 1. Preview recovery state, small-file batch & sorted large-file queue (read-only)
./sync-large-files.sh --dry-run

# 2. Start syncing (interactive confirmation)
./sync-large-files.sh

# Or run non-interactively (for AI agents or unattended overnight uploads):
./sync-large-files.sh --yes
```

**Optional `./sync-large-files.sh` flags:**
- `-t, --threshold-mb <MB>`: Large-file cutoff in MB (`1 MB = 1,000,000 B`, default: `100`). Files `< threshold` batch in Phase 1; files `>= threshold` sync 1-by-1 smallest-first in Phase 2. Pass `-t 0` to sync **every** file strictly 1-by-1.
- `--max-batch-mb <MB>`: Max cumulative MB per Phase 1 batch commit/push (default: `500`; `0` = single batch). Each batch verifies free space and runs `git lfs prune --force --verify-remote` immediately after pushing.
- `--max-batch-files <N>`: Max files per Phase 1 batch (default: `0` = unlimited).
- `--concurrent <N>`: Concurrent Git LFS transfer streams via `lfs.concurrenttransfers` (default: `6`).
- `--parallel`: High-throughput bounded preset expanding to `--threshold-mb 30000 --max-batch-mb 120000 --max-batch-files 24 --concurrent 6` (explicit flags still override it). Keep conservative defaults (`-t 100 --max-batch-mb 500`) on tight drives.
- `--include <path>`: Only sync files matching this exact path or folder prefix (repeatable).
- `--paths-file <file>`: Only sync paths/prefixes listed one per line in `<file>` (repeatable; ignores blank lines and `#` comments, supports spaces in names).
- `-b, --buffer-gb <GB>`: Free-space safety buffer in GB (default: `5`; e.g. `--buffer-gb 1` on tighter drives).
- `--branch <name>`: Target Git branch (defaults to your currently checked-out branch, supporting `main`, `master`, `dev`, or any feature branch).

**What happens in Window 1:**
- **Automatic HTTP/1.1 Speed Optimization:** Exports `GODEBUG=http2client=0` and sets `git config --local http.version HTTP/1.1` (avoiding Go `git-lfs`'s ~4.3 MB/s HTTP/2 GCS bottleneck for **20–38 MB/s** transfers), plus resilient `lfs.activitytimeout 120`, `lfs.transfer.maxretries 5`, `lfs.locksverify false`, and `lfs.concurrenttransfers`.
- Shows drive free space, Phase 1 bounded batch summary, Phase 2 smallest-to-largest queue, and peak single-file cache check.
- Per-file `[1/4] Staging` -> `[2/4] Committing` -> `[3/4] Uploading` (with live Git LFS `MB/s` transfer output) -> `[4/4] Verifying remote & pruning local LFS cache`.
- Automatically runs `caffeinate -dimsu` on macOS so your Mac display, disk, and external USB SSDs never sleep during multi-hour uploads, and auto-registers any unlisted large file extension in `.gitattributes` before staging.
- Note: **NEVER** store `key=gs_...` in `.lfsconfig` — keep your GitStudio key strictly in local `.git/config`.

---

### Window 2 — Live Upload Progress Bar & ETA Calculator (`./check-sync-progress.sh`)
Open a **second Terminal window** in the repository root while `./sync-large-files.sh` is running (or beforehand to plan your upload window):

```bash
# Interactive live monitor (press Enter to refresh, type new MB/s, or q to quit)
./check-sync-progress.sh

# Single snapshot at a known upload speed (ideal for quick checks or AI agents)
./check-sync-progress.sh --speed 25 --once

# Wave-filtered ETA check (or omit flags to auto-follow an active filtered sync!)
./check-sync-progress.sh --include "03_VIDEO_CAMERAS/Cam_A" --speed 25 --once
./check-sync-progress.sh --paths-file wave1.txt --speed 25 --once
```

**What `./check-sync-progress.sh` shows:**
1. Prompts for your **upload speed in `MB/s`** — automatically suggesting your live observed `MB/s` calculated from `.git/lfs/sync_progress.log` when an upload is active (just press `Enter` to accept!).
2. Automatically detects active `--include` / `--paths-file` waves via `.git/lfs/sync_active_patterns.txt` when `./sync-large-files.sh` is running (unless overridden on the CLI).
3. Displays a **live byte-level progress bar** for the currently uploading (or hashing/staging) file with exact `%`, GB completed, GB remaining, **time left on the current file**, and local finish clock time.
4. Prints a sorted table of **all remaining large files** (smallest -> largest) with:
   - **Individual ETA:** how long each file takes on its own at that `MB/s`.
   - **Cumulative ETA:** total time from right now until that file finishes (including the remainder of the active upload + all smaller files ahead of it) and **Est. Done** wall-clock time.
   - **TOTAL REMAINING DATA**, **TOTAL TIME REMAINING**, and **Current Drive Free Space**.

---

## 🔁 Safe Cancellation (`Ctrl+C`) & Automatic Recovery

**Both scripts are 100% safe to cancel (`Ctrl+C`) at any moment and resume simply by running `./sync-large-files.sh` again:**

1. **Interrupted mid-upload (`git push`):** Detects any unpushed commit on your target branch, skips re-hashing, immediately resumes pushing to the LFS remote, verifies the remote copy, and force-prunes `.git/lfs/objects/` before continuing with the remaining queue.
2. **Interrupted mid-stage (`git add`):** Cleans stale `.git/index.lock` and `.git/lfs/tmp/` partials, resets half-staged index entries back to the working tree, prunes orphaned LFS cache objects, and restarts cleanly at the smallest remaining file.
3. **Already-pushed files are never re-uploaded:** Every completed large file is already committed and pushed on `origin`, so restarting picks up strictly where you left off.

---

## 🧹 Why `git lfs prune --force --verify-remote` Is Essential & Safe

Plain `git lfs prune` retains objects referenced by `HEAD` and recent commits, which still fills up `.git/lfs/objects/` across consecutive multi-gigabyte files.

- `--verify-remote` contacts the remote LFS server first to confirm the exact SHA-256 object is safely stored in the cloud.
- `--force` deletes **only** the redundant cache duplicate inside `.git/lfs/objects/`.
- **Your working media files in your project folders are NEVER touched, modified, or deleted!**

---

## 🤖 Using with Google Antigravity (`https://antigravity.google` / `agy`) & AI Agents

Open this folder in **[Google Antigravity](https://antigravity.google)** (`agy`) and paste:

```text
Read AGENTS.md, LARGE_FILES_GUIDE.md, and .agents/skills/gitstudio-sync/SKILL.md. Verify my local Git LFS setup and free disk space, help organize any new audio/video files into the matching template folders (checking first that my DAW/NLE is closed), preview the queue with ./sync-large-files.sh --dry-run, and then sync everything safely with ./sync-large-files.sh --yes while reporting progress via ./check-sync-progress.sh --speed 12 --once.
```

### Manual Per-File Protocol for AI Agents (Only If Running Without `./sync-large-files.sh`)
1. Prefer `./sync-large-files.sh --dry-run` and `./sync-large-files.sh --yes`, and check ETAs via `./check-sync-progress.sh --speed <MB_PER_SEC> --once`.
2. Never run `git add .` or `git add -A` when untracked files `>= 100 MB` exist.
3. If staging a large file manually (smallest byte size first):
   ```bash
   df -h .
   git check-attr filter -- "path/to/file.MOV"   # Must report: filter: lfs
   git add -- "path/to/file.MOV"
   git commit -m "Add file.MOV"
   git push origin HEAD
   git lfs prune --force --verify-remote
   ```
