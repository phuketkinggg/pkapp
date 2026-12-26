// Online check in for room guests, saved cards, and card charges (features guest_checkin and card_weekly).
// The guest page (checkin.html?t=<stays.ci_token>), no sign in, the link is the key:
//   POST {mode:'get', t}                       the booking, their details (passport number shown as its last 3 only) and their saved card
//   POST {mode:'save', t, full_name, passport_no, nationality, birth_date, home_address, auto_weekly?}
//   POST {mode:'scan', t, image}               a photo of the passport photo page (data URL, jpeg): kept privately, read by the AI, the details come back to check
//   POST {mode:'card', t}                      a Stripe page to save a card (nothing is charged). The webhook records the card.
// Staff (desk staff and managers):
//   POST {mode:'card', customer_id, back}      the same Stripe page, opened at the desk for a guest or a bike renter
//   POST {mode:'charge', customer_id, amount, note, kind?, rental_id?, stay_id?}   charge the saved card (kind 'rental' for a bike deposit kept, else it pays their bill)
//   POST {mode:'remove', customer_id}          forget the saved card
// The timer (x-sync-token):
//   POST {mode:'weekly'}                       charges what is on the bill of guests with weekly payments on (the day in Settings, Welcome email, normally Friday)
//   POST {mode:'clean'}                        deletes passport photos 30 days after the stay
import { createClient } from "npm:@supabase/supabase-js@2";

const URL_ = Deno.env.get("SUPABASE_URL")!;
const ANON = Deno.env.get("SUPABASE_ANON_KEY")!;
const admin = createClient(URL_, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });
const KEY_MAIN = (Deno.env.get("STRIPE_SECRET_KEY") ?? "").trim();
const KEY_TH = (Deno.env.get("STRIPE_TH_SECRET_KEY") ?? "").trim();
const AI = () => (Deno.env.get("ANTHROPIC_API_KEY") ?? "").trim();
const MODEL = "claude-sonnet-5-5";
const PAGE = "https://phuketkinggg.github.io/pkapp/checkin.html";
const cors = { "Access-Control-Allow-Origin": "*", "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type, x-sync-token", "Access-Control-Allow-Methods": "POST, OPTIONS" };
const json = (b: unknown, s = 200) => new Response(JSON.stringify(b), { status: s, headers: { ...cors, "Content-Type": "application/json" } });
const isId = (s: unknown) => /^[0-9a-f-]{36}$/i.test(String(s ?? ""));
const keyFor = (account: string) => account === "th" ? (KEY_TH || KEY_MAIN) : (KEY_MAIN || KEY_TH);

async function feats(): Promise<Record<string, unknown>> {
  const { data } = await admin.from("app_settings").select("value").eq("key", "features").maybeSingle();
  try { return JSON.parse(data?.value ?? "{}"); } catch { return {}; }
}
// stays are paid to the main Stripe account unless the business turned that off (feature stays_main_stripe), so cards are saved there too
async function account(): Promise<string> {
  if (!KEY_TH) return "main";
  return (await feats()).stays_main_stripe !== false && KEY_MAIN ? "main" : "th";
}

async function stripe(path: string, key: string, p?: URLSearchParams, idem?: string, method = p ? "POST" : "GET") {
  const h: Record<string, string> = { Authorization: `Bearer ${key}`, "Stripe-Version": "2024-06-20" };
  if (p) h["Content-Type"] = "application/x-www-form-urlencoded";
  if (idem) h["Idempotency-Key"] = idem;
  const r = await fetch(`https://api.stripe.com/v1/${path}`, { method, headers: h, body: p });
  const j = await r.json().catch(() => ({}));
  return { ok: r.ok, j };
}

async function staff(req: Request) {
  const user = createClient(URL_, ANON, { global: { headers: { Authorization: req.headers.get("authorization") ?? "" } }, auth: { persistSession: false } });
  const { data } = await user.auth.getUser();
  if (!data?.user) return null;
  const { data: s } = await admin.from("staff").select("id,role").eq("user_id", data.user.id).eq("active", true).maybeSingle();
  if (!s) return null;
  const { data: desk } = await user.rpc("card_info", { p_customer: "00000000-0000-0000-0000-000000000000" });
  return desk ? { id: s.id as string, role: s.role as string } : null;
}

