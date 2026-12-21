# Physical controller test

A DualSense has been played through PSFR and worked, but nobody has gone through these steps one by one yet. It takes
about ten minutes.

## Before you start

- A DualSense or DualShock 4, paired with the Mac over Bluetooth (System Settings → Bluetooth; hold Create + PS
  until the light bar flashes) or plugged in with USB-C.
- The PS5 on or in rest mode, and the app set up (Set Up… has been completed).
- A game paused somewhere safe.

## Steps

1. Open **PSFR** and press **Start**. Wait for the picture.
2. Look at the controller icon in the toolbar: it should show the controller as connected. In a terminal,
   `fgctl status` should print `"physicalConnected" : true` and the controller's name.
3. In the PS5 or game menu, press each of these once and check the game reacts: d-pad in four directions, Cross,
   Circle, Square, Triangle, L1, R1, Options, Create, the touchpad click, the PS button.
4. In gameplay, check: left stick walks at partial speed when pushed halfway (the keyboard cannot do this),
   right stick moves the camera smoothly, L2 and R2 respond to a partial pull, L3 and R3 click.
5. **Takeover**: in a terminal run `fgctl stick right 0.6 0 5000` (a five-second synthetic camera pan), and move
   the real right stick while it runs. The synthetic pan must stop at once. `fgctl status` then shows
   `"physicalHasControl" : true` for 1.5 s after you let go.
6. **Emergency stop**: press ⌘. in the app. The controller must keep working; `fgctl press cross 100` must be
   refused. Press ⌘. again to lift it.
7. **Rapid combinations**: press and release two buttons quickly together twenty times (for example Square and
   Cross). No button may stay held afterwards. chiaki-ng fixed stuck buttons in this situation after the version
   pinned here, so this is the step most likely to show a fault.
8. Disconnect the controller (switch it off) while a stick is held. The game must stop moving within a second.
9. **Vibration**: do something in the game that rumbles. The controller should vibrate, and stop when you pause the game, when
   you press Stop during a rumble, and when you quit PSFR during one. `fgctl status` shows the messages received under `rumble`.
10. **PS and Create**: press each one briefly, then hold it for two seconds. The console should react and macOS should not.
    `fgctl status` shows `left_to_game` under `system_buttons`. After Stop, macOS handles them again.
11. **Adaptive triggers** (DualSense only, connected before Start): in a game that uses them, L2 and R2 should resist or give way,
    and go loose when you press Stop, quit, or switch them off in Settings. `fgctl status` shows the effects under `triggers`, and
    vibration then counts under `sounds` in `rumble`. Repeat steps 4 and 9 with the switch on and off.
12. Optional, for a latency feel: toggle frame generation with ⌘E while playing and note whether the extra delay
   (about 37 ms at 60 FPS) bothers you; try Diagnostics → Pacing → Responsive.

## What to report

Which step failed, what the game did, and the output of `fgctl status` taken right after. Not covered even by
this test: the DualSense's finer haptics, the gyroscope, the touchpad surface, and the microphone, none of which the
player forwards.
