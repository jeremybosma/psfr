# PS5 Frame Gen

A native macOS player for PS5 Remote Play that generates the missing in-between frames, so a game that
renders 30 frames per second is shown at 60. The game keeps running on the PS5; the Mac receives the
stream, recognises repeated frames, generates intermediate frames with Apple's low-latency frame
interpolation, and presents the result at evenly spaced intervals with audio and controller input.

Built for an Apple silicon Mac on macOS 27. Measured results are in [docs/VALIDATION.md](docs/VALIDATION.md).

## How it is put together

```mermaid
flowchart LR
  ps5[PS5 Remote Play] -->|H.264 / HEVC, Opus| chiaki[libchiaki]
  chiaki --> dec[VideoToolbox hardware decode]
  dec --> cad[Cadence detector]
  cad -->|new pictures| interp[VTLowLatencyFrameInterpolation]
  cad --> pace[Pacer and bounded queue]
  interp --> pace
  pace --> metal[Metal presenter]
  chiaki --> audio[Audio ring buffer]
  pad[Physical controller] --> mixer[Input mixer]
  agent[fgctl / control socket] --> mixer
  mixer -->|ChiakiControllerState| chiaki
```

- **Stream**: libchiaki from chiaki-ng v1.10.1 handles pairing, the session, and controller feedback. The app
  takes the encoded video directly, so there is no second client and no screen capture.
- **Decode**: VideoToolbox, hardware accelerated, into IOSurface-backed NV12 buffers that the interpolator
  and Metal share without copies.
- **Cadence**: every frame is compared with the previous one on a subsampled luma grid. Repeats are
  recognised by an adaptive threshold (a 60 FPS stream of a 30 FPS game is bimodal), scene cuts by a jump in
  the brightness histogram or far above recent motion.
- **Frame generation**: `VTLowLatencyFrameInterpolation` at phase 0.5 between consecutive new pictures. It
  accepts NV12 up to 1920x1080 on this Mac. Inference can run at 2/3 or 1/2 size; the reduction is shown in
  Diagnostics and softens generated frames.
- **Pacing**: frames get display deadlines on a timeline locked to the stream's frame index, with a delay
  just large enough for one generated frame, the measured generation time, network jitter, and the display's
  lead time. The queue is bounded and late frames are dropped rather than shown late.
- **Presentation**: a display-link thread asks for the due frame each refresh, and the time each frame
  actually reached the display is read back from Metal. Only that is reported as "presented".
- **Not used**: MetalFX frame interpolation needs motion vectors and depth from a game engine, which a
  video stream does not have. There is no upscaling or neural image enhancement in this version.

## Build

Requirements: macOS 27, Xcode 27 command line tools, Homebrew.

```sh
brew install cmake pkgconf ninja miniupnpc libevent curl opus json-c openssl@4 ffmpeg
./scripts/build-chiaki.sh     # fetches chiaki-ng v1.10.1 (commit f30da0aa), applies patches/, builds libchiaki.a
./scripts/make-app.sh         # builds everything and assembles build/PS5 Frame Gen.app
open "build/PS5 Frame Gen.app"
swift test                    # unit tests
```

Pinned versions are listed in [NOTICE.md](NOTICE.md).

## Use

1. Open the app and choose **Set Up…** (also Playback → Pair With a Console…). Sign in to PlayStation, find
   the console, and type the 8-digit code from the PS5 under Settings → System → Remote Play → Pair Device.
   Pairing has to happen once on the console's own network.
2. Press **Start**. The toolbar switches frame generation **Off / 60 FPS** on the same stream at any time
   (also ⌘E), and has full screen and Diagnostics (⌘D).
3. A controller connected to the Mac works as usual. Without one, use the keyboard (below).

### Away from home

Start looks for the console on the local network first. If it is not there, the app asks PlayStation Network
to introduce the Mac and the console, and the two then connect directly through both routers (UDP hole
punching, the same path the official Remote Play app uses). The toolbar shows **Local network** or
**Internet** once connected. This needs:

- the sign-in from Set Up; its token stays in the credentials file on this Mac and is refreshed automatically.
  If PlayStation Network stops accepting it, the app says the sign-in has expired and Set Up asks for it once;
- the PS5 on, or in rest mode with Settings → System → Power Saving → Features Available in Rest Mode →
  "Stay Connected to the Internet" and "Enable Turning On PS5 from Network" both on. A PS5 that is fully off
  cannot be reached.

