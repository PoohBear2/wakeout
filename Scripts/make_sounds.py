#!/usr/bin/env python3
"""Render the Wakeout sound library — with REAL sampled instruments.

Usage: python3 Scripts/make_sounds.py <GeneralUser-GS.sf2> [outdir] [only_name ...]
       (default outdir: PushupAlarm/Audio)

Every song and most effects are rendered through the GeneralUser GS SoundFont
(github.com/mrbumpy409/GeneralUser-GS — free for commercial use): sampled
grand piano, church bells, pipe organ, choir, brass, strings, harp, music box,
ukulele, drum kits, plus its real recordings of dogs, birds, rain, thunder,
sea, wind chimes, siren, heartbeat, laughing, applause, door creaks and so on.
Melodies are public domain (traditional carols, Chopin, Grieg, Beethoven,
Burns); everything else is original. Output: 32 kHz mono IMA4 CAF, seamless loops.

The four animal sounds — rooster_riot, cat_concert, dog_chorus, crickets —
are NOT rendered here any more: they are real CC0 recordings, built by
Scripts/make_animal_sounds.py. This script skips them so a full re-render
can never overwrite a real animal with a synthesized one.
"""
import os, re, subprocess, sys, tempfile, wave
import numpy as np
import tinysoundfont as tsf

SR = 44100
if len(sys.argv) < 2 or not sys.argv[1].endswith('.sf2'):
    sys.exit('usage: make_sounds.py <GeneralUser-GS.sf2> [outdir] [names...]')
SF2 = sys.argv[1]
HERE = os.path.dirname(os.path.abspath(__file__))
OUT = sys.argv[2] if len(sys.argv) > 2 else os.path.join(HERE, '..', 'PushupAlarm', 'Audio')
os.makedirs(OUT, exist_ok=True)
rng = np.random.default_rng(7)

# ───────────────────────── instruments (bank, preset) ─────────────────────────
PIANO=(0,0); BRIGHT=(0,1); EPIANO=(0,4); HARPSI=(0,6); CELESTA=(0,8); GLOCK=(0,9); MUSICBOX=(0,10)
VIBES=(0,11); MARIMBA=(0,12); XYLO=(0,13); TUBULAR=(0,14); CHURCH_BELLS=(8,14); DRAWBAR=(0,16)
PERC_ORGAN=(0,17); CHURCH_ORGAN=(0,19); ACCORDION=(0,21); NYLON=(0,24); STEEL=(0,25); UKULELE=(8,24)
CLEAN_GT=(0,27); OVERDRIVE=(0,29); DIST_GT=(0,30); ACOUSTIC_BASS=(0,32); FINGER_BASS=(0,33); SLAP_BASS=(0,36)
VIOLIN=(0,40); CELLO=(0,42); PIZZ=(0,45); HARP=(0,46); TIMPANI=(0,47); STRINGS=(0,48); SLOW_STRINGS=(0,49)
CHOIR=(0,52); OOHS=(0,53); ORCH_HIT=(0,55); TRUMPET=(0,56); TROMBONE=(0,57); TUBA=(0,58); HORN=(0,60)
BRASS=(0,61); SAX=(0,66); OBOE=(0,68); BASSOON=(0,70); CLARINET=(0,71); PICCOLO=(0,72); FLUTE=(0,73)
RECORDER=(0,74); PAN_FLUTE=(0,75); WHISTLE=(0,78); OCARINA=(0,79); SQUARE=(0,80); SAW=(0,81)
PAD_WARM=(0,89); PAD_HALO=(0,94); CRYSTAL=(0,98); SITAR=(0,104); SHAMISEN=(0,106); KOTO=(0,107)
STEEL_DRUM=(0,114); TAIKO=(0,116); TINKLE=(0,112)
# Real recordings (one-shot samples) — play key 60 unless noted.
SEASHORE=(0,122); BIRDS=(0,123); TELEPHONE=(0,124); HELICOPTER=(0,125); APPLAUSE=(0,126); GUNSHOT=(0,127)
RAIN=(1,122); DOG=(1,123); TELEPHONE2=(1,124); CAR_ENGINE=(1,125); LAUGHING=(1,126)
THUNDER=(2,122); GALLOP=(2,123); DOOR_CREAK=(2,124); SCREAM=(2,126)
WIND=(3,122); BIRD2=(3,123); DOOR=(3,124); EXPLOSION=(3,127)
STREAM=(4,122); HEARTBEAT=(4,126); BUBBLES=(5,122); WINDCHIME=(5,124); SIREN=(5,125); FOOTSTEPS=(5,126)
TRAIN=(6,125); JET=(7,125)
# Drum kit keys (GM / GS Standard kit)
KICK=36; SNARE=38; SIDESTICK=37; CLAP=39; HAT=42; OHAT=46; CRASH=49; RIDE=51; CHINESE_CYM=52
LTOM=45; MTOM=47; HTOM=50; COWBELL=56; TAMB=54; WOODBLK=76; LWOODBLK=77; AGOGO=67; LAGOGO=68
SHAKER=82; JINGLE_BELL=83; BELLTREE=84; CASTANET=85; SLAP=28; TRIANGLE=81; CABASA=69

NOTE_IDX = {'C': 0, 'D': 2, 'E': 4, 'F': 5, 'G': 7, 'A': 9, 'B': 11}
def midi(name):
    n = NOTE_IDX[name[0]]; i = 1
    if name[1] == '#': n += 1; i += 1
    elif name[1] == 'b': n -= 1; i += 1
    return 12 * (int(name[i:]) + 1) + n

# ───────────────────────── sequencer ─────────────────────────
class Song:
    """Collects timed MIDI events, renders them through the SoundFont."""
    def __init__(self):
        self.events = []     # (time, order, kind, chan, a, b)
        self.progs = {}      # chan -> (bank, preset, drums)
        self.n = 0
        self.bend_range = {}

    def inst(self, chan, prog, drums=False):
        self.progs[chan] = (prog[0], prog[1], drums); return chan

    def _ev(self, t, kind, chan, a=0, b=0):
        self.events.append((t, self.n, kind, chan, a, b)); self.n += 1

    def note(self, chan, key, t, dur, vel=100):
        if isinstance(key, str): key = midi(key)
        self._ev(t, 'on', chan, key, vel); self._ev(t + dur, 'off', chan, key)

    def bend(self, chan, t, semis, rng_semis=12):
        """Pitch bend by `semis` semitones at time t."""
        self.bend_range[chan] = rng_semis
        v = int(8192 + 8191 * max(-1, min(1, semis / rng_semis)))
        self._ev(t, 'bend', chan, v)

    def seq(self, notes, bpm, chan, vel=100, octave=0, start=0.0, legato=0.9, vel_jitter=8):
        """'E4:1 r:0.5 ...' beats = quarter notes. Returns end time."""
        beat = 60 / bpm; t = start
        # Regex tokenizer so a repeated melody string ("...G5:2" + "G5:0.5...")
        # still splits correctly without a separating space.
        for tok in re.findall(r'[A-Gr][#b]?\d*:\d+(?:\.\d+)?', notes):
            name, _, beats = tok.partition(':'); d = float(beats or 1) * beat
            if name != 'r' and vel > 0:
                v = int(np.clip(vel + rng.integers(-vel_jitter, vel_jitter + 1), 1, 127))
                self.note(chan, midi(name) + 12 * octave, t, d * legato, v)
            t += d
        return t

    def chords(self, prog, bpm, chan, vel=70, start=0.0, legato=0.98, strum=0.0):
        beat = 60 / bpm; t = start
        for names, beats in prog:
            d = beats * beat
            if names != 'r':
                for k, nm in enumerate(names.split()):
                    self.note(chan, nm, t + k * strum, max(0.05, d * legato - k * strum), vel)
            t += d
        return t

    def drums(self, chan, bpm, pats, bars=4, step=0.5, start=0.0, vel=None):
        """pats: {key: '1000 1000 ...'} ('1' hit, '2' accent, '.'/'0' rest)."""
        vel = vel or {}; beat = 60 / bpm; total = int(bars * 4 / step)
        for key, pat in pats.items():
            pat = pat.replace(' ', '')
            for i in range(total):
                c = pat[i % len(pat)]
                if c in '12':
                    v = vel.get(key, 100) + (15 if c == '2' else 0)
                    self.note(chan, key, start + i * step * beat, 0.2, min(127, v))
        return start + bars * 4 * beat

    def fx(self, chan, t, key=60, dur=6.0, vel=110):
        self.note(chan, key, t, dur, vel)

    def render(self, seconds, gain_db=0.0):
        synth = tsf.Synth(samplerate=SR)
        sf = synth.sfload(SF2, gain=gain_db)
        for chan, (bank, preset, drums) in self.progs.items():
            synth.program_select(chan, sf, bank, preset, drums)
        for chan, r in self.bend_range.items():
            synth.pitchbend_range(chan, r)
        evs = sorted(self.events, key=lambda e: (e[0], e[1]))
        total = int(seconds * SR); block = 512; out = np.zeros(total, dtype=np.float32)
        i = 0; pos = 0
        while pos < total:
            t_end = (pos + block) / SR
            while i < len(evs) and evs[i][0] < t_end:
                _, _, kind, chan, a, b = evs[i]; i += 1
                if kind == 'on': synth.noteon(chan, a, b)
                elif kind == 'off': synth.noteoff(chan, a)
                elif kind == 'bend': synth.pitchbend(chan, a)
            n = min(block, total - pos)
            buf = np.frombuffer(bytes(synth.generate(n)), dtype=np.float32)
            out[pos:pos + n] = 0.5 * (buf[0::2] + buf[1::2])
            pos += n
        return out.astype(np.float64)

# ───────────────────────── post-processing ─────────────────────────
def t_axis(dur): return np.arange(int(SR * dur)) / SR
def env(n, a=0.01, d=0.05, s=0.8, r=0.05):
    a_n, d_n, r_n = int(a * SR), int(d * SR), int(r * SR); s_n = max(0, n - a_n - d_n - r_n)
    e = np.concatenate([np.linspace(0, 1, a_n, endpoint=False), np.linspace(1, s, d_n, endpoint=False), np.full(s_n, s), np.linspace(s, 0, r_n)])
    return e[:n] if len(e) >= n else np.pad(e, (0, n - len(e)))
def lowpass(y, cutoff):
    Y = np.fft.rfft(y); f = np.fft.rfftfreq(len(y), 1 / SR); Y *= 1 / (1 + (f / cutoff) ** 4); return np.fft.irfft(Y, n=len(y))
def highpass(y, cutoff):
    Y = np.fft.rfft(y); f = np.fft.rfftfreq(len(y), 1 / SR); Y *= 1 / (1 + (cutoff / (f + 1e-6)) ** 4); return np.fft.irfft(Y, n=len(y))
def bandpass(y, lo, hi): return highpass(lowpass(y, hi), lo)
def reverb(y, decay=0.35, wet=0.3, delays=(0.031, 0.043, 0.057, 0.071, 0.089)):
    out = y.copy()
    for d in delays:
        n = int(d * SR); z = np.zeros_like(y); z[n:] = y[:-n] * decay; out += z * wet
        n2 = int(d * 2.3 * SR); z = np.zeros_like(y); z[n2:] = y[:-n2] * decay * 0.5; out += z * wet
    return out
def hall(y): return reverb(y, decay=0.45, wet=0.45, delays=(0.041, 0.059, 0.073, 0.097, 0.127, 0.151))
def mix(*parts, gains=None):
    n = max(len(p) for p in parts); out = np.zeros(n)
    for i, p in enumerate(parts): out[:len(p)] += p * (1 if gains is None else gains[i])
    return out
