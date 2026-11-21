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
  buttons are named in words (Cross, Circle, Square, Triangle), not drawn. The mark in the navigation is three
  bars, the middle one blue: a real frame, a generated frame, a real frame.
- **Images** are the five in `docs/images/`. The three large ones are converted to JPEG to keep the pages light.
