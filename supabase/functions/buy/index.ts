// Buy a training package or an online course on the website, paid by card or PromptPay QR through Stripe. No sign in.
// order:  checks the package and price in the database (the page never sets the price), then makes the Stripe page
// pp:     PromptPay straight to the gym bank account: returns the gym QR; the buyer taps I have paid (claim) and the desk confirms
// recovery: privates can add spa ({package_id, qty}), priced in the database
// addons: privates can add the business's chosen add-ons ([{package_id, qty}]: water, hand wraps, lunch, recovery), priced in the database
// course_addon: the online course on offer, added to a package (Courses, Offer with packages), priced in the database
// people, coaches: privates for more people and coaches, priced in the database from the package's group prices
// private: privates can book the first session in the same go ({coach, date, time, any, alt_date, alt_time}), a request until confirmed
// status: after paying, the page asks if the payment went through (package name and start date only)
// ticket: tickets to an outside event (event_tickets.sql); ticket_status: after paying, did it go through
// mealplan: pay for a meal plan order (meal_pay.sql) by card through Stripe, or by PromptPay QR (pay: "pp"); mealplan_claim: I have paid by QR; mealplan_status
// When Stripe confirms (stripe-webhook), the database finds or adds the customer and adds the paid package.
import { createClient } from "npm:@supabase/supabase-js@2";

const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });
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
const PAGE = "https://new.phuketking.com/prices";
const cors = { "Access-Control-Allow-Origin": "*", "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type", "Access-Control-Allow-Methods": "POST, OPTIONS" };
const json = (b: unknown, s = 200) => new Response(JSON.stringify(b), { status: s, headers: { ...cors, "Content-Type": "application/json" } });
const isId = (x: unknown) => typeof x === "string" && /^[0-9a-f-]{36}$/i.test(x);

