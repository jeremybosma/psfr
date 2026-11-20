# Validation report

Measured on 20 November 2026 on a MacBook Pro Mac17,2 (Apple M5, 10 cores, 24 GB), macOS 27.0.1 (26A434),
Xcode 27.2, built-in Liquid Retina XDR display at 120 Hz. A second display (MSI G24C4, 1920x1080 at 144 Hz)
was attached but not used. Console: a PS5 on the same LAN, Mac on Wi-Fi, stream 1920x1080 H.264 at
60 FPS and 15 Mbit/s, hardware decoded. Game: GTA VI, paused inside a mission.

"Submitted" means a frame was handed to Metal. "Confirmed on display" means Metal reported the time the
frame was actually shown (`MTLDrawable.presentedTime`). All display intervals below are confirmed times.
"Software delay" is measured from the moment an encoded frame leaves libchiaki to the confirmed display time
of that frame. It does not include the controller, the PS5, the game, the encoder, the network, or the panel,
so it is not end-to-end latency.

## Frame interpolation engine (offline)

`VTLowLatencyFrameInterpolationConfiguration.isSupported` is true. It accepts only `420v` (NV12 video range),
at most 1920 pixels per side and 2,073,600 pixels in total (1920x1080); 2560x1440 and 3840x2160 fail to
start. With 2x spatial scaling the limit is 640 pixels per side.

| Size | One generated frame (phase 0.5) | Three generated frames (0.25, 0.5, 0.75) |
|---|---|---|
| 1920x1080 | 9.9 ms median, 10.3 ms p95 | 29.7 ms median |
| 1280x720 | 3.4 ms | 10.0 ms |
| 960x540 | 2.5 ms | 6.8 ms |

Inside the running player, sharing the GPU with decode and display, one 1080p frame takes 13 to 15 ms median
and 16 to 17.5 ms at p95.

## Reconstruction of withheld frames (offline)

Every second frame of true 60 FPS motion was withheld, regenerated from its neighbours, and compared with the
original (luma PSNR, 40 frame pairs each). "Blend" averages the two neighbours; "repeat" shows the previous
frame again, which is what a 30 FPS stream does.

| Source | Motion between sources | Inference size | Generated | Blend | Repeat | Time p50 / p95 (ms) |
|---|---|---|---|---|---|---|
| synthetic lossless 1080p | 16 px | 1920x1080 | 35.6 dB | 22.2 dB | 20.6 dB | 10.2 / 10.7 |
| synthetic lossless 1080p | 16 px | 1280x720 | 30.3 dB | 22.2 dB | 20.6 dB | 6.0 / 6.4 |
| synthetic lossless 1080p | 16 px | 960x540 | 28.6 dB | 22.2 dB | 20.6 dB | 5.0 / 5.2 |
| synthetic lossless 1080p | 48 px | 1920x1080 | 32.7 dB | 22.7 dB | 20.4 dB | 10.1 / 10.4 |
| synthetic lossless 1080p | 48 px | 1280x720 | 29.6 dB | 22.7 dB | 20.4 dB | 6.0 / 6.5 |
| synthetic lossless 1080p | 48 px | 960x540 | 28.4 dB | 22.7 dB | 20.4 dB | 5.0 / 5.4 |
| H.264 15 Mbit/s, hardware decoded | 16 px | 1920x1080 | 36.4 dB | 22.3 dB | 20.6 dB | 10.1 / 10.5 |

The generated frames contain real intermediate motion, 10 to 14 dB closer to the true frame than blending.
Reduced inference is faster and costs 4 to 7 dB, so full resolution is the default; 1080p sustains the target.
The scene is synthetic (a panning city with moving sprites and a fixed HUD panel), so these numbers say
nothing about hard game content such as particles or transparency. Images: `evidence/offline/`.

## Fixture streams through the whole pipeline (offline)

Five encoded 1080p streams were played in real time through decode, cadence detection, generation, and
pacing, against a simulated 120 Hz display (`fgbench run`). These are submissions, not confirmed display times.

