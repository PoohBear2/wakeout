#!/usr/bin/env python3
"""Make the four original dance loops for dance mode.

Usage: python3 Scripts/make_dance_tracks.py [outdir] [name ...]
       (default outdir: PushupAlarm/Audio; needs numpy and afconvert)

Every note, beat and sound here is original: the parts are written below and
the instruments are synthesized from scratch, so there is nothing to license.
Output: 32 kHz mono IMA4 CAF like the rest of the library. The loops are
seamless by construction: everything is laid onto a ring, and the filters
and the reverb are circular, so bar 16 runs straight into bar 1.
"""
import os, subprocess, sys, tempfile, wave
import numpy as np

SR = 44100
HERE = os.path.dirname(os.path.abspath(__file__))
OUT = sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, '..', 'PushupAlarm', 'Audio')
ONLY = set(sys.argv[2:])
rng = np.random.default_rng(20261223)

NOTE = {'C': 0, 'D': 2, 'E': 4, 'F': 5, 'G': 7, 'A': 9, 'B': 11}


def hz(name):
    n, i = NOTE[name[0]], 1
    while name[i] in '#b':
        n += 1 if name[i] == '#' else -1
        i += 1
    return 440.0 * 2 ** ((n + 12 * (int(name[i:]) + 1) - 69) / 12)


# ── oscillators and envelopes ────────────────────────────────────────────

def saw(f, n, phase=0.0):
    """Band-limited saw (polyBLEP)."""
    dt = f / SR
    p = (phase + dt * np.arange(n)) % 1.0
    v = 2 * p - 1
    a = p < dt
    x = p[a] / dt
    v[a] -= 2 * x - x * x - 1
    b = p > 1 - dt
    x = (p[b] - 1) / dt
    v[b] -= x * x + 2 * x + 1
    return v


def square(f, n, width=0.5):
    return (saw(f, n) - saw(f, n, phase=1 - width)) * 0.5


def sine(f, n, phase=0.0):
    return np.sin(2 * np.pi * (f * np.arange(n) / SR + phase))


def adsr(n, a, d, s, r):
    """n samples held, then a release tail of r seconds."""
    a, d, r = max(1, int(a * SR)), max(1, int(d * SR)), max(1, int(r * SR))
    t = np.arange(n + r)
    env = np.minimum(1, t / a) * np.where(t < a, 1, s + (1 - s) * np.exp(-(t - a) / d * 3))
    env[n:] = env[n - 1] * np.exp(-np.arange(r) / r * 6)
    env[-64:] *= np.linspace(1, 0, 64)
    return env


def decay(n, tau, attack=0.002):
    t = np.arange(n) / SR
    env = np.exp(-t / tau) * np.minimum(1, t / attack)
    env[-64:] *= np.linspace(1, 0, 64)
    return env


# ── the ring everything is laid on ───────────────────────────────────────

