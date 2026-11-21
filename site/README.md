# PSFR website

The marketing site for PSFR, served at https://psfr.jeremybosma.nl. Plain HTML, CSS and a little vanilla
JavaScript. There is no build step and no dependency to install.

## Files

| Path | What it is |
|---|---|
| `index.html` | Home page, styled as an Apple-like product page |
| `gta-vi/index.html` | "GTA VI at 60 FPS on a Mac" page, served at `/gta-vi` |
| `styles.css` | Shared design system: navigation, type, sections, components, footer |
| `gta.css` | Sunset theme for the GTA VI page, loaded after `styles.css` |
| `main.js` | Scroll reveal, phone menu, before/after slider, cadence animation, version line |
| `js-flag.js` | One line that marks the page as script-enabled, so content stays visible without JavaScript |
| `version.json` | Version shown on the site (see below) |
| `vercel.json` | Clean URLs, cache headers, security headers, content type for `/appcast.xml` |
| `assets/` | Images, all taken from `docs/images/` in this repository |
| `DESIGN_NOTES.md` | What was studied before designing, and the decisions that came out of it |

## Deploy on Vercel

1. Import the repository in Vercel.
2. Set **Root Directory** to `site`.
3. Framework preset: **Other**. Leave the build command and the output directory empty.
4. Add the domain `psfr.jeremybosma.nl`.

Every push then deploys the folder as it is.

## Files the site expects but does not contain

These are published with each release and are not in this folder:

- `/download/PSFR.zip`: the app. Every Download button links here.
- `/download/psfr-source.zip`: the matching source, for the AGPL offer. "Source code" links here.
- `/appcast.xml`: the update feed. `vercel.json` already serves it as `application/xml`.

Put them in `site/download/` and `site/appcast.xml` before deploying, or the links return 404.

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
folder rather than opening the files directly. The two download links return 404 locally.

## Rules for editing

- Every number comes from `README.md` or `docs/BENCHMARKS.md`. When those change, change the pages and their
  footnotes. Do not add a claim that is not in those files.
- Images come only from `docs/images/`, plus graphics drawn in CSS or SVG. No logos, artwork, fonts or
  screenshots from Sony, Rockstar Games or Apple.
- No tracking and no external scripts. The only external request is the Anton typeface (SIL Open Font
  License) from Google Fonts on the GTA VI page, with a system fallback.
- Keep the unofficial-project notice in the footer of both pages, word for word.