function backUrl(u: unknown): string {
  try {
    const x = new URL(String(u ?? ""));
    const c = x.searchParams.get("c"), keep = c && /^[a-z0-9-]{1,80}$/.test(c) ? "?c=" + c : "";
    if (x.origin === "https://phuketkinggg.github.io" && x.pathname.startsWith("/pkapp")) return x.origin + x.pathname + keep;
    if (x.origin === "https://pangeaphuket.com" && /^\/(food|meals|meal-plans)\/?$/.test(x.pathname)) return x.origin + x.pathname;
    if (["https://phuketking.com", "https://www.phuketking.com", "https://new.phuketking.com", "https://test.phuketking.com", "https://app.phuketking.com", "https://phuketking-site.pages.dev"].includes(x.origin)) return x.origin + x.pathname + keep;
  } catch { /* fall through */ }
  return PAGE;
}
async function session(o: { id: string; amount: number; what: string; email: string; fee?: number; label?: string; kind?: string }, back: string, promptpay: boolean) {
  const p = new URLSearchParams();
  p.set("mode", "payment");
  const j0 = back.includes("?") ? "&" : "?";
  p.set("success_url", back + j0 + "paid=1&ref=" + o.id);
  p.set("cancel_url", back + j0 + "paid=0&ref=" + o.id);
  p.set("line_items[0][quantity]", "1");
  p.set("line_items[0][price_data][currency]", "thb");
  p.set("line_items[0][price_data][unit_amount]", String(Math.round(o.amount * 100)));
  p.set("line_items[0][price_data][product_data][name]", (o.kind === "mealplan" ? o.what : "Phuket King: " + o.what).slice(0, 120));
  if (o.fee) { p.set("line_items[1][quantity]", "1"); p.set("line_items[1][price_data][currency]", "thb"); p.set("line_items[1][price_data][unit_amount]", String(Math.round(o.fee * 100))); p.set("line_items[1][price_data][product_data][name]", o.label ?? "Card fee"); }
  p.set("payment_method_types[0]", "card");
  if (promptpay && !o.fee) p.set("payment_method_types[1]", "promptpay");
  if (/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(o.email ?? "")) p.set("customer_email", o.email);
  for (const [k, v] of Object.entries({ kind: o.kind ?? "webpkg", id: o.id, amount: String(o.amount), fee: String(o.fee ?? 0) })) { p.set(`metadata[${k}]`, v); p.set(`payment_intent_data[metadata][${k}]`, v); }
  const r = await fetch("https://api.stripe.com/v1/checkout/sessions", {
    method: "POST", headers: { Authorization: `Bearer ${KEY}`, "Content-Type": "application/x-www-form-urlencoded", "Stripe-Version": "2024-06-20" }, body: p,
  });
  const j = await r.json();
  if (!r.ok) throw new Error(j?.error?.message ?? `Stripe said ${r.status}`);
  return j.url as string;
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "Use POST." }, 405);
  const b = await req.json().catch(() => ({}));
  try {
    if (b.mode === "order") {
      const pp = b.pay === "pp";
      if (!pp && !KEY) return json({ error: "Card payment is not set up yet. Choose PromptPay or WhatsApp us." });
      if (!isId(b.package_id) && !isId(b.course_id)) return json({ error: "Choose a package." });
      const { data, error } = await admin.rpc("web_pkg_order", { p: { package_id: isId(b.package_id) ? b.package_id : null, course_id: isId(b.course_id) ? b.course_id : null, name: String(b.name ?? "").slice(0, 80), email: String(b.email ?? "").slice(0, 120),
        phone: String(b.phone ?? "").slice(0, 30), qty: Math.min(Math.max(Math.round(Number(b.qty) || 1), 1), 10), people: Math.min(Math.max(Math.round(Number(b.people) || 1), 1), 20), coaches: Math.min(Math.max(Math.round(Number(b.coaches) || 1), 1), 10), start_on: String(b.start_on ?? "").slice(0, 10), note: String(b.note ?? "").slice(0, 300),
        ...(b.private && typeof b.private === "object" ? { private: b.private } : {}),
        ...(isId(b.course_addon) ? { course_addon: b.course_addon } : {}),
        ...(b.recovery && typeof b.recovery === "object" ? { recovery: { package_id: String(b.recovery.package_id ?? "").slice(0, 40), qty: Math.round(Number(b.recovery.qty) || 1) } } : {}),
        ...(Array.isArray(b.addons) && b.addons.length ? { addons: b.addons.slice(0, 12).map((x: { package_id?: unknown; qty?: unknown }) => ({ package_id: String(x?.package_id ?? "").slice(0, 40), qty: Math.round(Number(x?.qty) || 1) })) } : {}) } });
      if (error) return json({ error: error.message });
      const o = data as { id: string; amount: number; what: string; email: string };
      // a gift: once paid, a voucher with its own number is emailed instead of the package going on the buyer (gift_vouchers.sql)
      if (b.gift && typeof b.gift === "object") {
        const { error: ge } = await admin.rpc("web_pkg_gift", { p_order: o.id, p_gift: { to_name: String(b.gift.to_name ?? "").slice(0, 80), to_email: String(b.gift.to_email ?? "").slice(0, 120), message: String(b.gift.message ?? "").slice(0, 300) } });
        if (ge) return json({ error: ge.message });
        o.what = "Gift voucher: " + o.what;
      }
      // a referral link (?ref=code, kept 60 days by the website): the package earns the affiliate their share once paid
      if (b.ref && /^[a-z0-9-]{2,30}$/i.test(String(b.ref))) await admin.rpc("affiliate_tag_order", { p_order: o.id, p_code: String(b.ref), p_at: isNaN(Date.parse(String(b.ref_at ?? ""))) ? null : new Date(String(b.ref_at)).toISOString() });
      if (pp) {
        const { data: acc } = await admin.rpc("web_pkg_promptpay");
        if (!acc?.payload) return json({ error: "PromptPay is not set up yet. Choose card, or WhatsApp us." });
        return json({ id: o.id, amount: o.amount, what: o.what, pp: acc });
      }
      const back = backUrl(b.back);
      const rule = await cardRule(); Object.assign(o, { label: cardLabel(o.amount, rule), fee: cardFee(o.amount, rule) });
      let url: string, qr = true;
      try { url = await session(o, back, true); }
      catch (e) {
        if (!/promptpay|payment method/i.test(String((e as Error).message))) throw e;
        url = await session(o, back, false); qr = false;
      }
      return json({ url, qr, fee: (o as { fee?: number }).fee ?? 0 });
    }
    // a rental from the website (rentals_web.sql): held 30 minutes while they pay by card or PromptPay through Stripe
    if (b.mode === "rent") {
      if (!KEY) return json({ error: "Card payment is not set up yet. WhatsApp us to book." });
      if (!isId(b.item_id)) return json({ error: "Choose a vehicle." });
      const { data, error } = await admin.rpc("rental_web_order", { p: { item_id: b.item_id, from: String(b.from ?? "").slice(0, 10), to: String(b.to ?? "").slice(0, 10),
        name: String(b.name ?? "").slice(0, 80), email: String(b.email ?? "").slice(0, 120), phone: String(b.phone ?? "").slice(0, 30), note: String(b.note ?? "").slice(0, 300) } });
      if (error) return json({ error: error.message });
      const o = data as { id: string; amount: number; what: string; email: string; fee?: number; label?: string; kind?: string };
      o.kind = "rental"; o.what = "Rental: " + o.what;
      const back = backUrl(b.back);
      const rule = await cardRule(); Object.assign(o, { label: cardLabel(o.amount, rule), fee: cardFee(o.amount, rule) });
      let url: string;
      try { url = await session(o, back, true); }
      catch (e) { if (!/promptpay|payment method/i.test(String((e as Error).message))) throw e; url = await session(o, back, false); }
      return json({ url, id: o.id, fee: o.fee ?? 0 });
    }
    // event tickets from the website (event_tickets.sql, feature tickets): paid by card or PromptPay through Stripe, then the desk reserves the seats
    if (b.mode === "ticket") {
      if (!KEY) return json({ error: "Card payment is not set up yet. WhatsApp us to book." });
      if (!isId(b.event_id)) return json({ error: "Choose an event." });
      const { data, error } = await admin.rpc("ticket_web_order", { p: { event_id: b.event_id, type: String(b.type ?? "").slice(0, 80), date: String(b.date ?? "").slice(0, 10),
        qty: String(Math.min(Math.max(Math.round(Number(b.qty) || 1), 1), 50)), name: String(b.name ?? "").slice(0, 80), email: String(b.email ?? "").slice(0, 120),
        phone: String(b.phone ?? "").slice(0, 30), note: String(b.note ?? "").slice(0, 300) } });
      if (error) return json({ error: error.message });
      const o = data as { id: string; amount: number; what: string; email: string; fee?: number; label?: string; kind?: string };
      o.kind = "ticket"; o.what = "Tickets: " + o.what;
      const back = backUrl(b.back);
      const rule = await cardRule(); Object.assign(o, { label: cardLabel(o.amount, rule), fee: cardFee(o.amount, rule) });
      let url: string;
      try { url = await session(o, back, true); }
      catch (e) { if (!/promptpay|payment method/i.test(String((e as Error).message))) throw e; url = await session(o, back, false); }
      return json({ url, id: o.id, fee: o.fee ?? 0 });
    }
    // a meal plan order from the meal plans website (meal_pay.sql): the amount is the order's total in the database
    if (b.mode === "mealplan") {
      if (!isId(b.ref)) return json({ error: "No order." });
      const { data, error } = await admin.rpc("mp_pay_start", { p_id: b.ref });
      if (error) return json({ error: error.message });
      const o = data as { id: string; amount: number; what: string; email: string; fee?: number; label?: string; kind?: string; delivery_known?: boolean };
      if (b.pay === "pp") {
        const { data: acc } = await admin.rpc("web_pkg_promptpay");
        if (!acc?.payload) return json({ error: "Thai QR is not set up yet. Pay by card, or WhatsApp us." });
        return json({ id: o.id, amount: o.amount, what: o.what, pp: acc });
      }
      if (!KEY) return json({ error: "Card payment is not set up yet. Pay by Thai QR, or WhatsApp us." });
      o.kind = "mealplan";
      const back = backUrl(b.back);
      const rule = await cardRule(); Object.assign(o, { label: cardLabel(o.amount, rule), fee: cardFee(o.amount, rule) });
      let url: string;
      try { url = await session(o, back, true); }
      catch (e) { if (!/promptpay|payment method/i.test(String((e as Error).message))) throw e; url = await session(o, back, false); }
      return json({ url, id: o.id, fee: o.fee ?? 0 });
    }
    if (b.mode === "mealplan_claim") {
      if (!isId(b.ref)) return json({ error: "No order." });
      const { data, error } = await admin.rpc("mp_pay_claim", { p_id: b.ref });
      if (error) return json({ error: error.message });
      return json(data);
    }
    if (b.mode === "mealplan_status") {
      if (!isId(b.ref)) return json({ error: "No order." });
      const { data } = await admin.rpc("mp_pay_status", { p_id: b.ref });
      return json(data ?? { error: "Order not found." });
    }
    if (b.mode === "ticket_status") {
      if (!isId(b.ref)) return json({ error: "No order." });
      const { data } = await admin.rpc("ticket_web_status", { p_id: b.ref });
      return json(data ?? { error: "Order not found." });
    }
    if (b.mode === "rent_status") {
      if (!isId(b.ref)) return json({ error: "No booking." });
      const { data } = await admin.rpc("rental_web_status", { p_id: b.ref });
      return json(data ?? { error: "Booking not found." });
    }
    if (b.mode === "claim") {
      if (!isId(b.ref)) return json({ error: "No order." });
      const { data, error } = await admin.rpc("web_pkg_claim", { p_id: b.ref });
      if (error) return json({ error: error.message });
      return json(data);
    }
    if (b.mode === "status") {
      if (!isId(b.ref)) return json({ error: "No order." });
      const { data } = await admin.rpc("web_pkg_status", { p_id: b.ref });
      return json(data ?? { error: "Order not found." });
    }
    return json({ error: "Unknown request." }, 400);
  } catch (e) {
    return json({ error: "Payment could not start: " + (e as Error).message });
  }
});