If it fails, the app says which step failed: PlayStation Network unreachable or sign-in expired, the console
not answering (off, or rest mode without those settings), or no direct path through the routers. In the last
case it retries once with port guessing before giving up; a different connection for the Mac, such as a phone
hotspot, is the usual way around a router that blocks it.

### Keyboard

Keys act as the controller while the player window is in front and a session is running. They are released
when the window or the app loses focus. The keyboard button in the toolbar (⌘K) shows this table.

| Controller | Key | Controller | Key |
|---|---|---|---|
| Left stick | W A S D | Cross | K or Return |
| Right stick | ↑ ← ↓ → | Circle | L or Delete |
| L3 / R3 | C / V | Square | J |
| D-pad up / left / down / right | T / F / G / H | Triangle | I |
| L1 / R1 | Q / E | Options | Esc |
| L2 / R2 | Left Shift / Space | Create | B |
| Touchpad click | Tab | PS button | P |

Sticks are all-or-nothing from the keyboard (full deflection), so walking speed and fine aiming need a
controller. The mouse is not used.

Use the built-in display or an external display running at 60 or 120 Hz. On a 144 Hz display 60 FPS cannot be
spaced evenly, and Diagnostics will show the uneven intervals.

Pairing data is stored in `~/Library/Application Support/PS5FrameGen/credentials.json`, readable only by you.

## Agent control

The running app listens on a Unix-domain socket, `~/Library/Application Support/PS5FrameGen/control.sock`
(owner-only). Send one JSON object per line and read one back, or use `fgctl`
(`build/PS5 Frame Gen.app/Contents/MacOS/fgctl`):

```sh
fgctl status                         # connection, controller, audio
fgctl stats                          # all measurements as JSON
fgctl connect                        # start the session with the paired console
fgctl enhance off                    # frame generation off, same stream
fgctl press options 120              # press and release OPTIONS for 120 ms
fgctl stick right 0.6 0 800          # pan the camera right for 0.8 s
fgctl trigger r2 0.5 300             # half-pull R2 for 0.3 s
fgctl sequence pan.json              # timed steps, see below
fgctl release                        # release all synthetic input now
fgctl estop                          # latch synthetic input off; fgctl resume to allow it again
fgctl capture ~/Desktop/frame.png    # current decoded frame; add "presented" for the last shown frame
fgctl set pacing responsive          # or smooth
fgctl set generation off             # measurement only: keep the jitter buffer, generate nothing
```

A sequence is a JSON array of steps, each with a start time and a duration:

```json
[
  {"at_ms": 0,    "ms": 700, "stick": "right", "x": 0.6,  "y": 0},
  {"at_ms": 1200, "ms": 700, "stick": "right", "x": -0.6, "y": 0}
]
```

Synthetic input goes through the same `chiaki_session_set_controller_state` path as the physical
controller. It cannot get stuck:

- every action has a duration (at most 10 s; a sequence at most 30 s) and ends by itself;
- closing the control connection releases whatever that connection started (`fgctl` stays connected until
  its action is over);
- losing the stream releases everything and rejects new commands;
- **the person always wins**: touching the controller or a bound key drops all synthetic input at once and
  blocks new synthetic input until both have been idle for 1.5 s;
- `fgctl estop`, ⌘. in the app, or "Stop Agent Input" in Diagnostics latches synthetic input and the keyboard
  off (the physical controller still passes); ⌘. again or `fgctl resume` lifts it.

`fgctl status` reports `route` (`local` or `internet`). To keep libchiaki's full log of a connection attempt,
start the app with `FG_SESSION_LOG=/path/to/file`; the file can contain addresses and session keys, so delete it afterwards.

## Offline fixtures

```sh
.build/release/fgbench gen --fixtures fixtures           # encodes five deterministic test streams with ffmpeg
.build/release/fgbench run --fixtures fixtures           # runs them through decode, cadence, generation, pacing
.build/release/fgbench quality --fixtures fixtures --evidence evidence/offline
fgctl fixture dup30in60 fixtures                         # play one in the app, with real presentation timing
```

The fixtures are a moving synthetic city scene with a fixed HUD panel: true 60 FPS motion, 30 FPS content
repeated into 60, a still scene, scene cuts, and an irregular stream with cadence changes, jitter, stalls,
and lost frames. `quality` withholds every second frame of true 60 FPS motion, regenerates it, and compares
it with the withheld original.

## Licence

AGPL-3.0-only, because the app links chiaki-ng's libchiaki. See [NOTICE.md](NOTICE.md).
