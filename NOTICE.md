# Licence and third-party notices

## Unofficial project

PSFR is an unofficial project. It is not affiliated with, endorsed by, or sponsored by Sony Interactive Entertainment or Rockstar Games. PlayStation, PS5, DualSense and Remote Play are trademarks of Sony Interactive Entertainment; Grand Theft Auto is a trademark of Take-Two Interactive and Rockstar Games. All trademarks belong to their owners and are used here only to describe what the software works with.

## Licence

PSFR is free software under the GNU Affero General Public License, version 3 only
(AGPL-3.0-only), with the same OpenSSL linking exception chiaki-ng grants. The full text is in
`LICENSE`.

Why AGPL: the player links libchiaki from chiaki-ng statically, and chiaki-ng is AGPL-3.0-only.
A program that links AGPL code is a combined work, so the whole player has to be offered under
the AGPL. For private use on your own Mac that asks nothing of you. If you ever give the app to
someone else, or let others use it over a network, you must offer them this complete source
under the same licence.

## Linked into the app

chiaki-ng is built from the pinned commit with one local change, kept as `patches/chiaki-ng-default-ca-file.patch`
(AGPL-3.0-only, like the file it changes): when libcurl has no CA bundle configured, as with Homebrew's build,
certificate-chain repair for the PlayStation Network push connection falls back to OpenSSL's default CA file.
Without it the internet connection fails certificate verification on this setup.

| Component | Version | Licence | Use |
|---|---|---|---|
| [chiaki-ng](https://github.com/chiaki-ng/chiaki-ng) libchiaki | v1.10.1, commit f30da0aa | AGPL-3.0-only with OpenSSL exception | Remote Play protocol, registration, discovery, Opus decode |
| [nanopb](https://github.com/nanopb/nanopb) | commit 160d4f09 (chiaki-ng submodule) | zlib | Protocol buffers inside libchiaki |
| [jerasure](https://github.com/streetpea/jerasure) | commit 505ccb4b (chiaki-ng submodule) | BSD-3-Clause | Forward error correction inside libchiaki |
| [gf-complete](https://github.com/streetpea/gf-complete) | commit fa54a467 (chiaki-ng submodule) | BSD-3-Clause | Galois field arithmetic for jerasure |
| Opus | 1.6.1 (Homebrew) | BSD-3-Clause | Audio codec |
| json-c | 0.19 (Homebrew) | MIT | JSON inside libchiaki |
| miniupnpc | 2.3.5 (Homebrew) | BSD-3-Clause | Linked by libchiaki (remote connection code, unused here) |
| libevent | 2.1.13 (Homebrew) | BSD-3-Clause | Linked by libchiaki |
| curl | 8.23.0 (Homebrew) | curl | Linked by libchiaki (remote connection code, unused here) |
| OpenSSL | 4.1.0 (Homebrew) | Apache-2.0 | Cryptography inside libchiaki |
| [Sparkle](https://github.com/sparkle-project/Sparkle) | 2.x (Swift package) | MIT | Automatic updates |

The Homebrew libraries are linked dynamically from `/opt/homebrew`; their licence texts ship with
each Homebrew package. The downloadable build carries copies of them, and of their own dependencies, inside the app. chiaki-ng's licence text is copied into the app bundle under
`Contents/Resources/Licenses`.

The PlayStation Network sign-in uses the client identifier, endpoints, and flow of chiaki-ng's
`scripts/psn-account-id.py` (AGPL-3.0-only), reimplemented in Swift in `Sources/FGRemote/Remote.swift`.

Adaptive triggers and vibration for a DualSense are adapted from [DualStream](https://github.com/Nadhir-BM/DualStream)
(AGPL-3.0, by Nadhir-BM and contributors), commit 5ffd8caf: `Sources/FGCore/TriggerEffect.swift` is a changed copy of its
`App/Input/DualSenseTriggerEffect.swift`, with the changes listed at the top of the file. Turning the loudness of the
console's vibration sound into rumble, in `Sources/FGCore/Rumble.swift`, follows its
`Sources/DualStreamKit/HapticsRumble.swift` in idea; the code is PSFR's own.

## Build-time only

CMake 4.5.1, Ninja 1.13.2, pkgconf 3.0.11, protobuf 6.33.6 and grpcio-tools 1.80.1 (Python, for nanopb's
generator). None of these is part of the app.

## Studied, not reused

Veyra (GPL-3.0), OpenDuckFrame (MIT), and MetalDuck (MIT) were read for their approach. No code from
them is included.

## Apple frameworks

Frame generation uses VideoToolbox's `VTLowLatencyFrameInterpolation`; decoding uses VideoToolbox;
display uses Metal. These are system frameworks.

This project is not affiliated with or endorsed by Sony Interactive Entertainment, Rockstar Games, or the
chiaki-ng project. "PlayStation" and "PS5" are trademarks of Sony Interactive Entertainment Inc.
