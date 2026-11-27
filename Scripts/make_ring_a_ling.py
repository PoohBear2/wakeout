#!/usr/bin/env python3
"""Build "Ring-a-Ling" (Memes & Fun): a phone that will not stop ringing.

Usage:
    ~/.cache/wakeout-voices/venv/bin/python Scripts/make_ring_a_ling.py [outdir]
                                              (default: PushupAlarm/Audio)

Everything in the file is made here, so there is nothing to license:

  * the tune is original: a pentatonic riff on a plucked string
    (Karplus-Strong synthesis: a burst of noise fed round a tuned delay
    line, which is how a real plucked string behaves), with the fast
    "ling-ling-ling" tremolo picking that gives the sound its name;
  * the telephone is a modelled mechanical bell: two gongs of inharmonic
    partials struck alternately by a 25 Hz clapper, in the classic
    double-ring cadence;
  * the voice is Kokoro-82M (Apache 2.0), the same open-source model as
    the "Her voice" / "His voice" shelves. See make_voice_sounds.py for
    the one-time setup.

Output matches the rest of the library: 32 kHz mono IMA4 CAF, a seamless
loop under the 30-second limit of the lock-screen alert.
"""
import os, subprocess, sys, tempfile
import numpy as np
from scipy.io import wavfile
from scipy.signal import butter, lfilter, resample_poly

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = sys.argv[1] if len(sys.argv) > 1 else os.path.join(ROOT, 'PushupAlarm', 'Audio')
CACHE = os.path.expanduser('~/.cache/wakeout-voices')
NAME = 'ring_a_ling'
SR = 32000
BPM = 138
BEAT = 60 / BPM
BARS = 8
LENGTH = BARS * 4 * BEAT            # the loop, in seconds
rng = np.random.default_rng(11)

NOTE = {'C': 0, 'D': 2, 'E': 4, 'F': 5, 'G': 7, 'A': 9, 'B': 11}


def hz(name):
    n = NOTE[name[0]]; i = 1
    if name[1] == '#': n += 1; i += 1
    midi = 12 * (int(name[i:]) + 1) + n
    return 440 * 2 ** ((midi - 69) / 12)


def filt(y, cutoff, kind):
    b, a = butter(2, cutoff / (SR / 2), kind)
    return lfilter(b, a, y)


# ───────────────────────── instruments ─────────────────────────
def pluck(freq, dur, bright=0.55, bend=0.0, vel=1.0):
    """One plucked string. `bend` (semitones) slides up into the note the
    way a pressed zither string does; `bright` is how hard it is picked."""
    n = int(SR * dur)
    period = SR / freq
    # The loop is a delay of N samples less a two-point filter worth `soft`
    # of a sample (it blends each sample with the one AFTER it). `soft` is the string's own loss of brightness: a long
    # low string loses its top quickly, a short high one keeps ringing.
    soft = float(np.clip(0.5 * (300 / freq) ** 0.5, 0.08, 0.5))
    N = max(2, int(round(period + soft)))
    true = SR / (N - soft)                     # what that loop really plays
    m = int(n * true / freq) + 8               # render long enough to retune
    # The pick: noise, darker for a softer pluck, shaped by where along the
    # string it lands (a comb notch, which is what gives a pluck its "tw").
    burst = rng.uniform(-1, 1, N)
    burst = filt(burst, 1500 + 9000 * bright, 'low')
    pos = max(1, int(N * 0.18))
    burst = burst - np.roll(burst, pos)
    # How long the string rings (seconds to fall 60 dB), then per-trip loss.
    t60 = float(np.clip(3.2 * (147 / freq) ** 0.6, 0.7, 3.5))
    damp = 0.001 ** (1 / (true * t60))
    raw = np.zeros(m)
    buf = burst.copy()
    idx = 0
    for i in range(m):
        v = buf[idx]
        raw[i] = v
        nxt = buf[(idx + 1) % N]
        buf[idx] = damp * ((1 - soft) * v + soft * nxt)
        idx = (idx + 1) % N
    # Retune exactly: the loop can only be a whole number of samples long,
    # so play it back at the speed that lands on the note.
    out = np.interp(np.arange(n) * (freq / true), np.arange(m), raw)
    if bend:
        # Slide: resample the first 90 ms from `bend` semitones flat.
        t = np.arange(n) / SR
        ratio = 2 ** (-bend * np.exp(-t / 0.035) / 12)
        pos_r = np.cumsum(ratio)
        pos_r = pos_r[pos_r < n - 1]
        out = np.interp(pos_r, np.arange(n), out)
        out = np.pad(out, (0, n - len(out)))
    fade = int(SR * 0.012)
    out[-fade:] *= np.linspace(1, 0, fade)
    # A wooden body: a little low resonance under the string.
    body = filt(out, 420, 'low') * 0.5
    y = out + body
    return y / (np.abs(y).max() or 1) * vel


