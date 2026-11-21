# Validation report

Measured on 20 November 2026 on a MacBook Pro Mac17,2 (Apple M5, 10 cores, 24 GB), macOS 27.0.1 (26A434),
Xcode 27.2, built-in Liquid Retina XDR display at 120 Hz. A second display (MSI G24C4, 1920x1080 at 144 Hz)
was attached but not used. Console: a PS5 on the same LAN, Mac on Wi-Fi, stream 1920x1080 H.264 at
60 FPS and 15 Mbit/s, hardware decoded. Game: GTA VI, paused inside a mission.

The section "Over the internet" was measured on 21 November 2026 from a different house, on a different network
from the console, and is kept apart from the LAN results.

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

The session connected in about 3 s. Unmodified 1080p video displayed, 48 kHz stereo audio played, the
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
(checked on a capture after each press). `fgctl press cross` opened the map, a left-stick sequence panned it right and
left and ended where it started, and `circle` returned to the pause menu. Nothing else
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

A generated frame between its two real neighbours was captured from the live map pan and inspected.

### Sustained run

Six minutes of continuous map panning with generation on, smooth pacing, sampled every 30 s
(`scripts/live-soak.sh`, `evidence/live/soak.jsonl`): 21,125 stream frames, 10,572 new pictures, 10,068
generated, 20,279 confirmed on display (9,823 generated).

- No buildup: queue depth 0 to 3 at every sample, 0 overflow drops, software delay p50 between 73.6 and 79.3 ms
  from first sample to last, generation time p95 16.4 to 17.8 ms.
- Per 30 s window: 51 to 59 frames confirmed per second, 2 to 12% of intervals off cadence.
- 589 generated frames (6%) missed their slot and 328 were skipped, 356 frames dropped late, 169 stream frames
  lost on the network, 0 decode errors, 49 timeline resets after delivery stalls.
- Audio stayed with the video: buffer within 20 ms of its target at 9 of 12 samples and never growing, but
  there were 56 underruns (brief silences) and 17 resyncs in six minutes, all following network stalls.

## Over the internet (21 November 2026)

The Mac was on Wi-Fi at another house; the PS5 was at home in rest mode. No physical controller was available.
Stream settings were unchanged: 1920x1080 H.264, 60 FPS, 15 Mbit/s, hardware decoded.

### Connection

The console did not answer local discovery, so the app went through PlayStation Network: device list, session,
wake from rest mode, then direct UDP paths for control and video through both routers (libchiaki's hole punching,
with a UPnP port mapping on the local router). It reached "streaming" in about 20 s. libchiaki measured a round
trip of 36 to 44 ms to the console. Port guessing was not needed. A second connection after a rebuild also succeeded.

The first attempts failed at "PSN session" with a certificate error: Sony's push server sends an incomplete
certificate chain, and chiaki-ng's repair for that needs a CA bundle path that Homebrew's libcurl does not
report. `patches/chiaki-ng-default-ca-file.patch` fixes it. Failure paths other than that one (console off,
blocked by a router) are implemented with specific messages but were not observed, so they are untested.

### Keyboard as a controller

Real key events were sent to the player window (through macOS accessibility, not the control socket) with the
game on its pause menu: G (d-pad down) moved the highlight from Map to Game
and T (d-pad up) moved it back, each checked on a capture. With C (L3) held and the app in front, the mixer
reported `l3`; when Finder was brought to the front the button was released within the 1 s check interval while
the key was still down. Emergency stop silencing the keyboard, and the keyboard taking over from synthetic
input, are covered by unit tests only. Sticks, triggers, and the remaining keys were not exercised live.

### Frame generation in 3D gameplay, four modes

With the owner's permission the game was unpaused for about 60 s in the mission "Buddy…?" (an in-engine dialogue
scene, camera behind the character, people moving; pictured below), then paused again.

![The gameplay scene used for the camera-pan tests](images/gameplay.png)
 The same
10.6 s right-stick camera pan (0.7 deflection, four passes) ran once per mode (`scripts/live-compare.sh … right`).
"Buffer only" keeps the jitter buffer and the pacing of new pictures but generates nothing, to separate the
buffer's effect from generation's.

