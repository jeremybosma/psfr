import { next, waitUntil } from "@vercel/functions";

const productionHosts = new Set(["psfr.jeremybosma.nl", "psfr.app", "psfr-delta.vercel.app", "psfr-jeremybosma.vercel.app"]);
const railway = "https://telemetry-production-0a06b883.up.railway.app/v1/download-start";
const automated = /bot|crawl|spider|slurp|preview|unfurl|facebookexternalhit|facebot|skypeuripreview|slack-imgproxy|whatsapp|telegram|headlesschrome|psfr-smoke-test/i;

export function downloadStart(req, artifacts) {
  if (req.method !== "GET") return;
  const url = new URL(req.url);
  if (!Object.hasOwn(artifacts, url.pathname) || url.searchParams.has("psfr_test")) return;
  const { headers } = req;
  const ua = headers.get("user-agent") ?? "";
  if (automated.test(ua) || ["purpose", "sec-purpose", "x-purpose", "x-moz"].some((h) => /prefetch|prerender|preview/i.test(headers.get(h) ?? ""))) return;
  if (["if-none-match", "if-modified-since", "if-match", "if-unmodified-since", "if-range"].some((h) => headers.has(h))) return;

  const { version, bytes } = artifacts[url.pathname];
  const range = headers.get("range");
  if (range !== null) {
    const start = /^bytes=0-(\d*)$/i.exec(range);
    if (!start || (start[1] && (Number(start[1]) < 1 || Number(start[1]) >= bytes))) return;
  }
  const channel = url.pathname === "/download/psfr-source.zip" ? "source"
    : url.pathname === "/download/PSFR.zip" ? "app-direct"
    : /\bSparkle\b/i.test(ua) ? "app-update" : "app-versioned";
  return { version, channel };
}

export function passThrough(req, env, defer, send = fetch) {
  try {
    const scope = env.VERCEL_ENV;
    const production = scope === "production" && productionHosts.has(new URL(req.url).hostname);
    const preview = scope === "preview" && env.PSFR_DOWNLOAD_PREVIEW === "1";
    const endpoint = production ? railway : preview ? env.PSFR_DOWNLOAD_PREVIEW_URL : undefined;
    const token = env.DOWNLOAD_INGEST_TOKEN;
    if (endpoint && token && token.length >= 32 && env.PSFR_DOWNLOAD_ARTIFACTS) {
      const event = downloadStart(req, JSON.parse(env.PSFR_DOWNLOAD_ARTIFACTS));
      if (event) {
        defer((async () => {
          try {
            const result = await send(endpoint, {
              method: "POST",
              headers: { "authorization": `Bearer ${token}`, "content-type": "application/json" },
              body: JSON.stringify({ ...event, scope }),
              redirect: "error",
              signal: AbortSignal.timeout(2000),
            });
            if (!result.ok) console.warn("PSFR download counter rejected a request", result.status);
          } catch {
            console.warn("PSFR download counter unavailable");
          }
        })());
      }
    }
  } catch {
    console.warn("PSFR download counter configuration invalid");
  }
  return next();
}

export default function proxy(req) {
  return passThrough(req, process.env, waitUntil);
}
