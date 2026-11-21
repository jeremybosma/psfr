#!/usr/bin/env python3
"""Drives a car along the road from the picture, to give the player real gameplay to measure.

Set a destination on the game's map first. It follows the satnav route drawn on the minimap (which turns with the camera), eases off when
tail lights or a dark shape fill the lane ahead, and stops if it loses the road or stops moving.
Inputs last 400 ms each, so the car coasts if this script dies.

Experimental. It held a two-lane road for about two minutes at a time in testing and then drove into a truck at a
junction; it does not see cross traffic, signals or pedestrians. Watch it, and do not use it where a crash matters.

usage: live-drive.py SECONDS [--throttle 0.55] [--log FILE] [--thumbs DIR]
exit status: 0 time is up, 2 lost the route (or arrived), 3 not moving or cannot turn onto the route,
4 the player refused input, 5 the minimap is flashing (police)
"""
import argparse, json, math, os, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from fgsock import Player

ap = argparse.ArgumentParser()
ap.add_argument("seconds", type=float)
ap.add_argument("--throttle", type=float, default=0.55)
ap.add_argument("--log")
ap.add_argument("--thumbs")
ap.add_argument("--lane", type=float, default=1.5, help="offset to the right of the route line, in minimap cells")
ap.add_argument("--look", type=float, default=11, help="how far ahead on the minimap to aim, in cells")
ap.add_argument("--damp", type=float, default=0.12)
ap.add_argument("--gain", type=float, default=0.55)
ap.add_argument("--limit", type=float, default=0.7)
a = ap.parse_args()

MW, MH = 60, 34            # minimap grid
AX, AY = 30, 26            # the player arrow in that grid
p = Player()
log = open(a.log, "a") if a.log else None
if a.thumbs: os.makedirs(a.thumbs, exist_ok=True)

def route(c): return c[1] - c[0] > 45 and c[2] - c[0] > 35 and c[1] > 150

def hold(steer, gas, brake=0.0, handbrake=False):
    steps = [{"at_ms": 0, "ms": 400, "stick": "left", "x": steer, "y": 0}]
    if gas > 0.02: steps.append({"at_ms": 0, "ms": 400, "trigger": "r2", "value": gas})
    if brake > 0.02: steps.append({"at_ms": 0, "ms": 400, "trigger": "l2", "value": brake})
    if handbrake: steps.append({"at_ms": 0, "ms": 400, "buttons": ["r1"]})
    return p.send(cmd="sequence", steps=steps)

def stop(code, why):
    for _ in range(4):
        p.send(cmd="release_all"); p.send(cmd="sequence", steps=[{"at_ms": 0, "ms": 400, "buttons": ["r1"]}]); time.sleep(0.35)
    p.send(cmd="release_all")
    if log: log.write(json.dumps({"t": round(time.time() - t0, 2), "stop": why}) + "\n"); log.close()
    print(why); sys.exit(code)

t0 = time.time(); prev_ang = prev_t = None; lost = 0; locked = 0; still = 0; prev = None; steer = 0.0; n = 0; last_thumb = -9
while time.time() - t0 < a.seconds:
    tick = time.time()
    mm = p.pixels(34, 884, 298, 166, MW, MH)
    # The satnav route on the minimap, as offsets from the arrow: x to the right, y ahead.
    pts = [(x - AX, AY - y) for y in range(MH) for x in range(MW) if route(mm[y][x])]
    flat = [c for row in mm for c in row]
    if sum(1 for c in flat if c[0] > c[1] + 40 or c[2] > c[1] + 40) > 0.6 * len(flat): stop(5, "the minimap is flashing: police")
    if len(pts) < 3:
        lost += 1
        if lost > 12: stop(2, "lost the route")
        hold(steer * 0.5, 0.0); time.sleep(0.1); continue
    lost = 0
    ahead_pts = [q for q in pts if q[1] > 2]
    if ahead_pts:
        # Aim at the route about LOOK cells ahead, moved one lane to the right of the line.
        tx, ty = min(ahead_pts, key=lambda q: abs(math.hypot(q[0], q[1]) - a.look))
        ang = math.atan2(tx + a.lane, ty)
    else:
        # The route is behind: turn round on full lock, slowly.
        cx = sum(q[0] for q in pts) / len(pts)
        ang = math.copysign(3.0, cx if abs(cx) > 1 else -1)
    d = 0.0 if prev_ang is None else (ang - prev_ang) / max(0.05, tick - prev_t)
    prev_ang, prev_t = ang, tick
    want = max(-a.limit, min(a.limit, a.gain * ang + a.damp * max(-2, min(2, d))))
    if abs(ang) > 1.2: want = math.copysign(1.0, ang)
    locked = locked + 1 if abs(ang) > 1.2 else 0
    if locked > 50: stop(3, "cannot turn onto the route")
    steer += max(-0.15, min(0.15, want - steer))

    # The lane ahead in the main picture: tail lights or a dark mass mean a vehicle.
    ahead = p.pixels(760, 400, 400, 180, 40, 18)
    red = sum(1 for row in ahead for c in row if c[0] > 150 and c[1] < 90 and c[2] < 90)
    dark = sum(1 for row in ahead[10:] for c in row[12:28] if max(c) < 60) / (8 * 16)
    gas = a.throttle * (1 - 0.5 * min(1, abs(steer) * 1.4)); brake = 0.0
    if red >= 6 or dark > 0.5: gas, brake = 0.0, (0.5 if red >= 14 or dark > 0.7 else 0.0)

    r = hold(steer, gas, brake)
    if not r.get("ok"): stop(4, "input refused: " + str(r.get("error")))

    # Not moving: the scenery stops changing while the throttle is down.
    sig = [c[1] >> 4 for row in p.pixels(0, 250, 1920, 250, 32, 6) for c in row]
    if prev is not None:
        still = still + 1 if sum(abs(x - y) for x, y in zip(sig, prev)) < 8 and brake == 0 else 0
        if still > 40: stop(3, "not moving")
    prev = sig
    n += 1
    if log: log.write(json.dumps({"t": round(tick - t0, 2), "steer": round(steer, 2), "gas": round(gas, 2), "brake": brake, "ang": round(ang, 2), "n": len(pts), "red": red, "dark": round(dark, 2)}) + "\n")
    if a.thumbs and tick - last_thumb >= 3:
        last_thumb = tick
        g = p.pixels(0, 0, 1920, 1080, 240, 135)
        with open(os.path.join(a.thumbs, "%05.0f.ppm" % ((tick - t0) * 10)), "wb") as f:
            f.write(b"P6 240 135 255\n" + bytes(v for row in g for c in row for v in c))
    time.sleep(max(0.0, 0.11 - (time.time() - tick)))
stop(0, "time is up")
