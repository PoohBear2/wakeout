#!/usr/bin/env python3
"""Build the four animal alarm sounds from REAL recordings.

Usage: python3 Scripts/make_animal_sounds.py [outdir]     (default: PushupAlarm/Audio)

Sources (Scripts/animal_sources/, see SOURCES.md there) are field and studio
recordings by Joseph Sardin from bigsoundbank.com, released under CC0 (public
domain): free for commercial use, no attribution required.

    rooster_riot   <- rooster/0704.mp3   "Crowing #4"             20 crows
    cat_concert    <- kitten/0372.mp3    "Mewing kitten 2 months"
    dog_chorus     <- dogs/0868.mp3      "2 dogs barking"
    crickets       <- crickets/1020.mp3  "Field cricket"

Nothing is synthesized and nothing is pitch-shifted: the calls are cut out of
the recording, the dead air between them is tightened (an alarm should not go
quiet for three seconds), and the level is evened out and brought up. Each
file is a seamless loop: the call-based ones end in a gap, the crickets are
cross-faded end into start. Output matches the rest of the library: 32 kHz
mono IMA4 CAF (gapless in AVAudioPlayer, accepted by AlarmKit's lock-screen
alert and by local notifications, and under their 30-second limit).

Needs only macOS's own `afconvert` plus numpy and scipy.
"""
import os, subprocess, sys, tempfile
import numpy as np
from scipy.io import wavfile
from scipy.signal import butter, sosfiltfilt

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(ROOT, 'Scripts', 'animal_sources')
OUT = sys.argv[1] if len(sys.argv) > 1 else os.path.join(ROOT, 'PushupAlarm', 'Audio')
SR = 32000


def load(rel):
    """Decode an MP3 to mono float samples at SR."""
    tmp = tempfile.NamedTemporaryFile(suffix='.wav', delete=False); tmp.close()
    subprocess.run(['afconvert', '-f', 'WAVE', '-d', f'LEI16@{SR}', '-c', '1',
                    os.path.join(SRC, rel), tmp.name], check=True)
    _, y = wavfile.read(tmp.name)
    os.unlink(tmp.name)
    return y.astype(np.float64) / 32768


def highpass(y, hz):
    return sosfiltfilt(butter(4, hz, btype='highpass', fs=SR, output='sos'), y)


def envelope(y, win=0.02):
    n = int(SR * win)
    return np.sqrt(np.convolve(y ** 2, np.ones(n) / n, mode='same'))


def calls(y, gap=0.18, min_len=0.12):
    """(start, end) sample ranges of each call: stretches where the level
    is clearly above the recording's own background."""
    env = envelope(y)
    thr = max(np.percentile(env, 20) * 4, env.max() * 0.06)
    on = env > thr
    out, i, n, hold = [], 0, len(y), int(gap * SR)
    while i < n:
        if not on[i]:
            i += 1
            continue
        j = last = i
        while j < n and (on[j] or j - last < hold):
            if on[j]: last = j
            j += 1
        if (last - i) / SR >= min_len:
            out.append((i, last))
        i = j
    return out


def cut(y, start, end, pre=0.04, post=0.16):
    """One call with a little room either side and click-free edges."""
    a, b = max(0, start - int(pre * SR)), min(len(y), end + int(post * SR))
    seg = y[a:b].copy()
    fi, fo = int(0.008 * SR), int(0.06 * SR)
    seg[:fi] *= np.linspace(0, 1, fi)
    seg[-fo:] *= np.linspace(1, 0, fo)
    return seg


def level(seg, target=0.8, max_gain=4.0):
    """Bring a call up toward a common peak (without turning a whisper —
    and the noise under it — into a shout)."""
    peak = np.abs(seg).max()
    return seg * min(max_gain, target / peak) if peak > 1e-6 else seg


def sequence(parts, gaps):
    """Calls in a row with the given silences (seconds) after each one."""
    out = []
    for seg, gap in zip(parts, gaps):
        out += [seg, np.zeros(int(gap * SR))]
    return np.concatenate(out)


