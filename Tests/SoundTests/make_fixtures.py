#!/usr/bin/env python3
"""Fixtures for the imported-sound stress test: every kind of file a user
might pick in Files. Usage: make_fixtures.py <out-dir>
MP3s need the `lameenc` module (pip install lameenc); skipped without it."""
import os, struct, subprocess, sys, wave
import numpy as np

out = sys.argv[1]
good = os.path.join(out, "good"); bad = os.path.join(out, "bad")
os.makedirs(good, exist_ok=True); os.makedirs(bad, exist_ok=True)
rng = np.random.default_rng(7)

def tone(sr, seconds, ch=2, amp=0.8, dc=0.0):
    t = np.arange(int(sr * seconds)) / sr
    x = amp * np.sin(2 * np.pi * 440 * t) * (0.6 + 0.4 * np.sin(2 * np.pi * 3 * t)) + dc
    if len(x): x[np.argmax(np.abs(x))] = np.sign(x[np.argmax(np.abs(x))] or 1) * (amp + abs(dc))
    return np.stack([x * (1 - 0.1 * c) if c else x for c in range(ch)], 1)

def write_wav(path, data, sr, width=2):
    w = wave.open(path, "wb"); w.setnchannels(data.shape[1]); w.setsampwidth(width); w.setframerate(sr)
    d = np.clip(data, -1, 1)
    if width == 1:   raw = ((d * 127) + 128).astype("u1").tobytes()
    elif width == 2: raw = (d * 32767).astype("<i2").tobytes()
    else:
        i = (d * 8388607).astype("<i4"); raw = b"".join(struct.pack("<i", v)[:3] for v in i.flatten())
    w.writeframes(raw); w.close()

def af(src, dst, *args):
    r = subprocess.run(["afconvert", *args, src, dst], capture_output=True)
    if r.returncode != 0 and os.path.exists(dst): os.remove(dst)
    return r.returncode == 0

def mp3(path, data, sr, bitrate=128, vbr=False):
    try: import lameenc
    except ImportError: return False
    e = lameenc.Encoder(); e.set_bit_rate(bitrate); e.set_in_sample_rate(sr)
    e.set_channels(data.shape[1]); e.set_quality(7); e.silence()
    if vbr and hasattr(e, "set_vbr"): e.set_vbr(4)
    pcm = (np.clip(data, -1, 1) * 32767).astype("<i2").tobytes()
    open(path, "wb").write(bytes(e.encode(pcm)) + bytes(e.flush())); return True

# --- sample rates x channels, plain WAV
for sr in (8000, 11025, 16000, 22050, 32000, 44100, 48000, 96000):
    for ch in (1, 2):
        write_wav(f"{good}/wav_{sr}_{ch}ch.wav", tone(sr, 3, ch), sr)
write_wav(f"{good}/wav_8bit.wav", tone(22050, 2, 1), 22050, 1)
write_wav(f"{good}/wav_24bit.wav", tone(48000, 2, 2), 48000, 3)

# --- loudness: whisper-quiet to clipping, DC offset
for name, amp in (("whisper_-50dB", 0.003), ("quiet_-40dB", 0.01), ("quiet_-26dB", 0.05),
                  ("quiet_-10dB", 0.3), ("hot_0dB", 1.0)):
    write_wav(f"{good}/loud_{name}.wav", tone(44100, 3, 2, amp), 44100)
write_wav(f"{good}/loud_dc_offset.wav", tone(44100, 3, 2, 0.2, dc=0.3), 44100)

# --- durations
for name, secs in (("50ms", 0.05), ("300ms", 0.3), ("1s", 1), ("45s", 45), ("4min", 240)):
    write_wav(f"{good}/dur_{name}.wav", tone(44100, secs, 2), 44100)

