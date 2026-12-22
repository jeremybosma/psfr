# PSFR

A native macOS player for PS5 Remote Play that generates the missing in-between frames, so a game that
renders 30 frames per second is shown at 60, or at 120 on a 120 Hz display. The game keeps running on the PS5;
the Mac receives the stream, recognises repeated frames, generates intermediate frames with Apple's low-latency
frame interpolation, and presents the result at evenly spaced intervals with audio and controller input. It
works on the home network and over the internet.

Built for an Apple silicon Mac on macOS 27.

> PSFR is an unofficial project. It is not affiliated with, endorsed by, or sponsored by Sony Interactive Entertainment or Rockstar Games. PlayStation, PS5, DualSense and Remote Play are trademarks of Sony Interactive Entertainment; Grand Theft Auto is a trademark of Take-Two Interactive and Rockstar Games. All trademarks belong to their owners and are used here only to describe what the software works with.

![PSFR streaming GTA VI from a PS5 over the internet, frame generation on](docs/images/player.png)

A generated frame (middle) between the two real frames it was made from, GTA VI over the internet:

![Previous real frame, generated frame, next real frame](docs/images/generated-gameplay.png)

| GTA VI over the internet, camera pan | Frames shown per second | Uneven frame intervals | Delay added by the player |
|---|---|---|---|
| Frame generation off | 56 | 54% | 28 ms |
| On, 60 FPS (default) | 60 | 5% | 65 ms |
| On, 120 FPS | 120 | 2% | 89 ms |

All measurements, with their conditions, are in [docs/BENCHMARKS.md](docs/BENCHMARKS.md); methods, limits and
everything that was tried and rejected are in [docs/VALIDATION.md](docs/VALIDATION.md); a comparison with the
Windows player Veyra is in [docs/VEYRA.md](docs/VEYRA.md).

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
- **Frame generation**: `VTLowLatencyFrameInterpolation` at phase 0.5 between consecutive new pictures, or at
  0.25, 0.5 and 0.75 for 120 FPS output. It accepts NV12 up to 1920x1080 on this Mac. Inference can run at 2/3
  or 1/2 size; the reduction is shown in Diagnostics and softens generated frames. The GPU is kept awake just
  before each job, which cuts generation from 17 ms to 10 ms per frame.
- **Pacing**: frames get display deadlines on a timeline locked to the stream's frame index, with a delay
  just large enough for one generated frame, the measured generation time, network jitter, and the display's
  lead time. The queue is bounded and late frames are dropped rather than shown late.
- **Presentation**: a display-link thread asks for the due frame each refresh, and the time each frame
  actually reached the display is read back from Metal. Only that is reported as "presented".
- **Sound**: plays from a ring buffer as deep as the picture's delay. When the Mac's sound output changes, sound
  moves to the new one and is brought back in step with the picture. Wireless headphones add delay of their own; part of it is made up by
  buffering less, down to 60 ms.
- **Scaling**: the 1080p picture is enlarged to the window with Lanczos resampling. It adds no detail.
- **Not used**: MetalFX frame interpolation needs motion vectors and depth from a game engine, which a
  video stream does not have. VideoToolbox super resolution does not accept a 1080p input. There is no neural
  image enhancement.

## Build

Requirements: macOS 27, Xcode 27 command line tools, Homebrew.

```sh
brew install cmake pkgconf ninja miniupnpc libevent curl opus json-c openssl@4
./scripts/build-chiaki.sh     # fetches chiaki-ng v1.10.1 (commit f30da0aa), applies patches/, builds libchiaki.a
./scripts/make-app.sh         # builds everything and assembles build/PSFR.app
open "build/PSFR.app"
swift test                    # unit tests
./scripts/test-chiaki.sh      # offline session callback check; no console needed
```

Pinned versions are listed in [NOTICE.md](NOTICE.md).

## Use

1. Open the app and choose **Set Up…** (also Playback → Pair With a Console…). Sign in to PlayStation, find
   the console, and type the 8-digit code from the PS5 under Settings → System → Remote Play → Pair Device.
   Pairing has to happen once on the console's own network.
2. Press **Start**. The toolbar switches frame generation **Off / 60 FPS** on the same stream at any time
   (also ⌘E), and has full screen and Diagnostics (⌘D).
3. A controller connected to the Mac is passed through, and the game's vibration is passed back to it. A DualSense that is
   connected before you press Start also gets the game's adaptive trigger effects. While you play, the PS and Create buttons go
   to the game instead of to macOS. Without a controller, use the keyboard (below).
4. If your PlayStation user has a login passcode, PSFR asks for it when the console does. It is sent to the console and not
   saved or logged.

The display stays on while a game is streaming.

### Options

The defaults are the measured best combination. PSFR > Settings (⌘,) holds every choice that persists: the stream
(resolution, rate, codec, bitrate), frame generation (pacing, output rate, generation speed, scaling), update checks and
privacy. Diagnostics (⌘D) shows the same controls beside the live measurements, with their cost.

| Option | Default | Alternatives and what they cost |
|---|---|---|
| Frame generation | On | Off: about 37 ms less delay, uneven motion for a 30 FPS game |
| Output | 60 FPS | 120 FPS (120 Hz display): smoother, about 25 to 30 ms more delay, GPU busy almost all the time |
| Pacing | Smooth | Responsive: about 5 ms less delay on a 120 Hz display and 1 to 12 ms less on a 60 Hz one, more late frames on an uneven network |
| Generation speed | Fast | Power saving: about 5 W less, about 9 ms more delay. Fastest: more power, no gain on a steady stream |
| Inference | Full resolution | 2/3 or 1/2: faster generation, generated frames 4 to 7 dB less accurate |
| Scaling | Sharp (Lanczos) | Standard (bilinear): 0.7 ms less GPU time per frame, softer |
| Stream | H.264, 1080p, 60 FPS, 15 Mbit/s | HEVC, 720p, 540p, 30 FPS, 10 to 35 Mbit/s: all work; none measured better |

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

