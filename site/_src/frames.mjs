// node frames.mjs <url> <outdir> <seconds> <fps> [single t...]
import { launch } from './cdp.mjs';
const [url, out, secs, fps, ...single] = process.argv.slice(2);
const b = await launch(); const p = await b.page();
await p.viewport(1280, 720, 1);
await p.goto(url + '?t=0', 1200);
await p.eval('Promise.all([...document.images].map(i=>i.decode())).then(()=>true)');
if (single.length) { for (const t of single) { await p.eval('renderAt(' + t + ')'); await p.shot(out + '/t' + t + '.png'); } }
else { const n = Math.round(secs * fps); for (let i = 0; i < n; i++) { await p.eval('renderAt(' + (i / fps) + ')'); await p.shot(out + '/f' + String(i).padStart(4, '0') + '.png'); } }
p.close(); b.close();
