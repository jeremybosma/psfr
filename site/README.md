# PSFR website

The marketing site for PSFR, served at https://psfr.jeremybosma.nl. Its HTML, CSS and browser JavaScript are
served as static files. Vercel builds the download-counting middleware separately.

## Files

| Path | What it is |
|---|---|
| `index.html` | Home page, styled as an Apple-like product page |
| `gta-vi/index.html` | "GTA VI at 60 FPS on a Mac" page, served at `/gta-vi` |
| `blog/index.html` | Blog index, served at `/blog` |
| `blog/<slug>/index.html` | One folder per post, served at `/blog/<slug>` |
| `blog/feed.xml` | Atom feed of the blog. Add an `<entry>` for each new post |
| `privacy/index.html` | What the app sends and what it never sends, served at `/privacy` |
| `404.html` | Not-found page |
| `styles.css` | Shared design system: navigation, type, sections, components, footer |
| `gta.css` | Sunset theme for the GTA VI page, loaded after `styles.css` |
| `main.js` | Scroll reveal, phone menu, film playback, before/after slider, cadence animation, version line |
| `js-flag.js` | One line that marks the page as script-enabled, so content stays visible without JavaScript |
| `version.json` | Version shown on the site (see below) |
| `vercel.json` | Clean URLs, cache and security headers, the telemetry rewrite and the download middleware matcher |
| `download-proxy.js` | Counts eligible requests to released ZIPs before the CDN cache; leaves static download responses unchanged |
| `assets/` | Images taken from `docs/images/` in this repository, plus the Open Graph images (`og*.jpg`), the film (`psfr.mp4`) and its poster, which are rendered from `_src/` |
| `robots.txt`, `sitemap.xml`, `llms.txt` | For search engines and answer engines. `llms.txt` is a plain summary of PSFR with its key numbers |
| `static/` | Files with a content hash in their name, cached for a year: the AVIF and WebP page images (`static/img/`) and the Anton typeface (`static/fonts/`) |
| `favicon.svg`, `favicon.ico`, `apple-touch-icon.png` | The app icon, redrawn as SVG from `scripts/make-icon.swift` |
| `_src/` | Templates and scripts for the rendered media and images, a preview server and a page checker. Not deployed (see `.vercelignore`) |
| `DESIGN_NOTES.md` | What was studied before designing, and the decisions that came out of it |

## Deploy on Vercel

The production project `jeremybosma/psfr` is linked to the local `site/` folder, not to GitHub, because
the signed artifacts are not committed. From `site/` run `vercel link --project psfr --scope jeremybosma`
if the checkout is not already linked. From the repository root run `bash scripts/deploy-site.sh --preview`
for a preview and, **only from merged code**, `bash scripts/deploy-site.sh --prod` to publish.
The command fails before upload if the signed appcast, current version or local ZIP set disagree. It does not
rebuild or change the ZIPs or appcast. Keep all ZIPs still referenced by the appcast; only `PSFR.zip` and
`psfr-source.zip` are rolling aliases. See [the telemetry runbook](../telemetry/README.md) for deployment
order and counter configuration.

## Files the site expects but does not contain

These are published with each release and are not in this folder:

- `/download/PSFR.zip`: the app. Every Download button links here.
- `/download/PSFR-<version>.zip`: the same signed ZIP under the immutable URL Sparkle uses.
- `/download/psfr-source.zip`: the matching source, for the AGPL offer. "Source code" links here.

Put them in `site/download/` before deploying. `appcast.xml` is tracked and already served as `application/xml`.

## Version number

`version.json` holds the release shown on the site:

```json
{"version":"1.0.0","build":"1","date":"2026-11-21","size":"12 MB"}
```

`main.js` fetches it on load and fills every element marked `data-version`, `data-build`, `data-date` and `data-size`.
The same values are written into the HTML as a fallback, so the page reads correctly if the request fails.
The values in the file are placeholders until the first release; update the file (and, ideally, the fallback
text) with each release.