Pairing data is stored in `~/Library/Application Support/PSFR/credentials.json`, readable only by you.

## Agent control

The running app listens on a Unix-domain socket, `~/Library/Application Support/PSFR/control.sock`
(owner-only). Send one JSON object per line and read one back, or use `fgctl`
(`build/PSFR.app/Contents/MacOS/fgctl`):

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
fgctl set output-fps 120             # or 60
fgctl set generation-speed normal    # power saving; or fast, fastest
fgctl set scaling standard           # or sharp
fgctl set inference-scale 0.6667     # or 1, 0.5
fgctl fullscreen on                  # or off
fgctl raw '{"cmd":"profile","codec":"hevc","height":1080,"fps":60,"bitrate":15000}'   # stream settings for the next connection
fgctl raw '{"cmd":"latency","side":"left","x":0.8,"ms":300}'   # time one stick deflection to the first changed frame
```

`scripts/latency.sh`, `scripts/live-matrix.sh` and `scripts/live-profiles.sh` produce the tables in
[docs/BENCHMARKS.md](docs/BENCHMARKS.md) on a live session; `scripts/measure.sh` adds CPU and system power.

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

## Download, updates, and the website

A signed build is at https://psfr.jeremybosma.nl. Installed copies check `https://psfr.jeremybosma.nl/appcast.xml`
with [Sparkle](https://sparkle-project.org) and update themselves; **PSFR → Check for Updates…** checks at once.
A build made with `scripts/make-app.sh` has no feed address and never checks.

```sh
./scripts/release.sh 1.0.1 2     # version, build number (must rise every release)
cd site && vercel deploy --prod  # publishes the site, the download and the update feed
```

`release.sh` copies the Homebrew libraries into the app, signs everything with the Developer ID, notarizes it
(`xcrun notarytool store-credentials psfr-notary` once), signs the update with the Sparkle key in the keychain,
and writes the zip, a source archive, `appcast.xml` and `version.json` into `site/`. The site itself is plain
HTML in `site/`; see `site/README.md`.

## Privacy

A downloaded copy of PSFR sends one anonymous report after each streaming session of a minute or longer, so the
project can see how it performs on other Macs and networks. It is on by default, the first launch says so, and
PSFR > Settings > Privacy switches it off; "Show the Last Report" there shows exactly what was sent.

- Sent: app version and build, macOS version, Mac model identifier, display refresh rate, the stream settings, the
  frame generation settings, whether the connection was local or over the internet, session length, and timing
  figures (frames shown per second, frame interval and delay percentiles, generation and decode time, frames lost or
  dropped, how often the stream stalled on the network, audio underruns, round trip, worst thermal state, whether the Mac ran on battery).
- Never sent: PlayStation Network account or sign-in data, the console's name, identifier or address, any identifier
  for the Mac or the installation, game titles, pictures, sound, or input. The sender's internet address is not stored,
  and the time is kept only to the hour.
- Reports go over HTTPS to `psfr.jeremybosma.nl/api/telemetry`, which forwards them to a small service on Railway (United
  States) that validates each field and writes one row to Postgres. The service is [telemetry/ingest.ts](telemetry/ingest.ts);
  the app side is [Sources/PSFR/Telemetry.swift](Sources/PSFR/Telemetry.swift). A build you make yourself sends nothing.

Update checks contact `psfr.jeremybosma.nl` and can be switched off in Settings > Updates.

## Limits

- One Mac and one console were used for everything here: an M5 MacBook Pro and a PS5 running GTA VI.
- The frame interpolator takes at most 1920x1080, so there is no 1440p or 4K stream.
- Generated frames are estimates. Fast small objects, particles and transparency can smear; a scene cut is
  detected and not interpolated across.
- Frame generation adds delay by design: a frame between two pictures cannot exist before the second arrives.
- HDR, the gyroscope, the touchpad surface and the microphone are not forwarded. Vibration is ordinary rumble, not the
  DualSense's finer haptics; when the console sends those, PSFR turns their loudness into rumble.
- Remote Play itself must be allowed on the console, and pairing needs the console's own network once.

## Not tested

Stated plainly, so nobody assumes otherwise:

- Physical controllers beyond one evening. A DualSense was played through PSFR once and worked; the checklist in
  [docs/CONTROLLER_TEST.md](docs/CONTROLLER_TEST.md) is still open and its timing was not measured.
- How vibration and adaptive triggers feel in the hand. Each has a switch in PSFR > Settings > Controller. The console was
  seen sending vibration and an "off" for the triggers, but no trigger effect yet.
- The PS and Create buttons going to the game instead of to macOS. This was built from Apple's documentation, with no
  controller at hand.
- The login passcode on a real console. It was tested against a simulated one (`scripts/test-chiaki.sh`).
- Sustained driving. The 30-minute run panned the map; the driving run ended after about two minutes, so there are no
  long measurements or artifact checks at speed.
- Any Mac other than one M5 MacBook Pro, and any console or game other than one PS5 running GTA VI.
- A wired network. The home measurements have both the console and the Mac on Wi-Fi, where the stream stalls many
  times a minute; PSFR says so on screen when that happens, and a cable to the console is the fix.
- Running on battery with the display kept awake for a long session.
- Installing an update from one release to the next. The first release has nothing to update from.

The anonymous statistics described under Privacy exist to close these gaps.

## Licence

AGPL-3.0-only, because the app links chiaki-ng's libchiaki. See [NOTICE.md](NOTICE.md).
