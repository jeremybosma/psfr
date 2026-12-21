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
  between the two settings, not from a live battery run.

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

## Controller input to picture (home network)

22 November, Mac on Wi-Fi (5 GHz, 160 MHz channel, signal -66 dBm, transmit rate 864 Mbit/s), console on the same
network, round trip 3.5 ms once settled (15.5 ms was read on the first connection, with arrival jitter p95 65 ms; later
connections showed p95 between 0 and 12 ms). A synthetic stick deflection timed to the first changed frame, as above.

On the PS5's own control centre, which answers a stick at once, generation off, 1080p60 H.264 unless stated:

| Stream | Samples | Input → changed frame received, p50 / p90 (ms) | Input → changed frame on display, p50 / p90 (ms) |
|---|---|---|---|
| 1080p60 H.264, first connection | 30 | 128 / 192 | 158 / 221 |
| 1080p60 H.264, later connection | 15 | 123 / 132 | 155 / 162 |
| 720p60 H.264 | 14 | 122 / 138 | 153 / 162 |
| 1080p60 HEVC | 25 | 125 / 165 | 158 / 196 |

With generation on (first connection, the jittery one): smooth 127 received and 200 on display (18 samples), responsive
120 and 177 (13 samples). The background of that screen moves, so many attempts were rejected; treat the generation-on
rows as rough.

On GTA VI's pause menu the same deflection took 252 ms to reach the Mac and 279 ms to reach the display with
generation off, from only 5 accepted samples.

What this says: about 120 ms passes inside the console and Remote Play before any picture can arrive, whatever the
resolution or codec, and this game's menu adds about as much again. PSFR then adds about 30 ms with generation off
(decode, waiting for the refresh, the compositor) and about 75 ms with generation on. Input in live gameplay was measured
the next day with a different method (next section). No other client was measured on this console, so whether
libchiaki's 120 ms matches Sony's own app is not known.

A physical controller's path inside PSFR was checked separately: work queued on the main thread waited 0.004 ms at the
median and 17 ms at the 99th percentile (40 ms at worst) while streaming, and controller state is forwarded within
4 ms. Controller events now arrive on their own queue and are forwarded at once.

## Camera in gameplay, and where the home network stalls

23 November, about 03:30 local time, same Mac and network, GTA VI with the character standing in a room. A synthetic
right-stick deflection (0.9 for 150 ms) timed to the first new picture that differs at least three times more than the
pictures before it did, so the picture does not have to be still. The game renders 30 new pictures a second, so the
figure to "received" moves in 33 ms steps and its median shifts between batches (184 to 238 ms) whatever the mode;
compare modes by the delay PSFR adds, which is measured within each sample.

Stick to the first reacting picture reaching the Mac, all 259 samples pooled: 181 / 216 / 247 ms at p10 / p50 / p90.

| Mode | Samples | PSFR adds, p50 / p90 (ms) | Stick → display, p50 / p90 (ms) | Buffer target (ms) |
|---|---|---|---|---|
| Generation off | 38 + 44 | 30 / 34 and 28 / 33 | 213 / 245 and 265 / 276 | none |
| 60 smooth | 44 | 38 / 49 | 251 / 279 | 75 |
| 60 responsive | 44 | 38 / 41 | 272 / 281 | 57 |
| 120 smooth | 45 | 60 / 64 | 274 / 305 | 96 |
| 120 responsive | 44 | 60 / 64 | 298 / 326 | 87 |

With generation on, the first picture that shows the stick's effect is a generated one, shown one output frame before
the real picture it leads to, which is why 60 FPS generation adds only about 8 ms over off at this hour (arrival
jitter p95 7 to 40 ms). The real picture follows at the buffer target. Presenting one refresh earlier
(`present-ahead 1`) left generation off unchanged (31 against 31 ms, 30 samples each) and took 6 ms off responsive
(35 against 41 ms) while uneven frame intervals rose from 46 to 492 of 1,200, so it was not adopted. Commit to display
stayed at 24.7 to 24.9 ms in every mode, three refreshes of the 120 Hz panel, in a window.

