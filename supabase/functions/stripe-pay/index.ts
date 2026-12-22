// Makes a Stripe Checkout page for something a customer owes. The database works out the amount; the phone never sets it.
import { createClient } from "npm:@supabase/supabase-js@2";

// Thai baht payments go to the Thai Stripe account once its key is set (STRIPE_TH_SECRET_KEY), so no currency is lost. Until then, the main account.
const KEY_MAIN = (Deno.env.get("STRIPE_SECRET_KEY") ?? "").trim();
const KEY_TH = (Deno.env.get("STRIPE_TH_SECRET_KEY") ?? "").trim();
const KEY = KEY_TH || KEY_MAIN;

// customers paying by card pay the card fee (Settings, Card fee and tax, normally 3% + 10 THB, the 10 THB only under 2,000 THB), shown as its own line on the Stripe page.
// No fee above the online limit (online_free_over), and none on stays when stay_card_fee is false.
type CardRule = { pct: number; fixed: number; under: number; over: number; stays: boolean };
// the fee is a percent plus a fixed amount; above "under" baht the fixed part is not charged (we cover it)
async function cardRule(): Promise<CardRule> {
  const { data } = await admin.from("app_settings").select("value").eq("key", "pay_extras").maybeSingle();
  let j: Record<string, unknown> = {}; try { j = JSON.parse(data?.value ?? "{}"); } catch { /* defaults */ }
  const n = (v: unknown, d: number, max: number) => { const x = Number(v); return v != null && Number.isFinite(x) && x >= 0 && x <= max ? x : d; };
  // over: no card fee online above this amount (0: always a fee). stays: false means never a card fee on a stay
  return { pct: n(j.card_pct, 3, 20), fixed: n(j.card_fixed, 10, 1000), under: n(j.card_fixed_under, 2000, 10000000), over: n(j.online_free_over, 0, 10000000), stays: j.stay_card_fee !== false };
}
const cardFee = (amount: number, r: CardRule, stay = false) => amount > 0 && !(stay && !r.stays) && !(r.over > 0 && amount > r.over) ? Math.round(amount * r.pct / 100) + (r.fixed > 0 && amount < r.under ? r.fixed : 0) : 0;
const cardLabel = (amount: number, r: CardRule) => `Card fee (${r.pct}%${r.fixed > 0 && amount < r.under ? ` + ${r.fixed} THB` : ""})`;
const URL_ = Deno.env.get("SUPABASE_URL")!;
const ANON = Deno.env.get("SUPABASE_ANON_KEY")!;
const admin = createClient(URL_, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });
const APP = "https://phuketkinggg.github.io/pkapp/";
const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type, x-sync-token",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (b: unknown, s = 200) => new Response(JSON.stringify(b), { status: s, headers: { ...cors, "Content-Type": "application/json" } });

function backUrl(u: unknown): string {
  try {
    const x = new URL(String(u ?? ""));
    if (x.origin === "https://phuketkinggg.github.io" && x.pathname.startsWith("/pkapp")) return x.origin + x.pathname;
    if (x.origin === "https://app.phuketking.com") return x.origin + x.pathname;
  } catch { /* fall through */ }
  return APP;
}

