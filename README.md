# Cabaret '25 — A DANGAR SPACE ODDYSSEY

**Performed by:** Dangar Astronautical Cabaret Players
(Abby, Aileen, Alana, Alex, Ang, Anna, Billie, Brae, Bruce, Charlotte, Coco, Dale, Ez, Gil, Graham, Gwen, Irene, Jack, James, Jeremy, Jo C, Jo D, Jona, Judy, Judith, Juno, Karen, Kim, Lex, Lila, Lou, Marina, Nina, Penny, Pete G, Pete H, Pippa, Robin, Roland, Sadie, Seamus, Skye, Steve, Stu, Tom, Wally)

Complete Drift-Corrected Video, Mastered Audio & Raw Multitrack Stem Package (Saturday & Sunday).

---

## Folder Structure

```text
deliverables/
├── README.md                              # This studio & GitStudio guide
├── .gitattributes / .gitignore            # Git LFS binary rules
├── 00_CABARET25_REVIEW_REPORT.md          # Technical verification, LUFS, drift & chapter index
├── setlist_and_performers.yaml            # Editable song & performer credits for lower-third title patching
├── artwork/                               # Official space-voyage map, programme & logo banner (300 DPI)
│
├── 00_STAR_WARS_OPENING_CRAWL.mp4         # Custom 3D crawl opener voiced by Track 1 Captain's Log
├── 00_AUDIO_AB_COMPARE.mp4                # Raw camera vs. mixed & mastered (-14 LUFS) A/B showcase
├── 00_VISUAL_STYLE_LOOKBOOK.mp4           # All 12 cinema / era / Sci-Fi / Colour-Pop looks
│
├── 01_Cabaret25_Saturday_Full_Show.mp4    # Complete single-file Saturday movie (30 chapters)
├── 01_Saturday_Full_Show.m3u8             # Play-through playlist (Opening Crawl -> Act 2 Finale)
├── 02_Cabaret25_Sunday_Full_Show.mp4      # Complete single-file Sunday movie (29 chapters)
├── 02_Sunday_Full_Show.m3u8               # Play-through playlist (Opening Crawl -> Act 2 Finale)
│
├── tracks/
│   ├── Saturday/
│   │   └── 01_Act1_Welcome_and_Star_Trek_intro/
│   │       ├── sat_T01_Welcome_and_Star_Trek_intro.mp4
│   │       ├── sat_T01_Welcome_and_Star_Trek_intro_master.wav
│   │       ├── track_info.json
│   │       └── stems/
│   │           ├── README_STEMS.txt
│   │           ├── 01_Ableton_Ch2_Band_L.wav
│   │           ├── 02_Ableton_Ch5_Keys_Tonal_L.wav
│   │           ├── 03_Ableton_Ch6_Keys_Tonal_R.wav
│   │           ├── 04_Ableton_Ch7_Band_R.wav
│   │           ├── 05_WirelessPro_TX1_Raw.wav      (where active)
│   │           ├── 06_WirelessPro_TX2_Raw.wav      (where active)
│   │           └── 07_XH2_Camera_Room_Stereo.wav
│   └── Sunday/
│       └── <NN_ActX_Song_Title>/
│           ├── ... (plus Ch3 Lead Vocal Raw, 02b_Ch3 Declipped backup, Ch4 Sec Vocal/Inst, Keys, Band, TX1/TX2, XH2)
│
├── audio_masters/                         # Flat 320k AAC .m4a audio folder for easy listening
├── highlight_reels/                       # 10 x 1-minute thematic 16:9 reels (+ 03_All_10_Highlight_Reels.m3u8)
└── shorts/                                # 50 x vertical 9:16 social clips & compilations
```

---

## Volunteer Mixing Guide (`tracks/<Night>/<Song>/stems/`)

1. Open any DAW (**Ableton Live, Logic Pro, Reaper, Pro Tools, Audacity**) at **48 kHz / 24-bit**.
2. Drag all `.wav` files from a song's `stems/` folder onto separate tracks starting at `0:00.000`.
3. Every stem is an **unprocessed digital copy** already:
   - Trimmed strictly to that song's `[start, end]`,
   - **Clock-drift locked (`0.0 ppm`)** to the 24fps master video (eliminating ~+50 ppm Ableton/camera/WirelessPro drift),
   - **Acoustically delay-aligned** so summing room mics + WirelessPro + board channels introduces zero comb-filtering.
4. *(Sunday Ch3 Vocal Clipping):* `02_Ableton_Ch3_Lead_Vocal_Raw.wav` preserves the untouched raw channel; where hot peaks clipped, `02b_Ableton_Ch3_Lead_Vocal_Declipped.wav` provides clean cubic-spline + 32-bit float WirelessPro peak rescue.
5. Export your new stereo mix at 48 kHz and remux straight onto the track `.mp4` with zero video re-encoding:
   ```bash
   ffmpeg -i sat_T06_Space_Oddity.mp4 -i my_mix.wav -map 0:v:0 -map 1:a:0 \
          -c:v copy -c:a aac -b:a 320k -shortest -movflags +faststart sat_T06_Space_Oddity_custom.mp4
   ```

## Uploading to GitStudio

Run inside `deliverables/` (after installing Git LFS via `git lfs install`):
```bash
git init
git lfs install
git add .gitattributes .gitignore
git add .
git commit -m "Cabaret '25 — A DANGAR SPACE ODDYSSEY masters, playlists & synced multitrack stems"
```

---

## Companion GitStudio Sync Tools

- **[LARGE_FILES_GUIDE.md](LARGE_FILES_GUIDE.md)** — Resumable Two-Window Sync (`./sync-large-files.sh` + `./check-sync-progress.sh`) & automatic `.git/lfs/objects/` pruning.
- **[gitstudio-helper.sh](gitstudio-helper.sh)** — Interactive menu for pulling updates, pushing edits, and opening this vault.
