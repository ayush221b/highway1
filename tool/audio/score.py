"""Render the 63 s opening score from the project root: python3 tool/audio/score.py.

All times are picture seconds. One beat is half a second (120 BPM).
Dependencies: NumPy, SciPy, ffmpeg. Run tool/audio/check.py afterwards.
"""

import re
import subprocess
from pathlib import Path

import numpy as np
from scipy import signal
from scipy.ndimage import maximum_filter1d

SR = 48000
LENGTH = 63 * SR
TAU = 2 * np.pi
OUT = Path("assets/world/music/opening.m4a")
SCRATCH = Path(".work")
rng = np.random.default_rng(101)
rand = rng.uniform
clock = np.arange(LENGTH) / SR

# Every main picture cut and the title hit (seconds, exact 0.5 s beats).
CUTS = (
    5.5, 8.0, 10.5, 12.5, 16.5, 19.0, 20.5, 22.0,
    26.0, 28.5, 32.0, 35.0, 38.5, 41.0, 43.0, 45.0, 48.0, 49.5, 53.0,
)


def hz(note):
    step = "C D EF G A B".index(note[0]) + note.count("#")
    return 440 * 2 ** ((step - 9 + 12 * (int(note[-1]) - 4)) / 12)


def time(seconds):
    return np.arange(round(seconds * SR)) / SR


def rise(x):
    return .5 - .5 * np.cos(np.pi * np.clip(x, 0, 1))


def envelope(t, attack, release):
    return rise(t / attack) * rise((t[-1] - t) / release)


def filt(x, freq, kind="lowpass", order=2):
    sos = signal.butter(order, freq, kind, fs=SR, output="sos")
    return signal.sosfilt(sos, x, axis=0)


def air(t, low, high):
    x = filt(rng.standard_normal(len(t)), (low, high), "bandpass")
    return x / max(x.std(), 1e-9)


def bus():
    return np.zeros((LENGTH, 2))


lead, guitars, pads, bass, kit, ambient = (bus() for _ in range(6))
duck = np.ones(LENGTH)


def place(track, at, sound, gain, pan=0, spread=.009):
    """Leave the attacks that belong to a cut exactly on the grid."""
    if at not in CUTS:
        at = max(0, at + rand(-spread, spread))
        gain *= rand(.92, 1.07)
    i = round(at * SR)
    if i >= LENGTH:
        return
    dest = track[i:i + len(sound)]
    angle = (1 + pan) * TAU / 8
    dest += sound[:len(dest), None] * (gain * np.array([np.cos(angle), np.sin(angle)]))


def guitar(at, note, length, gain, pan, track=guitars, mute=False, slide=0):
    t = time(length)
    f = hz(note)
    pick = rand(.16, .24) if not mute else rand(.09, .14)
    beat = rand(.0009, .0024)
    phase = TAU * f * (t + .00046 * (1 - np.exp(-t / .065))
                       + slide * .026 * (1 - np.exp(-t / .026)))
    phase += .037 * rise(t / .35) * np.sin(TAU * rand(4.2, 5) * t)
    body = np.zeros_like(t)
    for n in range(1, min(32, int(13000 / f)) + 1):
        p = n * (1 + .000035 * n * n) * phase
        strength = np.sin(n * TAU / 2 * pick) / (n ** 1.36 * np.sin(TAU / 2 * pick))
        decay = (1.1 + .0013 * f + .29 * n + .03 * n * n) * (5 if mute else 1)
        body += strength * np.exp(-decay * t) * (.68 * np.sin(p) + .32 * np.sin(p * (1 + beat)))
    body += .105 * air(t, 750, 5800) * np.exp(-t / .009)
    x = .68 * body
    for center, q, weight in [(102, 6, .55), (193, 8, .67), (365, 5, .33), (850, 3, .22)]:
        x += weight * signal.lfilter(*signal.iirpeak(center, q, fs=SR), body)
    place(track, at, x * envelope(t, .0017, min(.084, length / 3)), gain, pan)


