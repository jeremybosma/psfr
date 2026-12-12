# What Veyra does, and what carries over

[Veyra](https://github.com/Likely7/Veyra-NRVideo) is a Windows player (GPL-3.0, Qt/QML, Direct3D 12) that
takes video from capture cards, screen capture, files, and game streams (PS5 Remote Play through a patched
Chiaki, Xbox, Moonlight) and applies super resolution, noise reduction, HDR conversion, and frame generation.
This was read from its README, release notes for 2.0.8 and 2.2.0 (20 November 2026), pull request 156, and
issue 126 on 21 November 2026. Its source was not built or run: there is no Windows machine or NVIDIA GPU here.
"Stated" below means their release notes say so; nothing of theirs was measured by us.

## Follow-up through 2.2.5 (12 December 2026)

The [release index](https://github.com/Likely7/Veyra-NRVideo/releases) and
[tags](https://github.com/Likely7/Veyra-NRVideo/tags) show five updates since 2.2.0, each with a matching
`-sources` release and no pre-releases. The 23 November source snapshot, `c6633121`, was three documentation
commits after 2.2.0. At review time `main` matched 2.2.5 (`4be50a12`). These are source comparisons, not a
Windows benchmark.

| Release | What matters here |
|---|---|
| [2.2.1 · 24 Nov](https://github.com/Likely7/Veyra-NRVideo/releases/tag/v2.2.1) | A separate 4 MiB receive buffer, already in PSFR. The decoder pool fix was for FFmpeg/D3D12, not VideoToolbox. |
| [2.2.2 · 28 Nov](https://github.com/Likely7/Veyra-NRVideo/releases/tag/v2.2.2) | Decode wakeups and startup audio sync. PSFR already gets callbacks, not a polled mailbox, and buffers audio against the playout delay rather than the age of the first displayed frame. |
| [2.2.3 · 2 Dec](https://github.com/Likely7/Veyra-NRVideo/releases/tag/v2.2.3) | Variable frame intervals and a 4 ms controller timer. PSFR uses stream position, forwards physical changes immediately and ticks every 4 ms while active. |
| [2.2.4 · 5 Dec](https://github.com/Likely7/Veyra-NRVideo/releases/tag/v2.2.4) | Fixed-refresh pacing and scanout statistics. PSFR chooses on display ticks and counts Metal-confirmed presentations. A 60 FPS stream on a simulated 120 Hz grid did not alternate three and one refreshes per frame. |
| [2.2.5 · 7 Dec](https://github.com/Likely7/Veyra-NRVideo/releases/tag/v2.2.5) | Optional extra interpolation for 50 ms capture gaps, plus a PS5 display restriction crash. The latter also affected PSFR. |

**Two fixes.** A late interpolation could arrive after the presenter had already selected the newer real picture.
Sorting the remaining queue cannot fix that. PSFR now discards generated frames at or behind the last selected
deadline and counts them as late drops. No extra hold is added. Separately, chiaki-ng v1.10.1
[calls the display callback unconditionally](https://github.com/chiaki-ng/chiaki-ng/blob/f30da0aaeb96fc0026cc03683153f682352e7d7c/lib/src/ctrl.c#L1036-L1063)
when the console restricts or restores video, and [also during setup](https://github.com/chiaki-ng/chiaki-ng/blob/f30da0aaeb96fc0026cc03683153f682352e7d7c/lib/src/ctrl.c#L1521-L1522).
After checking [Veyra's crash fix](https://github.com/Likely7/Veyra-NRVideo/commit/0ed32c8671036c96acda201e81ac51ff8467330e),
PSFR registers its own handler before starting the session. It reports the restriction through the existing log
without changing what the console allows.

**Why not generate two frames on a 50 ms gap?** Veyra's [promotion to 3×](https://github.com/Likely7/Veyra-NRVideo/blob/v2.2.5/src/engine/EngineController.cpp#L4980-L4996)
is for capture-card timing, not PS5 Remote Play. Three stream slots at 60 FPS can mean a game held one picture;
50 ms between arrivals can instead be two slots plus network delay. A lost slot or a cut is not proof of a repeat.
At 1080p on this Mac, two outputs at one-third and two-thirds took 51.0 ms median versus 10.3 ms for one
halfway output (80 warm VideoToolbox calls each, synthetic NV12 buffers, no display). The first of the two
would be due one output slot earlier, not later. PSFR keeps one halfway frame at 60 FPS output.

## What they do (stated in the original review)

- **Frame generation** through vendor runtimes: NVIDIA "VFG" and DLSS frame generation at 2x to 6x, Intel XeSS
  frame generation, AMD FSR, with NVIDIA optical flow as one motion source. A "performance mode" for RTX 50
  cards cut their frame-generation GPU time from 8.1 to 3.3 ms p95 (2.0.8).
- **Duplicate removal ("60→30")** for 30 FPS games delivered in a 60 FPS signal, then 2x generation. This is
  the same idea as this project's cadence detector.
- **Super resolution and enhancement**: RTX Video Super Resolution, "DLSS 5" image enhancement, RTX Video HDR,
  noise reduction. All NVIDIA runtimes.
- **Low-latency presentation** (2.0.8): present submitted right after the GPU work is queued instead of after
  it completes, a bounded display queue, waits moved to before the newest input is read, variable refresh rate.
- **Capture-card picture with Remote Play used only for the controller**, to avoid the stream's compression.

## What 2.2.0 changed (stated)

- Content-aware duplicate removal: when the game falls under 30 FPS, a picture that repeats is skipped and the
  next new picture is kept with its original timestamp, instead of keeping every second sample (pull request
  156: kept 31.0 pictures per second with 2.3 repeats before, 28.7 with none after, in their simulation).
- The wait for a 2x generated frame is scheduled from the real refresh period, leaving a slot for the real frame.
- Optional HUD locking, "pacing repair", and an adaptive generation multiplier.
- Higher-quality scaling to the window (bicubic up, area-weighted down): 44.6 → 46.9 dB against a 1440p reference.
- PS5 stream fixes: expired queued frames, controller cadence under a decode backlog, stuck buttons in fast
  combinations (backported chiaki-ng fixes), SDR dark-level error.
- Installer, signed updates, live subtitle translation, virtual camera. Not relevant here.

Their notes say their timings are software stages and not optical end-to-end latency, and that a real PS5 in
the same scene was not re-tested for this release.

## What carries over to a Mac and a Remote Play stream

| Their technique | Here |
|---|---|
| Duplicate removal before generation | Already done, per frame, from picture content. It does not assume every second frame: a repeated picture is never fed to the model, whatever the rhythm. |
| Skip repeats when the game drops under 30 FPS, keep real timestamps | Already the behaviour: pictures are timed by stream position, and a gap of 3 or 4 stream frames still gets one generated frame. Generating at the exact time position was tried because of their change and rejected: Apple's model takes 30 ms for any position but halfway. |
| Schedule the generated frame against the real refresh period | Already done: frames get display deadlines and the presenter measures the refresh interval. |
| Present without waiting for GPU completion, bounded display queue | Already done: Metal presents at a time, three drawables, six-frame queue with late frames dropped. |
| Keep the GPU from slowing down between frames | Their notes do not mention it. Found here by profiling; worth 7 ms per generated frame on Apple silicon. |
| Performance-mode generation model | No equivalent: Apple ships one low-latency model. Reduced inference resolution is the nearest thing and costs 4 to 7 dB. |
| Multipliers above 2x | Evaluated under 120 FPS output in this project. |
| Better scaling to the window | Evaluated under upscaling in this project. |
| chiaki-ng fixes for stuck buttons in rapid combinations | The pinned chiaki-ng 1.10.1 already repeats the last eight history events and resends the tail. Veyra's additional trigger filtering changes analog response; no such change here. |
| Variable refresh rate | The built-in display runs at a fixed 120 Hz for this layer; not pursued. |

## What does not carry over

DLSS frame generation, DLSS 5 enhancement, RTX Video Super Resolution and HDR, NVIDIA optical flow, XeSS, FSR,
and the RX 7000 network are vendor runtimes for Windows GPUs. None runs on Apple silicon. The capture-card path
needs hardware this setup does not have. On a Mac the available pieces are VideoToolbox frame interpolation and
super resolution, and MetalFX scaling.

## How Veyra, chiaki-ng and Moonlight handle an unsteady network (read from source)

Read on 23 November 2026 for one question: on a network where the stream stops arriving for 25 to 500 ms many times a
minute and then lands in a burst, what do these projects do, and what should PSFR take from them? Veyra's source is
public (github.com/Likely7/Veyra-NRVideo, read at c6633121, after 2.2.0); chiaki-ng is the pinned v1.10.1 in
`vendor/`; Moonlight is moonlight-common-c b4ee1cea and moonlight-qt 2dc63d1f.

None of the three has a jitter buffer for video. All show the newest frame and treat a backlog as something to throw
away. PSFR's adaptive playout delay already does more against late arrival than any of them.

**Veyra at `c6633121`.** Its Chiaki patches at that point were build compatibility, extra frame metadata on the video
callback, and the controller backports. The socket change came in 2.2.1.

- Frame queue (`src/remoteplay/VideoIngress.cpp`): at most 4 encoded frames or 100 ms waiting for the decoder. On
  overflow, age, a gap in the frame index or a lost frame it empties the queue, drops everything until a keyframe and
  asks the console for one, at most every 500 ms. That is the opposite of a jitter buffer.
- The "expired queued frames" fix in 2.2.0 (commit 86383c70) repaired a race in that queue: a frame stamped after the
  reader sampled its clock counted as expired, which flushed the queue and froze the picture for 0.15 to 0.25 s with
  nothing lost. PSFR has no such queue, so there is nothing to fix here.
- "Pacing repair" (`include/veyra/engine/FramePacingRepair.h`) re-times a 30 FPS game that shows its pictures
  unevenly onto an even grid, and restarts on a stall. It is for captured games, not for network lateness.
- Timestamps (`src/remoteplay/Timeline.cpp`): each frame is timed from its index plus a phase that follows the
  earliest arrival in the last second. PSFR's timeline does the same from a 1.5 s window.
- Stream loss: a keyframe request after 1 s without a decoded frame, again at 3 s, a reconnection at 6 s.
- It never changes bitrate or resolution on a bad link. The 1.0.2 notes say "Wired networking is recommended for the
  PC and PS5" and that recovery does not cure Wi-Fi.

**chiaki-ng.** No playout buffer. Error correction, corrupt-frame reports and keyframe requests all answer loss, not
delay. The congestion report sent to the console every 200 ms carries received and lost packet counts and nothing
about delay. Bitrate is fixed when connecting. It sets the stream socket's receive buffer to 102,400 bytes
(`lib/src/takion.c`), the size of the window it advertises to the console.

**Moonlight.** No jitter buffer and no adaptive bitrate. Its "slow connection" warning counts lost frames only (30%
in one three-second window, or 15% in two). It sets a receive buffer of about 2.9 MB on the video socket so that a
pause followed by a burst is not dropped.

What was tried on the home network with both ends on Wi-Fi (two-minute blocks, alternated, a slow camera turn in
GTA VI, generation on, smooth pacing):

| Technique | From | Result | Decision |
|---|---|---|---|
| Receive buffer of 4 MB instead of 100 KB | Moonlight | Packets dropped at the full socket 120, 12, 7 against 0, 0, 0; frames lost 36, 3, 1 against 0, 0, 0; frames that could not be rebuilt 4, 2, 1 against 0, 0, 0 | Adopted (`patches/chiaki-ng-receive-buffer.patch`) |
| Deeper buffer for smooth pacing, cap 60 ms instead of 25 | PSFR's own lever | Uneven frame intervals 3.8% and 3.5% against 3.5% and 3.1%; delay 3 to 4 ms higher | Rejected |
| Keep generation history through a late frame | PSFR's own | Failed generations 23 and 55 against 17 and 23 (earlier run 61 against 28) | Rejected, branch deleted |
| Lower bitrate, 720p, HEVC | chiaki-ng's defaults | Stalls per minute overlap completely between arms (2 to 111 within one arm); the stream carried about 2.5 Mbit/s against caps of 6 and 15 | Rejected; no automatic step-down |
| Decoding off libchiaki's receive thread | Veyra's layout | Decode takes 0.8 ms; in 14 minutes of timing the receive thread was never busy for more than 15 ms; with the larger buffer nothing is dropped while it works | Not needed |
| No keyframe wait after an unrecoverable frame | chiaki-ng's GUI default | With the larger buffer there were no unrecoverable frames left to compare | Not needed |
| Flush-and-keyframe queue, pacing repair | Veyra | They discard or re-time; neither hides a stall | Not applicable |
| Wi-Fi priority marking on the client's sockets | Moonlight | It marks only what the Mac sends; the stalls are in the console-to-Mac direction | Not applicable |
| Stopping the Wi-Fi adapter from scanning | Moonlight, Windows only | The Mac's nearest equivalent, AWDL, was switched off for a test: 51 gaps a minute against 59 | Not the cause |

The stall itself cannot be removed in software: it can only be hidden by buffering as long as the stall lasts, which
costs that much delay, or removed on the network. Veyra's wired recommendation and its capture-card path say the same.
