# Design notes

Notes from the research done before designing the site, from reading the pages below on 21 November 2026. Text was read with a page
fetcher and Apple's stylesheets were downloaded and searched for values; no browser was available for the
research, so observations about the look of pages come from their markup and CSS, not from screenshots.

## Apple

Pages: apple.com/macbook-air (product page and its stylesheets), apple.com/macbook-pro, apple.com/mac,
apple.com/apple-arcade, apple.com/os/macos. apple.com/games does not exist (it returns a search page); the
gaming material lives on the Apple Arcade page.

- **Two navigation bars.** A global bar 44 px high (48 px on small screens), 12 px text at 80% opacity on a
  translucent dark or light background. Under it a "local nav" for the product: the product name at 17 to 21 px
  semibold on the left, 12 px section links, and a small blue pill button on the right. It has a hairline
  below it (`rgba(0,0,0,0.16)`) and sticks to the top.
- **Type.** The system font (SF Pro). Headlines are semibold with tight negative tracking and a line height
  near 1.05. A page opens with a small product name (the h1 is the eyebrow, "MacBook Air") above a much larger
  line of copy. Sections open with a short label ("Design", "Performance", "Display"), then a headline, then a
  grey paragraph in which a few phrases are picked out in the full text colour.
- **Copy.** Short sentences, often two or three words with a full stop. "Action. Adventure. Puzzles. Let the
  gaming begin." "Play across your devices." "Questions? Answers."
- **Colour.** Counted in the MacBook Air stylesheet: `#1d1d1f` (text), `#86868b` and `#6e6e73` (secondary
  text), `#f5f5f7` (light background, and text on black), `#0071e3` (links and buttons), `#d2d2d7`
  (hairlines). Links on black are the lighter `#2997ff`.
- **Shape.** Tiles have a 28 px corner radius; buttons are full pills. Text links end in a chevron.
- **Layout.** Content columns of 980 px, wider media up to about 1260 px, and two breakpoints: 1068 px and
  734 px. Below 734 px everything becomes one column at 87.5% width.
- **Rhythm.** Sections alternate black and light grey with a lot of vertical space, one idea per section,
  usually centred text above a large image. Numbers are shown as very large figures with a short label.
- **Motion.** Elements fade and rise a few pixels as they scroll into view, with long ease-out curves
  (`cubic-bezier(0.35, 0, 0.01, 1)` appears most often).
- **Small print.** Claims carry superscript footnote numbers; the footnotes sit at the top of a light grey
  footer in 12 px grey text, followed by a breadcrumb, link columns and the copyright line.

## Rockstar Games, GTA VI

Page: rockstargames.com/VI. Only its text and structure could be read.

- The page is built from full-width artwork: a poster, a logo cut into layered shards, then trailers and
  editions as large image tiles with a small label above a short title ("Watch", "Launch Trailer").
- Very little copy. Labels are short and uppercase; headings are large display type.
- The well-known mood of the game's artwork, which this site does not copy: a Florida sunset, hot pink into
  magenta and purple with orange at the horizon, palm trees, neon, postcards.

## Decisions

- **Home page** follows the Apple pattern closely: both navigation bars, the same colours, radii, breakpoints
  and column widths, section label then headline then grey paragraph, a stat grid, a Tech Specs list, and a
  footer that starts with numbered footnotes.
- **Navigation on phones.** Both bars stick on tablets and desktops. Below 734 px only the product bar sticks
  and its links fold behind a chevron, as Apple's local nav does, so that 96 px of the screen is not taken up.
- **Honesty is part of the design.** The 37 ms tradeoff has its own tile directly under the headline numbers,
  in the same size as the numbers. Every figure has a footnote with its conditions. The cadence animation is
  labelled as an illustration, and the measured figures sit beside it.
- **GTA VI page** keeps the same navigation, footer, grid, spacing, tile radius, pill buttons and body font,
  and changes only the paint: a sunset gradient sky, a soft sun, palm silhouettes and a postcard frame, all
  drawn in CSS and inline SVG, around our own screenshot. Headings use Anton (SIL Open Font License, Google
  Fonts), a heavy condensed face, in uppercase, falling back to Impact.