def at(buf, start, part, gain=1.0):
    s = int(start * SR); e = s + len(part)
    if e > len(buf): buf = np.pad(buf, (0, e - len(buf)))
    buf[s:e] += part * gain; return buf
def fit(y, n): return np.pad(y, (0, max(0, n - len(y))))[:n]
def normalize(y, peak=0.95):
    m = np.abs(y).max(); return y * (peak / m) if m > 0 else y
def compress(y, thresh=0.5, ratio=3.0):
    """Gentle peak compression so quiet samples sit level with loud ones."""
    a = np.abs(y); over = a > thresh
    g = np.ones_like(y); g[over] = (thresh + (a[over] - thresh) / ratio) / a[over]
    return y * g
def loopify(y, fade=0.02):
    n = int(fade * SR); y = y.copy(); y[:n] *= np.linspace(0, 1, n); y[-n:] *= np.linspace(1, 0, n); return y
def noise(dur): return rng.standard_normal(int(SR * dur))
def osc(f, dur, wave='sine', vib=0.0, vib_rate=5.0):
    t = t_axis(dur); ph = 2 * np.pi * f * t + (vib * np.sin(2 * np.pi * vib_rate * t) if vib else 0)
    if wave == 'sine': return np.sin(ph)
    if wave == 'square': return np.sign(np.sin(ph)) * 0.7
    return 2 * ((f * t) % 1) - 1
def sweep(f0, f1, dur, wave='sine'):
    t = t_axis(dur); f = f0 + (f1 - f0) * t / dur; cyc = np.cumsum(f) / SR; ph = 2 * np.pi * cyc
    if wave == 'sine': return np.sin(ph)
    if wave == 'square': return np.sign(np.sin(ph)) * 0.7
    return 2 * (cyc % 1) - 1
def silence(d): return np.zeros(int(d * SR))
def cat(*p): return np.concatenate(p)

# ───────────────────────── melodies (public domain) ─────────────────────────
JINGLE = "E4:1 E4:1 E4:2 E4:1 E4:1 E4:2 E4:1 G4:1 C4:1.5 D4:0.5 E4:4 F4:1 F4:1 F4:1.5 F4:0.5 F4:1 E4:1 E4:1 E4:0.5 E4:0.5 E4:1 D4:1 D4:1 E4:1 D4:2 G4:2"
JINGLE_HARM = "C4:1 C4:1 C4:2 C4:1 C4:1 C4:2 C4:1 E4:1 G3:1.5 B3:0.5 C4:4 D4:1 D4:1 D4:1.5 D4:0.5 D4:1 C4:1 C4:1 C4:0.5 C4:0.5 C4:1 B3:1 B3:1 C4:1 B3:2 D4:2"
JINGLE_BASS = [('C3 G3', 2), ('C3 G3', 2), ('C3 G3', 2), ('C3 G3', 2), ('F3 C4', 2), ('C3 G3', 2), ('G3 D4', 2), ('G3 D4', 2), ('F3 C4', 2), ('C3 G3', 2), ('G3 D4', 2), ('C3 G3', 2)]
WE_WISH = ("C4:1 F4:1 F4:0.5 G4:0.5 F4:0.5 E4:0.5 D4:1 D4:1 D4:1 G4:1 G4:0.5 A4:0.5 G4:0.5 F4:0.5 E4:1 C4:1 C4:1 "
           "A4:1 A4:0.5 Bb4:0.5 A4:0.5 G4:0.5 F4:1 D4:1 C4:0.5 C4:0.5 D4:1 G4:1 E4:1 F4:2 r:1")
WE_WISH_CH = [('F3 A3 C4', 1), ('F3 A3 C4', 3), ('Bb3 D4 F4', 3), ('G3 Bb3 D4', 3), ('C3 E3 G3', 3), ('A3 C4 E4', 3), ('D3 F3 A3', 3), ('Bb2 D3 F3', 2), ('C3 E3 G3', 2), ('F3 A3 C4', 2), ('F3 A3 C4', 1)]
DECK = ("G4:1.5 F4:0.5 E4:1 D4:1 C4:1 D4:1 E4:1 C4:1 D4:0.5 E4:0.5 F4:0.5 D4:0.5 E4:1.5 D4:0.5 C4:1 B3:1 C4:2 "
        "G4:1.5 F4:0.5 E4:1 D4:1 C4:1 D4:1 E4:1 C4:1 D4:0.5 E4:0.5 F4:0.5 D4:0.5 E4:1.5 D4:0.5 C4:1 B3:1 C4:2 r:1")
DECK_CH = [('C3 E3 G3', 2), ('G2 D3 G3', 2), ('C3 E3 G3', 2), ('G2 D3 G3', 2), ('F2 C3 A3', 2), ('G2 D3 G3', 2), ('C3 E3 G3', 4)] * 2 + [('C3 E3 G3', 1)]
SILENT = ("G4:1.5 A4:0.5 G4:1 E4:3 G4:1.5 A4:0.5 G4:1 E4:3 D5:2 D5:1 B4:3 C5:2 C5:1 G4:3 "
          "A4:2 A4:1 C5:1.5 B4:0.5 A4:1 G4:1.5 A4:0.5 G4:1 E4:3 A4:2 A4:1 C5:1.5 B4:0.5 A4:1 G4:1.5 A4:0.5 G4:1 E4:3 "
          "D5:2 D5:1 F5:1.5 D5:0.5 B4:1 C5:3 E5:3 C5:1 G4:1 E4:1 G4:1.5 F4:0.5 D4:1 C4:4 r:2")
SILENT_CH = [('C3 G3 E4', 6), ('C3 G3 E4', 6), ('G2 D3 B3', 6), ('C3 G3 E4', 6), ('F2 C3 A3', 6), ('C3 G3 E4', 6), ('F2 C3 A3', 6), ('C3 G3 E4', 6), ('G2 D3 B3', 6), ('C3 G3 E4', 6), ('C3 G3 E4', 6)]
JOY = ("C5:1.5 B4:0.5 A4:1 G4:1.5 F4:0.5 E4:1 D4:1 C4:1.5 G4:0.5 A4:1.5 A4:0.5 B4:1.5 B4:0.5 C5:3 "
       "C5:0.5 C5:0.5 B4:0.5 A4:0.5 G4:0.5 G4:0.5 F4:0.5 E4:0.5 C5:0.5 C5:0.5 B4:0.5 A4:0.5 G4:0.5 G4:0.5 F4:0.5 E4:0.5 "
       "E4:0.5 E4:0.5 E4:0.5 E4:0.5 E4:0.5 F4:0.5 G4:1.5 F4:0.5 E4:0.5 D4:0.5 D4:0.5 D4:0.5 D4:0.5 E4:0.5 F4:1.5 E4:0.5 D4:0.5 "
       "C4:1 C5:1 A4:1.5 G4:0.5 F4:0.5 E4:0.5 F4:1 E4:1 D4:1 C4:3 r:1")
JOY_CH = [('C3 E3 G3', 4), ('G2 D3 G3', 2), ('C3 E3 G3', 2), ('G2 D3 G3', 4), ('C3 E3 G3', 4), ('C3 E3 G3', 4), ('C3 E3 G3', 4), ('G2 D3 G3', 4), ('F2 C3 A3', 2), ('C3 E3 G3', 1), ('G2 D3 G3', 1), ('C3 E3 G3', 4)]
O_TREE = ("C4:1 F4:0.5 F4:0.5 F4:1.5 G4:0.5 A4:0.5 A4:0.5 A4:1.5 A4:0.5 G4:0.5 A4:0.5 Bb4:1.5 E4:1 G4:1 F4:2 "
          "C4:1 F4:0.5 F4:0.5 F4:1.5 G4:0.5 A4:0.5 A4:0.5 A4:1.5 A4:0.5 G4:0.5 A4:0.5 Bb4:1.5 E4:1 G4:1 F4:2 "
          "C5:0.5 C5:0.5 A4:0.5 D5:1.5 C5:0.5 C5:0.5 Bb4:0.5 Bb4:1.5 Bb4:0.5 Bb4:0.5 G4:0.5 C5:1.5 Bb4:0.5 Bb4:0.5 A4:0.5 A4:1.5 r:1")
O_TREE_CH = [('F3 A3 C4', 1), ('F3 A3 C4', 3), ('F3 A3 C4', 3), ('C3 G3 Bb3', 2), ('F3 A3 C4', 3), ('F3 A3 C4', 3), ('F3 A3 C4', 3), ('C3 G3 Bb3', 2), ('F3 A3 C4', 3), ('F3 A3 C4', 2), ('Bb2 D3 F3', 2), ('C3 E3 G3', 2), ('F3 A3 C4', 2), ('C3 E3 G3', 2), ('F3 A3 C4', 3)]
AULD = ("G3:1 C4:1.5 B3:0.5 C4:1 E4:1 D4:1.5 C4:0.5 D4:1 E4:0.5 D4:0.5 C4:1.5 C4:0.5 E4:1 G4:1 A4:3 "
        "A4:1 G4:1.5 E4:0.5 E4:1 C4:1 D4:1.5 C4:0.5 D4:1 E4:0.5 D4:0.5 C4:1.5 A3:0.5 A3:1 G3:1 C4:3 r:1")
AULD_CH = [('C3 E3 G3', 1), ('C3 E3 G3', 4), ('G2 D3 G3', 4), ('C3 E3 G3', 4), ('F2 C3 A3', 4), ('C3 E3 G3', 4), ('G2 D3 G3', 4), ('C3 E3 G3', 2), ('G2 D3 G3', 2), ('C3 E3 G3', 4)]
AMAZING = ("G3:1 C4:2 E4:0.5 C4:0.5 E4:2 D4:1 C4:2 A3:1 G3:2 G3:1 C4:2 E4:0.5 C4:0.5 E4:2 D4:1 G4:3 "
           "G4:2 E4:1 G4:1.5 E4:0.5 G4:0.5 E4:0.5 C4:2 A3:1 G3:2 G3:1 C4:2 E4:0.5 C4:0.5 E4:2 D4:1 C4:3 r:2")
AMAZING_CH = [('C3 G3 E4', 1), ('C3 G3 E4', 3), ('C3 G3 E4', 3), ('F3 A3 C4', 3), ('C3 G3 E4', 3), ('C3 G3 E4', 3), ('G2 D3 B3', 3), ('C3 G3 E4', 3), ('C3 G3 E4', 3), ('F3 A3 C4', 3), ('C3 G3 E4', 3), ('G2 D3 B3', 3), ('C3 G3 E4', 5)]
ODE = ("E4:1 E4:1 F4:1 G4:1 G4:1 F4:1 E4:1 D4:1 C4:1 C4:1 D4:1 E4:1 E4:1.5 D4:0.5 D4:2 "
       "E4:1 E4:1 F4:1 G4:1 G4:1 F4:1 E4:1 D4:1 C4:1 C4:1 D4:1 E4:1 D4:1.5 C4:0.5 C4:2 r:1")
ODE_CH = [('C3 E3 G3', 4), ('G2 D3 G3', 2), ('C3 E3 G3', 2), ('C3 E3 G3', 2), ('G2 D3 G3', 2), ('G2 D3 G3', 2), ('G2 D3 G3', 2),
          ('C3 E3 G3', 4), ('G2 D3 G3', 2), ('C3 E3 G3', 2), ('C3 E3 G3', 2), ('G2 D3 G3', 2), ('G2 D3 G3', 2), ('C3 E3 G3', 3)]