| | Off | Buffer only | On, smooth | On, responsive |
|---|---|---|---|---|
| Stream frames received / s | 59.7 | 59.8 | 58.8 | 58.5 |
| New pictures / s (detected) | 30.4 | 33.6 | 30.2 | 29.5 |
| Generated frames / s | 0 | 0 | 26.3 | 26.7 |
| Submitted = confirmed on display / s | 47.9 | 31.2 | 54.4 | 53.6 |
| of which generated | 0 | 0 | 24.4 | 24.1 |
| Display interval p50 / p95 / p99 / max (ms) | 16.7 / 58.3 / 66.7 / 100.0 | 33.3 / 66.7 / 83.3 / 175.0 | 16.7 / 25.0 / 58.3 / 141.7 | 16.7 / 25.0 / 58.3 / 233.3 |
| Intervals off the mode's own median | 314 of 511 (61%) | 173 of 332 (52%) | 71 of 580 (12%) | 89 of 571 (16%) |
| Generated late / skipped | 0 / 0 | 0 / 0 | 22 / 15 | 32 / 11 |
| Dropped late / queue overflow | 127 / 0 | 27 / 0 | 22 / 0 | 28 / 0 |
| Frames lost on network / decode errors | 0 / 0 | 0 / 0 | 6 / 0 | 6 / 0 |
| Generation time p50 / p95 (ms) | – | – | 13.8 / 15.9 | 13.5 / 15.6 |
| Arrival jitter of new pictures p50 / p95 (ms) | not measured | 10.5 / 56.6 | 11.2 / 62.6 | 10.2 / 52.6 |
| Pacer delay target (ms) | 0 | 52.0 | 86.1 | 66.3 |
| Software delay, arrival to display, p50 / p95 (ms) | 30.8 / 37.3 | 43.5 / 53.0 | 77.6 / 96.3 | 65.1 / 75.1 |

What this shows, for one pass per mode on an uneven connection:

- **The buffer alone does not give smooth motion.** It showed 31 pictures a second at a 33.3 ms median with half of
  the intervals off that step, for 13 ms more delay than pass-through. Part of that unevenness is probably the
  detector reading some repeats as new pictures in this scene (33.6 detected against a true 30); that was not isolated.
- **Generation is what brings the display to a 16.7 ms step**: 54 frames a second, 24 of them generated, p95 25 ms,
  12% of intervals off cadence, against 61% with everything off.
- **Generation costs 34 ms on top of the buffer** in smooth pacing (77.6 against 43.5 ms) and 47 ms against
  pass-through. Responsive pacing was 12 ms quicker here with slightly more uneven intervals.
- Arrival jitter over the internet reached 53 to 63 ms at p95, more than the 25 ms the smooth buffer covers, which is
  why 12% of intervals are still off cadence. On the LAN the same mode had 5% off cadence on the map.
- Audio: 13 underruns and 14 hard resyncs had accumulated since connecting, about two minutes; audio/video sync
  was not measured directly.

The scene's own motion continued during all four passes, so the content is similar but not identical between modes.
The network round trip (36 to 44 ms) is additional to the software delay; end-to-end controller-to-display
latency was not measured.

## Optimization pass (21 November 2026)

Three things were changed after profiling the path from "frame leaves libchiaki" to "frame on the display".
Everything else was measured and left alone, and the reasons are listed.

### What changed

1. **The GPU is kept awake just before each generation job.** The interpolation model takes 9.8 ms per 1080p
   frame when jobs run back to back, but 17.5 ms at the real rhythm of one job per 33 ms, because the GPU
   clocks down in the gaps (`fgbench timing`). A thread now does trivial GPU work (mipmaps of a 512x512
   texture) from 12 ms before each expected job until the job starts. In the app a job takes 10.0 ms median
   instead of 17.2 ms, and the delay budget shrinks with it. Cost: whole-system power on the fixture rose from
   5.6 W to 10.8 W (battery controller reading, coarse), while CPU use fell from 24% to 20% of one core because
   the model finishes sooner. This is the "Generation speed" setting: Fast (default), Fastest (spin the whole
   time: no faster on a steady stream, more power), Power saving (the old behaviour).
