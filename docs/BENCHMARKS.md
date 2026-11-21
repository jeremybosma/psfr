# Benchmarks

Measured on 21 November 2026 on a MacBook Pro with Apple silicon (M5), macOS 27, built-in display at 120 Hz, on
AC power. The stream is 1920x1080 H.264 at 60 FPS and 15 Mbit/s unless a row says otherwise; the game is GTA VI,
which renders 30 pictures per second. How each number is taken, and everything that was tried and rejected, is
in [VALIDATION.md](VALIDATION.md).

Reading the tables:

- **Shown / s** counts frames whose display time Metal confirmed, not frames submitted.
- **Interval** is the time between confirmed frames. Even motion needs p50 and p95 both at 16.7 ms (8.3 ms at 120 FPS).
- **Off cadence** is the share of intervals more than 25% away from the median interval.
- **Software delay** runs from an encoded frame leaving the network library to that frame on the display. It is
  this player's share only, not controller-to-screen latency; that is measured separately below.
- **GPU load** is not reported: macOS exposes it only to root (`powermetrics`), which was not used. Generation
  time and system power stand in for it.

**Recommended and default configuration:** frame generation on, 60 FPS output, smooth pacing, full-resolution
inference, generation speed Fast, sharp scaling, H.264 1080p60 at 15 Mbit/s.

## Live, over the internet: 3D gameplay

Mac on Wi-Fi in another house, PS5 at home, connected through PlayStation Network hole punching, round trip
26 to 33 ms, no frames lost. GTA VI gameplay with the camera panned by the right stick, one 10 s pass per row.

| Configuration | Shown / s | of which generated | Interval p50 / p95 (ms) | Off cadence | Software delay p50 / p95 (ms) | Generation p50 / p95 (ms) | CPU (% of one core) |
|---|---|---|---|---|---|---|---|
| Generation off | 56 | 0 | 16.7 / 33.3 | 313 of 585 (54%) | 28.1 / 34.9 | none | 23 |
| **On, 60 FPS, smooth (default)** | 60 | 26 | 16.7 / 16.7 | 29 of 560 (5%) | 65.0 / 79.5 | 10.0 / 12.8 | 22 |
| On, 60 FPS, responsive | 59 | 23 | 16.7 / 16.7 | 21 of 564 (4%) | 59.7 / 69.6 | 10.0 / 13.7 | 22 |
| On, 120 FPS, smooth | 120 | 86 | 8.3 / 8.3 | 19 of 1160 (2%) | 88.9 / 95.8 | 29.8 / 30.1 | 17 |

With generation off, the 30 pictures per second arrive with network jitter and are shown as they come: more than
half the intervals are uneven. With it on, every refresh slot gets a frame on time. That costs 37 ms of delay at
60 FPS and 61 ms at 120 FPS in this run.

## Live, over the internet: in-game map (2D pan), two 10 s passes per row

| Configuration | Shown / s | Interval p50 / p95 (ms) | Off cadence | Software delay p50 / p95 (ms) | Generation p50 (ms) |
|---|---|---|---|---|---|
| Generation off | 51, 43 | 25.0 / 33.3 | 338 of 516, 319 of 483 | 25.2 / 29.6, 25.1 / 29.5 | none |
| Jitter buffer only, nothing generated | 30, 30 | 33.3 / 41.7 | 99 of 320, 39 of 287 | 29.6 / 38.6, 28.3 / 34.1 | none |
| **On, 60 FPS, smooth (default)** | 60, 59 | 16.7 / 16.7 | 9 of 564, 12 of 562 | 62.7 / 76.0, 64.8 / 71.6 | 10.2 |
| On, 60 FPS, responsive | 60, 59 | 16.7 / 16.7 | 12 of 560, 17 of 561 | 57.8 / 67.0, 60.4 / 68.1 | 10.5 |
| On, 60 FPS, generation speed Power saving, frame chosen at once (the player before optimization) | 60, 60 | 16.7 / 16.7 | 13 of 562, 23 of 554 | 71.8 / 81.5, 73.3 / 88.0 | 17.1 |
| On, 60 FPS, generation speed Fastest | 60, 60 | 16.7 / 16.7 | 11 of 553, 8 of 567 | 66.5 / 77.5, 60.0 / 67.1 | 9.9 |
| On, 120 FPS, full-resolution inference | 120, 120 | 8.3 / 8.3 | 32 of 1074, 31 of 1078 | 90.9 / 96.9, 90.6 / 97.8 | 29.8 |
| On, 120 FPS, 2/3 inference | 119, 119 | 8.3 / 8.3 | 14 of 1111, 11 of 1109 | 76.4 / 86.7, 83.0 / 96.8 | 15 |
| On, 120 FPS, full, responsive | 105, 103 | 8.3 / 16.7 | 84 of 1022, 73 of 1048 | 85.4 / 94.5, 86.3 / 94.4 | 29.8 |

