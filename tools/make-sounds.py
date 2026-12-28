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


def squash(sound, drive):
    """Rounds the peaks off, the way a loud real sound saturates."""
    return np.tanh(drive * sound) / np.tanh(drive)


# The sounds.

def flap(seed, pitch):
    """One beat of a big wing: a push of air, feathers, and a soft thump."""
    time = clock(0.17)
    noise = Noise(seed)
    count = len(time)
    air = moving(noise.pink(count), glide(time, 1300.0 * pitch, 500.0 * pitch, 0.10), 1.3)
    air = unit(air * fading(time, 0.036, 0.008))
    feathers = highpass(noise.white(count), 2500.0) * noise.wobble(count, 140.0, 0.3, 1.0)
    feathers = unit(feathers * fading(time, 0.024, 0.004))
    thump = tone(glide(time, 170.0 * pitch, 85.0 * pitch, 0.06)) * fading(time, 0.032, 0.005)
    return air + 0.35 * feathers + 0.3 * thump


def stone(seed, knock, scrape):
    """Stone on stone: a knock, the grit that follows it, or both."""
    time = clock(0.11)
    noise = Noise(seed)
    count = len(time)
    body = struck(time, [
        (255.0, 0.030, 0.9), (744.0, 0.022, 1.0), (1119.0, 0.018, 0.8), (1467.0, 0.014, 0.6),
        (2310.0, 0.010, 0.4), (3480.0, 0.007, 0.3), (5150.0, 0.005, 0.2)])
    crack = band(noise.white(count), 1500.0, 9000.0) * fading(time, 0.004, 0.0005)
    grit = band(noise.white(count), 900.0, 5000.0) * noise.wobble(count, 400.0) ** 2
    grit = grit * fading(time, 0.016 + 0.02 * scrape, 0.002)
    return knock * (unit(body) + 0.6 * unit(crack)) + scrape * unit(grit)


def walk():
    """A talon set down on stone."""
    time = clock(0.07)
    noise = Noise(11)
    tap = struck(time, [(450.0, 0.012, 1.0), (780.0, 0.010, 0.8), (1520.0, 0.007, 0.4), (2850.0, 0.005, 0.25)])
    click = band(noise.white(len(time)), 2000.0, 8000.0) * fading(time, 0.002, 0.0003)
    thud = np.sin(2.0 * np.pi * 140.0 * time) * fading(time, 0.012, 0.001)
    return unit(tap) + 0.35 * unit(click) + 0.3 * thud


def screech():
    """Claws skidding: grit that catches and slips about 190 times a second."""
    time = clock(0.085)
    noise = Noise(12)
    count = len(time)
    grit = (unit(band(noise.white(count), 900.0, 1500.0))
            + 0.6 * unit(band(noise.white(count), 3200.0, 4200.0))
            + 0.25 * unit(highpass(noise.white(count), 6000.0)))
    catches = np.cumsum(190.0 * (1.0 + 0.15 * noise.wobble(count, 60.0, -1.0, 1.0))) / RATE
    slip = 0.25 + 0.75 * np.exp(-4.0 * (catches % 1.0))
    return grit * slip * through(time, [(0.0, 0.0), (0.003, 1.0), (0.05, 0.8), (0.085, 0.0)])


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
    """A sphinx taking shape: a deep drone that opens up and closes again."""
    time = clock(1.6)
    noise = Noise(18)
    count = len(time)
    # The old sound is a 56 Hz buzz of odd overtones.
    weights = [(1.0 if number % 2 else 0.25) / number for number in range(1, 200)]
    drone = np.zeros(count)
    for cents in (0.0, 7.0, -5.0):
        drone += harmonics(np.full(count, 56.0 * 2.0 ** (cents / 1200.0)), weights, top=12000.0)
    drone = unit(drone)
    opening = through(time, [
        (0.0, 300.0), (0.4, 380.0), (0.55, 600.0), (0.75, 720.0), (0.95, 520.0), (1.2, 400.0), (1.6, 300.0)])
    voice = unit(moving(drone, opening, 2.5)) + 0.4 * unit(lowpass(drone, 1200.0))
    loudness = through(time, [
        (0.0, 0.0), (0.01, 1.0), (0.4, 0.93), (0.5, 0.78), (0.62, 0.62), (0.75, 0.58),
        (1.0, 0.5), (1.25, 0.4), (1.4, 0.3), (1.6, 0.0)])
    shimmer = moving(noise.white(count), glide(time, 2000.0, 7000.0, 0.8), 1.5)
    shimmer = unit(shimmer) * through(time, [(0.0, 0.0), (0.7, 1.0), (1.2, 0.3), (1.6, 0.0)])
    return squash(unit(voice), 1.5) * loudness + 0.12 * shimmer


