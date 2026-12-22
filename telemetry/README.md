# Telemetry ingest

`ingest.ts` is the whole server: a Railway Function (Bun) in the Railway project `psfr`. Its data is in the database
`psfr_prod` on the shared Postgres of the Railway project `revyo-software-master` (United States), under a login of the
same name that owns only that database. That Postgres has daily, weekly and monthly backups.
It accepts `POST /v1/session` with one JSON report per streaming session, keeps only the fields listed in `fields`
(each checked for type and range, everything else dropped), and inserts one row into `sessions`. It creates the table
and adds new columns on start, so adding a field is one line there plus one line in `Sources/PSFR/Telemetry.swift`.

- The app posts to `https://psfr.jeremybosma.nl/api/telemetry/v1/session`; `site/vercel.json` forwards that to the function.
  Only release builds carry that address (`scripts/release.sh` writes it into Info.plist), so a development build sends nothing.
  `PSFR_TELEMETRY_URL` in the environment overrides it for testing.
- The database address exists only as the function's `DATABASE_URL` variable inside Railway. It is not in the app, this
  repository, or the site. Private networking does not cross Railway projects, so the function connects through the
  shared Postgres' public proxy, encrypted (`sslmode=require`; the server's certificate is self-signed and not verified).
  The variable is a plain value, not a reference: if the proxy address or the `psfr_prod` password changes, update it by hand.
- A new deployment takes over only after `/health` answers, which it does only once it has reached the database. So a wrong
  `DATABASE_URL` fails the deployment and leaves the running one in place.
- No address, account, console or installation identifier is stored. The time is kept to the hour. Rate limits
  (30 reports an hour per caller, 20,000 a day in total) are held in memory only.
- To change the server, edit `ingest.ts` and replace the function's source in Railway with it.

## Private download counts

The tables are `download_daily`, one row per UTC day, release version, channel and request count, and `sessions`, the
performance reports. Railway's **Data** tab has no documented way to open `psfr_prod`, so use one of these:

- A database app such as TablePlus: copy `DATABASE_URL` from **Railway → psfr → telemetry → Variables** and import it as a
  connection.
- A terminal with Bun, signed in to the Railway CLI. For the reports, replace the query with
  `SELECT * FROM sessions ORDER BY id DESC LIMIT 20`:

```bash
npx @railway/cli run -p 48272d09-863b-4d90-8ff4-b5d9277b76f4 -e production -s telemetry -- \
  bun -e 'console.table(await Bun.sql`SELECT day::text, version, channel, starts FROM download_daily ORDER BY day DESC, version, channel`); process.exit()'
```

The private `/v1/downloads` report gives Mac and source totals separately, for all recorded days and
the last 7 and 30 UTC dates (including today), plus totals by version, version/channel and daily counts.
It uses the existing `ADMIN_TOKEN` in **Railway → telemetry → Variables**, like `/v1/export`.
Run this in Bash and paste the token at the hidden prompt; never put it in a URL:

```bash
(
  read -rs -p 'Railway ADMIN_TOKEN: ' token
  printf '\n' >&2
  printf 'header = "Authorization: Bearer %s"\n' "$token" |
    curl -fsS --config - https://telemetry-production-0a06b883.up.railway.app/v1/downloads |
    python3 -m json.tool
)
```

- `app-direct` is `/download/PSFR.zip`, including website links and direct requests to that alias.
- `app-update` is a versioned app ZIP requested with a user agent that identifies Sparkle.
- `app-versioned` is all other versioned app ZIP requests; it can include unrecognized updater clients.
- `source` is `/download/psfr-source.zip`; it is not included in Mac totals.

These are eligible requests observed before the CDN cache, not unique people, completed transfers or
installs. Browser-cached copies that make no request are invisible. Feed polls, HEAD, known previews,
prefetch, conditional requests, single-byte probes, suffix/continuation/multipart ranges, and marked
smoke tests (`?psfr_test=1` or `PSFR-Smoke-Test` user agent) do not count. A normal GET or eligible
single range beginning at byte zero counts once on that static route. A zero-offset retry or bot
that looks like a normal client can count again; no identifying data is retained to deduplicate it.
The counter does not observe the final transfer status. If the counter is unavailable, Vercel still
serves the ZIP and does not retry the count. There is no backfill.

### Deploy after merge

1. Generate a random, independent bearer token (`openssl rand -hex 32`). Set it as
   `DOWNLOAD_INGEST_TOKEN` on the Railway **telemetry** service and on the Vercel **psfr** project
   for **Production** only. Keep Railway's existing `ADMIN_TOKEN` and `DATABASE_URL`.
2. Replace the Railway Function's source with the merged `telemetry/ingest.ts`. Its additive,
   idempotent migration creates `download_daily`; it does not alter the `sessions` data. Verify
   `/health`, that the private report returns an empty aggregate, and that public reads return 404.
3. From a separate merged checkout containing the **existing** signed ZIPs, run
   `bash scripts/deploy-site.sh --prod --scope jeremybosma`. If testing first with `--skip-domain`,
   promote only the verified production-target deployment. Verify the public appcast and ZIP bytes,
   `206` and cache headers with `?psfr_test=1`, then confirm the first organic count in the private report.

Preview must use a separate token, a separate database and `DOWNLOAD_ENVIRONMENT=preview` on the
preview ingest service. Set `PSFR_DOWNLOAD_PREVIEW=1` and `PSFR_DOWNLOAD_PREVIEW_URL` to that
service's `/v1/download-start` to enable preview recording. Preview cannot write production events
and is inactive by default. For local tests use `npm ci && npm test` in `site/`, then
`TEST_DATABASE_URL=... bun test telemetry/ingest.test.ts` from the root with a fresh local Postgres
database named `psfr_download_test` (the test mutates it).