## Live, over the internet: stream settings (map pan, default processing, two passes each)

Every setting the app offers was connected and measured. All of them produced 30 new pictures and 30 generated
frames per second with no frames lost.

| Stream | Off cadence | Software delay p50 (ms) | Generation p50 (ms) |
|---|---|---|---|
| **H.264 1080p60 15 Mbit/s (default)** | 10 of 560, 9 of 559 | 60.7, 64.9 | 10.0 |
| H.264 1080p60 10 Mbit/s | 16 of 559, 12 of 556 | 63.9, 64.6 | 10.0 |
| H.264 1080p60 25 Mbit/s | 10 of 561, 10 of 562 | 61.8, 61.9 | 10.0 |
| H.264 1080p60 35 Mbit/s | 12 of 548, 9 of 564 | 63.8, 60.9 | 10.0 |
| H.264 1080p30 15 Mbit/s | 12 of 601, 10 of 602 | 63.6, 61.4 | 10.0 |
| HEVC 1080p60 15 Mbit/s | 10 of 560, 9 of 561 | 62.8, 64.0 | 10.1 |
| HEVC 1080p60 25 Mbit/s | 13 of 563, 32 of 552 | 65.1, 70.7 | 10.1 |
| H.264 720p60 15 Mbit/s | 12 of 561, 12 of 560 | 61.1, 57.9 | 6.7 |
| H.264 540p60 15 Mbit/s | 13 of 561, 8 of 560 | 60.2, 55.5 | 5.7 |

No setting beats the default on pacing, and the lower resolutions save only 3 to 6 ms of delay for a visibly
softer picture, so the default stays. The 25 and 35 Mbit/s rows held up on this connection; the picture gain was
not measured. This test found a real fault: with HEVC, 540p and sometimes 10 Mbit/s, repeated frames were read as
new pictures and only 3 to 22 frames per second were generated. The detector was fixed and these are the results
after the fix (the earlier files are kept under `evidence/remote/stream_settings/before_cadence_fix/`). The
720p, 1080p30, 25 and 35 Mbit/s rows were measured before the fix, where they already worked.

## Sustained run (internet, default settings, on the power adapter)

Thirty minutes of continuous left-stick panning on the in-game map, sampled once a minute with the statistics reset
each time, so a drift would show as a trend. Defaults: generation on, smooth pacing, 60 FPS output, sharp scaling,
generation speed Fast. Round trip to the console about 28 ms. Data: `evidence/remote/soak/soak_30min.jsonl`.

