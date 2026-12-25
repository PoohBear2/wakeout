#!/usr/bin/env python3
"""Make the flying game's music and the success screen's victory tune.

Usage: python3 Scripts/make_game_music.py [outdir] [name ...]

Original like the dance loops, and made with the same instruments
(`make_dance_tracks.py`): nothing here is sampled or licensed.
"""
import sys
import numpy as np
import make_dance_tracks as kit
from make_dance_tracks import (HAT, Loop, SR, bass_note, bell, chord, clap, decay, hz, kick, lead,
                               marimba, melody, noise_hit, pluck, shaker, snare, stab, strings, tom)


def sky_hop():
    """The flying game, 132 BPM: light on its feet, a tune that hops.
    Quieter and thinner than the dance tracks, so the "bling" of a pipe
    and the "boing" of a crash sit on top of it."""
    L = Loop(132, 16)
    prog = [('G2', 'G4 B4 D5'), ('E2', 'G4 B4 E5'), ('C2', 'G4 C5 E5'), ('D2', 'F#4 A4 D5'),
            ('G2', 'G4 B4 D5'), ('B2', 'F#4 B4 D5'), ('C2', 'E4 A4 C5'), ('D2', 'F#4 A4 C5')]
    kicks = []
    for b in range(64):
        if b % 2 == 0:
            kicks.append(b)
            L.add('kick', b, kick(0.7, 0.12))
        else:
            L.add('snap', b, clap(), 0.8)
        for q in range(4):
            L.add('shake', b + q * 0.25, shaker((0.5, 0.35, 1.0, 0.35)[q]))
    for bar in range(16):
        root, names = prog[bar % 8]
        f = hz(root)
        # Root on the beat, octave off it: the hop.
        for e in range(4):
            L.add('bass', bar * 4 + e, bass_note(f, L.samples(0.34), 0.35))
            L.add('bass', bar * 4 + e + 0.5, bass_note(f * 2, L.samples(0.22), 0.35), 0.7)
        for e in (0.5, 1.5, 2.5, 3.5):
            for k, x in enumerate(chord(names)):
                L.add('uke', bar * 4 + e + 0.02 * k, pluck(x, 1, 0.06))
        L.add('pad', bar * 4, strings(chord(names), L.samples(3.8), 0.2))
        if bar % 8 == 7:
            for k, tf in enumerate((300, 260, 220, 180)):
                L.add('tom', bar * 4 + 3 + k * 0.25, tom(tf))
    a = ('D5:.5 G5:.5 B5:.75 A5:.25 G5:.5 D5:.5 r:1  E5:.5 G5:.5 B5:.75 A5:.25 G5:1 r:1 '
         'C6:.5 B5:.5 A5:.5 G5:.5 E5:.5 G5:1 r:.5  A5:.5 F#5:.5 D5:.5 F#5:.5 A5:1.5 r:.5 ')
    b2 = ('D5:.5 G5:.5 B5:.75 A5:.25 G5:.5 B5:.5 r:1  D6:.75 C#6:.25 B5:.5 A5:.5 F#5:1 r:1 '
          'E5:.5 A5:.5 C6:.5 B5:.5 A5:.5 E5:1 r:.5  F#5:.5 A5:.5 C6:.5 A5:.5 F#5:1.5 r:.5 ')
    melody(L, 'tune', marimba, a + b2)
    melody(L, 'tune', marimba, a + b2, start=32)
    melody(L, 'whistle', lambda f, n: lead(f, n, 0.5), a + b2, start=32, gate=0.7)
    answer = 'r:3 D6:.25 G6:.75  r:3 E6:.25 G6:.75  r:3.5 E6:.5  r:3 A6:.25 F#6:.75 '
    answer2 = 'r:3 D6:.25 G6:.75  r:3 D6:.25 F#6:.75  r:3.5 E6:.5  r:3 A6:.25 F#6:.75 '
    melody(L, 'bell', bell, (answer + answer2) * 2)
    L.eq('pad', low=350, high=3200); L.eq('uke', low=350); L.eq('whistle', low=400, high=4200)
    for b in ('pad', 'bass'):
        L.duck(b, kicks, 0.3)
    L.echo('tune', 0.75, 0.22, 2)
    L.reverb('tune', 0.2, 1.0); L.reverb('snap', 0.3, 0.7); L.reverb('pad', 0.3); L.reverb('bell', 0.4, 1.6)
    L.reverb('whistle', 0.2, 0.9)
    mix = L.mix(dict(kick=.24, bass=.26, tune=.26, whistle=.07, bell=.06, uke=.16, pad=.08, snap=.09, shake=.05, tom=.05))
    return mix * 0.72