def bow(at, note, length, gain, pan, attack, track=pads, bright=.5):
    f = hz(note)
    for chair in (-1, 0, 1):
        t = time(length + rand(.08, .22))
        speed = rand(4.55, 5.8)
        wobble = np.sin(TAU * speed * t + .64 * np.sin(3.4 * t) + rand(0, TAU))
        steps = np.arange(0, length + 1, .24)
        drift = np.interp(t, steps, rng.normal(0, .0011, len(steps)))
        pitch = .0029 * chair + drift + .004 * rise((t - .08) / .32) * wobble
        phase = (TAU * f / SR) * np.cumsum(1 + pitch) + rand(0, TAU)
        x = np.zeros_like(t)
        for n in range(1, min(24, int(10500 / f)) + 1):
            freq = n * f
            weight = (.72 + .67 * np.exp(-((freq - 490) / 205) ** 2)
                      + .78 * np.exp(-((freq - 2600) / 850) ** 2))
            x += weight * rand(.8, 1.18) / n * np.sin(n * phase + rand(-1.4, 1.4))
        x += .055 * air(t, 1700, 8300)
        pressure = bright * (.74 + .2 * np.sin(4.1 * t + rand(0, TAU)) + .06 * wobble)
        pressure *= rise(t / (attack + .11))
        x = filt(x, 680) * (1 - pressure) + filt(x, 4400) * pressure
        env = envelope(t, attack * rand(.8, 1.22), min(.38, length * .55))
        env *= .84 + .22 * pressure + .07 * np.sin(7.3 * t + chair)
        place(track, at, x * env, gain / 1.73, pan + chair * .27, .022)


def chord(at, length, notes, gain, attack=.23, bright=.4):
    for i, note in enumerate(notes.split()):
        bow(at, note, length, gain, (.46, -.53, .26, -.24, .58, -.61)[i % 6], attack, bright=bright)


def low(at, note, length, gain, glide=None):
    t = time(length)
    f = hz(note)
    pitch = f * (1 + .025 * np.exp(-t / .043))
    if glide:
        pitch += (hz(glide) - f) * rise((t - length + .12) / .091)
    p = TAU / SR * np.cumsum(pitch)
    x = np.sin(p) + .4 * np.sin(2 * p + .3) * np.exp(-t * 1.7)
    x += .21 * np.sin(3 * p) * np.exp(-t * 3) + .16 * np.sin(5 * p) * np.exp(-t * 9)
    place(bass, at, x * envelope(t, .014, .056) * np.exp(-.56 * t), gain)


def drum(at, gain, root=49, tail=.23):
    t = time(tail * 5)
    phase = TAU * (root * t + 1.37 * (1 - np.exp(-t / .013)) + 1.9 * (1 - np.exp(-t / .12)))
    x = np.sin(phase) + .28 * np.sin(1.59 * phase) * np.exp(-t * 12)
    x += .17 * np.sin(2.14 * phase) * np.exp(-t * 22)
    x += .29 * air(t, 145, 680) * np.exp(-t * 34) + .14 * air(t, 900, 4900) * np.exp(-t * 123)
    x *= envelope(t, .0011, .05) * np.exp(-t / tail)
    room = np.zeros_like(x)
    for delay, level in ((.012, .13), (.0215, -.11), (.032, .086), (.053, .07)):
        offset = round(SR * delay)
        room[offset:] += level * x[:-offset]
    place(kit, at, x + room, gain, spread=.004)
    start = round(at * SR)
    gate = duck[start:start + len(t)]
    gate[:] = np.minimum(gate, 1 - min(.33, gain * .72) * rise(t[:len(gate)] / .005)
                         * np.exp(-t[:len(gate)] / .16))


def brush(at, gain, pan, length=.085):
    t = time(length)
    x = air(t, 4700, 12800) * envelope(t, length * .17, length * .74)
    place(kit, at, x, gain, pan, .012)


def backbeat(at, gain):
    t = time(.39)
    x = .54 * np.sin(TAU * (181 * t + .32 * (1 - np.exp(-t * 50)))) * np.exp(-27 * t)
    x += .39 * air(t, 850, 7100) * np.exp(-18 * t)
    x += .26 * air(t, 275, 1650) * np.exp(-33 * t)
    place(kit, at, x * envelope(t, .0015, .033), gain, -.15)


def drive(at, notes, gain):
    for i, note in enumerate(notes.split()):
        weight = (1, .46, .59, .88, .51, .6, .85, .47)[i % 8]
        guitar(at + .25 * i, note, .23, weight * gain, -.54, mute=True)
        brush(at + .25 * i + .008, gain * (.15 if i % 2 else .064), .53)