| | Minutes 1–10 | Minutes 11–20 | Minutes 21–30 |
|---|---|---|---|
| Shown / s | 59–60 | 60 | 60 |
| Interval p50 / p95 (ms) | 16.7 / 16.7 | 16.7 / 16.7 | 16.7 / 16.7 |
| Off cadence, of 1200 a minute | 14–22 | 16–22 | 11–42 |
| Software delay p50 (ms) | 59.3–64.3 | 60.8–64.1 | 59.0–64.2 |
| Software delay p95 (ms) | 66.8–74.8 | 69.0–75.8 | 66.3–78.2 |
| Generation p50 / p95 (ms) | 10.0 / 11.0–12.0 | 10.0 / 11.2–11.7 | 10.0 / 10.9–11.8 |
| Queue depth | 1–2 | 2–3 | 1–3 |
| Network frames lost | 0 | 0 | 0 |
| Audio underruns (running total) | 2 → 4 | 4 → 6 | 7 → 9 |
| Audio resyncs | 0 | 0 | 0 |
| Thermal state | nominal | nominal | nominal |
| Whole-system power (W, coarse) | 9.1–12.2 | 9.9–13.4 | 9.4–12.8 |
| Player CPU, % of one core | 21.5–22.6 | 21.6–22.4 | 21.5–21.9 |

- **No drift.** Generation time is 10.0 ms at the median in every one of the 30 minutes and delay moves within the
  same 5 ms band at the start and the end. The Mac never left the nominal thermal state.
- **Audio** dropped out about once every four minutes (seven underruns in 30 minutes, each a few milliseconds) and
  never had to resynchronise.
- **Limits of this run.** A map pan is flat 2D motion, the Mac was on the power adapter, and the power reading is the
  battery controller's, which is coarse. The keep-awake setting has not been measured on battery: there the player
  switches to Power saving on its own (the Automatic generation speed), which is a choice made from the 5 W difference
  measured offline, not from a live battery run.

### Driving (short sample only)

An attempt to make the sustained run real driving used a script that steers along the satnav route
(`scripts/live-drive.py`). It held a two-lane rural road for about two minutes and then crashed at a junction, so
there is no sustained driving result. The two minutes at speed, same settings and route
(`evidence/remote/drive/drive.jsonl`, minutes 1–2; later minutes are a stationary car and do not count):

| Minute | Shown / s | Interval p50 / p95 (ms) | Off cadence | Software delay p50 / p95 (ms) | Generation p50 / p95 (ms) | Generated late |
|---|---|---|---|---|---|---|
| 1 (includes un-pausing) | 42 | 16.7 / 25.0 | 99 of 1200 | 61.4 / 68.3 | 10.0 / 10.6 | 41 |
| 2 | 60 | 16.7 / 16.7 | 25 of 1200 | 64.4 / 72.8 | 10.0 / 10.8 | 41 |

Generated frames were not inspected for artifacts in driving, and the four modes were not compared there.

## Controller input to picture (internet)

A synthetic stick deflection on the still in-game map, timed to the first changed frame. 24 samples per mode.

| Mode | Input → changed frame received, p50 / p90 (ms) | Input → changed frame on display, p50 / p90 (ms) |
|---|---|---|
| Generation on, smooth | 267 / 290 | 337 / 361 |
| Generation on, responsive | 273 / 282 | 332 / 342 |
| Generation off | 276 / 287 | 300 / 313 |

About 270 ms passes before the changed frame reaches the Mac: the game's response on that screen, the console's
encoder, and the internet path in both directions. It excludes a physical controller's wireless link and the
panel's response time. Expect less on the home network and in gameplay; neither was measured for this number.

## Audio (internet)

Five minutes connected with nothing changed, default settings: 2 dropouts (buffer ran empty), no forced
resynchronisation, 0 video frames lost, longest gap between arriving frames 71 ms. Clock drift was absorbed by
dropping 3,876 and repeating 2,027 single samples out of 14.4 million. Audio is held back to match the video
delay (about 93 ms buffered). The higher counts in earlier runs came from connecting (2 resynchronisations each
time) and from switching modes mid-stream, which moves the audio delay by 40 to 60 ms.

## Offline: the same test stream before and after optimization

30 FPS content in a 60 FPS stream, played through the whole player onto the built-in display, 30 s each.