2. **The frame is chosen later in each refresh.** The display link fires 25 ms before the refresh it announces
   plus two; the compositor needs the frame about 19.8 ms before. The presenter now sleeps half a refresh
   (4.2 ms at 120 Hz) before choosing, so each refresh shows a frame that is up to 5 ms fresher. If more than
   1% of frames land a refresh late the wait steps down by itself. Live, waits of 0.7 and 0.8 of a refresh
   triggered that step-down and gave more uneven intervals with no lower delay, so 0.5 stays.
3. **Timing is split in the diagnostics**: input preparation against model time, commit to display, GPU render.

### Before and after, same fixture (offline, 30-in-60 stream, built-in 120 Hz display, 30 s each)

| | Shown / s | Interval p50 / p95 (ms) | Off cadence | Software delay p50 / p95 (ms) | Generation p50 / p95 (ms) |
|---|---|---|---|---|---|
| Before (power saving, choose at once) | 60 | 16.7 / 16.7 | 5 of 1200 | 65.8 / 67.0 | 17.5 / 18.3 |
| After (defaults) | 60 | 16.7 / 16.7 | 4 of 1200 | 49.3 / 49.4 | 10.0 / 10.6 |

Other fixtures with the new defaults: cuts 15 of 1200 off cadence, delay 50.6 / 50.7; native 60 FPS 0 of 1200,
delay 30.3 / 32.2; the irregular stream is unchanged in character (169 of 1200 off cadence, 77 generated late).

### Before and after, live over the internet (GTA VI in-game map, left-stick pan, two passes of 10 s per row)

Route: internet through PlayStation Network, Mac on Wi-Fi in another house, round trip 33 ms, no frames lost,
arrival jitter 7 ms median and 18 ms p95. The map is flat 2D motion; it is not 3D gameplay.

| Configuration | Shown / s | Interval p50 / p95 (ms) | Off cadence | Software delay p50 / p95 (ms) | Generation p50 / p95 (ms) | CPU (% of one core) |
|---|---|---|---|---|---|---|
| Generation on, smooth, before | 60, 60 | 16.7 / 16.7 | 13 of 562, 23 of 554 | 71.8 / 81.5, 73.3 / 88.0 | 17.1 / 18.3 | 27 |
| **Generation on, smooth, after (default)** | 60, 59 | 16.7 / 16.7 | 9 of 564, 12 of 562 | 62.7 / 76.0, 64.8 / 71.6 | 10.2 / 13.0 | 22 |
| Generation on, smooth, fastest | 60, 60 | 16.7 / 16.7 | 11 of 553, 8 of 567 | 66.5 / 77.5, 60.0 / 67.1 | 9.9 / 11.9 | 27 to 31 |
| Generation on, responsive, after | 60, 59 | 16.7 / 16.7 | 12 of 560, 17 of 561 | 57.8 / 67.0, 60.4 / 68.1 | 10.5 / 15.6 | 21 |
| Off, before | 47, 48 | 25.0 / 33.3 | 350 of 508, 322 of 493 | 30.8 / 34.6, 30.8 / 34.5 | none | 20 |
| Off, after | 51, 43 | 25.0 / 33.3 | 338 of 516, 319 of 483 | 25.2 / 29.6, 25.1 / 29.5 | none | 20 |
| Buffer only (no generation), after | 30, 30 | 33.3 / 41.7 | 99 of 320, 39 of 287 | 29.6 / 38.6, 28.3 / 34.1 | none | 20 |

Live, the default is about 9 ms lower in delay at the median than before with pacing no worse. The live gain is
smaller than on the fixture because the jitter allowance (up to 25 ms in smooth pacing) moves with the network.
Power readings during 10 s live runs were too coarse to use; the power figures above are from 120 s fixture runs.
Raw files: `evidence/remote/optimization/`.

### Measured and left alone