class Loop:
    def __init__(self, bpm, bars):
        self.beat = 60 / bpm
        self.bars = bars
        self.n = int(round(bars * 4 * self.beat * SR))
        self.bus = {}

    def add(self, bus, beat, sound, gain=1.0):
        out = self.bus.setdefault(bus, np.zeros(self.n))
        i = int(round(beat * self.beat * SR)) % self.n
        while len(sound):
            room = self.n - i
            out[i:i + min(room, len(sound))] += sound[:room] * gain
            sound, i = sound[room:], 0

    def samples(self, beats):
        return int(beats * self.beat * SR)

    # Circular filters: a smooth gain curve in the frequency domain.
    def eq(self, bus, low=None, high=None, order=2):
        spec = np.fft.rfft(self.bus[bus])
        f = np.fft.rfftfreq(self.n, 1 / SR) + 1e-9
        g = np.ones_like(f)
        if high:
            g /= np.sqrt(1 + (f / high) ** (2 * order))
        if low:
            g /= np.sqrt(1 + (low / f) ** (2 * order))
        self.bus[bus] = np.fft.irfft(spec * g, self.n)

    def reverb(self, bus, amount, seconds=1.4, bright=5000):
        m = int(seconds * SR)
        t = np.arange(m) / SR
        ir = rng.standard_normal(m) * np.exp(-t / seconds * 6.9)
        ir[:int(0.012 * SR)] = 0
        ring = np.zeros(self.n)
        ring[:m] = ir
        spec = np.fft.rfft(ring)
        f = np.fft.rfftfreq(self.n, 1 / SR) + 1e-9
        spec *= 1 / np.sqrt(1 + (f / bright) ** 4) / np.sqrt(1 + (250 / f) ** 4)
        wet = np.fft.irfft(np.fft.rfft(self.bus[bus]) * spec, self.n)
        dry = np.std(self.bus[bus]) + 1e-9
        self.bus[bus] = self.bus[bus] + wet * (amount * dry / (np.std(wet) + 1e-9))

    def echo(self, bus, beats, feedback=0.4, repeats=4):
        dry = self.bus[bus].copy()
        for k in range(1, repeats + 1):
            self.bus[bus] += np.roll(dry, int(k * beats * self.beat * SR)) * feedback ** k

    def duck(self, bus, beats, depth=0.7, back=0.32):
        """The pumping of dance music: everything dips under each kick."""
        env = np.ones(self.n)
        m = self.samples(back * 2)
        dip = 1 - depth * np.exp(-np.arange(m) / (back * self.beat * SR) * 2.2)
        for b in beats:
            i = int(round(b * self.beat * SR)) % self.n
            idx = (i + np.arange(m)) % self.n
            env[idx] = np.minimum(env[idx], dip)
        self.bus[bus] = self.bus[bus] * env

    def mix(self, gains):
        out = np.zeros(self.n)
        for bus, g in gains.items():
            x = self.bus[bus]
            out += x / (np.sqrt(np.mean(x ** 2)) + 1e-9) * g
        self.bus['mix'] = out / np.max(np.abs(out))
        self.eq('mix', low=32, high=15000)
        # Loud, but round: gentle saturation rather than hard clipping.
        x = self.bus['mix']
        x = np.tanh(x / np.sqrt(np.mean(x ** 2)) * 0.30 * 1.5)
        return x / np.max(np.abs(x)) * 0.93


# ── drums ────────────────────────────────────────────────────────────────

def kick(punch=1.0, tail=0.16):
    n = int(0.42 * SR)
    t = np.arange(n) / SR
    f = 48 + 130 * np.exp(-t / 0.028) + 60 * np.exp(-t / 0.006)
    body = np.sin(2 * np.pi * np.cumsum(f) / SR) * decay(n, tail, 0.0008)
    click = rng.standard_normal(n) * np.exp(-t / 0.0025) * 0.18 * punch
    return np.tanh((body + click) * 1.6)


def noise_hit(tau, low, high, n=None):
    n = n or int(max(0.05, tau * 6) * SR)
    x = rng.standard_normal(n)
    f = np.fft.rfftfreq(n, 1 / SR) + 1e-9
    g = 1 / np.sqrt(1 + (low / f) ** 6) / np.sqrt(1 + (f / high) ** 4)
    x = np.fft.irfft(np.fft.rfft(x) * g, n)
    return x / (np.max(np.abs(x)) + 1e-9) * decay(n, tau, 0.0006)


def clap():
    n = int(0.36 * SR)
    out = np.zeros(n)
    for k, at in enumerate((0, 0.011, 0.021, 0.030)):
        h = noise_hit(0.007 if k < 3 else 0.085, 900, 7500, n=int(0.30 * SR))
        i = int(at * SR)
        out[i:i + len(h)] += h[:n - i] * (0.7 if k < 3 else 1)
    return out


def snare():
    n = int(0.24 * SR)
    return noise_hit(0.07, 1200, 9000, n=n) * 0.9 + sine(190, n) * decay(n, 0.05) * 0.6