def you_did_it():
    """The victory tune, 144 BPM: a run up, four bars of cheering, one big
    final chord. Plays once, so it ends in silence rather than looping."""
    L = Loop(144, 6)
    # (first beat, beats, bass, chord)
    prog = [(0, 4, 'C3', 'G4 C5 E5'), (4, 2, 'F2', 'A4 C5 F5'), (6, 2, 'G2', 'B4 D5 G5'), (8, 2, 'E2', 'G4 B4 E5'),
            (10, 2, 'A2', 'A4 C5 E5'), (12, 2, 'F2', 'A4 C5 F5'), (14, 2, 'G2', 'B4 D5 F5'), (16, 6, 'C2', 'G4 C5 E5 C6')]
    for at, beats, root, names in prog:
        f = hz(root)
        if at < 16:
            for e in np.arange(0, beats, 0.5):
                L.add('bass', at + e, bass_note(f * (2 if e % 1 else 1), L.samples(0.36), 0.6))
            for e in ((0, 0.5, 1.0, 1.5) if beats == 2 else (0, 1, 2, 2.5, 3, 3.5)):
                L.add('stab', at + e, stab(chord(names), L.samples(0.3)), 1 if e % 1 == 0 else 0.7)
        else:
            L.add('bass', at, bass_note(f * 2, L.samples(4), 0.5))
            L.add('stab', at, stab(chord(names), L.samples(2.5)), 1.2)
        L.add('brass', at, strings(chord(names), L.samples(beats * 0.92), 0.012))
    for b in range(4, 16):
        L.add('kick', b, kick(1.1, 0.15))
        if b % 2:
            L.add('clap', b, clap())
        L.add('hat', b, HAT(), 0.5); L.add('hat', b + 0.5, HAT())
    for k in range(4):                          # the run up
        L.add('tom', k, tom(160 + 50 * k)); L.add('kick', k, kick(0.8, 0.12), 0.7)
    for k in range(8):                          # …and the roll into the last chord
        L.add('snare', 14 + k * 0.25, snare(), 0.35 + 0.09 * k)
    L.add('kick', 16, kick(1.4, 0.22), 1.2); L.add('clap', 16, clap(), 1.2)
    L.add('crash', 4, noise_hit(0.45, 3500, 13000), 0.7)
    L.add('crash', 16, noise_hit(0.75, 3000, 13000))
    tune = ('C5:.5 E5:.5 G5:.5 C6:.5 E5:.5 G5:.5 C6:.5 E6:.5  '
            'F6:.75 E6:.25 C6:.5 A5:.5 D6:.75 C6:.25 B5:.5 G5:.5  '
            'E6:.75 D6:.25 B5:.5 G5:.5 C6:.5 E6:1 C6:.5  '
            'A5:.5 C6:.5 F6:.5 E6:.5 D6:.5 E6:.5 F6:.5 G6:.5  ')
    melody(L, 'lead', lead, tune + 'C7:.25 G6:.25 C7:3 ', gate=0.8)
    melody(L, 'bell', bell, tune + 'C6:.25 E6:.25 G6:.25 C7:.25 E6:.25 G6:.25 C7:.25 E7:1.5 ')
    low = tune.replace('5:', '4:').replace('6:', '5:').replace('7:', '6:')
    melody(L, 'horn', lambda f, n: strings([f, f * 1.003], n, 0.01), low + 'G5:.25 E5:.25 G5:3 ')
    L.eq('brass', low=280, high=5200); L.eq('horn', low=250, high=4500); L.eq('lead', low=350)
    for b in ('brass', 'bell', 'lead', 'clap', 'horn', 'crash', 'stab'):
        L.reverb(b, 0.28, 1.5)
    out = L.mix(dict(kick=.28, bass=.24, stab=.16, brass=.14, lead=.15, bell=.13, horn=.12, clap=.11, hat=.05,
                     tom=.07, snare=.08, crash=.09))
    # The end rings away; nothing of it may wrap round to the start.
    fade = int(1.6 * SR)
    out[-fade:] *= np.linspace(1, 0, fade) ** 1.5
    out[:64] *= np.linspace(0, 1, 64)
    return out * 0.88


if __name__ == '__main__':
    kit.OUT = sys.argv[1] if len(sys.argv) > 1 else kit.OUT
    for make in (sky_hop, you_did_it):
        if not sys.argv[2:] or make.__name__ in sys.argv[2:]:
            kit.save(make.__name__, make())