def theme(at, full, short_end=False):
    """Highway 1 signature motif: dotted pickup, leap to the ninth, step down."""
    phrase = [(0, "F#4", .75), (.75, "A4", .25), (1, "E5", .75), (1.75, "D5", .75),
              (2.5, "B4", .5), (3, "A4", .75), (3.75, "F#4", .25)]
    if full:
        phrase += [(4, "A4", .5), (4.5, "C#5", .5), (5, "D5", 2.15)]
    elif short_end:
        phrase = phrase[:6]
    else:
        phrase += [(4, "A4", .5), (4.5, "D5", .75), (5.25, "C#5", .5), (5.75, "B4", .25)]
    for offset, note, length in phrase:
        accent = 1.17 if offset in (0, 1, 5) else 1
        when = at + offset
        guitar(when, note, length + .14, (.278 if full else .205) * accent, -.09, lead,
               slide=-.058 if offset in (1, 4.5) else 0)
        bow(when, note, length + .035, (.174 if full else .082) * accent, .11,
            min(.115, length * .32), lead, .87 if full else .57)
        if full:
            guitar(when + .016, note[:-1] + str(int(note[-1]) - 1), length + .29, .13, .57, lead)


# --- Natural soundscape: Golden Gate foghorn, bay gulls, coastal surf & wind ---
def foghorn(at, duration=2.2, gain=.065, pan=-.22):
    """Two-tone diaphone bay foghorn (D3/F#2 character) with air breath."""
    t = time(duration)
    f0 = 146.83  # D3 — harmonizes naturally with the D-major fog pad
    # Subtle pneumatic drop at release like a real Golden Gate diaphone.
    bend = 1 - .022 * rise((t - (duration - .35)) / .32)
    ph = TAU / SR * np.cumsum(f0 * bend)
    x = (.72 * np.sin(ph) + .45 * np.sin(2 * ph + .2)
         + .24 * np.sin(3 * ph) + .12 * np.sin(4 * ph))
    x = filt(x, 620, "lowpass")
    x += .06 * air(t, 180, 680)
    env = rise(t / .24) * rise((duration - t) / .48)
    place(ambient, at, x * env, gain, pan, spread=0)


def gull(at, gain=.019, pan=.48, base=770):
    """Distant coastal gull call gliding over the strait."""
    t = time(1.25)
    x = np.zeros_like(t)
    for onset, dur, f0 in ((0.0, .62, base), (.74, .44, base - 55)):
        i0 = round(onset * SR)
        tt = time(dur)
        u = tt / dur
        pitch = f0 + 420 * np.sin(np.pi * np.sqrt(u)) - 170 * u + 16 * np.sin(72 * tt)
        ph = TAU / SR * np.cumsum(pitch)
        call = np.sin(np.pi * u) * (.65 * np.sin(ph) + .28 * np.sin(2 * ph) + .10 * np.sin(3 * ph))
        x[i0:i0 + len(call)] += call
    x = filt(x, (500, 3800), "bandpass")
    place(ambient, at, x, gain, pan, spread=0)


def surf_bed(at, duration, gain, pan=0):
    """Rolling Pacific surf and coastal air bed."""
    t = time(duration)
    swell = .55 + .45 * np.sin(TAU * .16 * t + .4)
    low_wash = air(t, 70, 320) * (.55 + .45 * swell)
    foam = air(t, 650, 2600) * (.22 + .78 * swell * swell) * .35
    x = (low_wash + foam) * envelope(t, .8, 1.1)
    place(ambient, at, x, gain, pan, spread=0)


def act1_fog():
    """0.0 - 8.0 s: Golden Gate towers in fog (0-5.5), headlamps come on (5.5-8.0)."""
    chord(0, 4.0, "D3 A3 E4 F#4", .034, 1.35, .18)
    chord(3.6, 2.3, "G2 D3 B3 F#4", .040, .65, .24)
    chord(5.5, 2.6, "A2 E3 B3 D4", .048, .35, .34)
    for at, note, gain in [
        (.42, "D3", .102), (1.0, "A3", .078), (1.75, "E4", .088),
        (2.5, "F#4", .092), (3.5, "B3", .094), (4.25, "A4", .090),
        (5.0, "F#4", .080), (5.5, "E4", .112), (6.0, "A4", .125),
        (6.5, "E4", .082), (7.0, "D4", .086), (7.5, "C#4", .076),
    ]:
        guitar(at, note, 2.6, gain, -.34 if at < 3.5 else .36)
    # Deep pulse enters cleanly on 5.5 s cut (headlamps) & 6.0 s lamp-on beat.
    drum(5.5, .24, 52, .32)
    low(5.5, "A1", 2.4, .17)
    drum(6.0, .18, 62, .20)
    # Bay foghorn, gulls and gentle strait swell.
    foghorn(1.1, 2.3, .062, -.28)
    foghorn(4.5, 1.8, .032, .35)
    gull(2.6, .016, .52, 780)
    gull(6.7, .012, -.45, 730)
    surf_bed(0.0, 8.2, .018, -.12)