| Fixture | Mode | Repeats read as new | New read as repeat | Cuts found / true (false) | Generated | Generated late / skipped | Dropped late | Submit interval mean / max (ms) | Off cadence |
|---|---|---|---|---|---|---|---|---|---|
| motion60 | on | 0 of 0 | 0 of 359 | 0 / 0 (0) | 0 | 0 / 0 | 4 | 16.6 / 16.7 | 2 of 356 |
| motion60 | off | 0 of 0 | 0 of 359 | 0 / 0 (0) | 0 | 0 / 0 | 0 | 16.6 / 25.0 | 15 of 360 |
| dup30in60 | on | 3 of 180 | 0 of 179 | 0 / 0 (0) | 176 | 1 / 0 | 1 | 16.8 / 33.3 | 3 of 358 |
| dup30in60 | off | 3 of 180 | 0 of 179 | 0 / 0 (0) | 0 | 0 / 0 | 0 | 16.6 / 25.0 | 5 of 360 |
| still | on | 4 of 299 | 0 of 0 | 0 / 0 (0) | 1 | 1 / 0 | 1 | 216.7 / 266.7 | 4 of 23 |
| still | off | 4 of 299 | 0 of 0 | 0 / 0 (0) | 0 | 0 / 0 | 0 | 16.7 / 25.0 | 2 of 300 |
| cuts | on | 3 of 225 | 0 of 224 | 4 / 4 (0) | 217 | 1 / 0 | 0 | 16.9 / 25.0 | 10 of 445 |
| cuts | off | 3 of 225 | 0 of 224 | 4 / 4 (0) | 0 | 0 / 0 | 0 | 16.6 / 16.7 | 1 of 450 |
| irregular | on | 3 of 245 | 0 of 354 | 0 / 0 (0) | 197 | 75 / 4 | 49 | 20.1 / 66.7 | 117 of 506 |
| irregular | off | 3 of 245 | 0 of 354 | 0 / 0 (0) | 0 | 0 / 0 | 5 | 17.1 / 58.3 | 75 of 595 |

- No new picture was ever read as a repeat. The 3 or 4 repeats read as new are the first frames of each
  stream, where the encoder is still refining the picture; they are shown as ordinary frames.
- A still scene presents nothing new except a refresh four times a second, and generates nothing.
- Nothing is interpolated across the four cuts.
- `irregular` mixes 30-in-60, native 60, 20-in-60, 7 ms jitter, 28 ms stalls, and lost frames. Here generation
  often misses its slot (75 of 197 late) and pacing is uneven: with one interpolation phase available, a 20 FPS
  cadence cannot be spaced evenly at 60, and stalls longer than the delay budget cannot be hidden.

Played in the app on the real display (`fgctl fixture dup30in60`, 8 s): 479 frames confirmed, 239 of them
generated, display interval 16.7 ms at p50, p95, and p99, 6 of 478 intervals off cadence, 0 dropped, confirmed
display time equal to the aimed time to within 0.1 ms. Software delay 64 ms with generation, 28 ms without.

Unit tests: 17 pass (`swift test`): cadence patterns and cuts, input watchdog, emergency stop, client
disconnect, stream loss, physical takeover, control socket, queue bounds.

## Live PS5

### Baseline

The session connected in about 2 s. Unmodified 1080p video displayed, 48 kHz stereo audio played, the
VideoToolbox decoder reported hardware acceleration (1.6 ms per frame), round trip to the console 4.5 ms.

### What the stream actually contains

The stream delivers 60 frames a second. During motion GTA VI produces a new picture every second frame:
about 22 kB for a new picture, 3 to 6 kB for its repeat, and the repeat arrives only 2 to 10 ms after the new
picture rather than 16.7 ms later. The detector settled on the "half" cadence, 30 new pictures a second.
On the static pause menu the console sends tiny frames in bursts with gaps of 130 to 375 ms.

Delivery over this Wi-Fi link is uneven: new pictures arrive 10 ms later than the steadiest recent delivery at
the median and 29 to 50 ms later at p95, and stalls above 120 ms happened about every 7 s during the long run.

### Synthetic input changes the game

`fgctl press dpad_down` moved the pause-menu highlight from Map to Game and `dpad_up` moved it back
(`evidence/live/01` to `03`). `fgctl press cross` opened the map, a left-stick sequence panned it right and
left and ended where it started (`04` to `06`), and `circle` returned to the pause menu (`08`). Nothing else
was pressed: the game stayed paused, so no story progress, purchase, or save was touched.

Safety checks on the live session: `fgctl estop` during a 6 s stick hold returned the stick to neutral at once,
the map stopped moving, and the next command was refused until `resume`; killing the client during a hold
released the stick within 0.2 s.

### Frame generation off against on

The same 10.6 s map pan (left stick at 0.7, four passes with 0.2 s pauses), three times in a row
(`scripts/live-compare.sh`). The map is the only motion that could be driven without unpausing the mission.