- **Presenting immediately, or aiming one refresh ahead**: 40% of intervals off cadence, or every frame a
  refresh late. Rejected earlier; re-checked.
- **Handing the drawable over later or earlier than 1.3 refreshes before its target**: 6 to 14 ms more delay.
- **Full screen**: no shorter commit-to-display time than windowed (24.9 ms against 24.9 ms), so there is no
  direct-to-display gain to collect on this Mac.
- **Frame copies**: there are none to remove at 1080p. The decoder's NV12 surface goes to the model and to the
  display shader as it is; colour conversion happens once, in the fragment shader. Copies happen only when
  inference resolution is reduced.
- **Jitter allowance**: it already follows measured delivery (95th percentile of the last 1.5 s in smooth
  pacing, median in responsive), capped at 25 ms and 8 ms.
- **A second "warm-up" model run before each job**: 12 ms instead of 10 ms and more GPU work than the blits.
- **Generating at the exact time position when the game skips pictures** (two thirds instead of halfway when a
  picture is held for three stream frames): the model takes 30 ms instead of 10 ms for any position other than
  halfway, which made more frames late (95 against 77 on the irregular fixture). Reverted.

### Floors

- **16.7 ms for generation itself is physical.** A frame between two pictures cannot be made before the second
  picture arrives, and it has to be shown before that second picture, so the second picture waits one output
  frame. Only extrapolation avoids this, and the system's interpolator does not offer it.
- **About 19.8 ms from commit to display** belongs to the macOS compositor on this display. 17.7 ms was reached
  with a later choice, but not reliably.
- **10 ms model time per 1080p frame** is the model's own speed on this GPU once it is awake.

What remains in the default delay at the fixture (49 ms): 16.7 ms hold, 10 to 12 ms for generation with its
margin, 19.8 ms compositor lead, 1 to 2 ms decode and classification.

## Failure messages, latency, 120 FPS output, scaling (21 November 2026)

### Internet failure messages

The console's settings were not touched. Each case was provoked from the Mac and the message read from the app.

| Case | How it was provoked | Result |
|---|---|---|
| PlayStation Network refuses the session | Real: the session was requested for a console ID that does not exist (`FG_TEST_UNREACHABLE_CONSOLE=1`) | Sony answered at once with an error. The old text blamed this Mac's internet connection; it now says PlayStation Network would not start a session with the console and suggests pairing again. |
| Console never answers (switched off, or no network in rest mode) | Injected: the step that waits for the console returns a timeout without contacting it (`FG_TEST_CONSOLE_SILENT=1`) | "PlayStation Network accepted the request, but PS5-… did not answer within 30 seconds…", with the rest-mode settings to check. |
| Router blocks the direct path | Injected after the console had really answered: the hole-punching step returns "unreachable" (`FG_TEST_BLOCK_PATH=1`) | One automatic retry with port guessing, then "…is on and answered through PlayStation Network, but no direct path could be opened…". This found a bug: when the retry itself got no answer, the app reported the console as switched off. Fixed. |

A truly switched-off console and a truly blocking router were not available, so the last two rows prove the
message path and not Sony's behaviour in those states. A normal connection was made after each test.

### Input to picture (internet route)

`scripts/latency.sh` deflects the left stick on the in-game map, which is perfectly still until then (0 of 240
stream frames differed), and times two moments against the instant the input was handed to the session:
the first stream frame with a different picture leaving libchiaki, and that frame confirmed on the display.
24 samples per mode, round trip 27 ms.

| Mode | Input → changed frame received, p50 / p90 (ms) | Input → changed frame on display, p50 / p90 (ms) | Player's share at p50 (ms) |
|---|---|---|---|
| Generation on, smooth | 267 / 290 | 337 / 361 | 71 |
| Generation on, responsive | 273 / 282 | 332 / 342 | 59 |
| Generation off | 276 / 287 | 300 / 313 | 24 |

It includes: the 4 ms input tick, the uplink, the game's own response on the map screen (unknown, and probably
slower than in gameplay), capture and encoding on the PS5, the downlink, decoding, this player's delay, and the
compositor. It excludes a physical controller and its Bluetooth link, and the panel's response after the
compositor's timestamp. About 270 ms passes before the changed frame reaches the Mac, in every mode; that part is
the game, the console and the network, and nothing in this player can shorten it. Raw samples:
`evidence/remote/latency/`.