# --- containers / codecs (from one master)
master = f"{out}/master.wav"; write_wav(master, tone(44100, 6, 2, 0.5), 44100)
mono = f"{out}/master_mono.wav"; write_wav(mono, tone(44100, 6, 1, 0.5), 44100)
af(master, f"{good}/aac.m4a", "-f", "m4af", "-d", "aac")
af(master, f"{good}/aac_he.m4a", "-f", "m4af", "-d", "aach")
af(master, f"{good}/alac.m4a", "-f", "m4af", "-d", "alac")
af(master, f"{good}/ringtone.m4r", "-f", "m4af", "-d", "aac")
af(master, f"{good}/audiobook.m4b", "-f", "m4af", "-d", "aac")
af(master, f"{good}/audio.mp4", "-f", "mp4f", "-d", "aac")
af(master, f"{good}/adts.aac", "-f", "adts", "-d", "aac")
af(master, f"{good}/ima4.caf", "-f", "caff", "-d", "ima4")
af(master, f"{good}/pcm.caf", "-f", "caff", "-d", "LEI16")
af(master, f"{good}/float32.wav", "-f", "WAVE", "-d", "LEF32")
af(master, f"{good}/ulaw.wav", "-f", "WAVE", "-d", "ulaw")
af(master, f"{good}/big_endian.aiff", "-f", "AIFF", "-d", "BEI16")
af(master, f"{good}/short_ext.aif", "-f", "AIFF", "-d", "BEI16")
af(master, f"{good}/compressed.aifc", "-f", "AIFC", "-d", "ima4")
af(master, f"{good}/lossless.flac", "-f", "flac", "-d", "flac")
af(mono, f"{good}/voice_memo_mono.m4a", "-f", "m4af", "-d", "aac")
af(mono, f"{good}/amr_voice.3gp", "-f", "3gpp", "-d", "samr@8000")
mp3(f"{good}/cbr128.mp3", tone(44100, 6, 2, 0.5), 44100)
mp3(f"{good}/cbr320_48k.mp3", tone(48000, 6, 2, 0.5), 48000, 320)
mp3(f"{good}/mono_64.mp3", tone(22050, 6, 1, 0.5), 22050, 64)
mp3(f"{good}/quiet_song.mp3", tone(44100, 6, 2, 0.04), 44100)
mp3(f"{good}/long_12min.mp3", tone(44100, 720, 2, 0.5), 44100)
mp3(f"{good}/UPPERCASE.MP3", tone(44100, 3, 2, 0.5), 44100)

# --- names
import shutil
for name in ("My Song (Live) — remix.wav", "日本語の曲.wav", "🎵 wake up 🎵.wav", "a:b|c?d*e.wav",
             ".hidden start.wav", "x" * 180 + ".wav", "no_extension", "trailing space .wav",
             "two.dots.in.name.wav"):
    shutil.copy(f"{good}/wav_44100_2ch.wav", os.path.join(good, name))
# wrong extensions: content decides, not the name
if os.path.exists(f"{good}/cbr128.mp3"): shutil.copy(f"{good}/cbr128.mp3", f"{good}/mp3_named.wav")
shutil.copy(f"{good}/wav_44100_2ch.wav", f"{good}/wav_named.mp3")
shutil.copy(f"{good}/aac.m4a", f"{good}/m4a_named.bin")

# --- 5.1 surround (kept as-is, must still play)
write_wav(f"{good}/surround_6ch.wav", tone(48000, 2, 6), 48000)

# --- must be REFUSED
open(f"{bad}/empty.mp3", "wb").close()
open(f"{bad}/text.mp3", "w").write("this is not audio\n" * 200)
open(f"{bad}/random.m4a", "wb").write(rng.bytes(60000))
open(f"{bad}/photo.wav", "wb").write(b"\xff\xd8\xff\xe0" + rng.bytes(30000))
write_wav(f"{bad}/all_zero.wav", np.zeros((44100, 2)), 44100)
write_wav(f"{bad}/header_only.wav", np.zeros((0, 2)), 44100)
d = open(f"{good}/aac.m4a", "rb").read(); open(f"{bad}/truncated.m4a", "wb").write(d[: len(d) // 3])
open(f"{bad}/pdf.m4a", "wb").write(b"%PDF-1.4\n" + rng.bytes(5000))
print(len(os.listdir(good)), "good,", len(os.listdir(bad)), "bad")
