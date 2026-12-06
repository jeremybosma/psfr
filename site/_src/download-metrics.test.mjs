import assert from "node:assert/strict";
import { test } from "node:test";
import { downloadStart, passThrough } from "../download-proxy.js";

const site = "https://psfr.jeremybosma.nl";
const alias = "/download/PSFR.zip";
const release = "/download/PSFR-1.0.0.zip";
const source = "/download/psfr-source.zip";
const artifacts = Object.fromEntries([alias, release, source].map((path) => [path, { version: "1.0.0", bytes: 4096 }]));
const production = {
  VERCEL_ENV: "production",
  DOWNLOAD_INGEST_TOKEN: "x".repeat(32),
  PSFR_DOWNLOAD_ARTIFACTS: JSON.stringify(artifacts),
};
const req = (path, options) => new Request(new URL(path, site), options);
const classify = (path, headers) => downloadStart(req(path, { headers }), artifacts);
const next = (response) => {
  assert.equal(response.headers.get("x-middleware-next"), "1");
  assert.equal(response.headers.get("cache-control"), null);
  assert.equal(response.headers.get("location"), null);
};

test("classifies app alias, explicitly identified updates, other versioned GETs, and source separately", () => {
  for (const [path, headers, channel] of [
    [alias, {}, "app-direct"],
    [release, { "user-agent": "PSFR/1 Sparkle/2.9" }, "app-update"],
    [release, { "user-agent": "PSFR/1 CFNetwork" }, "app-versioned"],
    [source, {}, "source"],
  ]) assert.deepEqual(classify(path, headers), { version: "1.0.0", channel });
});

test("does not count other methods, feed polls, unavailable or redirect paths, or marked tests", () => {
  for (const path of ["/appcast.xml", "/download/PSFR-9.9.9.zip", alias + "/", alias + "?psfr_test=1"]) {
    assert.equal(classify(path), undefined);
  }
  for (const method of ["HEAD", "POST", "OPTIONS"]) assert.equal(downloadStart(req(alias, { method }), artifacts), undefined);
  assert.equal(classify(alias, { "user-agent": "PSFR-Smoke-Test/1" }), undefined);
});

test("ignores known previews, prefetch, conditional checks, probes, and continuation ranges", () => {
  for (const headers of [
    { "user-agent": "facebookexternalhit/1.1" },
    { "user-agent": "Slackbot-LinkExpanding 1.0" },
    { "user-agent": "Discordbot/2.0" },
    { "sec-purpose": "prefetch;prerender" },
    { "purpose": "preview" },
    { "if-none-match": '"etag"' },
    { "if-range": '"etag"', range: "bytes=0-" },
    ...["bytes=0-0", "bytes=1-", "bytes=-20", "bytes=0-127,128-255", "bytes=0-4096", "arbitrary"].map((range) => ({ range })),
  ]) assert.equal(classify(alias, headers), undefined);
  for (const range of ["bytes=0-", "bytes=0-1023"]) assert.equal(classify(alias, { range }).channel, "app-direct");
});

test("sends once for an alias or a redirect destination, without forwarding identifying data", async () => {
  const jobs = [], sent = [];
  const send = async (url, init) => {
    sent.push({ url, init });
    return new Response(null, { status: 200 });
  };
  for (const path of [alias + "/", alias, "/untracked-redirect", release]) {
    next(passThrough(req(path, { headers: { "user-agent": "Safari", referer: site, "x-forwarded-for": "192.0.2.1" } }),
      production, (job) => jobs.push(job), send));
  }
  await Promise.all(jobs);
  assert.equal(sent.length, 2);
  assert.deepEqual(sent.map(({ init }) => JSON.parse(init.body)), [
    { version: "1.0.0", channel: "app-direct", scope: "production" },
    { version: "1.0.0", channel: "app-versioned", scope: "production" },
  ]);
  assert.deepEqual(Object.keys(sent[0].init.headers).sort(), ["authorization", "content-type"]);
  assert.equal(sent[0].init.redirect, "error");
});

test("production off-host, previews, and incomplete configuration don't send to production", () => {
  const unexpected = () => assert.fail("scheduled a download count");
  for (const [url, env] of [
    ["https://psfr-preview.vercel.app" + alias, production],
    [alias, { ...production, VERCEL_ENV: "preview" }],
    [alias, { ...production, DOWNLOAD_INGEST_TOKEN: "" }],
    [alias, { ...production, PSFR_DOWNLOAD_ARTIFACTS: undefined }],
  ]) next(passThrough(req(url), env, unexpected, unexpected));
});

test("passes through before recording finishes; unavailable ingest is not retried", async () => {
  let fail, calls = 0, job;
  const send = () => {
    calls++;
    return new Promise((_, reject) => { fail = reject; });
  };
  next(passThrough(req(alias), production, (task) => { job = task; }, send));
  fail(new Error("connection failed"));
  await job;
  assert.equal(calls, 1);
  next(passThrough(req(alias), { ...production, PSFR_DOWNLOAD_ARTIFACTS: "{" }, assert.fail, assert.fail));
});
