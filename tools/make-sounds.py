#!/usr/bin/env python3
"""Makes the game's sounds.

Every sound is built here from noise and sine waves: nothing is sampled. Each
one is modelled on the 1995 sound it replaces (kept in
resources/sounds/original): the same length, pitch and shape, as measured
from that recording, but made at 44.1 kHz and 16 bits with the full range a
modern speaker can play.

    python3 tools/make-sounds.py [output folder]

The output folder is resources/sounds unless one is given. Needs numpy and
scipy. The same sounds come out on every run.
"""

import os
import sys
import wave

import numpy as np
from scipy import signal

RATE = 44100


# The building blocks.

def clock(length):
    """The time of every sample of a sound that lasts `length` seconds."""
    return np.arange(int(round(length * RATE))) / RATE


def unit(sound):
    """The sound with its loudest sample at full scale."""
    peak = np.abs(sound).max()
    return sound / peak if peak > 0.0 else sound


class Noise:
    """Random signals, the same ones on every run."""

    def __init__(self, seed):
        self.random = np.random.default_rng(seed)

    def white(self, count):
        return self.random.uniform(-1.0, 1.0, count)

    def coloured(self, count, slope):
        """Noise whose power falls as 1 / frequency ** slope (1 pink, 2 brown)."""
        spectrum = np.fft.rfft(self.white(count))
        frequency = np.fft.rfftfreq(count, 1.0 / RATE)
        spectrum[1:] /= np.maximum(frequency[1:], 20.0) ** (slope / 2.0)
        spectrum[0] = 0.0
        return unit(np.fft.irfft(spectrum, count))

    def pink(self, count):
        return self.coloured(count, 1.0)

    def brown(self, count):
        return self.coloured(count, 2.0)

    def wobble(self, count, speed, low=0.0, high=1.0):
        """A slow random drift between `low` and `high`, at about `speed` Hz."""
        drift = lowpass(self.white(count), speed, order=2)
        drift = (drift - drift.min()) / (drift.max() - drift.min())
        return low + (high - low) * drift


def filtered(sound, kind, edges, order):
    sections = signal.butter(order, edges, kind, fs=RATE, output="sos")
    return signal.sosfilt(sections, sound)


def lowpass(sound, edge, order=2):
    return filtered(sound, "lowpass", edge, order)


def highpass(sound, edge, order=2):
    return filtered(sound, "highpass", edge, order)


def band(sound, low, high, order=2):
    return filtered(sound, "bandpass", [low, high], order)


def moving(sound, frequency, sharpness, kind="band"):
    """A filter whose frequency changes from sample to sample."""
    g = np.tan(np.pi * np.minimum(frequency, RATE * 0.45) / RATE).tolist()
    k = 1.0 / sharpness
    out = []
    s1 = s2 = 0.0
    for x, gi in zip(sound.tolist(), g):
        a1 = 1.0 / (1.0 + gi * (gi + k))
        a2 = gi * a1
        v3 = x - s2
        v1 = a1 * s1 + a2 * v3
        v2 = s2 + a2 * s1 + gi * a2 * v3
        s1 = 2.0 * v1 - s1
        s2 = 2.0 * v2 - s2
        out.append(k * v1 if kind == "band" else v2)
    return np.array(out)


def glide(time, start, end, over):
    """A frequency that slides from `start` to `end` in `over` seconds, then stays."""
    return start * (end / start) ** np.minimum(time / over, 1.0)


def through(time, points):
    """A line through (time, value) points."""
    times, values = zip(*points)
    return np.interp(time, times, values)


def fading(time, life, attack=0.002):
    """Rises in `attack` seconds, then dies away with a time constant of `life`."""
    return np.minimum(time / attack, 1.0) * np.exp(-time / life)


def swell(time, rise, fall):
    """Comes up smoothly in `rise` seconds and dies away as smoothly in `fall`."""
    up = 0.5 - 0.5 * np.cos(np.pi * np.minimum(time / rise, 1.0))
    down = 0.5 + 0.5 * np.cos(np.pi * np.clip((time - rise) / fall, 0.0, 1.0))
    return up * down


def bursts(noise, count, chance, life):
    """Sudden little peaks that die away: how often per sample, and how fast."""
    hits = np.where(noise.random.uniform(0.0, 1.0, count) < chance, noise.random.uniform(0.3, 1.0, count), 0.0)
    return signal.lfilter([1.0], [1.0, -np.exp(-1.0 / (life * RATE))], hits)