def shaker(v=1.0):
    n = int(0.09 * SR)
    t = np.arange(n) / SR
    return noise_hit(0.05, 5500, 12000, n=n) * np.minimum(1, t / 0.012) * v


def tom(f):
    n = int(0.3 * SR)
    t = np.arange(n) / SR
    return np.sin(2 * np.pi * np.cumsum(f * (1 + 0.6 * np.exp(-t / 0.03))) / SR) * decay(n, 0.09)


HAT = lambda: noise_hit(0.018, 7000, 14000)
OPEN = lambda: noise_hit(0.085, 6500, 13000)


# ── instruments ──────────────────────────────────────────────────────────

def bass_note(f, n, bite=0.5):
    m = n + int(0.03 * SR)
    x = saw(f, m) * 0.6 + sine(f, m) * 0.9 + square(f, m) * 0.2
    # A filter that closes over the note: bright copy fading into a dark one.
    fr = np.fft.rfftfreq(m, 1 / SR)
    X = np.fft.rfft(x)
    dark = np.fft.irfft(X / np.sqrt(1 + (fr / 420) ** 4), m)
    lit = np.fft.irfft(X / np.sqrt(1 + (fr / 2200) ** 4), m)
    e = np.exp(-np.arange(m) / SR / 0.09) * bite
    return (dark * (1 - e) + lit * e) * adsr(n, 0.003, 0.25, 0.7, 0.03)[:m]


def strings(freqs, n, attack=0.03):
    env = adsr(n, attack, 0.4, 0.8, 0.18)
    m = len(env)
    out = np.zeros(m)
    for f in freqs:
        for cents in (-9, -3, 4, 10):
            out += saw(f * 2 ** (cents / 1200), m, rng.random())
    return out * env / len(freqs)


def stab(freqs, n):
    """House organ / piano stab."""
    m = n + int(0.05 * SR)
    out = np.zeros(m)
    for f in freqs:
        for k, a in ((1, 1), (2, 0.55), (3, 0.38), (4, 0.18), (6, 0.12)):
            out += sine(f * k, m, rng.random()) * a
        out += saw(f, m, rng.random()) * 0.22 * np.exp(-np.arange(m) / SR / 0.05)
    return out * adsr(n, 0.002, 0.16, 0.35, 0.05)[:m] / len(freqs)


def pluck(f, n, tau=0.13):
    m = max(n, int(tau * 4 * SR))
    t = np.arange(m) / SR
    out = np.zeros(m)
    for k in range(1, 14):
        if f * k > 14000:
            break
        out += np.sin(2 * np.pi * f * k * t) / k * np.exp(-t / tau * (0.6 + 0.35 * k))
    return out * np.minimum(1, t / 0.002)


def marimba(f, n):
    m = int(0.5 * SR)
    t = np.arange(m) / SR
    return (np.sin(2 * np.pi * f * t) * np.exp(-t / 0.16)
            + 0.35 * np.sin(2 * np.pi * f * 3.93 * t) * np.exp(-t / 0.035)
            + 0.12 * np.sin(2 * np.pi * f * 9.2 * t) * np.exp(-t / 0.012)) * np.minimum(1, t / 0.0015)


def bell(f, n):
    """A small FM bell: Wakey is one, after all."""
    m = max(n, int(0.9 * SR))
    t = np.arange(m) / SR
    mod = np.sin(2 * np.pi * f * 3.5 * t) * 1.6 * np.exp(-t / 0.18)
    x = np.sin(2 * np.pi * f * t + mod) * np.exp(-t / 0.36)
    x[-256:] *= np.linspace(1, 0, 256)
    return x * np.minimum(1, t / 0.002)


def lead(f, n, width=0.35):
    env = adsr(n, 0.006, 0.2, 0.7, 0.05)
    m = len(env)
    t = np.arange(m) / SR
    vib = 1 + 0.004 * np.sin(2 * np.pi * 5.6 * t) * np.minimum(1, t / 0.2)
    p = np.cumsum(f * vib) / SR
    q = p % 1.0
    x = np.where(q < width, 1.0, -1.0)
    # Rounded: the raw square is harsh next to an alarm-loud mix.
    X = np.fft.rfft(x)
    fr = np.fft.rfftfreq(m, 1 / SR)
    return np.fft.irfft(X / np.sqrt(1 + (fr / 5200) ** 6), m) * env


