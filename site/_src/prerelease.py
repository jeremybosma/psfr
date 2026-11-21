#!/usr/bin/env python3
"""Marks the site as pre-release: no download exists yet, so nothing may claim one.
Run once from site/. Undo by reverting the commit that applied it, in the same deploy that publishes the notarized build."""
import glob, json, re
files = [f for f in glob.glob('**/*.html', recursive=True) if not f.startswith('_src')]
for f in files:
    s = open(f).read()
    s = re.sub(r'<a (class="[^"]*btn[^"]*") href="/download/PSFR\.zip" download>[^<]*</a>', r'<span \1 aria-disabled="true">Coming soon</span>', s)
    s = re.sub(r'\s*<a class="more" href="/download/psfr-source\.zip" download>[^<]*</a>', '', s)
    s = s.replace('<li><a href="/download/PSFR.zip" download>Download PSFR</a></li>', '<li>Download: coming soon</li>')
    s = s.replace('<li><a href="/download/psfr-source.zip" download>Source code (zip)</a></li>', '')
    s = s.replace('<a href="/download/PSFR.zip" download>download</a>', 'download')
    s = re.sub(r'(<!--[^>]*?-->)?Version <b data-version>.*?<span data-size>[^<]*</span>', 'First release coming soon', s)
    s = re.sub(r'<p>Version <span data-version>[^<]*</span> \(<span data-build>[^<]*</span>\), <span data-size>[^<]*</span></p>', '<p>First release coming soon</p>', s)
    s = re.sub(r'<li>PSFR <span data-version>[^<]*</span> \(<span data-build>[^<]*</span>\)</li><li><span data-date>[^<]*</span></li><li><span data-size>[^<]*</span></li>', '<li>First release coming soon</li>', s)
    s = re.sub(r'Version <span data-version>[^<]*</span>', 'First release coming soon', s)
    s = re.sub(r'\n\s*"softwareVersion": "[^"]*",\n\s*"datePublished": "[^"]*",', '', s)
    s = re.sub(r'\n\s*"softwareVersion": "[^"]*",', '', s)
    s = re.sub(r'\n\s*"downloadUrl": "[^"]*",', '', s)
    s = s.replace('"url": "https://psfr.app/download/PSFR.zip"', '"url": "https://psfr.app/"')
    s = s.replace('The download is signed with a Developer ID and notarized by Apple', 'The first release will be signed with a Developer ID and notarized by Apple')
    for block in re.findall(r'<script type="application/ld\+json">(.*?)</script>', s, re.S): json.loads(block)
    open(f, 'w').write(s)
s = open('llms.txt').read()
s = re.sub(r'- Version [^\n]*notarized by Apple\.', '- First release: coming soon. It will be signed with a Developer ID and notarized by Apple, and offered at https://psfr.app.', s)
open('llms.txt', 'w').write(s)
c = open('styles.css').read()
rule = '.btn[aria-disabled="true"] { opacity: 0.55; cursor: default; pointer-events: none; }\n'
if rule not in c: open('styles.css', 'a').write(rule)