// Feature stays_main_stripe (on unless the business turns it off in Settings, Features): stay and room payments by card go to the main
// Stripe account (the old account, settles in pounds), not the Thai baht one. PromptPay QR can only use the Thai account.
async function staysToMain(): Promise<boolean> {
  try { const { data } = await admin.from("app_settings").select("value").eq("key", "features").maybeSingle(); return JSON.parse(data?.value ?? "{}").stays_main_stripe !== false; }
  catch { return true; }
}
async function session(amount: number, what: string, meta: Record<string, string>, email: string | null, back: string, promptpay: boolean, fee = 0, label = "Card fee", key = KEY) {
  const p = new URLSearchParams();
  p.set("mode", "payment");
  p.set("success_url", back + "?paid=1");
  p.set("cancel_url", back + "?paid=0");
  p.set("line_items[0][quantity]", "1");
  p.set("line_items[0][price_data][currency]", "thb");
  p.set("line_items[0][price_data][unit_amount]", String(Math.round(amount * 100)));
  p.set("line_items[0][price_data][product_data][name]", what.slice(0, 120));
  if (fee > 0) { p.set("line_items[1][quantity]", "1"); p.set("line_items[1][price_data][currency]", "thb"); p.set("line_items[1][price_data][unit_amount]", String(Math.round(fee * 100))); p.set("line_items[1][price_data][product_data][name]", label); }
  p.set("payment_method_types[0]", "card");
  if (promptpay && !(fee > 0)) p.set("payment_method_types[1]", "promptpay");
  if (email && /^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email)) p.set("customer_email", email);
  for (const [k, v] of Object.entries(meta)) { p.set(`metadata[${k}]`, v); p.set(`payment_intent_data[metadata][${k}]`, v); }
  const r = await fetch("https://api.stripe.com/v1/checkout/sessions", {
    method: "POST",
    headers: { Authorization: `Bearer ${key}`, "Content-Type": "application/x-www-form-urlencoded", "Stripe-Version": "2024-06-20" },
    body: p,
  });
  const j = await r.json();
  if (!r.ok) throw new Error(j?.error?.message ?? `Stripe said ${r.status}`);
  return j;
}
async function make(amount: number, what: string, meta: Record<string, string>, email: string | null, back: string, fee = 0, label = "Card fee", key = KEY) {
  if (fee > 0) return { s: await session(amount, what, meta, email, back, false, fee, label, key), promptpay: false };
  try { return { s: await session(amount, what, meta, email, back, true, 0, label, key), promptpay: true }; }
  catch (e) {
    if (!/promptpay|payment method/i.test(String((e as Error).message))) throw e;
    return { s: await session(amount, what, meta, email, back, false, 0, label, key), promptpay: false };
  }
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (!KEY) return json({ error: "Stripe is not set up yet (STRIPE_SECRET_KEY is missing)." });
  const body = await req.json().catch(() => ({}));
  try {
    // a quick check from the database job: can we make a page at all
    if (body.mode === "ping") {
      const { data } = await admin.rpc("sync_token_ok", { p_token: req.headers.get("x-sync-token") ?? "" });
      if (data !== true) return json({ error: "Not allowed." }, 401);
      const m = await make(20, "Test, not charged", { kind: "test", id: "test", amount: "20" }, null, APP);
      return json({ ok: true, promptpay: m.promptpay, livemode: m.s.livemode, account: KEY_TH ? "thai" : "main", currency_default: m.s.currency });
    }
    const auth = req.headers.get("authorization") ?? "";
    const user = createClient(URL_, ANON, { global: { headers: { Authorization: auth } }, auth: { persistSession: false } });
    const { data: q, error } = await user.rpc("stripe_quote", { p_kind: String(body.kind ?? ""), p_id: body.id ? String(body.id) : null });
    if (error) return json({ error: error.message });
    let amount = Number(q.amount);
    // staff can make a link for part of what is owed (a part payment); a customer always pays the whole amount
    const part = Math.round(Number(body.amount ?? 0));
    if (!(amount >= 20)) return json({ error: "Card payments need at least 20 THB." });
    // a customer paying for themselves (member app), or anyone on the kiosk, pays the card fee; staff making a link choose (fee: true adds it)
    const { data: who } = await admin.auth.getUser(auth.replace(/^Bearer\s+/i, ""));
    const { data: st } = who?.user ? await admin.from("staff").select("id").eq("user_id", who.user.id).eq("active", true).maybeSingle() : { data: null };
    if (st && part >= 20 && part < amount) amount = part;
    const rule = (!st || body.kiosk === true || body.fee === true) ? await cardRule() : null, fee = rule ? cardFee(amount, rule, body.kind === "stay") : 0;
    const m = await make(amount, String(q.what ?? "Phuket King"), { kind: String(body.kind), id: String(body.kind === "customer" ? q.customer_id : body.id), amount: String(amount), fee: String(fee) }, q.email ?? null, backUrl(body.back), fee, rule ? cardLabel(amount, rule) : "Card fee",
      body.kind === "stay" && KEY_MAIN && await staysToMain() ? KEY_MAIN : KEY);
    return json({ url: m.s.url, amount, fee, total: amount + fee, promptpay: m.promptpay });
  } catch (e) {
    return json({ error: `Stripe: ${(e as Error).message}` });
  }
});