def melody(loop, bus, play, text, start=0.0, gain=1.0, gate=0.9):
    """'E5:1 r:.5 …', in beats."""
    b = start
    for tok in text.split():
        name, d = tok.split(':')
        d = float(d)
        if name != 'r':
            loop.add(bus, b, play(hz(name), loop.samples(d * gate)), gain)
        b += d
    return b


def chord(names):
    return [hz(n) for n in names.split()]


# ── the four tracks ──────────────────────────────────────────────────────

def disco_sunrise():
    """Bright disco, 118 BPM: strings, octave bass, a bell tune."""
    L = Loop(118, 16)
    prog = [('F2', 'A3 C4 E4 G4'), ('G2', 'B3 D4 E4 G4'), ('E2', 'G3 B3 D4 E4'), ('A2', 'G3 C4 E4 A4'),
            ('D2', 'A3 C4 F4 A4'), ('G2', 'B3 D4 F4 A4'), ('C2', 'G3 C4 E4 B4'), ('E2', 'G#3 B3 D4 E4')]
    kicks = list(range(64))
    for b in kicks:
        L.add('kick', b, kick())
        L.add('hat', b + 0.5, OPEN(), 0.9)
        for q in (0, 0.25, 0.75):
            L.add('hat', b + q, HAT(), 0.45 if q else 0.3)
        if b % 2 == 1:
            L.add('clap', b, clap())
    for bar in range(16):
        root, names = prog[bar % 8]
        f = hz(root)
        for e in range(8):
            up = 2 if e % 2 else 1
            L.add('bass', bar * 4 + e * 0.5, bass_note(f * up, L.samples(0.40)), 1 if up == 1 else 0.8)
        L.add('strings', bar * 4, strings(chord(names), L.samples(3.7), attack=0.05))
        # Scratchy off-beat guitar-like chops.
        for q in (0.75, 1.5, 2.25, 2.75, 3.5):
            for f2 in chord(names)[1:]:
                L.add('chop', bar * 4 + q, pluck(f2 * 2, L.samples(0.2), 0.05), 0.5)
        if bar % 8 == 7:
            for k, tf in enumerate((240, 200, 160, 120)):
                L.add('tom', bar * 4 + 3 + k * 0.25, tom(tf))
    a = ('r:.5 C6:.5 A5:.5 C6:.5 E6:1 D6:.5 C6:.5  B5:1.5 G5:.5 D6:1 B5:1 '
         'r:.5 B5:.5 G5:.5 B5:.5 E6:1 D6:.5 B5:.5  C6:2 A5:1 E5:1 ')
    c = ('r:.5 A5:.5 F5:.5 A5:.5 D6:1 C6:.5 A5:.5  B5:1.5 D6:.5 F6:1 D6:1 '
         'E6:.5 G6:.5 E6:.5 C6:.5 G5:1 C6:1  B5:1 G#5:.5 B5:.5 E6:2 ')
    melody(L, 'bell', bell, a + c)
    melody(L, 'bell', bell, a + c, start=32)
    hook = ('r:2 E5:.5 G5:.5 A5:1  r:2 D5:.5 E5:.5 G5:1  r:2 B4:.5 D5:.5 E5:1  r:2 C5:.5 E5:.5 A5:1  ') * 2
    melody(L, 'brass', lambda f, n: strings([f, f * 1.5], n, 0.01), hook, start=32)
    L.eq('strings', low=300, high=5200)
    L.eq('brass', low=350, high=4200)
    L.eq('chop', low=500)
    for b in ('strings', 'bass', 'chop', 'brass'):
        L.duck(b, kicks, 0.55 if b != 'bass' else 0.45)
    L.reverb('strings', 0.35); L.reverb('bell', 0.35, 1.8); L.reverb('clap', 0.3, 0.8); L.reverb('brass', 0.25)
    return L.mix(dict(kick=.34, bass=.30, strings=.15, chop=.10, bell=.17, brass=.11, clap=.13, hat=.085, tom=.04))


