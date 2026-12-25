import worker from "../donasi-qris/worker.js";
const store = {};
const env = { WEBHOOK_KEY: "wk123", FEED_KEY: "fk456", DONASI: {
  async get(k, t) { return store[k] ? JSON.parse(store[k]) : null; },
  async put(k, v) { store[k] = v; } } };
const saweria = { version: "2022.01", created_at: "2026-12-25T10:00:00+07:00", id: "abc-1", type: "donation",
  amount_raw: 20000, cut: 1000, donator_name: "Budi", donator_email: "budi@example.com", donator_is_user: false, message: "Semangat!" };
const post = (key, body) => worker.fetch(new Request(`https://x.dev/webhook?key=${key}`, { method: "POST", body: JSON.stringify(body) }), env);
const get = (key) => worker.fetch(new Request(`https://x.dev/feed?key=${key}`), env);
const assert = (c, m) => { if (!c) { console.log("FAIL", m); process.exitCode = 1; } };
assert((await post("salah", saweria)).status === 403, "kunci salah ditolak");
assert(await (await post("wk123", saweria)).text() === "ok", "donasi diterima");
assert(await (await post("wk123", saweria)).text() === "duplicate", "duplikat diabaikan");
await post("wk123", { ...saweria, id: "abc-2", amount_raw: 50000, donator_name: "budi" });
await post("wk123", { ...saweria, id: "abc-3", amount_raw: 10000, donator_name: "Sari" });
assert((await get("salah")).status === 403, "feed kunci salah ditolak");
const feed = await (await get("fk456")).json();
assert(feed.total === 80000, "total " + feed.total);
assert(feed.top[0].amount === 70000 && feed.top[0].name === "budi", "top digabung per nama");
assert(feed.recent[0].id === "abc-3", "recent terbaru dulu");
assert(!store.state.includes("example.com"), "email tidak disimpan");
console.log(JSON.stringify(feed));
console.log(process.exitCode ? "GAGAL" : "SEMUA TES LULUS");
