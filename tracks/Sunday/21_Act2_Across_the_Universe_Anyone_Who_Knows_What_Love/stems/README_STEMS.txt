Cabaret '25 — A DANGAR SPACE ODDYSSEY
Track: sun_T21 | Across the Universe & Anyone Who Knows What Love Is (Sunday)

HOW TO MIX THIS TRACK:
  1. Drag all .wav files from this stems/ folder into Ableton, Logic, Pro Tools, or Reaper at 0:00.000.
  2. Every channel is an unprocessed 24-bit / 48 kHz digital copy already clock-drift locked
     and acoustically time-aligned to the 24fps master video (zero phase/comb issues).
  3. Note: Sunday Ch3 clipped during hot vocal peaks. 02b_Ableton_Ch3_Lead_Vocal_Declipped.wav
     provides clean cubic-spline + WirelessPro peak rescue alongside raw Ch3.

REMUX YOUR NEW MIX BACK ONTO THE VIDEO (ZERO VIDEO RE-RENDER):
  ffmpeg -i ../sun_T21_Across_the_Universe_Anyone_Who_Knows_What_Love_I.mp4 -i your_new_mix.wav -map 0:v:0 -map 1:a:0 \
         -c:v copy -c:a aac -b:a 320k -shortest -movflags +faststart new_sun_T21_Across_the_Universe_Anyone_Who_Knows_What_Love_I.mp4

INCLUDED STEMS:
  - 01_Ableton_Ch2_Band_L.wav
  - 02_Ableton_Ch3_Lead_Vocal_Raw.wav
  - 03_Ableton_Ch4_Sec_Vocal_Inst.wav
  - 04_Ableton_Ch5_Keys_Tonal_L.wav
  - 05_Ableton_Ch6_Keys_Tonal_R.wav
  - 06_Ableton_Ch7_Band_R.wav
  - 02b_Ableton_Ch3_Lead_Vocal_Declipped.wav
  - 07_WirelessPro_TX1_Raw.wav
  - 08_WirelessPro_TX2_Raw.wav
  - 09_XH2_Camera_Room_Stereo.wav