def tone(frequency):
    """A sine wave that follows a frequency given for every sample."""
    return np.sin(2.0 * np.pi * np.cumsum(frequency) / RATE)


def harmonics(frequency, weights, top=16000.0):
    """A tone and its overtones; weights[0] is the tone itself."""
    phase = 2.0 * np.pi * np.cumsum(frequency) / RATE
    highest = np.max(frequency)
    out = np.zeros(len(phase))
    for number, weight in enumerate(weights, start=1):
        if number * highest < top and weight != 0.0:
            out += weight * np.sin(number * phase)
    return out


def struck(time, partials):
    """Something hard being hit: partials are (frequency, life, loudness)."""
    out = np.zeros(len(time))
    for frequency, life, loudness in partials:
        out += loudness * np.exp(-time / life) * np.sin(2.0 * np.pi * frequency * time)
    return out


def add(mix, sound, at=0.0, loudness=1.0):
    """Adds a sound into a longer one, `at` seconds in."""
    start = int(round(at * RATE))
    end = min(len(mix), start + len(sound))
    if end > start:
        mix[start:end] += loudness * sound[:end - start]


def seamless(sound, overlap):
    """A loop: the last `overlap` samples are folded into the first, so that
    the end runs into the start. For noise, whose two ends are unrelated."""
    rise = np.sin(0.5 * np.pi * np.arange(overlap) / overlap)
    out = sound[:-overlap].copy()
    out[:overlap] = out[:overlap] * rise + sound[-overlap:] * rise[::-1]
    return out


def squash(sound, drive):
    """Rounds the peaks off, the way a loud real sound saturates."""
    return np.tanh(drive * sound) / np.tanh(drive)


# The sounds.

def flap(seed, pitch):
    """One beat of a wing: the air swept up and back down, and its hiss.

    It is all moving air. Nothing in it is struck, so nothing rings. The hiss
    above 5 kHz is what makes it crisp: without it the flap sounds muffled.
    """
    length = 0.16
    time = clock(length)
    noise = Noise(seed)
    count = len(time)
    centre = through(time, [(0.0, 500.0 * pitch), (0.35 * length, 2500.0 * pitch), (length, 800.0 * pitch)])
    sweep = unit(moving(noise.pink(count), centre, 1.0) * swell(time, 0.3 * length, 0.7 * length))
    hiss = unit(highpass(noise.pink(count), 5000.0 * pitch)) * swell(time, 0.3 * length, 0.6 * length)
    return sweep + 0.5 * hiss


def stone(seed, crack, drag):
    """Stone hit, dragged over, or both.

    Stone is too heavy to ring, so this is noise only: a dull crack with
    weight behind it, and grit.
    """
    time = clock(0.12)
    noise = Noise(seed)
    count = len(time)
    snap = band(noise.pink(count), 300.0, 5000.0) * fading(time, 0.010, 0.0005)
    weight = lowpass(noise.white(count), 240.0) * fading(time, 0.018, 0.001)
    grit = band(noise.pink(count), 400.0, 4500.0) * (0.3 + 0.7 * noise.wobble(count, 250.0) ** 2)
    grit = grit * through(time, [(0.0, 0.0), (0.004, 1.0), (0.04, 0.6), (0.12, 0.0)])
    return crack * unit(snap) + 0.4 * unit(weight) + drag * unit(grit)


def egg():
    """An egg knocking on stone: small, dull and soft. Noise only, so nothing rings."""
    time = clock(0.06)
    noise = Noise(21)
    count = len(time)
    knock = band(noise.pink(count), 300.0, 2200.0) * fading(time, 0.009, 0.0015)
    shell = band(noise.white(count), 2500.0, 9000.0) * fading(time, 0.003, 0.0005)
    return unit(knock) + 0.25 * unit(shell)


def walk():
    """A talon set down on stone."""
    time = clock(0.07)
    noise = Noise(11)
    tap = struck(time, [(450.0, 0.012, 1.0), (780.0, 0.010, 0.8), (1520.0, 0.007, 0.4), (2850.0, 0.005, 0.25)])
    click = band(noise.white(len(time)), 2000.0, 8000.0) * fading(time, 0.002, 0.0003)
    thud = np.sin(2.0 * np.pi * 140.0 * time) * fading(time, 0.012, 0.001)
    return unit(tap) + 0.35 * unit(click) + 0.3 * thud


