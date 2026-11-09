#!/usr/bin/env python3
# Usage: python3 Scripts/check_localization.py .
# Fails (exit 1) if any L("...") key used in code is missing from a translation
# table, if a table has orphan or DUPLICATE keys (duplicate keys crash at
# launch), or if a translation's %-format specifiers don't match its key's
# (a mismatch garbles or crashes `String(format:)` at runtime).
import re, glob, sys, json

root = sys.argv[1]
src = open(f'{root}/PushupAlarm/Localization.swift', encoding='utf-8').read()


def unesc(s):
    # Generic \u{XXXX} escapes plus the two quote escapes.
    s = re.sub(r'\\u\{([0-9A-Fa-f]+)\}', lambda m: chr(int(m.group(1), 16)), s)
    return s.replace('\\"', '"').replace('\\\\', '\\')


SPEC = re.compile(r'%(?:\d+\$)?[-+ 0#]*\d*(?:\.\d+)?(?:ll|l|h|hh|q|z|t|L)?[@dioxXfeEgGcsupaA%]')


def specs(s):
    """The ordered list of %-specifiers (positional index dropped, '%%' ignored)."""
    return [re.sub(r'^%\d+\$', '%', x) for x in SPEC.findall(s) if x != '%%']


tables = re.split(r'\n\s*static let (\w+): \[String: String\] = \[', src)
langs = {}
pairs = {}
PAIR = re.compile(r'(?:^|,)\s*"((?:[^"\\]|\\.)*)"\s*:\s*"((?:[^"\\]|\\.)*)"', re.M)
for name, body in zip(tables[1::2], tables[2::2]):
    found = [(unesc(k), unesc(v)) for k, v in PAIR.findall(body)]
    langs[name] = [k for k, _ in found]
    pairs[name] = found

used = set()
# Both targets: the widget has no L() today, but if it ever gains one it
# must be in the table too.
for pattern in (f'{root}/PushupAlarm/**/*.swift', f'{root}/PushupWidget/**/*.swift'):
    for f in glob.glob(pattern, recursive=True):
        if f.endswith('Localization.swift'):
            continue
        s = open(f, encoding='utf-8').read()
        for m in re.finditer(r'\bL\("((?:[^"\\]|\\.)*)"', s):
            used.add(unesc(m.group(1)))

# Sound names are looked up through L(name) at display time.
sounds = open(f'{root}/PushupAlarm/Models/AlarmSound.swift', encoding='utf-8').read()
for m in re.finditer(r'\bs\("[^"]+",\s*"((?:[^"\\]|\\.)*)"', sounds):
    used.add(unesc(m.group(1)))
for m in re.finditer(r'AlarmSound\(id: "[^"]+",\s*name: "((?:[^"\\]|\\.)*)"', sounds):
    used.add(unesc(m.group(1)))

out = {}
for n, ks in langs.items():
    dups = sorted({k for k in ks if ks.count(k) > 1})
    fmt = sorted(k for k, v in pairs[n] if sorted(specs(k)) != sorted(specs(v)))
    out[n] = {'missing': sorted(used - set(ks)),
              'orphan': sorted(set(ks) - used),
              'dups': dups,
              'format_mismatch': fmt}
json.dump({'used': len(used), 'langs': out}, sys.stdout, ensure_ascii=False, indent=1)
bad = any(v['missing'] or v['orphan'] or v['dups'] or v['format_mismatch'] for v in out.values())
print()
sys.exit(1 if bad else 0)