def bell_ring(dur, level=1.0):
    """A mechanical telephone bell: a clapper swinging between two gongs
    about 25 times a second, each strike ringing on past the next."""
    n = int(SR * dur)
    y = np.zeros(n + SR)
    gongs = [
        [(1318, 1.0), (2104, 0.62), (3211, 0.45), (4390, 0.30), (5770, 0.18)],
        [(1492, 1.0), (2377, 0.60), (3640, 0.42), (4925, 0.28), (6410, 0.16)],
    ]
    rate = 25.0
    strikes = int(dur * rate)
    tail = int(SR * 0.42)
    t = np.arange(tail) / SR
    for k in range(strikes):
        at_t = k / rate + rng.normal(0, 0.0012)
        start = max(0, int(at_t * SR))
        partials = gongs[k % 2]
        hit = np.zeros(tail)
        for f, a in partials:
            f = f * (1 + rng.normal(0, 0.0008))
            hit += a * np.sin(2 * np.pi * f * t + rng.uniform(0, 6.28)) * np.exp(-t / (0.16 * (1318 / f) ** 0.5))
        # The click of metal on metal.
        click = filt(rng.standard_normal(tail), 3500, 'high') * np.exp(-t / 0.0025) * 0.5
        y[start:start + tail] += (hit + click) * (0.85 + 0.3 * rng.random())
    y = y[:n + int(SR * 0.35)]
    return y / np.abs(y).max() * level


def woodblock(freq=1150, vel=1.0):
    n = int(SR * 0.09); t = np.arange(n) / SR
    y = np.sin(2 * np.pi * freq * t) * np.exp(-t / 0.012) + 0.4 * np.sin(2 * np.pi * freq * 2.71 * t) * np.exp(-t / 0.006)
    return y * vel


def thump(vel=1.0):
    """A small hand drum on the downbeats."""
    n = int(SR * 0.28); t = np.arange(n) / SR
    f = 62 + 70 * np.exp(-t / 0.025)
    y = np.sin(2 * np.pi * np.cumsum(f) / SR) * np.exp(-t / 0.085)
    y += filt(rng.standard_normal(n), 900, 'low') * np.exp(-t / 0.012) * 0.25
    return y * vel


def gong(vel=1.0):
    """A small bright hand gong with the upward pitch slide of an opera
    gong: the one sound that says "pay attention" at the top of the loop."""
    n = int(SR * 1.6); t = np.arange(n) / SR
    y = np.zeros(n)
    for f, a, d in [(412, 1.0, 0.55), (633, 0.6, 0.45), (987, 0.5, 0.35), (1466, 0.35, 0.25), (2231, 0.2, 0.18)]:
        glide = 1 + 0.07 * (1 - np.exp(-t / 0.12))
        y += a * np.sin(2 * np.pi * np.cumsum(f * glide) / SR) * np.exp(-t / d)
    y += filt(rng.standard_normal(n), 2500, 'high') * np.exp(-t / 0.03) * 0.3
    return y / np.abs(y).max() * vel


def reverb(y, wet=0.16):
    out = y.copy()
    for d, g in [(0.029, 0.5), (0.041, 0.42), (0.053, 0.35), (0.071, 0.28), (0.097, 0.2)]:
        k = int(d * SR)
        out[k:] += wet * g * y[:-k]
    return out