def neon_bounce():
    """House, 126 BPM: off-beat bass, organ stabs, a hook you can jump to."""
    L = Loop(126, 16)
    prog = [('F#1', 'C#4 E4 F#4 A4'), ('F#1', 'C#4 E4 F#4 A4'), ('D2', 'A3 D4 F#4 C#5'), ('E2', 'G#3 B3 E4 F#4')]
    kicks = list(range(64))
    for b in kicks:
        L.add('kick', b, kick(1.3, 0.18))
        L.add('hat', b + 0.5, OPEN())
        for q in range(4):
            L.add('shake', b + q * 0.25, shaker((0.5, 0.8, 1.0, 0.7)[q]))
        if b % 2:
            L.add('clap', b, clap())
    for bar in range(16):
        root, names = prog[bar % 4]
        f = hz(root) * (2 if hz(root) < 50 else 1)
        for e, g in ((0.5, 1), (1.5, 1), (2.5, 1), (2.75, .6), (3.5, 1), (3.75, .7)):
            L.add('bass', bar * 4 + e, bass_note(f, L.samples(0.22 if e % 1 == .75 else 0.42), 0.8), g)
        for q in (0, 0.75, 1.5, 2.5, 3.25):
            L.add('stab', bar * 4 + q, stab(chord(names), L.samples(0.26)), 1 if q in (0, 1.5) else .8)
        L.add('pad', bar * 4, strings(chord(names), L.samples(3.9), 0.2))
        if bar % 4 == 3:
            for k in range(4):
                L.add('clap', bar * 4 + 3 + k * 0.25, clap(), 0.4 + 0.15 * k)
    hook = ('F#5:.75 A5:.75 C#6:.5 B5:.5 A5:.5 F#5:1  E5:.5 F#5:1.5 r:2 '
            'F#5:.75 A5:.75 D6:.5 C#6:.5 A5:.5 F#5:1  G#5:.5 B5:.5 E6:1 C#6:1 B5:1 ')
    answer = ('C#6:.5 r:.5 C#6:.5 B5:.5 A5:.5 B5:.5 C#6:1  E6:.5 C#6:1.5 r:2 '
              'D6:.5 r:.5 D6:.5 C#6:.5 A5:.5 F#5:.5 A5:1  B5:.5 C#6:.5 B5:.5 G#5:.5 E5:2 ')
    for k in range(4):
        text = hook if k % 2 == 0 else answer
        melody(L, 'pluck', lambda f, n: pluck(f, n, 0.16), text, start=k * 16)
        if k >= 2:
            melody(L, 'lead', lead, text.replace('6:', '5:') if k == 2 else text, start=k * 16, gate=0.75)
    L.eq('pad', low=400, high=3800); L.eq('stab', low=180, high=7000); L.eq('lead', low=300)
    L.echo('pluck', 0.75, 0.38)
    for b in ('pad', 'bass', 'stab', 'pluck'):
        L.duck(b, kicks, 0.65 if b in ('pad', 'bass') else 0.35)
    L.reverb('stab', 0.25, 1.0); L.reverb('pluck', 0.3); L.reverb('clap', 0.35, 0.9); L.reverb('pad', 0.3); L.reverb('lead', .2)
    return L.mix(dict(kick=.36, bass=.32, stab=.18, pad=.075, pluck=.16, lead=.085, clap=.13, hat=.08, shake=.04))


