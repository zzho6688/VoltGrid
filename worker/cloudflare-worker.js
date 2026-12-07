/**
 * VoltGrid Free Cloud Sync Backend (Cloudflare Workers + KV)
 * Free tier: 100,000 requests/day, zero credit card required.
 *
 * Setup:
 * 1. Create a KV Namespace named `VOLTGRID_KV` and bind it to this Worker as `VOLTGRID_KV`.
 * 2. Set an Environment Variable Secret `API_SECRET` (optional but recommended).
 * 3. Paste the Worker URL (e.g. https://voltgrid-sync.<your-name>.workers.dev) into VoltGrid Settings.
 */

const STATE_KEY = "voltgrid_snapshot_v1";

function mergeDevices(local = [], remote = []) {
  const map = new Map();
  for (const d of local) {
    if (d && d.id) map.set(d.id, d);
  }
  for (const inc of remote) {
    if (!inc || !inc.id) continue;
    const prev = map.get(inc.id);
    if (!prev || new Date(inc.lastUpdated || 0) >= new Date(prev.lastUpdated || 0)) {
      map.set(inc.id, prev ? { ...prev, ...inc } : inc);
    }
  }
  return Array.from(map.values());
}

export default {
  async fetch(request, env) {
    const corsHeaders = {
      "Access-Control-Allow-Origin": "*",
      "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
      "Access-Control-Allow-Headers": "Content-Type, X-VoltGrid-Secret, Authorization",
      "Content-Type": "application/json; charset=utf-8",
    };

    if (request.method === "OPTIONS") {
      return new Response(null, { status: 204, headers: corsHeaders });
    }

    if (env.API_SECRET) {
      const provided =
        request.headers.get("X-VoltGrid-Secret") ||
        (request.headers.get("Authorization") || "").replace(/^Bearer\s+/i, "");
      if (provided !== env.API_SECRET) {
        return new Response(JSON.stringify({ error: "unauthorized" }), {
          status: 401,
          headers: corsHeaders,
        });
      }
    }

    const rawExisting = await env.VOLTGRID_KV.get(STATE_KEY);
    const existing = rawExisting ? JSON.parse(rawExisting) : { version: 1, updatedAt: new Date().toISOString(), devices: [] };

    if (request.method === "GET") {
      return new Response(JSON.stringify(existing), { status: 200, headers: corsHeaders });
    }

    if (request.method === "POST") {
      try {
        const body = await request.json();
        const incoming = Array.isArray(body)
          ? body
          : Array.isArray(body.devices)
          ? body.devices
          : body.id
          ? [body]
          : [];
        const merged = {
          version: 1,
          updatedAt: new Date().toISOString(),
          devices: mergeDevices(existing.devices, incoming),
        };
        await env.VOLTGRID_KV.put(STATE_KEY, JSON.stringify(merged));
        return new Response(JSON.stringify(merged), { status: 200, headers: corsHeaders });
      } catch (err) {
        return new Response(JSON.stringify({ error: String(err) }), {
          status: 400,
          headers: corsHeaders,
        });
      }
    }

    return new Response(JSON.stringify({ error: "method_not_allowed" }), {
      status: 405,
      headers: corsHeaders,
    });
  },
};