The stream stalls on this network. Timing every packet inside libchiaki's receive loop for three minutes, with a
10 Hz ping to the console and the Wi-Fi counters alongside:

- 56 gaps of more than 25 ms in which no packet at all arrived, audio included; the receive thread was never busy
  for more than 15 ms. After each gap the frames sent meanwhile land within a few milliseconds of each other, so the
  console kept sending and the packets waited in transit.
- Two episodes of about two seconds, 74 s apart, held gaps of 100 to 500 ms; in the same seconds pings to the console
  took 300 to 840 ms (p50 4.4 ms, p99 450 ms over 1,769 pings). 36 of the 43 slow pings fell inside a gap.
- The Mac's transmit rate sat near 100 Mbit/s for most of the run against 864 Mbit/s at rest, with 12 to 15% of sent
  frames retransmitted, the channel busy 25 to 36% of the time and about 160 beacons from neighbouring networks every
  five seconds, while the receive rate stayed at 1,297 Mbit/s. No scan or channel change was logged in either episode.
  The 160 MHz channel is number 60, shared with radar.
- In the evening the same link was worse: 18 stalls in 18 s of driving, arrival jitter p95 70 ms, buffer target 68 to
  80 ms, 37 timeline resets and 147 failed generations in 3.5 minutes. Motion between new pictures in that drive was
  0.3 at the median and 2.9 at the 99th percentile against scene-cut thresholds of 14 and more: fast driving does not
  trip the cut detector (4 cuts in that session).

The console is on Wi-Fi too, so every packet crosses the air twice, console to access point and access point to Mac,
and both hops compete for the same channel. A cable to either end removes one of them.

