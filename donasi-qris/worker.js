/**
 * Relay donasi QRIS (Saweria) -> Roblox.  Jalankan gratis di Cloudflare Workers.
 *
 *   POST /webhook?key=WEBHOOK_KEY   <- dipanggil Saweria setiap ada donasi
 *   GET  /feed?key=FEED_KEY         <- dipanggil server Roblox (HttpService)
 *
 * Butuh: KV namespace dengan binding "DONASI", serta variabel rahasia
 * WEBHOOK_KEY dan FEED_KEY (teks acak panjang, berbeda satu sama lain).
 * Email donatur TIDAK disimpan.
 */

function safeEqual(a, b) {
  a = String(a || "");
  b = String(b || "");
  if (!b || a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return diff === 0;
}

// Format Saweria; field Trakteer/umum dicoba sebagai cadangan.
function normalize(body) {
  const amount = Number(body.amount_raw ?? body.price ?? body.amount ?? 0);
  const time = Date.parse(body.created_at);
  return {
    id: String(body.id ?? body.transaction_id ?? crypto.randomUUID()),
    name: String(body.donator_name ?? body.supporter_name ?? body.name ?? "Anonim").trim().slice(0, 40) || "Anonim",
    amount: Math.floor(amount),
    message: String(body.message ?? body.supporter_message ?? "").slice(0, 200),
    time: Number.isFinite(time) ? time : Date.now(),
  };
}

function applyDonation(state, d) {
  state = state || { total: 0, top: {}, recent: [] };
  if (state.recent.some((r) => r.id === d.id)) return { state, added: false };
  state.total += d.amount;
  const k = d.name.toLowerCase();
  const t = state.top[k] || { name: d.name, amount: 0 };
  t.amount += d.amount;
  t.name = d.name;
  state.top[k] = t;
  state.recent.unshift(d);
  state.recent = state.recent.slice(0, 30);
  state.top = Object.fromEntries(
    Object.entries(state.top).sort((a, b) => b[1].amount - a[1].amount).slice(0, 200)
  );
  return { state, added: true };
}

function feedOf(state, topN = 10) {
  state = state || { total: 0, top: {}, recent: [] };
  const top = Object.values(state.top).sort((a, b) => b.amount - a.amount).slice(0, topN);
  return { total: state.total, top, recent: state.recent };
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    const key = url.searchParams.get("key");

    if (url.pathname === "/webhook" && request.method === "POST") {
      if (!safeEqual(key, env.WEBHOOK_KEY)) return new Response("forbidden", { status: 403 });
      let body;
      try {
        body = await request.json();
      } catch {
        return new Response("bad json", { status: 400 });
      }
      if (body.type && body.type !== "donation") return new Response("ignored");
      const d = normalize(body);
      if (!(d.amount > 0)) return new Response("no amount", { status: 400 });
      const current = await env.DONASI.get("state", "json");
      const { state, added } = applyDonation(current, d);
      if (added) await env.DONASI.put("state", JSON.stringify(state));
      return new Response(added ? "ok" : "duplicate");
    }

    if (url.pathname === "/feed" && request.method === "GET") {
      if (!safeEqual(key, env.FEED_KEY)) return new Response("forbidden", { status: 403 });
      const state = await env.DONASI.get("state", "json");
      return Response.json(feedOf(state), { headers: { "Cache-Control": "no-store" } });
    }

    return new Response("Relay donasi aktif.");
  },
};
