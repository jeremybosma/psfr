#!/usr/bin/env python3
"""Run from site/ after changing scripts, stylesheets, icons or branded media.
Adds ?v=<content hash> to their URLs in pages and the blog feed."""
import glob, hashlib, re
names = [
    'styles.css', 'gta.css', 'main.js', 'js-flag.js',
    'favicon.svg', 'favicon.ico', 'apple-touch-icon.png',
    'assets/og.jpg', 'assets/og-blog.jpg', 'assets/og-post-frame-generation.jpg',
    'assets/og-post-gta-vi-60-fps-mac.jpg', 'assets/psfr.mp4',
]
tag = {n: hashlib.sha256(open(n, 'rb').read()).hexdigest()[:10] for n in names}
for f in glob.glob('**/*.html', recursive=True) + ['blog/feed.xml']:
    if f.startswith(('_src/', 'node_modules/')): continue
    s = open(f).read()
    for n in names:
        s = re.sub(r'(/' + re.escape(n) + r')(?:\?v=[0-9a-f]+)?(?=["<])', r'\1?v=' + tag[n], s)
    open(f, 'w').write(s)
print(tag)
