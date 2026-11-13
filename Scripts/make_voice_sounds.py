#!/usr/bin/env python3
"""Build the spoken wake-up calls ("Her voice" / "His voice" shelves).

Usage:
    ~/.cache/wakeout-voices/venv/bin/python Scripts/make_voice_sounds.py [outdir]
                                              (default: PushupAlarm/Audio)

Voices come from Kokoro-82M (https://github.com/hexgrad/kokoro), an
open-source neural text-to-speech model released under Apache 2.0: free for
commercial use. It runs entirely on this Mac through `kokoro-onnx`.

One-time setup (nothing here lives in the repo):

    mkdir -p ~/.cache/wakeout-voices && cd ~/.cache/wakeout-voices
    python3 -m venv venv && ./venv/bin/pip install kokoro-onnx soundfile scipy
    BASE=https://github.com/thewh1teagle/kokoro-onnx/releases/download/model-files-v1.0
    curl -LO $BASE/kokoro-v1.0.onnx && curl -LO $BASE/voices-v1.0.bin

Each sound is one person saying a run of short lines with a breath between
them, ending in a pause so the file loops cleanly. Every line is spoken
separately (so each gets its own natural intonation), trimmed, levelled, and
joined. Output matches the rest of the library: 32 kHz mono IMA4 CAF, under
the 30-second limit of the lock-screen alert and local notifications.

To change what a voice says, edit SOUNDS below and run the script again.
The ids and names must match the catalogue in Models/AlarmSound.swift.
"""
import os, subprocess, sys, tempfile
import numpy as np
from scipy.io import wavfile
from scipy.signal import resample_poly
from kokoro_onnx import Kokoro

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = sys.argv[1] if len(sys.argv) > 1 else os.path.join(ROOT, 'PushupAlarm', 'Audio')
CACHE = os.path.expanduser('~/.cache/wakeout-voices')
SR = 32000
MAX_SECONDS = 28.5

# id: (voice, language, speed, gap between lines in seconds, lines)
SOUNDS = {
    # ---- Her voice ----
    'her_sleepyhead': ('af_heart', 'en-us', 0.95, 0.75, [
        "Good morning, sleepyhead.",
        "It's morning. I checked.",
        "Get up, sleepyhead.",
        "The bed will still be here tonight. I promise.",
        "Come on. Eyes open.",
        "There they are.",
        "Now feet on the floor.",
        "Up you get, sleepyhead.",
    ]),
    'her_lazy_head': ('af_bella', 'en-us', 1.0, 0.6, [
        "Get up, lazy head.",
        "Hello? It's morning.",
        "I can see you ignoring me.",
        "Five more minutes is a lie, and we both know it.",
        "Get up, lazy bones.",
        "Your pillow is not your friend.",
        "I'm not going anywhere. Up!",
    ]),
    'her_final_warning': ('af_sarah', 'en-us', 0.95, 0.8, [
        "Sweetie. It's morning.",
        "I'm going to count to three.",
        "One.",
        "Two.",
        "Don't make me say three.",
        "Out of that bed. Right now.",
        "I mean it.",
    ]),

    # ---- His voice ----
    'his_rise_and_shine': ('am_michael', 'en-us', 1.0, 0.7, [
        "Rise and shine, champ.",
        "Morning, buddy. Let's go.",
        "Up and at 'em.",
        "The sun's up. You should try it.",
        "Come on, big guy. On your feet.",
        "Today's not going to win itself.",
        "Let's go, let's go, let's go!",
    ]),
    'his_drill_coach': ('am_fenrir', 'en-us', 1.05, 0.5, [
        "On your feet!",
        "That bed is not your job.",
        "Drop the blanket.",
        "I said move!",
        "Nobody ever got stronger lying down.",
        "Get up and give me ten!",
        "Move, move, move!",
    ]),
    'his_butler': ('bm_george', 'en-gb', 0.95, 0.85, [
        "Good morning.",
        "I regret to inform you that it is morning.",
        "One does hate to insist.",
        "And yet, here we are.",
        "Do get up.",
        "The day has started without you. Rather rude of it.",
        "Up we get. There's a good chap.",
    ]),
}


def trim(y, sr, pad=0.04):
    """Cut the silence the model leaves around a line."""
    n = int(sr * 0.01)
    env = np.sqrt(np.convolve(y ** 2, np.ones(n) / n, mode='same'))
    loud = np.where(env > env.max() * 0.03)[0]
    if len(loud) == 0:
        return y
    a = max(0, loud[0] - int(sr * pad))
    b = min(len(y), loud[-1] + int(sr * pad))
    y = y[a:b].copy()
    fade = int(sr * 0.01)
    y[:fade] *= np.linspace(0, 1, fade)
    y[-fade:] *= np.linspace(1, 0, fade)
    return y


def level(y, target_rms=0.16):
    """Bring every line to the same loudness, with a soft ceiling: an alarm
    voice has to carry, and no single line should be quieter than the rest."""
    rms = np.sqrt((y ** 2).mean()) or 1.0
    y = y * (target_rms / rms)
    return np.tanh(y * 1.6) / np.tanh(1.6)   # gentle limiter, peaks under 1


def build(kokoro, name, voice, lang, speed, gap, lines):
    parts = []
    for line in lines:
        y, sr = kokoro.create(line, voice=voice, speed=speed, lang=lang)
        y = trim(np.asarray(y, dtype=np.float64), sr)
        y = resample_poly(y, SR, sr)
        parts.append(level(y))
        parts.append(np.zeros(int(SR * gap)))
    parts.append(np.zeros(int(SR * 0.6)))   # a beat before the loop comes round
    y = np.concatenate(parts)
    seconds = len(y) / SR
    if seconds > MAX_SECONDS:
        raise SystemExit(f'{name}: {seconds:.1f}s is over the {MAX_SECONDS}s limit; cut a line')
    y = y / max(1.0, np.abs(y).max()) * 0.97

    tmp = tempfile.NamedTemporaryFile(suffix='.wav', delete=False); tmp.close()
    wavfile.write(tmp.name, SR, (y * 32767).astype(np.int16))
    out = os.path.join(OUT, name + '.caf')
    subprocess.run(['afconvert', '-f', 'caff', '-d', f'ima4@{SR}', '-c', '1', tmp.name, out], check=True)
    os.unlink(tmp.name)
    rms = float(np.sqrt((y ** 2).mean()))
    print(f'{name:20s} {voice:11s} {seconds:5.1f}s  {len(lines)} lines  peak {np.abs(y).max():.2f}  '
          f'rms {rms:.3f}  {os.path.getsize(out) / 1024:4.0f} KB')


def main():
    kokoro = Kokoro(os.path.join(CACHE, 'kokoro-v1.0.onnx'), os.path.join(CACHE, 'voices-v1.0.bin'))
    only = set(sys.argv[2:])
    for name, (voice, lang, speed, gap, lines) in SOUNDS.items():
        if only and name not in only:
            continue
        build(kokoro, name, voice, lang, speed, gap, lines)


if __name__ == '__main__':
    main()