def island_shake():
    """Sunny and syncopated, 104 BPM: marimba, deep bass, hand percussion."""
    L = Loop(104, 16)
    prog = [('C2', 'G3 C4 E4 A4'), ('A1', 'A3 C4 E4 G4'), ('F2', 'A3 C4 F4 G4'), ('G2', 'G3 B3 D4 F4')]
    kicks = []
    for b in range(64):
        kicks.append(b)
        L.add('kick', b, kick(0.8, 0.2), 1 if b % 2 == 0 else 0.8)
        # The rolling off-beat snare of the islands.
        for q in ((0.75,) if b % 2 == 0 else (0.5,)):
            L.add('snare', b + q, snare())
        for q in range(4):
            L.add('shake', b + q * 0.25, shaker((1, .5, .8, .5)[q]))
        if b % 4 == 3:
            L.add('snap', b, clap(), 0.8)
    for bar in range(16):
        root, names = prog[bar % 4]
        f = hz(root) * (2 if hz(root) < 60 else 1)
        for e, d in ((0, .7), (0.75, .6), (1.5, .45), (2, .7), (2.75, .6), (3.5, .45)):
            L.add('bass', bar * 4 + e, bass_note(f, L.samples(d), 0.25))
        for e in (0.5, 1.5, 2.5, 3.5):
            L.add('uke', bar * 4 + e, sum((np.pad(pluck(x * 2, 1, .07), (int(k * .009 * SR), 0))[:int(.28 * SR)]
                                          for k, x in enumerate(chord(names))), np.zeros(int(.28 * SR))))
        L.add('pad', bar * 4, strings(chord(names), L.samples(3.8), 0.25))
        for q, tf in ((1.25, 330), (1.75, 270), (3.25, 330), (3.75, 220)):
            L.add('conga', bar * 4 + q, tom(tf), 0.8)
    tune = ('E5:.5 G5:.25 A5:.75 G5:.5 E5:.5 D5:.5 E5:1  C5:.5 E5:.25 G5:.75 E5:.5 A5:1 G5:1 '
            'A5:.5 C6:.25 A5:.75 G5:.5 F5:.5 A5:.5 G5:1  D5:.5 F5:.25 G5:.75 B5:.5 D6:1 B5:1 ')
    tune2 = ('G5:.75 E5:.75 G5:.5 C6:.75 A5:.75 G5:.5  A5:.75 G5:.75 E5:.5 G5:2 '
             'C6:.75 A5:.75 F5:.5 A5:.75 C6:.75 D6:.5  D6:.5 B5:.5 G5:.5 F5:.5 D5:1 G5:1 ')
    for k in range(4):
        melody(L, 'marimba', marimba, tune if k % 2 == 0 else tune2, start=k * 16)
        if k >= 2:
            melody(L, 'bell', bell, (tune if k % 2 == 0 else tune2), start=k * 16, gain=.8)
    L.eq('pad', low=350, high=3000); L.eq('uke', low=350)
    for b in ('pad', 'bass'):
        L.duck(b, kicks, 0.4)
    L.echo('marimba', 0.75, 0.25, 2)
    L.reverb('marimba', 0.22, 1.1); L.reverb('snare', 0.2, .7); L.reverb('pad', .3); L.reverb('uke', .2, .9)
    L.reverb('bell', .3); L.reverb('snap', .3, .8)
    return L.mix(dict(kick=.33, bass=.33, marimba=.20, bell=.06, uke=.12, pad=.075, snare=.13, snap=.05, shake=.05, conga=.09))


