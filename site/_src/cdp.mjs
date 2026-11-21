import { spawn } from 'node:child_process';
import { rmSync } from 'node:fs';
const BIN = process.env.CHROME || (process.env.HOME + '/Library/Caches/ms-playwright/chromium_headless_shell-1254/chrome-headless-shell-mac-arm64/chrome-headless-shell');
const sleep = (ms) => new Promise(r => setTimeout(r, ms));
export { sleep };
export async function launch() {
  const port = 9300 + Math.floor(Math.random() * 500);
  const dir = '/tmp/psfr-cdp-' + port;
  const proc = spawn(BIN, ['--remote-debugging-port=' + port, '--hide-scrollbars', '--no-first-run', '--user-data-dir=' + dir, '--force-color-profile=srgb', 'about:blank'], { stdio: 'ignore' });
  let ver;
  for (let i = 0; i < 100; i++) {
    try { ver = await (await fetch('http://127.0.0.1:' + port + '/json/version')).json(); break; } catch (e) { await sleep(100); }
  }
  if (!ver) throw new Error('browser did not start');
  async function page() {
    const t = await (await fetch('http://127.0.0.1:' + port + '/json/new?about:blank', { method: 'PUT' })).json();
    const ws = new WebSocket(t.webSocketDebuggerUrl);
    await new Promise((res, rej) => { ws.onopen = res; ws.onerror = rej; });
    let id = 0; const pending = new Map(); const handlers = [];
    ws.onmessage = (m) => {
      const d = JSON.parse(m.data);
      if (d.id && pending.has(d.id)) { const p = pending.get(d.id); pending.delete(d.id); d.error ? p.rej(new Error(JSON.stringify(d.error))) : p.res(d.result); }
      else if (d.method) handlers.forEach(h => h(d.method, d.params));
    };
    const send = (method, params = {}) => new Promise((res, rej) => { const i = ++id; pending.set(i, { res, rej }); ws.send(JSON.stringify({ id: i, method, params })); });
    const on = (h) => handlers.push(h);
    await send('Page.enable'); await send('Runtime.enable'); await send('Log.enable'); await send('Network.enable');
    const api = {
      send, on,
      async viewport(width, height, scale = 1, mobile = false) { await send('Emulation.setDeviceMetricsOverride', { width, height, deviceScaleFactor: scale, mobile }); },
      async goto(url, settle = 600) {
        const loaded = new Promise(res => { const h = (m) => { if (m === 'Page.loadEventFired') res(); }; handlers.push(h); });
        await send('Page.navigate', { url });
        await Promise.race([loaded, sleep(15000)]);
        await sleep(settle);
      },
      async eval(expr) {
        const r = await send('Runtime.evaluate', { expression: expr, returnByValue: true, awaitPromise: true });
        if (r.exceptionDetails) throw new Error(JSON.stringify(r.exceptionDetails));
        return r.result.value;
      },
      async shot(path, { full = false, format = 'png', quality, clip } = {}) {
        const params = { format, captureBeyondViewport: full };
        if (quality) params.quality = quality;
        if (full) { const m = await send('Page.getLayoutMetrics'); params.clip = { x: 0, y: 0, width: m.cssContentSize.width, height: m.cssContentSize.height, scale: 1 }; }
        if (clip) params.clip = clip;
        const r = await send('Page.captureScreenshot', params);
        const { writeFileSync } = await import('node:fs');
        writeFileSync(path, Buffer.from(r.data, 'base64'));
      },
      close() { ws.close(); }
    };
    return api;
  }
  return { page, close() { proc.kill(); try { rmSync(dir, { recursive: true, force: true }); } catch (e) {} } };
}