## Preview locally

```sh
cd site
python3 -m http.server 8000
```

Open http://localhost:8000/ and http://localhost:8000/gta-vi/. Links use root-relative paths, so serve the
folder rather than opening the files directly. The two download links return 404 locally. `python3 _src/serve.py`
is closer to the deployment: it serves `/gta-vi` and `/blog/...` without the trailing slash and sends the headers
from `vercel.json`, including the Content-Security-Policy.

## Search, sharing and answer engines

- **Every page** has a canonical link, a meta description of 140 to 160 characters, Open Graph and Twitter card tags, and one
  JSON-LD `@graph` in the head: `WebSite`, `Person` (the publisher), `SoftwareApplication`, the page itself and a
  `BreadcrumbList`, plus `FAQPage`, `VideoObject`, `Blog` or `BlogPosting` where the page has one. The JSON-LD is an inline
  data block, which the Content-Security-Policy allows; it is not a script.
- **The questions and answers** on the home page and the GTA VI page are repeated in that page's `FAQPage` JSON-LD. Change both
  together; `_src/check.mjs` fails when they differ.
- **With each release**, also change `softwareVersion` in the `SoftwareApplication` block of every page and the version line
  in `llms.txt`. They are static text and are not filled from `version.json`.
- **With each new page or post**, add it to `sitemap.xml`, `llms.txt`, `blog/feed.xml` and the footer's Read column.

## Images and speed

Every page image is a `<picture>` with AVIF, then WebP, then the JPEG or PNG in `assets/` as the fallback, each at several
widths with `sizes`. The image at the top of a page is preloaded and has `fetchpriority="high"`; images further down have
`loading="lazy"` and `decoding="async"`. `python3 _src/build-images.py` (needs Pillow) makes the AVIF and WebP files from
`docs/images/` and lists them in `_src/images.json`. The file names contain a hash of the content, so after changing an
image, put the new names into the `<picture>` elements and the preload link of the pages that use it.

CSS and JavaScript are served as written, not minified: together they are about 15 KB compressed and Lighthouse reports
nothing to gain. Measurements are at the end of `DESIGN_NOTES.md`.

## Rendered media

`_src/build-media.sh` renders the icons, the Open Graph images (1200 by 630) and the film from the HTML templates beside it, with a
headless Chromium and ffmpeg. The film is 13 seconds, 1280 by 720, silent, H.264; every frame is a screenshot of
`_src/video.html` at one moment (`?t=6` shows a single moment in a browser).

```sh
cd site
./_src/build-media.sh                 # needs node 22+, ffmpeg, python3, and Chromium (CHROME=/path/to/binary)
python3 _src/stamp.py                 # refresh icon and media URLs in the pages and blog feed
python3 _src/serve.py &               # preview on :8765 with clean URLs and the headers from vercel.json
node _src/check.mjs /tmp/shots        # console errors, CSP, links, headings, meta, JSON-LD, film playback
```

## Rules for editing

- Every number comes from `README.md` or `docs/BENCHMARKS.md`. When those change, change the pages and their
  footnotes. Do not add a claim that is not in those files.
- Images come only from `docs/images/`, plus graphics drawn in CSS or SVG. No logos, artwork, fonts or
  screenshots from Sony, Rockstar Games or Apple.
- Blog posts follow the same rule: facts come from the repository's documents, and what was not measured is said so.
- The privacy page states what the app sends. When the app's statistics change, change that page, the answer about data in
  both question lists and `llms.txt`.
- No cookies and no requests to other origins. The Anton typeface (SIL Open Font License) is served from
  `static/fonts/`. The only analytics are Vercel Web Analytics and Speed Insights: two same-origin scripts under
  `/_vercel/` at the end of every page, which exist only on Vercel. The privacy page says so; keep it true.
- The Content-Security-Policy in `vercel.json` allows this site's own origin only. Do not add inline scripts or styles.
- Keep the unofficial-project notice in the footer of every page, word for word.