- **Nothing borrowed.** No logos, artwork, fonts or screenshots from Sony, Rockstar Games or Apple. Controller
  buttons are named in words (Cross, Circle, Square, Triangle), not drawn. The mark in the navigation is the app icon:
  two solid frames with a dashed, generated one between them (it was three bars at first, which did not match the app).
- **Images** are the five in `docs/images/`. The three large ones are converted to JPEG to keep the pages light.
- **Blog, privacy and questions** (added later) reuse what was already there instead of adding a second look. A text page
  opens with the black header of a product page (label, headline, grey paragraph), then a white column of 692 px at 19 px
  for reading. Each post starts with a grey "short answer" box, so the answer comes before the explanation. Questions and
  answers are laid out like the Tech Specs rows, question left and answer right, all visible, with no accordion to open.
- **The film** is 13 seconds, silent, and built only from the site's own graphics and screenshots: the headline, the player
  window, 30 becoming 60 as blue bars fill the gaps, the generated frame between two real ones, and the address. It starts
  and ends on black so it loops. On the home page it plays muted while it is on screen and has a pause button; with
  reduced motion it stays a poster with the browser's controls.
- **Open Graph images** are rendered from HTML: black with the headline and the player window for the home page, the
  sunset and the postcard for the GTA VI page, and a title card with the real and generated bars for the blog.

## Speed

Measured with Lighthouse 12 on 21 November 2026 against `_src/serve.py` on this Mac (gzip, the headers from
`vercel.json`), in headless Chrome for Testing, one run each. "Mobile" is Lighthouse's default: a slow 4G connection and
a CPU slowed four times, both simulated. These are lab numbers from a local server, not measurements of the deployed
site; Vercel adds a real network and Brotli. Performance score, then LCP, TBT, CLS and total transfer size.

| Page | Before | After |
|---|---|---|
| Home, mobile | 88 · 3.90 s · 0 ms · 0 · 666 KB | 100 · 1.73 s · 0 ms · 0 · 135 KB |
| Home, desktop | 100 · 0.60 s · 0 ms · 0 · 378 KB | 100 · 0.40 s · 0 ms · 0 · 126 KB |
| GTA VI, mobile | 84 · 4.20 s · 0 ms · 0 · 661 KB | 100 · 1.58 s · 0 ms · 0 · 117 KB |
| GTA VI, desktop | 99 · 0.88 s · 0 ms · 0 · 661 KB | 100 · 0.42 s · 0 ms · 0 · 191 KB |
| Guide post, mobile | 96 · 2.85 s · 0 ms · 0 · 355 KB | 100 · 1.65 s · 0 ms · 0 · 104 KB |
| Guide post, desktop | 100 · 0.60 s · 0 ms · 0 · 355 KB | 100 · 0.44 s · 0 ms · 0 · 145 KB |

"Before" is the site with the blog, the questions, the film and the analytics scripts already added, so the table shows
the speed work only. Accessibility went from 91 to 97 before to 100 after (links inside text are now underlined, and
links in the articles use a darker blue); Best Practices and SEO were 100 before and after.

What changed, in order of effect:

- **Images.** The three large JPEGs (about 300 KB each) became `<picture>` elements with AVIF and WebP at several widths;
  a phone now loads 34 KB for the hero picture instead of 311 KB. The JPEG stays as the fallback. The top picture of a
  page is preloaded. The enlarged crops in the scaling comparison are lossless WebP, so that comparison is unchanged.
- **Typeface.** Anton is served from this site with `font-display: swap` and preloaded on the GTA VI page. That removed a
  render-blocking stylesheet and two connections to Google, and the two Google origins from the Content-Security-Policy.
- **Caching.** Files under `/static/` have a content hash in their name and are cached for a year as immutable.
- **Left alone.** `styles.css` and the one-line `js-flag.js` still block rendering; inlining them would need a looser
  Content-Security-Policy, and they cost about 9 KB. CSS and JavaScript are not minified because nothing would be gained.

Full-page screenshots of six pages at 1440, 820 and 390 px were compared before and after: every page has the same
height to the pixel and a structural similarity of 0.995 or higher. The remaining difference is the new underline on
links in text and the re-encoded pictures.