GREEN = ("A4:1 C5:2 D5:1 E5:1.5 F5:0.5 E5:1 D5:2 B4:1 G4:1.5 A4:0.5 B4:1 C5:2 A4:1 A4:1.5 G#4:0.5 A4:1 B4:2 G#4:1 E4:2 A4:1 "
         "C5:2 D5:1 E5:1.5 F5:0.5 E5:1 D5:2 B4:1 G4:1.5 A4:0.5 B4:1 C5:1.5 B4:0.5 A4:1 G#4:1.5 F#4:0.5 G#4:1 A4:3 "
         "G5:3 G5:1.5 F#5:0.5 E5:1 D5:2 B4:1 G4:1.5 A4:0.5 B4:1 C5:2 A4:1 A4:1.5 G#4:0.5 A4:1 B4:2 G#4:1 E4:3 "
         "G5:3 G5:1.5 F#5:0.5 E5:1 D5:2 B4:1 G4:1.5 A4:0.5 B4:1 C5:1.5 B4:0.5 A4:1 G#4:1.5 F#4:0.5 G#4:1 A4:3")
GREEN_CH = [('A3 C4 E4', 1), ('A3 C4 E4', 3), ('C4 E4 G4', 3), ('G3 B3 D4', 3), ('A3 C4 E4', 3), ('F3 A3 C4', 3), ('E3 G#3 B3', 3), ('A3 C4 E4', 3),
            ('A3 C4 E4', 3), ('C4 E4 G4', 3), ('G3 B3 D4', 3), ('A3 C4 E4', 3), ('F3 A3 C4', 1.5), ('E3 G#3 B3', 1.5), ('A3 C4 E4', 3),
            ('C4 E4 G4', 3), ('C4 E4 G4', 3), ('G3 B3 D4', 3), ('A3 C4 E4', 3), ('F3 A3 C4', 3), ('E3 G#3 B3', 3), ('E3 G#3 B3', 3),
            ('C4 E4 G4', 3), ('C4 E4 G4', 3), ('G3 B3 D4', 3), ('A3 C4 E4', 3), ('F3 A3 C4', 1.5), ('E3 G#3 B3', 1.5), ('A3 C4 E4', 3)]
MTN_KING = ("B3:0.5 C#4:0.5 D4:0.5 E4:0.5 F#4:0.5 D4:0.5 F#4:1 F4:0.5 D4:0.5 F4:1 E4:0.5 C#4:0.5 E4:1 "
            "B3:0.5 C#4:0.5 D4:0.5 E4:0.5 F#4:0.5 D4:0.5 F#4:0.5 B4:0.5 A4:0.5 F#4:0.5 D4:0.5 F#4:0.5 A4:2")
FUNERAL = "A3:2 A3:1.5 A3:0.5 A3:2 C4:2 B3:1.5 B3:0.5 A3:2 A3:2 G#3:1.5 G#3:0.5 A3:4 r:2"
FUNERAL_CH = [('A2 E3 A3', 4), ('A2 E3 A3', 2), ('F2 C3 F3', 2), ('E2 B2 E3', 2), ('A2 E3 A3', 2), ('A2 E3 A3', 2), ('E2 G#2 E3', 2), ('A2 E3 A3', 4), ('A2 E3 A3', 2)]
JASMINE = ("E4:0.5 E4:0.5 G4:0.5 A4:0.5 C5:0.5 C5:0.5 A4:0.5 G4:1 G4:0.5 A4:0.5 G4:2 "
           "E4:0.5 E4:0.5 G4:0.5 A4:0.5 C5:0.5 C5:0.5 A4:0.5 G4:1 G4:0.5 A4:0.5 G4:2 "
           "G4:1 G4:1 G4:1 E4:0.5 G4:0.5 A4:1 A4:1 G4:2 E4:0.5 D4:0.5 E4:1 G4:1 D4:0.5 E4:0.5 C4:1 D4:0.5 C4:0.5 A3:2 r:1")
REVEILLE = ("G4:0.5 C5:0.5 E5:0.5 C5:0.5 G4:0.5 C5:0.5 E5:0.5 C5:0.5 G4:0.5 C5:0.5 E5:0.5 C5:0.5 G4:0.5 E5:0.5 C5:1 "
            "G4:0.5 C5:0.5 E5:0.5 C5:0.5 G4:0.5 C5:0.5 E5:0.5 C5:0.5 G4:0.5 C5:0.5 E5:0.5 C5:0.5 G4:0.5 E5:0.5 C5:1 r:1")

# ───────────────────────── catalogue ─────────────────────────
TAIL = 2.5   # seconds of ring-out folded under the start of the loop

class Loop:
    """Audio plus its musical loop length; the ring-out past `length` is
    mixed under the first beats so the loop restarts without a seam."""
    def __init__(self, y, length): self.y, self.length = y, length

def seamless(y, length):
    L = int(length * SR)
    if len(y) <= L: return y
    out = y[:L].copy(); tail = y[L:]
    n = min(len(tail), L)
    out[:n] += tail[:n]
    return out

SOUNDS = {}
def sound(name):
    def deco(fn): SOUNDS[name] = fn; return fn
    return deco

def song_with(melody, bpm, lead, chords=None, chord_inst=STRINGS, lead_vel=100, chord_vel=60,
              harmony=None, harm_inst=None, drums=None, drum_vel=None, bars=None, octave=0,
              extra=None, length=None, post=hall, strum=0.0):
    s = Song()
    L = s.inst(0, lead); end = s.seq(melody, bpm, L, vel=lead_vel, octave=octave)
    if chords:
        C = s.inst(1, chord_inst); s.chords(chords, bpm, C, vel=chord_vel, strum=strum)
    if harmony:
        H = s.inst(2, harm_inst or lead); s.seq(harmony, bpm, H, vel=int(lead_vel * 0.75))
    if drums:
        D = s.inst(9, (128, 0), drums=True); s.drums(D, bpm, drums, bars=bars or int(end / (240 / bpm)) + 1, vel=drum_vel)
    if extra: extra(s, end)
    L = length or end
    y = s.render(L + TAIL)
    y = post(y) if post else y
    return Loop(y, L)

# --- Loud -------------------------------------------------------------------
@sound('air_raid_siren')
def _():
    s = Song(); S = s.inst(0, SIREN)
    for k in range(4): s.fx(S, k * 3.0, key=60, dur=3.2, vel=120)
    return s.render(12.5)
@sound('nuclear_meltdown')
def _():
    s = Song(); S = s.inst(0, SIREN); B = s.inst(1, (1, 80)); X = s.inst(2, EXPLOSION); H = s.inst(3, HELICOPTER)
    for k in range(3): s.fx(S, k * 4.0, key=55, dur=4.2, vel=115)
    for k in range(24): s.note(B, 'B6', k * 0.5, 0.12, 90)
    for k in range(5): s.fx(X, 1.0 + k * 2.4, key=48, dur=3, vel=120)
    s.fx(H, 0, key=48, dur=12, vel=70)
    return s.render(12.5)
@sound('submarine_dive')
def _():
    s = Song(); B = s.inst(0, BRASS); T = s.inst(1, TUBA); W = s.inst(2, SEASHORE)
    s.fx(W, 0, dur=12, vel=60)
    for k in range(5):
        t0 = k * 2.3
        s.note(B, 'E3', t0, 0.6, 115); s.note(B, 'C3', t0 + 0.55, 1.1, 115)
        s.note(T, 'E2', t0, 0.6, 110); s.note(T, 'C2', t0 + 0.55, 1.1, 110)
        s.bend(B, t0 + 0.55, -2, 12); s.bend(B, t0 + 1.7, 0, 12)
    return s.render(12.5)
@sound('fire_alarm')
def _():
    s = Song(); Q = s.inst(0, (1, 80))
    t = 0
    for rep in range(3):
        for _ in range(3): s.note(Q, 'G7', t, 0.5, 120); t += 1.0
        t += 1.0
    return s.render(t + 0.3, gain_db=3)
@sound('car_alarm_chaos')
def _():
    y = cat(*([sweep(700, 1300, 0.3, 'square'), sweep(1300, 700, 0.3, 'square')] * 6),
            *([cat(osc(1800, 0.1, 'square'), osc(1200, 0.1, 'square'), silence(0.05))] * 12),
            *([sweep(400, 1600, 0.6, 'saw')] * 5))
    return lowpass(y, 5000)
@sound('screaming_kettle')
def _():
    s = Song(); W = s.inst(0, WHISTLE); J = s.inst(1, JET)
    s.fx(J, 0, key=60, dur=8, vel=60)
    t = 0.0
    for i, n in enumerate(['A5', 'A#5', 'B5', 'C6', 'C#6', 'D6', 'D#6', 'E6', 'F6', 'F#6', 'G6']):
        s.note(W, n, t, 0.9, 70 + i * 5); t += 0.75
    s.note(W, 'G6', t, 3.5, 127); s.note(W, 'G#6', t + 1.5, 2.0, 120)
    return s.render(t + 4.0, gain_db=4)
@sound('foghorn')
def _():
    s = Song(); T = s.inst(0, TUBA); B = s.inst(1, TROMBONE); W = s.inst(2, SEASHORE)
    s.fx(W, 0, dur=12, vel=70)
    for k in range(3):
        s.note(T, 'Bb1', k * 3.6, 2.4, 120); s.note(B, 'Bb2', k * 3.6, 2.4, 100); s.note(B, 'F2', k * 3.6, 2.4, 90)
    return lowpass(s.render(11.5), 900)
@sound('dialup_nightmare')
def _():
    s = Song(); P = s.inst(0, TELEPHONE); Q = s.inst(1, (1, 80))
    s.fx(P, 0, dur=2.0, vel=120); s.fx(P, 2.5, dur=2.0, vel=120)
    t = 5.0
    for n, d in (('D6', .3), ('G6', .3), ('A#6', .25), ('G#6', .25), ('D6', .3), ('G6', .3)):
        s.note(Q, n, t, d, 100); t += d
    y = s.render(t + 3.5)
    screech = bandpass(noise(2.0), 900, 3500) * 0.5
    return at(y, t, screech)
@sound('smoke_detector')
def _():
    s = Song(); Q = s.inst(0, (1, 80)); t = 0
    for rep in range(4):
        for _ in range(3): s.note(Q, 'G7', t, 0.09, 120); t += 0.18
        t += 1.2
    return s.render(t, gain_db=3)
@sound('drill_sergeant')
def _():
    def extra(s, end):
        D = s.inst(9, (128, 0), drums=True)
        for i in range(24): s.note(D, SNARE, i * 0.045, 0.1, 40 + i * 3)
    return song_with(REVEILLE, 150, TRUMPET, lead_vel=115, extra=extra, post=lambda y: reverb(y, wet=0.2))

# --- Classic ----------------------------------------------------------------
@sound('old_school_bell')
def _():
    s = Song(); D = s.inst(9, (128, 0), drums=True)
    t = 0
    for burst in range(2):
        for i in range(44): s.note(D, AGOGO, t, 0.05, 110); t += 0.07
        t += 0.6
    return s.render(t + 0.8)
@sound('digital_beep')
def _():
    s = Song(); Q = s.inst(0, (1, 80)); t = 0
    for rep in range(5):
        for _ in range(4): s.note(Q, 'A6', t, 0.1, 110); t += 0.2
        t += 0.6
    return s.render(t)
@sound('twin_bell')
def _():
    s = Song(); D = s.inst(9, (128, 0), drums=True)
    for i in range(160): s.note(D, AGOGO if i % 2 else LAGOGO, i * 0.05, 0.04, 115)
    return s.render(8.4)
@sound('cuckoo_clock')
def _():
    s = Song(); O = s.inst(0, OCARINA); D = s.inst(9, (128, 0), drums=True)
    for k in range(6):
        t0 = k * 1.6
        s.note(O, 'F5', t0, 0.3, 100); s.note(O, 'D5', t0 + 0.35, 0.45, 95)
        s.note(D, WOODBLK, t0 + 1.0, 0.1, 60); s.note(D, LWOODBLK, t0 + 1.3, 0.1, 55)
    return s.render(10)