// a Stripe page that saves a card for later, with the guest's agreement shown above the button
async function cardPage(customer: string, back: string, consent: string) {
  const acc = await account(), key = keyFor(acc);
  if (!key) throw new Error("Stripe is not set up yet.");
  const { data: c } = await admin.from("customers").select("id,name,email").eq("id", customer).maybeSingle();
  if (!c) throw new Error("No such guest.");
  // one Stripe customer per guest: reuse the one from an earlier card on the same account
  const { data: old } = await admin.from("saved_cards").select("stripe_customer").eq("customer_id", customer).eq("account", acc).order("created_at", { ascending: false }).limit(1).maybeSingle();
  let sc = old?.stripe_customer as string | undefined;
  if (!sc) {
    const p = new URLSearchParams(); p.set("name", String(c.name ?? "Guest").slice(0, 100));
    if (/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(String(c.email ?? ""))) p.set("email", String(c.email));
    p.set("metadata[customer_id]", customer);
    const r = await stripe("customers", key, p, `cust-${customer}-${acc}`);
    if (!r.ok) throw new Error(r.j?.error?.message ?? "Stripe could not make the customer.");
    sc = r.j.id as string;
  }
  const p = new URLSearchParams();
  p.set("mode", "setup"); p.set("currency", "thb"); p.set("customer", sc!);
  p.set("payment_method_types[0]", "card");
  p.set("success_url", back + (back.includes("?") ? "&" : "?") + "card=1");
  p.set("cancel_url", back + (back.includes("?") ? "&" : "?") + "card=0");
  p.set("custom_text[submit][message]", consent.slice(0, 1200));
  for (const [k, v] of Object.entries({ kind: "card_file", customer_id: customer, account: acc })) { p.set(`metadata[${k}]`, v); p.set(`setup_intent_data[metadata][${k}]`, v); }
  const r = await stripe("checkout/sessions", key, p);
  if (!r.ok) throw new Error(r.j?.error?.message ?? "Stripe could not make the page.");
  return r.j.url as string;
}

// charge the saved card now, without the guest there (they agreed when they saved it)
type Card = { id: string; customer_id: string; account: string; stripe_customer: string; payment_method: string };
async function charge(card: Card, amount: number, fee: number, what: string, email: string | null, extra: Record<string, unknown>, idem: string) {
  const p = new URLSearchParams();
  p.set("amount", String(Math.round((amount + fee) * 100))); p.set("currency", "thb");
  p.set("customer", card.stripe_customer); p.set("payment_method", card.payment_method);
  p.set("off_session", "true"); p.set("confirm", "true");
  p.set("description", what.slice(0, 300));
  if (email && /^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email)) p.set("receipt_email", email);
  p.set("metadata[kind]", "card_charge"); p.set("metadata[customer_id]", card.customer_id); p.set("metadata[amount]", String(amount)); p.set("metadata[fee]", String(fee));
  const r = await stripe("payment_intents", keyFor(card.account), p, idem);
  const pi = r.j?.id ?? r.j?.error?.payment_intent?.id ?? null;
  const ok = r.ok && r.j?.status === "succeeded";
  const error = ok ? null : (r.j?.error?.code === "authentication_required" ? "The bank asked the guest to approve it." : (r.j?.error?.message ?? `Stripe said ${r.j?.status ?? "no"}`));
  const { error: e } = await admin.rpc("card_charge_done", { p: { ...extra, customer_id: card.customer_id, card_id: card.id, amount, fee, ok, error, pi: pi ? `pi:${pi}` : null } });
  return { ok, error: error ?? (e ? `Charged, but not recorded: ${e.message}` : null), pi };
}

// the card fee on a weekly charge follows the stay rule (Settings, Card fee and tax)
async function weeklyFee(amount: number) {
  const { data } = await admin.from("app_settings").select("value").eq("key", "pay_extras").maybeSingle();
  let j: Record<string, unknown> = {}; try { j = JSON.parse(data?.value ?? "{}"); } catch { /* defaults */ }
  if (j.stay_card_fee === false) return 0;
  const n = (v: unknown, d: number) => { const x = Number(v); return v != null && Number.isFinite(x) && x >= 0 ? x : d; };
  const pct = n(j.card_pct, 3), fixed = n(j.card_fixed, 10), under = n(j.card_fixed_under, 2000), over = n(j.online_free_over, 0);
  if (over > 0 && amount > over) return 0;
  return Math.round(amount * pct / 100) + (fixed > 0 && amount < under ? fixed : 0);
}

