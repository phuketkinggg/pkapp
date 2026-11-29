// Change a package and give the difference back to the customer's card through Stripe (feature purchase_change).
// POST {purchase_id, package_id, pin, reason}   signed-in desk staff with a manager PIN.
// 1. the database checks the PIN and works out what goes back (purchase_change with p_dry), as the signed-in person
// 2. Stripe refunds that part of the card payment: the THB amount is turned into the currency they paid in, at the rate they paid
//    (the card fee is not given back). The payment is found on whichever Stripe account took it (main or Thai baht).
// 3. the database changes the package and records the money back as Stripe.
// Secrets: STRIPE_SECRET_KEY, STRIPE_TH_SECRET_KEY.
import { createClient } from "npm:@supabase/supabase-js@2";

const URL_ = Deno.env.get("SUPABASE_URL")!;
const ANON = Deno.env.get("SUPABASE_ANON_KEY")!;
const KEYS = [(Deno.env.get("STRIPE_SECRET_KEY") ?? "").trim(), (Deno.env.get("STRIPE_TH_SECRET_KEY") ?? "").trim()].filter(Boolean);
const cors = { "Access-Control-Allow-Origin": "*", "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type", "Access-Control-Allow-Methods": "POST, OPTIONS" };
const json = (b: unknown, s = 200) => new Response(JSON.stringify(b), { status: s, headers: { ...cors, "Content-Type": "application/json" } });
const stripe = (key: string, path: string, body?: URLSearchParams) =>
  fetch("https://api.stripe.com/v1/" + path, { method: body ? "POST" : "GET", headers: { Authorization: `Bearer ${key}`, "Stripe-Version": "2024-06-20", ...(body ? { "Content-Type": "application/x-www-form-urlencoded" } : {}) }, body });

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "Use POST." }, 405);
  const b = await req.json().catch(() => ({})) as Record<string, unknown>;
  const pid = String(b.purchase_id ?? ""), kid = String(b.package_id ?? "");
  if (!/^[0-9a-f-]{36}$/.test(pid) || !/^[0-9a-f-]{36}$/.test(kid)) return json({ error: "Choose the package." });
  if (!KEYS.length) return json({ error: "Stripe is not set up." });
  const user = createClient(URL_, ANON, { global: { headers: { Authorization: req.headers.get("authorization") ?? "" } }, auth: { persistSession: false } });
  const args = { p_id: pid, p_package: kid, p_pin: String(b.pin ?? ""), p_reason: String(b.reason ?? ""), p_method: "stripe" };
  const { data: chk, error: ce } = await user.rpc("purchase_change", { ...args, p_dry: true });
  if (ce) return json({ error: ce.message });
  const c = chk as { back?: number; session?: string | null };
  const back = Number(c?.back || 0);
  let note = "";
  if (back > 0) {
    if (!c.session) return json({ error: "This package was not paid online, so there is no card to refund. Choose cash or bank transfer." });
    let key = "", s: Record<string, unknown> | null = null;
    for (const k of KEYS) { const r = await stripe(k, `checkout/sessions/${c.session}?expand[]=payment_intent.latest_charge`); if (r.ok) { key = k; s = await r.json(); break; } }
    if (!s) return json({ error: "That payment was not found in Stripe." });
    const pi = s.payment_intent as Record<string, unknown> | null, md = (s.metadata ?? {}) as Record<string, string>;
    if (!pi?.id || pi.status !== "succeeded") return json({ error: "That Stripe payment did not go through, so there is nothing to refund." });
    const thb = Number(md.amount) || 0, fee = Number(md.fee) || 0, cur = String(s.currency ?? "thb");
    const charged = Number(s.amount_total) || 0, feeMinor = thb + fee > 0 ? Math.round(charged * fee / (thb + fee)) : 0;
    const perThb = thb > 0 ? (charged - feeMinor) / thb : 100;
    const ch = (pi.latest_charge ?? {}) as Record<string, unknown>, left = Number(ch.amount ?? charged) - Number(ch.amount_refunded ?? 0);
    if (left <= 0) return json({ error: "This payment was already refunded in full in Stripe." });
    const minor = Math.min(Math.round(back * perThb), left);
    const p = new URLSearchParams();
    p.set("payment_intent", String(pi.id)); p.set("amount", String(minor)); p.set("reason", "requested_by_customer");
    p.set("metadata[purchase_id]", pid); p.set("metadata[thb]", String(back));
    const r = await stripe(key, "refunds", p), j = await r.json();
    if (!r.ok) return json({ error: "Stripe: " + (j?.error?.message ?? `said ${r.status}`) });
    note = `Stripe refund ${j.id}` + (cur !== "thb" ? `, ${cur.toUpperCase()} ${(minor / 100).toFixed(2)}` : "");
  }
  const { data, error } = await user.rpc("purchase_change", { ...args, p_dry: false, p_note: note || null });
  if (error) return json({ error: note ? "The card was refunded (" + note + ") but the app could not change the package: " + error.message + ". Change it with Cash, then note the refund." : error.message });
  return json({ ok: true, back: (data as { back?: number })?.back ?? back, stripe: note || null });
});