### 120 FPS output

On a 120 Hz display the player can present on every refresh. A 30 FPS game then gets three generated frames per
picture (at one quarter, half and three quarters of the way); a 60 FPS game gets one.

Offline, three of every four frames of true 120 FPS motion were withheld and regenerated (`fgbench quality4`):

| Motion between sources | Inference size | Generated at ¼ / ½ / ¾ (dB) | Showing the previous picture instead (dB) |
|---|---|---|---|
| 16 px | 1920x1080 | 33.3 / 35.1 / 34.3 | 23.1 / 20.4 / 19.2 |
| 16 px | 1280x720 | 29.9 / 29.8 / 30.0 | same |
| 48 px | 1920x1080 | 31.9 / 33.4 / 33.4 | 19.4 / 20.2 / 17.8 |
| 48 px | 1280x720 | 29.1 / 28.9 / 29.4 | same |

Through the whole player (fixture, built-in 120 Hz display): 120 frames per second confirmed, interval 8.3 / 8.3 ms
(p50 / p95), 2 of 1200 off cadence, three frames generated in 29.9 ms, software delay 80.9 ms against 49 to 51 ms
at 60 FPS output. A true 60 FPS stream doubled to 120: 2 of 1200 off cadence, delay 45.8 ms.

Live over the internet (map pan, two passes of 10 s):

| Configuration | Shown / s | Interval p50 / p95 (ms) | Off cadence | Software delay p50 / p95 (ms) | Generation p50 (ms) |
|---|---|---|---|---|---|
| 60 FPS output (default) | 60, 60 | 16.7 / 16.7 | 6 of 564, 11 of 564 | 59.6 / 80.0, 62.6 / 70.7 | 10.1 |
| 120 FPS, full-resolution inference | 120, 120 | 8.3 / 8.3 | 32 of 1074, 31 of 1078 | 90.9 / 96.9, 90.6 / 97.8 | 29.8 |
| 120 FPS, 2/3 inference | 119, 119 | 8.3 / 8.3 | 14 of 1111, 11 of 1109 | 76.4 / 86.7, 83.0 / 96.8 | 14.5 to 15.7 |
| 120 FPS, full, responsive pacing | 105, 103 | 8.3 / 16.7 | 84 of 1022, 73 of 1048 | 85.4 / 94.5, 86.3 / 94.4 | 29.8 |

120 FPS holds its cadence, so it is offered, as an option that is off by default: it costs about 30 ms more delay
live at full resolution (the three frames take 30 ms to generate and the picture waits three output frames
instead of one), and the GPU is busy 90% of the time. With 2/3 inference the delay cost is about 17 ms and pacing is
more even, for about 4 dB less accurate generated frames. Responsive pacing does not suit 120 FPS at full resolution.

### Scaling the picture to the window

The 1080p stream is enlarged about 1.6 times on the built-in display. Candidates were compared by halving two
captured 1080p game frames and scaling them back (`fgbench upscale`), which has a true picture to compare with;
it stands in for the real case, which has none.

| Method | Gameplay frame (dB) | Menu frame (dB) | Time per frame |
|---|---|---|---|
| Bilinear (what the player did) | 28.86 | 32.94 | 0.2 ms GPU |
| Lanczos | 30.02 | 34.17 | 0.2 to 0.5 ms GPU |
| MetalFX spatial | 29.70 | 33.89 | 0.3 ms GPU |
| VideoToolbox low-latency super resolution | 29.33 | 33.69 | 1.7 ms |

