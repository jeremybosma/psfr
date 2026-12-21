// Checks every page on the local preview server (serve.py, which sends the headers from vercel.json):
// console errors, CSP violations, failed requests, one h1, heading order, alt text, meta lengths, JSON-LD, internal links, film playback.
// Usage: node _src/check.mjs [screenshot-dir]      (with python3 _src/serve.py running)
import { launch, sleep } from './cdp.mjs';
const BASE = 'http://127.0.0.1:8765';
const PAGES = ['/', '/gta-vi', '/blog', '/blog/gta-vi-60-fps-mac', '/blog/frame-generation-30-to-60-fps-apple-silicon', '/privacy', '/this-page-does-not-exist'];
const VIEWS = [['desktop', 1440, 900, 1, false], ['phone', 390, 844, 2, true]];
const shots = process.argv[2];
const b = await launch();
const problems = []; const links = new Set(); const report = [];
for (const path of PAGES) {
  for (const [name, w, h, scale, mobile] of VIEWS) {
    const p = await b.page();
    const errs = [];
    p.on((m, d) => {
      if (m === 'Log.entryAdded' && (d.entry.level === 'error' || d.entry.level === 'warning') && !(path === '/this-page-does-not-exist' && /status of 404/.test(d.entry.text))) errs.push(d.entry.level + ': ' + d.entry.text + ' ' + (d.entry.url || ''));
      if (m === 'Runtime.exceptionThrown') errs.push('exception: ' + JSON.stringify(d.exceptionDetails).slice(0, 300));
      if (m === 'Runtime.consoleAPICalled' && d.type === 'error') errs.push('console.error: ' + JSON.stringify(d.args).slice(0, 300));
      if (m === 'Network.responseReceived' && d.response.status >= 400 && !(path === '/this-page-does-not-exist' && d.type === 'Document')) errs.push('HTTP ' + d.response.status + ' ' + d.response.url);
      if (m === 'Network.loadingFailed' && !d.canceled) errs.push('failed: ' + d.errorText + ' ' + (d.blockedReason || ''));
    });
    await p.viewport(w, h, scale, mobile);
    await p.send('Emulation.setEmulatedMedia', { features: [{ name: 'prefers-reduced-motion', value: 'reduce' }] });
    await p.goto(BASE + path, 900);
    const info = await p.eval('(' + (() => {
      const q = (s) => [...document.querySelectorAll(s)];
      const heads = q('h1,h2,h3,h4').map(e => +e.tagName[1]);
      let order = true; for (let i = 1; i < heads.length; i++) if (heads[i] > heads[i - 1] + 1) order = false;
      const ld = q('script[type="application/ld+json"]').map(s => { try { const j = JSON.parse(s.textContent); return (j['@graph'] || [j]).map(n => [].concat(n['@type']).join('+')); } catch (e) { return 'INVALID ' + e.message; } });
      const m = (n) => (document.querySelector('meta[name="' + n + '"],meta[property="' + n + '"]') || {}).content;
      const need = ['description', 'og:title', 'og:description', 'og:url', 'og:site_name', 'og:type', 'og:image', 'og:image:width', 'og:image:height', 'og:image:alt', 'twitter:card'];
      const faqLd = q('script[type="application/ld+json"]').flatMap(s => (JSON.parse(s.textContent)['@graph'] || []).filter(n => n['@type'] === 'FAQPage').flatMap(n => n.mainEntity.map(x => [x.name, x.acceptedAnswer.text])));
      const faqDom = q('.faq__row').map(e => ['h3', 'p'].map(t => e.querySelector(t).textContent.replace(/\s+/g, ' ').trim()));
      return {
        title: document.title, lang: document.documentElement.lang, h1: q('h1').length, order,
        desc: (m('description') || '').length, missingMeta: need.filter(n => !m(n)), canonical: (document.querySelector('link[rel=canonical]') || {}).href,
        noAlt: q('img:not([alt])').length, emptyAltVisible: q('main img[alt=""]').filter(i => !i.closest('[aria-hidden]')).length,
        ld, faqMatch: JSON.stringify(faqLd) === JSON.stringify(faqDom), faqCount: faqDom.length,
        overflow: document.documentElement.scrollWidth - window.innerWidth,
        brokenImg: q('img').filter(i => i.complete && !i.naturalWidth && i.loading !== 'lazy').map(i => i.src),
        links: q('a[href]').map(a => a.href).filter(h => h.startsWith(location.origin)).map(h => h.split('#')[0]),
        anchors: q('a[href*="#"]').map(a => a.getAttribute('href')).filter(h => h.startsWith('#') && h.length > 1 && !document.getElementById(h.slice(1))),
      };
    }).toString() + ')()');
    info.links.forEach(l => links.add(l));
    if (shots) await p.shot(shots + '/' + (path === '/' ? 'home' : path.slice(1).replace(/\//g, '_')) + '-' + name + '.png', { full: true });
    const is404 = path === '/this-page-does-not-exist';
    const bad = [];
    if (errs.length) bad.push(...errs);
    if (info.h1 !== 1) bad.push('h1 count ' + info.h1);
    if (!info.order) bad.push('heading order skips a level');
    if (info.lang !== 'en') bad.push('lang');
    if (info.noAlt) bad.push('img without alt: ' + info.noAlt);
    if (info.overflow > 0) bad.push('horizontal overflow ' + info.overflow + 'px');
    if (info.brokenImg.length) bad.push('broken images ' + info.brokenImg);
    if (info.anchors.length) bad.push('dead in-page anchors ' + info.anchors);
    if (!is404) {
      if (info.desc < 140 || info.desc > 160) bad.push('description length ' + info.desc);
      if (info.missingMeta.length) bad.push('missing meta ' + info.missingMeta);
      if (!info.canonical) bad.push('no canonical');
      if (!info.ld.length || info.ld.some(x => typeof x === 'string')) bad.push('JSON-LD ' + JSON.stringify(info.ld));
      if (info.faqCount && !info.faqMatch) bad.push('FAQ in the page and in JSON-LD differ');
    }
    report.push(path + ' [' + name + '] title=' + JSON.stringify(info.title) + ' desc=' + info.desc + ' faq=' + info.faqCount + ' ld=' + JSON.stringify(info.ld));
    bad.forEach(x => problems.push(path + ' [' + name + '] ' + x));
    p.close();
  }
}
// Internal links
links.delete(BASE + '/this-page-does-not-exist');
for (const l of [...links, BASE + '/blog/feed.xml', BASE + '/llms.txt', BASE + '/robots.txt', BASE + '/sitemap.xml', BASE + '/assets/psfr.mp4', BASE + '/assets/psfr-poster.jpg']) {
  const r = await fetch(l, { redirect: 'manual' });
  const expected = /\/download\/|appcast\.xml/.test(l);
  if (r.status !== 200) (expected ? report : problems).push('link ' + r.status + ' ' + l + (expected ? ' (expected locally)' : ''));
}
// Film: normal motion, scroll it into view, see whether it advances under the CSP
{
  const p = await b.page(); const errs = [];
  p.on((m, d) => { if (m === 'Log.entryAdded' && d.entry.level === 'error') errs.push(d.entry.text); });
  await p.viewport(1440, 900);
  await p.goto(BASE + '/', 600);
  await p.eval('document.querySelector("[data-film]").scrollIntoView({block:"center"}), true');
  await sleep(2500);
  const v = await p.eval('(()=>{const v=document.querySelector("[data-film]");return {t:v.currentTime,paused:v.paused,w:v.videoWidth,h:v.videoHeight,dur:v.duration,controls:v.controls,err:v.error&&v.error.message,auto:v.parentNode.className}})()');
  report.push('film: ' + JSON.stringify(v));
  if (shots) await p.shot(shots + '/film-playing.png');
  if (!(v.t > 0.5) || v.paused || errs.length) problems.push('film did not play: ' + JSON.stringify(v) + ' ' + errs.join('; '));
  await p.eval('document.querySelector("[data-film-toggle]").click(), true'); await sleep(300);
  const paused = await p.eval('document.querySelector("[data-film]").paused');
  if (!paused) problems.push('film pause button did not pause');
  p.close();
}
b.close();
console.log(report.join('\n'));
console.log(problems.length ? '\nPROBLEMS\n' + problems.join('\n') : '\nNo problems found.');
process.exit(problems.length ? 1 : 0);