| | Shown / s | Interval p50 / p95 (ms) | Off cadence | Software delay p50 / p95 (ms) | Generation p50 / p95 (ms) | CPU (% of one core) | System power (W) |
|---|---|---|---|---|---|---|---|
| Generation off | 60 | 16.7 / 16.7 | not recorded | 28.8 | none | 18 | 4.4 |
| On, before (speed Power saving, frame chosen at once) | 60 | 16.7 / 16.7 | 5 of 1200 | 65.8 / 67.0 | 17.5 / 18.3 | 24 | 5.6 |
| **On, after (default)** | 60 | 16.7 / 16.7 | 4 of 1200 | 49.3 / 49.4 | 10.0 / 10.6 | 20 | 10.8 |
| On, 120 FPS output | 120 | 8.3 / 8.3 | 2 of 1200 | 80.9 / 82.7 | 29.9 / 30.2 | | |
| True 60 FPS stream doubled to 120 | 120 | 8.3 / 8.3 | 2 of 1200 | 45.8 / 45.9 | 9.9 / 10.0 | | |

Power is the whole Mac as reported by the battery controller, over 120 s; the reading is coarse. The default's
extra 5 W is the price of keeping the GPU at full speed between frames; "Power saving" in Diagnostics gives it
back for about 9 ms more delay.

## Offline: accuracy of generated frames

True frames were withheld, regenerated from their neighbours, and compared with the originals (luma PSNR; higher
is closer). The scene is synthetic, so this says nothing about hard game content such as particles.

| Test | Inference size | Generated | Blending the neighbours | Repeating the previous frame |
|---|---|---|---|---|
| One frame of two withheld (60 FPS output), 16 px motion | 1920x1080 | 35.6 dB | 22.2 dB | 20.6 dB |
| Same, after a 15 Mbit/s H.264 encode | 1920x1080 | 36.4 dB | 22.3 dB | 20.6 dB |
| Same, 2/3 inference | 1280x720 | 30.3 dB | 22.2 dB | 20.6 dB |
| Three of four withheld (120 FPS output), 16 px motion | 1920x1080 | 33.3 / 35.1 / 34.3 dB | | 23.1 / 20.4 / 19.2 dB |
| Same, 2/3 inference | 1280x720 | 29.9 / 29.8 / 30.0 dB | | same |

## Offline: scaling a halved game frame back to 1080p

| Method | Gameplay frame | Menu frame | Time per frame |
|---|---|---|---|
| Bilinear ("Standard") | 28.86 dB | 32.94 dB | 0.2 ms GPU |
| **Lanczos ("Sharp", default)** | 30.02 dB | 34.17 dB | 0.2 to 0.5 ms GPU |
| MetalFX spatial | 29.70 dB | 33.89 dB | 0.3 ms GPU |
| VideoToolbox super resolution | 29.33 dB | 33.69 dB | 1.7 ms; does not accept 1080p input |

## Earlier results on the home network

Measured on 20 November 2026 with the Mac on the same Wi-Fi as the PS5, before the optimization pass (pause-menu
map only): generation on held 16.7 ms at median and p95 with 5% off cadence; off was 25 ms median with 70% off
cadence; software delay 77 ms against 30 ms. A six-minute run showed no growth in queue depth or delay. Those
numbers are not comparable with the tables above, which use a different network and the optimized player.

## Not measured

- A physical controller. None was available; see [CONTROLLER_TEST.md](CONTROLLER_TEST.md).
- Latency with a camera pointed at the screen. All timings are software timestamps up to the compositor.
- GPU utilisation, and power during live play (the live runs were too short for the battery controller's reading).
- The home network after optimization, fast action, sustained driving (two minutes only), picture quality of generated
  frames at driving speed, running on battery, and any game other than GTA VI.
- A console that is really switched off and a router that really blocks the connection (messages were checked by
  injecting those failures).