def clash():
    """Two lances meeting level: metal on metal, a hard bright knock that
    rings for a moment.

    The one sound here that is meant to ring. Two steel shafts, close in
    pitch but not the same, and the crack of the hit itself.
    """
    time = clock(0.45)
    noise = Noise(12)
    one = struck(time, [
        (1240.0, 0.07, 0.5), (1870.0, 0.09, 1.0), (2930.0, 0.11, 0.8), (4410.0, 0.07, 0.6),
        (6150.0, 0.05, 0.45), (8270.0, 0.035, 0.3), (10900.0, 0.02, 0.2)])
    two = struck(time, [(2240.0, 0.07, 0.8), (3510.0, 0.08, 0.7), (5280.0, 0.05, 0.5), (7390.0, 0.035, 0.35)])
    crack = band(noise.white(len(time)), 2500.0, 12000.0) * fading(time, 0.004, 0.0003)
    return (unit(one + two) + 0.5 * unit(crack)) * np.minimum(time / 0.0005, 1.0)


def skid():
    """Claws dragged over stone, as a loop: the game keeps it going while the
    bird skids and turns it down as the bird slows.

    Grit that catches and slips about 190 times a second. Two seconds of
    it, so that the ear finds no pattern in the repeat.
    """
    length, seam = 2.0, 0.1
    time = clock(length + seam)
    noise = Noise(13)
    count = len(time)
    grit = (unit(band(noise.white(count), 900.0, 1500.0))
            + 0.6 * unit(band(noise.white(count), 3200.0, 4200.0))
            + 0.25 * unit(highpass(noise.white(count), 6000.0)))
    catches = np.cumsum(190.0 * (1.0 + 0.15 * noise.wobble(count, 60.0, -1.0, 1.0))) / RATE
    slip = 0.25 + 0.75 * np.exp(-4.0 * (catches % 1.0))
    return seamless(grit * slip, int(seam * RATE))


def wall():
    """A slab of stone sliding over stone, as a loop: the game holds it while
    the wall opens.

    Noise only. The weight of the slab, the drag of stone on stone that
    catches and gives about twenty times a second, and fine grit on top.
    """
    length, seam = 2.0, 0.15
    time = clock(length + seam)
    noise = Noise(23)
    count = len(time)
    weight = unit(band(noise.brown(count), 40.0, 300.0)) * noise.wobble(count, 6.0, 0.6, 1.0)
    drag = unit(band(noise.pink(count), 300.0, 2500.0)) * (0.35 + 0.65 * noise.wobble(count, 22.0) ** 2)
    grit = unit(band(noise.white(count), 2500.0, 7000.0)) * (0.2 + 0.8 * noise.wobble(count, 60.0) ** 2)
    return seamless(0.45 * weight + drag + 0.3 * grit, int(seam * RATE))


def bird():
    """The bird's cry: a rough, bright call that rises and falls."""
    time = clock(0.40)
    noise = Noise(13)
    count = len(time)
    pitch = through(time, [
        (0.00, 1000.0), (0.02, 1066.0), (0.05, 1161.0), (0.08, 1200.0), (0.10, 1214.0),
        (0.13, 1178.0), (0.16, 1150.0), (0.19, 1246.0), (0.22, 1140.0), (0.25, 1222.0),
        (0.27, 1137.0), (0.30, 1122.0), (0.34, 1054.0), (0.40, 980.0)])
    pitch = pitch * (1.0 + 0.012 * noise.wobble(count, 80.0, -1.0, 1.0))
    voice = harmonics(pitch, [1.0 / number ** 0.8 for number in range(1, 13)])
    voice = voice * (1.0 + 0.45 * np.sin(2.0 * np.pi * 72.0 * time))
    voice = unit(voice) + 0.7 * unit(band(voice, 2000.0, 4200.0))
    breath = unit(band(noise.white(count), 1500.0, 7000.0))
    loudness = through(time, [
        (0.000, 0.0), (0.015, 0.5), (0.045, 0.95), (0.100, 1.0), (0.130, 0.85), (0.160, 0.7),
        (0.220, 0.7), (0.280, 0.62), (0.310, 0.4), (0.340, 0.2), (0.400, 0.0)])
    return squash(unit(voice) + 0.15 * breath, 2.0) * loudness


def chime(time, frequency):
    """A metal bar struck with a hard mallet."""
    bar = struck(time, [
        (frequency, 0.32, 1.0), (frequency * 2.756, 0.14, 0.6),
        (frequency * 5.404, 0.07, 0.35), (frequency * 8.933, 0.035, 0.18),
        (frequency * 2.0, 0.20, 0.15)])
    return bar * np.minimum(time / 0.001, 1.0)