def splash():
    """Something heavy into the lava: the plunge, the spray, then it bubbles."""
    time = clock(1.8)
    noise = Noise(19)
    count = len(time)
    plunge = tone(glide(time, 220.0, 110.0, 0.07)) * fading(time, 0.07)
    plunge = 0.9 * plunge + 0.8 * unit(band(noise.pink(count), 120.0, 500.0)) * fading(time, 0.09)
    spray = moving(noise.white(count), glide(time, 3000.0, 700.0, 0.25), 0.8)
    spray = unit(spray * fading(time, 0.13, 0.005))

    # The old sound swells a second time after about a second.
    liveliness = [
        (0.0, 0.4), (0.137, 0.5), (0.274, 0.7), (0.41, 0.25), (0.55, 0.23), (0.69, 0.16),
        (0.82, 0.1), (0.96, 0.28), (1.1, 0.57), (1.23, 0.33), (1.37, 0.3), (1.5, 0.18), (1.8, 0.0)]
    bubbles = np.zeros(count)
    starts = np.concatenate([
        noise.random.uniform(0.12, 0.6, 11), noise.random.uniform(0.9, 1.4, 10), noise.random.uniform(0.6, 1.6, 4)])
    for at in starts:
        length = noise.random.uniform(0.035, 0.075)
        inside = clock(length)
        start = noise.random.uniform(220.0, 800.0)
        rise = glide(inside, start, start * noise.random.uniform(1.3, 1.8), length)
        bloop = tone(rise) * np.sin(np.pi * inside / length) ** 0.5 * np.exp(-inside / (length / 2.0))
        add(bubbles, bloop, at, float(through(at, liveliness)))
    sizzle = highpass(noise.white(count), 3500.0) * noise.wobble(count, 300.0) ** 3
    sizzle = unit(sizzle) * through(time, [(0.0, 0.0), (0.03, 0.5), (0.3, 0.35), (1.0, 0.2), (1.8, 0.0)])
    return unit(plunge) + 0.9 * spray + 0.9 * unit(bubbles) + 0.35 * sizzle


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
# enemies' flap and scrape are half as loud as the player's, as they were.
SOUNDS = {
    "flap": (lambda: flap(1, 1.0), 0.6),
    "flap2": (lambda: flap(2, 0.84), 0.3),
    "grate": (lambda: stone(3, 1.0, 0.4), 0.6),
    "scrape2": (lambda: stone(4, 0.4, 1.0), 0.3),
    "walk": (walk, 0.55),
    "screech": (screech, 0.38),
    "bird": (bird, 0.9),
    "bonus": (bonus, 0.9),
    "boom1": (boom1, 0.9),
    "boom2": (boom2, 0.92),
    "lightning": (lightning, 0.95),
    "spawn": (spawn, 0.9),
    "splash": (splash, 0.9),
    "music": (music, 0.8),
}

FADE_OUT = 0.006  # seconds; a sound that stops dead clicks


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
        sound = finish(make(), peak)
        write(os.path.join(folder, name + ".wav"), sound)
        print(f"{name}: {len(sound) / RATE:.2f} s")


if __name__ == "__main__":
    main()
