# What Veyra does, and what carries over

[Veyra](https://github.com/Likely7/Veyra-NRVideo) is a Windows player (GPL-3.0, Qt/QML, Direct3D 12) that
takes video from capture cards, screen capture, files, and game streams (PS5 Remote Play through a patched
Chiaki, Xbox, Moonlight) and applies super resolution, noise reduction, HDR conversion, and frame generation.
This was read from its README, release notes for 2.0.8 and 2.2.0 (20 November 2026), pull request 156, and
issue 126 on 21 November 2026. Its source was not built or run: there is no Windows machine or NVIDIA GPU here.
"Stated" below means their release notes say so; nothing of theirs was measured by us.

## What they do (stated)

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
| chiaki-ng fixes for stuck buttons in rapid combinations | Worth checking against the pinned chiaki-ng 1.10.1 when a physical controller is tested. |
| Variable refresh rate | The built-in display runs at a fixed 120 Hz for this layer; not pursued. |

## What does not carry over

DLSS frame generation, DLSS 5 enhancement, RTX Video Super Resolution and HDR, NVIDIA optical flow, XeSS, FSR,
and the RX 7000 network are vendor runtimes for Windows GPUs. None runs on Apple silicon. The capture-card path
needs hardware this setup does not have. On a Mac the available pieces are VideoToolbox frame interpolation and
super resolution, and MetalFX scaling.