def bonus():
    """Two strokes of a chime, on the old sound's two notes (E and G)."""
    time = clock(1.0)
    noise = Noise(14)
    stroke = chime(time, 659.26) + chime(time, 783.99)
    stroke = unit(stroke) + 0.2 * unit(band(noise.white(len(time)), 3000.0, 10000.0) * fading(time, 0.0015, 0.0002))
    mix = np.zeros(len(time))
    add(mix, stroke, 0.0, 0.85)
    add(mix, stroke, 0.227, 1.0)
    return mix


def boom1():
    """A skeleton landing: a thud, then the bones rattle to a stop."""
    time = clock(0.55)
    noise = Noise(15)
    count = len(time)
    thud = tone(glide(time, 180.0, 70.0, 0.04)) * fading(time, 0.07)
    thud = thud + unit(band(noise.pink(count), 150.0, 900.0)) * fading(time, 0.05)
    mix = 0.8 * unit(thud)
    clack = clock(0.08)
    for at, loudness in [(0.0, 1.0), (0.042, 0.8), (0.115, 0.7), (0.19, 0.55), (0.268, 0.4), (0.345, 0.25)]:
        size = noise.random.uniform(0.85, 1.2)
        bone = struck(clack, [
            (880.0 * size, 0.014, 1.0), (1270.0 * size, 0.012, 0.8), (1730.0 * size, 0.010, 0.6),
            (2450.0 * size, 0.008, 0.4), (3900.0 * size, 0.005, 0.3)])
        click = band(noise.white(len(clack)), 2500.0, 9000.0) * fading(clack, 0.002, 0.0003)
        add(mix, unit(bone) + 0.4 * unit(click), at, loudness)
    return squash(mix, 2.5)


def boom2():
    """A lance striking home: a hard crack, a deep punch, and debris."""
    time = clock(0.75)
    noise = Noise(16)
    count = len(time)
    click = noise.white(count) * fading(time, 0.0015, 0.0002)
    body = tone(55.0 + 265.0 * np.exp(-time / 0.045)) * fading(time, 0.14, 0.001)
    punch = squash(unit(band(noise.pink(count), 150.0, 900.0)), 3.0) * fading(time, 0.09, 0.001)
    blast = moving(noise.white(count), glide(time, 5000.0, 300.0, 0.3), 0.7, "low")
    blast = unit(blast * fading(time, 0.12, 0.001))
    sparks = np.where(noise.random.uniform(0.0, 1.0, count) < 0.004, noise.white(count), 0.0)
    debris = unit(band(sparks, 1000.0, 6000.0))
    debris = debris * through(time, [(0.0, 0.0), (0.05, 0.0), (0.12, 1.0), (0.4, 0.3), (0.7, 0.0), (0.75, 0.0)])
    return squash(0.5 * click + 0.8 * body + punch + 0.9 * blast + 0.2 * debris, 2.0)


def lightning():
    """A strike close by: the crack, the tearing sky, then the thunder rolling off."""
    time = clock(2.8)
    noise = Noise(17)
    count = len(time)

    spikes = fading(time, 0.03, 0.0005)
    for loudness in (0.7, 0.6, 0.45, 0.35, 0.3):
        at = noise.random.uniform(0.03, 0.4)
        add(spikes, fading(time, 0.02, 0.0005), at, loudness)
    crack = unit(highpass(noise.white(count), 700.0)) * spikes

    tear = unit(band(noise.white(count), 300.0, 3000.0)) * noise.wobble(count, 25.0, 0.5, 1.0)
    tear = tear * through(time, [(0.0, 0.0), (0.005, 1.0), (0.15, 0.7), (0.45, 0.35), (0.9, 0.1), (1.4, 0.0), (2.8, 0.0)])

    # The old sound is loudest a second in, as the thunder arrives.
    swell = through(time, [
        (0.0, 0.0), (0.02, 0.6), (0.4, 0.6), (0.84, 1.0), (1.7, 0.95), (1.9, 0.7),
        (2.1, 0.38), (2.3, 0.15), (2.8, 0.0)])
    rumble = noise.pink(count) + noise.brown(count)
    edge = through(time, [(0.0, 1400.0), (1.5, 300.0), (2.8, 160.0)])
    roll = unit(moving(rumble, edge, 0.7, "low")) * noise.wobble(count, 6.0, 0.6, 1.0) * swell
    growl = unit(band(noise.pink(count), 200.0, 1200.0)) * noise.wobble(count, 9.0, 0.3, 1.0) * swell
    deep = unit(band(noise.brown(count), 35.0, 90.0)) * swell

    return squash(0.8 * crack + 0.7 * tear + roll + 0.9 * growl + 0.5 * deep, 3.0)


