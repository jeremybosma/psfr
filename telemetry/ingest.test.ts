import { afterAll, expect, test } from "bun:test";
import { passThrough } from "../site/download-proxy.js";

const database = Bun.env.TEST_DATABASE_URL;
if (!database || !["127.0.0.1", "localhost"].includes(new URL(database).hostname)
    || new URL(database).pathname !== "/psfr_download_test") {
  throw new Error("TEST_DATABASE_URL must point to the disposable local psfr_download_test database");
}
Bun.env.DATABASE_URL = database;
Bun.env.DOWNLOAD_ENVIRONMENT = "preview";
Bun.env.PORT = "0";
const admin = Bun.env.ADMIN_TOKEN = "a".repeat(32);
const writer = Bun.env.DOWNLOAD_INGEST_TOKEN = "w".repeat(32);
const sql = new Bun.SQL(database);
const { server } = await import("./ingest");
const call = (path: string, init?: RequestInit) => fetch(new URL(path, server.url), init);
const adminHeaders = { authorization: `Bearer ${admin}` };
const writerHeaders = { authorization: `Bearer ${writer}`, "content-type": "application/json" };
const report = async () => (await call("/v1/downloads", { headers: adminHeaders })).json();
const event = (body: object, headers = writerHeaders) => call("/v1/download-start", {
  method: "POST", headers, body: JSON.stringify(body),
});

afterAll(async () => {
  await server.stop(true);
  await sql.close();
});

test("isolated preview requests roll up by UTC day, version and channel; reports stay private", async () => {
  expect((await call("/v1/downloads")).status).toBe(404);
  expect((await call("/v1/downloads", { headers: writerHeaders })).status).toBe(404);
  expect((await call("/v1/export")).status).toBe(404);
  expect((await call("/v1/export", { headers: adminHeaders })).status).toBe(200);
  expect((await report()).totals.mac.total).toBe(0);
  expect((await event({ version: "1.0.0", channel: "app-direct", scope: "production" })).status).toBe(400);
  expect((await event({ version: "1.0.0", channel: "other", scope: "preview" })).status).toBe(400);
  expect((await event({ version: "?", channel: "app-direct", scope: "preview" })).status).toBe(400);
  expect((await event({ version: "1.0.0", channel: "app-direct", scope: "preview" }, { ...writerHeaders, ...adminHeaders })).status).toBe(404);

  const alias = "/download/PSFR.zip", versioned = "/download/PSFR-1.0.0.zip", source = "/download/psfr-source.zip";
  const config = {
    VERCEL_ENV: "preview", PSFR_DOWNLOAD_PREVIEW: "1",
    PSFR_DOWNLOAD_PREVIEW_URL: new URL("/v1/download-start", server.url).href,
    DOWNLOAD_INGEST_TOKEN: writer,
    PSFR_DOWNLOAD_ARTIFACTS: JSON.stringify(Object.fromEntries([alias, versioned, source].map((path) => [path, { version: "1.0.0", bytes: 4096 }]))),
  };
  const tasks: Promise<void>[] = [];
  const check = (path: string, init?: RequestInit) => {
    const response = passThrough(new Request(`https://preview.vercel.app${path}`, init), config, (task) => tasks.push(task));
    expect(response.headers.get("x-middleware-next")).toBe("1");
  };
  check("/appcast.xml");
  check(alias + "/");
  check(alias, { method: "HEAD" });
  check(alias, { headers: { range: "bytes=128-" } });
  check(alias + "?psfr_test=1");
  check(alias);
  check(alias, { headers: { range: "bytes=0-127" } });
  check(versioned, { headers: { "user-agent": "PSFR/1 Sparkle/2.9" } });
  check(versioned);
  check(source);
  await Promise.all(tasks);
  expect(tasks).toHaveLength(5);

  const data = await report();
  expect(data.totals.mac).toEqual({ total: 4, last_7_utc_days: 4, last_30_utc_days: 4 });
  expect(data.totals.source.total).toBe(1);
  expect(data.daily.map((r: { channel: string; starts: number }) => [r.channel, r.starts])).toEqual([
    ["app-direct", 2], ["app-update", 1], ["app-versioned", 1], ["source", 1],
  ]);
  expect(data.daily.every((r: { day: string; version: string }) => r.day === data.first_recorded_day && r.version === "1.0.0")).toBe(true);

  await sql`INSERT INTO download_daily (day, version, channel, starts)
            VALUES ((now() AT TIME ZONE 'UTC')::date - 8, '0.9.0', 'app-direct', 3),
                   ((now() AT TIME ZONE 'UTC')::date - 31, '0.9.0', 'app-direct', 10)`;
  const windowed = await report();
  expect(windowed.totals.mac).toEqual({ total: 17, last_7_utc_days: 4, last_30_utc_days: 7 });
  expect(windowed.by_version).toContainEqual({ artifact: "mac", version: "1.0.0", total: 4, last_7_utc_days: 4, last_30_utc_days: 4 });
  expect(windowed.by_version_channel[0]).toMatchObject({ version: "0.9.0", total: 13, last_7_utc_days: 0, last_30_utc_days: 3 });
  expect((await call("/v1/downloads", { headers: adminHeaders })).headers.get("cache-control")).toBe("no-store");
});

test("a counter write failure doesn't interrupt existing performance telemetry", async () => {
  await sql`ALTER TABLE download_daily RENAME TO download_daily_unavailable`;
  try {
    expect((await event({ version: "1.0.0", channel: "app-direct", scope: "preview" })).status).toBe(503);
    expect((await call("/v1/downloads", { headers: adminHeaders })).status).toBe(503);
    const session = await call("/v1/session", { method: "POST", headers: { "content-type": "application/json" },
      body: JSON.stringify({ app_version: "1.0.0", duration_s: 60 }),
    });
    expect(session.status).toBe(200);
    expect((await (await call("/v1/export", { headers: adminHeaders })).json()).rows).toHaveLength(1);
  } finally {
    await sql`ALTER TABLE download_daily_unavailable RENAME TO download_daily`;
  }
});