| | Off | On, smooth pacing | On, responsive pacing |
|---|---|---|---|
| Stream frames received / s | 57.8 | 59.8 | 58.9 |
| New pictures / s (detected) | 32.3 | 28.3 | 35.1 |
| Generated frames / s | 0 | 25.8 | 16.7 |
| Submitted for presentation / s | 46.8 | 53.2 | 49.6 |
| Confirmed on display / s | 46.8 | 53.2 | 49.6 |
| of which generated | 0 | 24.9 | 15.1 |
| Display interval p50 / p95 / p99 / max (ms) | 25.0 / 33.3 / 83.3 / 191.7 | 16.7 / 16.7 / 58.3 / 266.7 | 16.7 / 33.3 / 100.0 / 275.0 |
| Intervals off cadence | 349 of 499 (70%) | 30 of 567 (5%) | 74 of 529 (14%) |
| Generated late / skipped | – | 4 / 2 | 21 / 9 |
| Dropped late | 117 | 8 | 26 |
| Generation time p50 / p95 (ms) | – | 15.2 / 16.5 | 15.3 / 16.5 |
| Pacer delay target (ms) | 0 | 86.5 | 70.0 |
| Software delay p50 / p95 (ms) | 30.4 / 34.7 | 76.8 / 90.1 | 66.2 / 77.2 |

Read this carefully:

- With generation on, the display showed a new frame every 16.7 ms at the median and at p95, and about half the
  frames were generated. The rate is below 60 because the pan pauses and the map is still for part of the run.
- "Off" is the untouched stream shown as it arrives, so its uneven intervals are mostly Wi-Fi jitter. "On" adds
  both generated frames and a jitter buffer; the improvement is the two together, not generation alone.
- Generation costs delay: about 46 ms more software delay than off in smooth pacing, 36 ms in responsive. Of that,
  16.7 ms is inherent (the generated frame is shown before the real frame it was made from), about 16 ms is
  generation time, and the rest is the jitter buffer (up to 25 ms smooth, 8 ms responsive).
- In both modes about 25 ms of the software delay is the wait from picking a frame to it appearing in a window
  on this display (three refreshes at 120 Hz).
- End-to-end controller-to-display latency was not measured; that needs a camera on the controller and screen.

A generated frame from the live map pan between its two real neighbours: `evidence/live/07_generated_triple.png`.

### Sustained run

Six minutes of continuous map panning with generation on, smooth pacing, sampled every 30 s
(`scripts/live-soak.sh`, `evidence/live/soak.jsonl`): 21,125 stream frames, 10,572 new pictures, 10,068
generated, 20,279 confirmed on display (9,823 generated).

- No buildup: queue depth 0 to 3 at every sample, 0 overflow drops, software delay p50 between 73.6 and 79.3 ms
  from first sample to last, generation time p95 16.4 to 17.8 ms.
- Per 30 s window: 51 to 59 frames confirmed per second, 2 to 12% of intervals off cadence.
- 589 generated frames (6%) missed their slot and 328 were skipped, 356 frames dropped late, 169 stream frames
  lost on the network, 0 decode errors, 49 timeline resets after delivery stalls.
- Audio stayed with the video: buffer within 20 ms of its target at 10 of 12 samples and never growing, but
  there were 56 underruns (brief silences) and 17 resyncs in six minutes, all following network stalls.

## Not done, and limits

- **Real gameplay camera motion and the physical controller** were not tested. The game was paused inside a
  mission, and unpausing it could have advanced the story. No controller was connected to the Mac. Live
  generation was therefore verified on the in-game map only, which has a flat 2D look; 3D gameplay is harder.
- **Network**: these numbers are for this Mac on Wi-Fi. A wired connection should cut the jitter buffer and the
  audio dropouts; that was not tested.
- **Full screen** and the 144 Hz external display were not measured. 60 FPS does not divide 144 Hz evenly.
- **Above 60 FPS**: three generated frames at 1080p take 29.7 ms, too slow for 30 to 120. It fits only with
  720p inference (10 ms), at a visible cost in generated-frame sharpness. Not implemented.
- **Cadences other than 30-in-60**: one phase (0.5) is generated per pair, so 20 FPS dips are smoother but not even.
- **No upscaling or neural image enhancement.** Veyra's NVIDIA-specific effects have no counterpart here; this app
  does frame generation only. The picture is scaled to the window with bilinear filtering.
- HEVC, 720p, and 30 FPS stream settings exist in Diagnostics but were not measured. HDR is not supported.
- The console's login passcode prompt is not supported; touchpad, gyro, rumble, haptics, and microphone are not forwarded.
- The app links Homebrew libraries from `/opt/homebrew` and is ad-hoc signed, so it runs on this Mac, not as a
  distributable bundle.