@sound('grandfather_clock')
def _():
    s = Song(); B = s.inst(0, TUBULAR); L = s.inst(1, TUBULAR)
    s.seq("E4:1 C4:1 D4:1 G3:2 G3:1 D4:1 E4:1 C4:2", 80, B, vel=105)
    for k in range(4): s.note(L, 'C3', 7.0 + k * 1.6, 1.5, 115)
    return hall(s.render(14))
@sound('rotary_phone')
def _():
    s = Song(); P = s.inst(0, TELEPHONE)
    for k in range(4): s.fx(P, k * 2.6, dur=2.0, vel=120)
    return s.render(10.5)
@sound('pager')
def _():
    s = Song(); Q = s.inst(0, (1, 80)); t = 0
    for rep in range(5):
        for _ in range(6): s.note(Q, 'F7', t, 0.07, 110); s.note(Q, 'B6', t + 0.07, 0.07, 110); t += 0.14
        t += 0.9
    return s.render(t)

# --- Nature -----------------------------------------------------------------
@sound('birds_at_dawn')
def _():
    s = Song(); B = s.inst(0, BIRDS); B2 = s.inst(1, BIRD2); W = s.inst(2, STREAM)
    s.fx(W, 0, dur=14, vel=45)
    for t0 in (0.2, 2.1, 4.4, 6.0, 8.3, 10.1, 12.0): s.fx(B, t0, key=60 + int(rng.integers(-3, 4)), dur=3, vel=100)
    for t0 in (1.2, 3.5, 5.3, 7.4, 9.2, 11.1): s.fx(B2, t0, key=62 + int(rng.integers(-4, 5)), dur=3, vel=95)
    return reverb(s.render(14), wet=0.2)
@sound('rooster_riot')
def _():
    # No sampled rooster available — formant-style synthesis.
    def crow(base):
        a = sweep(base, base * 1.5, 0.35, 'saw'); b = sweep(base * 1.5, base * 1.7, 0.3, 'saw')
        c = sweep(base * 1.7, base * 1.2, 0.5, 'saw'); d = sweep(base * 1.2, base * 0.9, 0.7, 'saw')
        y = cat(a, b, c, d); return lowpass(y * 0.7 + 0.2 * np.sign(y), 2800) * env(len(y), .03, .1, .9, .2)
    y = np.zeros(0)
    for t0, b in ((0, 480), (2.1, 520), (4.0, 440), (5.8, 560), (7.4, 500)): y = at(y, t0, crow(b))
    s = Song(); B = s.inst(0, BIRDS); s.fx(B, 0.5, dur=4); s.fx(B, 5.0, dur=4)
    return mix(cat(y, silence(0.5)), s.render(9.5) * 0.5)
@sound('ocean_waves')
def _():
    s = Song(); W = s.inst(0, SEASHORE)
    for k in range(3): s.fx(W, k * 4.5, dur=6, vel=110)
    return s.render(14)
@sound('rainfall')
def _():   # the shipped file went through level_rain.py: as rendered it is too quiet for a phone
    s = Song(); R = s.inst(0, RAIN); T = s.inst(1, THUNDER)
    for k in range(3): s.fx(R, k * 4.0, dur=6, vel=110)
    s.fx(T, 5.5, key=55, dur=5, vel=80)
    return s.render(13)
@sound('forest_stream')
def _():
    s = Song(); W = s.inst(0, STREAM); B = s.inst(1, BIRD2)
    for k in range(3): s.fx(W, k * 4.0, dur=6, vel=110)
    for t0 in (1.0, 4.2, 7.5, 10.0): s.fx(B, t0, key=60 + int(rng.integers(-3, 4)), dur=3, vel=85)
    return s.render(13)
@sound('thunderstorm')
def _():
    s = Song(); R = s.inst(0, RAIN); T = s.inst(1, THUNDER); W = s.inst(2, WIND)
    for k in range(3): s.fx(R, k * 4.0, dur=6, vel=105)
    s.fx(W, 0, dur=12, vel=70)
    s.fx(T, 1.2, key=52, dur=6, vel=120); s.fx(T, 6.8, key=58, dur=6, vel=110)
    return s.render(13)
@sound('crickets')
def _():
    # No sampled cricket; a cricket is practically a pure tone anyway.
    chirp = osc(4200, 0.03) * env(int(0.03*SR), .003, .01, .6, .01); c = cat(chirp, silence(0.03))
    one = cat(np.tile(c, 4), silence(0.25)); y = np.tile(one, 24) * 0.6
    s = Song(); W = s.inst(0, WIND); s.fx(W, 0, dur=12, vel=40)
    return mix(y, s.render(len(y) / SR) * 0.5)
@sound('wind_chimes')
def _():
    s = Song(); C = s.inst(0, WINDCHIME); W = s.inst(1, WIND)
    s.fx(W, 0, dur=12, vel=45)
    for t0 in (0.0, 3.2, 6.1, 9.0): s.fx(C, t0, key=60 + int(rng.integers(-2, 3)), dur=5, vel=100)
    return reverb(s.render(13), wet=0.35)

# --- Cheerful ---------------------------------------------------------------
SUNNY = "C5:0.5 E5:0.5 G5:0.5 E5:0.5 C5:0.5 E5:0.5 G5:1 A5:0.5 G5:0.5 E5:0.5 C5:0.5 D5:1 r:0.5 D5:0.5 F5:0.5 A5:0.5 F5:0.5 D5:0.5 F5:0.5 A5:1 G5:0.5 E5:0.5 D5:0.5 B4:0.5 C5:1 r:1"
SUNNY_CH = [('C4 E4 G4', 2), ('C4 E4 G4', 2), ('F3 A3 C4', 2), ('C4 E4 G4', 2), ('D4 F4 A4', 2), ('D4 F4 A4', 2), ('G3 B3 D4', 2), ('C4 E4 G4', 2)]
@sound('sunny_side_up')
def _():
    return song_with(SUNNY * 2, 150, MARIMBA, chords=SUNNY_CH * 2, chord_inst=UKULELE, chord_vel=75, strum=0.03,
                     drums={KICK: '1000 1000', HAT: '1010 1010', SNARE: '0000 1000', SHAKER: '0101 0101'},
                     drum_vel={HAT: 70, SHAKER: 60, SNARE: 90}, post=lambda y: reverb(y, wet=0.2))
UKE = "E5:0.5 G5:0.5 A5:1 G5:0.5 E5:0.5 D5:1 C5:0.5 D5:0.5 E5:1 G5:1 r:1 E5:0.5 G5:0.5 A5:1 G5:0.5 E5:0.5 D5:1 C5:2 r:1"
UKE_CH = [('C4 E4 G4 C5', 2), ('G3 B3 D4 G4', 2), ('A3 C4 E4 A4', 2), ('F3 A3 C4 F4', 1), ('G3 B3 D4 G4', 1), ('C4 E4 G4 C5', 2), ('G3 B3 D4 G4', 2), ('A3 C4 E4 A4', 2), ('F3 A3 C4 F4', 1), ('G3 B3 D4 G4', 1)]
@sound('ukulele_morning')
def _():
    return song_with(UKE, 120, GLOCK, chords=UKE_CH, chord_inst=UKULELE, chord_vel=90, strum=0.035, lead_vel=85,
                     drums={SHAKER: '1010 1010', SIDESTICK: '0000 1000'}, drum_vel={SHAKER: 55, SIDESTICK: 70},
                     post=lambda y: reverb(y, wet=0.2))
POP = "C5:0.5 C5:0.5 G5:0.5 G5:0.5 A5:0.5 A5:0.5 G5:1 F5:0.5 F5:0.5 E5:0.5 E5:0.5 D5:0.5 D5:0.5 C5:1"
POP_CH = [('C3', 0.5), ('r', 0.5), ('C3', 0.5), ('r', 0.5), ('F3', 0.5), ('r', 0.5), ('F3', 0.5), ('r', 0.5), ('G3', 0.5), ('r', 0.5), ('G3', 0.5), ('r', 0.5), ('C3', 0.5), ('r', 0.5), ('C3', 0.5), ('r', 0.5)]
@sound('pop_bounce')
def _():
    s = Song(); P = s.inst(0, BRIGHT); B = s.inst(1, SLAP_BASS); D = s.inst(9, (128, 0), drums=True)
    bpm = 132; end = s.seq(POP * 2, bpm, P, vel=105)
    s.chords(POP_CH * 2, bpm, B, vel=110, legato=0.8)
    s.drums(D, bpm, {KICK: '1000 1000', SNARE: '0000 1000', HAT: '0010 0010', CLAP: '0000 1000'}, bars=4, vel={HAT: 70, CLAP: 95})
    return reverb(s.render(end + 1.5), wet=0.15)
CARN = "C5:0.5 E5:0.5 G5:0.5 C6:0.5 B5:0.5 G5:0.5 E5:0.5 G5:0.5 F5:0.5 A5:0.5 C6:0.5 F6:0.5 E6:0.5 C6:0.5 A5:0.5 F5:0.5 G5:0.5 B5:0.5 D6:0.5 G6:0.5 F6:0.5 D6:0.5 B5:0.5 G5:0.5 C6:1 E6:1 C6:2"
@sound('carnival')
def _():
    s = Song(); A = s.inst(0, ACCORDION); T = s.inst(1, TUBA); G = s.inst(2, GLOCK); D = s.inst(9, (128, 0), drums=True)
    bpm = 160; end = s.seq(CARN * 2, bpm, A, vel=100); s.seq(CARN * 2, bpm, G, vel=70)
    s.seq("C3:1 G3:1 C3:1 G3:1 F3:1 C4:1 F3:1 C4:1 G3:1 D4:1 G3:1 D4:1 C3:1 G3:1 C3:2 " * 2, bpm, T, vel=105)
    s.drums(D, bpm, {KICK: '1000 1000', SNARE: '0010 0010', TAMB: '0101 0101'}, bars=8, vel={TAMB: 60, SNARE: 80})
    return reverb(s.render(end + 1.5), wet=0.25)
WHISTLE_MEL = "G5:0.5 E5:0.5 G5:0.5 A5:0.5 G5:1 E5:1 D5:0.5 E5:0.5 D5:0.5 C5:0.5 D5:2 G5:0.5 E5:0.5 G5:0.5 A5:0.5 G5:1 E5:1 D5:0.5 E5:0.5 D5:0.5 B4:0.5 C5:2"
WHISTLE_CH = [('C4 E4 G4', 2), ('C4 E4 G4', 2), ('G3 B3 D4', 2), ('G3 B3 D4', 2), ('C4 E4 G4', 2), ('C4 E4 G4', 2), ('G3 B3 D4', 2), ('C4 E4 G4', 2)]
@sound('happy_whistle')
def _():
    return song_with(WHISTLE_MEL * 2, 112, WHISTLE, chords=WHISTLE_CH * 2, chord_inst=NYLON, chord_vel=70, strum=0.04, lead_vel=90,
                     drums={SHAKER: '1010 1010', WOODBLK: '0000 1000'}, drum_vel={SHAKER: 50, WOODBLK: 60}, post=lambda y: reverb(y, wet=0.2))
