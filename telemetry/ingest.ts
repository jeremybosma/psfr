// PSFR telemetry ingest. One anonymous row per streaming session.
// Deployed as a Railway Function (Bun). The database address lives only in this service's environment.
const sql = new Bun.SQL(Bun.env.DATABASE_URL!);

const text = (max: number) => (v: unknown) => (typeof v === "string" && v.length <= max && /^[\w .,()\-+\/:]*$/.test(v) ? v : undefined);
const int = (lo: number, hi: number) => (v: unknown) => (typeof v === "number" && Number.isInteger(v) && v >= lo && v <= hi ? v : undefined);
const num = (lo: number, hi: number) => (v: unknown) => (typeof v === "number" && Number.isFinite(v) && v >= lo && v <= hi ? Math.round(v * 100) / 100 : undefined);
const bool = (v: unknown) => (typeof v === "boolean" ? v : undefined);
const oneOf = (...a: string[]) => (v: unknown) => (typeof v === "string" && a.includes(v) ? v : undefined);

// Column name -> [SQL type, validator]. Anything not listed here is dropped.
const fields: Record<string, [string, (v: unknown) => unknown]> = {
  app_version: ["text", text(20)], app_build: ["integer", int(0, 1e6)],
  os_version: ["text", text(20)], mac_model: ["text", text(24)], display_hz: ["integer", int(0, 480)],
  width: ["integer", int(0, 7680)], height: ["integer", int(0, 4320)], stream_fps: ["integer", int(0, 240)],
  codec: ["text", oneOf("h264", "hevc")], bitrate_kbps: ["integer", int(0, 200000)], hardware_decode: ["boolean", bool],
  generation: ["boolean", bool], pacing: ["text", oneOf("smooth", "responsive")], output_fps: ["integer", int(0, 480)],
  scaling: ["text", oneOf("sharp", "standard")], generation_speed: ["text", oneOf("normal", "fast", "fastest")],
  generation_speed_automatic: ["boolean", bool], inference_scale: ["real", num(0, 1)],
  route: ["text", oneOf("local", "internet")], duration_s: ["integer", int(0, 172800)], windows: ["integer", int(0, 20000)],
  cadence: ["text", text(24)],
  shown_fps_median: ["real", num(0, 480)], shown_fps_low: ["real", num(0, 480)], new_pictures_fps_median: ["real", num(0, 480)],
  interval_p99_ms_median: ["real", num(0, 10000)], interval_uneven: ["integer", int(0, 1e9)], interval_samples: ["integer", int(0, 1e9)],
  delay_p50_ms_median: ["real", num(0, 10000)], delay_p95_ms_median: ["real", num(0, 10000)], delay_p95_ms_worst: ["real", num(0, 10000)],
  generation_p50_ms_median: ["real", num(0, 10000)], generation_p95_ms_median: ["real", num(0, 10000)],
  decode_p50_ms_median: ["real", num(0, 10000)],
  generated_late: ["integer", int(0, 1e9)], generated_failed: ["integer", int(0, 1e9)],
  stalls_per_min_median: ["real", num(0, 6000)], stalls: ["integer", int(0, 1e9)], long_stalls: ["integer", int(0, 1e9)], link_poor_share: ["real", num(0, 1)],
  frames_lost: ["integer", int(0, 1e9)], dropped_late: ["integer", int(0, 1e9)], dropped_overflow: ["integer", int(0, 1e9)],
  audio_underruns: ["integer", int(0, 1e9)], audio_resyncs: ["integer", int(0, 1e9)],
  rtt_ms_median: ["real", num(0, 60000)], thermal_worst: ["text", oneOf("nominal", "fair", "serious", "critical")],
  on_battery: ["boolean", bool], ended: ["text", oneOf("user", "error", "quit")],
};

await sql.unsafe(`CREATE TABLE IF NOT EXISTS sessions (id bigserial PRIMARY KEY, received_hour timestamptz NOT NULL DEFAULT date_trunc('hour', now()))`);
for (const [name, [type]] of Object.entries(fields)) await sql.unsafe(`ALTER TABLE sessions ADD COLUMN IF NOT EXISTS ${name} ${type}`);

// Rate limits live in memory only: the caller's address is never written anywhere.
const perCaller = new Map<string, { n: number; reset: number }>();
let day = { n: 0, reset: Date.now() + 86400000 };
function allowed(req: Request): boolean {
  const now = Date.now();
  if (now > day.reset) day = { n: 0, reset: now + 86400000 };
  if (day.n >= 20000) return false;
  const who = (req.headers.get("x-vercel-forwarded-for") ?? req.headers.get("x-forwarded-for") ?? req.headers.get("x-real-ip") ?? "?").split(",")[0].trim();
  if (perCaller.size > 50000) perCaller.clear();
  const e = perCaller.get(who);
  if (!e || now > e.reset) perCaller.set(who, { n: 1, reset: now + 3600000 });
  else if (++e.n > 30) return false;
  day.n++;
  return true;
}

const reply = (status: number, body: object) => new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json", "cache-control": "no-store" } });

Bun.serve({
  port: Number(Bun.env.PORT ?? 3000),
  maxRequestBodySize: 8192,
  async fetch(req) {
    const path = new URL(req.url).pathname;
    if (req.method === "GET" && path === "/health") return reply(200, { ok: true });
    // Reading the rows back needs the project's own token, which exists only as this service's ADMIN_TOKEN variable.
    if (req.method === "GET" && path === "/v1/export") {
      const token = Bun.env.ADMIN_TOKEN ?? "";
      if (token.length < 32 || req.headers.get("authorization") !== "Bearer " + token) return reply(404, { ok: false });
      return reply(200, { ok: true, rows: await sql`SELECT * FROM sessions ORDER BY id DESC LIMIT 5000` });
    }
    if (req.method !== "POST" || path !== "/v1/session") return reply(404, { ok: false });
    if (!(req.headers.get("content-type") ?? "").startsWith("application/json")) return reply(415, { ok: false });
    if (!allowed(req)) return reply(429, { ok: false });
    let body: unknown;
    try { body = JSON.parse(await req.text()); } catch { return reply(400, { ok: false }); }
    if (typeof body !== "object" || body === null || Array.isArray(body)) return reply(400, { ok: false });
    const row: Record<string, unknown> = {};
    for (const [name, [, check]] of Object.entries(fields)) {
      const v = check((body as Record<string, unknown>)[name]);
      if (v !== undefined) row[name] = v;
    }
    if (row.app_version === undefined || row.duration_s === undefined) return reply(400, { ok: false });
    try { await sql`INSERT INTO sessions ${sql(row)}`; } catch (e) { console.error("insert failed", String(e)); return reply(500, { ok: false }); }
    return reply(200, { ok: true });
  },
});