def act2_gate():
    """8.0 - 16.5 s: Hands on wheel (8.0), pulling away (10.5), bridge deck in first sun (12.5)."""
    # 8.0 - 10.5: Interior pulse tightening as the driver takes the wheel.
    drum(8.0, .38, 49, .34)
    chord(8.0, 2.55, "B2 F#3 A3 D4", .048, .22, .36)
    low(8.0, "B1", 1.45, .20)
    low(9.5, "A1", .95, .18, "G1")
    drive(8.0, "B2 F#3 B3 F#3 D3 F#3 A3 F#3 B2 F#3", .115)
    for at in (8.5, 9.0, 9.5, 10.0):
        drum(at, .26 if at in (9.0, 10.0) else .18)
    backbeat(9.0, .095)
    backbeat(10.0, .115)

    # 10.5 - 12.5: Pulling away at road height — full beat drops in!
    drum(10.5, .44, 48, .35)
    chord(10.5, 2.05, "G2 D3 B3 E4", .056, .18, .48)
    low(10.5, "G1", 1.2, .235)
    low(11.75, "A1", .72, .205, "D2")
    drive(10.5, "G2 D3 G3 B3 D3 A3 B3 D3", .142)
    for at in (11.25, 11.5, 12.0, 12.25):
        drum(at, .28 if at == 11.5 else .22)
    backbeat(11.0, .155)
    backbeat(12.0, .175)

    # 12.5 - 16.5: Along the deck between the cables in first golden morning sun!
    chord(12.5, 2.08, "D3 A3 F#4 A4", .062, .16, .66)
    chord(14.5, 2.04, "A2 E3 C#4 E4", .058, .18, .62)
    for i, (root, fifth, pattern) in enumerate([
        ("D1", "A1", "D3 A3 D4 F#4 A3 D4 E4 A3"),
        ("A1", "E2", "A2 E3 A3 C#4 E3 A3 B3 E3"),
    ]):
        at = 12.5 + 2 * i
        low(at, root, .75, .24)
        low(at + 1.0, fifth, .85, .20)
        drive(at, pattern, .152)
        drum(at, .44, 50)
        drum(at + .75, .25)
        drum(at + 1.5, .30)
        backbeat(at + 1.0, .175)
        brush(at + 1.75, .028, -.38, .19)
    # Bright rising acoustic motif answering the sunrise on the towers.
    for at, note, dur in [
        (12.5, "F#4", .75), (13.25, "A4", .75), (14.0, "D5", .5),
        (14.5, "C#5", .75), (15.25, "A4", .75), (16.0, "B4", .5),
    ]:
        guitar(at, note, dur + .18, .195, .14, lead)
        bow(at, note, dur + .08, .085, -.14, .12, lead, .68)


def act3_city():
    """16.5 - 22.0 s: 19th Avenue green signals (16.5), row houses (19.0), tram/wheel (20.5)."""
    # Snappy urban fast-cut burst #1 with crisp hits on 16.5, 19.0, 20.5.
    chord(16.5, 2.55, "F#2 A2 D3 A3", .056, .15, .58)
    chord(19.0, 1.55, "G2 D3 B3 E4", .062, .14, .65)
    chord(20.5, 1.52, "A2 E3 A3 C#4", .068, .12, .78)

    # 16.5 - 19.0 (2.5 s)
    low(16.5, "F#1", .75, .23)
    low(17.5, "A1", .75, .20)
    low(18.5, "B1", .48, .21)
    drive(16.5, "D3 A3 D4 A3 F#3 A3 D4 E3 D3 A3", .156)
    for at in (16.5, 17.25, 17.5, 18.0, 18.5):
        drum(at, .43 if at == 16.5 else .28, 52)
    backbeat(17.0, .175)
    backbeat(18.0, .185)

    # 19.0 - 20.5 (1.5 s fast cut)
    drum(19.0, .45, 50)
    low(19.0, "G1", .75, .24)
    low(19.75, "D2", .72, .21)
    drive(19.0, "G2 D3 G3 B3 D3 B3", .162)
    backbeat(19.5, .19)
    drum(20.0, .32)

    # 20.5 - 22.0 (1.5 s fast cut surging into tunnel exit!)
    drum(20.5, .46, 52)
    low(20.5, "A1", .75, .25)
    low(21.25, "A1", .70, .26, "D2")
    drive(20.5, "A2 E3 A3 C#4 E4 C#4", .170)
    backbeat(21.0, .20)
    drum(21.5, .36, 78, .14)
    drum(21.75, .34, 96, .12)
    brush(21.0, .042, .28, 1.0)
    bow(21.0, "E5", .98, .095, -.25, .65, bright=.85)


