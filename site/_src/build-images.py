#!/usr/bin/env python3
"""Makes the AVIF and WebP versions of the page images, at several widths, with a content hash in each file name.

The originals are the PNG files in docs/images/ (and the rendered Open Graph image used as a blog thumbnail).
Output goes to static/img/, which vercel.json serves with a one-year immutable cache, so a changed image gets a
new name. The list of files is written to _src/images.json; the <picture> elements in the pages are written by
hand from that list, so after changing an image, update the file names in the HTML that uses it.

Needs Pillow 11.3 or later (AVIF support):  python3 -m pip install pillow
Usage: python3 _src/build-images.py        (from site/)
"""
import hashlib, io, json, os
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
SITE = os.path.dirname(HERE)
DOCS = os.path.join(os.path.dirname(SITE), "docs", "images")
OUT = os.path.join(SITE, "static", "img")

# name: (source, widths, lossless)
IMAGES = {
    "player": (os.path.join(DOCS, "player.png"), [800, 1280, 1600], False),
    "gameplay": (os.path.join(DOCS, "gameplay.png"), [640, 960, 1280], False),
    "generated-gameplay": (os.path.join(DOCS, "generated-gameplay.png"), [640, 960, 1440, 1920], False),
    "og-post-frame-generation": (os.path.join(SITE, "assets", "og-post-frame-generation.jpg"), [640, 1200], False),
    "scaling-bilinear": (os.path.join(DOCS, "scaling-bilinear.png"), [480], True),
    "scaling-lanczos": (os.path.join(DOCS, "scaling-lanczos.png"), [480], True),
}

os.makedirs(OUT, exist_ok=True)
for old in os.listdir(OUT):
    os.remove(os.path.join(OUT, old))
manifest = {}
for name, (src, widths, lossless) in IMAGES.items():
    im = Image.open(src).convert("RGB")
    entry = {"width": im.width, "height": im.height, "avif": [], "webp": []}
    for w in widths:
        scaled = im if w == im.width else im.resize((w, round(im.height * w / im.width)), Image.LANCZOS)
        formats = [("webp", dict(lossless=True, method=6) if lossless else dict(quality=82, method=6))]
        if not lossless:
            formats.insert(0, ("avif", dict(quality=68, speed=2)))
        for fmt, opts in formats:
            buf = io.BytesIO()
            scaled.save(buf, fmt.upper(), **opts)
            data = buf.getvalue()
            fn = "%s-%d.%s.%s" % (name, w, hashlib.sha256(data).hexdigest()[:8], fmt)
            open(os.path.join(OUT, fn), "wb").write(data)
            entry[fmt].append({"w": w, "file": "/static/img/" + fn, "bytes": len(data)})
            print("%-58s %7.1f KB" % (fn, len(data) / 1024))
    manifest[name] = entry
json.dump(manifest, open(os.path.join(HERE, "images.json"), "w"), indent=1)
