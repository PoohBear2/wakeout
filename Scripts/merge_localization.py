#!/usr/bin/env python3
# Merge translated strings into Localization.swift and drop orphaned keys.
#   python3 Scripts/merge_localization.py <dir with es.json fr.json …> [--prune]
# Each <lang>.json maps English key -> translation. Existing keys are left
# untouched; new ones are appended to that language's table. With --prune,
# keys no longer used by any L("…") call are removed.
import json, os, re, subprocess, sys

root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
path = os.path.join(root, 'PushupAlarm', 'Localization.swift')
src = open(path, encoding='utf-8').read()
indir = sys.argv[1]
prune = '--prune' in sys.argv


def esc(s):
    return s.replace('\\', '\\\\').replace('"', '\\"').replace('\n', '\\n')


def unesc(s):
    s = re.sub(r'\\u\{([0-9A-Fa-f]+)\}', lambda m: chr(int(m.group(1), 16)), s)
    return s.replace('\\"', '"').replace('\\\\', '\\')


report = json.loads(subprocess.run([sys.executable, os.path.join(root, 'Scripts', 'check_localization.py'), root],
                                   capture_output=True, text=True).stdout)
PAIR = re.compile(r'"((?:[^"\\]|\\.)*)"\s*:\s*"((?:[^"\\]|\\.)*)"\s*,?')
LINE = re.compile(r'^\s*"((?:[^"\\]|\\.)*)"\s*:\s*"((?:[^"\\]|\\.)*)"\s*,?\s*$')

for lang in ['es', 'fr', 'de', 'pt', 'zh', 'ja', 'hi']:
    head = f'    static let {lang}: [String: String] = [\n'
    start = src.index(head) + len(head)
    end = src.index('\n    ]', start)
    lines = src[start:end].split('\n')
    info = report['langs'][lang]
    orphans = set(info['orphan']) if prune else set()
    kept, present = [], set()
    for line in lines:
        pairs = PAIR.findall(line)
        # A line that is nothing but "key": "value" pairs (one or several).
        if pairs and not PAIR.sub('', line).strip(' ,'):
            keep = [(k, v) for k, v in pairs if unesc(k) not in orphans]
            present.update(unesc(k) for k, _ in keep)
            if not keep:
                continue
            if len(keep) != len(pairs):
                line = '        ' + ' '.join(f'"{k}": "{v}",' for k, v in keep)
        kept.append(line)
    added = 0
    f = os.path.join(indir, f'{lang}.json')
    if os.path.exists(f):
        table = json.load(open(f, encoding='utf-8'))
        for key in info['missing']:
            if key in table and key not in present:
                kept.append(f'        "{esc(key)}": "{esc(table[key])}",')
                present.add(key)
                added += 1
    # Every pair line must end with a comma so appended lines are valid.
    fixed = []
    for line in kept:
        if LINE.match(line) and not line.rstrip().endswith(','):
            line = line.rstrip() + ','
        fixed.append(line)
    src = src[:start] + '\n'.join(fixed) + src[end:]
    print(f'{lang}: +{added} added, -{len(orphans)} pruned')

open(path, 'w', encoding='utf-8').write(src)