XYLO_MEL = "C5:0.5 D5:0.5 E5:0.5 G5:0.5 E5:0.5 G5:0.5 C6:1 A5:0.5 G5:0.5 E5:0.5 D5:0.5 C5:1 r:0.5 E5:0.5 G5:0.5 A5:0.5 C6:0.5 A5:0.5 G5:0.5 E5:1 D5:0.5 E5:0.5 D5:0.5 B4:0.5 C5:1 r:1"
@sound('xylophone_hop')
def _():
    return song_with(XYLO_MEL * 2, 140, XYLO, harmony=XYLO_MEL * 2, harm_inst=MARIMBA, lead_vel=105,
                     drums={WOODBLK: '1010 1010', TRIANGLE: '0001 0001'}, drum_vel={WOODBLK: 55, TRIANGLE: 60}, post=lambda y: reverb(y, wet=0.2))
@sound('bubble_pop')
def _():
    s = Song(); B = s.inst(0, BUBBLES); C = s.inst(1, CELESTA)
    for t0 in (0, 3.2, 6.4, 9.6): s.fx(B, t0, key=60 + int(rng.integers(-5, 6)), dur=4, vel=100)
    s.seq("C5:1 E5:1 G5:1 C6:1 G5:1 E5:1 C5:2 r:1 E5:1 G5:1 C6:1 E6:1 C6:1 G5:1 E5:2", 90, C, vel=80)
    return reverb(s.render(12.5), wet=0.3)

# --- Calm -------------------------------------------------------------------
SOFT = "E4:2 G4:1 A4:3 G4:2 E4:1 D4:3 C4:2 E4:1 G4:2 A4:1 G4:3 E4:3"
SOFT_CH = [('C3 G3 E4', 6), ('A2 E3 C4', 6), ('F2 C3 A3', 6), ('G2 D3 B3', 6)]
@sound('soft_piano')
def _(): return song_with(SOFT, 72, PIANO, chords=SOFT_CH, chord_inst=SLOW_STRINGS, chord_vel=45, lead_vel=80,
                          extra=lambda s, e: s.chords(SOFT_CH, 72, s.inst(3, PIANO), vel=55))
@sound('singing_bowl')
def _():
    s = Song(); V = s.inst(0, VIBES); P = s.inst(1, PAD_HALO); T = s.inst(2, TUBULAR)
    for t0, n in ((0, 'G3'), (4.5, 'G3'), (9, 'C4')):
        s.note(T, n, t0, 4.5, 60); s.note(V, n, t0, 4.5, 90); s.note(V, n, t0 + 0.02, 4.5, 60)
    s.note(P, 'G2', 0, 13, 40)
    return hall(s.render(14))
@sound('harp_rise')
def _():
    s = Song(); H = s.inst(0, HARP); P = s.inst(1, PAD_WARM)
    notes = ['C4', 'E4', 'G4', 'B4', 'D5', 'F#5', 'G5', 'B5', 'D6', 'G6']
    for rep in range(3):
        for i, n in enumerate(notes): s.note(H, n, rep * 3.6 + i * 0.16, 2.5, 85 + i)
    s.chords([('C3 G3', 3.6), ('G2 D3', 3.6), ('C3 G3', 3.6)], 60, P, vel=35)
    return hall(s.render(13))
@sound('gentle_bells')
def _(): return song_with("G4:2 E4:2 C5:4 A4:2 G4:2 E4:4 D4:2 G4:2 C5:4", 60, TUBULAR, chords=[('C3 G3 E4', 8), ('A2 E3 C4', 8), ('F2 C3 A3', 8)],
                          chord_inst=SLOW_STRINGS, chord_vel=40, lead_vel=85)
@sound('ambient_glow')
def _():
    s = Song(); P = s.inst(0, PAD_HALO); C = s.inst(1, CRYSTAL)
    s.chords([('C3 G3 E4 B4', 7), ('A2 E3 C4 G4', 7)], 60, P, vel=55)
    for t0, n in ((1, 'E6'), (3.5, 'G6'), (6, 'B6'), (8.5, 'G6'), (11, 'E6')): s.note(C, n, t0, 2.5, 50)
    return lowpass(hall(s.render(14)), 5000)
MBOX = "E5:1 G5:0.5 E5:0.5 D5:1 C5:1 D5:1 E5:1 G5:2 A5:1 G5:0.5 E5:0.5 D5:1 C5:1 D5:1 E5:1 C5:2 r:1"
@sound('music_box')
def _(): return song_with(MBOX * 2, 96, MUSICBOX, lead_vel=95, extra=lambda s, e: s.seq("C4:4 G3:4 C4:4 G3:4 " * 2, 96, s.inst(3, MUSICBOX), vel=55))

# --- Motivation -------------------------------------------------------------
@sound('drumline')
def _():
    s = Song(); D = s.inst(9, (128, 16), drums=True)
    end = s.drums(D, 128, {SNARE: '1211 0101 1211 0110', KICK: '1000 0010 1000 0010', HAT: '1111 1111', LTOM: '0000 0000 0000 0001', CRASH: '1000 0000 0000 0000'},
                  bars=4, vel={HAT: 60, SNARE: 100, LTOM: 110, CRASH: 100})
    for i in range(16): s.note(D, SNARE, end + i * 0.045, 0.1, 50 + i * 4)
    s.note(D, KICK, end + 0.75, 0.3, 127); s.note(D, CRASH, end + 0.75, 1.5, 120)
    return reverb(s.render(end + 2.5), wet=0.15)
FANFARE = "C4:0.5 C4:0.5 C4:0.5 E4:1.5 G4:1.5 C5:0.5 r:0.5 G4:0.5 G4:0.5 G4:0.5 C5:3 r:0.5 E5:0.5 D5:0.5 C5:0.5 G4:1 E5:1 D5:1 C5:3 r:1"
@sound('champion_fanfare')
def _():
    def extra(s, end):
        T = s.inst(3, TIMPANI); s.note(T, 'C2', 0, 1, 110); s.note(T, 'G2', 4.0, 1, 110); s.note(T, 'C2', 7.0, 2, 120)
        s.note(T, 'C2', end - 1.5, 2, 127)
    return song_with(FANFARE, 120, TRUMPET, chords=[('C3 E3 G3 C4', 4), ('C3 E3 G3 C4', 4), ('G2 D3 G3 B3', 4), ('C3 E3 G3 C4', 4)],
                     chord_inst=BRASS, chord_vel=85, lead_vel=115, harmony=FANFARE, harm_inst=HORN,
                     drums={SNARE: '0000 1000 0000 1010', CRASH: '1000 0000'}, drum_vel={SNARE: 80, CRASH: 90}, extra=extra)
@sound('stadium_chant')
def _():
    s = Song(); A = s.inst(0, APPLAUSE); C = s.inst(1, CHOIR); D = s.inst(9, (128, 16), drums=True)
    for t0 in (0, 4, 8): s.fx(A, t0, dur=6, vel=110)
    bpm = 120
    s.seq("C4:1 C4:1 C4:0.5 C4:0.5 r:1 C4:1 C4:1 r:2 " * 2, bpm, C, vel=100)
    s.seq("G3:1 G3:1 G3:0.5 G3:0.5 r:1 G3:1 G3:1 r:2 " * 2, bpm, C, vel=85)
    s.drums(D, bpm, {KICK: '1000 1000 1000 0000', CLAP: '0000 0000 0000 1000'}, bars=4, vel={KICK: 120, CLAP: 120})
    return s.render(13)
@sound('epic_rise')
def _():
    s = Song(); S = s.inst(0, STRINGS); T = s.inst(1, TAIKO); O = s.inst(2, ORCH_HIT); L = s.inst(3, SLOW_STRINGS)
    s.note(L, 'D2', 0, 11, 70); s.note(L, 'A2', 0, 11, 60)
    for i, n in enumerate(['D3', 'F3', 'A3', 'D4', 'F4', 'A4', 'D5', 'F5']): s.note(S, n, 1 + i * 1.2, 9 - i, 60 + i * 7)
    for i in range(20): s.note(T, 'C3', i * 0.5, 0.3, 60 + i * 3)
    s.note(O, 'D4', 10.2, 2.5, 127); s.note(T, 'C2', 10.2, 2, 127)
    return hall(s.render(13.5))
BOSS = "E2:0.5 E2:0.5 G2:0.5 E2:0.5 Bb2:0.5 E2:0.5 A2:0.5 G2:0.5 E2:0.5 E2:0.5 G2:0.5 E2:0.5 D3:0.5 C3:0.5 Bb2:0.5 A2:0.5"
@sound('boss_fight')
def _():
    s = Song(); G = s.inst(0, DIST_GT); L = s.inst(1, SAW); B = s.inst(2, FINGER_BASS); D = s.inst(9, (128, 16), drums=True)
    bpm = 140; end = s.seq(BOSS * 2, bpm, G, vel=115, legato=0.85); s.seq(BOSS * 2, bpm, B, vel=100, octave=-1)
    s.seq("E5:1 G5:1 Bb5:0.5 A5:0.5 G5:1 E5:1 r:1 D5:0.5 E5:0.5 G5:2 " * 2, bpm, L, vel=75)
    s.drums(D, bpm, {KICK: '1010 0010 1010 0010', SNARE: '0000 1000', HAT: '1111 1111', CRASH: '1000 0000 0000 0000'}, bars=4, vel={HAT: 65, SNARE: 110})
    return reverb(s.render(end + 1), wet=0.15)
VICTORY = "G4:0.5 C5:0.5 E5:0.5 G5:1.5 E5:0.5 G5:2 A5:0.5 G5:0.5 E5:0.5 C5:0.5 D5:1 E5:0.5 D5:0.5 C5:2 r:1"
@sound('victory_lap')
def _():
    return song_with(VICTORY * 2, 126, TRUMPET, chords=[('C3 E3 G3', 4), ('C3 E3 G3', 2), ('F3 A3 C4', 2), ('G3 B3 D4', 2), ('C3 E3 G3', 2)] * 2,
                     chord_inst=BRASS, chord_vel=80, lead_vel=110, harmony=VICTORY * 2, harm_inst=SQUARE,
                     drums={KICK: '1000 1000', SNARE: '0000 1000', HAT: '1010 1010'}, drum_vel={HAT: 70, SNARE: 95})

# --- Memes & Fun ------------------------------------------------------------
@sound('cat_concert')
def _():
    # No sampled cat available — formant meows on a music-box melody.
    def meow(f):
        y = cat(sweep(f, f * 1.6, 0.25, 'saw'), sweep(f * 1.6, f * 0.9, 0.45, 'saw'))
        y = lowpass(y, 2600) * env(len(y), .03, .1, .8, .15); return y * (1 + 0.3 * np.sin(2 * np.pi * 25 * np.arange(len(y)) / SR))
    y = np.zeros(0)
    for i, n in enumerate(['C5', 'E5', 'G5', 'E5', 'C5', 'D5', 'G4', 'C5'] * 2): y = at(y, i * 0.75, meow(440 * 2 ** ((midi(n) - 69) / 12) * 0.8), 0.8)
    s = Song(); M = s.inst(0, MUSICBOX); s.seq("C5:1 E5:1 G5:1 E5:1 C5:1 D5:1 G4:1 C5:1 " * 2, 80, M, vel=70)
    return mix(cat(y, silence(0.4)), s.render(12.5) * 0.6)
@sound('dog_chorus')
def _():
    s = Song(); D = s.inst(0, DOG); H = s.inst(1, DOG)
    for i in range(14): s.fx(D, i * 0.55 + rng.uniform(0, 0.08), key=[60, 64, 57, 67][i % 4], dur=1.5, vel=110)
    for t0 in (2.2, 5.5): s.fx(H, t0, key=52, dur=2, vel=100)
    s.fx(D, 8.3, key=48, dur=3, vel=110)
    return s.render(11)
