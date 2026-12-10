// YouTube search for the Karaoke Roulette song book.
// The YouTube Data API key lives only in this function's secrets (YT_API_KEY), never in the page.
// Callers must be signed in (the page signs in anonymously); the token is checked against Supabase Auth.

const ALLOWED_ORIGINS = [
  "https://lielgut.github.io",
  "http://localhost:8765",
  "http://127.0.0.1:8765",
];

function cors(origin: string | null) {
  return {
    "Access-Control-Allow-Origin": origin && ALLOWED_ORIGINS.includes(origin) ? origin : ALLOWED_ORIGINS[0],
    "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
    "Access-Control-Allow-Methods": "POST, OPTIONS",
    "Vary": "Origin",
  };
}

Deno.serve(async (req) => {
  const origin = req.headers.get("Origin");
  const headers = { ...cors(origin), "Content-Type": "application/json" };
  const reply = (status: number, body: unknown) => new Response(JSON.stringify(body), { status, headers });

  if (req.method === "OPTIONS") return new Response(null, { headers: cors(origin) });
  if (req.method !== "POST") return reply(405, { error: "method" });
  if (origin && !ALLOWED_ORIGINS.includes(origin)) return reply(403, { error: "origin" });

  // Signed-in check (anonymous users count)
  const auth = req.headers.get("Authorization") ?? "";
  const user = await fetch(`${Deno.env.get("SUPABASE_URL")}/auth/v1/user`, {
    headers: { Authorization: auth, apikey: Deno.env.get("SUPABASE_ANON_KEY") ?? "" },
  }).catch(() => null);
  if (!user?.ok) return reply(401, { error: "auth" });

  const key = Deno.env.get("YT_API_KEY");
  if (!key) return reply(503, { error: "no_key" });

  let q = "", max = 8;
  try {
    const body = await req.json();
    q = String(body.q ?? "").trim().slice(0, 120);
    max = Math.min(Math.max(Number(body.max) || 8, 1), 10);
  } catch { /* fall through */ }
  if (!q) return reply(400, { error: "query" });

  const url = "https://www.googleapis.com/youtube/v3/search?" +
    new URLSearchParams({ part: "snippet", type: "video", maxResults: String(max), q, key });
  const r = await fetch(url).catch(() => null);
  if (!r) return reply(502, { error: "youtube", message: "unreachable" });
  const data = await r.json().catch(() => ({}));
  if (!r.ok) {
    const reasons = (data.error?.errors ?? []).map((e: { reason?: string }) => e.reason).join(" ");
    if (/quota|rateLimit/i.test(reasons)) return reply(429, { error: "quota" });
    return reply(502, { error: "youtube", message: data.error?.message ?? `HTTP ${r.status}` });
  }
  const items = (data.items ?? [])
    .filter((it: any) => it.id?.videoId)
    .map((it: any) => ({ id: it.id.videoId, title: it.snippet?.title ?? "", channel: it.snippet?.channelTitle ?? "" }));
  return reply(200, { items });
});
