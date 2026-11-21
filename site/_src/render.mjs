// node render.mjs <url> <out> <w> <h> [scale] [jpegQuality or 0] [transparent]
import { launch } from './cdp.mjs';
const [url, out, w, h, scale = '1', q, transparent] = process.argv.slice(2);
const b = await launch(); const p = await b.page();
await p.viewport(+w, +h, +scale);
if (transparent) await p.send('Emulation.setDefaultBackgroundColorOverride', { color: { r: 0, g: 0, b: 0, a: 0 } });
await p.goto(url, 900);
await p.eval('document.fonts.ready.then(()=>true)');
await p.shot(out, +q ? { format: 'jpeg', quality: +q } : {});
p.close(); b.close();