CHIP = "E5:0.25 E5:0.25 r:0.25 E5:0.25 r:0.25 C5:0.25 E5:0.5 G5:1 r:0.5 G4:1 r:0.5 C5:0.5 r:0.5 G4:0.5 r:0.5 E4:0.5 r:0.5 A4:0.5 B4:0.5 Bb4:0.25 A4:0.5 G4:0.33 E5:0.33 G5:0.33 A5:0.5 F5:0.25 G5:0.5 E5:0.5 C5:0.25 D5:0.25 B4:0.5 r:0.5"
@sound('8bit_boss')
def _():
    return song_with(CHIP * 2, 150, (1, 80), lead_vel=85, harmony="C3:0.5 r:0.5 G3:0.5 r:0.5 C3:0.5 r:0.5 G3:0.5 r:0.5 F3:0.5 r:0.5 C4:0.5 r:0.5 G3:0.5 r:0.5 G3:0.5 r:0.5 A3:0.5 r:0.5 E3:0.5 r:0.5 F3:0.5 r:0.5 G3:0.5 r:0.5 " * 2,
                     harm_inst=(1, 81), drums={KICK: '1000 1000', SNARE: '0000 1000', HAT: '1010 1010'}, drum_vel={HAT: 60}, post=None)
@sound('sad_trombone')
def _():
    s = Song(); T = s.inst(0, TROMBONE)
    for rep in range(2):
        t = rep * 5.5
        for i, n in enumerate(['Bb3', 'A3', 'Ab3', 'G3']):
            s.note(T, n, t, 0.7, 110); s.bend(T, t, 0, 2); s.bend(T, t + 0.45, -1, 2); t += 0.7
        s.note(T, 'F#3', t, 2.2, 105); s.bend(T, t, 0, 2); s.bend(T, t + 1.0, -2, 2); s.bend(T, t + 2.2, 0, 2)
    return hall(s.render(11.5))
@sound('airhorn_party')
def _():
    s = Song(); B = s.inst(0, BRASS); T = s.inst(1, TRUMPET); D = s.inst(9, (128, 25), drums=True)
    for rep in range(3):
        t = rep * 2.8
        for k in range(3):
            s.note(B, 'Bb3', t + k * 0.22, 0.15, 127); s.note(B, 'F4', t + k * 0.22, 0.15, 120); s.note(T, 'Bb4', t + k * 0.22, 0.15, 120)
        s.note(B, 'Bb3', t + 0.7, 1.3, 127); s.note(B, 'F4', t + 0.7, 1.3, 120); s.note(T, 'Bb4', t + 0.7, 1.3, 125)
    s.drums(D, 128, {KICK: '1000 1000', HAT: '1111 1111', CLAP: '0000 1000'}, bars=4, vel={HAT: 70, CLAP: 100})
    return reverb(s.render(9), wet=0.2)
@sound('scream_alarm')
def _():
    s = Song(); S = s.inst(0, SCREAM); L = s.inst(1, LAUGHING)
    for t0, k in ((0, 60), (2.2, 62), (4.6, 58), (7.0, 60)): s.fx(S, t0, key=k, dur=2.5, vel=120)
    s.fx(L, 9.2, dur=3, vel=100)
    return s.render(12)
@sound('wrong_answer')
def _():
    s = Song(); B = s.inst(0, (1, 81)); G = s.inst(1, TUBULAR)
    t = 0
    for rep in range(3):
        s.note(B, 'C2', t, 0.7, 120); s.note(B, 'G1', t, 0.7, 110); t += 1.1
        s.note(B, 'C2', t, 0.7, 120); s.note(B, 'G1', t, 0.7, 110); t += 1.0
        s.note(G, 'E6', t, 0.4, 100); t += 0.9
    return lowpass(s.render(t + 0.5), 2500)
@sound('dial_tone_disco')
def _():
    s = Song(); P = s.inst(0, TELEPHONE2); D = s.inst(9, (128, 26), drums=True); E = s.inst(1, EPIANO)
    for t0 in (0, 3.0, 6.0): s.fx(P, t0, dur=1.2, vel=110)
    s.seq("r:2 C5:0.25 E5:0.25 G5:0.25 C6:0.25 r:1 C5:0.25 E5:0.25 G5:0.25 C6:0.25 r:1 C5:0.25 E5:0.25 G5:0.25 C6:0.25 r:1", 124, E, vel=90)
    s.drums(D, 124, {KICK: '1000 1000', HAT: '0010 0010', SNARE: '0000 1000', CLAP: '0000 1000'}, bars=4, vel={HAT: 70, CLAP: 90})
    return s.render(9.5)

# --- Religious --------------------------------------------------------------
@sound('church_bells')
def _():
    s = Song(); B = s.inst(0, CHURCH_BELLS)
    for rep in range(3):
        for i, n in enumerate(['E4', 'D4', 'C4', 'G3']): s.note(B, n, rep * 4.2 + i * 0.95, 3.5, 110)
    return hall(s.render(14))
@sound('amazing_grace')
def _(): return song_with(AMAZING, 84, CHURCH_ORGAN, chords=AMAZING_CH, chord_inst=CHURCH_ORGAN, chord_vel=70, lead_vel=95,
                          harmony=AMAZING, harm_inst=CHOIR)
@sound('ode_to_joy')
def _():
    def extra(s, end):
        T = s.inst(3, TIMPANI); C = s.inst(4, CHOIR); s.seq(ODE, 116, C, vel=80)
        for t0 in (0, 4.14, 8.3, 12.4): s.note(T, 'C2', t0, 0.5, 100)
    return song_with(ODE, 116, STRINGS, chords=ODE_CH, chord_inst=BRASS, chord_vel=75, lead_vel=110, harmony=ODE, harm_inst=TRUMPET, extra=extra)
@sound('temple_bell')
def _():
    s = Song(); B = s.inst(0, TUBULAR); C = s.inst(1, CHURCH_BELLS)
    for t0 in (0, 4.6, 9.2): s.note(B, 'C3', t0, 4.5, 115); s.note(C, 'C3', t0, 4.5, 60)
    return hall(s.render(14))
@sound('morning_chant')
def _():
    s = Song(); C = s.inst(0, CHOIR); O = s.inst(1, OOHS); P = s.inst(2, CHURCH_ORGAN)
    mel = "D4:2 D4:1 F4:1 E4:2 D4:2 C4:1 D4:3 r:1 F4:2 G4:1 F4:1 E4:2 D4:2 C4:1 D4:3 r:2"
    s.seq(mel, 70, C, vel=90, legato=1.0); s.seq(mel, 70, O, vel=70, legato=1.0, octave=-1)
    s.note(P, 'D2', 0, 20, 45); s.note(P, 'A2', 0, 20, 35)
    return hall(s.render(21))
@sound('joy_to_the_world')
def _():
    def extra(s, end):
        C = s.inst(3, CHOIR); s.seq(JOY, 112, C, vel=70)
    return song_with(JOY, 112, CHURCH_ORGAN, chords=JOY_CH, chord_inst=CHURCH_ORGAN, chord_vel=70, lead_vel=105, harmony=JOY, harm_inst=TUBULAR, extra=extra)

# --- Christmas --------------------------------------------------------------
@sound('jingle_bells')
def _():
    def extra(s, end):
        G = s.inst(3, GLOCK); s.seq(JINGLE, 150, G, vel=80, octave=1)
    return song_with(JINGLE, 150, PIANO, chords=JINGLE_BASS, chord_inst=PIANO, chord_vel=70, lead_vel=105, harmony=JINGLE_HARM, harm_inst=PIANO,
                     drums={JINGLE_BELL: '1111 1111', KICK: '1000 1000', SIDESTICK: '0000 1000'}, drum_vel={JINGLE_BELL: 90, KICK: 80, SIDESTICK: 70}, extra=extra,
                     post=lambda y: reverb(y, wet=0.25))
@sound('we_wish_you')
def _():
    def extra(s, end):
        B = s.inst(3, TUBULAR); s.seq(WE_WISH, 150, B, vel=60)
    return song_with(WE_WISH, 150, CELESTA, chords=WE_WISH_CH, chord_inst=STRINGS, chord_vel=65, lead_vel=100, harmony=WE_WISH, harm_inst=FLUTE,
                     drums={JINGLE_BELL: '1010 1010', TRIANGLE: '0001 0001'}, drum_vel={JINGLE_BELL: 80, TRIANGLE: 60}, extra=extra)
@sound('deck_the_halls')
def _():
    return song_with(DECK, 132, TRUMPET, chords=DECK_CH, chord_inst=BRASS, chord_vel=75, lead_vel=110, harmony=DECK, harm_inst=GLOCK,
                     drums={JINGLE_BELL: '1111 1111', SNARE: '0000 1000'}, drum_vel={JINGLE_BELL: 85, SNARE: 70})
@sound('silent_night')
def _():
    def extra(s, end):
        C = s.inst(3, CHOIR); s.seq(SILENT, 100, C, vel=55)
    return song_with(SILENT, 100, MUSICBOX, chords=SILENT_CH, chord_inst=SLOW_STRINGS, chord_vel=50, lead_vel=100, extra=extra)
@sound('o_christmas_tree')
def _(): return song_with(O_TREE, 108, CHOIR, chords=O_TREE_CH, chord_inst=STRINGS, chord_vel=60, lead_vel=100, harmony=O_TREE, harm_inst=GLOCK)
@sound('sleigh_ride_bells')
def _():
    s = Song(); D = s.inst(9, (128, 0), drums=True); G = s.inst(0, GALLOP)
    s.drums(D, 132, {JINGLE_BELL: '1111 1111', TAMB: '0010 0010', SLAP: '0000 0000 0000 1000'}, bars=6, vel={JINGLE_BELL: 105, TAMB: 70, SLAP: 110})
    for t0 in (0, 4.0, 8.0): s.fx(G, t0, dur=5, vel=90)
    return reverb(s.render(11.5), wet=0.2)
SANTA = "G5:0.5 A5:0.5 G5:0.5 E5:0.5 G5:0.5 A5:0.5 G5:0.5 E5:0.5 F5:0.5 G5:0.5 F5:0.5 D5:0.5 F5:0.5 G5:0.5 F5:0.5 D5:0.5 E5:0.5 F5:0.5 G5:0.5 A5:0.5 B5:0.5 C6:0.5 D6:0.5 E6:0.5 D6:1 B5:1 G5:2"
@sound('santas_workshop')
def _():
    return song_with(SANTA * 2, 150, CELESTA, chords=[('C4 E4 G4', 2), ('C4 E4 G4', 2), ('G3 B3 D4', 2), ('G3 B3 D4', 2), ('C4 E4 G4', 2), ('G3 B3 D4', 2), ('G3 B3 D4', 2), ('G3 B3 D4', 2)] * 2,
                     chord_inst=MUSICBOX, chord_vel=60, lead_vel=100, drums={WOODBLK: '1011 1011', JINGLE_BELL: '0000 1000', TRIANGLE: '0010 0010'},
                     drum_vel={WOODBLK: 70, JINGLE_BELL: 80, TRIANGLE: 55}, post=lambda y: reverb(y, wet=0.2))
@sound('snowfall_chimes')
def _():
    s = Song(); C = s.inst(0, CRYSTAL); W = s.inst(1, WINDCHIME); P = s.inst(2, PAD_WARM)
    s.chords([('C3 G3 E4 B4', 13)], 60, P, vel=40)
    for _ in range(22): s.note(C, ['C5', 'E5', 'G5', 'B5', 'D6', 'G6'][int(rng.integers(0, 6))], rng.uniform(0, 11), 2.5, 60)
    s.fx(W, 2.0, dur=5, vel=70); s.fx(W, 8.0, dur=5, vel=70)
    return hall(s.render(14))

