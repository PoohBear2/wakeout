#   level_rain.py <rainfall.caf from make_sounds.py> <out.caf>      (needs numpy + scipy)
# Rain you can hear on a phone: level the rain and the thunder, start on the rain, close the loop with a cross-fade. Nothing is played.
import subprocess, os, sys, numpy as np
from scipy.io import wavfile
from scipy.ndimage import maximum_filter1d, uniform_filter1d
src, out = sys.argv[1:3]; t = out + ".wav"
subprocess.run(["afconvert","-f","WAVE","-d","LEF32",src,t],check=True)
r, x = wavfile.read(t); x = np.asarray(x, float)
x = x[int(1.3*r):]                                   # past the slow fade-in
win = int(.25*r)
env = np.sqrt(uniform_filter1d(x**2, win) + 1e-9)
target = 10**(-15/20)
gain = np.minimum((target/env)**.8, 10**(22/20)); gain = uniform_filter1d(gain, win)
y = x*gain
f = int(1.0*r); w = np.sqrt(np.linspace(0,1,f))      # equal power: rain is noise
y = np.concatenate([y[-f:]*w[::-1] + y[:f]*w, y[f:-f]])
pk = maximum_filter1d(np.abs(y), int(.004*r)); lim = uniform_filter1d(np.minimum(1, .9/np.maximum(pk,1e-9)), int(.002*r))
y = np.clip(y*lim, -.95, .95)
wavfile.write(t, r, (y*32767).astype("<i2"))
subprocess.run(["afconvert","-f","caff","-d","ima4",t,out],check=True); os.remove(t); print(len(y)/r, "s")