AWDL (the Mac's AirDrop and AirPlay interface) is not the main cause. One continuous capture on the game's pause menu
on 23 November, four minutes with awdl0 up and then four with it held down (confirmed inactive throughout):

| | awdl0 up | awdl0 down |
|---|---|---|
| Gaps over 25 ms per minute (by minute) | 59 (51, 47, 77, 58) | 51 (70, 34, 55, 49) |
| Gaps over 100 ms per minute (by minute) | 3.4 (5, 2, 0, 7) | 1.5 (2, 0, 1, 3) |
| Longest gap (ms) | 335 | 159 |
| Ping to the console p50 / p99 / max (ms) | 10.7 / 178 / 858 | 10.5 / 103 / 338 |
| Sent frames retransmitted | 22% | 26% |
| Time with transmit rate under 300 Mbit/s | 78% | 81% |
| Arrival jitter p95, median of readings (ms) | 11.2 | 11.6 |
| Buffer target, median (ms) | 62 | 61 |

Short gaps, jitter, retransmits and the buffer target did not move, and minutes differ from each other more than the
phases do. The long gaps were fewer with awdl0 down (6 against 14), which one run of this length cannot separate from
ordinary variation; alternating phases would be needed to say whether AWDL adds to them.

The AWDL question is closed there: not the cause of the frequent gaps, possibly a minor effect on the longest ones,
not tested further.

The app now counts these stalls itself, from frame arrivals: a frame more than 25 ms late is a stall, more than
100 ms a long one. Replaying the recorded arrivals, per minute: 8 to 11 stalls on the night link outside its two
hangs and 5 to 8 long ones inside them; 18 to 35 stalls (one minute of 7) on the daytime link; 18 in the 18 seconds of
evening driving. The player calls the link poor at 20 stalls or 3 long stalls in the last minute and calm again
below 10 with no long one, shows a notice over the picture while it is poor, and lists the counts and the Mac's
Wi-Fi channel, signal and rate under Diagnostics > Network. The tests replay the three recordings.

Changed on 21 December 2026: the count was too strict on 30 FPS games. Their new pictures are large and their repeats
tiny, so frames arrive about 8 and 25 ms apart on a perfect link, and a new picture was called a stall after 17 ms of real
delay instead of 25. The counter now learns the usual interval of every second frame. With new pictures 12 ms behind and
4 ms of random delay, both simulated, false stalls went from 32 to 2 a minute. The three recordings are judged as
before: 93, 29 and 16 stalls against 86, 28 and 18, and poor for the same share of the time.

Stream settings do not change the stall rate. Four profiles, alternated twice, three minutes each on the game's pause
menu, stalls per minute as the app counts them:

| Profile | Round 1, by minute | Round 2, by minute | Frames lost |
|---|---|---|---|
| 1080p, 15 Mbit/s, H.264 | 111, 33, 69 | 13, 10, 12 | 0 |
| 1080p, 6 Mbit/s, H.264 | 41, 11, 2 | 16, 23, 2 | 0 |
| 720p, 6 Mbit/s, H.264 | 7, 8, 65 | 11, 4, 5 | 0 |
| 1080p, 6 Mbit/s, HEVC | 26, 20, 36 | 2, 13, 11 | 0 |

One profile's minutes range from 2 to 111, more than any difference between profiles, and with a slowly turning
camera the stream carried about 2.5 Mbit/s whatever the cap. No automatic step-down was built. The notice over the
picture appeared in the live session at 21 stalls in a minute and cleared on calm stretches.

What did help is in [VEYRA.md](VEYRA.md): libchiaki's receive buffer was 100 KB, so the burst after a stall overflowed
it. With 4 MB, packets dropped at the socket went from 120, 12 and 7 per two minutes to 0, 0 and 0, and lost frames
from 36, 3 and 1 to none. The stalls remain; the lost frames and the keyframe waits that followed them do not.

Full screen does not shorten commit to display: 20.8 ms against 20.7 ms in a window, on the 120 Hz panel.

Not settled: how another client behaves on the same link. Jeremy's own comparison with Sony's app ("similar if not
the same") is the only one; a measured baseline was not pursued.

Defaults after these runs: 60 FPS output with smooth pacing, 1080p at 15 Mbit/s H.264, and the 4 MB receive buffer
always. Nothing switches automatically on a poor link, because no setting measured here stalls less on one: 120 FPS
output costs 22 ms more than 60, responsive pacing adds the same delay as smooth at 60, and a deeper buffer (60 ms
against 25 ms, two alternated pairs) left failed generations at 48 and 21 against 19 and 47 while adding 3 to 4 ms.
The app's part on a poor link is the notice. Since 21 December it also offers 15 Mbit/s for the next session when the stream asks for
more. That is a suggestion, not a measured gain: nothing above tested 25 or 35 Mbit/s on a link that stalls.

Closing run on the final build: 10.5 minutes connected with generation on while the link stalled about 108 times a
minute (1,128 stalls). The app stayed up, software delay held between 69 and 77 ms and the queue at 3 or fewer, no
frames were lost or left unrebuilt, no decode errors, audio kept arriving with 24 underruns and 18 resyncs, 119
generations were skipped out of about 16,800. The keyboard, the control socket and Diagnostics > Network were checked
in the same session.
Keeping generation history through a late picture cut timeline resets from 6 to 2 in 150 s but failed generations
did not fall (61 with 8 long gaps against 28 with 5). Two more alternated pairs agreed (23 and 55 against 17 and 23),
so it was dropped.

## Responsive pacing on a 60 Hz display (replay)

21 December 2026, M5 MacBook Pro. Every live figure above was taken on a 120 Hz display. On a 60 Hz one, Responsive lost
generated frames even on a perfectly steady stream. A frame could be asked for up to half a refresh before its target,
8 ms at 60 Hz, which is sooner than Responsive's delay budget promises it. At 120 Hz a frame that is not finished goes out one
refresh later. At 60 Hz every refresh already has its frame, so it was dropped. The PS5 sends 59.94 frames a second, so
the stream drifts in and out of the bad alignment about every 17 s. Responsive now asks at most 2 ms early when every
refresh needs a frame. Smooth pacing is unchanged.

A replay, not live play: a 30 FPS game in a 60 FPS stream goes through the real pipeline in real time with real frame generation,
against a simulated display. Each run is 24 s with the first 3 s left out. "Worst second" is the fewest frames shown in any one second.

| 60 Hz display, 60 FPS output | Smooth: shown, worst second, delay p50 (ms) | Responsive before | Responsive after |
|---|---|---|---|
| Steady arrivals, two runs each | 59.9, 59.9 / 58, 59 / 81, 81 | 57.7, 57.0 / 46, 46 / 76, 73 | 59.4, 59.2 / 56, 55 / 80, 79 |
| Stalls every 0.7 to 1.7 s, long ones every 5 to 10 s | 57.4 / 49 / 89 | 55.0, 55.4 / 47, 47 / 77, 77 | 56.8 / 48 / 81 |
| Recorded evening drive | 56.7 / 44 / 90 | 52.4 / 38 / 73 | 55.2 / 44 / 77 |
| Recorded daytime link | 56.8 / 35 / 83 | 54.1 / 29 / 76 | 56.3 / 31 / 79 |

The price is about 4 ms of Responsive's lower delay on such a display. On an uneven link it still shows fewer frames than
Smooth, as intended. Run it with `PSFR_REPLAY=1 swift test -c release -Xswiftc -enable-testing --filter PacingReplayTests` on
an otherwise idle Mac: a busy one delays the replay itself, which shows as a high "feed late" figure.

Checked live the same night, before 1.0.4: GTA VI in free roam with a steady camera pan, HEVC at 35 Mbit/s over Wi-Fi, on a monitor
switched to 60 Hz. One minute per run, builds alternated.

| Live, 60 Hz display | Shown / s | Dropped late per minute | Delay p50 (ms) |
|---|---|---|---|
| Responsive, 1.0.3 | 55.5, 53.4, 55.7 | 248, 314, 227 | 57, 58, 59 |
| Responsive, 1.0.4 | 58.3, 58.3, 57.2 | 65, 89, 68 | 61, 60, 61 |
| Smooth, 1.0.3 | 57.0, 58.8 | 119, 51 | 66, 62 |
| Smooth, 1.0.4 | 58.6, 56.9, 59.2 | 48, 95, 41 | 62, 65, 70 |

Smooth is the same code in both; its spread is the Wi-Fi link.

A still picture is redrawn about four times a second, because there is nothing new to show. In the replay that reads as 3 to 4
FPS shown and a p99 interval of 266.7 ms, so a low frame rate in the statistics can also mean a menu or a paused game.

## Audio (internet)

Five minutes connected with nothing changed, default settings: 2 dropouts (buffer ran empty), no forced
resynchronisation, 0 video frames lost, longest gap between arriving frames 71 ms. Clock drift was absorbed by
dropping 3,876 and repeating 2,027 single samples out of 14.4 million. Audio is held back to match the video
delay (about 93 ms buffered). The higher counts in earlier runs came from connecting (2 resynchronisations each
time) and from switching modes mid-stream, which moves the audio delay by 40 to 60 ms.

## Earlier results on the home network

Measured on 20 November 2026 with the Mac on the same Wi-Fi as the PS5, before the optimization pass (pause-menu
map only): generation on held 16.7 ms at median and p95 with 5% off cadence; off was 25 ms median with 70% off
cadence; software delay 77 ms against 30 ms. A six-minute run showed no growth in queue depth or delay. Those
numbers are not comparable with the tables above, which use a different network and the optimized player.

## Not measured

- A physical controller's timing. A DualSense was used through PSFR on 22 November and worked, but the controller-lag
  figure has no samples from that session; see [CONTROLLER_TEST.md](CONTROLLER_TEST.md).
- Latency with a camera pointed at the screen. All timings are software timestamps up to the compositor.
- GPU utilisation, and power during live play (the live runs were too short for the battery controller's reading).
- Fast action and sustained driving (two minutes only), stream bitrate at driving speed, picture quality of generated
  frames at driving speed, running on battery, and any game other than GTA VI.
- A wired console or Mac. Every home figure has both ends on Wi-Fi.
- A console that is really switched off and a router that really blocks the connection (messages were checked by
  injecting those failures).