def spawn():
    """A sphinx rising out of the stone: a low drone that climbs and opens as
    the sphinx comes up, loudest just before it stands free.

    It lasts the 1.6 seconds the sphinx takes. The voice is the old sound's,
    a buzz of odd overtones. The shape is not: the old one began at full
    loudness and faded while the sphinx grew, so the two did not belong
    together. It is also kept light, because several rise one after another.
    """
    time = clock(1.6)
    count = len(time)
    weights = [(1.0 if number % 2 else 0.25) / number for number in range(1, 200)]
    climb = glide(time, 50.0, 75.0, 1.45)  # up a fifth
    drone = np.zeros(count)
    for cents in (0.0, 7.0, -5.0):
        drone += harmonics(climb * 2.0 ** (cents / 1200.0), weights, top=12000.0)
    drone = unit(drone)
    opening = glide(time, 180.0, 480.0, 1.45)
    voice = unit(moving(drone, opening, 2.0)) + 0.35 * unit(lowpass(drone, 300.0))
    return voice * through(time, [(0.0, 0.0), (0.12, 0.2), (1.35, 1.0), (1.48, 0.85), (1.6, 0.0)])


def splash():
    """Something heavy into the lava: it goes under, sears, and the fire flares.

    There is no water in it: no spray, and nothing that drips.
    """
    time = clock(1.9)
    noise = Noise(19)
    count = len(time)

    plunge = unit(lowpass(noise.brown(count), 300.0)) + 0.6 * tone(glide(time, 130.0, 55.0, 0.12))
    plunge = plunge * fading(time, 0.11, 0.012)

    # The sear: a hard hiss that spits, like water thrown on a hot plate.
    sear = unit(highpass(noise.white(count), 2500.0)) * (0.35 + unit(bursts(noise, count, 0.003, 0.004)))
    sear = sear * fading(time, 0.45, 0.008)

    # The fire: a fluttering roar that flares up again a second in, as the
    # old sound swells a second time.
    flames = unit(band(noise.pink(count), 150.0, 1400.0)) * noise.wobble(count, 18.0, 0.15, 1.0) ** 1.5
    flames = flames * through(time, [
        (0.0, 0.0), (0.06, 1.0), (0.3, 0.75), (0.8, 0.35), (1.0, 0.45), (1.15, 0.6), (1.4, 0.3), (1.9, 0.0)])

    # Thick bubbles: low and slow, each bursting with a soft pop.
    glops = np.zeros(count)
    for at in noise.random.uniform(0.25, 1.6, 6):
        length = noise.random.uniform(0.06, 0.11)
        inside = clock(length)
        start = noise.random.uniform(90.0, 190.0)
        glop = tone(glide(inside, start, start * 1.25, length)) * swell(inside, length * 0.3, length * 0.7)
        pop = band(noise.white(len(inside)), 300.0, 1500.0) * fading(inside, 0.01, 0.002)
        add(glops, glop, at)
        add(glops, 0.3 * unit(pop), at + length * 0.8)

    embers = unit(band(bursts(noise, count, 0.0008, 0.0006), 1500.0, 7000.0))
    embers = embers * through(time, [(0.0, 0.0), (0.1, 1.0), (1.2, 0.5), (1.9, 0.0)])

    return squash(unit(plunge) + 0.75 * unit(sear) + 0.8 * unit(flames) + 0.4 * unit(glops) + 0.2 * embers, 1.5)


def note(name):
    """The frequency of a note such as "C#4"."""
    steps = {"C": -9, "D": -7, "E": -5, "F": -4, "G": -2, "A": 0, "B": 2}[name[0]]
    steps += name.count("#") + 12 * (int(name[-1]) - 4)
    return 440.0 * 2.0 ** (steps / 12.0)


def harp(time, frequency):
    """A plucked string: every overtone dies sooner than the one below it."""
    partials = []
    number = 1
    while number * frequency < 15000.0 and number <= 24:
        pluck = abs(np.sin(np.pi * number * 0.2))  # plucked a fifth of the way along
        partials.append((number * frequency, 0.9 / (1.0 + 0.25 * number), pluck / number))
        number += 1
    return struck(time, partials) * np.minimum(time / 0.002, 1.0)