# ───────────────────────── the arrangement ─────────────────────────
mixbuf = np.zeros(int(SR * (LENGTH + 3.0)))


def put(part, t, gain=1.0):
    a = int(t * SR)
    b = min(len(mixbuf), a + len(part))
    if a < len(mixbuf):
        mixbuf[a:b] += part[:b - a] * gain


def line(notes, start_beat, gain=0.8, bright=0.6):
    """'A5:1 r:0.5 ~B5:1 A5*:2' — beats. '~' slides into the note;
    '*' plays it as tremolo (the ling-ling-ling)."""
    t = start_beat
    for tok in notes.split():
        name, beats = tok.split(':'); beats = float(beats)
        slide = name.startswith('~'); name = name.lstrip('~')
        trem = name.endswith('*'); name = name.rstrip('*')
        if name != 'r':
            f = hz(name)
            if trem:
                # Sixteenth-note triplets, each pick a touch different.
                step = 1 / 6
                k = 0
                while k * step < beats - 1e-6:
                    v = 0.72 + 0.28 * (k % 3 == 0) + rng.normal(0, 0.04)
                    put(pluck(f, 0.22, bright=bright + 0.2, vel=v), (t + k * step) * BEAT + rng.normal(0, 0.003), gain)
                    k += 1
            else:
                put(pluck(f, max(0.35, beats * BEAT * 1.6), bright=bright, bend=1.6 if slide else 0.0),
                    t * BEAT + rng.normal(0, 0.003), gain)
        t += beats
    return t


# D major pentatonic (D E F# A B). Two-bar call, two-bar tremolo answer;
# the phone rings through the answer.
CALL_A = "A5:0.5 B5:0.5 ~D6:1 B5:0.5 A5:0.5 F#5:1  A5:0.5 F#5:0.5 E5:0.5 F#5:0.5 ~A5:2"
ANS_A  = "D6*:1 B5*:1 A5*:1 B5*:1  D6*:2 r:2"
CALL_B = "F#5:0.5 A5:0.5 ~B5:1 A5:0.5 F#5:0.5 E5:1  D5:0.5 E5:0.5 F#5:0.5 A5:0.5 ~B5:2"
ANS_B  = "E6*:1 D6*:1 B5*:1 A5*:1  D6*:2 r:2"
line(CALL_A, 0);  line(ANS_A, 8)
line(CALL_B, 16); line(ANS_B, 24)

# Low string: root and fifth, two to the bar.
BASS = ["D3", "A3", "D3", "A3", "B2", "F#3", "A2", "E3"] * 2
for i, nm in enumerate(BASS[:BARS * 2]):
    put(pluck(hz(nm), 0.9, bright=0.3), i * 2 * BEAT, 0.55)

# Off-beat chops an octave under the tune keep it bouncing.
for bar in range(BARS):
    chord = [("D4", "A4"), ("D4", "A4"), ("B3", "F#4"), ("A3", "E4")][bar % 4]
    for off in (1, 3):
        for nm in chord:
            put(pluck(hz(nm), 0.3, bright=0.45), (bar * 4 + off) * BEAT, 0.3)

# Percussion.
for bar in range(BARS):
    put(thump(), bar * 4 * BEAT, 0.6)
    put(thump(0.8), (bar * 4 + 2.5) * BEAT, 0.45)
    for off in (1, 3, 3.5):
        put(woodblock(1150 if off != 3.5 else 1420, 0.8), (bar * 4 + off) * BEAT, 0.28)
put(gong(), 0, 0.5)
put(gong(0.8), 16 * BEAT, 0.4)

music = reverb(mixbuf.copy())
mixbuf[:] = 0

# The phone: brrring-brrring in the gaps the tune leaves.
for start in (10, 26):
    put(bell_ring(0.42), start * BEAT, 1.0)
    put(bell_ring(0.42), (start + 1.5) * BEAT, 1.0)
for start in (6, 22):
    put(bell_ring(0.36), start * BEAT, 0.55)