# --- New Year ---------------------------------------------------------------
@sound('auld_lang_syne')
def _(): return song_with(AULD, 96, ACCORDION, chords=AULD_CH, chord_inst=STRINGS, chord_vel=60, lead_vel=100, harmony=AULD, harm_inst=OOHS)
@sound('countdown_fireworks')
def _():
    s = Song(); Q = s.inst(0, (1, 80)); X = s.inst(1, EXPLOSION); A = s.inst(2, APPLAUSE); G = s.inst(3, GLOCK)
    for i in range(5): s.note(Q, 'A5', i * 0.6, 0.12, 90)
    s.note(Q, 'A6', 3.0, 0.5, 100)
    for k in range(9): s.fx(X, 3.6 + k * 0.7 + rng.uniform(0, 0.2), key=52 + int(rng.integers(0, 10)), dur=3, vel=115)
    s.fx(A, 4.0, dur=8, vel=110)
    s.seq("C5:0.5 E5:0.5 G5:0.5 C6:1 r:1 C5:0.5 E5:0.5 G5:0.5 C6:1", 120, G, vel=90, start=5.0)
    return s.render(13)
@sound('champagne_pop')
def _():
    s = Song(); D = s.inst(9, (128, 0), drums=True); B = s.inst(0, BUBBLES); G = s.inst(1, GLOCK); T = s.inst(2, TINKLE)
    for rep in range(2):
        t = rep * 5.0
        s.note(D, SLAP, t, 0.2, 127); s.note(D, KICK, t, 0.2, 90); s.fx(B, t + 0.1, dur=2.5, vel=95)
        s.note(T, 'E7', t + 1.9, 1, 100); s.seq("C5:0.5 E5:0.5 G5:0.5 C6:1 r:0.5", 120, G, vel=95, start=t + 2.4)
    return reverb(s.render(10.5), wet=0.3)

# --- Halloween --------------------------------------------------------------
@sound('mountain_king')
def _():
    s = Song(); P = s.inst(0, PIZZ); B = s.inst(1, BASSOON); S = s.inst(2, STRINGS); T = s.inst(3, TIMPANI); D = s.inst(9, (128, 48), drums=True)
    t = 0.0
    for bpm, lead, vel in ((100, B, 80), (120, P, 90), (150, S, 100), (190, S, 115)):
        end = s.seq(MTN_KING, bpm, lead, vel=vel, octave=-1 if lead is B else 0, start=t)
        if lead is S: s.seq(MTN_KING, bpm, P, vel=90, start=t)
        beat = 60 / bpm
        for i in range(16): s.note(T, 'B1', t + i * beat, 0.3, 60 + (40 if bpm > 140 else 0))
        t = end
    s.note(S, 'B2', t, 1.0, 120); s.note(S, 'B3', t, 1.0, 120); s.note(D, CHINESE_CYM, t, 2, 120); s.note(T, 'B1', t, 2, 127)
    return hall(s.render(t + 3))
@sound('funeral_march')
def _():
    def extra(s, end):
        B = s.inst(3, TUBULAR)
        for t0 in np.arange(0, end, 2.0): s.note(B, 'A2', float(t0), 1.5, 70)
    return song_with(FUNERAL, 60, CHURCH_ORGAN, chords=FUNERAL_CH, chord_inst=CHURCH_ORGAN, chord_vel=65, lead_vel=95, octave=-1, extra=extra)
@sound('spooky_organ')
def _():
    mel = "D4:1 r:0.25 D4:0.5 r:0.25 C4:0.5 Bb3:0.5 A3:0.5 G3:0.5 F#3:1 r:1 D5:1 r:0.25 D5:0.5 r:0.25 C5:0.5 Bb4:0.5 A4:0.5 G4:0.5 F#4:1 r:1 D3:0.5 F3:0.5 A3:0.5 D4:0.5 F4:0.5 A4:0.5 D5:0.5 F5:0.5 A5:2 G#5:2 r:1"
    def extra(s, end):
        W = s.inst(3, WIND); s.fx(W, 0, dur=end + 2, vel=70)
    return song_with(mel, 90, CHURCH_ORGAN, chords=[('D2 A2 D3', 6), ('D2 A2 D3', 6), ('D2 F2 A2', 6), ('C#2 G2 Bb2', 4)], chord_inst=CHURCH_ORGAN, chord_vel=70, lead_vel=100, extra=extra)
@sound('witch_cackle')
def _():
    s = Song(); L = s.inst(0, LAUGHING); B = s.inst(1, BUBBLES); O = s.inst(2, CHURCH_ORGAN)
    for t0, k in ((0, 60), (3.4, 63), (6.8, 58), (10.0, 60)): s.fx(L, t0, key=k, dur=3, vel=115)
    for t0 in (1.5, 5.0, 8.5): s.fx(B, t0, key=55, dur=3, vel=80)
    s.note(O, 'D2', 0, 13, 40); s.note(O, 'G#2', 0, 13, 35)
    return hall(s.render(13.5))
HAUNTED = "E5:1 G5:0.5 E5:0.5 D#5:1 C5:1 D5:1 E5:1 G5:2 A5:1 G#5:0.5 E5:0.5 D5:1 C5:1 B4:1 Bb4:1 A4:2 r:1"
@sound('haunted_music_box')
def _():
    s = Song(); M = s.inst(0, MUSICBOX); C = s.inst(1, DOOR_CREAK); W = s.inst(2, WIND)
    end = s.seq(HAUNTED, 84, M, vel=95); s.seq(HAUNTED, 76, M, vel=70, start=end + 0.5)
    s.bend(M, end + 2, -0.7, 2)
    s.fx(C, end - 0.5, dur=3, vel=100); s.fx(C, 1.0, dur=3, vel=80); s.fx(W, 0, dur=20, vel=55)
    return hall(s.render(end * 2 + 2))
@sound('werewolf_howl')
def _():
    def howl(f):
        y = cat(sweep(f * 0.7, f, 0.5, 'saw'), osc(f, 1.4, 'saw', vib=0.12, vib_rate=5.5), sweep(f, f * 0.75, 0.9, 'saw'))
        return lowpass(y, 1600) * env(len(y), .2, .2, .9, .4)
    s = Song(); W = s.inst(0, WIND); D = s.inst(1, DOG)
    s.fx(W, 0, dur=12, vel=85); s.fx(D, 3.5, key=50, dur=3, vel=90); s.fx(D, 9.0, key=48, dur=3, vel=90)
    y = s.render(12)
    for t0, f in ((0.5, 330), (4.2, 370), (7.6, 300)): y = at(y, t0, howl(f), 0.8)
    return y
@sound('zombie_groans')
def _():
    def groan(f):
        t = t_axis(1.4); y = np.sign(np.sin(2 * np.pi * f * t + 3 * np.sin(2 * np.pi * 7 * t))) * 0.4 + np.sin(2 * np.pi * f * 0.5 * t) * 0.5
        return lowpass(y, 700) * env(len(y), .3, .2, .8, .5)
    s = Song(); F = s.inst(0, FOOTSTEPS); C = s.inst(1, DOOR_CREAK); O = s.inst(2, OOHS)
    for t0 in (0, 2.5, 5.0, 7.5): s.fx(F, t0, key=55, dur=2.5, vel=90)
    s.fx(C, 4.0, dur=3, vel=90); s.note(O, 'D2', 0, 11, 50)
    y = s.render(11)
    for i, f in enumerate((95, 110, 85, 120, 100, 90)): y = at(y, i * 1.6 + rng.uniform(0, 0.2), groan(f), 0.7)
    return y

# --- Lunar New Year ---------------------------------------------------------
@sound('gong_firecrackers')
def _():
    s = Song(); D = s.inst(9, (128, 48), drums=True); X = s.inst(0, GUNSHOT); T = s.inst(1, TAIKO)
    s.note(D, CHINESE_CYM, 0, 4, 127); s.note(T, 'C2', 0, 2, 120)
    for _ in range(60): s.fx(X, 4.0 + rng.uniform(0, 4.5), key=70 + int(rng.integers(0, 10)), dur=0.5, vel=90 + int(rng.integers(0, 30)))
    s.note(D, CHINESE_CYM, 9.0, 4, 127); s.note(T, 'C2', 9.0, 2, 120)
    return reverb(s.render(13), wet=0.2)
@sound('jasmine_flower')
def _(): return song_with(JASMINE, 96, KOTO, chords=[('C3 G3', 8), ('A2 E3', 8), ('C3 G3', 8), ('A2 E3', 10)], chord_inst=STRINGS, chord_vel=45, lead_vel=100,
                          harmony=JASMINE, harm_inst=FLUTE)
@sound('lion_dance')
def _():
    s = Song(); T = s.inst(0, TAIKO); D = s.inst(9, (128, 48), drums=True)
    bpm = 140; beat = 60 / bpm
    pat = '1011 0100 1011 0110'.replace(' ', '')
    for bar in range(8):
        for i, c in enumerate(pat):
            if c == '1': s.note(T, 'C2' if i % 4 == 0 else 'E2', (bar * 16 + i) * beat / 2, 0.3, 115 if i % 4 == 0 else 95)
    s.drums(D, bpm, {CHINESE_CYM: '1000 0000 1000 0000', WOODBLK: '1111 1111', CLAP: '0000 1000 0000 1010'}, bars=8, vel={CHINESE_CYM: 110, WOODBLK: 75, CLAP: 90})
    s.note(D, CHINESE_CYM, 8 * 4 * beat, 3, 127)
    return reverb(s.render(8 * 4 * beat + 3), wet=0.2)
LUCKY = "C5:0.5 D5:0.5 E5:0.5 G5:0.5 A5:1 G5:0.5 E5:0.5 D5:1 C5:1 r:0.5 A5:0.5 G5:0.5 E5:0.5 D5:0.5 C5:1 D5:0.5 E5:0.5 G5:2 r:1"
@sound('lucky_chimes')
def _(): return song_with(LUCKY * 2, 120, GLOCK, chords=[('C3 G3 E4', 4), ('A2 E3 C4', 4), ('C3 G3 E4', 4), ('G2 D3 B3', 4)] * 2, chord_inst=KOTO, chord_vel=70, strum=0.04,
                          lead_vel=95, harmony=LUCKY * 2, harm_inst=KOTO, drums={WOODBLK: '1010 1010', CHINESE_CYM: '0000 0000 0000 1000'}, drum_vel={WOODBLK: 55, CHINESE_CYM: 80})

# --- Valentine's ------------------------------------------------------------
@sound('greensleeves')
def _():
    # Harp carries the tune, slow strings underneath, a soft flute an
    # octave up; the chords are rolled like a harpist would.
    def extra(s, end):
        F = s.inst(3, FLUTE); s.seq(GREEN, 112, F, vel=48, octave=1, legato=0.95)
        B = s.inst(4, ACOUSTIC_BASS)
        s.chords([(c.split()[0] + ' ' + c.split()[0], b) for c, b in GREEN_CH], 112, B, vel=55, legato=0.9)
    return song_with(GREEN, 112, HARP, chords=GREEN_CH, chord_inst=SLOW_STRINGS, chord_vel=42, lead_vel=100,
                     extra=lambda s, e: (extra(s, e), s.chords(GREEN_CH, 112, s.inst(5, HARP), vel=62, strum=0.06)))
LOVE = "E5:1 G5:1 C6:2 B5:1 G5:1 A5:2 G5:1 E5:1 D5:1 E5:1 C5:3 r:1"
@sound('love_bells')
def _(): return song_with(LOVE * 2, 100, TUBULAR, chords=[('C3 G3 E4', 4), ('G2 D3 B3', 4), ('A2 E3 C4', 4), ('F2 C3 A3', 4)] * 2, chord_inst=SLOW_STRINGS, chord_vel=50,
                          lead_vel=90, harmony=LOVE * 2, harm_inst=CELESTA)
