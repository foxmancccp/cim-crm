// CIM Nexus — "ingest" Edge Function
// Receives sync batches from Novara, CIM Online and the college website cim.ac, and hands them to crm.ingest().
// Auth: header x-crm-secret must equal the CRM_INGEST_SECRET function secret.
// Deploy with "Verify JWT" OFF (the platforms call it with the shared secret, not a Supabase JWT).
import postgres from "npm:postgres@3.4.5";

const SECRET = Deno.env.get("CRM_INGEST_SECRET") ?? "";
const sql = postgres(Deno.env.get("SUPABASE_DB_URL")!, { max: 1, prepare: false });
const PLATFORMS = new Set(["novara", "cim_online", "cim_site"]);   // cim_site needs db/0013 + 0014 first
const MAX_BYTES = 2_000_000;

const json = (o: unknown, status = 200) =>
  new Response(JSON.stringify(o), { status, headers: { "content-type": "application/json" } });

async function same(a: string, b: string): Promise<boolean> {
  const enc = new TextEncoder();
  const [x, y] = await Promise.all([a, b].map((s) => crypto.subtle.digest("SHA-256", enc.encode(s))));
  const u = new Uint8Array(x), v = new Uint8Array(y);
  let d = 0;
  for (let i = 0; i < u.length; i++) d |= u[i] ^ v[i];
  return d === 0;
}

Deno.serve(async (req) => {
  if (req.method !== "POST") return json({ ok: false, error: "method" }, 405);
  if (SECRET.length < 32) return json({ ok: false, error: "not-configured" }, 503);
  if (!(await same(req.headers.get("x-crm-secret") ?? "", SECRET))) return json({ ok: false, error: "auth" }, 401);

  const raw = await req.text();
  if (raw.length > MAX_BYTES) return json({ ok: false, error: "too-large" }, 413);
  let body: Record<string, unknown>;
  try { body = JSON.parse(raw); } catch { return json({ ok: false, error: "json" }, 400); }
  if (!PLATFORMS.has(String(body.platform))) return json({ ok: false, error: "platform" }, 400);

  try {
    const [row] = await sql`select crm.ingest(${JSON.stringify(body)}::jsonb) as r`;
    return json({ ok: true, counts: row.r });
  } catch (e) {
    console.error("ingest failed", e);
    return json({ ok: false, error: "ingest" }, 500);
  }
});