def loud(y, thresh=0.35, ratio=3.0, peak=0.97):
    """Gentle compression, then normalize: loud enough to wake someone,
    without flattening the animal into noise."""
    a = np.abs(y)
    over = a > thresh
    y = y.copy()
    y[over] = np.sign(y[over]) * (thresh + (a[over] - thresh) / ratio)
    return y * (peak / np.abs(y).max())


def crossfade_loop(y, fade=1.0):
    """Fold the tail under the head so a continuous texture loops unseen."""
    n = int(fade * SR)
    t = np.linspace(0, 1, n)
    head = y[:n] * np.sqrt(t) + y[-n:] * np.sqrt(1 - t)
    return np.concatenate([head, y[n:-n]])


def write(name, y):
    pcm = (np.clip(y, -1, 1) * 32767).astype('<i2')
    tmp = tempfile.NamedTemporaryFile(suffix='.wav', delete=False); tmp.close()
    wavfile.write(tmp.name, SR, pcm)
    out = os.path.join(OUT, name + '.caf')
    subprocess.run(['afconvert', '-f', 'caff', '-d', f'ima4@{SR}', '-c', '1', tmp.name, out], check=True)
    os.unlink(tmp.name)
    rms = float(np.sqrt((y ** 2).mean()))
    print(f'{name:14s} {len(y) / SR:5.1f}s  peak {np.abs(y).max():.2f}  rms {rms:.3f}  {os.path.getsize(out) / 1024:5.0f} KB')


def rooster_riot():
    y = highpass(load('rooster/0704.mp3'), 150)
    found = calls(y, gap=0.3, min_len=1.0)
    # Eight full crows back to back, a breath apart.
    parts = [level(cut(y, a, b, post=0.25)) for a, b in found[:8]]
    return loud(sequence(parts, [0.35] * len(parts)))


def cat_concert():
    y = highpass(load('kitten/0372.mp3'), 200)
    found = [c for c in calls(y, gap=0.15, min_len=0.08)]
    meows = [level(cut(y, a, b), max_gain=5.0) for a, b in found]
    # Keep the meows that are really there (a boosted whisper is mostly hiss).
    env_peaks = [np.abs(y[a:b]).max() for a, b in found]
    good = [m for m, p in zip(meows, env_peaks) if p >= 0.15] or meows
    # The clip is short, so the kitten calls in a varied order.
    order = [0, 1, 2, 1, 3, 2, 0, 2, 1, 3]
    parts = [good[i % len(good)] for i in order]
    gaps = [0.45, 0.35, 0.6, 0.35, 0.45, 0.6, 0.35, 0.45, 0.35, 0.7]
    return loud(sequence(parts, gaps), thresh=0.4, ratio=2.5)


def dog_chorus():
    y = highpass(load('dogs/0868.mp3'), 120)
    found = calls(y, gap=0.12, min_len=0.08)
    # The loud stretch where both dogs are going, pauses tightened.
    keep = [(a, b) for a, b in found if 4.0 * SR <= a <= 23.0 * SR]
    parts = [level(cut(y, a, b, post=0.12), target=0.85, max_gain=3.0) for a, b in keep]
    gaps = []
    for (a, b), nxt in zip(keep, keep[1:] + [None]):
        natural = (nxt[0] - b) / SR if nxt else 0.5
        gaps.append(float(np.clip(natural - 0.16, 0.08, 0.4)))
    return loud(sequence(parts, gaps))


def crickets():
    y = highpass(load('crickets/1020.mp3'), 400)
    # Twenty steady seconds from the middle, looped invisibly.
    seg = y[int(6.0 * SR):int(27.0 * SR)]
    return loud(crossfade_loop(seg, fade=1.0), thresh=0.45, ratio=2.5)


if __name__ == '__main__':
    for name, build in [('rooster_riot', rooster_riot), ('cat_concert', cat_concert),
                        ('dog_chorus', dog_chorus), ('crickets', crickets)]:
        write(name, build())
