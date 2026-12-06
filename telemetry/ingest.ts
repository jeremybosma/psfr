// PSFR telemetry ingest. One anonymous row per streaming session.
// Deployed as a Railway Function (Bun). The database address lives only in this service's environment.
import { createHash, timingSafeEqual } from "node:crypto";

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

const downloadSchema = (async () => {
  try {
    await sql`
      CREATE TABLE IF NOT EXISTS download_daily (
        day date NOT NULL,
        version text NOT NULL,
        channel text NOT NULL CHECK (channel IN ('app-direct', 'app-update', 'app-versioned', 'source')),
        starts bigint NOT NULL CHECK (starts > 0),
        PRIMARY KEY (day, version, channel)
      )
    `;
    return true;
  } catch {
    console.error("download counter migration failed");
    return false;
  }
})();

const downloadVersion = (value: unknown): value is string =>
  typeof value === "string" && value.length <= 40 && /^\d+\.\d+\.\d+(?:[-+][A-Za-z0-9.-]+)?$/.test(value);
const downloadChannel = oneOf("app-direct", "app-update", "app-versioned", "source");

function authorized(req: Request, token: string | undefined): boolean {
  const header = req.headers.get("authorization");
  if (!token || token.length < 32 || !header) return false;
  const hash = (value: string) => createHash("sha256").update(value).digest();
  return timingSafeEqual(hash(header), hash(`Bearer ${token}`));
}

async function downloadReport() {
  const [result] = await sql`
    WITH daily AS (
      SELECT *, (now() AT TIME ZONE 'UTC')::date AS today FROM download_daily
    ), counts AS (
      SELECT
        CASE WHEN channel = 'source' THEN 'source' ELSE 'mac' END AS artifact,
        version, channel,
        GROUPING(version, channel) AS summary,
        sum(starts) AS total,
        coalesce(sum(starts) FILTER (WHERE day >= today - 6), 0) AS last_7_utc_days,
        coalesce(sum(starts) FILTER (WHERE day >= today - 29), 0) AS last_30_utc_days
      FROM daily GROUP BY 1, GROUPING SETS ((version, channel), (version), ())
    )
    SELECT jsonb_build_object(
      'metric', 'eligible_download_requests',
      'time_zone', 'UTC',
      'first_recorded_day', (SELECT min(day) FROM daily),
      'totals', (SELECT jsonb_object_agg(artifact, to_jsonb(t) - 'artifact') FROM (
        SELECT a.artifact, coalesce(c.total, 0) AS total, coalesce(c.last_7_utc_days, 0) AS last_7_utc_days,
          coalesce(c.last_30_utc_days, 0) AS last_30_utc_days
        FROM (VALUES ('mac'), ('source')) AS a(artifact) LEFT JOIN counts c ON c.artifact = a.artifact AND c.summary = 3
      ) t),
      'by_version', coalesce((SELECT jsonb_agg(to_jsonb(c) - 'summary' - 'channel' ORDER BY version, artifact) FROM counts c WHERE summary = 1), '[]'),
      'by_version_channel', coalesce((SELECT jsonb_agg(to_jsonb(c) - 'summary' ORDER BY version, channel) FROM counts c WHERE summary = 0), '[]'),
      'daily', coalesce((SELECT jsonb_agg(to_jsonb(d) - 'today' ORDER BY day DESC, version, channel) FROM daily d), '[]')
    ) AS report
  `;
  return result.report;
}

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

export const server = Bun.serve({
  port: Number(Bun.env.PORT ?? 3000),
  maxRequestBodySize: 8192,
  async fetch(req) {
    const path = new URL(req.url).pathname;
    if (req.method === "GET" && path === "/health") return reply(200, { ok: true });
    // Reading the rows back needs the project's own token, which exists only as this service's ADMIN_TOKEN variable.
    if (req.method === "GET" && path === "/v1/export") {
      if (!authorized(req, Bun.env.ADMIN_TOKEN)) return reply(404, { ok: false });
      return reply(200, { ok: true, rows: await sql`SELECT * FROM sessions ORDER BY id DESC LIMIT 5000` });
    }
    if (req.method === "GET" && path === "/v1/downloads") {
      if (!authorized(req, Bun.env.ADMIN_TOKEN)) return reply(404, { ok: false });
      try {
        if (await downloadSchema) return reply(200, { ok: true, ...await downloadReport() });
      } catch {
        console.error("download counter report failed");
      }
      return reply(503, { ok: false });
    }
    if (req.method === "POST" && path === "/v1/download-start") {
      if (!authorized(req, Bun.env.DOWNLOAD_INGEST_TOKEN)) return reply(404, { ok: false });
      if (req.headers.get("content-type") !== "application/json") return reply(415, { ok: false });
      let event;
      try { event = await req.json(); } catch { return reply(400, { ok: false }); }
      if (!event || !downloadVersion(event.version) || !downloadChannel(event.channel)
          || event.scope !== (Bun.env.DOWNLOAD_ENVIRONMENT ?? "production")) return reply(400, { ok: false });
      try {
        if (await downloadSchema) {
          await sql`
            INSERT INTO download_daily (day, version, channel, starts)
            VALUES ((now() AT TIME ZONE 'UTC')::date, ${event.version}, ${event.channel}, 1)
            ON CONFLICT (day, version, channel) DO UPDATE SET starts = download_daily.starts + 1
          `;
          return reply(200, { ok: true });
        }
      } catch {
        console.error("download counter write failed");
      }
      return reply(503, { ok: false });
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
