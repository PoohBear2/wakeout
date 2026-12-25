"""Silent audit of every sound that ships in the app. Nothing is played: each
file is decoded to samples and measured.

    python3 Tests/SoundTests/library.py [all]     # needs numpy + scipy; `all` prints every file

For each file: it decodes, is loud enough THROUGH A PHONE SPEAKER (which gives
almost nothing below ~400 Hz), starts promptly, has no long hole, no audible
clipping and no click where the loop restarts. For the catalogue: every sound
on offer has a file and every file is used. (Sounds over the 30 s that iOS
allows on the lock screen get a short copy: Tests/SoundTests/run.sh.)
"""
import os, re, subprocess, sys, tempfile, warnings
from concurrent.futures import ThreadPoolExecutor
import numpy as np
from scipy.io import wavfile
from scipy.signal import butter, sosfilt

warnings.filterwarnings("ignore")
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
AUDIO = os.path.join(ROOT, "PushupAlarm", "Audio")
db = lambda v: 20 * np.log10(max(float(v), 1e-9))

def measure(name):
    fd, wav = tempfile.mkstemp(suffix=".wav"); os.close(fd)
    try:
        subprocess.run(["afconvert", "-f", "WAVE", "-d", "LEF32", os.path.join(AUDIO, name), wav], check=True, capture_output=True)
        rate, x = wavfile.read(wav)
    except Exception as e:
        return dict(name=name, error=str(e))
    finally:
        os.remove(wav)
    x = np.asarray(x, float); m = x if x.ndim == 1 else x.mean(1)
    heard = sosfilt(butter(2, 400, "high", fs=rate, output="sos"), m)
    n = int(rate * .05)
    level = lambda s: np.sqrt((s[:len(s) // n * n].reshape(-1, n) ** 2).mean(1))
    speaker = level(heard)
    sounding = np.flatnonzero(speaker > 10 ** (-45 / 20))
    hole = run = 0
    for v in level(m):
        run = run + 1 if v < 1e-3 else 0; hole = max(hole, run)
    # Clipping is heard when the wave is cut flat, not when one sample touches the top.
    flat = longest = 0
    for v in (np.abs(x if x.ndim == 1 else x.max(1)) >= .9999):
        flat = flat + 1 if v else 0; longest = max(longest, flat)
    step = np.percentile(np.abs(np.diff(m)), 99.9) + 1e-9
    return dict(name=name, seconds=len(m) / rate, peak=db(np.abs(x).max()), level=db(np.sqrt((m ** 2).mean())),
                speaker=db(np.percentile(speaker, 90)), start=sounding[0] * .05 if len(sounding) else 99,
                hole=hole * .05, flat=longest, seam=abs(m[0] - m[-1]) / step, finite=bool(np.isfinite(x).all()))

swift = open(os.path.join(ROOT, "PushupAlarm", "Models", "AlarmSound.swift")).read()
offered = set(re.findall(r'fileName: "([\w]+\.\w+)"', swift)) | {f"{i}.caf" for i in re.findall(r'^\s*s\("(\w+)"', swift, re.M)}
trending = set(re.findall(r'"(\w+)"', swift[swift.index("static func trendingIDs"):swift.index("// MARK: - Resolution")]))
code = "\n".join(open(os.path.join(d, f)).read() for d, _, fs in os.walk(os.path.join(ROOT, "PushupAlarm")) for f in fs if f.endswith(".swift"))
files = sorted(f for f in os.listdir(AUDIO) if f.endswith((".caf", ".wav", ".mp3", ".m4a")))

bad = []
fail = lambda what: bad.append(what)
for f in sorted(offered - set(files)): fail(f"{f}: on offer, but there is no such file")
for i in sorted(trending): i + ".caf" in offered or i == "default" or fail(f"{i}: on the Trending shelf, not in the library")
for f in files: f in offered or f[:-4] in code or fail(f"{f}: shipped, never used")

with ThreadPoolExecutor(4) as pool: rows = list(pool.map(measure, files))
for r in rows:
    if "error" in r: fail(f"{r['name']}: does not decode ({r['error']})"); continue
    n = r["name"]
    r["finite"] or fail(f"{n}: broken samples")
    r["speaker"] > -30 or fail(f"{n}: too quiet on a phone speaker ({r['speaker']:.1f} dB)")
    r["start"] <= 1.0 or fail(f"{n}: silent for its first {r['start']:.1f} s")
    r["hole"] <= 2.5 or fail(f"{n}: {r['hole']:.1f} s of silence in it")
    r["flat"] <= 8 or fail(f"{n}: clipped, {r['flat']} samples cut flat in a row")
    r["seam"] <= 4 or fail(f"{n}: clicks where the loop restarts")

good = sorted((r for r in rows if "error" not in r), key=lambda r: r["speaker"])
for r in good if "all" in sys.argv else good[:6] + good[-3:]:
    print(f"{r['name']:26s} {r['seconds']:5.1f} s  peak {r['peak']:5.1f}  level {r['level']:6.1f}  on a phone {r['speaker']:6.1f} dB  starts {r['start']:.2f} s  pause {r['hole']:.1f} s  flat {r['flat']}")
print(f"\n{len(files)} files, {len(offered)} sounds on offer, {len(trending)} trending")
print("\n".join("FAILED  " + b for b in bad) if bad else "ALL PASSED")
sys.exit(bool(bad))