bells = reverb(mixbuf.copy(), wet=0.1)
mixbuf[:] = 0


# ───────────────────────── the voice ─────────────────────────
def trim(y, sr, pad=0.03):
    n = int(sr * 0.01)
    env = np.sqrt(np.convolve(y ** 2, np.ones(n) / n, mode='same'))
    loud = np.where(env > env.max() * 0.03)[0]
    if len(loud) == 0:
        return y
    y = y[max(0, loud[0] - int(sr * pad)):min(len(y), loud[-1] + int(sr * pad))].copy()
    fade = int(sr * 0.01)
    y[:fade] *= np.linspace(0, 1, fade); y[-fade:] *= np.linspace(1, 0, fade)
    return y


def level(y, target_rms=0.17):
    y = y * (target_rms / (np.sqrt((y ** 2).mean()) or 1.0))
    return np.tanh(y * 1.6) / np.tanh(1.6)


# (beat it starts on, voice, speed, line). Two callers trade lines, landing
# after each musical phrase so the words are never under the tune.
LINES = [
    (3.6,  'am_puck',  1.12, "Ring-a-ling!"),
    (13.0, 'am_puck',  1.15, "Your phone is ringing!"),
    (19.6, 'af_bella', 1.12, "Ling-a-ling-a-ling!"),
    (29.0, 'af_bella', 1.15, "Pick up, pick up!"),
]


def voices():
    from kokoro_onnx import Kokoro
    kokoro = Kokoro(os.path.join(CACHE, 'kokoro-v1.0.onnx'), os.path.join(CACHE, 'voices-v1.0.bin'))
    out = np.zeros(len(music))
    report = []
    for beat, voice, speed, text in LINES:
        y, sr = kokoro.create(text, voice=voice, speed=speed, lang='en-us')
        y = level(resample_poly(trim(np.asarray(y, dtype=np.float64), sr), SR, sr))
        a = int(beat * BEAT * SR)
        b = min(len(out), a + len(y))
        out[a:b] += y[:b - a]
        report.append((text, voice, len(y) / SR, beat * BEAT))
    return out, report


def duck(bed, voice, depth=0.5):
    """Pull the band down under the words so they read on a phone speaker."""
    n = int(SR * 0.05)
    env = np.sqrt(np.convolve(voice ** 2, np.ones(n) / n, mode='same'))
    env = np.minimum(1, env / 0.06)
    k = int(SR * 0.12)
    env = np.convolve(env, np.ones(k) / k, mode='same')
    return bed * (1 - depth * env)


def main():
    voice, report = voices()
    bed = music / np.abs(music).max() * 0.62 + bells * 0.42
    y = duck(bed, voice) + voice * 1.15

    # Seamless loop: whatever rings past the last bar is folded under the
    # first, exactly as it will sound when the alarm comes round again.
    L = int(LENGTH * SR)
    out = y[:L].copy()
    tail = y[L:]
    out[:len(tail)] += tail
    out = np.tanh(out * 1.25) / np.tanh(1.25)          # glue + soft ceiling
    out = out / np.abs(out).max() * 0.97

    tmp = tempfile.NamedTemporaryFile(suffix='.wav', delete=False); tmp.close()
    wavfile.write(tmp.name, SR, (out * 32767).astype(np.int16))
    dest = os.path.join(OUT, NAME + '.caf')
    subprocess.run(['afconvert', '-f', 'caff', '-d', f'ima4@{SR}', '-c', '1', tmp.name, dest], check=True)
    if os.environ.get('KEEP_WAV'):
        os.replace(tmp.name, os.environ['KEEP_WAV'])
    else:
        os.unlink(tmp.name)
    for text, v, dur, at_t in report:
        print(f'  {at_t:5.2f}s  {v:9s} {dur:4.2f}s  {text}')
    print(f'{NAME}: {len(out) / SR:.2f}s  peak {np.abs(out).max():.2f}  '
          f'rms {np.sqrt((out ** 2).mean()):.3f}  {os.path.getsize(dest) / 1024:.0f} KB')


if __name__ == '__main__':
    main()