def act4_coast_opens():
    """22.0 - 32.0 s: Devil's Slide tunnel exit (22.0), driver (26.0), headlands (28.5)."""
    # 22.0 - 26.0: MAIN THEME bursts out as the coast opens!
    theme(22.0, False, short_end=True)
    chord(22.0, 2.08, "D3 A3 F#4 A4", .068, .14, .78)
    chord(24.0, 2.02, "G2 D3 B3 E4", .066, .16, .74)
    for i, (root, fifth, pattern) in enumerate([
        ("D1", "A1", "D3 A3 D4 A3 F#3 A3 D4 E3"),
        ("G1", "D2", "G2 D3 G3 B3 D3 A3 B3 D3"),
    ]):
        at = 22.0 + 2 * i
        low(at, root, .72, .26)
        low(at + 1.0, fifth, .82, .21)
        drive(at, pattern, .164)
        drum(at, .48, 48, .28)
        drum(at + .75, .28)
        drum(at + 1.5, .32)
        backbeat(at + 1.0, .195)
        brush(at + 1.75, .030, -.36, .20)
    brush(22.0, .044, .22, 1.15)

    # 26.0 - 28.5: Intimate focus inside glass (driver through windscreen).
    bow(26.0, "A4", 2.48, .054, -.09, .26, lead, .28)
    for i in range(5):
        drum(26.0 + .5 * i, .185 if i % 2 == 0 else .105, 57, .125)
        if i % 2 == 0:
            low(26.0 + .5 * i, "D2", .38, .095)

    # 28.5 - 32.0: Headlands & Pacific surf from above (3.5 s sweeping lift).
    drum(28.5, .44, 49, .30)
    chord(28.5, 2.0, "G2 D3 B3 F#4", .062, .18, .66)
    chord(30.5, 1.55, "A2 E3 A3 D4", .064, .16, .72)
    low(28.5, "G1", 1.2, .24)
    low(29.75, "B1", .70, .20)
    low(30.5, "A1", 1.45, .23, "D2")
    drive(28.5, "G2 D3 G3 B3 D3 G3 A3 E3 A2 E3 A3 C#4 E3 A3", .152)
    for at in (29.25, 30.0, 30.5, 31.25, 31.5):
        drum(at, .36 if at == 30.5 else .26)
    backbeat(29.5, .17)
    backbeat(31.0, .185)
    for at, note, dur in [(28.5, "B4", .75), (29.25, "D5", .75), (30.0, "E5", .5),
                          (30.5, "C#5", .75), (31.25, "A4", .75)]:
        guitar(at, note, dur + .16, .185, -.12, lead)
    surf_bed(22.0, 10.5, .020, .15)


