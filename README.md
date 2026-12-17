# DangarCabaret25

Managed with **[GitStud.io](https://gitstudio.web.app)** — Sovereign Media Vault & Git LFS Workspace for Film and Audio Creators.

## Local Git + LFS Setup (Push & Pull)
This repository is pre-configured with `.gitattributes`, `.gitignore`, and `.lfsconfig`. Authenticate your local Git LFS client using your personal GitStudio key (stored locally in `.git/config`, never committed to GitHub):

```bash
git lfs install
git clone https://github.com/gitstudiorepos/dangarcabaret25.git
cd dangarcabaret25
git config --local lfs.url "https://gitstudio.web.app/api/lfs/batch?key=<YOUR_GITSTUDIO_KEY>"
git config --local lfs.locksverify false
git lfs pull
```

## Safe Large-File Sync & Google Antigravity
- Uploading multi-gigabyte media? Read `LARGE_FILES_GUIDE.md` and run `./sync-large-files.sh --dry-run` followed by `./sync-large-files.sh --yes` (plus `./check-sync-progress.sh` in Window 2 for live ETAs) so `.git/lfs/objects/` is verified & pruned after every file.
- Ready for **[Google Antigravity](https://antigravity.google)** via `AGENTS.md` and `.agents/skills/gitstudio-sync/SKILL.md`.