def pad(time, frequency, held):
    """A soft held note, two voices slightly apart."""
    weights = [1.0 / number for number in range(1, 30)]
    voice = np.zeros(len(time))
    for cents in (4.0, -4.0):
        voice += harmonics(np.full(len(time), frequency * 2.0 ** (cents / 1200.0)), weights, top=6000.0)
    voice = lowpass(voice, 2500.0)
    return voice * through(time, [(0.0, 0.0), (0.04, 1.0), (held, 0.8), (held + 0.15, 0.0), (held + 9.0, 0.0)])


def music():
    """The game-over tune, note for note, on a harp over soft held chords."""
    step = 0.368
    chords = [  # the lowest note first
        ["G4", "C5", "F5", "G5"], ["F4", "D5", "F5", "G5"],
        ["C#4", "C#5", "D#5", "G#5"], ["C4", "C5", "D#5", "G#5"],
        ["B3", "B4", "D5", "G5"], ["G3", "G4", "D5", "G5"],
        ["F3", "F4", "C5", "F5"]]
    last = ["C5", "F5", "C6"]
    last_strokes = [(2.576, 0.7), (3.04, 1.0), (3.50, 0.8), (3.73, 0.9)]

    time = clock(5.4)
    mix = np.zeros(len(time))
    long = clock(2.2)
    for index, chord in enumerate(chords):
        at = index * step
        for place, name in enumerate(chord):
            frequency = note(name)
            add(mix, harp(long, frequency), at + 0.012 * place, 0.6 if place else 0.8)
            add(mix, pad(clock(step + 0.2), frequency, step), at, 0.22)
    for at, loudness in last_strokes:
        for place, name in enumerate(last):
            add(mix, harp(long, note(name)), at + 0.012 * place, 0.6 * loudness)
    for name in last:
        add(mix, pad(clock(2.4), note(name), 1.6), 2.576, 0.22)
    return mix * through(time, [(0.0, 1.0), (4.2, 1.0), (5.4, 0.0)])


# Each sound, and how loud its loudest moment is (1 is full scale). The
# enemies' flap is quieter than the player's, as it was. scrape2 was the
# enemies' scrape on stone; it is now the knock of a falling egg, which the
# game plays softer the slower the egg hits. screech was the short sound of a
# skid, which is the skid loop now; it is the clash of two lances.
SOUNDS = {
    "flap": (lambda: flap(105, 1.0), 0.36),
    "flap2": (lambda: flap(106, 0.84), 0.17),
    "grate": (lambda: stone(3, 1.0, 0.3), 0.7),
    "scrape2": (egg, 0.45),
    "walk": (walk, 0.55),
    "screech": (clash, 0.5),
    "skid": (skid, 0.3),
    "wall": (wall, 0.45),
    "bird": (bird, 0.9),
    "bonus": (bonus, 0.9),
    "boom1": (boom1, 0.9),
    "boom2": (boom2, 0.92),
    "lightning": (lightning, 0.95),
    "spawn": (spawn, 0.3),
    "splash": (splash, 0.9),
    "music": (music, 0.8),
}

FADE_OUT = 0.006  # seconds; a sound that stops dead clicks
LOOPS = {"skid", "wall"}  # played round and round: their ends meet, so they are left alone


def finish(sound, peak):
    """Ready to be written: no offset, silent at both ends, at its loudness."""
    sound = highpass(sound, 20.0)
    fade = int(FADE_OUT * RATE)
    sound[-fade:] *= np.linspace(1.0, 0.0, fade)
    sound[0] = 0.0
    return unit(sound) * peak


def write(path, sound):
    with wave.open(path, "wb") as out:
        out.setnchannels(1)
        out.setsampwidth(2)
        out.setframerate(RATE)
        out.writeframes(np.round(sound * 32767.0).astype("<i2").tobytes())


def main():
    here = os.path.dirname(os.path.abspath(__file__))
    folder = sys.argv[1] if len(sys.argv) > 1 else os.path.join(here, "..", "resources", "sounds")
    os.makedirs(folder, exist_ok=True)
    for name, (make, peak) in SOUNDS.items():
        sound = unit(make()) * peak if name in LOOPS else finish(make(), peak)
        write(os.path.join(folder, name + ".wav"), sound)
        print(f"{name}: {len(sound) / RATE:.2f} s")


if __name__ == "__main__":
    main()