def act5_coast_gold():
    """32.0 - 43.0 s: Farm rows (32.0), redwoods (35.0), wet wheel (38.5), Pigeon Point (41.0)."""
    # 32.0 - 35.0: Warm coastal farm rows in afternoon gold.
    drum(32.0, .43, 50, .28)
    chord(32.0, 1.58, "D3 A3 E4 F#4", .058, .18, .60)
    chord(33.5, 1.55, "G2 D3 B3 F#4", .060, .18, .64)
    low(32.0, "D1", 1.4, .23)
    low(33.5, "G1", 1.4, .235)
    drive(32.0, "D3 A3 D4 F#4 A3 D4 G2 D3 G3 B3 D3 G3", .150)
    for at in (32.75, 33.5, 34.25):
        drum(at, .34 if at == 33.5 else .25)
    backbeat(33.0, .165)
    backbeat(34.5, .175)
    for at, note, dur in [(32.0, "F#4", .75), (32.75, "E4", .75), (33.5, "D4", .75),
                          (34.25, "G4", .75)]:
        guitar(at, note, dur + .2, .18, .22, lead)

    # 35.0 - 38.5: Big Sur River redwoods — low, slow cathedral with sunbeams.
    # Pull back the busy drive into tall warm strings, resonant low drum on the
    # cut, and sunlit acoustic notes drifting down through the canopy.
    drum(35.0, .44, 46, .34)
    chord(35.0, 2.08, "B2 F#3 A3 D4 F#4", .064, .18, .50)
    chord(37.0, 1.56, "G2 D3 A3 B3 F#4", .062, .18, .56)
    low(35.0, "B1", 1.9, .24)
    low(37.0, "G1", 1.45, .235, "E1")
    for at in (36.0, 37.0, 38.0):
        drum(at, .32 if at == 37.0 else .24, 48, .26)
    backbeat(36.0, .125)
    backbeat(37.5, .145)
    for i in range(14):
        brush(35.0 + .25 * i, .016 if i % 2 else .024, .35 if i % 2 else -.35, .12)
    for at, note, dur, pan in [
        (35.0, "F#4", .90, -.18), (35.5, "A4", .75, .20), (36.0, "D5", 1.0, -.12),
        (36.5, "B4", .75, .24), (37.0, "A4", .85, -.16), (37.5, "F#4", .75, .18),
        (38.0, "E4", .60, -.10),
    ]:
        guitar(at, note, dur + .25, .205 if at in (35.0, 36.0, 37.0) else .165, pan, lead)
        if at in (35.0, 36.0, 37.0):
            bow(at, note, dur + .12, .088, -pan, .14, lead, .62)
    surf_bed(35.0, 3.6, .012, 0.0)

    # 38.5 - 41.0: Wheel over centre line in the wet (FAST BURST #2 begins).
    s = 3.5
    drum(35.0 + s, .46, 48, .26)
    chord(35.0 + s, 1.55, "E3 G3 B3 D4", .056, .15, .64)
    chord(36.5 + s, 1.05, "F#3 A3 D4 E4", .060, .14, .70)
    low(35.0 + s, "E1", 1.4, .24)
    low(36.5 + s, "F#1", .95, .24, "G1")
    drive(35.0 + s, "E3 B3 E4 B3 G3 B3 F#3 A3 D4 A3", .168)
    for at in (35.75, 36.0, 36.5, 37.0):
        drum(at + s, .36 if at == 36.5 else .27)
    backbeat(35.5 + s, .185)
    backbeat(36.5 + s, .195)
    brush(35.0 + s, .034, .42, .45)

    # 41.0 - 43.0: Pigeon Point white lighthouse & turning beam.
    drum(37.5 + s, .45, 50, .28)
    chord(37.5 + s, 2.05, "G2 D3 B3 F#4", .066, .14, .76)
    low(37.5 + s, "G1", 1.15, .25)
    low(38.75 + s, "A1", .72, .23)
    drive(37.5 + s, "G2 D3 G3 B3 D3 A3 B3 D3", .162)
    backbeat(38.0 + s, .185)
    backbeat(39.0 + s, .195)
    drum(38.5 + s, .32)
    for at, note, dur in [(37.5, "D5", .75), (38.25, "B4", .75), (39.0, "A4", .5)]:
        guitar(at + s, note, dur + .22, .21, -.18, lead)
        bow(at + s, note, dur + .1, .09, .18, .10, lead, .78)


