#!/usr/bin/env python3
"""Adds ?v=<content hash> to every stylesheet and script reference, so a returning visitor never pairs new HTML with a cached old stylesheet.
Run from site/ after editing any .css or .js file."""
import glob, hashlib, re
names = ['styles.css', 'gta.css', 'main.js', 'js-flag.js']
tag = {n: hashlib.sha256(open(n, 'rb').read()).hexdigest()[:10] for n in names}
for f in glob.glob('**/*.html', recursive=True):
    if f.startswith('_src'): continue
    s = open(f).read()
    for n in names:
        s = re.sub(r'((?:href|src)="/' + re.escape(n) + r')(?:\?v=[0-9a-f]+)?"', r'\1?v=' + tag[n] + '"', s)
    open(f, 'w').write(s)
print(tag)