VideoToolbox super resolution cannot be used on this stream at all: it accepts 960x540 but reports no supported
scale factor for 1920x1080 input. Lanczos was the closest to the true picture and is now the default ("Scaling:
Sharp"); in the player it costs 0.83 ms of GPU time per frame against 0.14 ms, with delay and cadence unchanged
(3 of 1200 off cadence either way). It adds no detail that is not in the stream.

Bilinear, then Lanczos, on the same crop of a halved gameplay frame:

![Bilinear](images/scaling-bilinear.png) ![Lanczos](images/scaling-lanczos.png)

### Every option, on and off

Each option was measured against the default on a live internet session; the tables are in
[BENCHMARKS.md](BENCHMARKS.md). Generation, pacing, output rate, inference size and generation speed were run as
a matrix on the map and again in 3D gameplay (off, smooth, responsive, 120 FPS). Every stream setting the app
offers (two codecs, three resolutions, two rates, four bitrates, varied one at a time from the default, plus
HEVC at 25 Mbit/s) was connected and measured.

That run found a fault in repeat detection. H.264 repeats of a still picture are nearly bit-identical, but HEVC
(and H.264 at 540p or 10 Mbit/s) keeps refining a repeated picture, so repeats score 0.2 to 1.2 instead of 0, and
the frames where motion starts fill the space up to the 20 to 30 of new pictures. The detector looked for one
wide gap in the scores, found none, and treated most repeats as new pictures: 3 to 22 generated frames per second
instead of 30. It now also accepts two well-separated groups with stragglers between them. After the fix all
those settings generate 30 frames per second; the five offline fixtures classify exactly as before (0 new
pictures read as repeats, 3 to 4 repeats read as new at stream start), and two unit tests cover both cases.

No option beat the defaults on its own terms without a cost, so none was removed; each is labelled with its cost
in Diagnostics and in the README.

## Keyboard focus, sustained run (21 November 2026)

### Keyboard input only while the player is in front

A key pressed with another app in front had reached the console in one test. The cause was that key events delivered
straight to the player's process make AppKit report the app as active with a key window even when another app is
frontmost. The keyboard now requires all of: streaming, app active, app frontmost according to the workspace, the
player window key, no sheet open, and no text field being edited. Every held key is released when any of these stops
being true, and a timer re-checks held keys against real focus. Unit tests cover the gate (`KeyboardGateTests`).
Checked live: with Finder in front, a key delivered to the player was logged as `app_frontmost false, used false` and
no button reached the console; with the player in front the same key was used. `fgctl raw '{"cmd":"key_log"}'` shows
the log.

### Thirty-minute run

See "Sustained run" in [BENCHMARKS.md](BENCHMARKS.md): no drift in generation time or delay, thermal state nominal
throughout. A first attempt was discarded because the pan drifted off the map after three minutes; it exposed a bug
where resetting statistics also reset the target delay, which shrank the audio buffer and caused dropouts. The reset
now keeps the target delay, the jitter margin and the scaling mode.

### Generation speed follows the power source

With no stored choice the player uses Fast on the power adapter and Power saving on battery, and says so in
`fgctl status` (`on_battery`, `generation_speed_automatic`). Checked on the test stream by forcing the battery state
(`FG_TEST_ON_BATTERY=1`). Not checked on a real battery run.

### Driving

Quit Mission was selected with the owner's permission and a script drove along the satnav route. It kept the lane for
about two minutes and then hit a truck at a junction, which brought a one-star wanted level; the run was stopped and
the game paused. Only a two-minute sample came out of it (BENCHMARKS.md). `fgctl raw '{"cmd":"pixels",...}'` (a small
RGB grid of any region of the newest frame) and `scripts/fgsock.py` were added for that script.

## Not done, and limits

- **Keyboard focus**: keys are meant to count only while the player window is in front, and a held key was seen
  to release when another app came forward. But one key event delivered by an automation tool while Finder was
  in front was still registered. Whether real key presses can leak this way was not established.


- **The physical controller** was not tested: none was connected to the Mac on either day.
- **3D gameplay** was measured once, over the internet, in a dialogue scene with scripted camera pans. Fast
  action, driving, and free-roam movement were not. On the LAN, generation was measured on the in-game map only.
- **Internet failure paths** (console off, router blocking the direct path, port guessing) were not observed.
- **Keyboard**: the mouse is not used, sticks are full deflection only, and bindings cannot be changed in the app.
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