def arcade_party():
    """Pocket-sized video-game dance, 138 BPM: square waves and arpeggios."""
    L = Loop(138, 16)
    prog = [('E2', 'E4 G4 B4'), ('C2', 'E4 G4 C5'), ('G2', 'D4 G4 B4'), ('D2', 'D4 F#4 A4'),
            ('E2', 'E4 G4 B4'), ('C2', 'E4 G4 C5'), ('A2', 'E4 A4 C5'), ('B2', 'D#4 F#4 B4')]
    kicks = []
    for b in range(64):
        kicks.append(b)
        L.add('kick', b, kick(1.0, 0.13))
        if b % 2:
            L.add('snare', b, snare())
        for q in (0, 0.5):
            L.add('hat', b + q, HAT(), 0.6 if q == 0 else 1)
        L.add('hat', b + 0.75, HAT(), 0.4)
    for bar in range(16):
        root, names = prog[bar % 8]
        f = hz(root)
        for e in range(8):
            L.add('bass', bar * 4 + e * 0.5, bass_note(f * (2 if e % 4 == 3 else 1), L.samples(0.36), 0.7))
        c = chord(names)
        arp = [c[0], c[1], c[2], c[0] * 2]
        for s in range(16):
            n = L.samples(0.2)
            x = square(arp[(s * 3) % 4] * 2, n, 0.25) * decay(n, 0.07)
            L.add('arp', bar * 4 + s * 0.25, x, 1 if s % 4 == 0 else 0.7)
        L.add('pad', bar * 4, strings(c, L.samples(3.8), 0.08))
        if bar % 8 == 7:
            for k in range(8):
                L.add('snare', bar * 4 + 2 + k * 0.25, snare(), 0.3 + 0.08 * k)
    a = ('B5:.5 r:.25 B5:.25 G5:.5 B5:.5 E6:1 D6:.5 B5:.5  C6:.75 B5:.25 G5:.5 E5:.5 G5:2 '
         'B5:.5 r:.25 B5:.25 G5:.5 B5:.5 D6:1 B5:.5 G5:.5  A5:.75 G5:.25 F#5:.5 A5:.5 D5:2 ')
    b2 = ('E5:.5 G5:.5 B5:.5 E6:.5 G6:1 F#6:.5 E6:.5  E6:.75 D6:.25 C6:.5 G5:.5 C6:2 '
          'C6:.5 B5:.5 A5:.5 E5:.5 A5:1 C6:1  B5:.5 A5:.5 F#5:.5 D#5:.5 B5:1.5 r:.5 ')
    melody(L, 'lead', lead, a + b2)
    melody(L, 'lead', lead, a + b2, start=32)
    low = (a + b2).replace('5:', '4:').replace('6:', '5:')
    melody(L, 'harm', lambda f, n: lead(f, n, 0.5), low, start=32)
    L.eq('pad', low=400, high=3500); L.eq('arp', low=400, high=8000)
    for b in ('pad', 'bass', 'arp'):
        L.duck(b, kicks, 0.5)
    L.echo('lead', 0.75, 0.25, 2)
    L.reverb('lead', 0.18, 1.0); L.reverb('snare', 0.25, .7); L.reverb('pad', .3); L.reverb('arp', .15, .8)
    return L.mix(dict(kick=.34, bass=.30, lead=.16, harm=.08, arp=.09, pad=.09, snare=.15, hat=.06))


TRACKS = [disco_sunrise, neon_bounce, island_shake, arcade_party]


def save(name, x):
    with tempfile.TemporaryDirectory() as d:
        wav = os.path.join(d, 'a.wav')
        with wave.open(wav, 'wb') as w:
            w.setnchannels(1); w.setsampwidth(2); w.setframerate(SR)
            w.writeframes((np.clip(x, -1, 1) * 32767).astype('<i2').tobytes())
        out = os.path.join(OUT, name + '.caf')
        subprocess.run(['afconvert', '-f', 'caff', '-d', 'ima4@32000', '-c', '1', wav, out], check=True)
    seam = abs(x[0] - x[-1])
    step = np.percentile(np.abs(np.diff(x)), 99.9)
    print(f'{name}: {len(x) / SR:.1f} s, rms {20 * np.log10(np.sqrt(np.mean(x ** 2))):.1f} dB, '
          f'peak {np.max(np.abs(x)):.2f}, seam {seam:.3f} (normal step {step:.3f}), '
          f'{os.path.getsize(out) / 1e6:.2f} MB')


if __name__ == '__main__':
    os.makedirs(OUT, exist_ok=True)
    for make in TRACKS:
        if not ONLY or make.__name__ in ONLY:
            save(make.__name__, make())
