# Telemetry ingest

`ingest.ts` is the whole server: a Railway Function (Bun) in the Railway project `psfr`, next to a Postgres database.
It accepts `POST /v1/session` with one JSON report per streaming session, keeps only the fields listed in `fields`
(each checked for type and range, everything else dropped), and inserts one row into `sessions`. It creates the table
and adds new columns on start, so adding a field is one line there plus one line in `Sources/PSFR/Telemetry.swift`.

- The app posts to `https://psfr.jeremybosma.nl/api/telemetry/v1/session`; `site/vercel.json` forwards that to the function.
  Only release builds carry that address (`scripts/release.sh` writes it into Info.plist), so a development build sends nothing.
  `PSFR_TELEMETRY_URL` in the environment overrides it for testing.
- The database address exists only as the function's `DATABASE_URL` variable inside Railway (a reference to the
  Postgres service's private network address). It is not in the app, this repository, or the site.
- No address, account, console or installation identifier is stored. The time is kept to the hour. Rate limits
  (30 reports an hour per caller, 20,000 a day in total) are held in memory only.
- To change the server, edit `ingest.ts` and replace the function's source in Railway with it.