def act6_bixby_and_title():
    """43.0 - 63.0 s: Plate SUR221B (43.0), Cliffs heli (45.0), Dusk approach (48.0), STOP, Bixby (49.5), Title (53.0)."""
    s = 3.5
    # 43.0 - 45.0: Plate SUR221B (tight climb).
    drum(39.5 + s, .44, 52, .25)
    chord(39.5 + s, 1.05, "E3 G3 B3 D4", .048, .18, .50)
    chord(40.5 + s, 1.05, "F#3 A3 D4 E4", .056, .18, .64)
    low(39.5 + s, "E1", .95, .21)
    low(40.5 + s, "F#1", .95, .23)
    for at, note in [(39.5, "B3"), (40.0, "D4"), (40.5, "E4"), (41.0, "F#4")]:
        guitar(at + s, note, .90, .14, .22 if at % 1 == 0 else -.22, lead)
    drum(40.0 + s, .22, 82, .16)
    drum(40.5 + s, .36, 54)
    drum(41.0 + s, .26, 92, .15)

    # 45.0 - 48.0: Cliff road from a helicopter (soaring build!).
    for i, (root, notes, line) in enumerate([
        ("G1", "G2 D3 B3 F#4", "G4 A4"),
        ("A1", "A2 E3 A3 D4", "B4 C#5"),
        ("B1", "B2 F#3 D4 F#4", "D5 E5"),
    ]):
        at = 41.5 + s + i
        chord(at, 1.18, notes, .054 + i * .011, .22, .62 + .12 * i)
        low(at, root, .98, .22 + .025 * i)
        drum(at, .36 + i * .04, 52)
        for j, note in enumerate(line.split()):
            guitar(at + .5 * j, note, .92, .145 + i * .022, (-1) ** j * .25, lead)
        drum(at + .5, .22 + i * .03, 86 + i * 8, .15)
        drum(at + .75, .20, 118, .12)
        brush(at + .75, .034, -.45)

    # 48.0 - 49.05: Dusk approach with headlamps -> breathless STOP before Bixby!
    drum(44.5 + s, .48, 50, .24)
    chord(44.5 + s, 1.05, "A2 E3 A3 C#4 E4", .072, .12, .90)
    low(44.5 + s, "A1", .95, .26)
    guitar(44.5 + s, "E5", 1.0, .18, -.20, lead)
    bow(44.5 + s, "E5", 1.02, .105, -.35, .55, bright=.92)
    drum(45.0 + s, .34, 96, .13)
    brush(44.52 + s, .038, .30, 1.02)

    # 49.5 - 53.0: THE REVEAL OF BIXBY CREEK BRIDGE (3.5 s heroic theme climax!)
    # Note: theme starts at 49.5, reaching the high leap & resolving right on 53.0!
    hero = [
        (0.0, "F#4", .5), (.5, "A4", .5), (1.0, "E5", .75),
        (1.75, "D5", .75), (2.5, "B4", .5), (3.0, "C#5", .5),
        (3.5, "D5", 2.35),
    ]
    for offset, note, dur in hero:
        accent = 1.20 if offset in (0.0, 1.0, 3.5) else 1.0
        when = 46.0 + s + offset
        guitar(when, note, dur + .16, .285 * accent, -.09, lead,
               slide=-.058 if offset in (1.0, 3.0) else 0)
        bow(when, note, dur + .05, .178 * accent, .11, min(.11, dur * .32), lead, .89)
        guitar(when + .016, note[:-1] + str(int(note[-1]) - 1), dur + .30, .135, .57, lead)

    for at, dur, root, passing, notes, riff in [
        (46.0 + s, 2.0, "G1", "A1", "G2 D3 B3 E4 A4", "G2 D3 G3 B3 D3 G3 A3 E3"),
        (48.0 + s, 1.5, "B1", "A1", "B2 F#3 D4 A3 F#4", "B2 F#3 A3 D4 A2 E3"),
    ]:
        chord(at, dur + .14, notes, .062, .12, .90)
        drive(at, riff, .182)
        low(at, root, .70, .295)
        drum(at, .47, 48, .29)
        if dur == 2.0:
            low(at + .75, root, .45, .215)
            low(at + 1.25, passing, .70, .21)
            for beat, strength in ((.75, .34), (1.25, .30), (1.5, .32)):
                drum(at + beat, strength)
            for beat in (.5, 1.5):
                backbeat(at + beat, .21)
            brush(at + 1.75, .036, -.35, .26)
        else:
            low(at + .75, passing, .70, .26, "D2")
            backbeat(at + .5, .215)
            backbeat(at + 1.0, .235)
            drum(at + 1.25, .29, 88, .12)
    brush(46.0 + s, .044, .21, 1.25)

    # 53.0 - 63.0: TITLE IN THE SKY ("Highway 1") + serene dusk outro into menu!
    drum(49.5 + s, .72, 41, .56)
    drum(49.5 + s, .25, 76, .39)
    backbeat(49.5 + s, .27)
    brush(49.5 + s, .052, -.39, 1.95)
    low(49.5 + s, "D1", 2.45, .35)
    low(49.5 + s, "D2", 1.85, .215)
    chord(49.5 + s, 2.95, "D3 A3 F#3 A4 E4 F#4", .105, .09, 1.0)
    for i, note in enumerate("D3 A3 D4 F#4 A4".split()):
        guitar(49.5 + s + .014 * i, note, 2.85, .20, -.55)

    low(52.0 + s, "G1", 2.0, .185)
    chord(52.0 + s, 2.4, "G2 D3 B3 F#4", .062, .34, .38)
    chord(54.2 + s, 5.2, "D3 A3 E4 F#4", .042, .62, .16)
    for at, note, gain in [
        (51.75, "F#4", .142), (52.25, "A4", .114), (53.0, "E4", .116),
        (54.0, "D3", .118), (54.5, "A3", .090), (55.25, "F#4", .098),
        (56.0, "E4", .084), (57.0, "D4", .104), (58.0, "A3", .060),
    ]:
        guitar(at + s, note, 3.0, gain, .32 if at < 53.5 else -.26)
    surf_bed(46.0 + s, 13.4, .022, .18)
    gull(53.4 + s, .012, -.42, 740)