// the AI reads the passport photo page (the machine readable lines at the bottom first)
async function readPassport(b64: string, type: string) {
  if (!AI()) return { error: "The passport reader is not set up. Type your details below." };
  const slot = await admin.rpc("ai_usage_take", { p_fn: "passport" });
  if (slot.error || !slot.data) return { error: "The passport reader is busy. Type your details below." };
  const prompt = `This is a photo of the photo page of a passport (or a national ID card). Read it, using the two machine readable lines at the bottom when you can see them, and reply with JSON only:
{"full_name": "given names then surname, as printed", "passport_no": "the document number", "nationality": "the country in English, for example United Kingdom", "birth_date": "YYYY-MM-DD", "expiry": "YYYY-MM-DD", "readable": true or false}
If it is not a passport or ID, or you cannot read it, set "readable": false and leave the rest empty. Never guess a number.`;
  const res = await fetch("https://api.anthropic.com/v1/messages", {
    method: "POST", headers: { "x-api-key": AI(), "anthropic-version": "2023-06-01", "content-type": "application/json" },
    body: JSON.stringify({ model: MODEL, max_tokens: 400, messages: [{ role: "user", content: [{ type: "image", source: { type: "base64", media_type: type, data: b64 } }, { type: "text", text: prompt }] }] }),
  });
  const j = await res.json().catch(() => ({}));
  await admin.from("ai_usage").update({ in_tokens: j?.usage?.input_tokens ?? null, out_tokens: j?.usage?.output_tokens ?? null, ok: res.ok }).eq("id", slot.data);
  if (!res.ok) return { error: "The passport could not be read. Type your details below." };
  const out = String((j.content ?? []).filter((c: { type: string }) => c.type === "text").map((c: { text: string }) => c.text).join(""));
  try {
    const o = JSON.parse(out.slice(out.indexOf("{"), out.lastIndexOf("}") + 1));
    if (!o.readable) return { error: "We could not read it. Try again in good light with the whole page in the photo, or type your details below." };
    const d = (x: unknown) => /^\d{4}-\d{2}-\d{2}$/.test(String(x ?? "")) ? String(x) : "";
    return { full_name: String(o.full_name ?? "").slice(0, 120), passport_no: String(o.passport_no ?? "").replace(/[^A-Za-z0-9]/g, "").toUpperCase().slice(0, 20),
      nationality: String(o.nationality ?? "").slice(0, 60), birth_date: d(o.birth_date), expiry: d(o.expiry) };
  } catch { return { error: "We could not read it. Type your details below." }; }
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "Use POST." }, 405);
  const b = await req.json().catch(() => ({}));
  try {
    // ---------- the timer ----------
    if (b.mode === "weekly" || b.mode === "clean") {
      const { data: okTok } = await admin.rpc("sync_token_ok", { p_token: req.headers.get("x-sync-token") ?? "" });
      if (okTok !== true) return json({ error: "Not allowed." }, 401);
      if (b.mode === "clean") {
        const { data } = await admin.rpc("guest_docs_old");
        let n = 0;
        for (const x of (data ?? []) as { customer_id: string; path: string }[]) {
          const { error } = await admin.storage.from("guest-docs").remove([x.path]);
          if (!error) { await admin.rpc("guest_docs_cleared", { p_customer: x.customer_id, p_path: x.path }); n++; }
        }
        return json({ ok: true, deleted: n });
      }
      const { data: w } = await admin.from("app_settings").select("value").eq("key", "welcome_email").maybeSingle();
      let we: Record<string, unknown> = {}; try { we = JSON.parse(w?.value ?? "{}"); } catch { /* defaults */ }
      const want = String(we.ci_weekday ?? "Friday");
      const today = new Date(Date.now() + 7 * 3600e3).toLocaleDateString("en-GB", { weekday: "long", timeZone: "UTC" });
      if (today !== want && b.force !== true) return json({ ok: true, skipped: `charges run on ${want}` });
      const { data: due } = await admin.rpc("card_weekly_due");
      const week = new Date(Date.now() + 7 * 3600e3).toISOString().slice(0, 10);
      const out: unknown[] = [];
      for (const g of (due ?? []) as { customer_id: string; card: Card; name: string; email: string | null; amount: number }[]) {
        if (!(g.amount >= 20)) continue;
        const fee = await weeklyFee(g.amount);
        const r = await charge(g.card, g.amount, fee, `Weekly bill, ${g.name}`, g.email, { kind: "weekly", note: "Weekly bill" }, `weekly-${g.customer_id}-${week}`);
        out.push({ name: g.name, amount: g.amount, fee, ok: r.ok, error: r.error });
      }
      return json({ ok: true, charged: out });
    }

    // ---------- staff ----------
    if (b.customer_id) {
      if (!isId(b.customer_id)) return json({ error: "Choose a guest." });
      const s = await staff(req);
      if (!s) return json({ error: "Only the front desk or a manager can do this." }, 401);
      if (b.mode === "card") {
        const { data: biz } = await admin.rpc("checkin_consent");
        const back = /^https:\/\/(phuketkinggg\.github\.io\/pkapp|app\.phuketking\.com)\//.test(String(b.back ?? "")) ? String(b.back) : PAGE.replace("checkin.html", "");
        return json({ url: await cardPage(b.customer_id, back, String(biz ?? "I authorise the business to save this card and charge it for my bills and for any damage, missing items or unpaid bills, up to their cost.")) });
      }
      const { data: card } = await admin.rpc("card_for", { p_customer: b.customer_id });
      if (b.mode === "remove") {
        const { data: gone } = await admin.rpc("card_removed", { p_customer: b.customer_id });
        if (gone?.payment_method) await stripe(`payment_methods/${gone.payment_method}/detach`, keyFor(gone.account), new URLSearchParams());
        return json({ ok: true });
      }
      if (b.mode === "charge") {
        if (!card) return json({ error: "This guest has no saved card." });
        const amount = Math.round(Number(b.amount));
        if (!(amount >= 20 && amount <= 200000)) return json({ error: "Type an amount from 20 to 200,000 THB." });
        const kind = b.kind === "rental" ? "rental" : "charge";
        if (kind === "rental" && !isId(b.rental_id)) return json({ error: "Choose the rental." });
        const note = String(b.note ?? "").trim().slice(0, 200);
        if (!note) return json({ error: "Say what it is for. The guest sees it on their receipt." });
        const { data: c } = await admin.from("customers").select("name,email").eq("id", b.customer_id).maybeSingle();
        const r = await charge(card as Card, amount, 0, note, c?.email ?? null, { kind, note, rental_id: b.rental_id ?? null, stay_id: isId(b.stay_id) ? b.stay_id : null, by_staff: s.id },
          `${kind}-${b.customer_id}-${amount}-${b.nonce ?? crypto.randomUUID()}`);
        return json(r.ok ? { ok: true } : { error: r.error });
      }
      return json({ error: "Unknown request." });
    }

    // ---------- the guest page ----------
    if (!isId(b.t)) return json({ error: "This link is not right. Ask us for a new one on WhatsApp." });
    if ((await feats()).guest_checkin === false) return json({ error: "Online check in is switched off. We will check you in at the front desk." });
    if (b.mode === "get") {
      const { data, error } = await admin.rpc("checkin_get", { p_token: b.t });
      if (error) return json({ error: error.message });
      return json(data ?? { error: "This link has expired. We will check you in at the front desk." });
    }
    if (b.mode === "save") {
      const p = { full_name: b.full_name, passport_no: b.passport_no, nationality: b.nationality, birth_date: b.birth_date, home_address: b.home_address,
        ...(typeof b.auto_weekly === "boolean" ? { auto_weekly: b.auto_weekly } : {}) };
      const { data, error } = await admin.rpc("checkin_save", { p_token: b.t, p });
      return json(error ? { error: error.message } : data);
    }
    if (b.mode === "scan") {
      const m = /^data:(image\/(jpeg|png|webp));base64,([A-Za-z0-9+/=]+)$/.exec(String(b.image ?? ""));
      if (!m) return json({ error: "Take a photo of your passport photo page." });
      if (m[3].length > 7_000_000) return json({ error: "That photo is too big. Try again." });
      const { data: g } = await admin.rpc("checkin_get", { p_token: b.t });
      if (!g) return json({ error: "This link has expired." });
      const bytes = Uint8Array.from(atob(m[3]), (c) => c.charCodeAt(0));
      const path = `${g.customer_id}/${crypto.randomUUID()}.${m[2] === "png" ? "png" : m[2] === "webp" ? "webp" : "jpg"}`;
      const up = await admin.storage.from("guest-docs").upload(path, bytes, { contentType: m[1], upsert: false });
      if (up.error) return json({ error: "The photo could not be saved. Try again." });
      const { data: old } = await admin.rpc("checkin_photo_set", { p_token: b.t, p_path: path });
      if (old && old !== path) await admin.storage.from("guest-docs").remove([old]);
      return json(await readPassport(m[3], m[1]));
    }
    if (b.mode === "card") {
      const { data: g } = await admin.rpc("checkin_get", { p_token: b.t });
      if (!g) return json({ error: "This link has expired." });
      return json({ url: await cardPage(g.customer_id, `${PAGE}?t=${b.t}`, g.consent) });
    }
    return json({ error: "Unknown request." });
  } catch (e) { return json({ error: (e as Error).message }); }
});