@sound('heartbeat')
def _():
    s = Song(); H = s.inst(0, HEARTBEAT); P = s.inst(1, PAD_WARM); E = s.inst(2, EPIANO)
    for k in range(10): s.fx(H, k * 1.2, dur=1.2, vel=115)
    s.chords([('C3 E3 G3 B3', 12)], 60, P, vel=40)
    s.seq("E5:2 G5:2 D5:4 C5:2", 60, E, vel=60)
    return s.render(12.5)

# --- Easter / Spring --------------------------------------------------------
@sound('easter_bells')
def _():
    s = Song(); B = s.inst(0, TUBULAR); C = s.inst(1, CHURCH_BELLS)
    peal = "C5:0.5 B4:0.5 A4:0.5 G4:0.5 C5:0.5 B4:0.5 A4:0.5 G4:0.5 B4:0.5 A4:0.5 G4:0.5 C5:0.5 A4:0.5 G4:0.5 C5:0.5 B4:0.5 G4:0.5 C5:0.5 B4:0.5 A4:0.5 C5:0.5 B4:0.5 A4:0.5 G4:0.5"
    end = s.seq(peal * 2, 132, B, vel=100)
    for t0 in np.arange(0, end, 2.0): s.note(C, 'C4', float(t0), 2.5, 90)
    return hall(s.render(end + 2))
BUNNY = "C5:0.25 r:0.25 C5:0.25 r:0.25 E5:0.5 G5:0.5 E5:0.25 r:0.25 E5:0.25 r:0.25 G5:0.5 C6:0.5 A5:0.25 r:0.25 A5:0.25 r:0.25 G5:0.5 E5:0.5 D5:0.5 D5:0.5 C5:1"
@sound('bunny_hop')
def _(): return song_with(BUNNY * 2, 140, XYLO, chords=[('C3 G3', 1), ('C3 G3', 1), ('G2 D3', 1), ('C3 G3', 1)] * 4, chord_inst=PIZZ, chord_vel=85, lead_vel=100,
                          drums={WOODBLK: '1010 1010', TAMB: '0100 0100'}, drum_vel={WOODBLK: 60, TAMB: 55}, post=lambda y: reverb(y, wet=0.2))
@sound('spring_birds')
def _():
    s = Song(); B = s.inst(0, BIRDS); B2 = s.inst(1, BIRD2); F = s.inst(2, FLUTE)
    for t0 in (0.2, 2.4, 5.0, 7.5, 10.2): s.fx(B, t0, key=60 + int(rng.integers(-2, 5)), dur=3, vel=100)
    for t0 in (1.0, 3.5, 6.1, 8.8, 11.4): s.fx(B2, t0, key=62 + int(rng.integers(-3, 4)), dur=3, vel=90)
    s.seq("E5:1 G5:1 A5:2 G5:1 E5:1 D5:2 r:4 " * 2, 80, F, vel=55)
    return reverb(s.render(13), wet=0.25)
GARDEN = "C5:1 E5:1 G5:1 E5:1 A5:1 G5:1 E5:2 D5:1 F5:1 A5:1 F5:1 G5:1 E5:1 C5:2"
@sound('garden_morning')
def _():
    def extra(s, end):
        B = s.inst(3, BIRD2); s.fx(B, 2.0, dur=3, vel=60); s.fx(B, 8.0, dur=3, vel=60)
    return song_with(GARDEN * 2, 100, FLUTE, chords=[('C3 G3 E4', 4), ('A2 E3 C4', 4), ('F2 C3 A3', 4), ('G2 D3 B3', 2), ('C3 G3 E4', 2)] * 2, chord_inst=NYLON, chord_vel=75, strum=0.05,
                     lead_vel=85, extra=extra)

# --- Summer -----------------------------------------------------------------
@sound('beach_waves')
def _():
    s = Song(); W = s.inst(0, SEASHORE); B = s.inst(1, BIRD2)
    for k in range(3): s.fx(W, k * 4.5, dur=6, vel=110)
    for t0 in (2.0, 7.5, 11.0): s.fx(B, t0, key=55, dur=3, vel=70)
    return s.render(14)
ICECREAM = "G5:0.5 E5:0.5 E5:1 F5:0.5 D5:0.5 D5:1 C5:0.5 D5:0.5 E5:0.5 F5:0.5 G5:0.5 G5:0.5 G5:1 G5:0.5 E5:0.5 E5:1 F5:0.5 D5:0.5 D5:1 C5:0.5 E5:0.5 G5:0.5 G5:0.5 C5:2"
@sound('ice_cream_truck')
def _(): return song_with(ICECREAM * 2, 120, MUSICBOX, harmony=ICECREAM * 2, harm_inst=CELESTA, lead_vel=100,
                          extra=lambda s, e: s.chords([('C4 E4 G4', 2), ('G3 B3 D4', 2), ('C4 E4 G4', 2), ('G3 B3 D4', 2), ('C4 E4 G4', 2), ('G3 B3 D4', 2), ('C4 E4 G4', 4)] * 2, 120, s.inst(3, MUSICBOX), vel=55))
SURF_LEAD = "E5:0.5 G5:0.5 A5:0.5 B5:1 A5:0.5 G5:0.5 E5:1 r:0.5 D5:0.5 E5:0.5 G5:1.5 E5:0.5 D5:1 B4:1 r:1"
@sound('surf_guitar')
def _():
    s = Song(); G = s.inst(0, CLEAN_GT); L = s.inst(1, OVERDRIVE); B = s.inst(2, FINGER_BASS); D = s.inst(9, (128, 0), drums=True)
    bpm = 160; riff = " ".join(["E3:0.25"] * 8 + ["A3:0.25"] * 8 + ["B3:0.25"] * 4 + ["A3:0.25"] * 4 + ["E3:0.25"] * 8)
    end = s.seq(riff * 2, bpm, G, vel=95, legato=0.6); s.seq(riff * 2, bpm, B, vel=100, octave=-1, legato=0.6)
    s.seq(SURF_LEAD * 2, bpm, L, vel=100)
    s.drums(D, bpm, {KICK: '1000 1000', SNARE: '0000 1000', HAT: '1111 1111', CRASH: '1000 0000 0000 0000'}, bars=4, vel={HAT: 65, SNARE: 100})
    return reverb(s.render(end + 1.5), wet=0.45, delays=(0.011, 0.017, 0.023, 0.031))

# --- Autumn -----------------------------------------------------------------
LEAVES = "A4:1 C5:1 E5:2 D5:1 C5:1 B4:2 G4:1 B4:1 D5:2 C5:1 B4:1 A4:2 r:1"
@sound('falling_leaves')
def _():
    def extra(s, end):
        W = s.inst(3, WIND); s.fx(W, 0, dur=end + 2, vel=50)
    return song_with(LEAVES * 2, 84, PIANO, chords=[('A2 E3 C4', 4), ('G2 D3 B3', 4), ('G2 D3 B3', 4), ('A2 E3 C4', 5)] * 2, chord_inst=PIANO, chord_vel=55,
                     lead_vel=85, harmony=LEAVES * 2, harm_inst=OBOE, extra=extra)
@sound('school_bell')
def _():
    s = Song(); D = s.inst(9, (128, 0), drums=True); t = 0
    for burst in range(3):
        for i in range(60): s.note(D, AGOGO, t, 0.04, 112); t += 0.05
        t += 0.7
    return s.render(t + 0.5)
@sound('harvest_drums')
def _():
    s = Song(); T = s.inst(0, TAIKO); F = s.inst(1, PAN_FLUTE); D = s.inst(9, (128, 0), drums=True)
    bpm = 110; beat = 60 / bpm
    for bar in range(8):
        for i, c in enumerate('1000 0010 1000 0000'.replace(' ', '')):
            if c == '1': s.note(T, 'C2', (bar * 16 + i) * beat / 2, 0.3, 115)
    s.drums(D, bpm, {LTOM: '0010 0000 0010 1010', SHAKER: '1010 1010', CLAP: '0000 1000'}, bars=8, vel={LTOM: 90, SHAKER: 55, CLAP: 85})
    s.seq("D5:1 F5:1 G5:2 A5:1 G5:1 F5:2 D5:1 F5:1 D5:2 C5:1 D5:3 r:4 " * 2, bpm, F, vel=85)
    return reverb(s.render(8 * 4 * beat + 1), wet=0.3)

# --- Winter -----------------------------------------------------------------
@sound('cozy_fireplace')
def _():
    fire = lowpass(noise(12), 2500) * 0.25; crack = np.zeros(len(fire))
    for _ in range(90): crack = at(crack, rng.uniform(0, 11.9), highpass(noise(0.03), 1500) * env(int(0.03*SR), .001, .005, .4, .02), rng.uniform(0.3, 1.0))
    s = Song(); M = s.inst(0, MUSICBOX); s.seq("C5:2 E5:2 G5:2 E5:2 D5:2 F5:2 E5:2 C5:2", 60, M, vel=55)
    return mix(fire, crack[:len(fire)], s.render(12) * 0.8)
@sound('ice_crystals')
def _():
    s = Song(); C = s.inst(0, CRYSTAL); G = s.inst(1, GLOCK); P = s.inst(2, PAD_HALO); W = s.inst(3, WINDCHIME)
    s.chords([('E3 B3 G4', 13)], 60, P, vel=35)
    for _ in range(40): s.note(G, ['E6', 'G6', 'B6', 'D7', 'F#6', 'A6'][int(rng.integers(0, 6))], rng.uniform(0, 11.5), 0.8, 45 + int(rng.integers(0, 30)))
    for _ in range(12): s.note(C, ['E5', 'G5', 'B5'][int(rng.integers(0, 3))], rng.uniform(0, 11.5), 2.0, 45)
    s.fx(W, 5.0, dur=5, vel=50)
    return hall(s.render(14))

# ───────────────────────── render ─────────────────────────
def write(name, y):
    if isinstance(y, Loop): y = seamless(y.y, y.length)
    y = loopify(normalize(compress(np.nan_to_num(y))), fade=0.003)   # 3 ms click guard only
    pcm = (np.clip(y, -1, 1) * 32767).astype('<i2')
    tmp = tempfile.NamedTemporaryFile(suffix='.wav', delete=False); tmp.close()
    with wave.open(tmp.name, 'wb') as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(SR); w.writeframes(pcm.tobytes())
    # IMA4 CAF: gapless in CoreAudio (no encoder padding like MP3), accepted
    # by AVAudioPlayer, AlarmKit's lock-screen alert and local notifications.
    out = os.path.join(OUT, name + '.caf')
    subprocess.run(['ffmpeg', '-y', '-loglevel', 'error', '-i', tmp.name, '-ar', '32000', '-ac', '1', '-c:a', 'adpcm_ima_qt', out], check=True)
    os.unlink(tmp.name)
    return len(y) / SR, os.path.getsize(out)

if __name__ == '__main__':
    only = sys.argv[3:] if len(sys.argv) > 3 else None
    total = 0; count = 0
    REAL_RECORDINGS = {'rooster_riot', 'cat_concert', 'dog_chorus', 'crickets'}
    for name, fn in SOUNDS.items():
        if only and name not in only: continue
        if name in REAL_RECORDINGS:
            print(f'{name:22s} skipped (real recording: Scripts/make_animal_sounds.py)', flush=True)
            continue
        if os.environ.get('SKIP_EXISTING') and os.path.exists(os.path.join(OUT, name + '.caf')): continue
        try:
            dur, size = write(name, fn()); total += size; count += 1
            print(f'{name:22s} {dur:5.1f}s {size/1024:6.0f} KB', flush=True)
        except Exception as e:
            print(f'{name:22s} FAILED: {e}', flush=True)
    print(f'{count} sounds, {total/1024/1024:.1f} MB')