def hall():
    t = time(3.9)
    ir = []
    for side in (-1, 1):
        noise = rng.standard_normal(len(t))
        tail = (filt(noise, 2100) * np.exp(-t * 1.84)
                + .19 * noise * np.exp(-t * 3.95)) * rise((t - .024) / .068)
        tail *= .0081
        for ms, offset, level in [(17, 2, .29), (32, -5, -.21), (46, 3, .22),
                                  (58, -7, .166), (78, 8, -.125), (91, -3, .11)]:
            tail[round((ms + side * offset) * SR / 1000)] += level
        ir.append(tail)
    return filt(np.stack(ir, axis=1), 145, "highpass")


def mix():
    impulse = hall()

    def wet(send):
        return signal.oaconvolve(send.mean(axis=1, keepdims=True), impulse, axes=0)[:LENGTH]

    strings = filt(pads, 115, "highpass") * duck[:, None]
    rhythm = filt(guitars, 106, "highpass")
    melody = filt(lead, 155, "highpass")
    nature = filt(ambient, 48, "highpass")
    distant = np.interp(clock, [0, 5.5, 8.0, 53.0, 56.5], [1.45, 1.15, .42, .52, 1.35])[:, None]
    backing = (strings + rhythm + bass + nature
               + wet(.77 * strings + distant * rhythm + .33 * kit + .55 * nature))
    melody += wet(.54 * melody)

    # Close the room on the cut to the driver through the windscreen (26.0 s).
    room = 1 - .91 * rise((clock - 25.74) / .256) * (1 - rise((clock - 26.0) / .33))
    melody *= room[:, None]
    backing *= room[:, None]
    backing += kit

    # Breathless STOP before the Bixby Bridge reveal (49.05 - 49.5 s).
    gain = (1 - rise((clock - 49.02) / .14)) + rise((clock - 49.499) / .001)
    gain *= rise(clock / .09) * rise((63 - clock) / 3.5)
    return tuple(filt(stem * gain[:, None], 24, "highpass") for stem in (melody, backing))


def master(x):
    excess = np.maximum(np.abs(x) - .53, 0)
    x = x + np.sign(x) * (.405 * np.tanh(excess / .405) - excess)
    x = filt(x, 15, "highpass")
    peak = maximum_filter1d(np.max(np.abs(x), axis=1), size=1921)
    env = (1 + (peak / .82) ** 8) ** (-1 / 8)
    window = np.hanning(1681)
    smooth = signal.oaconvolve(env - 1, window / window.sum(), mode="same") + 1
    return (x * smooth[:, None]).astype("<f4")


def encode(mix_audio):
    read_pcm = ["ffmpeg", "-nostats", "-f", "f32le", "-ar", str(SR), "-ac", "2", "-i", "-"]
    trim = 1.0
    for _ in range(5):
        pcm = master(mix_audio * trim).tobytes()
        meter = subprocess.run(read_pcm + ["-af", "ebur128=framelog=verbose", "-f", "null", "-"],
                               input=pcm, capture_output=True, timeout=45, check=True)
        lufs = float(re.search(rb"I:\s*(-?[\d.]+) LUFS", meter.stderr)[1])
        print(f"Trim {trim:.3f}   {lufs} LUFS")
        if abs(-16 - lufs) <= .1:
            break
        trim *= 10 ** ((-16 - lufs) / 20)
    # 144 kbps AAC-LC keeps 60 s stereo cleanly under 1.3 MB (~1.08 MB).
    subprocess.run(read_pcm + ["-v", "error", "-y", "-c:a", "aac", "-b:a", "144k",
                               "-movflags", "+faststart", str(OUT)], input=pcm,
                   timeout=60, check=True)


def main():
    SCRATCH.mkdir(exist_ok=True)
    OUT.parent.mkdir(parents=True, exist_ok=True)
    act1_fog()
    act2_gate()
    act3_city()
    act4_coast_opens()
    act5_coast_gold()
    act6_bixby_and_title()
    melody, backing = mix()
    np.save(SCRATCH / "melody.npy", melody.astype("f4"))
    np.save(SCRATCH / "backing.npy", backing.astype("f4"))
    encode(melody + backing)


if __name__ == "__main__":
    main()
