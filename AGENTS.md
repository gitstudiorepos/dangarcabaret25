# AGENTS.md — DangarCabaret25 (GitStudio Production Workspace)

This repository is a Git LFS production media vault managed with **GitStud.io** (`https://gitstudio.web.app`) and optimized for **Google Antigravity** (`https://antigravity.google`). Follow every rule below whenever inspecting, organizing, staging, pulling, or pushing files.

## 1. Project Identity
- **Project:** DangarCabaret25
- **GitHub Repository:** `https://github.com/gitstudiorepos/dangarcabaret25`
- **Template:** `blank`
- **Audio DAW:** Logic Pro
- **Video NLE:** Final Cut Pro
- **Camera Angles:** Cam_A_Main_Wide, Cam_B_Stage_Left, Cam_C_Stage_Right, Cam_D_Closeups_Roaming

## 2. Directory Architecture (Where Files Belong)
- Custom root-level vault pre-configured with `.gitattributes`, `.gitignore`, and `.lfsconfig`.
- Keep audio stems, camera originals, and DAW/NLE project files in stable relative folders at the root so collaborator project links never break.

## 3. Non-Negotiable GitStudio Key & Secret Rules
- **NEVER** write, paste, echo, or commit a `gs_...` or `gs_collab_...` key into `.lfsconfig`, `README.md`, `AGENTS.md`, or any Git-tracked file.
- Keep `.lfsconfig` pointing only to the key-free endpoint `https://gitstudio.web.app/api/lfs/batch`.
- Configure authentication **exclusively** inside local `.git/config`:
  ```bash
  git config --local lfs.url "https://gitstudio.web.app/api/lfs/batch?key=<YOUR_GS_KEY>"
  git config --local lfs.locksverify false
  ```

## 4. Non-Negotiable Large-File & LFS Cache Safety Rules
- Always verify `git lfs version` and run `git lfs install` before staging any media.
- Before `git add` on any file `> 50 MB`, confirm Git LFS tracking via `git check-attr filter -- "<file>"` (must report `filter: lfs`). Run `.agents/skills/gitstudio-sync/scripts/verify-lfs-safety.sh` before manual commits.
- **Prevent Local Disk Exhaustion:** Running `git add .` copies every staged media binary into `.git/lfs/objects/`, doubling disk usage! Whenever unstaged media exceeds `100 MB` per file / `5 GB` total **OR** free disk space (`df -h .`) is less than `2.5x` unstaged media size, **DO NOT run `git add .`**.
- Instead, read `LARGE_FILES_GUIDE.md` and use the resumable Two-Window Sync & Live ETA system:
  ```bash
  # Window 1 — Preview & run resumable sync (HTTP/1.1 + caffeinate -dimsu):
  ./sync-large-files.sh --dry-run
  ./sync-large-files.sh --yes                 # Conservative: -t 100 --max-batch-mb 500 --concurrent 6
  ./sync-large-files.sh --parallel --yes      # High-throughput bounded batches (-t 30000 --max-batch-mb 120000 --max-batch-files 24)
  ./sync-large-files.sh --include "03_VIDEO_CAMERAS/Cam_A_Main_Wide" --yes  # Or --paths-file wave1.txt

  # Window 2 — Live progress bar & ETAs (auto-follows active filter or pass --include/--paths-file):
  ./check-sync-progress.sh --speed 25 --once
  ```
  `./sync-large-files.sh` sets `GODEBUG=http2client=0` & `http.version HTTP/1.1` (avoiding Go's ~4.3 MB/s HTTP/2 GCS cap), keeps macOS + USB SSDs awake via `caffeinate -dimsu`, pushes bounded Phase 1 batches, then stages, commits, pushes, and force-prunes `.git/lfs/objects/` (`git lfs prune --force --verify-remote`) **1-by-1 smallest-first**, resuming automatically after `Ctrl+C`.

## 5. DAW / NLE File-Lock & Relative-Path Rules
- Before staging `.logicx`, `.fcpbundle`, `.drp`, `.ptx`, `.als`, or `.prproj` sessions, confirm the creator has saved and quit Logic Pro / Final Cut Pro (check for `.fcplock` files or running DAW/NLE processes).
- Keep camera originals and audio bounces in their numbered sibling folders so Final Cut Pro (*"Leave files in place"*) and DaVinci Resolve relative media paths stay linked on every machine.

## 6. On-Demand Workspace Skill & Runbooks
- Activate and read `.agents/skills/gitstudio-sync/SKILL.md` for full step-by-step runbooks (setup check, media organization, `./sync-large-files.sh` + `./check-sync-progress.sh`, selective `git lfs pull`, and refreshing the GitStudio web tree).
- See `LARGE_FILES_GUIDE.md` for Two-Window workflow, `Ctrl+C` automatic recovery, and disk-space math.
